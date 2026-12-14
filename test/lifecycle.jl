using Test, PlotlySupply
using PlotlySupply: PlotlyBase
isdefined(@__MODULE__, :_PLOTLYSUPPLY_TESTUTILS) || include("testutils.jl")

# SyncPlot windows (lifecycle, MathJax pages, renderer transactions), the
# PlotlyJS-style entry points and the user-error contract of the API verbs.
# Windows are driven by a fake ElectronCall backend; one testset opens a real
# window and one runs a fresh Julia process.

_lc_err(f) = try
	f()
	nothing
catch err
	err
end

function _lc_argerr(f, prefix)
	err = _lc_err(f)
	ok = err isa ArgumentError && startswith(err.msg, prefix)
	ok || @info "unexpected error" prefix err
	return ok
end

struct _LCReplyIO <: IO
	replies::Vector{String}
end
Base.write(::_LCReplyIO, s::String) = ncodeunits(s)
Base.flush(::_LCReplyIO) = nothing
Base.readline(io::_LCReplyIO) = isempty(io.replies) ? "" : popfirst!(io.replies)

mutable struct _LCReplyApp
	exists::Bool
	connection::_LCReplyIO
	comm_lock::ReentrantLock
end

@testset "Electron transport counts malformed replies as received" begin
	PS = PlotlySupply
	ec = PS._electroncall()
	for old_count in (0, 1)
		replies = ["{malformed"]
		old_count == 1 && push!(replies, "{discarded")
		push!(replies, "{\"data\":\"ready\"}")
		app = _LCReplyApp(true, _LCReplyIO(replies), ReentrantLock())
		PS._ec_state(app).owed = old_count
		@test_throws ArgumentError PS._ec_run(ec, app, "'ready'")
		@test PS._ec_owed(app) == old_count
		@test PS._ec_native(() -> :native, ec, app) === :native
		@test PS._ec_owed(app) == 0
		@test PS._ec_run(ec, app, "'ready'") == "ready"
	end
end

# Fake ElectronCall: Window, run, isopen, close, msgchannel, load, toggle_devtools.
mutable struct _LCWindow
	exists::Bool
	msg_channel::Channel{Any}
	width::Int
	height::Int
	use_content_size::Bool
	title::String
	close_calls::Int
	devtools::Int
end

mutable struct _LCElectron
	windows::Vector{_LCWindow}
	scripts::Vector{String}
	loads::Vector{String}
	load_error::Union{Nothing,Exception}
end
_LCElectron() = _LCElectron(_LCWindow[], String[], String[], nothing)

function Base.getproperty(ec::_LCElectron, name::Symbol)
	name === :Window && return (app, uri; width, height, title, show, useContentSize) ->
		(w = _LCWindow(true, Channel{Any}(1), width, height, useContentSize, String(title), 0, 0); push!(getfield(ec, :windows), w); w)
	name === :isopen && return w -> w.exists
	name === :close && return w -> (w.close_calls += 1; w.exists = false; isopen(w.msg_channel) && close(w.msg_channel); nothing)
	name === :msgchannel && return w -> w.msg_channel
	name === :toggle_devtools && return w -> (w.devtools += 1; nothing)
	name === :run && return (w, script) -> (push!(getfield(ec, :scripts), String(script)); "ok")
	name === :load && return function (w, uri)
		getfield(ec, :load_error) === nothing || throw(getfield(ec, :load_error))
		push!(getfield(ec, :loads), String(uri))
		nothing
	end
	return getfield(ec, name)
end

_lc_window(ec, p = Plot(scatter(y = [1, 2])); kwargs...) =
	PlotlySupply._create_syncplot_window(ec, p; app = :fake, show = false, kwargs...)

# A SyncPlot whose renderer answers each script with the next queued outcome
# ("ok" when none is queued; an Exception is thrown).
mutable struct _LCRenderer
	open::Bool
	scripts::Vector{String}
	outcomes::Vector{Any}
end

function _lc_syncplot(p::Plot; outcomes = Any[], register = false)
	r = _LCRenderer(true, String[], collect(Any, outcomes))
	backend = (
		isopen = w -> r.open,
		close = w -> (r.open = false; nothing),
		run = (w, script) -> begin
			push!(r.scripts, String(script))
			o = isempty(r.outcomes) ? "ok" : popfirst!(r.outcomes)
			o isa Exception && throw(o)
			o
		end,
	)
	sp = SyncPlot(p, nothing, :window, "div", PlotlySupply._SyncPlotResources(nothing, backend))
	register && PlotlySupply._register_displayed_syncplot!(p, sp)
	return sp, r
end

_lc_fixture() = Plot([scatter(x = [1, 2, 3], y = [1, 2, 3], name = "a"), scatter(x = [4, 5], y = [4, 5], name = "b")],
	Layout(title = "OLDTITLE"))

function _lc_with_mathtext(f)
	previous = get_default_mathtext()
	try
		return f()
	finally
		set_default_mathtext!(previous.enabled; size = previous.size, font = previous.font,
			inherit_text_font = previous.inherit_text_font)
	end
end

@noinline function _lc_unreferenced(ec; show)
	sp = PlotlySupply._create_syncplot_window(ec, Plot(scatter(y = [1, 2, 3])); app = :fake, show = show)
	return (ref = WeakRef(sp), window = sp.window, tempdir = getfield(sp, :_resources).tempdir)
end

# Read a WeakRef in its own frame so the caller keeps no strong reference.
@noinline _lc_alive(ref::WeakRef) = ref.value isa SyncPlot

