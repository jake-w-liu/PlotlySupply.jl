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

# A Windows desktop can create directory junctions without the privilege
# required for file symlinks. CI exercises the real file links on every OS.
const _EX_FILE_SYMLINKS = if Sys.iswindows() && get(ENV, "CI", "") != "true"
	mktempdir() do dir
		target = touch(joinpath(dir, "target"))
		try
			symlink(target, joinpath(dir, "link"))
			true
		catch err
			err isa Base.IOError && err.code == Base.UV_EPERM || rethrow()
			false
		end
	end
else
	true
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

@testset "SVG: colours and arrows are drawn as requested" begin
	svg(fig) = String(savefig(fig; format = "svg", width = 300, height = 200))
	strokes(text) = [m[1] for m in eachmatch(r"class=\"js-line\"[^>]*?stroke: ?(rgb\([^)]*\))", text)]
	# A Colors.jl-only name is drawn as the colour it names, and a colorway
	# holding one is kept (plotly.js drew rgb(99, 110, 250) and dropped the
	# whole colorway for the template's).
	way = with_style(PlotStyle(; colorway = ["navyblue", "#d62728"])) do
		plot_scatter([1:3, 1:3], [[1.0, 3.0, 2.0], [2.0, 1.0, 3.0]])
	end
	@test strokes(svg(way)) == ["rgb(0, 0, 128)", "rgb(214, 39, 40)"]
	@test strokes(svg(plot_scatter(1:3, [1.0, 3.0, 2.0]; color = "gray80"))) == ["rgb(204, 204, 204)"]
	@test strokes(svg(plot_scatter(1:3, [1.0, 3.0, 2.0]; color = "red"))) == ["rgb(255, 0, 0)"]
	# arrow! draws its shaft exactly from the start to the end point, with any
	# heads (the shaft of an arrow from x = 2 to x = 8 began 1.5 px after x = 2).
	for head in (:end, :start, :both)
		fig = plot_scatter([0.0, 10.0], [0.0, 1.0]; xrange = (0, 10), yrange = (0, 1), mode = "markers")
		vline!(fig, [2, 8]; color = "#00ff00")
		arrow!(fig, 2, 0.5, 8, 0.5; head, color = "#ff00ff", linewidth = 2)
		text = String(savefig(fig; format = "svg", width = 400, height = 300))
		guides = [parse(Float64, m[1]) for m in eachmatch(r"<path d=\"M([0-9.]+),[0-9.]+L[0-9.]+,[0-9.]+\"[^>]*stroke: rgb\(0, 255, 0\)", text)]
		shaft = match(r"class=\"annotation-arrow-g\"[^>]*><path d=\"M([0-9.]+),[0-9.]+L([0-9.]+),[0-9.]+\"", text)
		@test length(guides) == 2 && shaft !== nothing
		@test isapprox(parse(Float64, shaft[1]), guides[1]; atol = 0.01) && isapprox(parse(Float64, shaft[2]), guides[2]; atol = 0.01)
	end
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
@testset "savefig: printed colorbars retain their opacity and stop positions" begin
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
			return Int16.(reshape(view(bytes, (i + 1):(i + 3w * h)), 3, w, h))
		end
		gs = PlotlySupply._ghostscript_command()
		z = [Float64(i + j) for i in 1:20, j in 1:20]
		# This background is white on the printed page. Making it opaque for
		# EPS triggers a redraw, which replaces the original colorbar nodes.
		layout = Layout(width = 500, height = 500, plot_bgcolor = "white", paper_bgcolor = "rgba(255,255,255,0.6)")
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
				eps = joinpath(dir, "bar.eps")
				write(eps, savefig(fig; format = "eps"))
				run(`$gs -q -dSAFER -dBATCH -dNOPAUSE -dEPSCrop -sDEVICE=ppmraw -r192 -sOutputFile=$ppm $eps`)
				flattened = ppm_pixels(read(ppm))
				@test size(flattened) == size(px)
				# Both end colours have zero green. The green channel
				# measures the white background visible through the scale.
				# EPS bands quantize this channel by at most two levels.
				interior = (first(rows) + 8):(last(rows) - 8)
				@test maximum(abs.(flattened[2, col, interior] .- px[2, col, interior])) <= 3
			end
		end
		# This finite-width band falls between two of the former 128 samples.
		# The two heatmap values are both grey, so every red pixel belongs to
		# the scale. Check its position and width against the given stops.
		scale = [[0, "#d0d0d0"], [0.5004, "#d0d0d0"], [0.5004, "red"],
			[0.5032, "red"], [0.5032, "#d0d0d0"], [1, "#d0d0d0"]]
		for vertical in (true, false)
			page = vertical ? Layout(width = 620, height = 1400) : Layout(width = 1400, height = 620)
			bar = attr(thickness = 35, len = 1, orientation = vertical ? "v" : "h")
			fig = plot(heatmap(z = [0 1; 0 1], colorscale = scale, colorbar = bar), page)
			mktempdir() do dir
				for format in ("pdf", "eps")
					file, ppm = joinpath(dir, "bar." * format), joinpath(dir, "bar.ppm")
					savefig(fig, file)
					run(`$gs -q -dSAFER -dBATCH -dNOPAUSE -dEPSCrop -sDEVICE=ppmraw -r96 -sOutputFile=$ppm $file`)
					px = ppm_pixels(read(ppm))
					red(p) = p[1] > 210 && max(p[2], p[3]) < 55
					pixels = CartesianIndices((axes(px, 2), axes(px, 3)))
					spot = findfirst(i -> px[1, i] > 210 && max(px[2, i], px[3, i]) < 55, pixels)
					@test !isnothing(spot)
					isnothing(spot) && continue
					cross = vertical ? view(px, :, :, spot[2]) : view(px, :, spot[1], :)
					strip = findall(red, eachcol(cross))
					@test length(strip) >= 30
					middle = strip[cld(length(strip), 2)]
					line = vertical ? view(px, :, middle, :) : view(px, :, :, middle)
					vertical && (line = view(line, :, size(line, 2):-1:1))
					red_pixels = findall(red, eachcol(line))
					colourbar = findall(c -> red(c) || all(v -> abs(v - 208) <= 1, c), eachcol(line))
					firstpos = first(colourbar) - 0.5
					barlength = last(colourbar) - first(colourbar) + 1
					@test abs(first(red_pixels) - 0.5 - (firstpos + 0.5004barlength)) <= 1
					@test abs(last(red_pixels) + 0.5 - (firstpos + 0.5032barlength)) <= 1
				end
			end
		end
	end
