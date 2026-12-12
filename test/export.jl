using Test, PlotlySupply
using PlotlySupply: PlotlyBase
using Base64
isdefined(@__MODULE__, :_PLOTLYSUPPLY_TESTUTILS) || include("testutils.jl")

# savefig: every format exported once by the live (hidden Electron) renderer,
# plus the option, file and document checks that need no renderer.

const _EX_JSON = PlotlyBase.JSON

_ex_err(f) = try
	f()
	nothing
catch err
	err
end

# Bytes as text for regex searches (non-ASCII bytes become '?').
_ex_ascii(bytes) = String(map(b -> b < 0x80 ? b : UInt8('?'), bytes))
_ex_u32(b, i) = Int(ntoh(reinterpret(UInt32, b[i:(i + 3)])[1]))
_ex_png_size(png) = (_ex_u32(png, 17), _ex_u32(png, 21))

function _ex_png_chunk(png, kind)
	i = 9
	while i + 7 <= length(png)
		len = _ex_u32(png, i)
		String(png[(i + 4):(i + 7)]) == kind && return png[(i + 8):(i + 7 + len)]
		i += 12 + len
	end
	return nothing
end

function _ex_page_size(pdf)
	b = parse.(Float64, split(match(r"/MediaBox\s*\[([^\]]*)\]", _ex_ascii(pdf)).captures[1]))
	return (b[3] - b[1], b[4] - b[2])
end

# First-IFD tags of a little-endian TIFF (tag => (type, count, value)) and its
# X resolution.
function _ex_tiff(bytes)
	u16(i) = Int(bytes[i]) | Int(bytes[i + 1]) << 8
	u32(i) = u16(i) | u16(i + 2) << 16
	@assert bytes[1:4] == UInt8['I', 'I', 42, 0]
	ifd = u32(5)
	tags = Dict(u16(ifd + 3 + 12k) => (u16(ifd + 5 + 12k), u32(ifd + 7 + 12k), u32(ifd + 11 + 12k))
		for k in 0:(u16(ifd + 1) - 1))
	return tags, u32(tags[282][3] + 1) / u32(tags[282][3] + 5)
end

_ex_has_gs() = PlotlySupply._ghostscript_available()

# MathJax glyph sets used by an SVG ("LATINMODERNMAIN" for href="#LATINMODERNMAIN-3B1").
_ex_glyph_sets(svg) = sort!(unique(m.captures[1] for m in eachmatch(r"href=\"#([A-Z]+)-[0-9A-F]+\"", svg)))

function _ex_heatmap()
	fig = plot_heatmap(collect(1.0:5), collect(1.0:4), [Float64(i * j) for i in 1:5, j in 1:4]; title = "HEATTITLE")
	relayout!(fig; width = 400, height = 300)
	return fig
end

@testset "SVG automatic legend uses the visible equal-aspect axes" begin
	function geometry(fig, width, height)
		svg = String(savefig(fig; format = "svg", width, height))
		axes = match(r"<g class=\"xy\"[^>]*transform=\"translate\(([^,]+),([^)]+)\)\"", svg)
		clip = match(r"<clipPath class=\"plotclip\"[^>]*><rect height=\"([^\"]+)\" width=\"([^\"]+)\"", svg)
		legend = match(r"<g class=\"legend\"[^>]*transform=\"translate\(([^,]+),([^)]+)\)\"[^>]*>\s*<rect class=\"bg\"[^>]*width=\"([^\"]+)\"[^>]* x=\"([^\"]+)\"", svg)
		x, y = parse.(Float64, axes.captures)
		h, w = parse.(Float64, clip.captures)
		lx, ly, lw, inset = parse.(Float64, legend.captures)
		# The rectangle is inset by half the border stroke on both edges.
		return (x, y, w, h), (lx, ly, lw + 2 * inset)
	end
	z = cis.(range(0, 2pi; length = 40)) .* range(1, 1.3; length = 40)
	fig = plot_complex(z; legend = "z")
	for (w, h) in ((700, 300), (300, 700))
		(x, y, wid, hei), (lx, ly, lw) = geometry(fig, w, h)
		box = fig.layout.fields[:legend]
		@test isapprox(lx + lw - x, box[:x] * wid; atol = 0.5)
		@test isapprox(ly - y, (1 - box[:y]) * hei; atol = 0.5)
	end
	# Explicitly selecting the very same corner keeps the paper placement.
	set_legend!(fig; position = :topright)
	plot_complex!(fig, 0.5 .* z; legend = "w")
	(x, _, wid, _), (lx, _, lw) = geometry(fig, 700, 300)
	@test lx + lw > x + wid

	raw = plot_scatter(real.(z), imag.(z); equalar = true, legend = "z")
	relayout!(raw; legend_x = 0.12)
	(x, _, _, _), (lx, _, lw) = geometry(raw, 700, 300)
	@test lx + lw < x

	scatter = plot_scatter(real.(z), imag.(z); legend = "z")
	@test !occursin("plotlysupply:legendaxes", String(savefig(scatter; format = "json")))
	axis_equal!(scatter)
	@test occursin("plotlysupply:legendaxes", String(savefig(scatter; format = "json")))
	(x, _, wid, _), (lx, _, lw) = geometry(scatter, 700, 300)
	@test isapprox(lx + lw - x, scatter.layout.fields[:legend][:x] * wid; atol = 0.5)
