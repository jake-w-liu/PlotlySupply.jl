using Test, PlotlySupply
using PlotlySupply: PlotlyBase
isdefined(@__MODULE__, :_PLOTLYSUPPLY_TESTUTILS) || include("testutils.jl")

# SyncPlot windows: renderer transactions (fake renderer), real Electron windows,
# entry points and what a session leaves behind.

_lc_err(f) = try
	f()
	nothing
catch err
	err
end

# A SyncPlot whose renderer answers each script with the next queued outcome
# ("ok" when none is queued; an Exception is thrown).
function _lc_syncplot(p::Plot; outcomes = Any[])
	open, scripts, queue = Ref(true), String[], collect(Any, outcomes)
	backend = (
		isopen = w -> open[],
		close = w -> (open[] = false; nothing),
		run = (w, script) -> begin
			push!(scripts, String(script))
			o = isempty(queue) ? "ok" : popfirst!(queue)
			o isa Exception && throw(o)
			o
		end,
	)
	return SyncPlot(p, nothing, :window, "div", PlotlySupply._SyncPlotResources(nothing, backend)), scripts, open
end

_lc_fixture() = Plot([scatter(x = [1, 2, 3], y = [1, 2, 3], name = "a"), scatter(x = [4, 5], y = [4, 5], name = "b")],
	Layout(title = "OLDTITLE"))

@testset "a failed update leaves the figure and the window unchanged" begin
	operations = (
		sp -> relayout!(sp; title = "x"),
		sp -> restyle!(sp, 1; marker_size = 17),
		sp -> update!(sp, 1, Dict(:name => "x"); layout = Layout(title = "x")),
		sp -> react!(sp, copy(sp.plot.data), Layout(title = "x")),
		sp -> addtraces!(sp, scatter(y = [3, 4])),
		sp -> deletetraces!(sp, 2),
		sp -> movetraces!(sp, 1),
		sp -> extendtraces!(sp, Dict(:y => [[99]]), [1]),
		sp -> xrange!(sp, (0, 9)),
		sp -> xlabel!(sp, "x"),
		sp -> add_hline!(sp, 12),
		sp -> plot_scatter!(sp, [1, 2], [3, 4]),
		sp -> set_legend!(sp; position = :bottom),
		sp -> purge!(sp),
	)
	for op in operations
		p = _lc_fixture()
		before = json(p)
		primary = ErrorException("injected renderer failure")
		sp, scripts, _ = _lc_syncplot(p; outcomes = Any[primary])
		@test _lc_err(() -> op(sp)) === primary
		@test json(p) == before
		# The window is redrawn from the unchanged model.
		@test occursin("Plotly.newPlot", scripts[end]) && occursin("OLDTITLE", scripts[end])
		close(sp)
	end

	# The redraw fails too: the next update redraws first, then applies itself.
	p = _lc_fixture()
	before = json(p)
	sp, scripts, _ = _lc_syncplot(p; outcomes = Any[ErrorException("first"), ErrorException("recovery")])
	message = sprint(showerror, _lc_err(() -> relayout!(sp; title = "x")))
	@test occursin("first", message) && occursin("recovery", message) && json(p) == before
	@test relayout!(sp; title = "REPAIRED") === sp
	@test occursin("Plotly.newPlot", scripts[3]) && occursin("Plotly.relayout", scripts[4])
	@test p.layout[:title][:text] == "REPAIRED"
	close(sp)

	# Invalid calls and a closed window never reach the renderer.
	p = _lc_fixture()
	before = json(p)
	sp, scripts, open = _lc_syncplot(p)
	for (call, needle) in ((() -> deletetraces!(sp, 3), "deletetraces!"), (() -> addtraces!(sp, 4, scatter(y = [1])), "addtraces!"),
			(() -> movetraces!(sp, [1], [1, 2]), "movetraces!"), (() -> restyle!(sp, 5; opacity = 0.5), "trace index 5 is out of range"))
		err = _lc_err(call)
		@test err isa ArgumentError && occursin(needle, err.msg)
	end
	open[] = false
	@test_throws InvalidStateException relayout!(sp; title = "closed")
	@test isempty(scripts) && json(p) == before
	close(sp)

	# react!(sp, ::Plot) replaces the model only after the window drew it.
	old = _lc_fixture()
	sp, _, _ = _lc_syncplot(old; outcomes = Any[ErrorException("draw failure")])
	replacement = Plot(scatter(y = [9, 8]), Layout(title = "REPLACEMENT"))
	@test _lc_err(() -> react!(sp, replacement)) isa ErrorException
	@test sp.plot === old
	@test react!(sp, replacement) === sp && sp.plot === replacement
	close(sp)

	# A SubplotFigure mutation that fails keeps the model and the active cell.
	sf = subplots(1, 2; sync = false)
	plot_scatter!(sf, 1:2, [3, 4]; row = 1, col = 1)
	sp, _, _ = _lc_syncplot(sf.plot; outcomes = Any[ErrorException("cell failure")])
	setfield!(sf, :fig, sp)
	before = json(sf.plot)
	@test _lc_err(() -> plot_scatter!(sf, 5:6, 7:8; row = 1, col = 2)) isa ErrorException
	@test json(sf.plot) == before && (sf.current_row, sf.current_col) == (1, 1)
	@test plot_scatter!(sf, 5:6, 7:8; row = 1, col = 2) === sf && (sf.current_row, sf.current_col) == (1, 2)
	close(sp)