end

@testset "TIFF strips preserve sample order and opacity" begin
	width, height = 257, 109
	for (channels, opaque) in ((3, false), (4, true), (4, false))
		pixels = UInt8[mod(i + (i ÷ 11)^2, 256) for i in 1:(width * height * channels)]
		if opaque
			pixels[4:4:end] .= 0xff
		end
		bytes = PlotlySupply._tiff_encode(width, height, channels, pixels, 300)
		tags, resolution = _ex_tiff(bytes)
		samples = opaque ? 3 : channels
		data = opaque ? [v for (i, v) in enumerate(pixels) if i % 4 != 0] : pixels
		@test tags[277][3] == samples && resolution == 300
		@test haskey(tags, 338) == (samples == 4)
		read_offset(i) = Int(ltoh(reinterpret(UInt32, bytes[(i + 1):(i + 4)])[1]))
		nstrips = tags[273][2]
		@test nstrips == tags[279][2] && nstrips > 1
		rows = tags[278][3]
		next_offset = 8
		for strip in 0:(nstrips - 1)
			offset = read_offset(tags[273][3] + 4strip)
			count = read_offset(tags[279][3] + 4strip)
			@test offset == next_offset
			first = strip * rows * width * samples + 1
			last = min((strip + 1) * rows, height) * width * samples
			@test bytes[(offset + 1):(offset + count)] ==
				PlotlySupply._tiff_lzw_encode(view(data, first:last))
			next_offset = offset + count
		end
	end
	# One pixel needs only the dictionary rows reachable in four samples.
	tiny = UInt8[8, 16, 32, 64]
	PlotlySupply._tiff_encode(1, 1, 4, tiny, 72)
	@test (@allocated PlotlySupply._tiff_encode(1, 1, 4, tiny, 72)) < 512 * 1024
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
		# Without Ghostscript, EPS and outlined PDF text are refused up front.
		withenv("PATH" => dir) do
			@test occursin("EPS", _ex_err(() -> savefig(p; format = :eps)).msg)
			@test occursin("outline", _ex_err(() -> savefig(p; format = :pdf, fonts = :outline)).msg)
		end
	end