end

@testset "savefig: Plotly.js readiness uses the export timeout" begin
	PS = PlotlySupply
	p = plot_scatter(1:2, 1:2)
	prepared = PS._prepare_savefig(p, "svg", (; timeout = 0.1))
	primary = ErrorException("renderer connection failed")
	# Exercise the normal export path without relying on renderer startup
	# timing. The window opened successfully but cannot report readiness.
	for (run, expected) in (((win, cmd) -> "waiting", nothing),
			((win, cmd) -> throw(primary), primary))
		ec = (Window = (args...; kwargs...) -> :window,
			isopen = win -> true, close = win -> nothing, run = run)
		state = PS._ExportState()
		state.app = :fake
		state.app_backend = ec
		out = IOBuffer()
		err = _ex_err(() -> PS._savefig_prepared(out, p, "svg", prepared; state, ec))
		if expected === nothing
			@test err isa ErrorException && occursin("within 0.1s", err.msg)
		else
			@test err === expected
		end
		@test state.window === nothing && isempty(state.pending_windows) && isempty(state.owned_tempdirs)
		@test isempty(take!(out))
	end
end

@testset "savefig: every format from the live renderer" begin
	p = _ex_heatmap()
	before = _EX_JSON.json(p)

	@testset "png: pixels, dpi, scale, default and sized-style sizes" begin
		png = savefig(p; format = "png", width = 3.5, height = 2.5, units = :in, dpi = 300)
		@test png[1:8] == UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
		@test _ex_png_size(png) == (1050, 750)
		phys = _ex_png_chunk(png, "pHYs")
		@test _ex_u32(phys, 1) == _ex_u32(phys, 5) == round(Int, 300 / 0.0254) && phys[9] == 0x01
		# No layout size: 700 x 500 px; `scale` multiplies the pixels.
		@test _ex_png_size(savefig(Plot(); format = "png", scale = 2)) == (1400, 1000)
		# A figure made under a sized journal style exports at 300 dpi.
		ieee = with_style(() -> plot_scatter(1:10, sin.(1:10); xlabel = "x"), :ieee)
		w, h = ieee.layout[:width], ieee.layout[:height]
		sized = savefig(ieee; format = "png")
		@test _ex_png_size(sized) == (round(Int, w * 300 / 96), round(Int, h * 300 / 96))
		@test _ex_u32(_ex_png_chunk(sized, "pHYs"), 1) == round(Int, 300 / 0.0254)
	end

	@testset "jpeg records its dpi" begin
		jpeg = savefig(p; format = "jpeg", width = 88, height = 25, units = :mm, dpi = 600)
		@test jpeg[1:2] == UInt8[0xff, 0xd8] && jpeg[7:11] == collect(codeunits("JFIF\0"))
		@test jpeg[14:18] == UInt8[0x01, 0x02, 0x58, 0x02, 0x58]   # dots per inch, 600 x 600
	end

	@testset "tiff: LZW RGB at 300 dpi by default" begin
		tags, xres = _ex_tiff(savefig(p; format = "tiff"))
		@test (tags[256][3], tags[257][3], xres) == (1250, 938, 300.0)   # 400 x 300 px at 300/96
		@test tags[259][3] == 5 && tags[296][3] == 2 && tags[277][3] == 3   # LZW, inch, RGB
	end

	@testset "svg: physical units, transparent background, stable bytes" begin
		svg = String(savefig(p; format = "svg", width = 88, height = 66, units = :mm, background = :transparent))
		root = match(r"<svg\b[^>]*>", svg).match
		@test occursin("width=\"88mm\" height=\"66mm\"", root)
		@test occursin("HEATTITLE", svg)
		@test occursin("defs-000000", svg)          # no random plotly.js id
		paper = match(r"<rect\b[^>]*\bstyle=\"([^\"]*)\"[^>]*>", svg)
		@test occursin("fill-opacity: 0;", paper.captures[1])
		# Another figure (with math) in between changes nothing: the renderer
		# starts clean and the bytes are deterministic.
		math = String(savefig(plot_scatter(1:3, 1:3; title = raw"$\alpha^2$ OTHERTITLE"); format = "svg"))
		@test "LATINMODERNMAIN" in _ex_glyph_sets(math)
		again = String(savefig(p; format = "svg", width = 88, height = 66, units = :mm, background = :transparent))
		@test again == svg
		# DPI affects raster outputs only, even below 1 px at this figure size.
		lowdpi = String(savefig(p; format = "svg", width = 88, height = 66, units = :mm,
			dpi = 0.1, background = :transparent))
		@test lowdpi == svg
		@test !occursin("OTHERTITLE", again)
	end

	@testset "pdf: exact page, no dates, flat heatmap cells" begin
		pdf = savefig(p; format = "pdf", width = 8.3, height = 6, units = :cm)
		@test String(pdf[1:5]) == "%PDF-"
		pw, ph = _ex_page_size(pdf)
		@test abs(pw - 8.3 / 2.54 * 72) < 0.01 && abs(ph - 6 / 2.54 * 72) < 0.01
		@test !occursin("/CreationDate", _ex_ascii(pdf))
		@test savefig(p; format = "pdf", width = 8.3, height = 6, units = :cm) == pdf
		# Unsmoothed heatmap cells are enlarged by a whole factor so no PDF
		# viewer blurs them; strokes stay opaque and at least 1 px wide.
		x = range(-2, 2; length = 21)
		field = with_style(() -> plot_heatmap(x, x, [exp(-(a^2 + b^2)) for a in x, b in x]; equalar = true), :ieee)
		text = _ex_ascii(savefig(field; format = "pdf"))
		w, h = only((parse(Int, m[1]), parse(Int, m[2])) for m in eachmatch(r"/Subtype\s*/Image\s*/Width\s+(\d+)\s*/Height\s+(\d+)", text))
		@test w % 21 == 0 && h % 21 == 0 && w >= 84 && h >= 84
		widths = [parse(Float64, m[1]) for m in eachmatch(r"/LW ([0-9.]+)", text)]
		@test !isempty(widths) && minimum(widths) >= 1 - 1e-6
		# fonts = :outline draws text as paths (Ghostscript).
		if _ex_has_gs()
			outlined = savefig(p; format = "pdf", fonts = :outline)
			@test !occursin(r"/Type\s*/Font\b", _ex_ascii(outlined))
		end
	end

	@testset "eps: bounding box of the page" begin
		if _ex_has_gs()
			eps = _ex_ascii(savefig(p; format = "eps", width = 336, height = 252))
			@test startswith(eps, "%!PS-Adobe-3.0 EPSF-3.0")
			@test occursin("%%BoundingBox: 0 0 252 189", eps)
		else
			@test_throws ArgumentError savefig(p; format = "eps")
		end
	end

	@testset "3-D scenes are embedded at print resolution" begin
		x = collect(range(-2, 2; length = 30))
		svg = String(savefig(plot_surface(x, x, [exp(-a^2 - b^2) for a in x, b in x]); format = "svg"))
		img = match(r"<image\b[^>]*>", svg).match
		drawn = parse(Float64, match(r"\bwidth=\"([0-9.]+)\"", img)[1])
		raster = base64decode(match(r"base64,([^\"]+)\"", img)[1])
		@test _ex_png_size(raster)[1] / (drawn / 96) >= 384 * 0.99   # pixels per inch
	end

	@testset "several files in one call" begin
		mktempdir() do dir
			names = [joinpath(dir, "f.pdf"), joinpath(dir, "f.json")]
			@test savefig(p, names; width = 3.5, height = 2.5, units = :in) == names
			@test abs(_ex_page_size(read(names[1]))[1] - 252) < 0.01
			@test read(names[2]) == savefig(p; format = "json")   # documents ignore the size
		end
	end

	# The package invariant: exporting never changes the figure.
	@test _EX_JSON.json(p) == before
