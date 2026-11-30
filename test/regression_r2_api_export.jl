using Test, PlotlySupply
using PlotlySupply: PlotlyBase
using Dates
isdefined(@__MODULE__, :_PLOTLYSUPPLY_TESTUTILS) || include("testutils.jl")

# v8 fix round r2 (api-export): user errors of the shape, trace and export
# verbs, the export window after a renderer failure, the Electron channel and
# the export backend's resources.

const _R2 = PlotlySupply

_r2_err(f) = try
	f()
	nothing
catch err
	err
end

# `f()` raises ArgumentError("<prefix>...") and leaves `fig` as it was.
function _r2_rejects(f, fig, prefix::AbstractString)
	before = PlotlySupply.json(fig isa SubplotFigure ? fig.plot : fig)
	err = _r2_err(f)
	ok = err isa ArgumentError && startswith(err.msg, prefix)
	ok || @info "unexpected result" prefix err
	same = PlotlySupply.json(fig isa SubplotFigure ? fig.plot : fig) == before
	return ok && same
end

# Run `code` in a fresh Julia process of this project; a process still
# running after `limit_s` is killed by its own Process handle.
function _r2_subprocess(code::AbstractString; limit_s::Real = 240)
	dir = mktempdir()
	script = joinpath(dir, "script.jl")
	write(script, code)
	out = joinpath(dir, "out.txt")
	cmd = `$(Base.julia_cmd()) --startup-file=no --project=$(Base.active_project()) $(script)`
	proc = run(pipeline(ignorestatus(cmd); stdout = out, stderr = out); wait = false)
	finished = timedwait(() -> process_exited(proc), Float64(limit_s); pollint = 0.5) === :ok
	if !finished
		kill(proc, Base.SIGKILL)
		wait(proc)
	end
	text = isfile(out) ? read(out, String) : ""
	rm(dir; recursive = true, force = true)
	return (finished = finished, output = text)
end

_r2_shapes(fig) = (fig isa SubplotFigure ? fig.plot : fig).layout[:shapes]
_r2_images(fig) = (fig isa SubplotFigure ? fig.plot : fig).layout[:images]

@testset "r2 api-index-a-01: add_shape!/add_layout_image! check their coordinates" begin
	p = plot_scatter(1:10, rand(10))
	sf = subplots(1, 2; sync = false)
	plot_scatter!(sf, 1:10, rand(10); row = 1, col = 2)
	for fig in (p, sf)
		cell = fig isa SubplotFigure ? (row = 1, col = 2) : (;)
		@test _r2_rejects(() -> add_shape!(fig, line(x0 = NaN, x1 = 2, y0 = 0, y1 = 1); cell...), fig, "add_shape!:")
		@test _r2_rejects(() -> add_shape!(fig, rect(x0 = 1, x1 = 2, y0 = 0, y1 = nothing); cell...), fig, "add_shape!:")
		@test _r2_rejects(() -> add_shape!(fig, attr(type = "rect", x0 = Inf, x1 = 2, y0 = 0, y1 = 1); cell...), fig, "add_shape!:")
		@test _r2_rejects(() -> add_layout_image!(fig, attr(source = "a.png", x = NaN, y = 1, sizex = 0.3, sizey = 0.3); cell...), fig, "add_layout_image!:")
		@test _r2_rejects(() -> add_layout_image!(fig, attr(source = "a.png", x = 0, y = 1, sizex = Inf, sizey = 0.3); cell...), fig, "add_layout_image!:")
		@test _r2_rejects(() -> add_layout_image!(fig, attr(source = "a.png", x = 0, y = 1, sizex = -1, sizey = 0.3); cell...), fig, "add_layout_image!:")
		# Valid shapes and images: dates, categories and a path are coordinates.
		n = length(_r2_shapes(fig))
		add_shape!(fig, rect(x0 = Date(2020, 1, 1), x1 = Date(2020, 2, 1), y0 = 0, y1 = 1); cell...)
		add_shape!(fig, line(x0 = "a", x1 = "b", y0 = 0, y1 = 1); cell...)
		add_shape!(fig, attr(type = "path", path = "M 0 0 L 1 1 Z"); cell...)
		@test length(_r2_shapes(fig)) == n + 3
		add_layout_image!(fig, attr(source = "a.png", x = 0, y = 1, sizex = 0.3, sizey = 0.3); cell...)
		@test _r2_images(fig)[end][:sizex] == 0.3
		@test !PlotlySupply._finalize_figure!(fig)
	end