end

# An update that changes the data extent or the size refits the figure, so the
# window draws what savefig exports.
@testset "updates refit the figure like a fresh one" begin
	U(nx) = [sin(i / 3) * cos(j / 4) for i in 1:nx, j in 1:25]
	grid(nx) = plot_heatmap(collect(1.0:nx), collect(1.0:25), U(nx))
	wide = Dict(:x => [collect(1.0:40)], :z => [permutedims(U(40))])
	for op in (sp -> restyle!(sp, 1; x = wide[:x], z = wide[:z]), sp -> update!(sp, 1, wide),
			sp -> react!(sp, grid(40).data, sp.plot.layout))
		p = grid(30)
		sp, scripts, _ = _lc_syncplot(p)
		op(sp)
		@test p.layout[:xaxis][:autorangeoptions][:clipmax] == 40.5    # not the old 30.5: no columns cut
		@test occursin("Plotly.react", scripts[end]) && occursin("40.5", scripts[end])
		close(sp)
	end
end

@testset "plot and to_syncplot entry points" begin
	t1, t2 = scatter(y = [1, 2]), scatter(y = [2, 1])
	lay = Layout(title = "WANTED")
	fr = frame(name = "fr", data = [attr(y = [3, 4])])
	@test plot(t1; layout = lay).layout === lay
	@test plot(t1, t2; layout = lay).data == plot([t1, t2], lay).data == plot(Any[t1, t2]).data == [t1, t2]
	@test plot(t1, lay, [fr]).frames == plot(t1; frames = [fr]).frames == [fr]
	@test plot(lay).layout === lay
	fig = Plot(t1)
	@test plot(fig) === fig
	for (call, needle) in ((() -> plot(Any[t1, 1]), "plot: "), (() -> plot(t1, Layout(); layout = lay), "plot: "),
			(() -> plot(t1; synch = true), "plot: "), (() -> plot(1:3, [4, 5, 6]), "plot: "),
			(() -> plot(t1; width = -1), "plot: "), (() -> plot(t1; show = "yes"), "plot: `show`"),
			(() -> to_syncplot(42), "to_syncplot: "), (() -> to_syncplot(fig; width = "wide"), "to_syncplot: `width`"),
			(() -> to_syncplot(fig; widht = 10), "`widht`"))
		err = _lc_err(call)
		@test err isa ArgumentError && occursin(needle, err.msg)
	end
end

