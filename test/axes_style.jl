using Test, PlotlySupply
# Axis labels, ranges, ticks, frames, grid, twin and inset axes, templates, styles, fonts and figure size, line plots.

_a_obj(f) = f isa SubplotFigure ? f.plot : f
_a_sd(x) = PlotlySupply._symbol_dict(x)
_a_layout(f) = _a_obj(f).layout.fields
_a_data(f) = _a_obj(f).data
_a_json(f) = PlotlySupply.PlotlyBase.JSON.json(_a_obj(f))
# Nested layout entry, `nothing` when any level is missing.
_a_get(x, keys...) = (for k in keys; x = PlotlySupply._cmn_mapping_get(x, k); end; x)
_a_ax(f, key, keys...) = _a_get(get(_a_layout(f), key, nothing), keys...)
_a_line(t) = _a_sd(get(t.fields, :line, Dict{Symbol, Any}()))
_a_msg(f) = try
	f()
	"no error"
catch err
	err isa ArgumentError ? err.msg : string(typeof(err))
end
# A user error: an ArgumentError containing `needle`, and the figure unchanged.
function _a_rejects(f, fig, needle)
	before = _a_json(fig)
	msg = _a_msg(f)
	ok = occursin(needle, msg) && _a_json(fig) == before
	ok || @info "rejection" needle msg
	return ok
end
_a_grid(rows, cols; kws...) = (sf = subplots(rows, cols; sync = false, kws...);
	foreach(rc -> plot_scatter!(sf, 1:3, [1.0, 4, 9]; row = rc[1], col = rc[2]), Iterators.product(1:rows, 1:cols)); sf)

@testset "axis labels" begin
	fig = plot_scatter(1:3, [4, 5, 6])
	xlabel!(fig, L"\alpha^2"); ylabel!(fig, "signal")
	@test occursin("\\alpha^2", _a_ax(fig, :xaxis, :title, :text)) && _a_ax(fig, :yaxis, :title, :text) == "signal"
	relayout!(fig; xaxis_title_font = attr(size = 21))
	xlabel!(fig, "new")
	@test (_a_ax(fig, :xaxis, :title, :text), _a_ax(fig, :xaxis, :title, :font, :size)) == ("new", 21)
	# A twin y axis has its own title and takes the primary's line styling.
	relayout!(fig; yaxis_linecolor = "#abcdef")
	plot_scatter!(fig, 1:3, [30, 40, 50]; secondary_y = true)
	ylabel!(fig, "right"; secondary_y = true)
	@test (_a_ax(fig, :yaxis2, :title, :text), _a_ax(fig, :yaxis, :title, :text), _a_ax(fig, :yaxis2, :linecolor)) == ("right", "signal", "#abcdef")
	sc = subplots(1, 2; sync = false, specs = [Spec(kind = "xy") Spec(kind = "scene")])
	zlabel!(sc, "height"; row = 1, col = 2)
	@test _a_ax(sc, :scene, :zaxis, :title, :text) == "height"
	@test _a_rejects(() -> xlabel!(fig, "a"; row = 1, col = 1), fig, "select a SubplotFigure cell")
	@test _a_rejects(() -> zlabel!(sc, "z"; row = 1, col = 1), sc, "needs a 3-D scene cell")
end

@testset "an emptied axis label takes no room" begin
	margins(f) = match(r"class=\"axesclip\" id=\"clip\w+xy\"><rect ([^>]*)/>", String(savefig(f; format = "svg")))[1]
	never = with_style(() -> plot_scatter(1:3, 1:3; width = 300, height = 200), :ieee)
	f = with_style(() -> plot_scatter(1:3, 1:3; width = 300, height = 200, xlabel = "x", ylabel = "y"), :ieee)
	xlabel!(f, ""); relayout!(f; yaxis_title_text = "")
	@test margins(f) == margins(never)
	ylabel!(f, "y")
	@test _a_ax(f, :yaxis, :title, :font, :size) !== nothing         # the style's size is kept
end