@testset "SyncPlot windows (fake backend)" begin
	@testset "window options" begin
		for (w, h) in ((-5, 720), (960, -1), (NaN, 720), (960, Inf), (0.3, 720), (true, 720))
			mktempdir() do tmp
				ec = _LCElectron()
				err = withenv(() -> _lc_err(() -> _lc_window(ec; width = w, height = h)), "TMPDIR" => tmp)
				@test err isa ArgumentError
				@test isempty(ec.windows) && isempty(readdir(tmp))   # nothing was created
			end
		end
		ec = _LCElectron()
		sp = _lc_window(ec; width = 0, height = 500.4, title = "A <&> title")
		window = only(ec.windows)
		@test (window.width, window.height, window.title) == (960, 500, "A <&> title")   # 0 is the default width
		@test window.use_content_size
		@test occursin("<title>A &lt;&amp;&gt; title</title>", read(joinpath(getfield(sp, :_resources).tempdir, "index.html"), String))
		@test msgchannel(sp) === window.msg_channel
		@test toggle_devtools(sp) === nothing && window.devtools == 1
		close(sp)
		@test !isopen(sp) && window.close_calls == 1
		@test_throws InvalidStateException toggle_devtools(sp)
		untitled = _lc_window(_LCElectron(); title = "")
		@test untitled.window.title == "PlotlySupply"
		close(untitled)
	end

	@testset "garbage collection closes hidden windows only" begin
		hidden = _lc_unreferenced(_LCElectron(); show = false)
		@test _wait_for_lifecycle(; collect = true) do
			!_lc_alive(hidden.ref) && hidden.window.close_calls == 1 && !ispath(hidden.tempdir)
		end
		visible = _lc_unreferenced(_LCElectron(); show = true)
		for _ in 1:5
			GC.gc(true)
			sleep(0.05)
		end
		@test _lc_alive(visible.ref) && visible.window.exists && isdir(visible.tempdir)
		# The user closes it: then it is released.
		visible.window.exists = false
		close(visible.window.msg_channel)
		@test _wait_for_lifecycle(() -> !_lc_alive(visible.ref) && !ispath(visible.tempdir); collect = true)
	end

	@testset "react!, redraw! and autoplay" begin
		frames = [frame(name = "f$i", data = [attr(y = [i, i])]) for i in 1:2]
		for autoplay in (true, false)
			ec = _LCElectron()
			sp = _lc_window(ec; autoplay = autoplay)
			@test react!(sp, Plot([scatter(y = [0, 0])], Layout(), frames)) === sp
			@test occursin("Plotly.newPlot", ec.scripts[end])
			@test occursin("if ($(autoplay)) Plotly.animate(div, null)", ec.scripts[end])
			@test !occursin("await Plotly.animate", ec.scripts[end])   # react! does not wait for the animation
			close(sp)
		end
		# redraw! re-renders the window from the Julia model, edited directly.
		ec = _LCElectron()
		sp = _lc_window(ec, Plot([scatter(y = [1, 2])], Layout(title = "t"), frames); autoplay = true)
		sp.plot.data[1][:y] = [7, 9]
		sp.plot.layout[:title] = "edited"
		@test redraw!(sp) === sp
		@test occursin("await Plotly.newPlot(div, [{\"type\":\"scatter\",\"y\":[7,9]}]", ec.scripts[end])
		@test occursin("\"title\":\"edited\"", ec.scripts[end]) && occursin("if (false) Plotly.animate", ec.scripts[end])
		close(sp)
		@test_throws InvalidStateException redraw!(sp)
		q = Plot(scatter(y = [1]))
		@test redraw!(q) === q          # a Plot shown nowhere: nothing to do
	end

	@testset "MathJax settings reach open pages and captures" begin
		_lc_with_mathtext() do
			ec = _LCElectron()
			sp = _lc_window(ec; title = "Reload")
			index = joinpath(getfield(sp, :_resources).tempdir, "index.html")
			@test occursin("SVG: {font: \"Latin-Modern\"}", read(index, String))
			relayout!(sp; title = "a")
			@test isempty(ec.loads)                        # unchanged settings: no reload
			set_default_mathtext!(; font = "TeX", inherit_text_font = true)
			relayout!(sp; title = "b")
			@test length(ec.loads) == 1
			page = read(index, String)
			@test occursin("SVG: {font: \"TeX\"}", page) && occursin("var INHERIT = true;", page)
			@test occursin("<title>Reload</title>", page) && sp.plot.layout[:title] == "b"
			# A failed reload keeps the model; the next update reloads again.
			set_default_mathtext!(; font = "STIX-Web")
			ec.load_error = ErrorException("load failure")
			err = _lc_err(() -> relayout!(sp; title = "c"))
			@test occursin("load failure", sprint(showerror, err)) && sp.plot.layout[:title] == "b"
			ec.load_error = nothing
			relayout!(sp; title = "d")
			@test length(ec.loads) == 2 && sp.plot.layout[:title] == "d"
			# to_image and download_image capture an up-to-date page.
			set_default_mathtext!(; font = "Neo-Euler")
			@test to_image(sp; format = "svg") == "ok"
			@test length(ec.loads) == 3 && occursin("Plotly.toImage(div, {\"format\":\"svg\"})", ec.scripts[end])
			@test download_image(sp; format = "png", filename = "x") === nothing
			@test occursin("Plotly.downloadImage(div", ec.scripts[end])
			close(sp)
			@test_throws InvalidStateException to_image(sp)
		end
		withenv("PLOTLYSUPPLY_MATHJAX_SVG_FONT" => "bogus") do
			ec = _LCElectron()
			@test_throws ArgumentError _lc_window(ec)
			@test isempty(ec.windows)
		end
	end
end

@testset "set_default_mathtext! and mathtext" begin
	_lc_with_mathtext() do
		@test get_default_mathtext() == (enabled = true, size = "", font = "", inherit_text_font = nothing)
		# Font names are matched case-insensitively and stored canonically.
		@test set_default_mathtext!(; font = " stix-web ", inherit_text_font = true) ==
			(enabled = true, size = "", font = "STIX-Web", inherit_text_font = true)
		for bad in ((font = "bogus",), (font = "TeX\"); alert(1); (\"",), (size = "\\footnotesize", font = "TeX"), (bogus = 1,))
			@test _lc_argerr(() -> set_default_mathtext!(; bad...), "set_default_mathtext!")
		end
		@test get_default_mathtext().font == "STIX-Web"          # a rejected call changes nothing
		@test set_default_mathtext!(false) == (enabled = false, size = "", font = "", inherit_text_font = nothing)
		set_default_mathtext!()
		# font = "" falls back to PLOTLYSUPPLY_MATHJAX_SVG_FONT, then Latin-Modern.
		withenv("PLOTLYSUPPLY_MATHJAX_SVG_FONT" => "gyre-pagella") do
			@test occursin("SVG: {font: \"Gyre-Pagella\"}", String(savefig(plot_scatter(1:2, 1:2; title = raw"$x$"); format = "html")))
		end
		withenv("PLOTLYSUPPLY_MATHJAX_SVG_FONT" => "bogus") do
			@test_throws ArgumentError savefig(plot_scatter(1:2, 1:2; title = raw"$x$"); format = "html")
		end
		# Math size: an explicit size, then the package setting, then the style.
		with_style(:default; mathsize = "\\small") do
			@test mathtext("\$x\$") == "\$\\small{x}\$"
			@test mathtext("\$x\$"; size = "Large") == "\$\\Large{x}\$"
			@test mathtext("\$x\$"; size = "") == "\$x\$"
			set_default_mathtext!(; size = "normalsize")
			@test mathtext("\$x\$") == "\$\\normalsize{x}\$"
			set_default_mathtext!()
		end
		@test _lc_argerr(() -> with_style(() -> nothing, :default; mathsize = "\\footnotesize"), "with_style")
		@test_throws ArgumentError PlotStyle(; mathsize = "\\footnotesize")
	end
end