end

@testset "savefig: a background colour is drawn as the colour it names" begin
	# `background` took every Colors.jl name and wrote it as given: plotly.js
	# drew "navyblue", an X11 name it does not know, in its white default.
	# It takes the colours the colour keywords take, converted as they are.
	p = plot_scatter(1:3, [1.0, 3.0, 2.0])
	paper(svg) = match(r"class=\"main-svg\"[^>]*><rect [^>]*style=\"fill: (rgb\([^)]*\))", svg)[1]
	@test paper(String(savefig(p; format = "svg", width = 300, height = 200, background = "navyblue"))) == "rgb(0, 0, 128)"
	written(c) = _EX_JSON.parse(String(savefig(p; format = :json, background = c)))["layout"]["paper_bgcolor"]
	for (given, text) in ("navyblue" => "#000080", :NavyBlue => "#000080", "0.35" => "#595959",
			"rgb(1.0, 0, 0)" => "#010000", "hsl(240,100%,50%)" => "#0000FF",
			"RGBA(100%,0%,5%,.5)" => "rgba(255,0,13,0.5)", "red" => "red", :white => "white",
			" #123456 " => "#123456", "rgba(0,0,0,0.5)" => "rgba(0,0,0,0.5)")
		@test written(given) == text
	end
	html = String(savefig(p; format = "html", background = "navyblue"))
	@test occursin("\"paper_bgcolor\":\"#000080\"", html) && !occursin("navyblue", html)
	# A colour the keywords refuse is refused here too (CSS has no hsv()).
	for bad in ("hsv(240,100%,50%)", "notacolour", "1.5")
		@test startswith(_ex_err(() -> savefig(p; format = :json, background = bad)).msg, "savefig: `background`")
	end
	# A Colors.jl Colorant, as the colour keywords take it (it was refused).
	C = PlotlySupply.Colors
	@test written(C.RGB(1, 0, 0)) == "#FF0000" && written(C.RGBA(0, 0, 1, 0.5)) == "rgba(0,0,255,0.5)"
	@test paper(String(savefig(p; format = "svg", width = 300, height = 200, background = C.RGB(0, 0, 0.5)))) ==
		"rgb(0, 0, 128)"
	@test startswith(_ex_err(() -> savefig(p; format = :json, background = C.RGB(NaN, 0, 0))).msg,
		"savefig: `background`")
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
		if _EX_FILE_SYMLINKS
			real = joinpath(dir, "real.json")
			write(real, "old")
			symlink(real, joinpath(dir, "link.json"))
			savefig(p, joinpath(dir, "link.json"))
			@test islink(joinpath(dir, "link.json")) && startswith(read(real, String), "{")
			symlink(joinpath(dir, "loop_b.json"), joinpath(dir, "loop_a.json"))
			symlink(joinpath(dir, "loop_a.json"), joinpath(dir, "loop_b.json"))
			@test_throws ArgumentError savefig(p, joinpath(dir, "loop_a.json"))
		else
			@test_skip _EX_FILE_SYMLINKS
		end
		# Destinations that cannot be written are ArgumentErrors.
		for bad in (joinpath(dir, "missing", "f.json"), dir, joinpath(dir, "x.bmp"))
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
		if _EX_FILE_SYMLINKS
			symlink(joinpath("..", "plot.json"), joinpath(nested, "figure.json"))
			via_alias = joinpath(alias, "figure.json")
			@test savefig(p, via_alias) == via_alias
			@test islink(via_alias) && startswith(read(intended, String), "{")
			@test read(unrelated, String) == "sentinel"
			before = read(intended)
			@test_throws ArgumentError savefig(p, [intended, via_alias])
			@test read(intended) == before
		else
			@test_skip _EX_FILE_SYMLINKS
		end

		dot_parent = joinpath(alias, "..", "plot.json")
		@test PlotlySupply._resolve_savefig_target(dot_parent) == realpath(dot_parent)

		# Final entries may not exist. Directory aliases still identify the
		# same filename and the entire duplicate batch is rejected.
		direct_new = joinpath(nested, "new.json")
		alias_new = joinpath(alias, "new.json")
		@test_throws ArgumentError savefig(p, [direct_new, alias_new])
		@test !ispath(direct_new)
	end