end

@testset "r2 api-index-a-02: the shape verbs check their attribute names and values" begin
	p = plot_scatter(1:10, rand(10))
	sf = subplots(1, 2; sync = false)
	plot_scatter!(sf, 1:10, rand(10); row = 1, col = 2)
	@test _r2_rejects(() -> add_hline!(p, 0.5; line_colour = "red"), p, "add_hline!:")
	@test _r2_rejects(() -> add_hline!(p, 0.5; bogus = 1), p, "add_hline!:")
	@test _r2_rejects(() -> add_hline!(p, 0.5; opacity = 2), p, "add_hline!:")
	@test _r2_rejects(() -> add_hline!(p, 0.5; line_color = 1), p, "add_hline!:")
	@test _r2_rejects(() -> add_vrect!(sf, 2, 4; row = 1, col = 2, fill_color = "gray"), sf, "add_vrect!:")
	@test _r2_rejects(() -> add_hrect!(sf, 0, 1; row = 1, col = 2, bogus = 1), sf, "add_hrect!:")
	# The coordinates are the verb's own: a geometry keyword is an error, not
	# silently overwritten.
	@test _r2_rejects(() -> add_vline!(p, 2; x0 = 3), p, "add_vline!:")
	# Correct names write their values.
	add_hline!(p, 0.5; line_color = "red", line_dash = "dash", opacity = 0.5)
	s = _r2_shapes(p)[end]
	@test s[:line][:color] == "red" && s[:line][:dash] == "dash" && s[:opacity] == 0.5
	add_vrect!(sf, 2, 4; row = 1, col = 2, fillcolor = "gray", line_width = 0)
	r = _r2_shapes(sf)[end]
	@test r[:fillcolor] == "gray" && r[:line][:width] == 0
	@test !PlotlySupply._finalize_figure!(p) && !PlotlySupply._finalize_figure!(sf)
end

@testset "r2 recession bands: the overrides are checked by value" begin
	dates = Date(2007, 1, 1):Month(1):Date(2010, 12, 1)
	pr = plot_scatter(collect(dates), rand(length(dates)))
	for kw in ((fillcolor = "nocolor",), (opacity = 2,), (fillcolor = 1,), (line_bogus = 1,), (fill_color = "gray",))
		@test _r2_rejects(() -> add_recession_bands!(pr; kw...), pr, "add_recession_bands!:")
	end
	add_recession_bands!(pr; fillcolor = "gray", opacity = 0.3, line_width = 1)
	bands = _r2_shapes(pr)
	@test !isempty(bands)
	@test all(b -> b[:fillcolor] == "gray" && b[:opacity] == 0.3 && b[:line][:width] == 1, bands)
end

@testset "r2 api-index-a-04: movetraces! with unequal src and dest is an ArgumentError" begin
	p = plot_scatter(1:3, 1:3)
	plot_scatter!(p, 1:3, 2:4)
	plot_scatter!(p, 1:3, 3:5)
	@test _r2_rejects(() -> movetraces!(p, [1, 2], [3]), p, "movetraces!:")
	sf = subplots(1, 2; sync = false)
	plot_scatter!(sf, 1:3, 1:3; row = 1, col = 1)
	plot_scatter!(sf, 1:3, 2:4; row = 1, col = 2)
	@test _r2_rejects(() -> movetraces!(sf, [1, 2], [1]), sf, "movetraces!:")