@testset "axis ranges" begin
	fig = plot_scatter(1:3, [4, 5, 6])
	xrange!(fig, (5, 0)); yrange!(fig, [1.5, 7])            # a reversed range is kept
	@test (_a_ax(fig, :xaxis, :range), _a_ax(fig, :yaxis, :range), _a_ax(fig, :xaxis, :autorange)) == ([5, 0], [1.5, 7], false)
	xrange!(fig, nothing)                                   # back to automatic, still reversed
	@test _a_ax(fig, :xaxis, :autorange) == "reversed" && _a_ax(fig, :xaxis, :range) === nothing
	# Log axes take data values, also for a one-sided limit; then date, category and 3-D axes.
	lg = plot_scatter([1e-3, 1.0, 1e3], [1, 2, 3]; xscale = "log")
	xrange!(lg, (1e-3, 1e2))
	@test _a_ax(lg, :xaxis, :range) ≈ [-3.0, 2.0]
	xrange!(lg, (0.01, nothing))
	@test _a_ax(lg, :xaxis, :autorangeoptions, :minallowed) ≈ -2.0
	@test _a_rejects(() -> xrange!(lg, (0, 10)), lg, "log-axis values must be positive")
	yrange!(fig, (0, nothing))
	@test _a_ax(fig, :yaxis, :autorange) === true && _a_ax(fig, :yaxis, :autorangeoptions, :minallowed) == 0
	dt = plot_scatter(["2020-01-01", "2020-03-01"], [1, 2])
	xrange!(dt, ("2020-01-15", "2020-02-15"))
	@test _a_ax(dt, :xaxis, :range) == ["2020-01-15", "2020-02-15"]
	cat = plot_scatter(["a", "b", "c"], [1, 2, 3])
	xrange!(cat, (-0.5, 1.5))
	@test _a_ax(cat, :xaxis, :range) == [-0.5, 1.5]
	@test _a_rejects(() -> xrange!(cat, ("a", "c")), cat, "on a category axis must be numbers")
	pts = 0.0:0.1:1.0
	s = plot_scatter3d(pts, pts, pts; aspectmode = "data")
	zrange!(s, [0, 4])                                      # the drawn proportions stay true to the data
	@test _a_ax(s, :scene, :zaxis, :range) == [0, 4] && _a_ax(s, :scene, :aspectratio, :x) ≈ (17 / 16) / 4
	sf = _a_grid(2, 1; shared_xaxes = true)                 # one range for a shared group
	xrange!(sf, [0, 5]; row = 1, col = 1)
	@test count(k -> _a_ax(sf, k, :range) == [0, 5], (:xaxis, :xaxis2)) == 1
	for (r, needle) in (([1], "exactly 2 elements"), ([1, Inf], "must be finite"), ([2, 2], "must differ"),
			((1, missing), "written `nothing`"), ((20, nothing), "beyond all of its data"))
		@test _a_rejects(() -> yrange!(fig, r), fig, needle)
	end
end

@testset "xticks! / yticks!" begin
	fig = plot_scatter([1e-3, 0.5, 1.0], [1, 2, 3]; xscale = "log")
	xticks!(fig, [1e-3, 1e-2, 1e-1, 1.0])
	@test _a_ax(fig, :xaxis, :tickvals) == [1e-3, 1e-2, 1e-1, 1.0]
	@test _a_ax(fig, :xaxis, :tickformat) === nothing && _a_ax(fig, :xaxis, :exponentformat) == "power"
	xrange!(fig, (1e-3, 1)); xticks!(fig; subs = (1, 2, 5))
	@test _a_ax(fig, :xaxis, :tickvals) == [0.001, 0.002, 0.005, 0.01, 0.02, 0.05, 0.1, 0.2, 0.5, 1.0]
	@test _a_ax(fig, :xaxis, :ticktext)[1:3] == ["10<sup>−3</sup>", "2×10<sup>−3</sup>", "5×10<sup>−3</sup>"]
	xticks!(fig; minor = true)
	@test _a_ax(fig, :xaxis, :minor, :tickvals)[1:3] ≈ [0.003, 0.004, 0.006]
	# Linear axis: values, labels, format, tick geometry.
	lin = plot_scatter([0, 1], [2, 3])
	xticks!(lin, [0, 0.5, 1])
	@test _a_ax(lin, :xaxis, :tickformat) == "~g"
	xticks!(lin, [0, π], ["0", "\$\\pi\$"]); yticks!(lin, [2, 3]; format = ".2f")
	@test occursin("\\pi", _a_ax(lin, :xaxis, :ticktext)[2]) && _a_ax(lin, :yaxis, :tickformat) == ".2f"
	xticks!(lin; tickwidth = 2, ticklen = 8, minor = true, direction = :inside, angle = 30)
	@test [_a_ax(lin, :xaxis, k) for k in (:tickwidth, :ticklen, :ticks, :tickangle)] == [2, 8, "inside", 30]
	@test _a_ax(lin, :xaxis, :minor, :ticklen) ≈ 4.8
	D = PlotlySupply.Dates.Date
	fd = plot_scatter([D(2020, 1, 1), D(2020, 6, 1)], [1, 2])
	xticks!(fd, [D(2020, 1, 1), D(2020, 3, 1)], ["Jan", "Mar"])
	@test (_a_ax(fd, :xaxis, :tickvals), _a_ax(fd, :xaxis, :ticktext)) == (["2020-01-01", "2020-03-01"], ["Jan", "Mar"])
	sf = _a_grid(1, 2)                                      # one cell, then the twin axis
	xticks!(sf, [1, 2, 3]; row = 1, col = 2)
	@test _a_ax(sf, :xaxis2, :tickvals) == [1, 2, 3] && _a_ax(sf, :xaxis, :tickvals) === nothing
	plot_scatter!(lin, [0, 1], [10, 30]; secondary_y = true)
	yticks!(lin, [10, 30]; secondary_y = true)
	@test _a_ax(lin, :yaxis2, :tickvals) == [10, 30] && _a_ax(lin, :yaxis, :tickvals) == [2, 3]
	# :decades labels every decade (every other one over 13); subs on a shared axis cover the group.
	ll = plot_scatter(exp10.(-3:5), exp10.(range(-6, 7; length = 9)); xscale = "log", yscale = "log")
	xticks!(ll, :decades); yticks!(ll, :decades)
	@test (_a_ax(ll, :xaxis, :dtick), _a_ax(ll, :xaxis, :minor, :dtick), _a_ax(ll, :yaxis, :dtick)) == (1, "D1", 2)
	sh = subplots(2, 1; sync = false, shared_xaxes = true)
	plot_scatter!(sh, [1.0, 10.0], [1, 2]; row = 1, col = 1, xscale = "log")
	plot_scatter!(sh, [1e-3, 1e3], [1, 2]; row = 2, col = 1)
	xticks!(sh; subs = (1,), row = 1, col = 1)
	@test _a_ax(sh, :xaxis, :tickvals) ≈ exp10.(-3:3)
	for (call, needle) in ((() -> xticks!(fig, [1e-3, 1e-2], ["a"]), "1 tick labels for 2 tick values"),
			(() -> xticks!(fig, [0.0, 1.0]), "must be positive"), (() -> yticks!(fig, :decade), "unknown tick preset"))
		@test _a_rejects(call, fig, needle)
	end