@testset "renderer transactions" begin
	# Success: one renderer command, then the model commits.
	for registered in (false, true)
		p = _lc_fixture()
		sp, r = _lc_syncplot(p; register = registered)
		target = registered ? p : sp            # a displayed Plot updates its window
		@test relayout!(target; title = "NEW") === target
		@test occursin("Plotly.relayout", only(r.scripts)) && p.layout[:title] == "NEW"
		close(sp)
	end

	# A renderer failure re-raises the error, keeps the model and redraws the
	# window from it.
	operations = (
		sp -> relayout!(sp; title = "x"),
		sp -> restyle!(sp, 1; marker_size = 17),
		sp -> update!(sp, 1, Dict(:name => "x"); layout = Layout(title = "x")),
		sp -> react!(sp, copy(sp.plot.data), Layout(title = "x")),
		sp -> addtraces!(sp, scatter(y = [3, 4])),
		sp -> deletetraces!(sp, 2),
		sp -> movetraces!(sp, 1),
		sp -> extendtraces!(sp, Dict(:y => [[99]]), [1]),
		sp -> add_hline!(sp, 12),
		sp -> plot_scatter!(sp, [1, 2], [3, 4]),
		sp -> set_legend!(sp; position = :bottom),
		sp -> update_xaxes!(sp; title_text = "x"),
		sp -> purge!(sp),
	)
	for op in operations
		p = _lc_fixture()
		before = json(p)
		primary = ErrorException("injected renderer failure")
		sp, r = _lc_syncplot(p; outcomes = Any[primary, "ok"])
		@test _lc_err(() -> op(sp)) === primary
		@test json(p) == before
		@test occursin("Plotly.newPlot", r.scripts[end]) && occursin("OLDTITLE", r.scripts[end])
		close(sp)
	end

	# The redraw fails too: the SyncPlot is marked out of sync, and the next
	# mutation redraws it before applying itself.
	p = _lc_fixture()
	before = json(p)
	sp, r = _lc_syncplot(p; outcomes = Any[ErrorException("first"), ErrorException("recovery")])
	err = _lc_err(() -> relayout!(sp; title = "x"))
	@test err isa PlotlySupply._SyncPlotDesynchronizationError
	@test occursin("first", sprint(showerror, err)) && occursin("recovery", sprint(showerror, err))
	@test json(p) == before
	@test relayout!(sp; title = "REPAIRED") === sp
	@test occursin("Plotly.newPlot", r.scripts[3]) && occursin("Plotly.relayout", r.scripts[4])
	@test p.layout[:title] == "REPAIRED"
	close(sp)

	# User errors and a closed window never reach the renderer.
	p = _lc_fixture()
	before = json(p)
	sp, r = _lc_syncplot(p)
	@test_throws ArgumentError deletetraces!(sp, 3)
	@test_throws ArgumentError addtraces!(sp, 4, scatter(y = [1]))
	@test_throws ArgumentError movetraces!(sp, [1], [1, 2])
	r.open = false
	@test_throws InvalidStateException relayout!(sp; title = "closed")
	@test isempty(r.scripts) && json(p) == before
	close(sp)

	# react!(sp, ::Plot) replaces the model only after the window drew it.
	old = _lc_fixture()
	sp, r = _lc_syncplot(old; outcomes = Any[ErrorException("draw failure"), "ok"], register = true)
	replacement = Plot(scatter(y = [9, 8]), Layout(title = "REPLACEMENT"))
	@test _lc_err(() -> react!(sp, replacement)) isa ErrorException
	@test sp.plot === old
	@test react!(sp, replacement) === sp && sp.plot === replacement
	close(sp)

	# A SubplotFigure mutation that fails keeps the model and the active cell.
	sf = subplots(1, 2; sync = false)
	plot_scatter!(sf, 1:2, [3, 4]; row = 1, col = 1)
	sp, r = _lc_syncplot(sf.plot; outcomes = Any[ErrorException("cell failure"), "ok"])
	setfield!(sf, :fig, sp)
	before = json(sf.plot)
	@test _lc_err(() -> plot_scatter!(sf, 5:6, 7:8; row = 1, col = 2, xlabel = "x")) isa ErrorException
	@test json(sf.plot) == before && (sf.current_row, sf.current_col) == (1, 1)
	@test plot_scatter!(sf, 5:6, 7:8; row = 1, col = 2, xlabel = "x2") === sf
	@test sf.plot.layout[:xaxis2][:title][:text] == "x2" && (sf.current_row, sf.current_col) == (1, 2)
	close(sp)
end

@testset "a SyncPlot settles layout after trace membership changes" begin
	x = [1.0, 2, 3]
	p = plot_scatter(x, x)
	incoming = heatmap(x = x, y = x, z = [a + b for a in x, b in x])
	original_trace = json(incoming)
	original_plot = json(p)
	sp, renderer = _lc_syncplot(p; outcomes = Any[ErrorException("draw failure"), "ok"])
	try
		@test_throws ErrorException addtraces!(sp, 1, incoming)
		@test json(p) == original_plot && json(incoming) == original_trace
		@test addtraces!(sp, 1, incoming) === sp
		@test p.data[1][:type] == "heatmap" && length(p.data) == 2
		@test PlotlySupply._finalize_figure!(p) === false
		@test length(renderer.scripts) == 3
		@test deletetraces!(sp, 1) === sp
		@test p.data[1][:type] == "scatter" && length(p.data) == 1
		@test PlotlySupply._finalize_figure!(p) === false
		@test length(renderer.scripts) == 4
	finally
		close(sp)
	end
end