end

@testset "r2 numerics-04: nbinsx/nbinsy are bounded like explicit bins" begin
	x = exp.(randn(1000))
	p = plot_histogram(x; xscale = "log")
	@test _r2_rejects(() -> plot_histogram(x; xscale = "log", nbinsx = 10^6), p, "plot_histogram:")
	# Rejected before any binning (it allocated 240 MB for 10^6 bins).
	_r2_err(() -> plot_histogram(x; xscale = "log", nbinsx = 10^6))
	stats = @timed _r2_err(() -> plot_histogram(x; xscale = "log", nbinsx = 10^6))
	@test stats.value isa ArgumentError && stats.bytes < 10^7
	h = plot_histogram2d(rand(1000), rand(1000); colornorm = :log)
	@test _r2_rejects(() -> plot_histogram2d(rand(1000), rand(1000); colornorm = :log, nbinsx = 10^4, nbinsy = 10^4), h, "plot_histogram2d:")
	# Within the bound the requested count is used.
	q = plot_histogram(x; xscale = "log", nbinsx = 40)
	@test 1 <= length(q.data[1][:y]) <= 41
end

@testset "r2 errors-inputs-r2-05: add_trace! checks row, col and secondary_y" begin
	for make in (() -> plot_scatter(1:3, 1:3), () -> make_subplots(rows = 1, cols = 2))
		fig = make()
		tr = scatter(x = 1:3, y = 3:-1:1)
		for kw in ((row = 0,), (row = -1,), (col = 0,), (row = "a",), (row = 1.5,), (secondary_y = true,), (row = 5,))
			@test _r2_rejects(() -> add_trace!(fig, tr; kw...), fig, "add_trace!:")
		end
		n = length(fig.data)
		add_trace!(fig, tr; row = 1, col = 1)
		@test length(fig.data) == n + 1
	end
end

@testset "r2 errors-inputs-r2-06: compat verbs give ArgumentErrors" begin
	p = plot_scatter(1:3, 1:3)
	@test _r2_rejects(() -> update!(p, Inf), p, "update!:")
	@test _r2_rejects(() -> update!(p, "abc"), p, "update!:")
	@test _r2_rejects(() -> PlotlySupply.json(p; bogus = 1), p, "json:")
	for v in ('a', Dict(:a => 1), Day(1), zeros(0, 0), (1, 2, 3), 1 + 2im)
		@test _r2_rejects(() -> add_hline!(p, v), p, "add_hline!:")
		@test _r2_rejects(() -> add_vrect!(p, v, 2), p, "add_vrect!:")
	end
	# String-keyed attribute Dicts work like Symbol-keyed ones.
	restyle!(p, 1, Dict("opacity" => 0.5))
	@test p.data[1][:opacity] == 0.5
	restyle!(p, Dict("marker.color" => "red"))
	@test p.data[1][:marker][:color] == "red"
	relayout!(p, Dict("title.text" => "t"))
	@test p.layout[:title][:text] == "t"
	@test PlotlySupply.json(p; pretty = true) isa String
end

