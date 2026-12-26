using Test, PlotlySupply
using PlotlySupply: PlotlyBase
isdefined(@__MODULE__, :_PLOTLYSUPPLY_TESTUTILS) || include("testutils.jl")

# savefig: every format written by the hidden renderer, files, options and errors.

const _EX_JSON = PlotlyBase.JSON

_ex_err(f) = try
	f()
	nothing
catch err
	err
end

# Bytes as text for searches (non-ASCII bytes become '?').
_ex_ascii(bytes) = String(map(b -> b < 0x80 ? b : UInt8('?'), bytes))
_ex_u32(b, i) = Int(ntoh(reinterpret(UInt32, b[i:(i + 3)])[1]))
_ex_png_size(png) = (_ex_u32(png, 17), _ex_u32(png, 21))
# Pixels per metre (x, y) and the unit byte of the pHYs chunk.
function _ex_png_density(png)
	i = first(findfirst(codeunits("pHYs"), png)) + 4
	return (_ex_u32(png, i), _ex_u32(png, i + 4), png[i + 8])
end
function _ex_page_size(pdf)
	b = parse.(Float64, split(match(r"/MediaBox\s*\[([^\]]*)\]", _ex_ascii(pdf))[1]))
	return (b[3] - b[1], b[4] - b[2])
end

# First-IFD tags of a little-endian TIFF (tag => value or offset) and its X resolution.
function _ex_tiff(bytes)
	@assert bytes[1:4] == UInt8['I', 'I', 42, 0]
	u16(i) = Int(bytes[i]) | Int(bytes[i + 1]) << 8
	u32(i) = u16(i) | u16(i + 2) << 16
	ifd = u32(5)
	tags = Dict(u16(ifd + 3 + 12k) => u32(ifd + 11 + 12k) for k in 0:(u16(ifd + 1) - 1))
	return tags, u32(tags[282] + 1) / u32(tags[282] + 5)
end

_ex_heatmap() = plot_heatmap(collect(1.0:5), collect(1.0:4), [Float64(i * j) for i in 1:5, j in 1:4];
	title = "HEATTITLE", width = 400, height = 300)
const _EX_GS = PlotlySupply._ghostscript_available()

@testset "PNG, JPEG, TIFF: signature, pixels and dpi" begin
	p = _ex_heatmap()
	before = json(p)
	png = savefig(p; format = "png", width = 3.5, height = 2.5, units = :in, dpi = 300)
	@test png[1:8] == UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
	@test _ex_png_size(png) == (1050, 750)
	@test _ex_png_density(png) == (round(Int, 300 / 0.0254), round(Int, 300 / 0.0254), 0x01)
	chunks = PlotlySupply._png_chunks(png)
	ihdr, header_bytes = first(chunks)
	header = png[1:ihdr+header_bytes-1]
	ending = png[first(last(chunks)):end]
	bad_crc = copy(png)
	bad_crc[length(header)] ⊻= 0x01  # the last bit of the IHDR checksum
	empty_data = take!(PlotlySupply._image_png_chunk!(IOBuffer(), "IDAT", UInt8[]))
	for malformed in (bad_crc, [header; png[ihdr:end]], [header; ending],
			[header; empty_data; ending], png[1:end-1])
		@test_throws ArgumentError PlotlySupply._png_set_phys(malformed, 300)
		@test_throws ArgumentError PlotlySupply._png_decode(malformed)
	end
	# A zero-length IDAT may accompany actual image data.
	first_data = first(i for (i, _) in chunks if png[i+4:i+7] == codeunits("IDAT"))
	extra = [png[1:first_data-1]; empty_data; png[first_data:end]]
	@test PlotlySupply._png_set_phys(extra, 300) == extra
	@test PlotlySupply._png_decode(extra) == PlotlySupply._png_decode(png)
	# No layout size: 700 x 500 px, also inside with_style; `scale` multiplies the pixels.
	plain = plot_scatter(1:3, 1:3)
	@test _ex_png_size(with_style(() -> savefig(plain; format = "png", scale = 2), :ieee)) == (1400, 1000)
	# A figure made under a journal style exports at 300 dpi.
	ieee = with_style(() -> plot_scatter(1:10, sin.(1:10)), :ieee)
	w, h = ieee.layout[:width], ieee.layout[:height]
	@test _ex_png_size(savefig(ieee; format = "png")) == (round(Int, w * 300 / 96), round(Int, h * 300 / 96))

	jpeg = savefig(p; format = "jpeg", width = 88, height = 25, units = :mm, dpi = 600)
	@test jpeg[1:2] == UInt8[0xff, 0xd8] && jpeg[7:11] == collect(codeunits("JFIF\0"))
	@test jpeg[14:18] == UInt8[0x01, 0x02, 0x58, 0x02, 0x58]     # 600 x 600 dots per inch

	# TIFF stores the dimensions, compression, channel count and dpi in its directory.
	tags, dpi = _ex_tiff(savefig(p; format = "tiff", background = "#123456"))
	@test (tags[256], tags[257]) == round.(Int, (400, 300) .* (dpi / 96))
	@test dpi == 300 && tags[296] == 2   # inches
	@test tags[259] == 5 && tags[277] == 3  # LZW, RGB
	clear, _ = _ex_tiff(savefig(p; format = "tiff", background = :transparent))
	@test clear[277] == 4  # RGBA
	@test json(p) == before                                      # exporting never changes the figure
