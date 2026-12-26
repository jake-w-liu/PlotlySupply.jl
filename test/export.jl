using Test, PlotlySupply
using PlotlySupply: PlotlyBase
using Base64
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
	return tags, u32(tags[282] + 1) / u32(tags[282] + 5), u32
end

# The first strip of an LZW TIFF, decoded as the TIFF 6.0 specification says.
function _ex_first_strip(bytes)
	tags, _, u32 = _ex_tiff(bytes)
	strips = tags[278] < tags[257]     # several strips: the tags point to arrays
	offset, count = (strips ? u32(tags[t] + 1) : tags[t] for t in (273, 279))
	data = view(bytes, (offset + 1):(offset + count))
	out, table = UInt8[], Vector{UInt8}[]
	bit, width, previous = 0, 9, UInt8[]
	while true
		code = 0
		for _ in 1:width
			code = 2code + ((data[bit >> 3 + 1] >> (7 - bit & 7)) & 1)
			bit += 1
		end
		code == 257 && return out, tags
		if code == 256
			table, width, previous = [[UInt8(i)] for i in 0:255], 9, UInt8[]
			append!(table, [UInt8[], UInt8[]])
			continue
		end
		entry = code < length(table) ? table[code + 1] : [previous; previous[1]]
		append!(out, entry)
		isempty(previous) || push!(table, [previous; entry[1]])
		previous = entry
		length(table) >= (1 << width) - 1 && width < 12 && (width += 1)
	end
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
	# The signature and IHDR occupy the first 33 bytes, IEND the last 12.
	bad_crc = copy(png)
	bad_crc[30] ⊻= 0x01
	empty_data = take!(PlotlySupply._image_png_chunk!(IOBuffer(), "IDAT", UInt8[]))
	for malformed in (bad_crc, [png[1:33]; png[9:end]], [png[1:33]; png[end-11:end]],
			[png[1:33]; empty_data; png[end-11:end]], png[1:end-1])
		@test_throws ArgumentError PlotlySupply._png_set_phys(malformed, 300)
		@test_throws ArgumentError PlotlySupply._png_decode(malformed)
	end
	# A zero-length IDAT may accompany actual image data.
	first_data = first(i for (i, _) in PlotlySupply._png_chunks(png) if png[i+4:i+7] == codeunits("IDAT"))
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

	# 400 x 300 px at 300 dpi; LZW, resolution in inches, RGB; the pixels are the drawn ones.
	pixels, tags = _ex_first_strip(savefig(p; format = "tiff", background = "#123456"))
	@test (tags[256], tags[257], tags[259], tags[296], tags[277]) == (1250, 938, 5, 2, 3)
	@test _ex_tiff(savefig(p; format = "tiff"))[2] == 300
	@test length(pixels) == 1250 * 3 * min(tags[278], 938) && pixels[1:6] == repeat([0x12, 0x34, 0x56], 2)
	clear, tags = _ex_first_strip(savefig(p; format = "tiff", background = :transparent))
	@test tags[277] == 4 && clear[4] == 0x00                     # an alpha sample, transparent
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
	paths(s) = [m[1] for m in eachmatch(r"<path d=\"(M[^\"]{100,})\"", s)]
	@test !isempty(paths(latin)) && paths(latin) != paths(stix)  # the chosen font is drawn
	# Another figure in between changes nothing; dpi only concerns raster files.
	@test String(savefig(p; options..., dpi = 0.1)) == svg
	# 3-D scenes are embedded as images of print resolution.
	x = collect(range(-2, 2; length = 30))
	surface = String(savefig(plot_surface(x, x, [exp(-a^2 - b^2) for a in x, b in x]); format = "svg"))
	img = match(r"<image\b[^>]*>", surface).match
	drawn = parse(Float64, match(r"\bwidth=\"([0-9.]+)\"", img)[1])
	@test _ex_png_size(base64decode(match(r"base64,([^\"]+)\"", img)[1]))[1] / (drawn / 96) >= 380
	# Two literal dollars in a colorbar label are drawn as text, not typeset.
	money = plot_heatmap([1.0 2; 3 4]; colorbar_ticks = [2.0, 3.0], colorbar_ticklabels = ["\\\$1k to \\\$2k", "\\\$2k+"])
	@test occursin(">\$1k to \$2k</text>", String(savefig(money; format = "svg", timeout = 60)))