@testset "r2 errors-inputs-r2-08: a trace of another subplot kind is rejected on a Plot" begin
	X3 = [1.0, 2, 3]; Y3 = [1.0, 4, 9]; Z33 = [1.0 2 3; 4 5 6; 7 8 9]
	s = plot_surface(X3, X3, Z33)
	@test _r2_rejects(() -> plot_scatter!(s, X3, Y3), s, "plot_scatter!:")
	@test _r2_rejects(() -> plot_bar!(s, ["a", "b", "c"], Y3), s, "plot_bar!:")
	pol = plot_scatterpolar([0.0, 90, 180], [1.0, 2, 3])
	@test _r2_rejects(() -> plot_scatter!(pol, X3, Y3), pol, "plot_scatter!:")
	pie = plot_pie([1.0, 2, 3])
	@test _r2_rejects(() -> plot_heatmap!(pie, X3, X3, Z33), pie, "plot_heatmap!:")
	c = plot_scatter(X3, Y3)
	@test _r2_rejects(() -> plot_scatterpolar!(c, [0.0, 90], [1.0, 2]), c, "plot_scatterpolar!:")
	@test _r2_rejects(() -> plot_pie!(c, [1.0, 2]), c, "plot_pie!:")
	# The hierarchical charts are drawn on a domain too.
	@test _r2_rejects(() -> plot_sunburst!(c, ["a", "b"], ["", "a"]), c, "plot_sunburst!:")
	@test _r2_rejects(() -> plot_treemap!(pol, ["a", "b"], ["", "a"]), pol, "plot_treemap!:")
	@test _r2_rejects(() -> plot_sunburst!(s, ["a", "b"], ["", "a"]), s, "plot_sunburst!:")
	sun = plot_sunburst(["a", "b"], ["", "a"])
	plot_treemap!(sun, ["c", "d"], ["", "c"])
	@test length(sun.data) == 2
	# Same kinds still combine.
	plot_scatter!(c, X3, Y3 .+ 1)
	plot_scatterpolar!(pol, [0.0, 90], [1.0, 2])
	@test length(c.data) == 2 && length(pol.data) == 2
	@test !PlotlySupply._finalize_figure!(c) && !PlotlySupply._finalize_figure!(pol)
end

@testset "r2 errors-inputs-r2-10: savejson/savefig path errors name their function" begin
	p = plot_scatter(1:3, 1:3)
	mktempdir() do dir
		@test _r2_rejects(() -> savejson(p, joinpath(dir, "nodir", "x.json")), p, "savejson:")
		file = joinpath(dir, "plain")
		write(file, "x")
		@test _r2_rejects(() -> savejson(p, joinpath(file, "x.json")), p, "savejson:")
		err = _r2_err(() -> savefig(p, ""))
		@test err isa ArgumentError && startswith(err.msg, "savefig: the file name is empty")
		@test isempty(readdir(dir)) == false && readdir(dir) == ["plain"]
	end
end

@testset "r2 export-06: a printToPDF timeout names savefig" begin
	ec = (run = (win, js) -> Dict("done" => false),)
	err = _r2_err(() -> PlotlySupply._wait_for_pdf_job(ec, nothing, "job"; timeout_s = 0.2))
	@test err isa PlotlySupply._ExportTimeoutError
	@test startswith(sprint(showerror, err), "savefig: printToPDF timed out")
	gone = (run = (win, js) -> nothing,)
	err = _r2_err(() -> PlotlySupply._wait_for_pdf_job(gone, nothing, "job"; timeout_s = 5))
	@test err isa ErrorException && startswith(err.msg, "savefig:")
	failed = (run = (win, js) -> Dict("done" => true, "error" => "boom"),)
	err = _r2_err(() -> PlotlySupply._wait_for_pdf_job(failed, nothing, "job"; timeout_s = 5))
	@test err isa ErrorException && err.msg == "savefig: printToPDF failed: boom"
end

# PNG pixels (RGBA) of an export.
function _r2_rgba(png::Vector{UInt8})
	w, h, channels, pixels = PlotlySupply._png_decode(png)
	@assert channels == 4
	return w, h, pixels
end