end

@testset "savefig: renderer failures and recovery" begin
	err = _ex_err(() -> savefig(plot_scatter(collect(1.0:50_000), rand(50_000)); format = "png", timeout = 0.001))
	@test err isa ErrorException && occursin("timeout", lowercase(sprint(showerror, err)))
	@test _ex_png_size(savefig(plot_scatter([1.0, 2.0], [1.0, 2.0]); format = "png", width = 300, height = 200)) == (300, 200)
	@test_throws ArgumentError savefig(plot_scatter(1:2, 1:2); format = "png", width = 17_000, height = 17_000)
	# A PDF export that timed out while printing leaves later PDF exports working.
	small = plot_scatter(1:3, 1:3)
	@test startswith(String(savefig(small; format = "pdf")[1:5]), "%PDF-")
	@test_throws ErrorException savefig(plot_scatter(rand(200_000), rand(200_000)); format = "pdf", timeout = 0.05)
	@test startswith(String(savefig(small; format = "pdf")[1:5]), "%PDF-")

	# An export interrupted while it draws leaves nothing behind for the next one.
	big = plot_scatter(collect(1.0:60_000.0), rand(60_000); mode = "markers")
	task = @async savefig(big; format = "png")
	@test timedwait(() -> islocked(PlotlySupply._EXPORT_STATE.app.comm_lock), 60.0) === :ok
	sleep(0.4)
	istaskdone(task) || schedule(task, InterruptException(); error = true)
	_ex_err(() -> fetch(task))
	@test occursin("AFTERINTERRUPT", String(savefig(plot_scatter(1:3, [1.0, 3.0, 2.0]; title = "AFTERINTERRUPT"); format = "svg")))

	# A render asset removed by a temp cleaner is rebuilt.
	rm(dirname(PlotlySupply._plotlyjs_render_asset_path()); recursive = true)
	@test occursin("Plotly", String(savefig(plot_scatter(1:3, 1:3); format = "html")))
	lock(() -> PlotlySupply._retire_export_window_locked!(PlotlySupply._EXPORT_STATE; throw_errors = true),
		PlotlySupply._EXPORT_STATE.lock)
	@test occursin("AFTERCLEAN", String(savefig(plot_scatter(1:3, [3, 1, 2]; title = "AFTERCLEAN"); format = "svg")))