end

@testset "PDF and EPS: exact page, fonts, no dates" begin
	p = _ex_heatmap()
	pdf = savefig(p; format = "pdf", width = 8.3, height = 6, units = :cm)
	@test String(pdf[1:5]) == "%PDF-"
	@test all(isapprox.(_ex_page_size(pdf), (8.3, 6) ./ 2.54 .* 72; atol = 0.01))
	@test occursin("/FontFile", _ex_ascii(pdf)) && !occursin("/CreationDate", _ex_ascii(pdf))
	@test savefig(p; format = "pdf", width = 8.3, height = 6, units = :cm) == pdf
	# Unsmoothed heatmap cells are enlarged by a whole factor, so no viewer blurs them.
	x = range(-2, 2; length = 21)
	field = plot_heatmap(x, x, [exp(-(a^2 + b^2)) for a in x, b in x]; equalar = true)
	image = match(r"/Subtype\s*/Image\s*/Width\s+(\d+)\s*/Height\s+(\d+)", _ex_ascii(savefig(field; format = "pdf")))
	@test all(n -> n % 21 == 0 && n >= 84, parse.(Int, image.captures))
	if _EX_GS
		@test !occursin(r"/Type\s*/Font\b", _ex_ascii(savefig(p; format = "pdf", fonts = :outline)))
		eps = _ex_ascii(savefig(p; format = "eps", width = 336, height = 252))
		@test startswith(eps, "%!PS-Adobe-3.0 EPSF-3.0") && occursin("%%BoundingBox: 0 0 252 189", eps)
		@test occursin("/FontName", eps)                          # the fonts travel with the file
	else
		@test_throws ArgumentError savefig(p; format = "eps")
	end
end

# The pixels (3 x width x height) of a printed page at 192 dpi.
function _ex_printed(fig, format)
	mktempdir() do dir
		page, ppm = joinpath(dir, "page"), joinpath(dir, "page.ppm")
		write(page, savefig(fig; format))
		run(`$(PlotlySupply._ghostscript_command()) -q -dSAFER -dBATCH -dNOPAUSE -dEPSCrop -sDEVICE=ppmraw -r192 -sOutputFile=$ppm $page`)
		bytes = read(ppm)
		header = match(r"^P6\s+(?:#[^\n]*\n)*(\d+)\s+(\d+)\s+255\s", _ex_ascii(bytes[1:min(end, 300)]))
		return Int.(reshape(bytes[(ncodeunits(header.match) + 1):end], 3, parse.(Int, header.captures)...))
	end
end

_EX_GS && @testset "EPS of a WebGL chart: the page stays white" begin
	x = collect(1.0:200)
	px = _ex_printed(Plot(scattergl(x = x, y = sin.(x ./ 9), mode = "lines", line_color = "red"), Layout(width = 400, height = 300)), "eps")
	red = (px[1, :, :] .> 200) .& (px[2, :, :] .< 90)
	@test sum(px) / length(px) > 220 && 300 < count(red) < length(red) ÷ 10
end

_EX_GS && @testset "a 3-D scene and a tile map are printed in their places" for format in ("pdf", "eps")
	f = Plot([scattermap(lon = [10.0], lat = [50.0], marker = attr(color = "red", size = 40)),
			mesh3d(x = [0, 1, 1, 0], y = [0, 0, 1, 1], z = [0, 0, 0, 0], i = [0, 0], j = [1, 2], k = [2, 3], color = "red")],
		Layout(width = 400, height = 300, margin = attr(l = 0, r = 0, t = 0, b = 0), showlegend = false,
			map = attr(style = "white-bg", center = attr(lon = 10, lat = 50), zoom = 3, domain = attr(x = [0, 0.5], y = [0, 1])),
			scene_domain = attr(x = [0.5, 1], y = [0, 1])))
	px = _ex_printed(f, format)                                           # 2 px per CSS px
	red = (px[1, :, :] .> 150) .& (px[2, :, :] .< 90)
	disc, square = findall(red[1:400, :]), findall(red[401:end, :])
	@test isapprox(length(disc), pi * 40^2; rtol = 0.1)
	@test all(i -> isapprox(sum(d -> d[i], disc) / length(disc), (200, 300)[i]; atol = 3), 1:2)
	@test length(square) > 5000