@testset "r2 exp-02: background = :transparent leaves no opaque 3-D axis pane" begin
	x = collect(range(-2, 2; length = 25))
	Z = [exp(-(a^2 + b^2)) for a in x, b in x]
	for style in (:default, :ieee)
		fig = with_style(() -> plot_surface(x, x, Z; colorscale = "Viridis"), style)
		before = PlotlySupply.json(fig)
		w, h, px = _r2_rgba(savefig(fig; format = "png", background = :transparent))
		n = w * h
		opaque_white = count(k -> px[4k + 1] == 0xff && px[4k + 2] == 0xff && px[4k + 3] == 0xff && px[4k + 4] == 0xff, 0:(n - 1))
		transparent = count(k -> px[4k + 4] == 0x00, 0:(n - 1))
		# The panes were 11.7 % (:default) and 19.4 % (:ieee) of the image.
		@test opaque_white / n < 0.005
		@test transparent / n > 0.5
		@test PlotlySupply.json(fig) == before
		@test !PlotlySupply._finalize_figure!(fig)
	end
end

@testset "r2 exp-07: the export window loads MathJax only for a figure with math" begin
	html = PlotlySupply._export_window_html("r2-export")
	@test !occursin("<script src=\"$(PlotlySupply._MATHJAX_CDN_URL)\"", html)
	@test occursin("__plotlysupplyLoadMathJax", html)
	plain = PlotlySupply._prepare_renderer_export(plot_scatter(1:3, 1:3; title = "plain"), (;))
	math = PlotlySupply._prepare_renderer_export(plot_scatter(1:3, 1:3; xlabel = raw"$\alpha$"), (;))
	@test !plain.math && math.math
	# A math figure is still typeset (MathJax glyphs in the SVG), also after a
	# figure without math was drawn first in a fresh window.
	PlotlySupply._retire_export_window_locked!(PlotlySupply._EXPORT_STATE; throw_errors = false)
	PlotlySupply._EXPORT_STATE.ready = false
	@test !occursin("MathJax_SVG_glyphs", String(savefig(plot_scatter(1:3, 1:3; xlabel = "plain"); format = "svg")))
	svg = String(savefig(plot_scatter(1:3, 1:3; xlabel = raw"$\alpha_1$"); format = "svg"))
	@test occursin("MathJax_SVG_glyphs", svg)
end

@testset "r2 exp-08: label text an SVG cannot hold is an ArgumentError before drawing" begin
	for bad in ("\e[31mred\e[0m", "bell\a", "nul\0", "x\ufffe")
		fig = plot_scatter(1:3, 1:3; xlabel = bad)
		for fmt in ("svg", "png", "tiff")
			mktempdir() do dir
				path = joinpath(dir, "f.$fmt")
				@test _r2_rejects(() -> savefig(fig, path), fig, "savefig:")
				@test !isfile(path)
			end
		end
		# A PDF holds the text.
		@test startswith(String(savefig(fig; format = "pdf")[1:5]), "%PDF")
	end
	err = _r2_err(() -> savefig(plot_scatter(1:3, 1:3; title = "\e[1mbold\e[0m"); format = "svg"))
	@test occursin("U+001B", err.msg) && occursin("ANSI", err.msg)
	# Tabs, newlines, escaped backslashes and ordinary non-ASCII text are fine.
	ok = plot_scatter(1:3, 1:3; xlabel = "a\tb", title = "C:\\u001b path, µ, \u2028, 中文")
	svg = String(savefig(ok; format = "svg"))
	@test occursin("中文", svg)
	@test PlotlySupply._xml_forbidden_in_json(PlotlySupply._json_js("\ud800"[1:0] * "ok")) === nothing
	@test PlotlySupply._xml_forbidden_in_json("\"\\ud83d\\ude00\"") === nothing
	@test PlotlySupply._xml_forbidden_in_json("\"\\ud83d x\"") !== nothing
end

@testset "r2 threed-live-r2-03: a failed surface export does not break later ones" begin
	good = plot_surface(rand(4, 4))
	reference = savefig(good; format = "png")
	bad = plot_surface(fill(NaN, 4, 4))
	err = _r2_err(() -> savefig(bad; format = "png"))
	# Whatever plotly.js makes of a surface with no finite value, the next
	# exports of a valid surface work.
	for fmt in ("png", "svg")
		bytes = savefig(good; format = fmt)
		@test !isempty(bytes)
	end
	@test savefig(good; format = "png") == reference || err === nothing