end

@testset "Ghostscript shutdown escalates on Unix" begin
	if !Sys.iswindows()
		mktempdir() do dir
			program = joinpath(dir, "gs")
			source = joinpath(dir, "input.pdf")
			target = joinpath(dir, "output.eps")
			write(program, "#!/bin/sh\nexec /bin/sleep 120\n")
			chmod(program, 0o700)
			write(source, "fixture")
			err = withenv("PATH" => dir) do
				_ex_err(() -> PlotlySupply._pdf_to_eps(source, target; timeout_s = 0.1))
			end
			@test err isa ErrorException && occursin("Ghostscript did not finish", err.msg)
			@test !isfile(target)

			ready = joinpath(dir, "started")
			script = raw"""
				trap '' TERM
				printf started > "$1"
				exec /bin/sleep 120
				"""
			child = run(ignorestatus(`/bin/sh -c $script ghostscript-fixture $ready`); wait = false)
			try
				# Start shutdown after the child has installed its TERM disposition.
				@test timedwait(() -> isfile(ready), 30.0) === :ok
				@test process_running(child)
				PlotlySupply._stop_ghostscript!(child)
				@test process_exited(child)
				@test child.termsignal == Base.SIGKILL
			finally
				process_running(child) && kill(child, Base.SIGKILL)
				wait(child)
			end
		end
	end
end

# Ghostscript keeps scratch files in TEMP/TMP/TMPDIR (`_te*.tmp` on Windows)
# and removes them when it exits; a run stopped at its timeout leaves them.
# It writes them in the capture's private directory, which savefig removes.
@testset "a stopped Ghostscript leaves no scratch files in the temporary directory" begin
	if _ex_has_gs()
		x = collect(range(0, 1; length = 200_000))
		# Ghostscript takes about 13 s (eps2write) and 21 s (pdfwrite) on this page.
		page = savefig(plot_scatter(x, sin.(4000 .* x); mode = "markers"); format = "pdf")
		mktempdir() do dir
			usertemp = mkpath(joinpath(dir, "temp"))
			for (ext, convert) in (("eps", PlotlySupply._pdf_to_eps), ("pdf", PlotlySupply._pdf_outline_text))
				capture = mkpath(joinpath(dir, "capture-" * ext))
				source = joinpath(capture, "page.pdf")
				write(source, page)
				err = withenv("TMP" => usertemp, "TEMP" => usertemp, "TMPDIR" => usertemp) do
					_ex_err(() -> convert(source, joinpath(capture, "output." * ext); timeout_s = 1.0))
				end
				@test err isa ErrorException && occursin("Ghostscript did not finish", err.msg)
				@test isempty(readdir(usertemp))
			end
		end
	end
end