# relayout!, restyle!, update! and react!(sp, data, layout) commit the
# settled model, as addtraces!/deletetraces! do, so the window draws what
# savefig exports: a heatmap given a wider grid kept the axis clip of the
# old grid (the window cut the new columns), and an equal-aspect field
# resized kept the fit of its old size.
@testset "a SyncPlot settles layout after relayout!, restyle!, update! and react!" begin
	PS = PlotlySupply
	U(nx, ny) = [sin(i / 3) * cos(j / 4) for i in 1:nx, j in 1:ny]
	grid30() = plot_heatmap(collect(1.0:30), collect(1.0:25), U(30, 25))
	wide = Dict(:x => [collect(1.0:40)], :z => [permutedims(U(40, 25))])
	clipmax(p) = p.layout[:xaxis][:autorangeoptions][:clipmax]
	for op in (sp -> restyle!(sp, 1; x = wide[:x], z = wide[:z]),
			sp -> restyle!(sp, [1], wide),
			sp -> update!(sp, 1, wide),
			sp -> react!(sp, grid30().data, sp.plot.layout) === sp &&
				react!(sp, plot_heatmap(collect(1.0:40), collect(1.0:25), U(40, 25)).data, sp.plot.layout))
		p = grid30()
		@test clipmax(p) == 30.5
		sp, r = _lc_syncplot(p)
		op(sp)
		@test clipmax(p) == 40.5
		@test PS._finalize_figure!(p) === false
		@test occursin("Plotly.react", r.scripts[end]) && occursin("40.5", r.scripts[end])
		close(sp)
	end
	# A renderer failure keeps the model as it was.
	p = grid30()
	before = json(p)
	sp, r = _lc_syncplot(p; outcomes = Any[ErrorException("draw failure"), "ok"])
	@test_throws ErrorException restyle!(sp, 1; x = wide[:x], z = wide[:z])
	@test json(p) == before
	close(sp)
	# A size change refits an equal-aspect field.
	x = collect(range(-2, 2; length = 21))
	field() = plot_heatmap(x, x, [exp(-(a^2 + b^2)) for a in x, b in x]; equalar = true)
	p = field()
	sp, r = _lc_syncplot(p)
	relayout!(sp; width = 420, height = 640)
	resized = field()
	relayout!(resized; width = 420, height = 640)
	PS._finalize_figure!(resized)
	@test json(p) == json(resized)
	@test PS._finalize_figure!(p) === false
	close(sp)
	# A figure with a single `$` and no math (a currency tick prefix) draws
	# without waiting for MathJax: the `$` of the JavaScript a settling call
	# sends made a `$...$` pair with it (15 s with the CDN hanging), while a
	# figure with math still waits.
	for (title, waits) in (("plain", false), (raw"$\alpha$", true))
		p = plot_scatter(1:3, [1.0, 2.0, 3.0]; title = title)
		relayout!(p; yaxis_tickprefix = "\$")
		sp, r = _lc_syncplot(p)
		relayout!(sp; width = 520, height = 400)
		@test occursin("Plotly.react", r.scripts[end])
		@test occursin("__plotlysupplyLoadMathJax", r.scripts[end]) == waits
		close(sp)
	end
	# A call after which the figure is settled keeps its incremental update.
	p = grid30()
	sp, r = _lc_syncplot(p)
	restyle!(sp, 1; colorscale = "Viridis")
	@test occursin("Plotly.restyle", only(r.scripts))
	relayout!(sp; title = "SETTLED")
	@test occursin("Plotly.relayout", r.scripts[end]) && p.layout[:title] == "SETTLED"
	close(sp)

	# The window draws the same figure as a fresh window of the model.
	ec = PS._electroncall()
	query(sp, code) = PS._ec_run(ec, sp.window,
		"(function () { const L = document.getElementById($(PS._json_js(sp.divid)))._fullLayout; return $code; })()")
	live = to_syncplot(grid30(); show = false)
	resized = to_syncplot(field(); show = false)
	fresh = nothing
	try
		restyle!(live, 1; x = wide[:x], z = wide[:z])
		@test query(live, "L.xaxis.range") == [0.5, 40.5]
		relayout!(resized; width = 420, height = 640)
		fresh = to_syncplot(PS._clone_plot_model(resized.plot); show = false)
		area(sp) = Float64.(query(sp, "[L.xaxis._length, L.yaxis._length, L.xaxis._offset, L.yaxis._offset]"))
		@test isapprox(area(resized), area(fresh); atol = 1e-6)
		# A zoom of the equal-aspect field draws the range asked for, as a
		# fresh window of the model does: the react kept the axis' earlier
		# input range, which the aspect constraint widened ([-1.093, 1]).
		for zoom in (sp -> relayout!(sp; xaxis_range = [-1, 1]),
				sp -> update!(sp; layout = Layout(xaxis_range = [-1.5, 1.5])))
			close(fresh)
			fresh = nothing
			zoom(resized)
			fresh = to_syncplot(PS._clone_plot_model(resized.plot); show = false)
			drawn(sp) = Float64.(query(sp, "L.xaxis.range.concat(L.yaxis.range, [L.xaxis._length, L.yaxis._length])"))
			@test isapprox(drawn(resized), drawn(fresh); atol = 1e-6)
		end
	finally
		close(live)
		close(resized)
		fresh === nothing || close(fresh)
	end
end

@testset "plot and to_syncplot entry points" begin
	t1, t2 = scatter(y = [1, 2]), scatter(y = [2, 1])
	lay = Layout(title = attr(text = "WANTED"))
	fr = frame(name = "fr", data = [attr(y = [3, 4])])
	@test plot(t1; layout = lay).layout === lay
	@test plot(t1, t2; layout = lay).data == [t1, t2]
	@test plot([t1, t2], lay).data == [t1, t2]
	@test plot(t1, lay, [fr]).frames == [fr]
	@test plot(t1; frames = [fr]).frames == [fr]
	@test plot(lay).layout === lay
	@test plot(t1; config = PlotConfig(displaylogo = false)).config.displaylogo == false
	fig = Plot(t1)
	@test plot(fig) === fig
	@test plot(Any[t1, t2]).data == [t1, t2]           # an untyped vector of traces
	@test isempty(plot(Any[]).data)
	@test plot(t1; sync = false, title = "raw", width = 500, height = 400.0, show = false, autoplay = false, timeout_s = 1) isa Plot
	for call in (() -> plot(Any[t1, 1]), () -> plot(t1, Layout(); layout = lay), () -> plot(Plot(t1); layout = lay),
			() -> plot(t1; synch = true), () -> plot(t1; sync = false, bogus = 1), () -> plot(t1; width = -1),
			() -> plot(1:3, [4, 5, 6]), () -> plot("nonsense"), () -> plot(subplots(1, 2; sync = false)))
		@test _lc_argerr(call, "plot: ")
	end
	@test occursin("plot_scatter", _lc_err(() -> plot(sin, 0, 1)).msg)   # names the accepted forms
	# Wrong types are user errors naming the keyword.
	for (kw, needle) in (((show = "yes",), "plot: `show`"), ((width = "wide",), "plot: `width`"), ((sync = "yes",), "plot: `sync`"),
			((config = 1,), "plot: `config`"), ((layout = 1,), "plot: `layout`"), ((timeout_s = "5",), "plot: `timeout_s`"),
			((title = 3,), "plot: `title`"), ((height = true,), "plot: `height`"))
		@test _lc_argerr(() -> plot(t1; kw...), needle)
	end
	@test _lc_argerr(() -> plot([t1]; frames = 1), "plot: `frames`")
	pf = plot_scatter(1:3, 1:3)
	before = json(pf)
	for kw in ((width = "wide",), (show = 1,), (autoplay = "no",), (title = :t,))
		@test _lc_argerr(() -> to_syncplot(pf; kw...), "to_syncplot: `$(first(keys(kw)))`")
	end
	@test json(pf) == before
	for value in (42, subplots(1, 1; sync = false), nothing)
		@test _lc_argerr(() -> to_syncplot(value), "to_syncplot: ")
	end
	headless = SyncPlot(Plot(t1), nothing, nothing, "headless")
	@test to_syncplot(headless) === headless
	@test _lc_argerr(() -> to_syncplot(headless; widht = 10), "to_syncplot: unsupported keyword argument(s) `widht`")
	names = propertynames(headless)
	@test allunique(names) && :plot in names && :data in names && :_resources ∉ names
	sf = subplots(1, 2; sync = false)
	plot_scatter!(sf, 1:3, [1.0, 2.0, 3.0])
	@test startswith(sprint(show, sf), "SubplotFigure(1x2 grid, active cell (1, 1), Plot with 1 trace)")