end

@testset "r2 vm-pdfframe: the legend frame keeps its width and opacity in a PDF" begin
	fig = with_style(:nature) do
		sf = subplots(2, 2; sync = false)
		for r in 1:2, c in 1:2
			plot_scatter!(sf, 1:10, (1:10) .^ (r + c) ./ 100; row = r, col = c, legend = "series $(r)$(c)")
		end
		set_legend!(sf; borderwidth = 1, bordercolor = "black")
		sf
	end
	pdf = String(copy(savefig(fig; format = "pdf")))
	widths = [parse(Float64, m.captures[1]) for m in eachmatch(r"/LW ([0-9.]+)", pdf)]
	alphas = [parse(Float64, m.captures[1]) for m in eachmatch(r"/CA ([0-9.]+)", pdf)]
	@test !isempty(widths) && minimum(widths) >= 1 - 1e-6
	@test all(==(1.0), alphas)
end

@testset "r2 platform-deps-r2-02: repeated PNG exports of a 2-D figure are byte-identical" begin
	xs = collect(range(-2, 2; length = 41)); ys = collect(range(-1, 1; length = 21))
	U = [exp(-x^2 - 3y^2) for x in xs, y in ys]
	t = collect(0:0.05:10)
	fig = with_style(:nature) do
		s = subplots(2, 2; sync = false)
		plot_scatter!(s, t, sin.(t); row = 1, col = 1, xlabel = raw"$t$", ylabel = raw"$u$", legend = "u")
		plot_heatmap!(s, xs, ys, U; row = 1, col = 2, colorbar_title = raw"$|E|$")
		plot_bar!(s, ["a", "b"], [1, 2]; row = 2, col = 1)
		plot_contour!(s, xs, ys, U; row = 2, col = 2)
		panel_labels!(s)
		s
	end
	# A fresh window first (the first export of a session differed too).
	PlotlySupply._retire_export_window_locked!(PlotlySupply._EXPORT_STATE; throw_errors = false)
	first_png = savefig(fig; format = "png")
	@test savefig(fig; format = "png") == first_png
	savefig(fig; format = "svg")
	savefig(plot_scatter(1:3, 1:3); format = "png")
	@test savefig(fig; format = "png") == first_png
	@test !PlotlySupply._finalize_figure!(fig)
end

@testset "r2 mres-02: an export interrupted while it writes its request leaves the channel usable" begin
	fig = plot_scatter(1:10, sin.(1:10); xlabel = "x", title = "R2-INTERRUPT")
	reference = savefig(fig; format = "png")
	for trial in 1:4
		task = @async savefig(fig; format = "svg")
		yield()   # the export runs up to its first wait: writing its first request
		istaskdone(task) || schedule(task, InterruptException(); error = true)
		try
			wait(task)
		catch
		end
		# The next export works and draws the same image (before the fix it
		# failed: "invalid response format from Electron").
		@test savefig(fig; format = "png") == reference
	end
end

@testset "r2 mres-05: an export backend whose Electron process died is released" begin
	fig = plot_scatter(1:10, cos.(1:10))
	savefig(fig; format = "png")
	state = PlotlySupply._EXPORT_STATE
	for k in 1:2
		app = state.app
		proc = app.proc
		@test proc isa Base.Process
		# The Electron process this test's exports started (its own handle).
		kill(proc, Base.SIGKILL)
		@test timedwait(() -> process_exited(proc), 30.0) === :ok
		@test !isempty(savefig(fig; format = "png"))
		@test state.app !== app
		@test !any(a -> a === app, PlotlySupply._OWNED_ELECTRON_APPS)
		@test !isopen(app.connection)
		@test !isopen(proc.in)
	end
	@test count(a -> !process_exited(a.proc), PlotlySupply._OWNED_ELECTRON_APPS) >= 1