# A PDF draws colorbars as flat bands that overlap by 0.3 px. A translucent
# band drawn over that overlap composites twice there: Ghostscript's raster of
# such a bar stepped by up to 96 (one opacity) and 130 (varying opacity)
# levels at the band edges, where the smooth bar steps by at most 4.
@testset "savefig: translucent colorbars print without band-edge lines" begin
	if _ex_has_gs()
		# The pixels (3 x width x height) of a binary PPM written by Ghostscript.
		function ppm_pixels(bytes)
			fields, i = String[], 1
			while length(fields) < 4
				while isspace(Char(bytes[i])); i += 1; end
				if bytes[i] == UInt8('#')                   # a comment line
					while bytes[i] != 0x0a; i += 1; end
					continue
				end
				j = i
				while !isspace(Char(bytes[j])); j += 1; end
				push!(fields, String(bytes[i:(j - 1)]))
				i = j
			end
			w, h = parse(Int, fields[2]), parse(Int, fields[3])
			return Int.(reshape(bytes[(i + 1):(i + 3w * h)], 3, w, h))
		end
		gs = PlotlySupply._ghostscript_command()
		z = [Float64(i + j) for i in 1:20, j in 1:20]
		layout = Layout(width = 500, height = 500, plot_bgcolor = "white", paper_bgcolor = "white")
		for colorscale in ([[0, "rgba(0,0,255,0.25)"], [1, "rgba(255,0,0,0.25)"]],
				[[0, "rgba(0,0,255,0)"], [1, "rgba(255,0,0,1)"]])
			fig = plot(heatmap(z = z, colorscale = colorscale, colorbar = attr(thickness = 60, len = 1)), layout)
			mktempdir() do dir
				pdf, ppm = joinpath(dir, "bar.pdf"), joinpath(dir, "bar.ppm")
				write(pdf, savefig(fig; format = "pdf"))
				run(`$gs -q -dSAFER -dBATCH -dNOPAUSE -sDEVICE=ppmraw -r192 -sOutputFile=$ppm $pdf`)
				px = ppm_pixels(read(ppm))
				_, W, H = size(px)
				tinted(x, y) = maximum(px[:, x, y]) - minimum(px[:, x, y]) > 20
				# The colorbar is the rightmost tinted run of the middle row.
				x = W
				while !tinted(x, H ÷ 2); x -= 1; end
				right = x
				while tinted(x - 1, H ÷ 2); x -= 1; end
				@test right - x >= 100                     # 60 CSS px at 2 px per CSS px
				col = (x + right) ÷ 2
				rows = [y for y in 1:H if tinted(col, y)]
				shades = [sum(px[:, col, y]) for y in (first(rows) + 2):(last(rows) - 2)]
				@test length(shades) > 600
				@test maximum(abs.(diff(shades))) <= 16
			end
		end
	end
end

@testset "savefig: the MathJax font reaches exports" begin
	previous = get_default_mathtext()
	try
		set_default_mathtext!(; font = "gyre-termes")
		svg = String(savefig(plot_scatter(1:3, 1:3; title = raw"$\lambda$"); format = "svg"))
		@test !isempty(_ex_glyph_sets(svg)) && all(startswith("GYRETERMES"), _ex_glyph_sets(svg))
		@test occursin("SVG: {font: \"Gyre-Termes\"}", String(savefig(plot_scatter(1:3, 1:3; title = raw"$x$"); format = "html")))
	finally
		set_default_mathtext!(previous.enabled; size = previous.size, font = previous.font,
			inherit_text_font = previous.inherit_text_font)
	end
end

@testset "savefig: html and json documents" begin
	hostile = "</script><script>window.__pwned = 1</script><!--<script>"
	p = Plot(scatter(x = [1.0, NaN, 3.0], y = [1.0, Inf, -Inf], name = hostile),
		Layout(title = hostile, width = 400, height = 300))
	page = String(savefig(p; format = "html"))
	library = PlotlySupply._compatible_plotlyjs_inline_script()
	@test occursin("<!DOCTYPE html>", page) && count(library, page) == 1   # plotly.js inline: works offline
	html = replace(page, library => "")
	@test !occursin("__pwned = 1</script>", html) && !occursin("<!--<script>", html)
	@test !occursin("NaN", html) && !occursin("Infinity", html)
	@test occursin("width:400.0px", html) && occursin("height:300.0px", html)
	@test !occursin("MathJax.js", html)                    # no math, no MathJax
	@test occursin("mathjax/2.7.9/MathJax.js", String(savefig(plot_scatter(1:3, 1:3; xlabel = raw"$x^2$"); format = "html")))
	@test occursin("rgba(0,0,0,0)", String(savefig(p; format = "html", background = :transparent)))
	framed = plot_scatter(1:3, 1:3)
	push!(framed.frames, PlotlyBase.frame(name = "f1", data = [attr(y = [3.0, 2.0, 1.0])]))
	@test occursin("Plotly.addFrames", String(savefig(framed; format = "html")))

	# JSON: the figure's json(), non-finite numbers as null.
	q = plot_scatter(1:3, [1.0, NaN, Inf])
	text = String(savefig(q; format = :json))
	@test text == json(q) == string(q)
	@test _EX_JSON.parse(text)["data"][1]["y"] == [1.0, nothing, nothing]
	@test _EX_JSON.parse(json(q, 2)) == _EX_JSON.parse(text)
	@test occursin("null", repr(MIME("application/vnd.plotly.v1+json"), q))
	coloured = _EX_JSON.parse(String(savefig(q; format = "json", background = "#123456")))
	@test coloured["layout"]["paper_bgcolor"] == "#123456" && !haskey(q.layout.fields, :paper_bgcolor)
	# The text/html display holds the same null-safe data.
	shown = sprint(show, MIME"text/html"(), q)
	@test _EX_JSON.parse(match(r"Plotly\.newPlot\(\s*'[^']+',\s*(\[.*?\]),\n", shown)[1]) == _EX_JSON.parse(text)["data"]
	sf = subplots(1, 2; sync = false)
	plot_scatter!(sf, 1:3, [1, NaN, 3])
	@test json(sf) == json(sf.plot) && occursin("null", json(sf))
	mktempdir() do dir
		path = joinpath(dir, "a.json")
		@test savejson(q, path) === q && read(path, String) == text
		@test_throws ArgumentError savejson(q, joinpath(dir, "a.txt"))
	end