end

@testset "user errors are ArgumentErrors naming the function" begin
	x = [1.0, 2.0, 3.0]
	fig = plot_scatter(1:3, x; legend = "a")
	sf = subplots(1, 2; sync = false)
	tr = scatter(x = [1], y = [1.0])
	notfig = "the first argument must be the figure (a Plot, SyncPlot or SubplotFigure)"
	Time, Second = PlotlySupply.Dates.Time, PlotlySupply.Dates.Second
	Z = [1.0 2 3; 4 5 6; 7 8 9; 10 11 12]
	before = (json(fig), json(sf))
	for (call, prefix) in (
		# grids
		(() -> subplots(0, 2; sync = false), "subplots: `rows` must be positive"),
		(() -> subplots(1, 2; sync = false, bogus = 1), "subplots: unsupported keyword"),
		(() -> subplots(1, 2; sync = false, specs = [Spec() 3]), "subplots:"),
		(() -> subplots(2, 2; sync = false, specs = [Spec(colspan = 2) Spec(); Spec() Spec()]), "subplots:"),
		(() -> subplots(2, 2; sync = false, specs = [missing Spec(rowspan = 2); Spec(colspan = 2) missing]), "subplots: the spans of"),
		(() -> subplots(1, 2; sync = false, width_ratios = [1, 0]), "subplots:"),
		(() -> subplots(1, 2; sync = false, subplot_titles = ["a", "b", "c"]), "subplots:"),
		(() -> subplot!(sf, 3), "subplot!: `index` must be in 1:2"),
		(() -> subplot!(sf, 1, 1; bogus = 1), "subplot!: unsupported keyword"),
		(() -> subplot!(nothing, 1, 1), "subplot!: the first argument must be a SubplotFigure"),
		(() -> make_subplots(rows = 0), "make_subplots: `rows` must be a positive integer"),
		(() -> make_subplots(cols = 2, column_widths = [1.0]), "make_subplots:"),
		(() -> inset!(fig, [0.5, 0.5, 0.3, 0.3]), "inset!: only a SubplotFigure has insets"),
		(() -> inset!(sf, (0.5, 0.5, 0.4, 0.4); background = "nocolor"), "inset!: `background`"),
		(() -> mgrid(), "mgrid:"),
		(() -> mgrid([1 2; 3 4]), "mgrid:"),
		(() -> json(fig, -1), "json:"),
		# compat verbs: trace indices and keywords
		(() -> restyle!(fig, 5; opacity = 0.5), "restyle!: trace index 5 is out of range 1:1"),
		(() -> update!(fig, 0; opacity = 0.5), "update!: trace index 0"),
		(() -> deletetraces!(fig, 1, 1), "deletetraces!:"),
		(() -> movetraces!(fig, 0, 1), "movetraces!: trace index 0"),
		(() -> addtraces!(fig, 0, tr), "addtraces!: trace index 0 is out of range 1:2"),
		(() -> extendtraces!(fig, Dict(:y => [[5.0], [6.0]]), [1, 1]), "extendtraces!: `indices` must not contain duplicates"),
		(() -> prependtraces!(fig, Dict(:a => 1), [1]), "prependtraces!: update attribute :a must be a vector"),
		(() -> purge!(fig; bogus = 1), "purge!: unsupported keyword argument(s) `bogus`"),
		(() -> react!(fig, copy(fig.data), fig.layout; bogus = 1), "react!: unsupported keyword"),
		(() -> savejson(fig, "x.json"; bogus = 1), "savejson: unsupported keyword"),
		(() -> add_trace!(fig, tr; colum = 1), "add_trace!: unsupported keyword argument(s) `colum`"),
		(() -> add_trace!(make_subplots(rows = 1, cols = 1), tr; row = 2, col = 1), "add_trace!:"),
		(() -> add_trace!(make_subplots(rows = 1, cols = 2, specs = [Spec(kind = "polar") Spec()]), tr; row = 1, col = 1),
			"add_trace!: a scatter trace is drawn in a \"xy\" subplot, but cell (1, 1) is \"polar\""),
		# text, legend and figure verbs
		(() -> title!(fig, "T"; fontsiz = 9), "title!: unsupported keyword argument(s) `fontsiz`"),
		(() -> set_legend!(fig; positon = :top), "set_legend!: unsupported keyword"),
		(() -> set_legend!(fig; position = 3), "set_legend!: `position` must be a Symbol"),
		(() -> subplot_legends!(sf; position = 3), "subplot_legends!: `position` must be a Symbol"),
		(() -> panel_labels!(sf; styel = :paren), "panel_labels!: unsupported keyword"),
		(() -> legend_entry!(fig, "x"; colr = "red"), "legend_entry!: unsupported keyword argument(s) `colr`"),
		(() -> legend_entry!(sf, "x"; colr = "red"), "legend_entry!: unsupported keyword"),
		(() -> vline!(fig, "a"), "vline!:"),
		(() -> add_recession_bands!(fig; colr = "red"), "add_recession_bands!: `colr` is not a shape attribute"),
		(() -> xlabel!(nothing, "x"), "xlabel!: $(notfig)"),
		(() -> colorbar!(1), "colorbar!: $(notfig)"),
		(() -> set_fonts!(Dict(:a => 1); size = 10), "set_fonts!: $(notfig)"),
		(() -> set_default_legend_position!(3), "set_default_legend_position!: legend position must be a Symbol"),
		(() -> set_default_template!(:plotly_white; bogus = 1), "set_default_template!: unsupported keyword"),
		(() -> register_style!(:never_registered, PlotStyle(); bogus = 1), "register_style!: unsupported keyword"),
		# constructors
		(() -> plot_scatter(1:3, 1:3; foo = 1), "plot_scatter:"),
		(() -> plot_area(1:3, 1:3; stack = "yes"), "plot_area"),
		(() -> plot_scatter3d([x, x], [x, x], x), "plot_scatter3d: `x` contains multiple series but `z` contains one series."),
		(() -> plot_kde([1e308, -1e308, 0.0]), "plot_kde: the curve of `x` would span"),
		(() -> plot_histogram([0.5]; bins = (0, 1, 1e-12)), "plot_histogram: `bins` (0, 1, 1.0e-12) declares 1.0e12 bins"),
		(() -> plot_heatmap([0, 2, 1, 3], 1:3, Z), "plot_heatmap:"),
		(() -> plot_heatmap([Time(1), Time(2), Time(4), Time(8)], 1:3, Z), "plot_heatmap: `x` holds Time values"),
		(() -> plot_contour(Second.([1, 2, 4, 8]), 1:3, Z), "plot_contour: `x` holds Second values"),
		(() -> plot_heatmap(["a", "a", "b", "c"], 1:3, Z), "plot_heatmap: `x` repeats the category \"a\""),
		(() -> plot_sunburst(["r", "a", "b"], ["", "q", "r"]), "plot_sunburst: `parents[2]` is \"q\", which is not one of the labels"),
		(() -> plot_treemap(["r", "a"], ["", "r"]; values = [1, 5], branchvalues = "total"), "plot_treemap: with `branchvalues = \"total\"`"),
		(() -> plot_sunburst(["r", "a", "b"], ["", "b", "a"]), "plot_sunburst: the sector \"a\" is its own ancestor"),
		(() -> plot_treemap(1:3, 1:3), "plot_treemap: no sector is a root"),
		(() -> plot_pie!(plot_pie([1]), [2]; colors = ["nocolor"]), "plot_pie!: `colors[1]`"),
		(() -> plot_parcoords(["a" => [1, 2]]; line_color = "nocolor"), "plot_parcoords: `line_color`"),
		(() -> plot_scattergeo([0.0], [0.0]; mode = "zzqq"), "plot_scattergeo: `mode` must combine"),
		(() -> plot_scattergeo([0.0], [0.0]; projection = "zzqq"), "plot_scattergeo: `projection` must be one of"),
		(() -> plot_choropleth(["USA"], [1.0]; scope = "mars"), "plot_choropleth: `scope`"),
		(() -> plot_bar(["a", "b"], [1, 2]; base = "zzqq"), "plot_bar: `base` entries must be finite numbers"),
		# option types and sizes past what plotly draws
		(() -> subplots(1, 1; sync = false, show = 1), "subplots: "),
		(() -> subplots(typemax(Int128), 1; sync = false), "subplots: `rows`"),
		(() -> make_subplots(rows = typemax(Int128), cols = 1), "make_subplots: `rows`"),
		(() -> plot_scatter(1:3, 1:3; width = 1e19), "plot_scatter: `width`"),
		(() -> plot_heatmap(Z; height = 1e308), "plot_heatmap: `height`"),
		(() -> plot_surface(Z; fontsize = 1e308), "plot_surface: `fontsize`"),
		(() -> xlabel!(sf, "x"; row = typemax(Int128), col = 1), "xlabel!: `row`"),
		(() -> set_default_legend_position!(:nowhere), "set_default_legend_position!: unknown legend position :nowhere"),
		(() -> update!(fig, Inf), "update!:"),
		(() -> json(fig; bogus = 1), "json:"),
		(() -> savefig(fig, ""), "savefig: the file name is empty"),
		(() -> savejson(fig, joinpath(tempdir(), "no-such-dir-$(getpid())", "x.json")), "savejson:"),
		# utilities
		(() -> mathtext("a"; bogus = 1), "mathtext: unsupported keyword"),
		(() -> colormap_colors("viridis", 3; bogus = 1), "colormap_colors: unsupported keyword"),
		(() -> lighten("#000000", 0.5; bogus = 1), "lighten: unsupported keyword"),
		(() -> log_ticks(1, 100; bogus = 1), "log_ticks: unsupported keyword"),
	)
		@test _lc_argerr(call, prefix)
	end
	@test (json(fig), json(sf)) == before          # no failed call changed a figure
	@test !isfile("x.json")

	# The valid forms of the same calls.
	@test make_subplots(rows = 1, cols = 2, column_widths = [0.3, 0.7]).layout[:xaxis][:domain][2] < 0.5
	a, b = mgrid(1:3, 1:2)
	@test size(a) == (3, 2) && a[:, 1] == 1:3 && b[1, :] == 1:2
	@test lighten("#000000", 0.5) == "#808080"
	@test log_ticks(4, 32; base = 2) == [4.0, 8.0, 16.0, 32.0]
	@test plot_heatmap(PlotlySupply.Dates.Date(2020, 1, 1) .+ PlotlySupply.Dates.Day.(0:3), 1:3, Z) isa Plot
	@test plot_heatmap([3, 2, 1, 0], 1:3, Z) isa Plot   # decreasing coordinates are monotonic
	@test plot_sunburst(["a", "b"], ["q", "q"]) isa Plot   # the one unknown parent becomes the root
	@test plot_bar(["a", "b"], [1, 2]; base = "2020-01-02").data[1][:base] == "2020-01-02"
	@test plot_histogram([0.5]; bins = (0, 1, 1e-5)) isa Plot   # 100 000 bins: the bound itself
	@test plot_pie([1, 2]; colors = ["red", "#00ff00"]).data[1][:marker][:colors] == ["red", "#00ff00"]
	p = plot_scatter(1:3, x)
	@test extendtraces!(p, Dict(:y => [[4.0]]), [1]) === p && p.data[1][:y] == [1.0, 2.0, 3.0, 4.0]
	dates = [PlotlySupply.Dates.Date(2006, 1, 1), PlotlySupply.Dates.Date(2010, 6, 1)]
	band = only(add_recession_bands!(plot_scatter(dates, [1.0, 2.0]); fillcolor = "red", opacity = 0.2, line_color = "blue"))
	@test band[:fillcolor] == "red" && band[:line][:color] == "blue" && band[:layer] == "below"
	@test band[:x0] == PlotlySupply.Dates.Date(2008, 1, 1) && band[:x1] == PlotlySupply.Dates.Date(2009, 7, 1)
	legend_entry!(sf, "entry"; color = "red", row = 1, col = 2)
	@test sf.plot.data[end][:name] == "entry"