end

_EX_GS && @testset "printed colour bars: opacity, smooth steps, stop positions" for format in ("pdf", "eps")
	# From transparent (bottom) to red: the green channel is the white page behind the bar.
	fade = Plot(heatmap(z = [0 1; 0 1], colorscale = [[0, "rgba(0,0,255,0)"], [1, "rgba(255,0,0,1)"]], colorbar = attr(thickness = 60, len = 1)),
		Layout(width = 500, height = 500, plot_bgcolor = "white", paper_bgcolor = "rgba(255,255,255,0.6)"))
	px = _ex_printed(fade, format)
	tinted = [maximum(c) - minimum(c) > 20 for c in eachcol(px[:, :, size(px, 3) ÷ 2])]
	right = findlast(tinted)
	left = findprev(!, tinted, right) + 1
	@test right - left > 100                                              # 60 px at 2 px per CSS px
	green = px[2, (left + right) ÷ 2, :]
	rows = (findfirst(<(10), green) + 10):(findlast(<(235), green) - 10)
	line = range(green[first(rows)], green[last(rows)]; length = length(rows))
	@test length(rows) > 500 && maximum(abs.(green[rows] .- line)) <= 4
	# A narrow band keeps its place and its width.
	band = [[0, "#d0d0d0"], [0.5004, "#d0d0d0"], [0.5004, "red"], [0.5032, "red"], [0.5032, "#d0d0d0"], [1, "#d0d0d0"]]
	for (orientation, size) in (("v", (width = 300, height = 1400)), ("h", (width = 1400, height = 300)))
		px = _ex_printed(Plot(heatmap(z = [0 1; 0 1], colorscale = band, colorbar = attr(; thickness = 35, len = 1, orientation)), Layout(; size...)), format)
		along = orientation == "v" ? reverse(px; dims = 3) : permutedims(px, (1, 3, 2))
		red = (along[1, :, :] .> 210) .& (along[2, :, :] .< 55)
		across = findall(vec(any(red; dims = 2)))
		@test length(across) >= 60
		middle = across[length(across) ÷ 2]
		bar = findall(red[middle, :] .| (abs.(along[2, middle, :] .- 208) .<= 1))
		place(i) = (i - first(bar) + 0.5) / length(bar)
		reds = findall(red[middle, :])
		@test abs(place(first(reds)) - 0.5004) * length(bar) <= 2 && abs(place(last(reds)) - 0.5032) * length(bar) <= 2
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
	@test_throws "wrote 10 of" savefig(IOBuffer(maxsize = 10), p; format = "json")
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
		@test _ex_page_size(read(names[1]))[1] ≈ 252 atol = 0.01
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
		keep = joinpath(dir, "keep.png")
		write(keep, "sentinel")
		for bad in ((width = 0.1, units = :in), (height = NaN,), (width = 20000, height = 20000), (scale = "2",),
				(dpi = 300, scale = 2), (dpi = 0,), (units = :furlong,), (timeout = 0,), (fonts = :type3,),
				(background = "notacolour",), (background = "url(javascript:alert(1))",), (unknown_option = 1,))
			@test_throws ArgumentError savefig(keep, p; bad...)
		end
		@test_throws ErrorException savefig(plot_scatter(1:50_000, rand(50_000)), keep; timeout = 0.001)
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
	# Control characters are refused in drawn files and named.
	err = _ex_err(() -> savefig(plot_scatter(1:3, 1:3; xlabel = "\e[31mred"); format = "svg"))
	@test err isa ArgumentError && occursin("U+001B", err.msg)
end