end

@testset "labels of a short log axis" begin
	labels(f) = [(m.captures[2], m.captures[1]) for m in eachmatch(
		r"class=\"xtick\"[^>]*><text[^>]* y=\"([0-9.]+)\"[^>]*>(.*?)</text>", String(savefig(f; format = "svg")))]
	sizes(f) = unique(m.captures[1] for m in eachmatch(r"class=\"[xy]tick\"[^>]*><text[^>]*font-size: ([0-9.]+)px", String(savefig(f; format = "svg"))))
	f = with_style(() -> plot_scatter([2.0, 10, 40], [0.5, 3, 12]; xscale = "log", yscale = "log"), :aps)
	@test parse.(Float64, sizes(f)) == [12]                 # digits and decades alike
	wide = plot_scatter([2.0, 10, 40], [1, 2, 3]; xscale = "log", width = 1000, height = 300)
	@test first.(labels(wide)) == ["2", "3", "4", "5", "6", "7", "8", "9", "10", "2", "3", "4"]
	@test allequal(last.(labels(wide)))                     # "10" stands in the row of the digits
	# 1, 2, 5 where all digits would touch; plotly's labels again with more room or on a linear axis.
	figsize!(wide, 300, 300)
	@test (_a_ax(wide, :xaxis, :dtick), first.(labels(wide))) == ("D2", ["2", "5", "10", "2"])
	figsize!(wide, 1000, 300)
	@test _a_ax(wide, :xaxis, :dtick) === nothing
	figsize!(wide, 300, 300); relayout!(wide; xaxis_type = "linear"); xlabel!(wide, "x")
	@test _a_ax(wide, :xaxis, :dtick) === nothing
	# `minor` and `format` do not freeze the fitted decades.
	drawn(f) = count("class=\"ytick\"", String(savefig(f; format = "svg")))
	for change! in (f -> yticks!(f; minor = true), f -> yticks!(f; format = "~g")), view! in (f -> update_yaxes!(f; type = "linear"), f -> yrange!(f, (20, 90)))
		make() = with_style(() -> plot_scatter(0:5, 10.0 .^ (0:5); yscale = "log", width = 336, height = 250), :ieee)
		f, reference = make(), make()
		change!(f); view!(f)
		view!(reference); change!(reference)
		@test drawn(f) == drawn(reference) > 0
	end
end

@testset "level numbers of a short x axis" begin
	turned(f) = count(r"class=\"xtick\"><text[^>]*rotate\((?!0,)", String(savefig(f; format = "svg")))
	mk(; kw...) = plot_scatter(range(0.01, 1000, 6), 1:6; width = 200, height = 180, kw...)
	f = mk()
	@test _a_ax(f, :xaxis, :nticks) isa Int && turned(f) == 0
	figsize!(f, 700, 400)
	@test _a_ax(f, :xaxis, :nticks) === nothing                     # plotly's own number again
	f = mk(); update_xaxes!(f; type = "log"); xlabel!(f, "x")
	@test _a_ax(f, :xaxis, :nticks) === nothing
	f = mk(); update_xaxes!(f; nticks = 7); figsize!(f, 210, 180)    # the user's number stays
	@test _a_ax(f, :xaxis, :nticks) == 7
	sf = subplots(1, 2; sync = false, shared_xaxes = "all", width = 420, height = 200)
	plot_scatter!(sf, range(0.01, 1000, 6), 1:6; row = 1, col = 1); plot_scatter!(sf, range(0.01, 1000, 6), 1:6; row = 1, col = 2)
	@test allequal(_a_ax(sf, key, :nticks) for key in (:xaxis, :xaxis2)) && turned(sf) == 0
end

@testset "a new scale converts the range in place" begin
	f = plot_scatter(1:5, 10.0 .^ (0:4)); yrange!(f, (1, 1e4)); update_yaxes!(f; type = "log")
	@test _a_ax(f, :yaxis, :range) ≈ [0, 4]
	update_yaxes!(f; type = "linear")
	@test _a_ax(f, :yaxis, :range) ≈ [1, 1e4]
	update_yaxes!(f; type = "log", range = [0, 2])          # one given in the call is used as it is
	@test _a_ax(f, :yaxis, :range) == [0, 2]
	f = plot_scatter(1:5, 10.0 .^ (0:4)); yrange!(f, (100, nothing)); relayout!(f; yaxis_type = "log")
	@test _a_ax(f, :yaxis, :autorangeoptions, :minallowed) ≈ 2
	sf = subplots(1, 2; sync = false, shared_yaxes = true)
	foreach(c -> plot_scatter!(sf, 1:5, 10.0 .^ (0:4); row = 1, col = c), 1:2)
	yrange!(sf, (1, 1e4)); update_yaxes!(sf; type = "log", row = 1, col = 1)
	@test PlotlySupply._cmn_plot(sf).layout[:yaxis_range] ≈ [0, 4]
