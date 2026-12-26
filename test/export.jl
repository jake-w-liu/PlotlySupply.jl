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
	function paths(s)
		title = match(r"<svg class=\"gtitle-math\"[^>]*>.*?</svg>"s, s).match
		return [m[1] for m in eachmatch(r"<path\b[^>]* d=\"(M[^\"]+)\"", title)]
	end
	@test !isempty(paths(latin)) && paths(latin) != paths(stix)  # the chosen font is drawn
	# Another figure in between changes nothing; dpi only concerns raster files.
	@test String(savefig(p; options..., dpi = 0.1)) == svg
	# 3-D scenes are embedded as images of print resolution.
	x = collect(range(-2, 2; length = 30))
	surface = String(savefig(plot_surface(x, x, [exp(-a^2 - b^2) for a in x, b in x]); format = "svg"))
	img = match(r"<image\b[^>]*>", surface).match
	drawn = parse(Float64, match(r"\bwidth=\"([0-9.]+)\"", img)[1])
	# SVG embeds WebGL at plotly.js's maximum pixel ratio of four.
	pixels = _ex_png_size(base64decode(match(r"base64,([^\"]+)\"", img)[1]))[1]
	@test pixels ≈ 4 * drawn atol = 1  # canvas dimensions are whole pixels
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

# Sample each CSS pixel twice on each axis so a half-pixel edge is visible.
const _EX_SAMPLES = 2
const _EX_DPI = 96 * _EX_SAMPLES
const _EX_WHITE = Int(typemax(UInt8))
# Classify red by rounding each channel to its nearer endpoint.
_ex_red(px) = (px[1, :, :] .> _EX_WHITE / 2) .& (px[2, :, :] .< _EX_WHITE / 2) .& (px[3, :, :] .< _EX_WHITE / 2)

function _ex_printed(fig, format)
	mktempdir() do dir
		page, ppm = joinpath(dir, "page"), joinpath(dir, "page.ppm")
		write(page, savefig(fig; format))
		run(`$(PlotlySupply._ghostscript_command()) -q -dSAFER -dBATCH -dNOPAUSE -dEPSCrop -sDEVICE=ppmraw -r$_EX_DPI -sOutputFile=$ppm $page`)
		open(ppm) do input
			# Ghostscript writes a binary PPM with optional header comments.
			@assert readline(input) == "P6"
			line = readline(input)
			while startswith(line, '#')
				line = readline(input)
			end
			width, height = parse.(Int, split(line))
			@assert parse(Int, readline(input)) == _EX_WHITE
			return Int.(reshape(read(input), 3, width, height))
		end
	end
end

_EX_GS && @testset "EPS of a WebGL chart: the page stays white" begin
	x = collect(1.0:200)
	px = _ex_printed(Plot(scattergl(x = x, y = sin.(x ./ 9), mode = "lines", line_color = "red"), Layout(width = 400, height = 300)), "eps")
	# White is the page background and the red line crosses its centre column.
	white = all(==(_EX_WHITE), px; dims = 1)
	@test count(white) > count(!, white)
	@test any(_ex_red(px)[size(px, 2) ÷ 2, :])
end

_EX_GS && @testset "a 3-D scene and a tile map are printed in their places" for format in ("pdf", "eps")
	diameter = 40
	f = Plot([scattermap(lon = [10.0], lat = [50.0], marker = attr(color = "red", size = diameter)),
			mesh3d(x = [0, 1, 1, 0], y = [0, 0, 1, 1], z = [0, 0, 0, 0], i = [0, 0], j = [1, 2], k = [2, 3], color = "red")],
		Layout(width = 400, height = 300, margin = attr(l = 0, r = 0, t = 0, b = 0), showlegend = false,
			map = attr(style = "white-bg", center = attr(lon = 10, lat = 50), zoom = 3, domain = attr(x = [0, 0.5], y = [0, 1])),
			scene_domain = attr(x = [0.5, 1], y = [0, 1])))
	red = _ex_red(_ex_printed(f, format))
	half = size(red, 1) ÷ 2
	disc, square = findall(red[1:half, :]), findall(red[half+1:end, :])
	centre = (half / 2, size(red, 2) / 2)
	# The antialiased boundary can cover one CSS pixel. The second
	# panel must have ink on each side of the projected mesh centre.
	radius = diameter * _EX_SAMPLES / 2
	@test pi * (radius - _EX_SAMPLES)^2 <= length(disc) <= pi * (radius + _EX_SAMPLES)^2
	for axis in eachindex(centre)
		@test sum(d -> d[axis] - 0.5, disc) / length(disc) ≈ centre[axis] atol = _EX_SAMPLES
		@test minimum(p -> p[axis], square) < centre[axis] < maximum(p -> p[axis], square)
	end