end

@testset "SVG: size, background, math, repeatable bytes" begin
	p = _ex_heatmap()
	options = (format = "svg", width = 88, height = 66, units = :mm, background = :transparent)
	svg = String(savefig(p; options...))
	@test occursin("width=\"88mm\" height=\"66mm\"", match(r"<svg\b[^>]*>", svg).match)
	@test occursin("HEATTITLE", svg)
	@test occursin("fill-opacity: 0;", match(r"<rect\b[^>]*\bstyle=\"([^\"]*)\"", svg)[1])
	math(font) = try
		set_default_mathtext!(; font)
		String(savefig(plot_scatter(1:3, 1:3; title = raw"$\alpha^2$ OTHERTITLE"); format = "svg"))
	finally
		set_default_mathtext!()
	end
	latin, stix = math("Latin-Modern"), math("STIX-Web")
	@test occursin("gtitle-math-group", latin) && !occursin("\\alpha^2\$</text>", latin)
	function paths(s)
		title = match(r"<svg class=\"gtitle-math\"[^>]*>.*?</svg>"s, s).match
		return [m[1] for m in eachmatch(r"<path\b[^>]* d=\"(M[^\"]+)\"", title)]
	end
	@test !isempty(paths(latin)) && paths(latin) != paths(stix)  # the chosen font is drawn
	# Another figure in between changes nothing; dpi only concerns raster files.
	@test String(savefig(p; options..., dpi = 0.1)) == svg
	# Two literal dollars in a colorbar label are drawn as text, not typeset.
	money = plot_heatmap([1.0 2; 3 4]; colorbar_ticks = [2.0, 3.0], colorbar_ticklabels = ["\\\$1k to \\\$2k", "\\\$2k+"])
	@test occursin(">\$1k to \$2k</text>", String(savefig(money; format = "svg")))
end

# Ghostscript's pdfwrite rounds each MediaBox edge to hundredths of a
# point. Subtracting two rounded edges can lose one unit of that precision.
const _EX_PDF_POINT_PRECISION = 0.01

@testset "PDF and EPS: exact page, fonts, no dates" begin
	p = _ex_heatmap()
	pdf = savefig(p; format = "pdf", width = 8.3, height = 6, units = :cm)
	@test String(pdf[1:5]) == "%PDF-"
	@test all(isapprox.(_ex_page_size(pdf), (8.3, 6) ./ 2.54 .* 72; atol = _EX_PDF_POINT_PRECISION))
	@test occursin("/FontFile", _ex_ascii(pdf)) && !occursin("/CreationDate", _ex_ascii(pdf))
	@test savefig(p; format = "pdf", width = 8.3, height = 6, units = :cm) == pdf
	# Unsmoothed heatmap cells are enlarged by a whole factor, so no viewer blurs them.
	x = range(-2, 2; length = 21)
	field = plot_heatmap(x, x, [exp(-(a^2 + b^2)) for a in x, b in x]; equalar = true)
	image = match(r"/Subtype\s*/Image\s*/Width\s+(\d+)\s*/Height\s+(\d+)", _ex_ascii(savefig(field; format = "pdf")))
	@test all(n -> n % length(x) == 0 && n > length(x), parse.(Int, image.captures))
	if _EX_GS
		@test !occursin(r"/Type\s*/Font\b", _ex_ascii(savefig(p; format = "pdf", fonts = :outline)))
		eps = _ex_ascii(savefig(p; format = "eps", width = 336, height = 252))
		@test startswith(eps, "%!PS-Adobe-3.0 EPSF-3.0") && occursin("%%BoundingBox: 0 0 252 189", eps)
		@test occursin("/FontName", eps)                          # the fonts travel with the file
	else
		@test_throws ArgumentError savefig(p; format = "eps")
	end