@testset "real Electron windows" begin
	for bad in ((width = -5,), (height = -1,), (width = NaN,), (height = Inf,))
		@test_throws ArgumentError to_syncplot(plot_scatter(1:3, 1:3); show = false, bad...)
	end
	# A figure without math opens without MathJax; math added later is typeset.
	sp = to_syncplot(plot_scatter(1:3, [1.0, 4.0, 9.0]; title = "plain"); show = false, title = "Real <&> Title",
		width = 640.0, height = 520.0)
	ec = PlotlySupply._syncplot_backend(sp)
	js(s, code) = PlotlySupply._ec_run(ec, s.window, code)
	div(s) = "document.getElementById($(PlotlySupply._json_js(s.divid)))"
	tempdir_of(s) = getfield(s, :_resources).tempdir
	other = nothing
	try
		@test PlotlySupply._ec_run(ec, sp.app, "require('electron').BrowserWindow.fromId($(sp.window.id)).getTitle()") == "Real <&> Title"
		@test js(sp, "[window.innerWidth, window.innerHeight]") == [640, 520]
		groups() = String.(js(sp, "Array.from(document.querySelectorAll('g[class\$=\"-math-group\"]')).map(g => g.getAttribute('class'))"))
		@test isempty(groups())
		xlabel!(sp, raw"$x_1$ [m]")
		@test _wait_for_lifecycle(() -> groups() == ["xtitle-math-group"])

		# Updates reach the window.
		xrange!(sp, (0, 5))
		@test js(sp, "$(div(sp))._fullLayout.xaxis.range") == [0, 5]
		restyle!(sp, 1; name = "renamed")
		addtraces!(sp, scatter(y = [3, 4]))
		@test js(sp, "$(div(sp))._fullData.map(t => t.name)")[1] == "renamed"
		@test js(sp, "$(div(sp)).data.length") == length(sp.plot.data) == 2

		@test occursin("<svg", PlotlyBase.to_image(sp; format = "svg", imageDataOnly = true)) ||
			occursin("%3Csvg", PlotlyBase.to_image(sp; format = "svg", imageDataOnly = true))
		@test startswith(PlotlyBase.to_image(sp; format = "png"), "data:image/png;base64,")
		# download_image starts a download of the window: cancel it, record its name.
		PlotlySupply._ec_run(ec, sp.app, "(function () { require('electron').BrowserWindow.fromId($(sp.window.id)).webContents.session" *
			".once('will-download', function (e, item) { global.__ps_download = item.getFilename(); e.preventDefault(); }); return 'ok'; })()")
		@test PlotlyBase.download_image(sp; format = "png", filename = "lcfigure") === nothing
		@test _wait_for_lifecycle(() -> PlotlySupply._ec_run(ec, sp.app, "global.__ps_download || ''") == "lcfigure.png")

		# A clone has its own window and model.
		other = copy(sp)
		relayout!(other; title = "clone only")
		@test other.window.id != sp.window.id && sp.plot.layout[:title][:text] == "plain"
		@test js(other, "$(div(other))._fullLayout.title.text") == "clone only"
		@test js(sp, "$(div(sp))._fullLayout.title.text") == "plain"

		# purge! empties the window; redraw! draws the (edited) model again.
		purge!(sp)
		@test isempty(sp.plot.data) && js(sp, "($(div(sp)).data || []).length") == 0
		push!(sp.plot.data, scatter(y = [7, 9]))
		@test redraw!(sp) === sp
		@test js(sp, "$(div(sp)).data[0].y") == [7, 9]

		# A request abandoned by Ctrl-C does not hand its reply to the next one.
		_interrupt_request(sp.app) do
			js(sp, "new Promise(resolve => { window.releaseReply = resolve; })")
		end
		@test js(sp, "(window.releaseReply('STALE'), 'fresh')") == "fresh"
		@test js(sp, "'next'") == "next"
		@test PlotlySupply._ec_owed(sp.app) == 0
	finally
		dirs = [tempdir_of(s) for s in (sp, other) if s !== nothing]
		close(sp)
		other === nothing || close(other)
		@test !isopen(sp) && !any(ispath, dirs)
	end
	@test close(sp) === nothing                                   # closing twice is fine
	@test_throws InvalidStateException relayout!(sp; title = "closed")
	@test_throws InvalidStateException PlotlyBase.to_image(sp)
	@test_throws InvalidStateException redraw!(sp)
end

@testset "a window shows its figure after every kind of update" begin
	n = PlotlySupply._EXPORT_TYPED_ARRAY_MIN[]
	long = collect(1.0:n)
	line() = plot_scatter(1:20, (1:20) .^ 2; title = "Energy \$E_0\$")
	far = [attr(type = "line", x0 = 0, x1 = 40, y0 = 0, y1 = 800)]
	cases = (
		"autorange" => (line, sp -> relayout!(sp; xaxis_autorange = "reversed"), sp -> relayout!(sp; xaxis_autorange = true)),
		"size" => (line, sp -> relayout!(sp; width = 500, height = 400), sp -> relayout!(sp; width = nothing, height = nothing)),
		"ticks" => (line, sp -> relayout!(sp; xaxis_dtick = 5), sp -> relayout!(sp; xaxis_tickvals = [1, 5, 10], xaxis_ticktext = ["one", "five", "ten"])),
		"shapes" => (line, sp -> relayout!(sp; shapes = far), sp -> relayout!(sp; shapes = [])),
		"axis without data" => (line, sp -> relayout!(sp; xaxis2 = attr(overlaying = "x", side = "top", range = [0, 1])), sp -> relayout!(sp; xaxis2_range = [0, 5])),
		"title" => (line, sp -> title!(sp, "\$\\beta\$"), sp -> title!(sp, "")),
		"extend" => (() -> plot_scatter(long, sin.(long)), sp -> xrange!(sp, (0, n + 1)), sp -> extendtraces!(sp, Dict(:x => [[n + 1.0]], :y => [[0.5]]), [1])),
	)
	for (name, (figure, updates...)) in cases
		sp = to_syncplot(figure(); show = false)
		div = "document.getElementById($(PlotlySupply._json_js(sp.divid)))"
		state() = PlotlySupply._ec_run(PlotlySupply._syncplot_backend(sp), sp.window, """(function () {
			const d = $div, f = d._fullLayout, drawn = e => getComputedStyle(e).display !== 'none' && e.getBoundingClientRect().width > 0;
			const text = Array.from(d.querySelectorAll('.gtitle, .gtitle-math-group svg, .xtick text')).filter(drawn).map(e => e.textContent);
			return JSON.stringify([f.width, f.height, f.xaxis.range, f.yaxis.range, d._fullData[0].x.length, text]); })()""")
		try
			for update! in updates
				update!(sp)
				shown = state()
				redraw!(sp)
				@test (name, shown) == (name, state())
			end
		finally
			close(sp)
		end
	end