end

@testset "savefig: bytes, IO and atomic files agree" begin
	p = plot_scatter(1:3, [1, 4, 2]; title = "Output")
	sync = SyncPlot(p, nothing, nothing, "headless")
	mktempdir() do dir
		for format in (:json, :html, :svg)
			bytes = savefig(sync; format)
			io = IOBuffer()
			@test savefig(io, p; format) === nothing
			@test take!(io) == bytes
			path = joinpath(dir, "figure." * String(format))
			@test savefig(p, path) == path
			@test read(path) == bytes
		end
	end
end

@testset "savefig: options are validated before anything is written" begin
	p = plot_scatter(1:3, [1.0, 3.0, 2.0])
	mktempdir() do dir
		target = joinpath(dir, "existing.png")
		write(target, "sentinel")
		current_window = PlotlySupply._EXPORT_STATE.window
		for bad in ((width = 9,), (width = 0.1, units = :in), (height = -1,), (height = NaN,), (width = true,),
				(width = 1e20,), (height = 65535.5,), (width = 20000, height = 20000), (scale = 1e6,),
				(scale = "2",), (dpi = 300, scale = 2), (dpi = 0,), (units = "in",), (units = :furlong,),
				(deterministic = 1,), (timeout = 0,), (timeout = Inf,), (background = "notacolour",),
				(background = "url(javascript:alert(1))",), (background = "rgb(+, ., 1e)",),
				(background = "rgba(0,1e309,0,.5)",), (fonts = :type3,), (unknown_option = 1,))
			@test_throws ArgumentError savefig(target, p; bad...)
		end
		@test_throws ArgumentError savefig(p; format = "bmp")
		@test_throws ArgumentError savefig(p; format = 3)
		@test_throws ArgumentError savefig(IOBuffer(), p; format = false)
		@test_throws ArgumentError savefig(target, p; format = 1.5)
		@test_throws ArgumentError savefig(p, [target, joinpath(dir, "out.json")]; width = 1e20)
		@test read(target, String) == "sentinel" && readdir(dir) == ["existing.png"]
		@test PlotlySupply._EXPORT_STATE.window === current_window
		@test PlotlySupply._raster_pixels(65535.49, 1) == 65535

		# Check file metadata limits from the effective DPI before drawing.
		@test_throws ArgumentError PlotlySupply._prepare_savefig(p, "png",
			(; width = 10_000, height = 10_000, dpi = 0.01))
		@test_throws ArgumentError PlotlySupply._prepare_savefig(p, "tiff",
			(; width = 10, height = 10, scale = 700))
		@test_throws ArgumentError PlotlySupply._prepare_savefig(p, "tiff",
			(; width = 300_000, height = 300_000, dpi = 0.0004))
		for background in ("RGBA(100%,0%,5%,.5)", "hsl(240,100%,50%)", "hsv(240,100%,50%)")
			doc = _EX_JSON.parse(String(savefig(p; format = :json, background)))
			@test doc["layout"]["paper_bgcolor"] == background
		end
		# Without Ghostscript, EPS and outlined PDF text are refused up front.
		withenv("PATH" => dir) do
			@test occursin("EPS", _ex_err(() -> savefig(p; format = :eps)).msg)
			@test occursin("outline", _ex_err(() -> savefig(p; format = :pdf, fonts = :outline)).msg)
		end
	end
end