end

@testset "r2 platform-deps-01: a timed-out Electron start leaves no Electron process behind" begin
	if Sys.isunix()
		dir = mktempdir()
		pidfile = joinpath(dir, "pid")
		hang = joinpath(dir, "hang-electron")
		# An "Electron" that starts and never connects.
		write(hang, "#!/bin/sh\necho \$\$ > '$(pidfile)'\nexec sleep 300\n")
		chmod(hang, 0o755)
		code = """
		using PlotlySupply
		ec = PlotlySupply._electroncall()
		Core.eval(ec.Electron_jll, :(electron_path = $(repr(hang))))
		msg = try
			savefig(plot_scatter(1:3, [1, 4, 9]); format = "svg", timeout = 5)
			"no error"
		catch err
			sprint(showerror, err)
		end
		println("MESSAGE ", msg)
		println("RUNNING ", count(p -> !process_exited(p), PlotlySupply._live_child_processes()))
		flush(stdout)
		exit(0)
		"""
		r = _r2_subprocess(code; limit_s = 240)
		@test r.finished
		@test occursin("MESSAGE savefig: the Electron renderer did not start within 5.0 s", r.output)
		@test occursin("RUNNING 0", r.output)
		@test isfile(pidfile)
		if isfile(pidfile)
			pid = parse(Int, strip(read(pidfile, String)))
			# The spawned process is gone (`ps -p` lists no such process).
			@test !success(pipeline(`ps -p $pid`; stdout = devnull, stderr = devnull))
		end
	end
end

@testset "r2 mres-06: a label change in a live SubplotFigure does not re-send the data" begin
	n = 1000
	sf = subplots(1, 2; show = false)
	try
		plot_heatmap!(sf, rand(n, n); row = 1, col = 1)
		plot_scatter!(sf, 1:3, 1:3; row = 1, col = 2)
		sp = getfield(sf, :fig)
		@test sp isa PlotlySupply.SyncPlot
		xlabel!(sf, "warm"; row = 1, col = 2)
		bytes = @allocated xlabel!(sf, "R2 LABEL"; row = 1, col = 2)
		# Measured 283 MB (the whole 10^6-value heatmap as JSON text) before,
		# 0.9 MB after: the label goes as a relayout.
		@test bytes < 20_000_000
		# The window shows the new label.
		js = """
		(function() {
		  const gd = document.getElementById($(PlotlySupply._json_js(sp.divid)));
		  return gd && gd.layout && gd.layout.xaxis2 && gd.layout.xaxis2.title ? gd.layout.xaxis2.title.text : null;
		})()
		"""
		@test PlotlySupply._ec_run(PlotlySupply._syncplot_backend(sp), sp.window, js) == "R2 LABEL"
		@test !PlotlySupply._finalize_figure!(sf)
	finally
		close(sf)
	end
end

@testset "r2 react!: a layout or trace the figure cannot hold is an ArgumentError before any change" begin
	# A plain Plot (no window): the traces were written before the layout's
	# `convert` raised a MethodError, so the figure was left half replaced.
	p = plot_scatter(1:3, [1.0, 4.0, 9.0])
	odd = PlotlyBase.Layout(IdDict{Symbol, Any}(:title => "odd"))
	@test _r2_rejects(() -> react!(p, [PlotlyBase.scatter(y = [1, 2])], odd), p, "react!: the layout is a ")
	@test p.data[1][:y] == [1.0, 4.0, 9.0]
	# The same call with a layout it can hold replaces both.
	@test react!(p, [PlotlyBase.scatter(y = [5, 6])], PlotlyBase.Layout(title = "ok")) === p
	@test p.data[1][:y] == [5, 6]
	@test p.layout[:title] == "ok" || p.layout[:title][:text] == "ok"
end