end

@testset "a window keeps its panels, and no margin of labels that are gone" begin
	drawn(sp) = PlotlySupply._ec_run(PlotlySupply._syncplot_backend(sp), sp.window, "(function (d) { return JSON.stringify([d._fullLayout._size," *
		" d.querySelectorAll('.polarsublayer path').length]); })(document.getElementById($(PlotlySupply._json_js(sp.divid))))")
	specs = [Spec(kind = "polar") Spec()]
	panels() = (sf = subplots(1, 2; specs, show = false); plot_scatterpolar!(sf, 0:30:330, 1:12; row = 1, col = 1); sf.fig)
	pie() = with_style(() -> to_syncplot(plot_pie([96, 1, 1, 1, 1]; labels = ["a", "b", "c", "d", "e"], width = 300, height = 300); show = false), :publication)
	for (figure, update!) in ((panels, sp -> addtraces!(sp, scatter(x = 1:3, y = 1:3))), (pie, sp -> restyle!(sp, 1; values = [[1, 1, 1, 1, 1]])))
		sp = figure()
		update!(sp)
		fresh = to_syncplot(deepcopy(sp.plot); show = false)
		@test drawn(sp) == drawn(fresh)
		close(sp); close(fresh)
	end
end

@testset "a window redraws the margins and equal axes that a call changes" begin
	place(sp) = PlotlySupply._ec_run(PlotlySupply._syncplot_backend(sp), sp.window,
		"(function (f) { return JSON.stringify([f._size, f.xaxis.domain, f.yaxis.range]); })(document.getElementById($(PlotlySupply._json_js(sp.divid)))._fullLayout)")
	for update! in (sp -> title!(sp, ""), sp -> relayout!(sp; yaxis_visible = false), sp -> (xlabel!(sp, ""); ylabel!(sp, "")), axis_equal!,
			sp -> set_legend!(sp; position = :outside_bottom), sp -> (set_legend!(sp; position = :outside_bottom); relayout!(sp; showlegend = false)))
		sp = with_style(() -> to_syncplot(plot_scatter(1:9, 1:9; title = "Title", xlabel = "x", ylabel = "y", legend = "a", width = 480, height = 360); show = false), :publication)
		update!(sp)
		fresh = to_syncplot(deepcopy(sp.plot); show = false)
		@test place(sp) == place(fresh)
		close(sp); close(fresh)
	end
end