@testset "savefig: files" begin
	p = plot_scatter(1:3, [1.0, 3.0, 2.0])
	mktempdir() do dir
		reference = joinpath(dir, "reference.txt")
		write(reference, "x")
		# The format comes from the extension; both argument orders work.
		target = joinpath(dir, "figure.json")
		@test savefig(p, target) == target && savefig(target, p) == target
		@test filemode(target) & 0o777 == filemode(reference) & 0o777
		@test startswith(read(target, String), "{")
		html = joinpath(dir, "sync.html")
		@test savefig(html, SyncPlot(p, nothing, nothing, "headless")) == html && occursin("Plotly", read(html, String))
		@test savefig(subplots(1, 1; sync = false), [joinpath(dir, "sf.json")]) == [joinpath(dir, "sf.json")]
		# An existing file keeps its mode; a symlink keeps pointing at its target.
		chmod(target, 0o640)
		# Windows reports the writable attribute without POSIX group/other bits.
		existing_mode = filemode(target) & 0o777
		savefig(p, target)
		@test filemode(target) & 0o777 == existing_mode
		real = joinpath(dir, "real.json")
		write(real, "old")
		symlink(real, joinpath(dir, "link.json"))
		savefig(p, joinpath(dir, "link.json"))
		@test islink(joinpath(dir, "link.json")) && startswith(read(real, String), "{")
		symlink(joinpath(dir, "loop_b.json"), joinpath(dir, "loop_a.json"))
		symlink(joinpath(dir, "loop_a.json"), joinpath(dir, "loop_b.json"))
		# Destinations that cannot be written are ArgumentErrors.
		for bad in (joinpath(dir, "loop_a.json"), joinpath(dir, "missing", "f.json"), dir, joinpath(dir, "x.bmp"))
			@test_throws ArgumentError savefig(p, bad)
		end
		# A bad list writes none of its files.
		keep = joinpath(dir, "keep.json")
		write(keep, "sentinel")
		for names in (String[], [keep, keep], [keep, joinpath(dir, "missing", "x.json")], [keep, joinpath(dir, "x.bmp")])
			@test_throws ArgumentError savefig(p, names)
		end
		@test_throws ArgumentError savefig(p, [keep]; format = "json")
		@test read(keep, String) == "sentinel"
		@test !any(startswith("jl_"), readdir(dir))   # no temporary file left behind
	end
	# An unwritable directory fails before rendering.
	mktempdir() do dir
		locked = joinpath(dir, "locked")
		mkdir(locked)
		chmod(locked, 0o555)
		try
			enforced = _ex_err(() -> touch(joinpath(locked, "probe"))) !== nothing   # false when running as root
			if enforced
				err = _ex_err(() -> savefig(p, joinpath(locked, "x.png")))
				@test err isa ArgumentError && occursin("cannot write to the destination directory", err.msg)
			end
		finally
			chmod(locked, 0o755)
		end
	end
end

@testset "savefig: symlinked parents and relative file links" begin
	p = plot_scatter(1:2, 1:2)
	mktempdir() do scratch
		nested = mkpath(joinpath(scratch, "nested", "actual"))
		alias = joinpath(scratch, "alias")
		symlink(nested, alias; dir_target = true)

		# Resolving a relative file link uses its actual containing directory.
		intended = joinpath(dirname(nested), "plot.json")
		unrelated = joinpath(scratch, "plot.json")
		write(intended, "original")
		write(unrelated, "sentinel")
		symlink(joinpath("..", "plot.json"), joinpath(nested, "figure.json"))
		via_alias = joinpath(alias, "figure.json")
		@test savefig(p, via_alias) == via_alias
		@test islink(via_alias) && startswith(read(intended, String), "{")
		@test read(unrelated, String) == "sentinel"

		dot_parent = joinpath(alias, "..", "plot.json")
		@test PlotlySupply._resolve_savefig_target(dot_parent) == realpath(dot_parent)

		# Final entries may not exist. Directory aliases still identify the
		# same filename and the entire duplicate batch is rejected.
		direct_new = joinpath(nested, "new.json")
		alias_new = joinpath(alias, "new.json")
		@test_throws ArgumentError savefig(p, [direct_new, alias_new])
		@test !ispath(direct_new)
		before = read(intended)
		@test_throws ArgumentError savefig(p, [intended, via_alias])
		@test read(intended) == before
	end
end

@testset "savefig: distinct output names on the destination filesystem" begin
	p = Plot(scatter(x = [1, 2], y = [1, 2]))
	mktempdir() do d
		control = joinpath(d, "PLOTLY-CASE-PROBE")
		write(control, "probe")
		case_insensitive = isfile(joinpath(d, "plotly-case-probe"))
		rm(control)

		upper, lower = joinpath(d, "Publication.out"), joinpath(d, "publication.out")
		html, jsonfile = joinpath(d, "figure.html"), joinpath(d, "figure.json")
		symlink(basename(upper), html)
		symlink(basename(lower), jsonfile)
		if case_insensitive
			# Both destinations are absent, but the second rename would
			# overwrite the first output on this filesystem.
			@test_throws ArgumentError savefig(p, [html, jsonfile])
			@test Set(readdir(d)) == Set([basename(html), basename(jsonfile)])
			@test !ispath(upper) && !ispath(lower)
			write(upper, "preserve me")
			@test_throws ArgumentError savefig(p, [html, jsonfile])
			@test read(upper, String) == "preserve me"
			@test length(readdir(d)) == 3
		else
			@test savefig(p, [html, jsonfile]) == [html, jsonfile]
			@test startswith(read(upper, String), "<!DOCTYPE html>")
			@test startswith(read(lower, String), "{")
			# realpath also keeps distinct entries with existing targets.
			@test savefig(p, [html, jsonfile]) == [html, jsonfile]
			@test startswith(read(upper, String), "<!DOCTYPE html>")
			@test startswith(read(lower, String), "{")
		end
	end
end