end

@testset "tick offset (×10^k)" begin
	notes(p) = [_a_sd(a) for a in get(_a_layout(p), :annotations, Any[]) if startswith(string(_a_get(a, :name)), "plotlysupply:offset:")]
	f = plot_scatter(1:10, 1e-6 .* (1:10))
	yticks!(f; offset = :auto)
	vals, txt = _a_ax(f, :yaxis, :tickvals), _a_ax(f, :yaxis, :ticktext)
	@test txt[findfirst(≈(2e-6), vals)] == "0.2" && txt[findfirst(≈(1e-5), vals)] == "1"
	@test occursin("10^{-5}", only(notes(f))[:text])
	yticks!(f; offset = :none)
	@test isempty(notes(f)) && _a_ax(f, :yaxis, :tickvals) === nothing
	# A narrow range far from zero still gets distinct labels.
	n = plot_scatter(1:9, 1e6 .+ (1:9) ./ 10)
	yticks!(n; offset = :auto)
	tv, tt = _a_ax(n, :yaxis, :tickvals), _a_ax(n, :yaxis, :ticktext)
	@test tt[[i for i in eachindex(tv) if 1e6 + 0.1 <= tv[i] <= 1e6 + 0.9]] == ["1.0000002", "1.0000004", "1.0000006", "1.0000008"]
	@test _a_rejects(() -> yticks!(f; offset = 1.5), f, "`offset` must be")
end

@testset "axis_equal!, axis_off!, spines!, grid!" begin
	sf = _a_grid(2, 2)
	axis_equal!(sf; row = 2, col = 1, ratio = 2)
	@test (_a_ax(sf, :yaxis3, :scaleanchor), _a_ax(sf, :yaxis3, :scaleratio), _a_ax(sf, :yaxis, :scaleanchor)) == ("x3", 2.0, nothing)
	# On a shared y axis the constraint must sit on the x axis (plotly.js ignores it on a matched axis).
	shy = _a_grid(1, 2; shared_yaxes = true)
	axis_equal!(shy; row = 1, col = 2, ratio = 2)
	@test _a_ax(shy, :xaxis2, :scaleanchor) == "y2" && _a_ax(shy, :xaxis2, :scaleratio) ≈ 0.5
	axis_off!(sf; row = 1, col = 2)
	@test _a_ax(sf, :xaxis2, :visible) === false && _a_ax(sf, :xaxis, :visible) === nothing
	# spines!: box, open, one side off (the opposite line becomes a shape), bounds in data units.
	spine(p) = [_a_sd(s) for s in get(_a_layout(p), :shapes, Any[]) if startswith(string(_a_get(s, :name)), "plotlysupply:spine:")]
	fig = plot_scatter(1:10, 1:10)
	spines!(fig; style = :open)
	@test _a_ax(fig, :xaxis, :mirror) === false && _a_ax(fig, :yaxis, :showline) === true
	spines!(fig; color = :red, linewidth = 2)
	@test [_a_ax(fig, :yaxis, k) for k in (:mirror, :linecolor, :linewidth)] == [true, "#FF0000", 2]
	spines!(fig; left = false)
	@test _a_ax(fig, :yaxis, :showline) === false && [only(spine(fig))[k] for k in (:xref, :x0, :x1)] == ["x domain", 1, 1]
	spines!(fig; style = :open, bottom = (2, 9))
	@test (only(spine(fig))[:x0], only(spine(fig))[:x1]) == (2, 9)
	spines!(fig; style = :none)
	@test isempty(spine(fig)) && _a_ax(fig, :xaxis, :showline) === false
	@test _a_rejects(() -> spines!(fig; style = :half), fig, "`style` must be")
	# grid!: axis, colour with alpha, dash; major and minor grids separately.
	grid!(fig; axis = :y, color = "red", alpha = 0.5, width = 2, dash = "--")
	@test (_a_ax(fig, :xaxis, :showgrid), _a_ax(fig, :yaxis, :showgrid)) == (false, true)
	@test [_a_ax(fig, :yaxis, k) for k in (:gridcolor, :gridwidth, :griddash)] == ["rgba(255,0,0,0.5)", 2, "dash"]
	g = plot_scatter([1e-2, 1e2], [1, 2]; xscale = "log")
	grid!(g; which = :minor, alpha = 0.1, dash = ":")
	@test (_a_ax(g, :xaxis, :minor, :showgrid), _a_ax(g, :xaxis, :minor, :griddash), _a_ax(g, :xaxis, :griddash)) == (true, "dot", nothing)
	@test _a_rejects(() -> grid!(fig; axis = :z), fig, "`axis` must be")
end