end

@testset "savefig: distinct output names on the destination filesystem" begin
	p = Plot(scatter(x = [1, 2], y = [1, 2]))
	mktempdir() do d
		control = joinpath(d, "PLOTLY-CASE-PROBE")
		write(control, "probe")
		case_insensitive = isfile(joinpath(d, "plotly-case-probe"))
		rm(control)

		# Exercise case comparison directly, also on desktops without file links.
		json_names = [joinpath(d, "Direct.json"), joinpath(d, "direct.json")]
		if case_insensitive
			@test_throws ArgumentError savefig(p, json_names)
			@test all(name -> !ispath(name), json_names)
		else
			@test savefig(p, json_names) == json_names
			@test all(name -> startswith(read(name, String), "{"), json_names)
			foreach(rm, json_names)
		end
		if !_EX_FILE_SYMLINKS
			@test_skip _EX_FILE_SYMLINKS
			return
		end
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

# A typeset legend above two panels next to typeset panel tags: plotly.js 2.35 pushed the
# top margin after it had placed the data layers of the subplots and drew every curve 1 px
# (17 px in a larger figure) above its value in PDF and SVG exports. The first curve of
# each panel has the data `_EX_PUSH_X`, `_EX_PUSH_Y` (log x, y in 0..5).
const _EX_PUSH_X = [2.0, 8.0, 32.0, 128.0]
const _EX_PUSH_Y = [0.1, 3.1, 1.1, 4.1]

function _ex_late_push_figure(style)
	fig = with_style(style) do
		sf = subplots(1, 2; sync = false, width = 600, height = 280)
		for col in 1:2, (k, color) in enumerate(("#0072B2", "#D55E00", "#009E73", "#CC79A7", "#E69F00"))
			plot_scatter!(sf, _EX_PUSH_X, [0.0, 3.0, 1.0, 4.0] .+ 0.1k; row = 1, col, color, xscale = "log",
				legend = raw"$\mathit{series\ " * string(k) * raw",\ long}$", showlegend = col == 1, yrange = (0, 5))
		end
		set_legend!(sf; position = :outside_top, ncols = 3, frame = false)
		panel_labels!(sf; labels = [raw"$\mathbf{(a)}$", raw"$\mathbf{(b)}$"], format = "{}")
		sf
	end
	relayout!(fig; margin_t = 40)
	return fig
end

_ex_attr(tag, name) = match(Regex("\\s$(name)=\"([^\"]*)\""), tag)[1]

# (value, position) of the tick labels of axis `name` ("x2", "y") in an SVG; a log-axis
# label in power form ("10" and a superscript exponent) is read as that power of ten.
function _ex_tick_labels(svg, name)
	labels = Tuple{Float64,Float64}[]
	for m in eachmatch(Regex("<g class=\"$(name)tick\"><text\\b[^>]*>.*?</text>"), svg)
		at = parse.(Float64, match(r"translate\(([^,]+),([^)]+)\)", _ex_attr(m.match, "transform")).captures)
		text = replace(match(r"<text\b[^>]*>(.*)</text>$", m.match)[1], "\u200b" => "", "\u2212" => "-")
		power = match(r"^10<tspan[^>]*>([^<]+)</tspan>", text)
		value = power === nothing ? parse(Float64, replace(text, r"<[^>]*>" => "")) : 10.0^parse(Float64, power[1])
		push!(labels, (value, startswith(name, "y") ? at[2] : at[1]))
	end
	return labels
end