end

@testset "HTML, JSON and notebook output" begin
	hostile = "</script><script>window.__pwned = 1</script><!--<script>"
	p = Plot(scatter(x = [1.0, NaN, 3.0], y = [1.0, Inf, -Inf], name = hostile),
		Layout(title = hostile, width = 400, height = 300))
	page = String(savefig(p; format = "html"))
	library = PlotlySupply._compatible_plotlyjs_inline_script()
	@test occursin("<!DOCTYPE html>", page) && count(library, page) == 1     # plotly.js inline: works offline
	html = replace(page, library => "")
	@test !occursin("__pwned = 1</script>", html) && !occursin("<!--<script>", html)
	@test !occursin("NaN", html) && !occursin("Infinity", html) && !occursin("mathjax", html)
	@test occursin("width:400.0px", html) && occursin("height:300.0px", html)
	@test occursin("mathjax@4.1.3", String(savefig(plot_scatter(1:3, 1:3; xlabel = raw"$x^2$"); format = "html")))
	@test occursin("rgba(0,0,0,0)", String(savefig(p; format = "html", background = :transparent)))
	framed = plot_scatter(1:3, 1:3)
	push!(framed.frames, PlotlyBase.frame(name = "f1", data = [attr(y = [3.0, 2.0, 1.0])]))
	@test occursin("Plotly.addFrames", String(savefig(framed; format = "html")))

	q = plot_scatter(1:3, [1.0, NaN, Inf])
	text = String(savefig(q; format = :json))
	@test _EX_JSON.parse(text)["data"][1]["y"] == [1.0, nothing, nothing]
	@test occursin("null", repr(MIME("application/vnd.plotly.v1+json"), q))
	shown = sprint(show, MIME"text/html"(), q)
	@test _EX_JSON.parse(match(r"Plotly\.newPlot\(gd, (\[.*?\]), \{"s, shown)[1]) == _EX_JSON.parse(text)["data"]
	# A notebook shows the settled figure (plotly.js 4 draws no title given as a string), each time in its own div.
	raw = Plot(scatter(y = [1, 2]), Layout(title = "T"))
	pages = [sprint(show, MIME"text/html"(), raw) for _ in 1:2]
	@test all(occursin("\"text\":\"T\"", text) for text in (pages[1], repr(MIME("application/vnd.plotly.v1+json"), raw)))
	@test allunique(match(r"id=\"([^\"]+)\"", page)[1] for page in pages) && raw.layout[:title] == "T"
	# Old names in frames, buttons and templates; the frames given stay as they are.
	old = [PlotlyBase.frame(name = "a", data = [heatmapgl(z = [[1, 2]])], layout = attr(title = "F", meta = attr(title = "M")))]
	button(args; method = "relayout") = attr(label = "b", method = method, args = args)
	buttons = [button(["title", "B"]), button([attr(var"xaxis.titlefont.size" = 9)]), button(["type", "heatmapgl"]; method = "restyle")]
	raw = Plot([scatter(y = [1, 2])], Layout(title = "T", updatemenus = [attr(type = "buttons", buttons = buttons)],
		template = Template(layout = Layout(titlefont = attr(size = 40)))), old)
	for text in (String(savefig(raw; format = "json")), repr(MIME("application/vnd.plotly.v1+json"), raw))
		page = _EX_JSON.parse(text)
		@test page["frames"][1]["layout"] == Dict("title" => Dict("text" => "F"), "meta" => Dict("title" => "M"))
		@test page["frames"][1]["data"][1]["type"] == "heatmap" && page["layout"]["template"]["layout"]["title"]["font"]["size"] == 40
		@test [b["args"] for b in page["layout"]["updatemenus"][1]["buttons"]] ==
			[["title.text", "B"], [Dict("xaxis.title.font.size" => 9)], ["type", "heatmap"]]
	end
	@test old[1].fields[:layout][:title] == "F" && raw.layout[:updatemenus][1][:buttons][1][:args] == ["title", "B"]
	@test all(t -> !isempty(savefig(Plot(scatter(y = [1, 2]), Layout(template = t)); format = "json", background = :transparent)), (nothing, "plotly_dark"))
	sf = subplots(1, 2; sync = false)
	plot_scatter!(sf, 1:3, [1, NaN, 3])
	@test json(sf) == json(sf.plot)
	# A stock plotly.js cannot move labels with an equal-aspect plot: the page gets the computed size.
	sized(f) = haskey(_EX_JSON.parse(repr(MIME("application/vnd.plotly.v1+json"), f))["layout"], "width")
	@test !sized(sf.plot)
	plot_heatmap!(sf, 1:3, 1:2, zeros(3, 2); row = 1, col = 2, equalar = true); panel_labels!(sf)
	@test sized(sf.plot) && !haskey(sf.plot.layout.fields, :width)
	mktempdir() do dir
		path = joinpath(dir, "a.json")
		@test savejson(q, path) === q && read(path, String) == text
		@test_throws ArgumentError savejson(q, joinpath(dir, "a.txt"))
	end

	# `background` takes the colour names of the colour keywords and writes CSS.
	written(c) = _EX_JSON.parse(String(savefig(q; format = :json, background = c)))["layout"]["paper_bgcolor"]
	for (given, css) in ("navyblue" => "#000080", "0.35" => "#595959", "#123456" => "#123456",
			PlotlySupply.Colors.RGBA(0, 0, 1, 0.5) => "rgba(0,0,255,0.5)")
		@test written(given) == css
	end
	@test !haskey(q.layout.fields, :paper_bgcolor)