end

_EX_GS && @testset "printed colour bars: opacity, smooth steps, stop positions" for format in ("pdf", "eps")
	# From transparent (bottom) to red: the green channel is the white page behind the bar.
	thickness = 60
	fade = Plot(heatmap(z = [0 1; 0 1], colorscale = [[0, "rgba(0,0,255,0)"], [1, "rgba(255,0,0,1)"]], colorbar = attr(; thickness, len = 1, outlinewidth = 0)),
		Layout(width = 500, height = 500, plot_bgcolor = "white", paper_bgcolor = "rgba(255,255,255,0.6)"))
	px = _ex_printed(fade, format)
	tinted = [c[1] > c[2] for c in eachcol(px[:, :, size(px, 3) ÷ 2])]
	right = findlast(tinted)
	left = findprev(!, tinted, right) + 1
	@test (right - left + 1) / _EX_SAMPLES ≈ thickness atol = 1
	green = px[2, (left + right) ÷ 2, :]
	# Exclude the rasterised edge on each end. Each gradient step spans
	# at most two channel levels (_FLATTEN_COLORBAR_GRADIENTS_JS). Both
	# the sampled pixel and the reference endpoints are quantised.
	step = 2
	rows = (findfirst(<(_EX_WHITE), green) + _EX_SAMPLES):(findlast(<(_EX_WHITE), green) - _EX_SAMPLES)
	line = range(green[first(rows)], green[last(rows)]; length = length(rows))
	@test length(rows) >= _EX_WHITE && first(line) < last(line)
	@test maximum(abs.(green[rows] .- line)) <= 2 * step
	# A narrow band keeps its place and its width.
	start, stop = 0.5004, 0.5032
	grey = "#d0d0d0"
	band = [[0, grey], [start, grey], [start, "red"], [stop, "red"], [stop, grey], [1, grey]]
	for (orientation, dims) in (("v", (width = 300, height = 1400)), ("h", (width = 1400, height = 300)))
		bar_width = 35
		px = _ex_printed(Plot(heatmap(z = [0 1; 0 1], colorscale = band, colorbar = attr(; thickness = bar_width, len = 1, orientation)), Layout(; dims...)), format)
		along = orientation == "v" ? reverse(px; dims = 3) : permutedims(px, (1, 3, 2))
		red = _ex_red(along)
		across = findall(vec(any(red; dims = 2)))
		# Allow a CSS pixel at each outlined edge.
		@test abs(length(across) / _EX_SAMPLES - bar_width) <= 2
		middle = across[length(across) ÷ 2]
		background = parse(Int, grey[2:3]; base = 16)
		bar = findall(red[middle, :] .| (abs.(along[2, middle, :] .- background) .<= 1))
		place(i) = (i - first(bar) + 0.5) / length(bar)
		reds = findall(red[middle, :])
		@test abs(place(first(reds)) - start) * length(bar) <= _EX_SAMPLES
		@test abs(place(last(reds)) - stop) * length(bar) <= _EX_SAMPLES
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

# Pause a draw in the real export window. The caller either releases it after
# interrupting Julia or checks that savefig times out and retires this window.
# With page timers disabled only the Electron main process can time it out.
function _ex_pause_draw(; page_timers = true)
	ec, app, win, _ = PlotlySupply._ensure_export_window()
	PlotlySupply._ec_run(ec, win, """
		(function () {
		    const pending = new Promise((_, reject) => { window.releaseDraw = reject; });
		    Plotly.toImage = Plotly.newPlot = () => pending;
		    if (!$page_timers) window.setTimeout = () => {};
		    return true;
		})()
		""")
	return ec, app, win
end