# For each panel of an SVG of `_ex_late_push_figure`: the largest distance (px) between a
# vertex of its first curve and the point of its data value on the tick labels, and the
# difference between the height of the panel's data clip and of its y axis.
function _ex_curve_offsets(svg)
	offsets = Dict{String,NTuple{2,Float64}}()
	for (id, xname, yname) in (("xy", "x", "y"), ("x2y2", "x2", "y2"))
		layer = match(Regex("<g\\b[^>]*\\bclass=\"$(id)\"[^>]*>"), svg)
		tx, ty = parse.(Float64, match(r"translate\(([^,]+),([^)]+)\)", _ex_attr(layer.match, "transform")).captures)
		curve = _ex_attr(match(r"<path\b[^>]*\bclass=\"js-line\"[^>]*>", svg, layer.offset).match, "d")
		vertices = [parse.(Float64, (m[1], m[2])) for m in eachmatch(r"[ML]([-0-9.e]+),([-0-9.e]+)", curve)]
		length(vertices) == length(_EX_PUSH_X) || error("panel $(id): $(length(vertices)) vertices")
		(x0, X0), (x1, X1) = extrema(_ex_tick_labels(svg, xname))
		(y0, Y0), (y1, Y1) = extrema(_ex_tick_labels(svg, yname))
		X(v) = X0 + (log10(v) - log10(x0)) * (X1 - X0) / (log10(x1) - log10(x0))
		Y(v) = Y0 + (v - y0) * (Y1 - Y0) / (y1 - y0)
		vertex = maximum(max(abs(tx + lx - X(x)), abs(ty + ly - Y(y)))
			for ((lx, ly), x, y) in zip(vertices, _EX_PUSH_X, _EX_PUSH_Y))
		clip = match(Regex("<clipPath\\b[^>]*\\bid=\"clip[^\"]*?$(id)plot\"[^>]*>\\s*<rect\\b[^>]*>"), svg)
		offsets[id] = (vertex, abs(parse(Float64, _ex_attr(clip.match, "height")) - (Y(0) - Y(5))))
	end
	return offsets
end

# A figure as a window drew it (the export window's page, which a PDF is printed from; a
# live window; a saved HTML page), or `nothing` before it is drawn: the margins plotly.js
# computed (`_size`: l, t, w, h), `margin.autoexpand`, the window layout's own `margin`,
# and for every subplot its data layer offset and clip size and its axes' offsets,
# lengths and domains, in px.
function _ex_drawn_layers(ec, win, divid)
	js = """
	(function() {
	  const div = document.getElementById($(PlotlySupply._json_js(divid))), full = div && div._fullLayout;
	  if (!full || !full._size || !full._plots) return null;
	  const ids = Object.keys(full._plots);
	  // A page still drawing has subplots without their layer or clip yet.
	  if (ids.some(function(id) { const p = full._plots[id]; return !p.plot || !p.clipRect; })) return null;
	  const layers = ids.map(function(id) {
	    const p = full._plots[id];
	    return {id: id, transform: p.plot.attr('transform'), clip: [+p.clipRect.attr('width'), +p.clipRect.attr('height')],
	            offset: [p.xaxis._offset, p.yaxis._offset], length: [p.xaxis._length, p.yaxis._length],
	            domain: [p.xaxis.domain, p.yaxis.domain]};
	  });
	  const s = full._size;
	  return {size: [s.l, s.t, s.w, s.h], autoexpand: full.margin.autoexpand, margin: div.layout.margin || null, layers: layers};
	})()
	"""
	return PlotlySupply._ec_run(ec, win, js)
end
function _ex_drawn_layers()
	state = PlotlySupply._EXPORT_STATE
	return lock(() -> _ex_drawn_layers(state.backend, state.window, state.divid), state.lock)
end

# Every data layer and clip of a drawn figure lies on its axes, within `tolerance` px.
_ex_layers_on_axes(drawn, tolerance) = all(drawn["layers"]) do layer
	at = parse.(Float64, match(r"translate\(([^,]+),([^)]+)\)", layer["transform"]).captures)
	all(abs.(at .- layer["offset"]) .<= tolerance) && all(abs.(layer["clip"] .- layer["length"]) .<= tolerance)
end

# Every axis of a drawn figure lies on the margins plotly.js computed last: no redraw that
# a margin push started is still to come.
_ex_axes_on_margins(drawn) = all(drawn["layers"]) do layer
	l, t, w, h = drawn["size"]
	(xd, yd) = layer["domain"]
	expected = (l + w * xd[1], t + h * (1 - yd[2]), w * (xd[2] - xd[1]), h * (yd[2] - yd[1]))
	all(abs.((layer["offset"]..., layer["length"]...) .- expected) .<= 1e-6)
end