@testset "automatic decade labels of paper styles follow the shown range" begin
	steps(rows) = with_style(:ieee) do
		s = subplots(2, 1; sync = false, shared_xaxes = true)
		foreach(r -> plot_scatter!(s, collect(rows[r]), [1, 2]; row = r, col = 1, xscale = "log"), 1:2)
		[_a_ax(s, k, :dtick) for k in (:xaxis, :xaxis2)]
	end
	full = steps([(1e-6, 1e6), (1e-6, 1e6)])
	@test all(>=(2), full) && steps([(1e-6, 1e6), (1.0, 10.0)]) == full
	# The labels the package wrote go when the axis becomes linear; the user's ticks stay.
	f = with_style(() -> plot_scatter(exp10.(0:5), 0:5; xscale = "log"), :ieee)
	@test _a_ax(f, :xaxis, :dtick) == 1
	plot_scatter!(f, [1.0], [1.0]; xscale = "linear")
	@test _a_ax(f, :xaxis, :dtick) === nothing && _a_ax(f, :xaxis, :minor, :tickmode) === nothing
	g = plot_scatter(0:10, 0:10)
	relayout!(g; xaxis_tick0 = 0, xaxis_dtick = 2)
	plot_scatter!(g, 0:10, 10:-1:0)
	@test _a_ax(g, :xaxis, :dtick) == 2
	# The room made for bar labels never replaces a range the user set.
	b = plot_bar(["a", "b"], [100.0, 80.0]; text = ["100", "80"], textposition = "outside")
	@test only(_a_ax(b, :yaxis, :autorangeoptions, :include)) > 100
	relayout!(b; yaxis_autorangeoptions_include = [200]); figsize!(b, 700, 300)
	@test _a_ax(b, :yaxis, :autorangeoptions, :include) == [200]
end

@testset "a second y axis has round tick labels" begin
	f = Plot([scatter(x = 1:10, y = (1:10) .^ 2), scatter(x = 1:10, y = sqrt.(1:10), yaxis = "y2")], Layout(yaxis2 = attr(overlaying = "y", side = "right")))
	svg = String(savefig(f; format = "svg"))
	@test [m[1] for m in eachmatch(r"class=\"y2tick\"><text[^>]*>([^<]+)</text>", svg)] == ["1", "1.5", "2", "2.5", "3"]
	# A notebook page draws with the plotly.js of the CDN, so there the setting is written out.
	@test occursin("\"tickmode\":\"auto\"", repr("text/html", f)) && _a_ax(f, :yaxis2, :tickmode) === nothing
end

@testset "secondary_xaxis!" begin
	c = 299792.458
	λ = 400.0:5:700.0
	fig = plot_scatter(λ, λ)
	secondary_xaxis!(fig, l -> c / l, ν -> c / ν; ticks = [450, 500, 600, 700], title = "THz")
	@test (_a_ax(fig, :xaxis2, :overlaying), _a_ax(fig, :xaxis2, :side), _a_ax(fig, :xaxis2, :title, :text)) == ("x", "top", "THz")
	@test _a_ax(fig, :xaxis2, :tickvals) ≈ c ./ [450, 500, 600, 700]      # positions in primary units
	@test _a_ax(fig, :xaxis2, :ticktext) == ["450", "500", "600", "700"] && _a_ax(fig, :xaxis, :range) == [400, 700]
	ev = plot_scatter([1.0, 2.0], [1, 2])
	secondary_xaxis!(ev, e -> 1.2398e-6 / e, m -> 1.2398e-6 / m)
	@test _a_ax(ev, :xaxis2, :ticktext) == ["8×10<sup>−7</sup>", "10<sup>−6</sup>", "1.2×10<sup>−6</sup>"]
	@test _a_rejects(() -> secondary_xaxis!(fig, l -> (l - 550)^2, identity), fig, "strictly monotone")
	@test _a_rejects(() -> secondary_xaxis!(fig, l -> c / l, ν -> ν), fig, "does not invert")
end

@testset "inset! / remove_inset!" begin
	sf = _a_grid(1, 2)
	hx = _a_ax(sf, :xaxis2, :domain)
	k = inset!(sf, (0.5, 0.5, 0.4, 0.4); row = 1, col = 2)
	@test _a_ax(sf, :xaxis3, :domain) ≈ hx[1] .+ [0.5, 0.9] .* (hx[2] - hx[1])
	before = [_a_ax(sf, a, :range) for a in (:xaxis, :xaxis2)]
	xlabel!(sf, "zoom"; inset = k); xrange!(sf, (1.5, 2.0); inset = k)
	plot_scatter!(sf, [1.5, 2.0], [2, 4]; inset = k)
	@test (_a_ax(sf, :xaxis3, :title, :text), _a_ax(sf, :xaxis3, :range)) == ("zoom", [1.5, 2.0])
	@test [_a_ax(sf, a, :range) for a in (:xaxis, :xaxis2)] == before && _a_data(sf)[end][:xaxis] == "x3"
	d = _a_grid(1, 1); xrange!(d, (0, 4)); yrange!(d, (4, 0))
	kd = inset!(d, (1, 1, 2, 2); coords = :data)
	@test collect(d.insets[kd].xdomain) ≈ [0.25, 0.75] ≈ collect(d.insets[kd].ydomain)
	@test _a_rejects(() -> inset!(sf, (0.5, 0.5, 2.0, 0.4)), sf, "outside the figure")
	@test _a_rejects(() -> xlabel!(sf, "x"; inset = 9), sf, "unknown inset id 9")
	remove_inset!(sf, k)
	@test isempty(sf.insets) && !haskey(_a_layout(sf), :xaxis3) && length(_a_data(sf)) == 2