@testset "r2 layout-fuzz-r2-01: an over-full 1x3 journal figure exports" begin
	# A five-line cell title over a 46 px wide cell whose x title wraps to eight
	# lines: the export copy wrote a 142 px bottom margin under a 95 px top one
	# at 255 px, and plotly.js threw "Something went wrong with axis scaling".
	xx = collect(range(0, 4; length = 20))
	yy = collect(range(0, 1; length = 8))
	Z = [sin(3a) * cos(2b) for a in xx, b in yy]
	for style in (:elsevier, :aps, :springer)
		fig = with_style(style) do
			sf = subplots(1, 3; sync = false)
			plot_scatter!(sf, 1:12, sin.(1:12); row = 1, col = 1)
			title!(sf, "Convergence of the mixed method on the unit square"; row = 1, col = 1)
			plot_heatmap!(sf, xx, yy, Z; row = 1, col = 2, equalar = true, colorbar_title = "I")
			plot_scatter!(sf, 1:12, cos.(1:12); row = 1, col = 3)
			xlabel!(sf, "normalised propagation distance along the guide (mm)"; row = 1, col = 3)
			ylabel!(sf, "error \$\\|u-u_h\\|_{L^2}\$"; row = 1, col = 3)
			panel_labels!(sf)
			sf
		end
		@test !PlotlySupply._finalize_figure!(fig)
		before = PlotlySupply.json(fig.plot)
		svg = try
			String(savefig(fig; format = "svg"))
		catch err
			@error "layout-fuzz-r2-01: the svg export failed" style exception = err
			nothing
		end
		@test svg isa String && occursin("<svg", svg)
		# The margins the renderer gets leave plotly.js's least plot height
		# (64 px, `minreducedheight`) between them.
		doc = PlotlyBase.JSON.parse(String(savefig(fig; format = "json")))
		H = Float64(doc["layout"]["height"])
		m = doc["layout"]["margin"]
		@test H - Float64(m["t"]) - Float64(m["b"]) >= 64 - 0.5
		@test PlotlySupply.json(fig.plot) == before
	end
end

@testset "r2 tests-ci-r2-04: no src helper is called only by the tests" begin
	# Each was defined in src and called only from tests (the tests checked
	# code no user path runs); the tests now read the functions the package
	# calls (`_fin_title_text`, `_axes_title_font_size`, `_fin_size_flag`,
	# `_s3_label_layout_tagged`, `_png_decode`).
	for name in (:_apply_showlegend!, :_axes_title_font, :_axes_title_text, :_fin_size_abandoned,
			:_plotlyjs_asset_uri, :_plotlyjs_command!, :_plotlyjs_command_script, :_png_size, :_s3_label_layout)
		@test !isdefined(PlotlySupply, name)
	end
end

@testset "r2 D25: plot/to_syncplot keywords of the wrong type are ArgumentErrors" begin
	t = PlotlyBase.scatter(y = [1, 2])
	for (call, prefix) in (
		(() -> plot(t; sync = "yes"), "plot: `sync`"),
		(() -> plot(t; config = 1), "plot: `config`"),
		(() -> plot(t; layout = 1), "plot: `layout`"),
		(() -> plot([t]; frames = 1), "plot: `frames`"),
		(() -> plot(t; timeout_s = "5"), "plot: `timeout_s`"),
		(() -> plot(t; title = 3), "plot: `title`"),
		(() -> plot(t; height = true), "plot: `height`"),
	)
		err = _r2_err(call)
		@test err isa ArgumentError && startswith(err.msg, prefix)
	end
	p = plot_scatter(1:3, 1:3)
	for kw in ((width = "wide",), (show = 1,), (autoplay = "no",), (title = :t,))
		@test _r2_rejects(() -> to_syncplot(p; kw...), p, "to_syncplot: `$(first(keys(kw)))`")
	end
	# The valid forms are unchanged.
	@test plot(t; sync = false, width = 500, title = "ok") isa PlotlyBase.Plot
end