# The renderer accepts deadlines in whole milliseconds. A paused draw must
# expire even with the smallest positive deadline expressible by its timer.
const _EX_TIMER_TICK_S = 1 / 1000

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
		keep = joinpath(dir, "keep.png")
		write(keep, "sentinel")
		for bad in ((width = 0.1, units = :in), (height = NaN,), (width = 20000, height = 20000), (scale = "2",),
				(dpi = 300, scale = 2), (dpi = 0,), (units = :furlong,), (timeout = 0,), (fonts = :type3,),
				(background = "notacolour",), (background = "url(javascript:alert(1))",), (unknown_option = 1,))
			@test_throws ArgumentError savefig(keep, p; bad...)
		end
		_ex_pause_draw()
		@test_throws "timeout" savefig(p, keep; timeout = _EX_TIMER_TICK_S)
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
	_ex_pause_draw()
	err = _ex_err(() -> savefig(small; format = "pdf", timeout = _EX_TIMER_TICK_S))
	@test err isa ErrorException && occursin("timeout", lowercase(err.msg))
	@test startswith(String(savefig(small; format = "pdf")[1:5]), "%PDF-")
	_ex_pause_draw(; page_timers = false)
	err = _ex_err(() -> savefig(small; format = "png", timeout = _EX_TIMER_TICK_S))
	@test err isa ErrorException && occursin("timeout", lowercase(err.msg))
	@test occursin("AFTER", String(savefig(small; format = "svg")))
	ec, app, win = _ex_pause_draw()
	try
		_interrupt_request(app) do
			savefig(small; format = "png")
		end
	finally
		PlotlySupply._ec_run(ec, win, "window.releaseDraw(new Error('interrupted draw'))")
	end
	@test occursin("AFTER", String(savefig(small; format = "svg")))
	@test PlotlySupply._ec_owed(app) == 0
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
			# Plotly serialises path and tick coordinates to hundredths of a pixel.
			expected = p0 .+ (values .- v0) .* ((p1 - p0) / (v1 - v0))
			@test maximum(abs.(at .- expected)) <= 2 / 100
		end
	end
	@test startswith(String(savefig(fig; format = "pdf")[1:5]), "%PDF-")
end

@testset "every line of many parallel coordinates is drawn" begin
	# plotly.js draws 5000 lines per frame (parcoords/lines.js). Only
	# the second batch crosses the upper half between the axes.
	batch = 5000
	values = [zeros(batch); ones(batch)]
	fig = plot_parcoords(["a" => values, "b" => values]; width = 400, height = 300)
	w, h, channels, pixels = PlotlySupply._png_decode(savefig(fig; format = "png", scale = 1))
	column = reshape(pixels, channels, w, h)[1:3, w ÷ 2, :]
	@test any(column[:, 1:h÷2] .!= column[:, 1])
	@test any(column[:, h÷2+1:end] .!= column[:, end])
end

@testset "long lines are drawn in pieces that join" begin
	# cutLongLines splits a path starting at 5000 vertices.
	boundary = 5000
	drawn = _EX_JSON.parse(PlotlySupply._with_export_window((ec, app, win, divid) -> PlotlySupply._ec_run(ec, win, """
		(() => {
			$(PlotlySupply._CUT_LONG_LINES_JS)
			const line = (n, look) => '<path class="js-line" d="M0,3' + Array.from({length: n - 1}, (_, i) => i % 2 ? 'H' + (i + 1) : 'L' + (i + 1) + ',3').join('') + '" style="' + look + '"/>';
			const look = 'stroke: red; stroke-opacity: 0.5; stroke-dasharray: 9px, 9px; opacity: 1;';
			const page = new DOMParser().parseFromString('<svg xmlns="http://www.w3.org/2000/svg">' + cutLongLines(line($boundary, look)) + '</svg>', 'image/svg+xml');
			const short = line($boundary - 1, look);
			return JSON.stringify({short: cutLongLines(short) === short, group: page.querySelector('g').getAttribute('style'),
				pieces: [...page.querySelectorAll('path')].map(p => [p.getAttribute('d').split('L').map(v => parseFloat(v.replace('M', ''))), p.getAttribute('style')])});
		})()
	""")))
	@test drawn["short"] && drawn["group"] == "opacity: 0.5;"
	xs = [Int.(piece[1]) for piece in drawn["pieces"]]
	@test reduce(union, xs) == 0:boundary-1 && all(last(a) == first(b) + 1 for (a, b) in zip(xs, xs[2:end]))   # one shared segment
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