# The figure of a window once plotly.js has finished drawing it: its axes on the last
# margins and nothing changed over three polls 0.1 s apart.
function _ex_settled_layers(ec, win, divid; timeout = 30.0)
	last, stable, t0 = nothing, 0, time()
	while time() - t0 < timeout
		drawn = _ex_drawn_layers(ec, win, divid)
		if drawn !== nothing && _ex_axes_on_margins(drawn) && drawn == last
			(stable += 1) >= 3 && return drawn
		else
			stable = 0
		end
		last = drawn
		sleep(0.1)
	end
	error("the figure of the window did not settle within $(timeout) s")
end

@testset "savefig: a late margin push leaves the data on its axes" begin
	tolerance = 0.01 / 0.75                             # 0.01 pt in px
	for style in (:elsevier, :default)
		fig = _ex_late_push_figure(style)
		svg = String(savefig(fig; format = "svg"))
		@test occursin("MathJax_SVG_glyphs", svg)       # the legend and tags were typeset
		for (id, (vertex, clip)) in _ex_curve_offsets(svg)
			@test vertex <= tolerance && clip <= tolerance
		end
		# The PDF is printed from the export window's page.
		@test startswith(String(savefig(fig; format = "pdf")[1:5]), "%PDF-")
		layers = _ex_drawn_layers()["layers"]
		@test sort([layer["id"] for layer in layers]) == ["x2y2", "xy"]
		for layer in layers
			at = parse.(Float64, match(r"translate\(([^,]+),([^)]+)\)", layer["transform"]).captures)
			@test all(abs.(at .- layer["offset"]) .<= tolerance)
			@test all(abs.(layer["clip"] .- layer["length"]) .<= tolerance)
		end
	end
	# Plotly.toImage on a live window's div draws its own copy, settled the same way.
	sp = to_syncplot(_ex_late_push_figure(:elsevier).plot; show = false)
	try
		for (id, (vertex, clip)) in _ex_curve_offsets(to_image(sp; format = "svg", imageDataOnly = true))
			@test vertex <= tolerance && clip <= tolerance
		end
	finally
		close(sp)
	end
end

@testset "savefig: data layers are realigned with their axes, or the export fails" begin
	PS = PlotlySupply
	state = PS._EXPORT_STATE
	# A two-panel figure drawn in the export window, its first data layer and clip then
	# moved 7 px down as a late margin push leaves them; `api` is Plotly or a stand-in
	# whose relayout changes nothing.
	settle(api) = PS._with_export_window(state) do ec, app, win, divid
		PS._ec_run(ec, win, """
		(async function() {
		  const div = document.getElementById($(PS._json_js(divid)));
		  Plotly.purge(div);
		  await Plotly.newPlot(div, [{y: [1, 3, 2]}, {y: [2, 1, 3], xaxis: 'x2', yaxis: 'y2'}],
		    {width: 500, height: 300, grid: {rows: 1, columns: 2, pattern: 'independent'}});
		  const settle = $(PS._SETTLE_SUBPLOT_LAYERS_JS);
		  const full = div._fullLayout, p = full._plots.xy, size = Object.assign({}, full._size);
		  const untouched = await settle(div, Plotly);
		  p.plot.attr('transform', 'translate(' + p.xaxis._offset + ',' + (p.yaxis._offset + 7) + ')');
		  p.clipRect.attr('height', p.yaxis._length + 7);
		  let calls = 0, redraws = null, error = null;
		  const api = $(api == :plotly ? "Plotly" : "{relayout: function() { calls++; return Promise.resolve(); }}");
		  try { redraws = await settle(div, api); } catch (err) { error = String(err.message); }
		  const q = div._fullLayout._plots.xy, margin = div._fullLayout.margin;
		  return {untouched: untouched, redraws: redraws, error: error, calls: calls,
		          aligned: q.plot.attr('transform') === 'translate(' + q.xaxis._offset + ',' + q.yaxis._offset + ')' &&
		                   +q.clipRect.attr('height') === q.yaxis._length,
		          frozen: margin.autoexpand === false && margin.l === size.l && margin.r === size.r &&
		                  margin.t === size.t && margin.b === size.b};
		})()
		""")
	end
	fixed = settle(:plotly)
	@test fixed["untouched"] == 0 && fixed["redraws"] == 1 && fixed["error"] === nothing
	@test fixed["aligned"] && fixed["frozen"]
	stuck = settle(:inert)
	@test stuck["untouched"] == 0 && stuck["redraws"] === nothing && stuck["calls"] == 2 && !stuck["aligned"]
	@test occursin("subplot xy (data at", stuck["error"]) && occursin("still draws its data off its axes", stuck["error"])

	# Through savefig: a PDF whose data stays off its axes is refused, and nothing is written.
	PS._with_export_window(state) do ec, app, win, divid
		PS._ec_run(ec, win, """
		(function() {
		  const newPlot = Plotly.newPlot;
		  Plotly.newPlot = function(gd) {
		    return newPlot.apply(this, arguments).then(function(result) {
		      const p = gd._fullLayout._plots.xy;
		      p.plot.attr('transform', 'translate(' + p.xaxis._offset + ',' + (p.yaxis._offset + 7) + ')');
		      return result;
		    });
		  };
		  Plotly.relayout = function() { return Promise.resolve(); };
		  return true;
		})()
		""")
	end
	mktempdir() do dir
		path = joinpath(dir, "off.pdf")
		err = _ex_err(() -> savefig(plot_scatter(1:3, [1.0, 3.0, 2.0]), path))
		@test err isa ErrorException && occursin("still draws its data off its axes", err.msg)
		@test !isfile(path)
	end
	# A fresh export window replaces the patched one (a failed export retires its window).
	lock(() -> PS._retire_export_window_locked!(state; throw_errors = false), state.lock)
	@test startswith(String(savefig(plot_scatter(1:3, [1.0, 3.0, 2.0]); format = "pdf")[1:5]), "%PDF-")