@testset "the renderer recovers after a timeout or an interrupt" begin
	small = plot_scatter(1:3, 1:3; title = "AFTER")
	err = _ex_err(() -> savefig(plot_scatter(rand(200_000), rand(200_000)); format = "pdf", timeout = 0.05))
	@test err isa ErrorException && occursin("timeout", lowercase(err.msg))
	@test startswith(String(savefig(small; format = "pdf")[1:5]), "%PDF-")
	# A drawing that keeps the page busy ends too.
	noise = plot_contour(1:160, 1:160, [sin(12.9898i + 78.233j) * 43758.5453 % 1 for i in 1:160, j in 1:160])
	seconds = @elapsed err = _ex_err(() -> savefig(noise; format = "png", timeout = 1))
	@test err isa ErrorException && occursin("timeout", lowercase(err.msg)) && seconds < 10
	@test occursin("AFTER", String(savefig(small; format = "svg")))
	task = @async savefig(plot_scatter(1.0:60_000, rand(60_000); mode = "markers"); format = "png")
	@test timedwait(() -> islocked(PlotlySupply._EXPORT_STATE.app.comm_lock), 60.0) === :ok
	sleep(0.4)
	istaskdone(task) || schedule(task, InterruptException(); error = true)
	wait(task; throw = false)
	@test occursin("AFTER", String(savefig(small; format = "svg")))
end

# A typeset legend above two panels makes plotly.js push the top margin late: the
# curves must still be drawn at their data values on the tick labels.
@testset "a margin push leaves the data on its axes" begin
	xs, ys = [2.0, 8.0, 14.0, 20.0], [0.0, 3.0, 1.0, 5.0]
	fig = with_style(:elsevier) do
		sf = subplots(1, 2; sync = false, width = 600, height = 280)
		for col in 1:2, k in 1:5
			plot_scatter!(sf, xs, ys; row = 1, col, yrange = (0, 5), showlegend = col == 1,
				legend = "\$\\mathit{series\\ $k,\\ long}\$")
		end
		set_legend!(sf; position = :outside_top, ncols = 3, frame = false)
		sf
	end
	relayout!(fig; margin_t = 40)
	svg = String(savefig(fig; format = "svg"))
	@test occursin("math-group", svg)
	translate(tag) = parse.(Float64, match(r"translate\(([^,]+),([^)]+)\)", tag).captures)
	for (layer, xname, yname) in (("xy", "x", "y"), ("x2y2", "x2", "y2"))
		# (value, position) of the tick labels of one axis.
		ticks(name, i) = [(parse(Float64, m[2]), translate(m[1])[i]) for m in
			eachmatch(Regex("<g class=\"$(name)tick\"><text\\b([^>]*)>([0-9.]+)</text>"), svg)]
		group = match(Regex("<g\\b[^>]*\\bclass=\"$layer\"[^>]*>"), svg)
		curve = match(r"<path\b[^>]*\bclass=\"js-line\"[^>]*>", svg, group.offset).match
		vertices = [parse.(Float64, (m[1], m[2])) for m in eachmatch(r"[ML]([-0-9.e]+),([-0-9.e]+)", match(r"\sd=\"([^\"]*)\"", curve)[1])]
		@test length(vertices) == length(xs)
		for (i, name, values) in ((1, xname, xs), (2, yname, ys))
			(v0, p0), (v1, p1) = extrema(ticks(name, i))
			at = [translate(group.match)[i] + v[i] for v in vertices]
			@test at ≈ p0 .+ (values .- v0) .* ((p1 - p0) / (v1 - v0)) atol = 0.02
		end
	end
	@test startswith(String(savefig(fig; format = "pdf")[1:5]), "%PDF-")
end

@testset "every line of many parallel coordinates is drawn" begin
	# The last 500 of 10,500 lines run in the upper half, which is empty without them.
	values = [fill(0.0, 10_000); fill(1.0, 500)]
	png = savefig(plot_parcoords(["a" => values, "b" => values]; width = 400, height = 300); format = "png", scale = 1)
	inked = PlotlySupply._with_export_window((ec, app, win, divid) -> PlotlySupply._ec_run(ec, win, """
		(async () => {
			const image = new Image();
			image.src = 'data:image/png;base64,$(PlotlySupply.Base64.base64encode(png))'; await image.decode();
			const canvas = Object.assign(document.createElement('canvas'), {width: 400, height: 300}), page = canvas.getContext('2d');
			page.drawImage(image, 0, 0);
			const column = page.getImageData(200, 0, 1, 150).data;       // between the axes
			return column.some((v, i) => i % 4 < 3 && v < 200);
		})()
	"""))
	@test inked === true