end

@testset "constructors keep the caller's arrays" begin
	x, y = collect(1.0:5), [2.0, 1, 4, 3, 5]
	saved = (copy(x), copy(y))
	fig = plot_scatter(x, y)
	@test fig.data[1][:x] === x && fig.data[1][:y] === y        # referenced, not copied
	U = rand(4, 3)
	@test parent(plot_heatmap(1:4, 1:3, U).data[1][:z]) === U  # a lazy transpose of the user's matrix
	plot_scatter!(fig, x, y; legend = "again")
	relayout!(fig; title = "t")
	@test (x, y) == saved                                       # never written
	# Lazy array inputs serialize exactly like their collected values.
	lazy = PermutedDimsArray(reshape(collect(1.0:6.0), 3, 2), (2, 1))
	lx, ly = reinterpret(Float64, [1.0, 2.0, 3.0]), view([1.0, 5.0, 2.0, 7.0], 1:2)
	@test json(plot_heatmap(ly, lx, lazy)) == json(plot_heatmap(collect(ly), collect(lx), collect(lazy)))
	@test json(plot_contour(lazy)) == json(plot_contour(collect(lazy)))
end

@testset "a real Electron window" begin
	fig = plot_scatter(1:3, [1.0, 4.0, 9.0]; title = raw"$\alpha^2$", xlabel = raw"$x_i$", ylabel = "plain")
	sp = to_syncplot(fig; show = false, title = "Real <Title>", width = 640.0, height = 520.0)
	ec = PlotlySupply._syncplot_backend(sp)
	js(code) = Base.invokelatest(() -> ec.run(sp.window, code))
	div = "document.getElementById($(PlotlySupply._json_js(sp.divid)))"
	try
		@test Base.invokelatest(() -> ec.run(sp.window.app,
			"require('electron').BrowserWindow.fromId($(sp.window.id)).getTitle()")) == "Real <Title>"
		@test js("[window.innerWidth, window.innerHeight]") == [640, 520]
		# plotly.js wraps each MathJax-typeset label in g.<name>-math-group.
		groups() = sort!(String.(js("Array.from(document.querySelectorAll('g[class\$=\"-math-group\"]')).map(g => g.getAttribute('class'))")))
		@test _wait_for_lifecycle(() -> groups() == ["gtitle-math-group", "xtitle-math-group"]; timeout = 30.0)
		relayout!(sp; title = "after relayout")
		@test js("$div._fullLayout.title.text") == "after relayout"
		@test add_vline!(sp, 2; line_color = "red") === sp
		@test js("$div._fullLayout.shapes.length") == 1 && length(sp.plot.layout[:shapes]) == 1
	finally
		close(sp)
	end
	@test !isopen(sp)
	@test_throws InvalidStateException relayout!(sp; title = "closed")