end

@testset "templates" begin
	ink = "#f2f5fa"
	fig = plot_scatter(1:3, 1:3; legend = "a")
	relayout!(fig, xaxis = attr(linecolor = "red"))
	set_template!(fig, "plotly_dark")
	# The frame and legend box follow the template; a colour the user chose stays.
	@test (_a_ax(fig, :yaxis, :linecolor), _a_ax(fig, :xaxis, :linecolor)) == (ink, "red")
	@test _a_ax(fig, :legend, :bgcolor) == "rgba(17,17,17,0.72)"
	# So do the black arrows, error bars and text of a journal style.
	bars = with_style(() -> plot_bar(["a", "b"], [1, 2]; error_y = [0.1, 0.1]), :ieee)
	annotate!(bars, 0, 1, "n"); set_template!(bars, "plotly_dark")
	@test (_a_data(bars)[1].fields[:error_y][:color], _a_layout(bars)[:annotations][1][:arrowcolor]) == (ink, ink)
	@test _a_ax(with_style(() -> plot_scatter(1:3, 1:3), :ieee; template = "plotly_dark"), :font, :color) == ink
	sf = _a_grid(1, 2); set_template!(sf, :plotly_dark)
	@test _a_ax(sf, :xaxis2, :linecolor) == ink
	@test_logs (:warn, r"unrecognized template \"nope\"") set_template!(fig, "nope")
	original = get_default_template()
	try
		set_default_template!(:plotly_dark)
		@test _a_ax(plot_area(1:3, [1, 3, 2]), :yaxis, :tickcolor) == ink
	finally
		set_default_template!(original)
	end
end

@testset "PlotStyle, register_style!, with_style and set_default_style!" begin
	for (kw, needle) in (((fontsize = -1,), "fontsize"), ((ticks = :sideways,), "ticks"), ((margin = (q = 2,),), "margin"),
			((width = 5,), "`width`"), ((font_color = "notacolor",), "font_color"), ((font_size = 9,), "unknown keyword(s) `font_size`"))
		@test occursin(needle, _a_msg(() -> PlotStyle(; kw...)))
	end
	s = PlotStyle(; fontsize = 18)
	@test_throws ArgumentError (s.fontsize = -1)
	register_style!("axes_style_test", s)
	s.fontsize = 40                                        # the registry holds a copy
	try
		@test with_style(() -> get_default_style().fontsize, :axes_style_test) == 18
	finally
		delete!(PlotlySupply._STYLE_REGISTRY, :axes_style_test)
	end
	@test occursin("register_style!", _a_msg(() -> register_style!(:ieee, PlotStyle())))
	# Scoped: nested, restored after an error, and per task.
	@test with_style(() -> with_style(() -> get_default_style().fontsize, :default; fontsize = 20), :publication) == 20
	@test_throws ErrorException with_style(() -> error("boom"), :publication)
	@test get_default_style() == PlotStyle()
	# Read the first task's width while the other task's style is active.
	entered, measured = Base.Event(), Base.Event()
	width() = get(_a_layout(plot_scatter(1:2, 1:2)), :width, nothing)
	with_style(:ieee) do
		other = @async with_style(:default) do
			notify(entered)
			wait(measured)
			width()
		end
		wait(entered)
		try
			@test width() == journal_width(:ieee; units = :px)
		finally
			notify(measured)
		end
		@test fetch(other) === nothing
	end
	try
		set_default_style!(:publication; tick_fontsize = 11)
		@test _a_ax(plot_scatter(1:2, 1:2), :xaxis, :tickfont, :size) == 11
		@test occursin("fontsize", _a_msg(() -> set_default_style!(; fontsize = -1))) && get_default_style().tick_fontsize == 11
	finally
		set_default_style!(:default)
	end
end

@testset "journal styles, journal_width, figsize!" begin
	mm = 96 / 25.4
	serif, sans = "Times New Roman, Times, Liberation Serif, serif", "Arial, Helvetica, Liberation Sans, sans-serif"
	# name, column widths in px, font, size in pt
	for (name, widths, family, pt) in ((:ieee, (336, 7.16 * 96), serif, 8), (:aps, (86mm, 172mm), serif, 9),
			(:nature, (89mm, 183mm), sans, 7), (:elsevier, (90mm, 190mm), sans, 9),
			(:springer, (84mm, 174mm), "Helvetica, Arial, Liberation Sans, sans-serif", 8), (:aip, (3.37 * 96, 6.69 * 96), serif, 8))
		f = with_style(() -> plot_scatter(1:3, 1:3; xlabel = "x"), name)
		@test _a_layout(f)[:width] ≈ widths[1] && _a_layout(f)[:height] ≈ 0.75 * widths[1]
		@test _a_ax(f, :font, :family) == family && _a_ax(f, :xaxis, :tickfont, :size) ≈ pt * 4 / 3
		@test [journal_width(name; columns, units = :px) for columns in 1:2] ≈ collect(widths)
	end
	@test journal_width(:ieee) == 3.5 && journal_width(:springer; units = :mm) === 84.0   # exact in its own unit
	@test occursin("1, 2 column(s)", _a_msg(() -> journal_width(:ieee; columns = 1.5)))
	fig = plot_scatter(1:3, 1:3)
	figsize!(fig, 252, 180; units = :pt)
	@test (_a_layout(fig)[:width], _a_layout(fig)[:height]) == (336, 240)
	figsize!(fig, "elsevier"; columns = 1.5, aspect = 0.5)
	@test (_a_layout(fig)[:width], _a_layout(fig)[:height]) == (140mm, 70mm)
	# A grid keeps the aspect of the style it was made with.
	sf = with_style(() -> _a_grid(1, 2), :nature; aspect = 1.2)
	figsize!(sf, :nature)
	@test _a_layout(sf)[:height] ≈ 1.2 * 89mm
	for (call, needle) in ((() -> figsize!(fig, 0, 100), "figsize!"), (() -> figsize!(fig, :optica), "unknown journal"),
			(() -> figsize!(fig, :nature; height = 171, units = :mm), "at most 170 mm"))
		@test _a_rejects(call, fig, needle)
	end