end

@testset "files: IO, names, overwriting, nothing written on failure" begin
	p = plot_scatter(1:3, [1.0, 3.0, 2.0])
	limit = length(savefig(p; format = "json")) - 1
	@test_throws "wrote $limit of" savefig(IOBuffer(maxsize = limit), p; format = "json")
	mktempdir() do dir
		# The format comes from the extension, in either argument order; IO and bytes agree.
		for ext in ("json", "html", "svg")
			path = joinpath(dir, "figure." * ext)
			@test savefig(p, path) == path && savefig(path, p) == path
			io = IOBuffer()
			savefig(io, p; format = ext)
			@test read(path) == savefig(p; format = ext) == take!(io)
		end
		names = [joinpath(dir, "f.pdf"), joinpath(dir, "f.json")]
		@test savefig(p, names; width = 3.5, height = 2.5, units = :in) == names
		@test _ex_page_size(read(names[1]))[1] ≈ 3.5 * 72 atol = _EX_PDF_POINT_PRECISION
		# An existing file keeps its mode; a symlink keeps pointing at its target.
		target = joinpath(dir, "figure.json")
		chmod(target, 0o640)
		mode = filemode(target)
		savefig(p, target)
		@test filemode(target) == mode
		if !Sys.iswindows()
			symlink(target, joinpath(dir, "link.json"))
			write(target, "old")
			savefig(p, joinpath(dir, "link.json"))
			@test islink(joinpath(dir, "link.json")) && startswith(read(target, String), "{")
		end
		# A failed export leaves an existing file alone, and no temporary file.
		keep = joinpath(dir, "keep.svg")
		write(keep, "sentinel")
		# The canvas area limit applies to raster exports only.
		side = isqrt(PlotlySupply._MAX_RASTER_AREA) + 1
		@test_throws "pixel limit" savefig(p; format = "png", width = side, height = side)
		for bad in ((width = 0.1, units = :in), (height = NaN,), (scale = "2",),
				(dpi = 300, scale = 2), (dpi = 0,), (units = :furlong,), (fonts = :type3,),
				(background = "notacolour",), (background = "url(javascript:alert(1))",), (unknown_option = 1,))
			@test_throws ArgumentError savefig(keep, p; bad...)
		end
		# An invalid XML character fails during drawing, after argument validation.
		bad_label = plot_scatter(1:3, 1:3; xlabel = "\e[31mred")
		err = _ex_err(() -> savefig(bad_label, keep))
		@test err isa ArgumentError && occursin("U+001B", err.msg)
		@test read(keep, String) == "sentinel"
		@test occursin("<svg", String(savefig(p; format = "svg")))
		# A list with one bad or repeated name writes none of its files.
		other = joinpath(dir, "missing", "x.json")
		for list in (String[], [keep, keep], [keep, other], [keep, joinpath(dir, "x.bmp")])
			@test_throws ArgumentError savefig(p, list)
		end
		@test read(keep, String) == "sentinel"
		for bad in (other, dir, joinpath(dir, "x.bmp"), "")
			@test_throws ArgumentError savefig(p, bad)
		end
		@test_throws ArgumentError savefig(p; format = "bmp")
		@test_throws ArgumentError savefig(p; format = 3)
		@test !any(startswith("jl_"), readdir(dir))
	end
end