end

# A renderer request abandoned by Ctrl-C still owes its reply. Every request
# PlotlySupply sends pairs its reply by a tag (`_ec_run`), so the next request
# skips the stale one: the size measurement of a window that frames a 3-D
# scene (when it opens, and after a change), and `toggle_devtools`.
@testset "interrupted window measurements and devtools keep replies paired" begin
	PS = PlotlySupply
	ec = PS._electroncall()
	marker = "[d._fullLayout.width, d._fullLayout.height]"
	# Main-process script: the next renderer request carrying `marker` (of the
	# window `id`, or of the next window created) waits `ms` before it runs;
	# `flag` is written when that request arrives.
	function delay_measure_js(id, ms, flag)
		arm = "function (wc) { const run = wc.executeJavaScript.bind(wc); " *
			"wc.executeJavaScript = function (code, gesture) { " *
			"if (String(code).indexOf($(PS._json_js(marker))) === -1) return run(code, gesture); " *
			"wc.executeJavaScript = run; require('fs').writeFileSync($(PS._json_js(flag)), 'delayed'); " *
			"return new Promise(function (r) { setTimeout(r, $(ms)); }).then(function () { return run(code, gesture); }); }; }"
		id === nothing && return "(function () { const arm = $arm; global.__ps_next_window = function (e, w) { arm(w.webContents); }; " *
			"require('electron').app.once('browser-window-created', global.__ps_next_window); return 'armed'; })()"
		return "(function () { ($arm)(require('electron').BrowserWindow.fromId($(id)).webContents); return 'armed'; })()"
	end
	xx = collect(range(-2, 2; length = 12))
	Z = [exp(-a^2 - b^2) for a in xx, b in xx]
	probe = to_syncplot(plot_scatter(1:3, [1.0, 2.0, 3.0]; title = "PROBE"); show = false)
	app = probe.app
	sf = nothing
	mktempdir() do dir
		try
			# A window opening a 3-D figure without a size measures its page.
			flag = joinpath(dir, "opening")
			@test PS._ec_run(ec, app, delay_measure_js(nothing, 3000, flag)) == "armed"
			opening = @async to_syncplot(plot_surface(xx, xx, Z); show = false)
			@test _wait_for_lifecycle(() -> isfile(flag); timeout = 60.0)
			schedule(opening, InterruptException(); error = true)
			_lc_err(() -> wait(opening))
			sleep(3.5)                                   # the stale reply has arrived
			@test relayout!(probe; title = "AFTER OPENING") === probe
			@test probe.plot.layout[:title] == "AFTER OPENING"

			# A scene added to a window opened without one is framed for the
			# size the window measures (`_s3_frame_live_window!`).
			sf = subplots(1, 1; sync = true, show = false, specs = fill(Spec(kind = "scene"), 1, 1))
			framed = getfield(sf, :fig)
			flag = joinpath(dir, "framing")
			@test PS._ec_run(ec, app, delay_measure_js(framed.window.id, 3000, flag)) == "armed"
			framing = @async plot_surface!(sf, xx, xx, Z)
			@test _wait_for_lifecycle(() -> isfile(flag); timeout = 60.0)
			schedule(framing, InterruptException(); error = true)
			_lc_err(() -> wait(framing))
			@test PS._ec_owed(app) == 1
			sleep(3.5)
			@test relayout!(probe; title = "AFTER FRAMING") === probe
			@test relayout!(framed; title = "FRAMED") === framed

			# toggle_devtools: the main process takes 1.5 s to toggle (and opens
			# no developer tools here).
			@test PS._ec_run(ec, app, "(function () { const wc = require('electron').BrowserWindow.fromId($(probe.window.id)).webContents; " *
				"wc.toggleDevTools = function () { global.__ps_toggles = (global.__ps_toggles || 0) + 1; " *
				"const t = Date.now(); while (Date.now() - t < 1500) {} }; return 'armed'; })()") == "armed"
			toggling = @async toggle_devtools(probe)
			sleep(0.5)
			schedule(toggling, InterruptException(); error = true)
			_lc_err(() -> wait(toggling))
			@test PS._ec_owed(app) == 1
			sleep(1.5)
			@test relayout!(probe; title = "AFTER DEVTOOLS") === probe
			@test PS._ec_run(ec, app, "global.__ps_toggles") == 1
			@test occursin("<svg", String(savefig(plot_scatter(1:3, 1:3); format = "svg")))
		finally
			PS._ec_run(ec, app, "(function () { const f = global.__ps_next_window; " *
				"if (f) require('electron').app.removeListener('browser-window-created', f); return 'ok'; })()")
			sf === nothing || close(getfield(sf, :fig))
			close(probe)
		end
	end
end