end

@testset "a style on new and existing figures" begin
	d = plot_scatter(1:3, 1:3)
	@test !any(k -> haskey(_a_layout(d), k), (:font, :colorway, :width, :meta))
	@test (_a_ax(d, :xaxis, :mirror), _a_ax(d, :xaxis, :ticks), _a_ax(d, :xaxis, :linecolor)) == (true, "outside", "#000000")
	g = with_style(() -> plot_scatter(1:3, 1:3; title = "T"), :publication; spines = :open, ticks = :inside, grid = false)
	@test [_a_ax(g, :xaxis, k) for k in (:mirror, :ticks, :showgrid)] == [false, "inside", false]
	@test (_a_ax(g, :font, :size), _a_ax(g, :title, :font, :size), _a_ax(g, :xaxis, :tickfont, :size)) == (14, 16, 12)
	# Line cycle: dashes and symbols restart in every cell; what the caller set is kept.
	sf = with_style(() -> subplots(1, 2; sync = false), :ieee)
	with_style(:ieee) do
		foreach(c -> plot_scatter!(sf, 1:3, [1:3, 3:-1:1]; row = 1, col = c), 1:2)
	end
	@test [_a_line(t)[:dash] for t in _a_data(sf)] == ["solid", "dash", "solid", "dash"]
	kept = with_style(() -> plot_scatter(1:3, 1:3; dash = "dot", linewidth = 4), :ieee)
	@test (_a_line(kept.data[1])[:dash], _a_line(kept.data[1])[:width]) == ("dot", 4)
	# A figure carries its style: later calls outside the block give the same figure.
	build() = plot_scatter([1.0, 1000.0], [1, 2]; xscale = "log", legend = "a")
	mutate(f) = (plot_scatter!(f, [1.0, 10.0], [2, 3]; legend = "b"); xlabel!(f, "t"); hline!(f, 1.5))
	inside = with_style(() -> (f = build(); mutate(f); f), :ieee)
	outside = with_style(build, :ieee); mutate(outside)
	@test _a_json(inside) == _a_json(outside)
end

@testset "set_fonts!, font size limits, tight_layout!" begin
	fig = plot_scatter(1:3, 1:3; title = "T", xlabel = "x", legend = "a")
	plot_scatter!(fig, 1:3, 3:-1:1; secondary_y = true)
	set_fonts!(fig; family = "Arial", size = 13, color = "0.2", title = 20, label = 15, tick = 9, legend = 11)
	@test _a_sd(_a_layout(fig)[:font]) == Dict(:family => "Arial", :size => 13, :color => "#333333")
	@test [_a_ax(fig, :title, :font, :size), _a_ax(fig, :xaxis, :title, :font, :size), _a_ax(fig, :yaxis2, :tickfont, :size),
		_a_ax(fig, :legend, :font, :size)] == [20, 15, 9, 11]
	set_fonts!(fig; tick = 7.5, units = :pt)
	@test _a_ax(fig, :xaxis, :tickfont, :size) == 10 && _a_ax(fig, :xaxis, :title, :font, :size) == 15
	sf = _a_grid(1, 2); set_fonts!(sf; row = 1, col = 2, tick = 8)
	@test _a_ax(sf, :xaxis2, :tickfont, :size) == 8 && _a_ax(sf, :xaxis, :tickfont, :size) === nothing
	# plotly.js draws a font below 1 px (a figure below 10 px) at its default size, so both are refused.
	for (call, needle) in ((() -> set_fonts!(fig; tick = 0.5, units = :pt), "at least 0.75 pt (1 px); got 0.5 pt"),
			(() -> annotate!(fig, 2, 2, "a"; fontsize = 0.5), "at least 1 px"), (() -> title!(fig, "T"; fontsize = 0.5), "at least 1 px"),
			(() -> plot_scatter!(fig, 1:3, 1:3; fontsize = 0.5), "at least 1 px"),
			(() -> plot_scatter!(fig, 1:3, 1:3; height = 5), "at least 10 px"))
		@test _a_rejects(call, fig, needle)
	end
	@test occursin("`width` must be 0 (automatic) or at least 10 px", _a_msg(() -> plot_heatmap([1 2; 3 4]; width = 5)))
	tight_layout!(fig; pad = 2.5)
	@test _a_ax(fig, :margin, :l) == 2.5 && _a_ax(fig, :title, :automargin) === true
	grid(titles) = tight_layout!(subplots(1, 2; sync = false, title = "Figure", subplot_titles = titles))
	@test _a_ax(grid(["a" "b"]), :margin, :t) > _a_ax(grid(["" ""]), :margin, :t)
	@test _a_rejects(() -> tight_layout!(fig; pad = -1), fig, "tight_layout!")