end

@testset "a live window draws the data on its axes and its margins keep expanding" begin
	tolerance = 0.01 / 0.75
	PS = PlotlySupply
	model = _ex_late_push_figure(:elsevier).plot
	sp = to_syncplot(model; show = false)
	ec = PS._syncplot_backend(sp)
	settled() = _ex_settled_layers(ec, sp.window, sp.divid)
	try
		drawn = settled()
		@test _ex_layers_on_axes(drawn, tolerance)
		# The margins were not fixed: the window's layout keeps the model's margins.
		@test drawn["autoexpand"] === true
		@test drawn["margin"] == _EX_JSON.parse(json(model))["layout"]["margin"]
		# A taller legend pushes the top margin further out; the data follows its axes.
		relayout!(sp; legend_font_size = 18)
		taller = settled()
		@test taller["size"][2] > drawn["size"][2] && taller["autoexpand"] === true
		@test _ex_layers_on_axes(taller, tolerance)
		# Hiding a trace (a legend click) and a wider window redraw the figure.
		restyle!(sp, 2; visible = "legendonly")
		@test _ex_layers_on_axes(settled(), tolerance)
		relayout!(sp; width = 650)
		wider = settled()
		@test wider["size"][3] > taller["size"][3] && _ex_layers_on_axes(wider, tolerance)
	finally
		close(sp)
	end
end

@testset "a saved HTML page draws the data on its axes" begin
	tolerance = 0.01 / 0.75
	PS = PlotlySupply
	p = getfield(_ex_late_push_figure(:elsevier), :fig)
	mktempdir() do dir
		path = joinpath(dir, "late-push.html")
		savefig(p, path)
		# The page is opened in a hidden window of the export application.
		PS._with_export_window(PS._EXPORT_STATE) do ec, app, _, _
			win = PS._ec_native(() -> Base.invokelatest(() -> ec.Window(app, PS._file_uri(path);
				width = 800, height = 500, title = "late push", show = false)), ec, app)
			try
				drawn = _ex_settled_layers(ec, win, string(p.divid))
				@test _ex_layers_on_axes(drawn, tolerance) && drawn["autoexpand"] === true
				PS._ec_run(ec, win, "Plotly.relayout($(PS._json_js(string(p.divid))), {'legend.font.size': 18}).then(function() { return true; })")
				taller = _ex_settled_layers(ec, win, string(p.divid))
				@test taller["size"][2] > drawn["size"][2] && _ex_layers_on_axes(taller, tolerance)
			finally
				PS._close_export_window(ec, win)
			end
		end
	end
end