end

@testset "long lines are drawn in pieces that join" begin
	drawn = _EX_JSON.parse(PlotlySupply._with_export_window((ec, app, win, divid) -> PlotlySupply._ec_run(ec, win, """
		(() => {
			$(PlotlySupply._CUT_LONG_LINES_JS)
			const line = (n, look) => '<path class="js-line" d="M0,3' + Array.from({length: n - 1}, (_, i) => i % 2 ? 'H' + (i + 1) : 'L' + (i + 1) + ',3').join('') + '" style="' + look + '"/>';
			const look = 'stroke: red; stroke-opacity: 0.5; stroke-dasharray: 9px, 9px; opacity: 1;';
			const page = new DOMParser().parseFromString('<svg xmlns="http://www.w3.org/2000/svg">' + cutLongLines(line(6000, look)) + '</svg>', 'image/svg+xml');
			return JSON.stringify({short: cutLongLines(line(4999, look)) === line(4999, look), group: page.querySelector('g').getAttribute('style'),
				pieces: [...page.querySelectorAll('path')].map(p => [p.getAttribute('d').split('L').map(v => parseFloat(v.replace('M', ''))), p.getAttribute('style')])});
		})()
	""")))
	@test drawn["short"] && drawn["group"] == "opacity: 0.5;"
	xs = [Int.(piece[1]) for piece in drawn["pieces"]]
	@test reduce(union, xs) == 0:5999 && all(last(a) == first(b) + 1 for (a, b) in zip(xs, xs[2:end]))   # one shared segment
	@test all(occursin("stroke-dashoffset: $(first(x))px", piece[2]) && !occursin("opacity", piece[2]) for (x, piece) in zip(xs, drawn["pieces"]))
end

# Argument checks use copies of plotly.js's attribute lists.
@testset "the copied attribute lists are those of the bundled plotly.js" begin
	schema = _EX_JSON.parse(PlotlySupply._with_export_window((ec, app, win, divid) -> PlotlySupply._ec_run(ec, win, raw"""
(function () {
  const schema = Plotly.PlotSchema.get(), layout = schema.layout.layoutAttributes;
  const names = node => Object.keys(node).filter(k => k[0] !== '_' && k !== 'type' && node[k] && node[k].valType || node[k] && node[k].role === 'object');
  const traces = {}, bars = {};
  const find = (node, path, out) => { for (const k in node) {
    if (k === 'colorbar') out.push(path.concat(k).join('.'));
    else if (k[0] !== '_' && k !== 'hoverlabel' && node[k] && node[k].role === 'object') find(node[k], path.concat(k), out);
  } return out; };
  for (const kind in schema.traces) {
    traces[kind] = names(schema.traces[kind].attributes);
    bars[kind] = find(schema.traces[kind].attributes, [], []);
  }
  return JSON.stringify({traces, bars, annotation: names(layout.annotations.items.annotation), shape: names(layout.shapes.items.shape),
    image: names(layout.images.items.image), symbols: schema.traces.scatter.attributes.marker.symbol.values.map(String),
    projections: layout.geo.projection.type.values});
})()""")))
	PS = PlotlySupply
	for (kind, attributes) in PS._MAP_TRACE_ATTRIBUTE_NAMES
		@test attributes == Set(schema["traces"][kind])
	end
	@test Set(String.(PS._ANNOTATION_ATTRIBUTE_NAMES)) == Set(schema["annotation"])
	@test Set(String.(keys(PS._PLOTLY_IMAGE_SCHEMA))) == Set(schema["image"])
	@test setdiff(Set(String.(keys(PS._PLOTLY_SHAPE_SCHEMA))), ["type"]) == Set(schema["shape"])
	bars = Dict(String(kind) => sort([join(path, ".") for path in paths]) for (kind, paths) in PS._POWER_TRACE_COLORBARS)
	@test bars == Dict(kind => sort(paths) for (kind, paths) in schema["bars"] if !isempty(paths))
	@test Set(schema["symbols"]) == PS._cmn_marker_symbol_names()
end