end

@testset "a log axis for lines with positive data" begin
	f = plot_vlines([1.0, 10, 100], 0, [1, 2, 3])
	plot_scatter!(f, [1, 10], [1, 2]; xscale = "log")               # the room below 1 is not data
	# On a log axis even the padding is in decades. The glyph padding
	# gives a lower bound and the scatter markers can require more room.
	lo = _a_ax(f, :xaxis, :autorangeoptions, :clipmin)
	span = log10(100) - log10(1)
	@test _a_ax(f, :xaxis, :type) == "log"
	@test exp10(-PlotlySupply._FIN_AUTORANGE_PAD * span) <= lo <= exp10(-PlotlySupply._FIN_OVERLAY_PAD * span)
	z = plot_vlines([-1.0, 10], 0, [1, 2])
	@test _a_rejects(() -> plot_scatter!(z, [1], [1]; xscale = "log"), z, "reaches values <= 0")
	line = match(r"class=\"js-line\" d=\"M([\d.]+)", String(savefig(f; format = "svg")))[1]
	@test parse(Float64, line) > 0  # the stroke begins inside the frame
end

@testset "line plots: band, segments, vlines, hlines" begin
	f = plot_band(0:2, [0, 0.5, 1], [1, 2, 3]; color = "steelblue"); t = only(f.data)
	@test t[:x] == [0, 1, 2, 2, 1, 0] && t[:y] == [1, 2, 3, 1, 0.5, 0] && t[:fill] == "toself"
	@test t[:fillcolor] == "rgba(70,130,180,0.25)"
	w = plot_band(0:5, 0, 1:6; where = [true, true, false, false, true, true])
	@test w.data[1][:x] == [0, 1, 1, 0, nothing, 4, 5, 5, 4]
	s = plot_segments([0, 2], [0, 1], [1, 3], [1, 0])
	@test s.data[1][:x] == [0, 1, nothing, 2, 3, nothing] && s.data[1][:y] == [0, 1, nothing, 1, 0, nothing]
	v = plot_vlines([1, 2], 0, [1, 2])
	@test v.data[1][:x] == [1, 1, nothing, 2, 2, nothing] && v.data[1][:y] == [0, 1, nothing, 0, 2, nothing]
	plot_hlines!(v, 0.5, 1, 3; secondary_y = true)
	@test (v.data[2][:y], v.data[2][:yaxis]) == ([0.5, 0.5, nothing], "y2")
	@test _a_rejects(() -> plot_band!(f, 0:2, 0, [1, 2]), f, "plot_band!")
	@test _a_rejects(() -> plot_segments!(f, [0, 1], [0, 1], [1, 2, 3], [1, 0]), f, "plot_segments!")
end

@testset "line plots: ecdf, kde, complex" begin
	e = plot_ecdf([3.0, 1.0, 2.0, NaN, missing])
	@test e.data[1][:x] == [1, 1, 2, 3] && e.data[1][:y] ≈ [0, 1 / 3, 2 / 3, 1] && _a_line(e.data[1])[:shape] == "hv"
	@test plot_ecdf([3, 1, 2]; complementary = true, stat = :count).data[1][:y] == [3, 2, 1, 0]
	gauss(g, xs, h) = sum(exp(-0.5 * ((g - s) / h)^2) for s in xs) / (length(xs) * h * sqrt(2π))
	xs = [-1.0, 0, 0, 1, 2]
	k = plot_kde(xs; bandwidth = 0.5, npoints = 101, cut = 2).data[1]
	@test (length(k[:x]), k[:x][1], k[:x][end]) == (101, -2.0, 3.0) && k[:y][51] ≈ gauss(k[:x][51], xs, 0.5)
	data = collect(1.0:10)
	h = (4 / 3)^(1 / 5) * sqrt(sum((data .- 5.5) .^ 2) / 9) * 10^(-1 / 5)      # Scott's rule
	@test plot_kde(data; bandwidth = :scott, npoints = 3, cut = 0).data[1][:y][1] ≈ gauss(1.0, data, h)
	c = plot_complex([1 + 1im, -1 + 0.5im, -2im]; unit_circle = true)
	@test c.data[1][:x] == [1, -1, 0] && c.data[1][:y] == [1, 0.5, -2] && _a_ax(c, :yaxis, :scaleanchor) == "x"
	@test all(≈(1), hypot.(c.data[2][:x], c.data[2][:y]))
	for bad in (() -> plot_ecdf(Float64[]), () -> plot_kde([1.0]), () -> plot_kde(xs; bandwidth = -1), () -> plot_complex(["a"]))
		@test _a_msg(bad) != "no error"
	end
end