# A live page loads MathJax from its CDN only to draw math, and its render
# (bounded by `timeout_s`) waits for it: a window without math opens without
# the CDN, and exports meanwhile do not wait either (opening a window holds
# the Electron connection the export window shares).
@testset "a live window waits for MathJax only to draw math" begin
	PS = PlotlySupply
	page = PS._syncplot_html("lazy-mathjax"; autoplay = false, timeout_s = 1.0)
	@test !occursin("<script src=\"$(PS._MATHJAX_CDN_URL)\"", page)    # no parser-blocking load
	@test occursin("window.__plotlysupplyLoadMathJax", page)
	savefig(plot_scatter(1:3, 1:3); format = "svg")                  # the shared application
	ec, app = PS._electroncall(), PS._EXPORT_STATE.app
	cdn(js) = PS._ec_run(ec, app, "(function () { const r = require('electron').session.defaultSession.webRequest; $js return 'ok'; })()")
	plain = nothing
	try
		# The CDN answers nothing for 20 s.
		cdn("r.onBeforeRequest({urls: ['*://cdnjs.cloudflare.com/*']}, function (d, cb) { setTimeout(function () { cb({cancel: true}); }, 20000); });")
		started = time()
		plain = to_syncplot(plot_scatter(1:3, [1.0, 2.0, 3.0]; title = "PLAIN"); show = false)
		@test time() - started < 10
		started = time()
		@test occursin("<svg", String(savefig(plot_scatter(1:3, 1:3); format = "svg")))
		@test time() - started < 10
		# A figure with math waits for MathJax within its render bound.
		started = time()
		err = _lc_err(() -> to_syncplot(plot_scatter(1:3, 1:3; title = raw"$\alpha$"); show = false, timeout_s = 2))
		message = err === nothing ? "" : sprint(showerror, err)
		@test occursin("initial render timed out after 2.0 seconds while loading MathJax", message)
		@test time() - started < 10
	finally
		cdn("r.onBeforeRequest(null);")
	end
	try
		# Math added to a page drawn without it is typeset once MathJax loads.
		js(code) = PS._ec_run(ec, plain.window, code)
		groups() = String.(js("Array.from(document.querySelectorAll('g[class\$=\"-math-group\"]')).map(g => g.getAttribute('class'))"))
		@test isempty(groups())
		@test xlabel!(plain, raw"$x_1$ [m]") === nothing
		@test _wait_for_lifecycle(() -> groups() == ["xtitle-math-group"]; timeout = 30.0)
	finally
		plain === nothing || close(plain)
	end
end

@testset "an interrupted application start settles its launch task" begin
	launch = Channel{Task}(1)
	starting = @async PlotlySupply._bounded_electron_start(60, "test";
			launch_argument = "--plotlysupply-test-" * string(time_ns())) do
		put!(launch, current_task())
		wait(Base.Event())
	end
	worker = take!(launch)
	schedule(starting, InterruptException(); error = true)
	wait(starting; throw = false)
	@test istaskfailed(starting) && starting.exception isa InterruptException
	@test istaskdone(worker)
end

@testset "a session: no backend until the first export, no Electron left at exit" begin
	mktempdir() do dir
		script = joinpath(dir, "session.jl")
		png = joinpath(dir, "a.png")
		profile_record = joinpath(dir, "owned-profile.txt")
		write(script, """
		const EXPORT_PROC = Ref{Any}(nothing)
		# Registered before PlotlySupply loads, so it runs after its exit hooks.
		atexit(() -> (proc = EXPORT_PROC[]; println(stderr, "ELECTRON_EXITED=", proc isa Base.Process && process_exited(proc))))
		using PlotlySupply
		backend = Base.PkgId(Base.UUID("8ddd578f-0c94-4c64-8c65-f083f291b266"), "ElectronCall")
		fig = plot_scatter(1:3, [1, 2, 3])
		savefig(IOBuffer(), fig; format = "html")
		println("LOADED_BEFORE_EXPORT=", haskey(Base.loaded_modules, backend))
		ec = Base.require(backend)
		foreign = Base.invokelatest() do
			PlotlySupply._is_sandboxed_env() ?
				ec.default_application(ec.development_config()) : ec.default_application()
		end
		try
			savefig(fig, $(repr(png)))
			owned = PlotlySupply._EXPORT_STATE.app
			EXPORT_PROC[] = owned.proc
			profile(app) = PlotlySupply._ec_run(ec, app, "require('electron').app.getPath('sessionData')")
			owned_profile = profile(owned)
			write($(repr(profile_record)), owned_profile)
			println("SEPARATE_PROFILE=", realpath(owned_profile) != realpath(profile(foreign)))
			sp = to_syncplot(fig; show = false, app = foreign)
			try
				println("ISOLATED=", foreign !== owned && sp.window.app === foreign &&
					!haskey(PlotlySupply._OWNED_ELECTRON_APPS, foreign))
			finally
				close(sp)
			end
			println("SAVED")
		finally
			Base.invokelatest(close, foreign)
		end
		""")
		out, err = joinpath(dir, "out.txt"), joinpath(dir, "err.txt")
		cmd = `$(Base.julia_cmd()) --startup-file=no --project=$(Base.active_project()) $script`
		child = run(pipeline(ignorestatus(cmd); stdout = out, stderr = err); wait = false)
		try
			@test timedwait(() -> process_exited(child), 600.0; pollint = 0.2) === :ok
		finally
			process_running(child) && kill(child, Base.SIGKILL)   # the child started here
		end
		stdout_text, stderr_text = read(out, String), read(err, String)
		owned_exited = occursin(r"(?m)^ELECTRON_EXITED=true\r?$", stderr_text)
		# ElectronCall warns intentionally when CI uses its development config.
		# Accept that startup diagnostic without allowing other warnings.
		sandbox_disabled = PlotlySupply._is_sandboxed_env()
		sandbox_warning = "┌ Warning: Sandbox disabled - this reduces security. Only disable for development/debugging."
		unexpected_warnings = filter(split(stderr_text, '\n')) do line
			occursin("Warning", line) || return false
			plain = strip(replace(line, r"\e\[[0-9;]*m" => ""))
			return !(sandbox_disabled && plain == sandbox_warning)
		end
		if child.exitcode != 0 || !owned_exited || !isempty(unexpected_warnings)
			@info "Electron lifecycle subprocess diagnostics" stdout_text stderr_text
		end
		@test child.exitcode == 0
		@test occursin("LOADED_BEFORE_EXPORT=false", stdout_text) && occursin("SAVED", stdout_text)
		@test occursin("ISOLATED=true", stdout_text)
		@test occursin("SEPARATE_PROFILE=true", stdout_text)
		@test !ispath(read(profile_record, String))
		@test isfile(png)
		@test owned_exited
		@test isempty(unexpected_warnings)
	end
end