@testset "savefig: round-2 export behaviour" begin
	# A figure made without a style is exported at 700 x 500 px, also inside with_style.
	plain = plot_scatter(1:3, 1:3)
	@test _ex_png_size(with_style(() -> savefig(plain; format = "png"), :ieee)) == (700, 500)
	# SVG and raster files refuse XML-incompatible text in the drawing.
	mktempdir() do dir
		bad = plot_scatter(1:3, 1:3; xlabel = "\e[31mred\e[0m")
		before = _EX_JSON.json(bad)
		for fmt in ("svg", "png")
			path = joinpath(dir, "f.$fmt")
			err = _ex_err(() -> savefig(bad, path))
			@test err isa ArgumentError && startswith(err.msg, "savefig:") && !isfile(path)
		end
		@test occursin("U+001B", _ex_err(() -> savefig(bad; format = "svg")).msg)
		@test startswith(String(savefig(bad; format = "pdf")[1:5]), "%PDF") && _EX_JSON.json(bad) == before
		for (label, code) in (("Back\bspace", "0008"), ("Line\fFeed", "000C"), ("F\ufffe", "FFFE"))
			invalid = plot_scatter(1:3, 1:3; xlabel = label)
			for fmt in (:svg, :png)
				err = _ex_err(() -> savefig(invalid; format = fmt))
				@test err isa ArgumentError && occursin("U+$code", err.msg)
			end
		end
		# The static drawing does not contain hover-only text or unused data.
		data = Plot(scatter(x = 1:3, y = 1:3, mode = "markers",
			hovertext = ["not drawn\x01", "", ""], customdata = ["datum\x02", "", ""]))
		@test occursin("<svg", String(savefig(data; format = :svg)))
		@test _ex_png_size(savefig(data; format = :png)) == (700, 500)
		restyle!(data, 1; mode = "markers+text", texttemplate = "%{customdata}")
		err = _ex_err(() -> savefig(data; format = :svg))
		@test err isa ArgumentError && occursin("U+0002", err.msg)
	end
	@test occursin("中文", String(savefig(plot_scatter(1:3, 1:3; xlabel = raw"\b" * "a\tb", title = "µ, 中文 😀"); format = "svg")))
	# Repeated exports of a 2-D journal grid with math are byte-identical.
	xs = collect(range(-2, 2; length = 21)); ys = collect(range(-1, 1; length = 11))
	U = [exp(-x^2 - 3y^2) for x in xs, y in ys]
	grid = with_style(:nature) do
		s = subplots(1, 2; sync = false)
		plot_scatter!(s, 1:10, sin.(1:10); row = 1, col = 1, xlabel = raw"$t$", legend = "u")
		plot_heatmap!(s, xs, ys, U; row = 1, col = 2, colorbar_title = raw"$|E|$")
		panel_labels!(s)
		s
	end
	first_png = savefig(grid; format = "png")
	savefig(plot_scatter(1:3, 1:3); format = "svg")
	@test savefig(grid; format = "png") == first_png
	for fmt in ("pdf", "json")
		@test savefig(grid; format = fmt) == savefig(grid; format = fmt)
	end
	# A legend frame keeps its width and opacity in a PDF.
	framed = plot_scatter(1:10, (1:10) .^ 2; legend = "series")
	set_legend!(framed; borderwidth = 1, bordercolor = "black")
	pdf = _ex_ascii(savefig(framed; format = "pdf"))
	widths = [parse(Float64, m.captures[1]) for m in eachmatch(r"/LW ([0-9.]+)", pdf)]
	@test !isempty(widths) && minimum(widths) >= 1 - 1e-6
	@test all(m -> parse(Float64, m.captures[1]) == 1.0, eachmatch(r"/CA ([0-9.]+)", pdf))
	# An over-full 1 x 3 journal figure still exports, keeping plotly's least plot height.
	xx = collect(range(0, 4; length = 20)); yy = collect(range(0, 1; length = 8))
	full = with_style(:elsevier) do
		sf = subplots(1, 3; sync = false)
		plot_scatter!(sf, 1:12, sin.(1:12); row = 1, col = 1)
		title!(sf, "Convergence of the mixed method on the unit square"; row = 1, col = 1)
		plot_heatmap!(sf, xx, yy, [sin(3a) * cos(2b) for a in xx, b in yy]; row = 1, col = 2, equalar = true, colorbar_title = "I")
		plot_scatter!(sf, 1:12, cos.(1:12); row = 1, col = 3)
		xlabel!(sf, "normalised propagation distance along the guide (mm)"; row = 1, col = 3)
		panel_labels!(sf)
		sf
	end
	@test occursin("<svg", String(savefig(full; format = "svg")))
	doc = _EX_JSON.parse(String(savefig(full; format = "json")))["layout"]
	@test doc["height"] - doc["margin"]["t"] - doc["margin"]["b"] >= 64 - 0.5   # plotly.js minreducedheight
	# An export interrupted while it writes its request leaves the channel usable.
	fig = plot_scatter(1:10, sin.(1:10); title = "R2-INTERRUPT")
	reference = savefig(fig; format = "png")
	task = @async savefig(fig; format = "svg")
	yield()
	istaskdone(task) || schedule(task, InterruptException(); error = true)
	_ex_err(() -> wait(task))
	@test savefig(fig; format = "png") == reference
end