@testset "Autoscale keeps an equal-aspect plot, and a frame shows its title" begin
	run(sp, js) = PlotlySupply._ec_run(PlotlySupply._syncplot_backend(sp), sp.window,
		"(async function (gd) { $js })(document.getElementById($(PlotlySupply._json_js(sp.divid))))")
	x, y = 0:0.5:4, 0:0.5:3
	field = [sin(a) * cos(b) for a in x, b in y]
	arrows = plot_quiver(x, y, field, field)
	both = plot_heatmap(x, y, field; equalar = true)
	plot_quiver!(both, x, y, field, field)
	for fig in (arrows, both)
		sp = to_syncplot(fig; show = false)
		now = "['xaxis', 'yaxis'].flatMap(k => [gd._fullLayout[k]._length].concat(gd._fullLayout[k].range))"
		drawn = run(sp, "const a = $now; await Plotly.relayout(gd, {'xaxis.autorange': true, 'yaxis.autorange': true}); return a.concat($now);")
		(wide, _, _, high, _, _, new_wide, left, right, new_high, bottom, top) = drawn
		# Equal scales, with at least one dimension still filling the
		# previous box to within a rounded CSS pixel.
		# Plotly rounds the axis lengths to whole CSS pixels.
		ratio = (right - left) / (top - bottom)
		@test abs(new_wide - ratio * new_high) <= 1 + ratio
		@test new_wide >= wide - 1 || new_high >= high - 1
		@test left <= first(x) && right > last(x) && bottom < first(y) && top > last(y)
		close(sp)
	end
	frames = [PlotlyBase.frame(name = "a", data = [scatter(y = [2, 1])], layout = attr(title = "second"))]
	sp = to_syncplot(Plot([scatter(y = [1, 2])], Layout(title = "first"), frames); show = false, autoplay = false)
	@test run(sp, "await Plotly.animate(gd, null); return gd.querySelector('.gtitle').textContent;") == "second"
	close(sp)
end

@testset "a crash rejects the pending request and leaves exports working" begin
	sp = to_syncplot(plot_scatter(1:3, 1:3); show = false)
	ec = PlotlySupply._syncplot_backend(sp)
	try
		# Wait for this request to run before crashing its renderer. A timer
		# started here can close the window while Julia is still compiling the call.
		PlotlySupply._ec_run(ec, sp.app, """
			(function () {
			    const electron = require('electron');
			    const page = electron.BrowserWindow.fromId($(sp.window.id)).webContents;
			    const pid = page.getOSProcessId();
			    page.on('page-title-updated', function (event, title) {
			        if (title !== 'crash-test-ready' || pid <= 0 || page.isDestroyed()) return;
			        // Only the original, unshared renderer of this test window.
			        const shared = electron.webContents.getAllWebContents().some(
			            other => other.id !== page.id && !other.isDestroyed() && other.getOSProcessId() === pid
			        );
			        if (!shared && page.getOSProcessId() === pid) process.kill(pid, 'SIGKILL');
			    });
			    return 'ok';
			})()
			""")
		# This promise cannot settle on its own. The crash must reject it
		# before the normal renderer watchdog returns a timeout result.
		request = "new Promise(() => { document.title = 'crash-test-ready'; })"
		err = _lc_err(() -> PlotlySupply._ec_run_limited(ec, sp.window, request, PlotlySupply._DEFAULT_EXPORT_TIMEOUT_S))
		@test occursin("crashed", err === nothing ? "no error" : sprint(showerror, err))
		@test _wait_for_lifecycle(() -> !isopen(sp))
		@test_throws InvalidStateException xlabel!(sp, "x")
		fig = plot_scatter(1:3, 1:3)
		w, h, channels, pixels = PlotlySupply._png_decode(savefig(fig; format = "png"))
		@test length(pixels) == w * h * channels && !allequal(pixels)
	finally
		close(sp)
	end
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
		savefig(fig, $(repr(png)))
		owned = PlotlySupply._EXPORT_STATE.app
		EXPORT_PROC[] = owned.proc
		write($(repr(profile_record)), PlotlySupply._ec_run(PlotlySupply._electroncall(), owned, "require('electron').app.getPath('sessionData')"))
		to_syncplot(fig; show = false)     # left open on purpose
		println("SAVED")
		""")
		out, err = joinpath(dir, "out.txt"), joinpath(dir, "err.txt")
		cmd = `$(Base.julia_cmd()) --startup-file=no --project=$(Base.active_project()) $script`
		child = run(pipeline(ignorestatus(cmd); stdout = out, stderr = err))
		stdout_text, stderr_text = read(out, String), read(err, String)
		# Only the warning ElectronCall gives for its development config on CI is expected.
		warnings = filter(split(stderr_text, '\n')) do line
			occursin("Warning", line) && !(PlotlySupply._is_sandboxed_env() && occursin("Sandbox disabled", line))
		end
		exited = occursin(r"(?m)^ELECTRON_EXITED=true\r?$", stderr_text)
		(child.exitcode == 0 && exited && isempty(warnings)) || @info "session diagnostics" stdout_text stderr_text
		@test child.exitcode == 0 && isfile(png)
		@test occursin("LOADED_BEFORE_EXPORT=false", stdout_text) && occursin("SAVED", stdout_text)
		@test exited && isempty(warnings)
		@test isfile(profile_record) && !ispath(read(profile_record, String))
	end
end