@testset "savefig: math colorbar titles beside a bar or below a placed bar stay on the page" begin
	# A math title at the right end of a horizontal bar (it was drawn off the
	# right page edge) and below a bottom bar placed at y = -0.3 (it was cut
	# at the page bottom): each title's annotation box lies on the page.
	U = [sin(a) * cos(b) for a in range(0, 3; length = 20), b in range(0, 3; length = 20)]
	beside = with_style(() -> plot_contour(U), :ieee)
	colorbar!(beside; side = :bottom, title = "\$|E|^2\$ normalised intensity", title_side = :right)
	below = plot_heatmap(U)
	colorbar!(below; side = :bottom, y = -0.3, title = "\$|E|\$", title_side = :bottom)
	for fig in (beside, below)
		svg = String(savefig(fig; format = "svg"))
		W, H = parse.(Float64, match(r"<svg class=\"main-svg\"[^>]* width=\"([0-9.]+)\" height=\"([0-9.]+)\"", svg).captures)
		box = match(r"<g class=\"annotation\".*?<g class=\"cursor-pointer\" transform=\"translate\(([-0-9.]+),([-0-9.]+)\)\"><rect class=\"bg\" height=\"([0-9.]+)\"[^>]* width=\"([0-9.]+)\""s, svg)
		x, y, h, w = parse.(Float64, box.captures)
		@test x >= 0 && y >= 0 && x + w <= W && y + h <= H
	end
end

@testset "savefig: each colorbar of a plot area draws its own math title" begin
	# Two bars in one plot area (a heatmap and its contour lines) with math
	# titles: each title is drawn at the left edge of its own bar.
	xs = collect(range(0, 1; length = 30)); ys = collect(range(0, 1; length = 30))
	U = [sin(4x) * cos(3y) for x in xs, y in ys]
	fig = plot_heatmap(xs, ys, U; colorbar_title = "\$|E|\$")
	plot_contour!(fig, xs, ys, U .^ 2; coloring = "lines", colorbar_title = "\$\\phi\$")
	svg = String(savefig(fig; format = "svg"))
	bars = sort!([parse(Float64, m.captures[1]) + parse(Float64, m.captures[2]) for m in
		eachmatch(r"<g class=\"cbt\d+ colorbar\" transform=\"translate\(([-0-9.]+),[-0-9.]+\)\">.*?<rect class=\"cboutline\"[^>]* x=\"([-0-9.]+)\""s, svg)])
	notes = sort!([parse(Float64, m.captures[1]) for m in
		eachmatch(r"<g class=\"annotation\".*?<g class=\"cursor-pointer\" transform=\"translate\(([-0-9.]+),[-0-9.]+\)\">"s, svg)])
	@test length(bars) == 2 && length(notes) == 2 && all(abs.(notes .- bars) .<= 3)
end

@testset "savefig: a legend of groups is no taller than its estimate" begin
	# plotly.js keeps 10 px between the groups of a vertical legend (the
	# stems of plot_stem are groups): the estimate missed them.
	fig = plot_stem(1:5, [collect(1.0:5), collect(2.0:6), collect(3.0:7)]; legend = ["a", "b", "c"])
	set_legend!(fig; position = :outside_right)
	svg = String(savefig(fig; format = "svg"))
	drawn = parse(Float64, match(r"<g class=\"legend\"[^>]*>\s*<rect class=\"bg\" height=\"([0-9.]+)\"", svg).captures[1])
	@test drawn <= PlotlySupply._legend_box_height(PlotlySupply._plot_obj(fig), "legend")
end

@testset "savefig: literal dollars in colorbar tick labels are drawn as text" begin
	# Two literal dollars in a colorbar tick label made plotly.js hand the label
	# to MathJax, which never finishes a colorbar tick label: the export waited
	# for its timeout and failed. They are written as `&#36;` and drawn as text.
	fig = plot_heatmap(1:3, 1:3, [1.0 2 3; 2 3 4; 3 4 5]; colorbar_ticks = [2.0, 4.0],
		colorbar_ticklabels = ["\\\$1k to \\\$2k", "\\\$2k+"])
	svg = String(savefig(fig; format = "svg", timeout = 60))
	@test occursin(">\$1k to \$2k</text>", svg) && occursin(">\$2k+</text>", svg)
	@test !occursin("MathJax_SVG_glyphs", svg)
end
