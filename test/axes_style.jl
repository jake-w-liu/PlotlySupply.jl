using Test, PlotlySupply

# Axis helpers (labels, ranges, ticks, frame, grid, secondary x axis, insets),
# templates, PlotStyle and the style API, figure-wide helpers (set_fonts!,
# tight_layout!, figsize!) and the line plots of src/sci/lines.jl.

isdefined(@__MODULE__, :_PLOTLYSUPPLY_TESTUTILS) || include("testutils.jl")

const _A = PlotlySupply
const _A_PB = PlotlySupply.PlotlyBase
const _A_DARK_INK = "#f2f5fa"
const _A_DARK_LEGEND = (bgcolor = "rgba(17,17,17,0.72)", bordercolor = "rgba(255,255,255,0.25)")
const _A_LIGHT_LEGEND = (bgcolor = "rgba(255,255,255,0.72)", bordercolor = "rgba(0,0,0,0.15)")
const _A_OKABE_ITO = ["#0072B2", "#D55E00", "#009E73", "#CC79A7", "#000000", "#E69F00", "#56B4E9", "#F0E442"]

_a_sd(x) = _A._symbol_dict(x)
_a_plot(f) = _A._plot_obj(f)
_a_layout(f) = _a_plot(f).layout.fields
_a_json(f) = _A_PB.JSON.json(_a_plot(f))
# Nested field of a layout entry, `nothing` when any level is missing.
_a_get(x, keys...) = (for k in keys; x = _A._cmn_mapping_get(x, k); end; x)
_a_ax(f, key, keys...) = _a_get(get(_a_layout(f), key, nothing), keys...)
_a_err(f) = try
	f()
	nothing
catch err
	err
end
_a_msg(f) = (e = _a_err(f); e isa ArgumentError ? e.msg : "no ArgumentError: $(typeof(e))")
# A user error: ArgumentError containing `needle`, and the figure unchanged.
function _a_rejects(f, fig, needle)
	before = _a_json(fig)
	msg = _a_msg(f)
	ok = occursin(needle, msg) && _a_json(fig) == before
	ok || @info "rejection" needle msg
	return ok
end
_a_line(t) = _a_sd(get(t.fields, :line, Dict{Symbol, Any}()))

# Trace attributes that count how often the trace type is read.
struct _ACountingFields <: AbstractDict{Symbol, Any}
	fields::Dict{Symbol, Any}
	type_reads::Base.RefValue{Int}
end
Base.get(f::_ACountingFields, key, default) = (key === :type && (f.type_reads[] += 1); get(f.fields, key, default))
Base.getindex(f::_ACountingFields, key) = f.fields[key]
Base.setindex!(f::_ACountingFields, value, key) = (f.fields[key] = value; f)
Base.haskey(f::_ACountingFields, key) = haskey(f.fields, key)
Base.delete!(f::_ACountingFields, key) = (delete!(f.fields, key); f)
Base.length(f::_ACountingFields) = length(f.fields)
Base.iterate(f::_ACountingFields, state...) = iterate(f.fields, state...)

function _a_grid(rows, cols)
	sf = subplots(rows, cols; sync = false)
	for r in 1:rows, c in 1:cols
		plot_scatter!(sf, [1.0, 2.0, 3.0], [1.0, 4.0, 9.0]; row = r, col = c)
	end
	return sf
end

@testset "axis labels" begin
	fig = plot_scatter([1.0, 2.0, 3.0], [4.0, 5.0, 6.0])
	@test xlabel!(fig, "time (s)") === nothing && ylabel!(fig, "signal") === nothing
	@test _a_ax(fig, :xaxis, :title, :text) == "time (s)" && _a_ax(fig, :yaxis, :title, :text) == "signal"
	# Math goes through the mathtext layer; LaTeXStrings and SubStrings work.
	xlabel!(fig, L"\alpha^2")
	@test _a_ax(fig, :xaxis, :title, :text) == _A._label("\$\\alpha^2\$")
	ylabel!(fig, split("signal level")[1])
	@test _a_ax(fig, :yaxis, :title, :text) == "signal"
	# A title font the user set is kept.
	relayout!(fig; xaxis_title_font = attr(size = 21))
	xlabel!(fig, "new")
	@test _a_ax(fig, :xaxis, :title, :font, :size) == 21
	# 3-D scenes and scene cells.
	f3 = plot_scatter3d([1.0, 2.0], [1.0, 2.0], [1.0, 2.0])
	xlabel!(f3, "X"); ylabel!(f3, "Y")
	@test zlabel!(f3, "Z") === nothing
	@test [_a_ax(f3, :scene, a, :title, :text) for a in (:xaxis, :yaxis, :zaxis)] == ["X", "Y", "Z"]
	mixed = subplots(1, 3; sync = false, specs = [Spec(kind = "xy") Spec(kind = "scene") Spec(kind = "polar")])
	@test zlabel!(mixed, "height"; row = 1, col = 2) === mixed
	@test _a_ax(mixed, :scene, :zaxis, :title, :text) == "height" && (mixed.current_row, mixed.current_col) == (1, 2)
	# Secondary y.
	tw = plot_scatter([1.0, 2.0], [3.0, 4.0]; ylabel = "left")
	@test occursin("has no secondary y-axis", _a_msg(() -> ylabel!(tw, "right"; secondary_y = true)))
	plot_scatter!(tw, [1.0, 2.0], [30.0, 40.0]; secondary_y = true)
	ylabel!(tw, "right"; secondary_y = true)
	@test _a_ax(tw, :yaxis2, :title, :text) == "right" && _a_ax(tw, :yaxis, :title, :text) == "left"
	# A twin y axis takes the primary's fonts and line styling.
	relayout!(fig; yaxis_tickfont = attr(size = 14), yaxis_linecolor = "#abcdef")
	plot_scatter!(fig, [1.0, 2.0], [1.0, 2.0]; secondary_y = true)
	@test _a_ax(fig, :yaxis2, :tickfont, :size) == 14 && _a_ax(fig, :yaxis2, :linecolor) == "#abcdef"
	# Errors.
	@test _a_rejects(() -> xlabel!(fig, "a"; row = 1, col = 1), fig, "xlabel!: `row`/`col` select a SubplotFigure cell")
	@test _a_rejects(() -> xlabel!(fig, "a"; show = true), fig, "xlabel!: figure helpers have no `show` keyword")
	@test occursin("zlabel!: a Cartesian (xy) cell has no z axis", _a_msg(() -> zlabel!(plot_scatter([1.0], [1.0]), "z")))
	@test _a_rejects(() -> xlabel!(mixed, "r"; row = 1, col = 3), mixed, "axis titles apply to Cartesian (xy) and 3-D scene cells")
	@test _a_rejects(() -> zlabel!(mixed, "z"; row = 1, col = 1), mixed, "needs a 3-D scene cell")
end

@testset "axis ranges" begin
	fig = plot_scatter([1.0, 2.0, 3.0], [4.0, 5.0, 6.0])
	relayout!(fig; xaxis_autorange = true)
	@test xrange!(fig, (0, 5)) === nothing
	@test _a_ax(fig, :xaxis, :range) == [0, 5] && _a_ax(fig, :xaxis, :autorange) === false
	yrange!(fig, [1.5, 7])
	@test _a_ax(fig, :yaxis, :range) == [1.5, 7]
	xrange!(fig, (5, 0))                                    # reversed is kept
	@test _a_ax(fig, :xaxis, :range) == [5, 0]
	for sentinel in (nothing, (0, 0), [nothing, nothing])  # back to automatic
		xrange!(fig, (0, 3)); xrange!(fig, sentinel)
		@test _a_ax(fig, :xaxis, :autorange) === true && _a_ax(fig, :xaxis, :range) === nothing
	end
	# Log axes take data values.
	lg = plot_scatter([1e-3, 1.0, 1e3], [1.0, 2.0, 3.0]; xscale = "log")
	xrange!(lg, (1e-3, 1e2))
	@test _a_ax(lg, :xaxis, :range) ≈ [-3.0, 2.0]
	@test _a_rejects(() -> xrange!(lg, (0, 10)), lg, "log-axis values must be positive")
	# One-sided limits: autorange within a bound.
	one = plot_scatter([1.0, 2.0, 3.0], [1.0, 4.0, 2.0])
	@test yrange!(one, (0, nothing)) === nothing
	@test _a_ax(one, :yaxis, :autorange) === true && _a_ax(one, :yaxis, :autorangeoptions, :minallowed) == 0
	xrange!(one, (nothing, 10))
	@test _a_ax(one, :xaxis, :autorangeoptions, :maxallowed) == 10
	xrange!(one, (0, 5))                                    # a full range replaces it
	@test _a_ax(one, :xaxis, :range) == [0, 5] && _a_ax(one, :xaxis, :autorangeoptions) === nothing
	xrange!(lg, (0.01, nothing))
	@test _a_ax(lg, :xaxis, :autorangeoptions, :minallowed) ≈ -2.0
	# On an equal-aspect axis the limit becomes a full range from the data.
	e = plot_scatter([0.0, 2.0], [0.0, 1.0])
	xrange!(e, (-2, nothing)); axis_equal!(e)
	@test _a_ax(e, :xaxis, :autorange) === false && _a_ax(e, :xaxis, :range) ≈ [-2.0, 2.1]
	# 3-D: the open end comes from the data.
	f3 = plot_scatter3d([0.0, 1.0], [0.0, 1.0], [0.0, 1.0])
	@test zrange!(f3, (0, 2)) === nothing
	@test _a_ax(f3, :scene, :zaxis, :range) == [0, 2] && _a_ax(f3, :scene, :zaxis, :autorange) === false
	zrange!(f3, (nothing, 2))
	@test _a_ax(f3, :scene, :zaxis, :range) ≈ [-1 / 32, 2.0]
	# A scene range keeps the drawn proportions of a data-aspect scene.
	pts = collect(0.0:0.1:1.0)
	s = plot_scatter3d(pts, pts, pts; aspectmode = "data")
	zrange!(s, [0, 4])
	@test _a_ax(s, :scene, :aspectmode) == "manual" && _a_ax(s, :scene, :aspectratio, :x) ≈ (17 / 16) / 4
	# Shared (matched) axes: the range is set on the group's root.
	sf = subplots(2, 1; sync = false, shared_xaxes = true)
	plot_scatter!(sf, 0:20, collect(0.0:20.0); row = 1, col = 1)
	plot_scatter!(sf, 0:20, collect(20.0:-1:0.0); row = 2, col = 1)
	@test xrange!(sf, [0, 5]; row = 1, col = 1) === sf
	ranged = [k for k in (:xaxis, :xaxis2) if _a_ax(sf, k, :range) == [0, 5]]
	@test length(ranged) == 1 && _a_ax(sf, only(ranged), :matches) === nothing
	xrange!(sf, (-4, nothing); row = 2, col = 1)
	@test all(k -> _a_ax(sf, k, :autorangeoptions, :minallowed) == -4, (:xaxis, :xaxis2))
	# Date and category axes.
	dt = plot_scatter(["2020-01-01", "2020-03-01"], [1.0, 2.0])
	relayout!(dt; xaxis_type = "date")
	xrange!(dt, ("2020-01-15", "2020-02-15"))
	@test _a_ax(dt, :xaxis, :range) == ["2020-01-15", "2020-02-15"]
	cat = plot_scatter(["a", "b", "c"], [1.0, 2.0, 3.0])
	xrange!(cat, (-0.5, 2.5))
	@test _a_ax(cat, :xaxis, :range) == [-0.5, 2.5]
	@test _a_rejects(() -> xrange!(cat, ("a", "c")), cat, "xrange!: `range` bounds on a category axis must be numbers")
	# Errors leave the figure unchanged.
	q = plot_scatter([1.0, 2.0], [1.0, 4.0])
	for (r, needle) in (([1], "exactly 2 elements"), (5, "must be a 2-element vector or tuple"),
			([1, Inf], "bounds must be finite"), ([2, 2], "the range bounds must differ"),
			([true, false], "range bounds must be numbers"), ((1, missing), "an open bound of a one-sided limit is written `nothing`"),
			((20, nothing), "fixes one end of the axis beyond all of its data"))
		@test _a_rejects(() -> yrange!(q, r), q, needle)
	end
	@test _a_rejects(() -> xrange!(q, (0, 1); inset = 1), q, "xrange!: `inset` needs a SubplotFigure")
	@test _a_rejects(() -> yrange!(sf, (0, 1); row = 1), sf, "`row` and `col` must be given together")
	@test occursin("plot_scatter: `yrange`: the range bounds must differ", _a_msg(() -> plot_scatter([1.0, 2.0], [1.0, 2.0]; yrange = (5, 5))))
	cyc = plot_scatter([1.0, 2.0], [1.0, 2.0])
	relayout!(cyc; xaxis_matches = "x2", xaxis2 = attr(matches = "x"))
	@test occursin("form a cycle", _a_msg(() -> xrange!(cyc, (0, 1))))
	@test occursin("zrange!: a Cartesian (xy) cell has no z axis", _a_msg(() -> zrange!(plot_scatter([1.0], [1.0]), (0, 1))))
end

@testset "helpers on a SyncPlot refresh the window; a failed call does not" begin
	sp = _subplot_counting_syncplot(plot_scatter([1.0, 2.0], [3.0, 4.0]), "axes-style-div")
	_subplot_refresh_calls[] = 0
	@test xrange!(sp, (1, 2)) === nothing && xlabel!(sp, "renderer") === nothing
	@test _a_ax(sp.plot, :xaxis, :range) == [1, 2] && _a_ax(sp.plot, :xaxis, :title, :text) == "renderer"
	n = _subplot_refresh_calls[]
	@test n >= 2
	before = _a_json(sp.plot)
	@test occursin("exactly 2 elements", _a_msg(() -> xrange!(sp, (1, 2, 3))))
	@test _a_json(sp.plot) == before && _subplot_refresh_calls[] == n
end

@testset "xticks! / yticks!" begin
	# Log axis: values in data units, plotly's power labels (no "~g").
	fig = plot_scatter([1e-3, 0.5, 1.0], [1.0, 2.0, 3.0]; xscale = "log")
	@test xticks!(fig, [1e-3, 1e-2, 1e-1, 1.0]) === nothing
	@test _a_ax(fig, :xaxis, :tickvals) == [1e-3, 1e-2, 1e-1, 1.0]
	@test _a_ax(fig, :xaxis, :tickformat) === nothing && _a_ax(fig, :xaxis, :exponentformat) == "power"
	xrange!(fig, (1e-3, 1)); xticks!(fig; subs = (1, 2, 5))
	@test _a_ax(fig, :xaxis, :tickvals) == [0.001, 0.002, 0.005, 0.01, 0.02, 0.05, 0.1, 0.2, 0.5, 1.0]
	xticks!(fig; minor = true)
	@test _a_ax(fig, :xaxis, :minor, :tickmode) == "array" && _a_ax(fig, :xaxis, :minor, :tickvals)[1:3] ≈ [0.003, 0.004, 0.006]
	xticks!(fig; minor = false)
	@test _a_ax(fig, :xaxis, :minor, :ticks) == ""
	# Linear axis: "~g" labels; a later exponentformat drops them; a user format is kept.
	lin = plot_scatter([0.0, 1.0], [2.0, 3.0])
	xticks!(lin, [0, 0.5, 1])
	@test _a_ax(lin, :xaxis, :tickformat) == "~g"
	xticks!(lin; exponentformat = "e")
	@test _a_ax(lin, :xaxis, :tickformat) === nothing && _a_ax(lin, :xaxis, :exponentformat) == "e"
	xticks!(lin, [0, 1]; format = ".2f"); xticks!(lin, [0, 0.5])
	@test _a_ax(lin, :xaxis, :tickformat) == ".2f"
	# Tick length/width/direction/angle; minor ticks follow the length.
	xticks!(lin; tickwidth = 2, ticklen = 8, minor = true, direction = :inside, angle = 30)
	@test (_a_ax(lin, :xaxis, :tickwidth), _a_ax(lin, :xaxis, :ticklen), _a_ax(lin, :xaxis, :ticks), _a_ax(lin, :xaxis, :tickangle)) == (2, 8, "inside", 30)
	@test _a_ax(lin, :xaxis, :minor, :ticklen) ≈ 4.8 && _a_ax(lin, :xaxis, :minor, :ticks) == "inside"
	xticks!(lin; direction = :none)
	@test _a_ax(lin, :xaxis, :ticks) == "" && _a_ax(lin, :xaxis, :minor, :ticks) == ""
	# Math labels; dates; a shared group gets the ticks on every member.
	pf = plot_scatter(collect(range(0, 2π; length = 20)), sin.(range(0, 2π; length = 20)))
	xticks!(pf, [0, π, 2π], ["0", "\$\\pi\$", "\$2\\pi\$"])
	@test _a_ax(pf, :xaxis, :ticktext) == _A._label.(["0", "\$\\pi\$", "\$2\\pi\$"])
	fd = plot_scatter([_A.Dates.Date(2020, 1, 1), _A.Dates.Date(2020, 6, 1)], [1.0, 2.0])
	xticks!(fd, [_A.Dates.Date(2020, 1, 1), _A.Dates.Date(2020, 3, 1)], ["Jan", "Mar"])
	@test _a_ax(fd, :xaxis, :tickvals) == ["2020-01-01", "2020-03-01"]
	sh = subplots(1, 2; sync = false, shared_yaxes = true)
	plot_scatter!(sh, 1:3, [1.0, 10, 100]; row = 1, col = 1, yscale = "log")
	plot_scatter!(sh, 1:3, [2.0, 20, 50]; row = 1, col = 2, yscale = "log")
	yticks!(sh, [1, 10, 100]; row = 1, col = 2)
	@test _a_ax(sh, :yaxis, :tickvals) == _a_ax(sh, :yaxis2, :tickvals) == [1.0, 10.0, 100.0]
	# Only the addressed cell's axis changes; secondary_y addresses the twin.
	sf = _a_grid(1, 2)
	xticks!(sf, [1, 2, 3]; row = 1, col = 2)
	@test _a_ax(sf, :xaxis2, :tickvals) == [1.0, 2.0, 3.0] && _a_ax(sf, :xaxis, :tickvals) === nothing
	tw = plot_scatter(1:3, [1.0, 2, 3])
	plot_scatter!(tw, 1:3, [10.0, 20, 30]; secondary_y = true)
	yticks!(tw, [10, 20, 30]; secondary_y = true)
	@test _a_ax(tw, :yaxis2, :tickvals) == [10.0, 20.0, 30.0] && _a_ax(tw, :yaxis, :tickvals) === nothing
	# The :decades preset (one label per decade, D1 minor ticks) and :auto.
	ll = plot_scatter(exp10.(range(-3, 5; length = 30)), exp10.(range(-6, 7; length = 30)); xscale = "log", yscale = "log")
	xticks!(ll, :decades); yticks!(ll, :decades)
	@test (_a_ax(ll, :xaxis, :tickmode), _a_ax(ll, :xaxis, :dtick), _a_ax(ll, :xaxis, :minor, :dtick)) == ("linear", 1, "D1")
	@test _a_ax(ll, :yaxis, :dtick) == 2                     # 13 decades: every other one
	xticks!(ll, :auto)
	@test _a_ax(ll, :xaxis, :dtick) === nothing && _a_ax(ll, :yaxis, :dtick) == 2
	big = plot_scatter([1, 2], [1e-160, 1e160]; yscale = "log")
	yticks!(big, :decades)
	@test _a_ax(big, :yaxis, :dtick) == 40
	# A one-sided limit fixes the end plotly.js starts (or stops) the axis
	# at: the preset counts the decades from there. It counted the data
	# only, so `xrange!(f, (1e-12, nothing))` on data 1..1e3 labelled all 15
	# decades where the two-sided range labels every other one.
	for (limit, data) in (((1e-12, nothing), [1.0, 1e3]), ((nothing, 1e15), [1.0, 10.0]))
		one = plot_scatter(data, [1.0, 2.0]; xscale = "log")
		xrange!(one, limit)
		xticks!(one, :decades)
		two = plot_scatter(data, [1.0, 2.0]; xscale = "log")
		xrange!(two, (something(limit[1], data[1]), something(limit[2], data[2])))
		xticks!(two, :decades)
		@test _a_ax(one, :xaxis, :dtick) == _a_ax(two, :xaxis, :dtick) == 2
	end
	# subs labels use one power format.
	sub = plot_scatter(10.0 .^ (-3:3), 10.0 .^ (-2:4); yscale = "log")
	yticks!(sub; subs = (1, 2, 5))
	@test _a_ax(sub, :yaxis, :ticktext)[1:3] == ["10<sup>−2</sup>", "2×10<sup>−2</sup>", "5×10<sup>−2</sup>"]
	# Errors leave the figure unchanged.
	for (call, needle) in ((() -> xticks!(fig, [1e-3, 1e-2], ["a"]), "xticks!: got 1 tick labels for 2 tick values"),
			(() -> xticks!(fig, [0.0, 1.0]), "log-axis values must be positive"),
			(() -> xticks!(fig; tickwidth = -1), "xticks!: `tickwidth` must be a finite number >= 0"),
			(() -> xticks!(fig; direction = :both), "plotly.js draws ticks on one side"),
			(() -> xticks!(fig; direction = :none, minor = true), "cannot be combined with `minor = true`"),
			(() -> xticks!(fig; secondary_y = true), "xticks!: unsupported keyword argument(s) `secondary_y`"),
			(() -> yticks!(fig, :decade), "yticks!: unknown tick preset :decade"),
			(() -> xticks!(fig, [_A.Dates.Date(2020, 1, 1)]), "a logarithmic axis needs numeric tick values"),
			(() -> yticks!(fig, :decades), "needs a logarithmic axis"))
		@test _a_rejects(call, fig, needle)
	end
	@test occursin("xticks!: tick control applies to Cartesian (xy) cells",
		_a_msg(() -> xticks!(plot_scatter3d([1.0, 2.0], [1.0, 2.0], [1.0, 2.0]), [1, 2])))
end

@testset "decade label text as plotly.js writes it" begin
	# formatLog/numFormat: B and SI prefixes from |n| > minexponent (3) only,
	# "none" writes every digit with thousands separators.
	@test [_A._axes_decade_label(n, "SI") for n in (-4, -3, 3, 4)] == ["100μ", "0.001", "1000", "10k"]
	@test [_A._axes_decade_label(n, "B") for n in (-3, 3, 9)] == ["0.001", "1000", "1B"]
	@test [_A._axes_decade_label(n, "none") for n in (-2, 3, 4, 6)] == ["0.01", "1000", "10,000", "1,000,000"]
	# Decades past 1e308 are written from n (10^n overflows Float64).
	@test _A._axes_decade_label(320, "none") == "100" * repeat(",000", 106)
end

@testset "subs ticks on a shared axis cover the range of the group" begin
	# The rows share x; the axis shows 1e-3..1e3 from the second row's data.
	sh = subplots(2, 1; sync = false, shared_xaxes = true)
	plot_scatter!(sh, [1.0, 10.0], [1.0, 2.0]; row = 1, col = 1, xscale = "log")
	plot_scatter!(sh, [1e-3, 1e3], [1.0, 2.0]; row = 2, col = 1)
	xticks!(sh; subs = (1, 2, 5), row = 1, col = 1)
	want = vcat([m * exp10(k) for k in -3:2 for m in (1, 2, 5)], 1e3)
	for k in (:xaxis, :xaxis2)
		ticks = _a_ax(sh, k, :tickvals)
		@test length(ticks) == length(want) && all(isapprox.(ticks, want; rtol = 1e-12))
	end
	# A fixed range on the group's root bounds them.
	xrange!(sh, (1e-2, 1e2); row = 2, col = 1)
	xticks!(sh; subs = (1, 5), row = 1, col = 1)
	ticks = _a_ax(sh, :xaxis, :tickvals)
	want = [0.01, 0.05, 0.1, 0.5, 1.0, 5.0, 10.0, 50.0, 100.0]
	@test length(ticks) == length(want) && all(isapprox.(ticks, want; rtol = 1e-12))
	# The minor tick values of explicit major ticks span the group's range too.
	sm = subplots(2, 1; sync = false, shared_xaxes = true)
	plot_scatter!(sm, [1.0, 10.0], [1.0, 2.0]; row = 1, col = 1, xscale = "log")
	plot_scatter!(sm, [1e-3, 1e3], [1.0, 2.0]; row = 2, col = 1)
	xticks!(sm, [1e-2, 1, 1e2]; minor = true, row = 1, col = 1)
	minor = _a_ax(sm, :xaxis, :minor, :tickvals)
	@test minor[1] ≈ 1e-3 && minor[end] ≈ 1e3
end

@testset "tick offset (×10^k)" begin
	notes(p) = [_a_sd(a) for a in get(_a_layout(p), :annotations, Any[]) if startswith(string(_a_get(a, :name)), "plotlysupply:offset:")]
	f = plot_scatter(collect(1.0:10.0), 1e-6 .* collect(1.0:10.0))
	@test yticks!(f; offset = :auto) === nothing
	vals, txt = _a_ax(f, :yaxis, :tickvals), _a_ax(f, :yaxis, :ticktext)
	@test txt[findfirst(==(2.0e-6), vals)] == "0.2" && txt[findfirst(==(1.0e-5), vals)] == "1" && "−0.2" in txt
	@test only(notes(f))[:text] == _A._label("\$\\times 10^{-5}\$")
	xticks!(f, [0, 5, 10]; offset = 1)
	@test _a_ax(f, :xaxis, :ticktext) == ["0", "0.5", "1"] && length(notes(f)) == 2
	xticks!(f, [0, 10])                                     # new values drop the factor
	@test length(notes(f)) == 1 && _a_ax(f, :xaxis, :ticktext) === nothing
	yticks!(f; offset = :none)
	@test isempty(notes(f)) && _a_ax(f, :yaxis, :tickvals) === nothing
	g = plot_scatter(collect(1.0:10.0), collect(1.0:10.0))
	yticks!(g; offset = :auto)                              # no large/small magnitude: nothing
	@test isempty(notes(g))
	# A narrow range far from zero gets distinct labels.
	n = plot_scatter(1:9, collect(1e6 .+ (1:9) ./ 10))
	yticks!(n; offset = :auto)
	tv, tt = _a_ax(n, :yaxis, :tickvals), _a_ax(n, :yaxis, :ticktext)
	@test tt[[i for i in eachindex(tv) if 1e6 + 0.1 <= tv[i] <= 1e6 + 0.9]] == ["1.0000002", "1.0000004", "1.0000006", "1.0000008"]
	# On a shared group the factor sits once, at the labelled axis.
	sf = subplots(1, 2; shared_yaxes = true, sync = false)
	foreach(c -> plot_scatter!(sf, 1:3, [1e5, 1e6, 2e6]; row = 1, col = c), 1:2)
	yticks!(sf; offset = :auto, row = 1, col = 2); yticks!(sf; offset = :auto, row = 1, col = 1)
	@test only(notes(sf))[:xref] == "x domain"
	lg = plot_scatter([1.0, 10.0], [1.0, 2.0]; xscale = "log")
	@test _a_rejects(() -> xticks!(lg; offset = 2), lg, "xticks!: `offset` scales the labels of a linear axis")
	for (call, needle) in ((() -> yticks!(f, [1e-6], ["a"]; offset = -6), "cannot be combined with `labels`"),
			(() -> yticks!(f; offset = 1.5), "`offset` must be :auto, :none, an integer exponent"),
			(() -> yticks!(f; offset = -6, format = ".2f"), "`format` and `exponentformat`"))
		@test _a_rejects(call, f, needle)
	end
	@test occursin("too narrow", _a_msg(() -> yticks!(plot_scatter(1:9, collect(1e15 .+ (1:9))); offset = :auto)))
end

@testset "axis_equal!, axis_off!" begin
	sf = _a_grid(2, 2)
	xrange!(sf, (-3, 3); row = 2, col = 1)
	@test axis_equal!(sf; row = 2, col = 1, ratio = 2) === sf
	@test (_a_ax(sf, :yaxis3, :scaleanchor), _a_ax(sf, :yaxis3, :scaleratio), _a_ax(sf, :yaxis3, :constrain)) == ("x3", 2.0, "domain")
	@test _a_ax(sf, :xaxis3, :range) == [-3, 3] && _a_ax(sf, :yaxis, :scaleanchor) === nothing
	fig = plot_scatter([0.0, 1.0], [0.0, 1.0])
	@test axis_equal!(fig) === nothing && _a_ax(fig, :yaxis, :scaleanchor) == "x"
	@test _a_rejects(() -> axis_equal!(fig; ratio = 0), fig, "axis_equal!: `ratio` must be finite and positive")
	sc = subplots(1, 2; sync = false, specs = [Spec(kind = "scene") Spec(kind = "polar")])
	axis_equal!(sc; row = 1, col = 1)
	@test _a_ax(sc, :scene, :aspectmode) == "data"
	# A shared y axis: the cell's x axis carries the constraint (plotly ignores
	# scaleanchor on a matched axis); both shared is refused.
	shy = subplots(1, 2; shared_yaxes = true, sync = false)
	foreach(c -> plot_scatter!(shy, cos.(0:0.1:6), sin.(0:0.1:6); row = 1, col = c), 1:2)
	axis_equal!(shy; row = 1, col = 2, ratio = 2)
	@test _a_ax(shy, :xaxis2, :scaleanchor) == "y2" && _a_ax(shy, :xaxis2, :scaleratio) ≈ 0.5
	both = subplots(2, 2; shared_xaxes = true, shared_yaxes = true, sync = false)
	plot_scatter!(both, 1:3, 1:3; row = 1, col = 2)
	@test _a_rejects(() -> axis_equal!(both; row = 1, col = 2), both, "both axes of this cell are shared")

	plot_scatter!(fig, [0.0, 1.0], [1.0, 2.0]; secondary_y = true)
	@test axis_off!(fig) === nothing
	@test all(k -> _a_ax(fig, k, :visible) === false, (:xaxis, :yaxis, :yaxis2))
	cells = _a_grid(1, 2)
	axis_off!(cells; row = 1, col = 2)
	@test _a_ax(cells, :xaxis2, :visible) === false && _a_ax(cells, :xaxis, :visible) === nothing
	axis_off!(sc; row = 1, col = 1)
	@test all(a -> _a_ax(sc, :scene, a, :visible) === false && _a_ax(sc, :scene, a, :showbackground) === false, (:xaxis, :yaxis, :zaxis))
	@test _a_rejects(() -> axis_off!(sc; row = 1, col = 2), sc, "axis_off!: applies to Cartesian (xy) and 3-D scene cells")
end

@testset "spines!" begin
	spine_shapes(p) = [_a_sd(s) for s in get(_a_layout(p), :shapes, Any[]) if startswith(string(_a_get(s, :name)), "plotlysupply:spine:")]
	fig = plot_scatter([0.0, 1.0], [0.0, 1.0])
	@test spines!(fig; style = :open) === nothing
	@test all(k -> _a_ax(fig, k, :mirror) === false && _a_ax(fig, k, :showline) === true, (:xaxis, :yaxis))
	spines!(fig; style = :none)
	@test _a_ax(fig, :xaxis, :showline) === false
	spines!(fig; color = :red, linewidth = 2)               # back to the box
	@test _a_ax(fig, :yaxis, :mirror) === true && _a_ax(fig, :yaxis, :linecolor) == "#FF0000" && _a_ax(fig, :yaxis, :linewidth) == 2
	spines!(fig; ticks = :mirror)
	@test _a_ax(fig, :xaxis, :mirror) == "ticks"
	spines!(fig; ticks = :primary)
	@test _a_ax(fig, :xaxis, :mirror) === true
	# One side off: the opposite line is drawn as a shape in the given style.
	spines!(fig; left = false, color = "#336699", linewidth = 1.5)
	right = only(spine_shapes(fig))
	@test _a_ax(fig, :yaxis, :showline) === false
	@test (right[:xref], right[:x0], right[:x1], right[:y0], right[:y1]) == ("x domain", 1, 1, 0, 1)
	@test _a_get(right, :line, :color) == "#336699" && _a_get(right, :line, :width) == 1.5
	spines!(fig; left = false)                              # replaced, not added
	@test length(spine_shapes(fig)) == 1
	spines!(fig; style = :none, top = true, right = true)
	@test sort([(s[:x0], s[:y0], s[:x1], s[:y1]) for s in spine_shapes(fig)]) == [(0, 1, 1, 1), (1, 0, 1, 1)]
	spines!(fig)
	@test isempty(spine_shapes(fig))
	# An open frame never floats mirrored ticks.
	spines!(fig; style = :open, ticks = :mirror)
	@test _a_ax(fig, :xaxis, :mirror) === false
	xticks!(fig; minor = true); spines!(fig; ticks = :none)
	@test _a_ax(fig, :xaxis, :ticks) == "" && _a_ax(fig, :xaxis, :minor, :ticks) == ""
	# Bounds per side in data units.
	b = plot_scatter(collect(1.0:10.0), collect(range(0, 1; length = 10)))
	spines!(b; style = :open, bottom = (2, 9), left = (0, 1))
	bottom = only(s for s in spine_shapes(b) if s[:yref] == "y domain")
	@test (bottom[:xref], bottom[:x0], bottom[:x1]) == ("x", 2.0, 9.0)
	fd = plot_scatter([_A.Dates.Date(2020, 1, 1), _A.Dates.Date(2020, 6, 1)], [1.0, 2.0])
	spines!(fd; style = :open, bottom = (_A.Dates.Date(2020, 2, 1), _A.Dates.Date(2020, 5, 1)))
	@test (only(spine_shapes(fd))[:x0], only(spine_shapes(fd))[:x1]) == ("2020-02-01", "2020-05-01")
	# The spine shape takes the template ink when no colour is set.
	dark = plot_scatter([0.0, 1.0], [0.0, 1.0])
	set_template!(dark, "plotly_dark")
	relayout!(dark; yaxis_linecolor = nothing)
	spines!(dark; left = false)
	@test _a_get(only(spine_shapes(dark)), :line, :color) == _A_DARK_INK
	# All cells, or one cell.
	sf = _a_grid(2, 2)
	subplot!(sf, 1, 2)
	@test spines!(sf; style = :open, cells = :all) === sf
	@test all(k -> _a_ax(sf, k, :mirror) === false, (:xaxis, :xaxis4, :yaxis, :yaxis4))
	@test (sf.current_row, sf.current_col) == (1, 2)
	spines!(sf; style = :none, row = 2, col = 2)
	@test _a_ax(sf, :xaxis4, :showline) === false && _a_ax(sf, :xaxis, :showline) === true
	for (kw, needle) in (((style = :half,), "spines!: `style` must be :box, :open or :none"),
			((linewidth = -1,), "`linewidth` must be a finite number >= 0"), ((color = "notacolor",), "spines!"),
			((ticks = :all,), "`ticks` must be :mirror, :primary, :none or `nothing`"),
			((left = (1, 1),), "spines!: `left` bounds must differ"), ((bottom = (1, Inf),), "spines!: `bottom`"))
		@test _a_rejects(() -> spines!(b; kw...), b, needle)
	end
	@test _a_rejects(() -> spines!(sf; cells = :all, row = 1, col = 1), sf, "do not combine it")
	flog = plot_scatter([1.0, 10, 100], [1.0, 2, 3]; xscale = "log")
	@test _a_rejects(() -> spines!(flog; bottom = (0, 10)), flog, "its bounds are data values and must be positive")
	@test _a_rejects(() -> spines!(fd; bottom = (1, 2)), fd, "is drawn along date axis :xaxis; give dates")
end

@testset "grid!" begin
	fig = plot_scatter([0.0, 1.0], [0.0, 1.0])
	@test grid!(fig; axis = :y, alpha = 0.2) === nothing
	@test _a_ax(fig, :xaxis, :showgrid) === false && _a_ax(fig, :yaxis, :showgrid) === true
	@test _a_ax(fig, :yaxis, :gridcolor) == "rgba(0,0,0,0.2)"
	grid!(fig; color = "red", alpha = 0.5, width = 2, dash = "--")
	@test all(k -> (_a_ax(fig, k, :gridcolor), _a_ax(fig, k, :gridwidth), _a_ax(fig, k, :griddash)) == ("rgba(255,0,0,0.5)", 2, "dash"), (:xaxis, :yaxis))
	grid!(fig; dash = "4px,2px")
	@test _a_ax(fig, :xaxis, :griddash) == "4px,2px"
	grid!(fig; axis = :none)
	@test _a_ax(fig, :xaxis, :showgrid) === false && _a_ax(fig, :yaxis, :showgrid) === false
	# Major and minor grids are set and styled separately.
	g = plot_scatter([1e-2, 1e2], [1.0, 2.0]; xscale = "log")
	grid!(g; which = :major, alpha = 0.5)
	grid!(g; which = :minor, alpha = 0.1, dash = ":")
	@test _a_ax(g, :xaxis, :gridcolor) == "rgba(0,0,0,0.5)" && _a_ax(g, :xaxis, :griddash) === nothing
	@test (_a_ax(g, :xaxis, :minor, :showgrid), _a_ax(g, :xaxis, :minor, :gridcolor), _a_ax(g, :xaxis, :minor, :griddash)) == (true, "rgba(0,0,0,0.1)", "dot")
	grid!(g; which = :major, width = 2)
	@test _a_ax(g, :xaxis, :gridwidth) == 2 && _a_ax(g, :xaxis, :minor, :gridwidth) === nothing
	# Explicit log majors: minor grid lines at the mantissas.
	xticks!(g, [1e-2, 1, 1e2]); grid!(g; which = :both)
	@test _a_ax(g, :xaxis, :minor, :tickvals)[1:2] ≈ [0.02, 0.03]
	sf = _a_grid(1, 2)
	grid!(sf; axis = :x, cells = :all)
	@test all(k -> _a_ax(sf, k, :showgrid) === true, (:xaxis, :xaxis2)) && all(k -> _a_ax(sf, k, :showgrid) === false, (:yaxis, :yaxis2))
	for (kw, needle) in (((axis = :z,), "grid!: `axis` must be"), ((which = :all,), "`which` must be"),
			((dash = "wiggly",), "`dash` must be one of"), ((alpha = 2,), "`alpha` must be a number in [0, 1]"),
			((axis = :none, color = "red"), "`axis = :none` hides them all"), ((foo = 1,), "grid!: unsupported keyword argument(s)"))
		@test _a_rejects(() -> grid!(fig; kw...), fig, needle)
	end
end

@testset "minor grid lines keep the decade labels of a paper style" begin
	# Grid lines are no tick setting: data reaching two decade ticks after
	# grid!(...; which = :minor) get the decade labels as without it.
	for gridded in (false, true)
		f = with_style(() -> plot_scatter([2.0, 9.0], [1.0, 2.0]; xscale = "log"), :publication)
		gridded && grid!(f; axis = :x, which = :minor)
		plot_scatter!(f, [1e3], [3.0])
		@test _a_ax(f, :xaxis, :dtick) == 1 && _a_ax(f, :xaxis, :minor, :dtick) == "D1"
		@test _a_ax(f, :xaxis, :minor, :showgrid) === (gridded ? true : nothing)
		@test _A._finalize_figure!(f) === false
		# Back under two decade ticks: plotly's labels, the grid lines stay.
		xrange!(f, (2, 9))
		@test _a_ax(f, :xaxis, :dtick) === nothing && _a_ax(f, :xaxis, :minor, :tickmode) === nothing
		@test _a_ax(f, :xaxis, :minor, :showgrid) === (gridded ? true : nothing)
	end
end

@testset "secondary_xaxis!" begin
	fitted = plot_heatmap(1.0:5, 1.0:4, [x + y for x in 1.0:5, y in 1.0:4]; equalar = true)
	secondary_xaxis!(fitted, x -> 2x, x -> x / 2)
	@test _a_ax(fitted, :xaxis2, :constraintoward) == "right"
	@test _A._finalize_figure!(fitted) === false
	c = 299792.458
	λ = collect(400.0:5:700.0)
	fig = plot_scatter(λ, exp.(-((λ .- 550) ./ 60) .^ 2))
	ticks = [450.0, 500.0, 600.0, 700.0]
	@test secondary_xaxis!(fig, l -> c / l, ν -> c / ν; ticks = ticks, title = "frequency (THz)") === nothing
	ax2 = _a_sd(_a_layout(fig)[:xaxis2])
	@test (ax2[:overlaying], ax2[:matches], ax2[:side], ax2[:tickmode]) == ("x", "x", "top", "array")
	@test ax2[:tickvals] ≈ c ./ ticks && ax2[:ticktext] == ["450", "500", "600", "700"]
	@test _a_ax(fig, :xaxis2, :title, :text) == "frequency (THz)"
	@test _a_ax(fig, :xaxis, :range) == [400.0, 700.0]       # the primary range is frozen
	# Idempotent; automatic ticks are round values of f.
	ntraces = length(fig.data)
	secondary_xaxis!(fig, l -> c / l, ν -> c / ν)
	@test length(fig.data) == ntraces && !haskey(_a_layout(fig), :xaxis3)
	@test _a_ax(fig, :xaxis2, :ticktext) == ["450", "500", "550", "600", "650", "700"]
	# A log primary: decade labels; power labels for tiny/huge values.
	lg = plot_scatter([1.0, 10.0, 100.0, 1000.0], [1.0, 2.0, 3.0, 4.0]; xscale = "log")
	secondary_xaxis!(lg, x -> 1 / x, y -> 1 / y)
	@test _a_ax(lg, :xaxis2, :type) == "log" && _a_ax(lg, :xaxis2, :ticktext)[[1, end]] == ["10<sup>−3</sup>", "1"]
	ev = plot_scatter([1.0, 2.0], [1.0, 2.0])
	secondary_xaxis!(ev, e -> 1.2398e-6 / e, m -> 1.2398e-6 / m)
	@test _a_ax(ev, :xaxis2, :ticktext) == ["8×10<sup>−7</sup>", "10<sup>−6</sup>", "1.2×10<sup>−6</sup>"]
	# The figure title clears the new top axis; the axis copies the primary style.
	t = plot_scatter(λ, λ; title = "spectrum")
	relayout!(t; xaxis_tickfont = attr(size = 16), xaxis_linecolor = "#123456")
	secondary_xaxis!(t, l -> c / l, ν -> c / ν; title = "THz")
	@test _a_ax(t, :xaxis2, :tickfont, :size) == 16 && _a_ax(t, :xaxis2, :linecolor) == "#123456"
	plain = plot_scatter(λ, λ; title = "spectrum")
	_A._finalize_figure!(t; size = (700, 500)); _A._finalize_figure!(plain; size = (700, 500))
	@test _a_ax(t, :margin, :t) > _a_ax(plain, :margin, :t)
	# A cell other than (1, 1).
	sf = _a_grid(1, 2)
	@test secondary_xaxis!(sf, x -> 2x, y -> y / 2; ticks = [2, 4, 6], row = 1, col = 2) === sf
	sec = only(k for k in keys(_a_layout(sf)) if _a_ax(sf, k, :overlaying) == "x2")
	@test _a_ax(sf, sec, :tickvals) ≈ [1.0, 2.0, 3.0] && (sf.current_row, sf.current_col) == (1, 2)
	for (call, needle) in ((() -> secondary_xaxis!(fig, l -> (l - 550)^2, identity), "`f` must be strictly monotone"),
			(() -> secondary_xaxis!(fig, l -> c / l, ν -> ν), "`finv` does not invert `f`"),
			(() -> secondary_xaxis!(fig, l -> c / l, ν -> c / ν; side = :left), "`side` must be :top or :bottom"),
			(() -> secondary_xaxis!(fig, l -> c / l, ν -> c / ν; ticklabels = ["a"]), "`ticklabels` need explicit `ticks`"),
			(() -> secondary_xaxis!(fig, l -> c / l, ν -> c / ν; ticks = [NaN]), "a tick value must be a finite real number"),
			(() -> secondary_xaxis!(fig, identity, identity; foo = 1), "secondary_xaxis!: unsupported keyword argument(s)"))
		@test _a_rejects(call, fig, needle)
	end
	@test occursin("the x range of this cell is unknown",
		_a_msg(() -> secondary_xaxis!(Plot(GenericTrace[], Layout(xaxis = attr(type = "linear"))), x -> 2x, y -> y / 2)))
end

@testset "inset! / remove_inset!" begin
	sf = _a_grid(2, 2)
	host = (x = _a_ax(sf, :xaxis3, :domain), y = _a_ax(sf, :yaxis3, :domain))
	k = inset!(sf, (0.5, 0.5, 0.4, 0.4); row = 2, col = 1)
	@test k == 1 && length(sf.insets) == 1
	rec = sf.insets[k]
	@test (rec.row, rec.col, rec.xkey, rec.ykey) == (2, 1, :xaxis5, :yaxis5)
	@test collect(rec.xdomain) ≈ [host.x[1] + 0.5 * (host.x[2] - host.x[1]), host.x[1] + 0.9 * (host.x[2] - host.x[1])]
	@test _a_ax(sf, :xaxis5, :anchor) == "y5" && _a_ax(sf, :xaxis5, :domain) ≈ collect(rec.xdomain)
	# Every helper takes `inset = k` and touches only the inset's axes.
	others = Dict(kk => _A_PB.JSON.json(v) for (kk, v) in _a_layout(sf) if !(kk in (:xaxis5, :yaxis5, :meta)))
	xlabel!(sf, "zoom x"; inset = k); xrange!(sf, (1.5, 2.0); inset = k)
	yticks!(sf, [2, 3, 4]; inset = k); grid!(sf; axis = :y, inset = k)
	spines!(sf; color = "gray", inset = k); axis_equal!(sf; inset = k)
	@test all(_A_PB.JSON.json(_a_layout(sf)[kk]) == v for (kk, v) in others)
	@test _a_ax(sf, :xaxis5, :title, :text) == "zoom x" && _a_ax(sf, :xaxis5, :range) == [1.5, 2.0]
	@test _a_ax(sf, :yaxis5, :scaleanchor) == "x5" && _a_ax(sf, :xaxis5, :linecolor) == "#808080"
	plot_scatter!(sf, [1.5, 2.0], [2.0, 4.0]; inset = k)
	@test (sf.plot.data[end][:xaxis], sf.plot.data[end][:yaxis]) == ("x5", "y5")
	# Later cell plotting keeps the inset.
	plot_scatter!(sf, 1:3, 1:3; row = 2, col = 1)
	@test (sf.plot.data[end][:xaxis], sf.plot.data[end][:yaxis]) == ("x3", "y3") && _a_ax(sf, :xaxis5, :range) == [1.5, 2.0]
	# Paper / data coordinates, sharing a log host axis, beside the axes.
	lgsf = subplots(1, 1; sync = false)
	plot_scatter!(lgsf, [1.0, 10.0, 100.0], [1.0, 2.0, 3.0]; yscale = "log")
	k2 = inset!(lgsf, [0.1, 0.6, 0.3, 0.3]; coords = :paper, sharey = true)
	r2 = lgsf.insets[k2]
	@test collect(r2.xdomain) ≈ [0.1, 0.4] && _a_ax(lgsf, r2.ykey, :matches) == "y" && _a_ax(lgsf, r2.ykey, :type) == "log"
	dsf = subplots(1, 1; sync = false)
	plot_scatter!(dsf, [1.0, 2.0], [1.0, 2.0]); xrange!(dsf, (0, 4)); yrange!(dsf, (4, 0))
	kd = inset!(dsf, (1.0, 1.0, 2.0, 2.0); coords = :data)
	@test collect(dsf.insets[kd].xdomain) ≈ [0.25, 0.75] && collect(dsf.insets[kd].ydomain) ≈ [0.25, 0.75]
	side = subplots(1, 2; sync = false, horizontal_spacing = 0.3)
	foreach(c -> plot_scatter!(side, 1:3, 1:3; row = 1, col = c), 1:2)
	ks = inset!(side, (1.05, 0.0, 0.25, 1.0); row = 1, col = 1)
	@test _a_ax(side, :xaxis, :domain)[2] < side.insets[ks].xdomain[1] < side.insets[ks].xdomain[2] < 1
	# Over a heatmap: an opaque background and haloed labels; template ink.
	hm = subplots(1, 1; sync = false)
	plot_heatmap!(hm, collect(0.0:9), collect(0.0:4), rand(10, 5))
	set_template!(hm, "plotly_dark")
	kb = inset!(hm, (0.5, 0.5, 0.4, 0.4); background = "#fff8e7")
	rb = hm.insets[kb]
	@test any(s -> _a_get(s, :fillcolor) == "#fff8e7" && _a_get(s, :xref) == "$(rb.xref) domain", _a_layout(hm)[:shapes])
	@test _a_ax(hm, rb.xkey, :tickfont, :shadow) == "auto" && _a_ax(hm, rb.xkey, :linecolor) == _A_DARK_INK
	@test _a_ax(hm, rb.xkey, :tickfont, :size) == 10.0      # one step under the host's 12 px
	k7 = inset!(hm, (0.05, 0.6, 0.3, 0.3); fontsize = 7)
	@test _a_ax(hm, hm.insets[k7].xkey, :tickfont, :size) == 7.0
	# Validation; a failed call registers nothing.
	n = length(sf.insets)
	for (call, needle) in ((() -> inset!(sf, (0.5, 0.5, 2.0, 0.4)), "outside the figure"),
			(() -> inset!(sf, (0.1, 0.1, 0.0, 0.2)), "width and height must be positive"),
			(() -> inset!(sf, (0.1, 0.1, 0.2)), "`bounds` must be (x0, y0, width, height)"),
			(() -> inset!(sf, (0.1, 0.1, 0.2, 0.2); coords = :figure), "`coords` must be :axes"),
			(() -> inset!(sf, (0.1, 0.1, 0.2, 0.2); show = true), "inset!: figure helpers have no `show` keyword"),
			(() -> inset!(sf, (0.1, 0.1, 0.3, 0.3); background = 3), "`background` must be a colour"),
			(() -> xlabel!(sf, "x"; inset = 9), "unknown inset id 9"),
			(() -> xlabel!(sf, "x"; inset = k, row = 1, col = 1), "inset 1 belongs to cell (2, 1)"))
		@test _a_rejects(call, sf, needle)
	end
	@test length(sf.insets) == n
	@test occursin("`coords = :data` needs a fixed numeric x range", _a_msg(() -> inset!(_a_grid(1, 1), (1.0, 1.0, 0.5, 0.5); coords = :data)))
	@test occursin("inset!: only a SubplotFigure has insets", _a_msg(() -> inset!(plot_scatter([1.0], [1.0]), (0.1, 0.1, 0.2, 0.2))))
	@test occursin("an inset applies to Cartesian (xy) cells",
		_a_msg(() -> inset!(subplots(1, 1; sync = false, specs = fill(Spec(kind = "scene"), 1, 1)), (0.1, 0.1, 0.2, 0.2))))
	# remove_inset!: its axes (and a secondary axis over it), traces and background go.
	plot_scatter!(hm, [1.0, 2.0], [1.0, 2.0]; inset = kb)
	secondary_xaxis!(hm, v -> 2v, v -> v / 2; inset = kb)
	ntr = length(hm.plot.data)
	on_inset = count(t -> get(t.fields, :yaxis, "y") == rb.yref, hm.plot.data)
	@test on_inset == 2                                      # the scatter and the secondary axis's
	@test remove_inset!(hm, kb) === hm
	@test length(hm.insets) == 1 && !haskey(_a_layout(hm), rb.xkey) && !haskey(_a_layout(hm), rb.ykey)
	@test length(hm.plot.data) == ntr - on_inset
	@test !any(s -> _a_get(s, :fillcolor) == "#fff8e7", get(_a_layout(hm), :shapes, Any[]))
	@test _a_rejects(() -> remove_inset!(hm, 9), hm, "remove_inset!: unknown inset id 9")
	@test _a_rejects(() -> remove_inset!(hm, 1; row = 1, col = 1), hm, "remove_inset!: unsupported keyword(s) `row`, `col`")
	@test occursin("this figure has no insets", _a_msg(() -> remove_inset!(subplots(1, 1; sync = false), 1)))
	@test inset!(hm, (0.5, 0.5, 0.4, 0.4)) == 2              # re-creation
end

@testset "templates" begin
	fig = plot_scatter(1:4, [[1, 2, 3, 4], [4, 3, 2, 1]]; legend = ["a", "b"])
	@test _a_ax(fig, :xaxis, :linecolor) == "#000000"
	@test (_a_ax(fig, :legend, :bgcolor), _a_ax(fig, :legend, :bordercolor)) == Tuple(_A_LIGHT_LEGEND)
	# A dark template re-inks the frame and the legend box, nothing else.
	@test set_template!(fig, "plotly_dark") === nothing
	@test fig.layout.fields[:template] == _A._resolve_template(:plotly_dark)
	@test all(k -> _a_ax(fig, k, :linecolor) == _a_ax(fig, k, :tickcolor) == _A_DARK_INK, (:xaxis, :yaxis))
	@test _a_ax(fig, :xaxis, :showline) === true && _a_ax(fig, :xaxis, :mirror) === true
	@test (_a_ax(fig, :legend, :bgcolor), _a_ax(fig, :legend, :bordercolor)) == Tuple(_A_DARK_LEGEND)
	set_template!(fig, " plotly_white ")                    # names are trimmed
	@test _a_ax(fig, :xaxis, :linecolor) == "#000000" && _a_ax(fig, :legend, :bgcolor) == _A_LIGHT_LEGEND.bgcolor
	# Colours the user chose survive template changes.
	user = plot_scatter(1:3, 1:3; legend = "u")
	relayout!(user, xaxis = attr(linecolor = "red"), legend_bgcolor = "yellow")
	set_template!(user, "plotly_dark")
	@test _a_ax(user, :xaxis, :linecolor) == "red" && _a_ax(user, :yaxis, :linecolor) == _A_DARK_INK
	@test _a_ax(user, :legend, :bgcolor) == "yellow"
	relayout!(user, colorway = ["red", "blue"]); set_template!(user, :plotly_white)
	@test user.layout.fields[:colorway] == ["red", "blue"]
	# A compound name and a Template object.
	compound = plot_scatter(1:3, 1:3)
	set_template!(compound, " plotly_dark + xgridoff ")
	@test _a_ax(compound, :xaxis, :linecolor) == _A_DARK_INK
	set_template!(compound, _A_PB.templates[:plotly_white])
	@test _a_ax(compound, :xaxis, :linecolor) == "#000000"
	# SubplotFigure: every axis, every per-cell legend and the stored legend colours.
	sf = subplots(1, 2; sync = false)
	plot_scatter!(sf, 1:3, 1:3; legend = "a", row = 1, col = 1)
	plot_scatter!(sf, 1:3, 3:-1:1; legend = "b", row = 1, col = 2)
	subplot_legends!(sf)
	relayout!(sf; legend2_bordercolor = "#00FF00")
	@test set_template!(sf, :plotly_dark) === sf
	@test all(k -> _a_ax(sf, k, :linecolor) == _A_DARK_INK, (:xaxis, :yaxis, :xaxis2, :yaxis2))
	@test _a_ax(sf, :legend2, :bgcolor) == _A_DARK_LEGEND.bgcolor && _a_ax(sf, :legend2, :bordercolor) == "#00FF00"
	@test (sf.legend_bgcolor, sf.legend_bordercolor) == Tuple(_A_DARK_LEGEND)
	@test set_template!(sf) === sf && _a_ax(sf, :xaxis2, :linecolor) == "#000000"
	@test _a_rejects(() -> set_template!(sf, 3), sf, "set_template!")
	@test _a_rejects(() -> set_template!(sf, :plotly_white; show = false), sf, "show")
	@test _a_rejects(() -> set_template!(sf; row = 1, col = 1), sf, "set_template!")
	@test occursin("set_template!", _a_msg(() -> set_template!(fig, nothing)))
	@test_logs (:warn, r"^set_template!: unrecognized template \"nope\"") set_template!(fig, "nope")
	@test fig.layout.fields[:template] == _A._resolve_template(:plotly_white)
	# The default template: new figures, set_template! without a name, Template objects.
	original = get_default_template()
	try
		@test set_default_template!(" seaborn ") === :seaborn && get_default_template() === :seaborn
		set_default_template!(:plotly_dark)
		for g in (plot_scatter(1:3, [[1, 2, 3], [3, 2, 1]]; legend = ["a", "b"]), plot_area(1:5, [1, 3, 2, 5, 4]))
			@test _a_ax(g, :xaxis, :linecolor) == _A_DARK_INK && _a_ax(g, :yaxis, :tickcolor) == _A_DARK_INK
		end
		@test _a_ax(plot_pie([1, 2]; labels = ["p", "q"]), :legend, :bgcolor) == _A_DARK_LEGEND.bgcolor
		f = plot_scatter(1:3, 1:3); set_template!(f, "seaborn"); set_template!(f)
		@test f.layout.fields[:template] == _A._resolve_template(:plotly_dark)
		custom = _A_PB.Template(layout = _A_PB.Layout(paper_bgcolor = "rgb(5,5,40)", font = attr(color = "#eeeeee")))
		@test set_default_template!(custom) === custom && get_default_template() === custom
		c = plot_scatter(1:3, 1:3; legend = "c")
		@test _a_ax(c, :xaxis, :linecolor) == "#eeeeee" && _a_ax(c, :legend, :bgcolor) == "rgba(5,5,40,0.72)"
		@test occursin("set_default_template!", _a_msg(() -> set_default_template!(3.5)))
		@test get_default_template() === custom
		@test (@test_logs (:warn, r"^set_default_template!: unrecognized") set_default_template!(:nope)) === :plotly_white
	finally
		_A._DEFAULT_TEMPLATE[] = original
	end
end

@testset "PlotStyle construction and validation" begin
	s = PlotStyle()
	@test (s.template, s.font_family, s.fontsize, s.ticks, s.spines, s.grid, s.cycle, s.log_ticks) ==
		(nothing, "", 0.0, "outside", :box, true, :none, :auto)
	@test PlotStyle(; template = " plotly_dark + xgridoff ").template === Symbol("plotly_dark+xgridoff")
	@test PlotStyle(; ticks = :none).ticks == "" && PlotStyle(; spines = "open").spines === :open
	@test PlotStyle(; colorway = :okabe_ito).colorway == _A_OKABE_ITO
	@test PlotStyle(; colorway = [_A_PB.Colors.RGB(1, 0, 0), "blue", "0.5"]).colorway == ["#FF0000", "blue", "#808080"]
	@test PlotStyle(; font_color = "0.35").font_color == "#595959"
	@test PlotStyle(; margin = 12).margin == Dict(:l => 12.0, :r => 12.0, :t => 12.0, :b => 12.0)
	@test PlotStyle(; margin = (l = 5, t = 7)).margin == Dict(:l => 5.0, :t => 7.0)
	@test PlotStyle(; log_ticks = "decades").log_ticks === :decades
	@test PlotStyle(; mathsize = "\\Large").mathsize == "\\Large"
	@test PlotStyle(; width = 336, aspect = 0.6).width === 336.0
	for (kw, needle) in (((fontsize = -1,), "fontsize"), ((fontsize = "9",), "`fontsize` must be a real number"),
			((tick_fontsize = NaN,), "tick_fontsize"), ((linewidth = -0.1,), "linewidth"), ((ticks = :sideways,), "ticks"),
			((spines = :left,), "spines"), ((cycle = :rainbow,), "cycle"), ((mathsize = "\\big",), "mathsize"),
			((template = :no_such_template,), "template"), ((template = "plotly_white+",), "template"),
			((font_color = "notacolor",), "font_color"), ((font_color = "1.5",), "grey level"),
			((font_family = :Arial,), "`font_family` must be a string"), ((colorway = String[],), "colorway"),
			((margin = -1,), "margin"), ((margin = (l = 1, q = 2),), "margin"), ((width = 5,), "`width`"),
			((aspect = 101,), "`aspect`"), ((width = 10, aspect = 0.5), "height of 5.0 px"),
			((mirror_ticks = 1,), "mirror_ticks"), ((log_ticks = :minor,), "log_ticks"),
			((title_gap = -1,), "title_gap"), ((font_size = 9,), "unknown keyword(s) `font_size`"),
			((font_color = _A_PB.Colors.RGB(NaN, 0, 0),), "`font_color`: invalid colour"),
			((colorway = ["red", _A_PB.Colors.RGBA(1, 0, 0, NaN)],), "`colorway[2]`: invalid colour"))
		msg = _a_msg(() -> PlotStyle(; kw...))
		@test startswith(msg, "PlotStyle") && occursin(needle, msg)
	end
	# Colorants are written as every colour keyword writes them (a NaN
	# channel was black, or "rgba(255,0,0,NaN)" in a colorway).
	for c in (_A_PB.Colors.RGB(1, 0, 0), _A_PB.Colors.RGBA(0, 0, 1, 0.5), _A_PB.Colors.RGBA(1, 0, 0, 0.99999),
			_A_PB.Colors.Gray(0.5), _A_PB.Colors.RGBA(0, 0, 0, 0))
		@test PlotStyle(; font_color = c).font_color == PlotStyle(; colorway = [c]).colorway[1] == _A._color_hex(c)
	end
	# Field assignment is validated; a failed one leaves the value.
	s.fontsize = 12
	@test s.fontsize === 12.0
	@test_throws ArgumentError (s.fontsize = -1)
	@test_throws ArgumentError (s.bogus = 1)
	@test s.fontsize === 12.0
	w = PlotStyle(; width = 20)
	@test_throws ArgumentError (w.aspect = 0.4)
	@test w.aspect == 0
	# copy / == / hash / show.
	c = copy(s)
	@test c == s && hash(c) == hash(s) && c !== s
	c.fontsize = 13
	@test c != s
	shown = sprint(show, MIME"text/plain"(), PlotStyle(; fontsize = 12, log_ticks = :decades))
	@test occursin("PlotStyle:", shown) && occursin("fontsize = 12.0", shown) && occursin("log_ticks = :decades", shown)
end

@testset "style registry: set_default_style!, with_style, register_style!" begin
	pub = with_style(get_default_style, :publication)
	@test (pub.template, pub.font_family, pub.colorway, pub.legend_frame) ==
		(:plotly_white, "Times New Roman, Times, Liberation Serif, serif", _A_OKABE_ITO, false)
	@test get_default_style() == PlotStyle()
	try
		returned = set_default_style!(:publication)
		@test returned == pub
		returned.fontsize = 30                          # a copy, not the registered style
		get_default_style().fontsize = 31
		@test get_default_style() == pub
		@test set_default_style!(; tick_fontsize = 11).tick_fontsize == 11.0
		@test get_default_style().font_family == pub.font_family
		@test with_style(get_default_style, :publication).tick_fontsize == pub.tick_fontsize
		before = get_default_style()
		for call in (() -> set_default_style!(:publication; fontsize = -1), () -> set_default_style!(; bogus = 1),
				() -> set_default_style!(:no_such_style), () -> set_default_style!(:ieee; aspect = 0.02))
			@test _a_err(call) isa ArgumentError
		end
		@test get_default_style() == before
		@test set_default_style!("ieee").width == with_style(() -> get_default_style().width, :ieee)
		@test set_default_style!(:default) == PlotStyle()
	finally
		set_default_style!(:default)
	end
	# with_style: scoped, nested, restored on error, validated before running.
	nested = with_style(:publication) do
		inner = with_style(() -> (get_default_style().font_family, get_default_style().fontsize), :default; fontsize = 20)
		(inner, get_default_style().fontsize)
	end
	@test nested == (("", 20.0), pub.fontsize)
	@test_throws ErrorException with_style(() -> error("boom"), :publication)
	@test get_default_style() == PlotStyle()
	called = Ref(false)
	@test startswith(_a_msg(() -> with_style(() -> (called[] = true), "nope")), "with_style: unknown style :nope")
	@test !called[]
	# with_style is scoped to its task: concurrent blocks see their own style.
	widths = asyncmap(1:4) do i
		with_style(i % 2 == 0 ? :nature : :default) do
			sleep(0.02 * (5 - i))
			get(_a_layout(plot_scatter(1:3, 1:3)), :width, nothing)
		end
	end
	nature_w = _a_layout(with_style(() -> plot_scatter(1:3, 1:3), :nature))[:width]
	@test widths == [nothing, nature_w, nothing, nature_w]
	@test with_style(() -> fetch(Threads.@spawn get(_a_layout(plot_scatter(1:3, 1:3)), :width, nothing)), :ieee) !== nothing
	# register_style!: stores a copy; built-in names are protected.
	mine = PlotStyle(; fontsize = 18, cycle = :bw)
	@test register_style!("axes_style_test", mine) === :axes_style_test
	mine.fontsize = 40
	@test with_style(() -> get_default_style().fontsize, :axes_style_test) == 18.0
	for name in (:default, :publication, :ieee)
		@test _a_err(() -> register_style!(name, PlotStyle())) isa ArgumentError
	end
	# A keyword is refused the same way for a Symbol and a String name (the
	# String form threw a MethodError), and nothing is registered.
	for name in (:axes_style_kw, "axes_style_kw")
		@test startswith(_a_msg(() -> register_style!(name, PlotStyle(); foo = 1)), "register_style!: unsupported keyword argument(s) `foo`")
	end
	@test !haskey(_A._STYLE_REGISTRY, :axes_style_kw)
	delete!(_A._STYLE_REGISTRY, :axes_style_test)
end

@testset "journal presets, journal_width, figsize!" begin
	mm = 96 / 25.4
	expected = Dict(
		:ieee => ([1 => 3.5 * 96, 2 => 7.16 * 96], "Times New Roman, Times, Liberation Serif, serif", 8, "inside", :box),
		:aps => ([1 => 86 * mm, 2 => 172 * mm], "Times New Roman, Times, Liberation Serif, serif", 9, "inside", :box),
		:nature => ([1 => 89 * mm, 2 => 183 * mm], "Arial, Helvetica, Liberation Sans, sans-serif", 7, "outside", :open),
		:elsevier => ([1 => 90 * mm, 1.5 => 140 * mm, 2 => 190 * mm], "Arial, Helvetica, Liberation Sans, sans-serif", 9, "outside", :box),
		:springer => ([1 => 84 * mm, 1.5 => 129 * mm, 2 => 174 * mm], "Helvetica, Arial, Liberation Sans, sans-serif", 8, "outside", :box),
		:aip => ([1 => 3.37 * 96, 2 => 6.69 * 96], "Times New Roman, Times, Liberation Serif, serif", 8, "inside", :box),
	)
	for (name, (widths, family, pt, ticks, spines)) in expected
		st = with_style(get_default_style, name)
		@test st.width ≈ widths[1][2] && st.aspect == 0.75 && st.font_family == family
		@test all(f -> getfield(st, f) ≈ pt * 4 / 3, (:fontsize, :title_fontsize, :label_fontsize, :tick_fontsize, :legend_fontsize))
		@test (st.ticks, st.spines, st.cycle, st.log_ticks, st.grid) == (ticks, spines, :dash_symbol, :decades, false)
		@test st.linewidth ≈ 4 / 3 && st.axis_linewidth ≈ 1 && st.colorway == _A.COLOR_CYCLES[:okabe_ito]
		for (columns, px) in widths
			@test journal_width(name; columns = columns, units = :px) ≈ px
		end
	end
	@test journal_width(:ieee) == 3.5 && journal_width(:nature; units = :mm) ≈ 89 && journal_width(:aps; units = :cm) ≈ 8.6
	# Every published width comes back exactly in its own unit (the round
	# trip through px gave 83.99999999999999 mm for Springer, 3.3699999999999997 in for AIP).
	for spec in _A._JOURNALS, (columns, value, unit) in spec.columns
		@test journal_width(spec.name; columns, units = unit) === value
	end
	@test occursin("journal_width: unknown journal :optica", _a_msg(() -> journal_width(:optica)))
	@test occursin(":ieee defines figure widths for 1, 2 column(s)", _a_msg(() -> journal_width(:ieee; columns = 1.5)))
	@test occursin("journal_width: unsupported keyword argument(s) `column`", _a_msg(() -> journal_width(:ieee; column = 2)))
	@test _a_err(() -> journal_width(:ieee; units = :furlong)) isa ArgumentError

	fig = plot_scatter(1:3, [1, 2, 3])
	@test figsize!(fig, 3.5, 2.5; units = :in) === nothing
	@test (fig.layout.fields[:width], fig.layout.fields[:height]) == (336, 240)
	figsize!(fig, 10, 5; units = :cm)
	@test fig.layout.fields[:width] ≈ 10 * 96 / 2.54           # exact, not rounded
	figsize!(fig, 252, 180; units = :pt)
	@test (fig.layout.fields[:width], fig.layout.fields[:height]) == (336, 240)
	figsize!(fig, :nature)
	@test fig.layout.fields[:width] ≈ 89 * mm && fig.layout.fields[:height] ≈ 89 * mm * 0.75
	figsize!(fig, :ieee; columns = 2, height = 3)
	@test (fig.layout.fields[:width], fig.layout.fields[:height]) == (7.16 * 96, 288)
	figsize!(fig, "elsevier"; columns = 1.5, aspect = 0.5)
	@test fig.layout.fields[:height] ≈ 70 * mm
	for (args, kw, needle) in (((0, 100), (;), "figsize!"), ((NaN, 100), (;), "figsize!"),
			((100, 100), (; units = :furlong), "`units` must be one of"), ((5, 100), (;), "figsize!"),
			((:optica,), (;), "unknown journal :optica"), ((:ieee,), (; aspect = 0.5, height = 2), "pass `aspect` or `height`, not both"),
			((:nature,), (; height = 171, units = :mm), "Nature figures may be at most 170 mm high"),
			((:ieee,), (; show = true), "unsupported keyword argument(s) `show`"))
		@test _a_rejects(() -> figsize!(fig, args...; kw...), fig, needle)
	end
	sf = subplots(2, 2; sync = false)
	@test figsize!(sf, 6, 3; units = :in) === sf && (sf.layout.fields[:width], sf.layout.fields[:height]) == (576, 288)
	@test _a_rejects(() -> figsize!(sf, 600, 400; row = 2, col = 2), sf, "figsize!:")
end

@testset "figure size and font size keywords" begin
	# plotly.js draws a figure narrower or lower than 10 px at its default
	# size (width = 5, height = 5 was exported 700 x 500 px), so the size
	# keywords refuse it as figsize! and PlotStyle do; 0 stays automatic.
	constructors = (
		"plot_scatter" => kw -> plot_scatter(1:3, 1:3; kw...),
		"plot_heatmap" => kw -> plot_heatmap([1.0 2; 3 4]; kw...),
		"plot_pie" => kw -> plot_pie([1, 2]; kw...),
		"plot_surface" => kw -> plot_surface([1.0 2; 3 4]; kw...),
		"plot_scatterpolar" => kw -> plot_scatterpolar([0, 90], [1, 2]; kw...),
		"subplots" => kw -> subplots(1, 1; sync = false, kw...),
	)
	for (who, make) in constructors
		for kw in ((width = 5,), (height = 9.99,), (width = 0.5, height = 400))
			name = first(k for (k, v) in pairs(kw) if v < 10)
			@test occursin("$(who): `$(name)` must be 0 (automatic) or at least 10 px", _a_msg(() -> make(kw)))
		end
		@test _a_err(() -> make((width = 10, height = 10))) === nothing
		@test _a_err(() -> make((width = 0, height = 0))) === nothing
	end
	fig = plot_scatter(1:3, 1:3)
	@test _a_rejects(() -> plot_scatter!(fig, 1:3, 1:3; height = 5), fig, "plot_scatter!: `height` must be 0 (automatic) or at least 10 px")
	# `fontsize` is 0 (the style's sizes) or at least plotly's 1 px under
	# every style, and an error names it: under :publication fontsize = 1
	# threw about `tick_fontsize`, under :default 0.5 was written.
	for style in (:default, :publication, :ieee), (who, make) in constructors
		who == "subplots" && continue
		@test occursin("$(who): `fontsize` must be 0 (keep the style's size) or at least 1 px",
			with_style(() -> _a_msg(() -> make((fontsize = 0.5,))), style))
		@test with_style(() -> _a_err(() -> make((fontsize = 1,))), style) === nothing
	end
	# Role sizes scaled below 1 px stop at plotly's 1 px, also on a mutator.
	tiny = with_style(() -> plot_scatter(1:3, 1:3; fontsize = 1, xlabel = "x", title = "t"), :publication)
	sizes = (_a_ax(tiny, :xaxis, :tickfont, :size), _a_ax(tiny, :xaxis, :title, :font, :size), _a_ax(tiny, :title, :font, :size))
	@test _a_ax(tiny, :font, :size) == 1 && sizes[1] == 1 && all(>=(1), sizes)
	pub = with_style(() -> plot_scatter(1:3, 1:3; xlabel = "x"), :publication)
	@test _a_err(() -> plot_scatter!(pub, 1:3, 3:-1:1; fontsize = 1)) === nothing && _a_ax(pub, :xaxis, :tickfont, :size) == 1
	@test _a_rejects(() -> plot_scatter!(pub, 1:3, 1:3; fontsize = 0.5), pub, "plot_scatter!: `fontsize` must be 0")
end

@testset "every font size keyword is 0 or at least plotly's 1 px" begin
	# plotly.js draws a font smaller than 1 px at its 12 px default; these
	# keywords wrote a size of 0.5 as given (annotate! of 0.5 px was drawn
	# at 12 px), and a per-cell `fontsize` passed a check of its own.
	scatter() = plot_scatter(1:3, 1:3; legend = "a")
	grid() = (sf = subplots(1, 2; sync = false); plot_scatter!(sf, 1:3, 1:3; row = 1, col = 1); sf)
	scene() = plot_scatter3d([1, 2], [1, 2], [1, 2])
	labels = ["a", "b", "c"]
	cases = (
		("annotate!: `fontsize` must be 0 (the figure font) or at least 1 px", scatter,
			(f, s) -> annotate!(f, 2, 2, "a"; fontsize = s)),
		("annotate!: `fontsize` must be 0 (the figure font) or at least 0.75 pt", scatter,
			(f, s) -> annotate!(f, 2, 2, "a"; fontsize = 0.75 * s, units = :pt)),
		("annotate!: `fontsize` must be 0 (the figure font) or at least 1 px", scene,
			(f, s) -> annotate!(f, 1, 1, 1, "a"; fontsize = s)),
		("hline!: `fontsize` must be 0 (the figure font) or at least 1 px", scatter,
			(f, s) -> hline!(f, 2; label = "a", fontsize = s)),
		("arrow!: `fontsize` must be 0 (the figure font) or at least 1 px", scatter,
			(f, s) -> arrow!(f, 1, 1, 2, 2; text = "a", fontsize = s)),
		("set_legend!: `fontsize` must be 0 (unchanged) or at least 1 px", scatter,
			(f, s) -> set_legend!(f; fontsize = s)),
		("title!: `fontsize` must be 0 (unchanged) or at least 1 px", scatter,
			(f, s) -> title!(f, "T"; fontsize = s)),
		("panel_labels!: `fontsize` must be 0 (plotly's default) or at least 1 px", grid,
			(f, s) -> panel_labels!(f; fontsize = s)),
		("plot_scatter!: `textsize` must be 0 (plotly's default) or at least 1 px", scatter,
			(f, s) -> plot_scatter!(f, 1:3, 3:-1:1; mode = "text", text = labels, textsize = s)),
		("plot_heatmap!: `textsize` must be 0 (plotly's default) or at least 1 px", scatter,
			(f, s) -> plot_heatmap!(f, [1.0 2; 3 4]; text = ["a" "b"; "c" "d"], textsize = s)),
		("plot_scatter3d!: `textsize` must be 0 (plotly's default) or at least 1 px", scene,
			(f, s) -> plot_scatter3d!(f, [1, 2, 3], [1, 2, 3], [1, 2, 3]; mode = "text", text = labels, textsize = s)),
		("plot_scatter!: `fontsize` must be 0 (keep the style's size) or at least 1 px", grid,
			(f, s) -> plot_scatter!(f, 1:3, 1:3; row = 1, col = 2, fontsize = s)),
		("plot_tricontour!: `label_fontsize` must be 0 (the template size) or at least 1 px", scatter,
			(f, s) -> plot_tricontour!(f, [0.0, 1, 0, 1, 0.5], [0.0, 0, 1, 1, 0.5], [1 2 5; 2 4 5; 4 3 5; 3 1 5],
				[0.0, 1, 2, 3, 4]; levels = [1.5, 2.5], showlabels = true, label_fontsize = s)),
	)
	for (needle, make, call) in cases
		fig = make()
		@test _a_rejects(() -> call(fig, 0.5), fig, needle)
		# 1 px (0.75 pt) and 0 are taken.
		@test _a_err(() -> call(make(), 1)) === nothing
		@test _a_err(() -> call(make(), 0)) === nothing
	end
	# The tick-label size of an inset has no 0: `nothing` is its default.
	fig = grid()
	@test _a_rejects(() -> inset!(fig, (0.5, 0.5, 0.4, 0.4); fontsize = 0.5), fig,
		"inset!: `fontsize` must be at least 1 px")
	@test _a_err(() -> inset!(grid(), (0.5, 0.5, 0.4, 0.4); fontsize = 1)) === nothing
	# Its default, one size step below the host's tick labels, too.
	tiny = grid()
	set_fonts!(tiny; tick = 1)
	k = inset!(tiny, (0.5, 0.5, 0.4, 0.4))
	@test _a_ax(tiny, Symbol("xaxis", k + 2), :tickfont, :size) >= 1
end

@testset "figsize! with a journal sizes a grid like a plot" begin
	# The default height is the aspect of the style the figure carries, for a
	# SubplotFigure as for a Plot. The grid's check read the style active
	# around the call instead: inside with_style(:nature; aspect = 2.5) an
	# :ieee grid was refused as 222.5 mm high, though it is drawn 66.75 mm.
	mm = 96 / 25.4
	grid() = (sf = subplots(1, 2; sync = false); plot_scatter!(sf, 1:3, 1:3; row = 1, col = 1); sf)
	single() = plot_scatter(1:3, 1:3)
	size_mm(f) = (_a_layout(f)[:width] / mm, _a_layout(f)[:height] / mm)
	for (carried, height) in ((f -> with_style(f, :ieee), 66.75), (f -> with_style(f, :nature; aspect = 1.2), 106.8))
		p, g = carried(single), carried(grid)
		figsize!(p, 300, 200); figsize!(g, 300, 200)
		@test _a_err(() -> with_style(() -> (figsize!(p, :nature); figsize!(g, :nature)), :nature; aspect = 2.5)) === nothing
		@test all(isapprox.(size_mm(g), (89, height); atol = 1e-9)) && all(isapprox.(size_mm(p), (89, height); atol = 1e-9))
	end
	# A figure that carries a too tall aspect is refused either way, before
	# anything changes.
	tall_plot = with_style(single, :nature; aspect = 2.5)
	tall_grid = with_style(grid, :nature; aspect = 2.5)
	@test _a_rejects(() -> figsize!(tall_plot, :nature), tall_plot, "Nature figures may be at most 170 mm high; the height is 222.5 mm")
	@test _a_rejects(() -> figsize!(tall_grid, :nature), tall_grid, "Nature figures may be at most 170 mm high; the height is 222.5 mm")
	# Explicit heights and the other checks still come before the transaction.
	@test _a_rejects(() -> figsize!(tall_grid, :nature; height = 171, units = :mm), tall_grid, "at most 170 mm high")
	@test _a_rejects(() -> figsize!(tall_grid, :optica), tall_grid, "unknown journal :optica")
	@test figsize!(tall_grid, :nature; aspect = 0.5) === tall_grid && all(isapprox.(size_mm(tall_grid), (89, 44.5); atol = 1e-9))
end

@testset "a SubplotFigure takes the style of its with_style block as a Plot does" begin
	# A figure that carries no style takes the style of the block its first
	# styled call runs in. A Plot did; a SubplotFigure (`sync = false`) did
	# only in a plot_*! delegate: figsize!, xlabel! and the other calls ran
	# under the default look of the full-plot transaction around them and
	# recorded nothing.
	recorded(f) = PlotlySupply._figure_recorded_style(_a_plot(f))
	grid() = (sf = subplots(1, 2; sync = false); plot_scatter!(sf, 1:3, 1:3; row = 1, col = 1); sf)
	for call in (f -> figsize!(f, :ieee), f -> figsize!(f, 300, 200), f -> xlabel!(f, "x"))
		p, g = plot_scatter(1:3, 1:3), grid()
		with_style(() -> (call(p); call(g)), :ieee)
		@test recorded(p) !== nothing && recorded(g) !== nothing
		@test (recorded(g).font_family, recorded(g).fontsize) == (recorded(p).font_family, recorded(p).fontsize)
	end
	# Once the block has ended the grid keeps the style: a later figsize! to a
	# journal takes its aspect, not the default look's.
	p, g = plot_scatter(1:3, 1:3), grid()
	with_style(() -> (xlabel!(p, "x"); xlabel!(g, "x")), :ieee; aspect = 0.5)
	figsize!(p, :nature); figsize!(g, :nature)
	@test _a_layout(g)[:height] == _a_layout(p)[:height] == _a_layout(p)[:width] / 2
	# A raw verb takes no style, on either figure: also the PlotlyBase verbs a
	# SubplotFigure runs as one transaction (they took the block's style once
	# its mutators did, and the grid was then exported at 3.5 in).
	p, g = plot_scatter(1:3, 1:3), grid()
	with_style(() -> (relayout!(p; title = "t"); relayout!(g; title = "t")), :ieee)
	@test recorded(p) === nothing && recorded(g) === nothing
	trace() = PlotlySupply.PlotlyBase.scatter(x = 1:3, y = [3, 2, 1])
	for verb in (f -> add_trace!(f, trace(); row = 1, col = 2), f -> addtraces!(f, trace()),
			f -> add_hline!(f, 1.5; row = 1, col = 1), f -> add_shape!(f, PlotlySupply.PlotlyBase.rect(x0 = 1, x1 = 2, y0 = 1, y1 = 2); row = 1, col = 1),
			f -> update_xaxes!(f; row = 1, col = 1, showgrid = false), f -> purge!(f))
		g = grid()
		with_style(() -> verb(g), :ieee)
		@test recorded(g) === nothing
	end
end

@testset "the active style on new figures" begin
	# :default reproduces the 1.x look and writes no style keys.
	d = plot_scatter(1:3, [[1, 2, 3], [3, 2, 1]]; legend = ["a", "b"])
	@test !haskey(d.layout.fields, :font) && !haskey(d.layout.fields, :colorway) && !haskey(d.layout.fields, :width)
	@test all(kv -> _a_ax(d, :xaxis, kv[1]) == kv[2], (:zeroline => false, :showline => true, :mirror => true,
		:ticks => "outside", :linecolor => "#000000", :linewidth => 1.0))
	@test _a_ax(d, :xaxis, :showgrid) === nothing
	@test _a_sd(d.layout.fields[:margin]) == Dict(:l => 50, :r => 50, :t => 60, :b => 50)
	# :publication: fonts per text role, colorway, frameless legend, small margins.
	f = with_style(() -> plot_scatter(1:3, [[1, 2, 3], [3, 2, 1]]; legend = ["a", "b"], title = "T", xlabel = "x"), :publication)
	@test _a_sd(f.layout.fields[:font]) == Dict(:family => "Times New Roman, Times, Liberation Serif, serif", :size => 14, :color => "#000000")
	@test (_a_ax(f, :title, :font, :size), _a_ax(f, :xaxis, :title, :font, :size), _a_ax(f, :xaxis, :tickfont, :size), _a_ax(f, :legend, :font, :size)) == (16, 14, 12, 12)
	@test f.layout.fields[:colorway] == _A_OKABE_ITO && _a_ax(f, :legend, :borderwidth) == 0.0
	@test _a_ax(f, :margin, :l) == 10
	# An explicit fontsize scales every text role of the style.
	big = with_style(() -> plot_scatter(1:3, 1:3; fontsize = 20, xlabel = "x"), :publication)
	@test _a_ax(big, :xaxis, :tickfont, :size) ≈ 12 * 20 / 14
	pie = with_style(() -> plot_pie([1, 2]; labels = ["a", "b"], fontsize = 11), :publication)
	@test _a_ax(pie, :font, :size) == 11 && pie.layout.fields[:colorway] == _A_OKABE_ITO
	# Template, spines, ticks and grid of a custom style.
	g = with_style(() -> plot_scatter(1:3, 1:3; legend = "d"); template = :plotly_dark, spines = :open, ticks = :inside, grid = false)
	@test (_a_ax(g, :xaxis, :linecolor), _a_ax(g, :xaxis, :mirror), _a_ax(g, :xaxis, :ticks), _a_ax(g, :xaxis, :showgrid)) ==
		(_A_DARK_INK, false, "inside", false)
	@test _a_ax(with_style(() -> plot_scatter(1:3, 1:3; grid = :x); grid = false), :xaxis, :showgrid) === true
	# Sized styles size new figures; a caller's size wins.
	with_style(:ieee) do
		@test (_a_layout(plot_scatter(1:3, 1:3))[:width], _a_layout(plot_scatter(1:3, 1:3))[:height]) == (336, 252)
		@test (_a_layout(plot_scatter(1:3, 1:3; width = 600))[:height]) == 450
		@test (_a_layout(plot_scatter(1:3, 1:3; height = 400))[:width]) == 336
		@test _a_layout(subplots(2, 2; sync = false))[:width] == 336
	end
	# Journal print weights: axis lines, ticks, colour bars, 3-D scenes, polar.
	with_style(:ieee) do
		p = plot_scatter(1:3, 1:3; error_y = fill(0.1, 3))
		@test (_a_ax(p, :xaxis, :linewidth), _a_ax(p, :xaxis, :tickwidth), _a_ax(p, :xaxis, :mirror)) == (1, 1, "ticks")
		@test _a_ax(p, :xaxis, :ticklen) ≈ 3.5 * 4 / 3
		@test _a_get(p.data[1].fields[:error_y], :thickness) ≈ 1
		hm = plot_heatmap(1:3, 1:3, [1 2 3; 4 5 6; 7 8 9]; colorbar_title = "c")
		@test (_a_get(hm.data[1][:colorbar], :outlinewidth), _a_get(hm.data[1][:colorbar], :ticks)) == (1, "inside")
		@test _a_get(hm.data[1][:colorbar], :tickfont, :size) ≈ 8 * 4 / 3
		@test _a_ax(plot_surface([1.0 2; 3 4]), :scene, :xaxis, :linewidth) == 1
		@test _a_ax(plot_scatterpolar([0, 90, 180], [1, 2, 3]), :polar, :radialaxis, :linewidth) == 1
		@test _a_line(plot_box([1.0, 2, 3, 4]).data[1])[:width] ≈ 4 / 3
		@test _a_line(plot_contour(1:5, 1:5, [i * j for i in 1:5, j in 1:5]; coloring = "lines").data[1])[:width] ≈ 4 / 3
	end
	@test !haskey(_a_line(plot_box([1.0, 2, 3, 4]).data[1]), :width)   # :default: plotly's look
	# Reference lines follow reference_linewidth.
	refs(st) = with_style(st) do
		fig = plot_scatter(1:3, 1:3); hline!(fig, 2); vline!(fig, 2); rectangle!(fig, 1, 1, 2, 2)
		[_a_get(s, :line, :width) for s in fig.layout.fields[:shapes]]
	end
	@test all(==(0.75 * 96 / 72), refs(:ieee)) && all(==(1), refs(:default))
	# A paper style's log axes get decade labels; :default keeps plotly's.
	@test _a_ax(with_style(() -> plot_scatter(10.0 .^ (0:5), 1:6; xscale = "log"), :ieee), :xaxis, :dtick) == 1
	@test _a_ax(plot_scatter(10.0 .^ (0:5), 1:6; xscale = "log"), :xaxis, :dtick) === nothing
	# Polar labels fit inside a small style margin.
	pol = with_style(() -> plot_scatterpolar(0:30:330, 1:12; title = "Polar title"), :ieee)
	@test _a_ax(pol, :margin, :l) > 10 && _a_ax(pol, :margin, :t) > _a_ax(pol, :margin, :l)
end

@testset "style cycles" begin
	dashes(f) = [_a_line(t)[:dash] for t in f.data]
	symbols(f) = [_a_get(t.fields[:marker], :symbol) for t in f.data]
	ieee = with_style(() -> plot_scatter(1:3, [[1, 2, 3], [3, 2, 1], [2, 2, 2]]), :ieee)
	@test dashes(ieee) == ["solid", "dash", "dot"] && all(t -> t[:mode] == "lines", ieee.data)
	@test symbols(with_style(() -> plot_scatter(1:3, [[1, 2, 3], [3, 2, 1]]; mode = "lines+markers"), :ieee)) == ["circle", "square"]
	dm = with_style(() -> plot_scatter(1:3, [[1, 2, 3], [3, 2, 1]]); cycle = :dash_marker, linewidth = 2, marker_size = 6)
	@test dashes(dm) == ["solid", "dash"] && symbols(dm) == ["circle", "square"] && all(t -> t[:mode] == "lines+markers", dm.data)
	@test all(t -> _a_line(t)[:width] == 2 && _a_get(t.fields[:marker], :size) == 6, dm.data)
	# Values the caller set are kept.
	kept = with_style(() -> plot_scatter(1:3, 1:3; dash = "dot", linewidth = 4); cycle = :dash_marker)
	@test (_a_line(kept.data[1])[:dash], _a_line(kept.data[1])[:width]) == ("dot", 4)
	# :bw draws in the template's ink, through the colorway.
	bw = with_style(() -> plot_scatter(1:3, [[1, 2, 3], [3, 2, 1]]); cycle = :bw)
	@test bw.layout.fields[:colorway] == ["#000000"]
	set_template!(bw, :plotly_dark)
	@test bw.layout.fields[:colorway] == [_A_DARK_INK]
	# The cycle restarts in every cell; a twin axis continues its cell's cycle.
	sig(t) = (_a_line(t)[:color], get(_a_line(t), :dash, nothing))
	sf = with_style(:ieee) do
		sf = subplots(1, 2; sync = false, specs = Union{Missing, Spec}[Spec(secondary_y = true) Spec()])
		for c in 1:2, k in 1:2
			plot_scatter!(sf, 1:3, (1:3) .* k; row = 1, col = c)
		end
		plot_scatter!(sf, 1:3, [3, 2, 1]; row = 1, col = 1, secondary_y = true)
		sf
	end
	s = sig.(sf.plot.data)
	@test s[1:4] == [("#0072B2", "solid"), ("#D55E00", "dash"), ("#0072B2", "solid"), ("#D55E00", "dash")]
	@test s[5] == ("#009E73", "dot")
	# A KDE curve takes the width and dash cycle, a band's edge is not cycled.
	k = with_style(() -> plot_kde([1.0, 2.0, 4.0]); cycle = :dash_marker, linewidth = 3)
	@test (_a_line(k.data[1])[:width], _a_line(k.data[1])[:dash], k.data[1][:mode]) == (3, "solid", "lines")
	@test !haskey(_a_line(with_style(() -> plot_band(1:3, 0, [1, 2, 3]); cycle = :dash_marker).data[1]), :dash)
end

@testset "style trace defaults take one pass over the figure" begin
	# The cycle position of each trace was found by counting the line traces
	# before it again, so styling n traces read about n^2/2 trace types
	# (4000 traces took 1.3 s). The traces here count those reads.
	ieee = with_style(_A._active_style, :ieee)
	function styled(types; indices = eachindex(types))
		reads = Ref(0)
		traces = [_A_PB.GenericTrace(_ACountingFields(Dict{Symbol, Any}(:type => type, :mode => "lines",
			:x => [1.0, 2.0], :y => [1.0, 2.0]), reads)) for type in types]
		plot = _A_PB.Plot(traces, _A_PB.Layout())
		_A._apply_style_trace_defaults!(plot, indices; style = ieee)
		return reads[], [get(_a_line(t), :dash, nothing) for t in plot.data]
	end
	@test first(styled(fill("scatter", 400))) <= 2.1 * first(styled(fill("scatter", 200)))
	# A trace's position is its rank among the line traces, for any order or
	# repetition of the indices; other trace types take no position.
	@test last(styled(fill("scatter", 6))) == ["solid", "dash", "dot", "dashdot", "solid", "dash"]
	@test last(styled(fill("scatter", 9); indices = [9, 3, 5, 1, 3])) ==
		["solid", nothing, "dot", nothing, "solid", nothing, nothing, nothing, "solid"]
	@test last(styled(["scatter", "bar", "scatter", "pie", "scatter"])) == ["solid", nothing, "dash", nothing, "dot"]
	@test last(styled(["bar", "scatter", "scatter"]; indices = 3)) == [nothing, nothing, "dash"]
end

@testset "a figure carries its style" begin
	x = collect(range(1.0, 1000.0; length = 12)); y = sqrt.(x)
	build() = plot_scatter(x, y; xscale = "log", yscale = "log", xlabel = "x", legend = "a")
	mutate(f) = (plot_scatter!(f, x, 2 .* y; legend = "b"); xlabel!(f, "time \$t\$"); set_fonts!(f; tick = 9); hline!(f, 3.0))
	inside = with_style(() -> (f = build(); mutate(f); f), :ieee)
	outside = with_style(build, :ieee)
	mutate(outside)
	@test _a_json(inside) == _a_json(outside)
	# A default-built figure adopts the style of a block that mutates it; size never.
	d = plot_scatter(x, y)
	with_style(() -> plot_scatter!(d, x, 2 .* y; xscale = "log", yscale = "log"), :ieee)
	@test _a_ax(d, :xaxis, :dtick) == 1 && !haskey(_a_layout(d), :width)
	plain = plot_scatter(x, y); plot_scatter!(plain, x, 2 .* y)
	@test !haskey(_a_layout(plain), :meta)
end

@testset "set_fonts!" begin
	fig = Plot([scatter(x = [1, 2], y = [1, 2]), scatter(x = [1, 2], y = [2, 1], yaxis = "y2", legend = "legend2"),
			heatmap(z = [[1, 2], [3, 4]])],
		Layout(title = "T", xaxis = attr(title = "x"),
			yaxis2 = attr(overlaying = "y", side = "right", title = attr(text = "right", font = attr(color = "red"))),
			legend2 = attr(x = 0.1), annotations = [attr(text = "note", x = 1, y = 1, xref = "x", yref = "y")]))
	@test set_fonts!(fig; family = "Arial", size = 13, color = :black, title = 20, label = 15, tick = 9,
		legend = 11, annotation = 10, colorbar = 8) === nothing
	@test _a_sd(fig.layout.fields[:font]) == Dict(:family => "Arial", :size => 13, :color => "black")
	@test _a_ax(fig, :title, :font, :size) == 20 && _a_ax(fig, :title, :text) == "T"
	@test all(k -> _a_ax(fig, k, :title, :font, :size) == 15 && _a_ax(fig, k, :tickfont, :size) == 9, (:xaxis, :yaxis, :yaxis2))
	@test _a_ax(fig, :yaxis2, :title, :font, :color) == "red" && _a_ax(fig, :yaxis2, :overlaying) == "y"
	@test _a_ax(fig, :legend, :font, :size) == _a_ax(fig, :legend2, :font, :size) == 11 && _a_ax(fig, :legend2, :x) == 0.1
	@test _a_get(fig.layout.fields[:annotations][1], :font, :size) == 10
	@test _a_get(fig.data[3][:colorbar], :tickfont, :size) == 8
	set_fonts!(fig; tick = 7.5, units = :pt)                 # only the roles passed
	@test _a_ax(fig, :xaxis, :tickfont, :size) == 10 && _a_ax(fig, :xaxis, :title, :font, :size) == 15
	set_fonts!(fig; color = "0.2")
	@test _a_ax(fig, :font, :color) == "#333333"
	# One cell of a SubplotFigure.
	cells = subplots(1, 2; sync = false)
	plot_scatter!(cells, 1:5, 1:5; row = 1, col = 1, legend = "left")
	plot_scatter!(cells, 1:5, 1:5; row = 1, col = 2, legend = "right")
	left = _A_PB.JSON.json(_a_layout(cells)[:xaxis])
	@test set_fonts!(cells; row = 1, col = 2, tick = 8) === cells
	@test _a_ax(cells, :xaxis2, :tickfont, :size) == 8 && _A_PB.JSON.json(_a_layout(cells)[:xaxis]) == left
	scene = subplots(1, 2; sync = false, specs = [Spec(kind = "scene") Spec(kind = "polar")])
	set_fonts!(scene; label = 15, tick = 9)
	@test _a_ax(scene, :scene, :zaxis, :title, :font, :size) == 15 && _a_ax(scene, :polar, :angularaxis, :tickfont, :size) == 9
	# A size below 1 px is reported in the caller's units (0.5 pt was
	# reported as "got 0.6666666666666666").
	@test _a_rejects(() -> set_fonts!(fig; tick = 0.5, units = :pt), fig,
		"set_fonts!: `tick` must be 0 (unset) or at least 0.75 pt (1 px); got 0.5 pt.")
	@test _a_rejects(() -> set_fonts!(fig; tick = 0.5), fig, "set_fonts!: `tick` must be 0 (unset) or at least 1 px; got 0.5.")
	@test _a_rejects(() -> set_fonts!(cells; row = 1, col = 2, label = 0.6, units = :pt), cells,
		"set_fonts!: `label` must be 0 (unset) or at least 0.75 pt (1 px); got 0.6 pt.")
	@test set_fonts!(fig; tick = 0.75, units = :pt) === nothing && _a_ax(fig, :xaxis, :tickfont, :size) == 1
	for (kw, needle) in (((size = -1,), "set_fonts!"), ((tick = 0.5,), "set_fonts!"), ((label = 12, units = :cm), "set_fonts!"),
			((color = "notacolor",), "set_fonts!"), ((tick = 10, row = 1, col = 1), "set_fonts!"),
			((ticks = 9,), "set_fonts!: unsupported keyword argument(s) `ticks`"))
		@test _a_rejects(() -> set_fonts!(fig; kw...), fig, needle)
	end
	@test _a_rejects(() -> set_fonts!(cells; row = 1, col = 3, tick = 8), cells, "set_fonts!")
end

@testset "tight_layout!" begin
	fig = plot_scatter(1:3, [1, 2, 3]; title = "T", xlabel = "x")
	relayout!(fig, margin = attr(l = 50, pad = 3))
	@test tight_layout!(fig) === nothing
	@test _a_sd(fig.layout.fields[:margin]) == Dict(:l => 4, :r => 4, :t => 4, :b => 4, :pad => 3)
	@test _a_ax(fig, :title, :text) == "T" && _a_ax(fig, :title, :automargin) === true
	tight_layout!(fig; pad = 2.5)
	@test _a_ax(fig, :margin, :l) == 2.5
	for bad in (-1, NaN, true)
		@test _a_rejects(() -> tight_layout!(fig; pad = bad), fig, "tight_layout!")
	end
	# A paper annotation left of the plot area: the margin holds it.
	labelled = plot_scatter(1:3, [1, 2, 3])
	relayout!(labelled, annotations = [attr(text = "left label", x = -0.05, y = 0.5, xref = "paper", yref = "paper",
		xanchor = "right", showarrow = false)])
	tight_layout!(labelled)
	m = _a_sd(labelled.layout.fields[:margin])
	@test m[:l] >= 4 + 0.05 * 700 + 51 && (m[:r], m[:t], m[:b]) == (4, 4, 4)   # plotly draws the label 51 px wide
	# Subplot and figure titles get room above the cells.
	sf = subplots(1, 2; sync = false, title = "Figure", subplot_titles = ["a" "b"])
	@test tight_layout!(sf) === sf
	@test _a_ax(sf, :margin, :t) > 2 * 16 && _a_ax(sf, :margin, :l) == 4
end

@testset "lines: plot_band" begin
	x = [0.0, 1.0, 2.0]
	f = plot_band(x, [0.0, 0.5, 1.0], [1.0, 2.0, 3.0]; legend = "band", color = "steelblue")
	t = only(f.data)
	@test (t[:fill], t[:mode], t[:hoverinfo], t[:name]) == ("toself", "lines", "skip", "band")
	@test t[:x] == [0.0, 1.0, 2.0, 2.0, 1.0, 0.0] && t[:y] == [1.0, 2.0, 3.0, 1.0, 0.5, 0.0]
	@test t[:fillcolor] == "rgba(70,130,180,0.25)" && _a_line(t)[:width] == 0
	# Scalar edge, an outline, the default colour (the colorway's first).
	g = plot_band(x, 0, [1.0, 2.0, 3.0]; linewidth = 1.5, edgecolor = "black", opacity = 0.4)
	@test g.data[1][:x] == [0.0, 1.0, 2.0, 2.0, 1.0, 0.0, 0.0] && _a_line(g.data[1])[:color] == "black"
	@test g.data[1][:fillcolor] == "rgba(99,110,250,0.4)"
	@test plot_band(1:3, 0, [1, 2, 3]; color = "0.35").data[1][:fillcolor] == "rgba(89,89,89,0.25)"
	# `where` splits the band into runs; excluded values never reach the trace.
	w = plot_band(0:5, 0, [1, 2, 3, 4, 5, 6]; where = [true, true, false, false, true, true])
	@test w.data[1][:x] == [0.0, 1.0, 1.0, 0.0, nothing, 4.0, 5.0, 5.0, 4.0]
	@test !any(v -> v isa Float64 && isnan(v), plot_band(0:2, 0, [1.0, NaN, 3.0]; where = [true, false, true]).data[1][:y])
	m = plot_band([0:2, 0:2], 0, [[1, 1, 1], [2, 2, 2]]; legend = ["a", "b"])
	@test [t[:name] for t in m.data] == ["a", "b"]
	@test haskey(plot_band(x, 0, [1, 2, 3]; hatch = "x").data[1].fields, :fillpattern)
	with_style(:ieee) do
		fig = plot_scatter(1:3, 1:3); plot_band!(fig, 1:3, [1.0, 2, 3], [2.0, 3, 4])
		@test _a_line(fig.data[2])[:color] == _A_OKABE_ITO[2]
	end
	p = plot_scatter(1:3, 1:3)
	for (call, needle) in ((() -> plot_band!(p, [0, 1, 2], 0, [1, 2]), "plot_band!"),
			(() -> plot_band!(p, [0, 1, 2], 0, [1, NaN, 1]), "plot_band!"),
			(() -> plot_band!(p, [0, 1, 2], 0, [1, 2, 3]; where = [true, false]), "plot_band!"),
			(() -> plot_band!(p, [0, 1, 2], 0, [1, 2, 3]; opacity = 2), "plot_band!"),
			(() -> plot_band!(p, [0, 1, 2], 0, [1, 2, 3]; hatch = "?"), "plot_band!"),
			(() -> plot_band!(p, [0, 1, 2], 0, [1, 2, 3]; edgecolor = "nope"), "invalid colour"),
			(() -> plot_band!(p, [0, 1, 2], 0, [1, 2, 3]; show = true), "show"),
			(() -> plot_band!(p, [0, 1, 2], 0, [1, 2, 3]; colour = "red"), "colour"))
		@test _a_rejects(call, p, needle)
	end
	@test _a_err(() -> plot_band([0, 1, 2], 0, [1, 2, 3]; yscale = "log")) isa ArgumentError
end

@testset "lines: segments, vlines, hlines" begin
	s = plot_segments([0, 2], [0, 1], [1, 3], [1, 0]; color = "red", linewidth = 2, legend = "seg")
	t = only(s.data)
	@test t[:x] == [0.0, 1.0, nothing, 2.0, 3.0, nothing] && t[:y] == [0.0, 1.0, nothing, 1.0, 0.0, nothing]
	@test (_a_line(t)[:color], _a_line(t)[:width], t[:name]) == ("red", 2, "seg")
	v = plot_vlines([1, 2, 3], 0, [1, 2, 1.5]; dash = "dash", color = "0.35")
	@test v.data[1][:x] == [1.0, 1.0, nothing, 2.0, 2.0, nothing, 3.0, 3.0, nothing] && _a_line(v.data[1])[:color] == "#595959"
	h = plot_hlines([0.5, 1.5], 0, 4)
	@test h.data[1][:y] == [0.5, 0.5, nothing, 1.5, 1.5, nothing]
	@test length(only(plot_segments(rand(1000), rand(1000), rand(1000), rand(1000)).data)[:x]) == 3000
	p = plot_scatter(1:3, [1, 2, 3])
	@test plot_vlines!(p, [1.5, 2.5], 0, 3) === nothing && plot_hlines!(p, 2, 1, 3) === nothing
	@test plot_segments!(p, 1, 1, 3, 3; secondary_y = true) === nothing
	@test length(p.data) == 4 && p.data[4][:yaxis] == "y2"
	for (call, needle) in ((() -> plot_segments!(p, [0, 1], [0, 1], [1, 2, 3], [1, 0]), "plot_segments!"),
			(() -> plot_vlines!(p, [1, 2], 0, [1, NaN]), "plot_vlines!"), (() -> plot_hlines!(p, [1, 2], 0, 1; dash = "wavy"), "plot_hlines!"),
			(() -> plot_hlines!(p, 2, 1, 3; show = true), "show"))
		@test _a_rejects(call, p, needle)
	end
end

@testset "lines: plot_ecdf, plot_kde, plot_complex" begin
	e = plot_ecdf([3.0, 1.0, 2.0, NaN, missing]; legend = "ecdf")
	@test e.data[1][:x] == [1.0, 1.0, 2.0, 3.0] && e.data[1][:y] ≈ [0.0, 1 / 3, 2 / 3, 1.0]
	@test _a_line(e.data[1])[:shape] == "hv"
	@test plot_ecdf([3.0, 1.0, 2.0]; complementary = true, stat = :count).data[1][:y] == [3.0, 2.0, 1.0, 0.0]
	@test plot_ecdf([1, 1, 2]; stat = :count).data[1][:y] == [0.0, 1.0, 2.0, 3.0]
	@test length(plot_ecdf([randn(10), randn(20)]; legend = ["a", "b"]).data) == 2
	for bad in (() -> plot_ecdf([NaN, missing]), () -> plot_ecdf(Float64[]), () -> plot_ecdf([1.0, Inf]),
			() -> plot_ecdf([1.0, 2.0]; stat = :density), () -> plot_ecdf([-1.0, 2.0]; xscale = "log"),
			() -> plot_ecdf([1.0, 2.0]; color = "nope"))
		@test _a_err(bad) isa ArgumentError
	end
	# Gaussian KDE: grid, values, unit integral; bandwidth rules; fill.
	sample = [-1.0, 0.0, 0.0, 1.0, 2.0]
	k = plot_kde(sample; bandwidth = 0.5, npoints = 101, cut = 2, legend = "kde").data[1]
	@test length(k[:x]) == 101 && first(k[:x]) ≈ -2.0 && last(k[:x]) ≈ 3.0
	g = k[:x][51]
	@test k[:y][51] ≈ sum(exp(-0.5 * ((g - s) / 0.5)^2) for s in sample) / (5 * 0.5 * sqrt(2π))
	wide = plot_kde(sample; bandwidth = 0.5, npoints = 2001, cut = 8).data[1]
	@test isapprox(sum(wide[:y]) * (wide[:x][2] - wide[:x][1]), 1.0; atol = 1e-3)
	data = collect(1.0:10.0)
	sigma = sqrt(sum((data .- 5.5) .^ 2) / 9)
	scott = plot_kde(data; bandwidth = :scott, npoints = 3, cut = 0).data[1]
	h = (4 / 3)^(1 / 5) * sigma * 10^(-1 / 5)
	@test scott[:y][1] ≈ sum(exp(-0.5 * ((1 - s) / h)^2) for s in data) / (10 * h * sqrt(2π))
	@test all(t -> t[:fill] == "tozeroy", plot_kde([randn(50), randn(50) .+ 2]; fill = true).data)
	@test plot_kde([1.0]; bandwidth = 0.1) isa Plot
	for bad in ((;), (bandwidth = -1,), (bandwidth = :wide,), (npoints = 1,), (cut = -1,), (xscale = "log",))
		@test _a_err(() -> plot_kde(bad == (;) ? [1.0] : sample; bad...)) isa ArgumentError
	end
	@test plot_kde([10.0, 11.0, 12.0]; xscale = "log", cut = 1).data[1][:x][1] > 0
	# Complex plane: Re/Im axes at equal scale; unit circle.
	z = [1 + 1im, -1 + 0.5im, 0.0 - 2im]
	c = plot_complex(z; legend = "z")
	@test c.data[1][:x] == [1.0, -1.0, 0.0] && c.data[1][:y] == [1.0, 0.5, -2.0] && c.data[1][:mode] == "markers"
	@test (_a_ax(c, :xaxis, :title, :text), _a_ax(c, :yaxis, :title, :text), _a_ax(c, :yaxis, :scaleanchor)) == ("Re", "Im", "x")
	u = plot_complex(z; unit_circle = true)
	@test u.data[2][:showlegend] === false && all(isapprox.(hypot.(u.data[2][:x], u.data[2][:y]), 1.0; atol = 1e-12))
	@test _a_line(plot_complex(z; mode = "lines", simplify = false).data[1])[:simplify] === false
	@test plot_complex([1.0, 2.0]).data[1][:y] == [0.0, 0.0]
	for bad in (() -> plot_complex(["a", "b"]), () -> plot_complex(z; mode = "bars"), () -> plot_complex(z; color = "nope"))
		@test _a_err(bad) isa ArgumentError
	end
	# Legend placement follows the data: an ECDF fills the top right.
	@test _a_ax(plot_ecdf(collect(1.0:100.0); legend = "e"), :legend, :xanchor) == "left"
end

@testset "lines: mutators on a SubplotFigure cell" begin
	sf = subplots(1, 2; sync = false)
	@test plot_band!(sf, 1:3, 0, [1, 2, 3]; row = 1, col = 2) === sf
	@test plot_segments!(sf, 0, 0, 1, 1; row = 1, col = 2) === sf
	@test plot_hlines!(sf, 1, 0, 2; row = 1, col = 2) === sf
	@test plot_vlines!(sf, 1, 0, 2; row = 1, col = 2) === sf
	@test plot_ecdf!(sf, [1.0, 2.0]; row = 1, col = 2) === sf
	@test plot_kde!(sf, [1.0, 2.0, 4.0]; row = 1, col = 2) === sf
	@test plot_complex!(sf, [1im, 1.0]; row = 1, col = 2, unit_circle = true) === sf
	@test length(sf.plot.data) == 8 && all(t -> t[:xaxis] == "x2" && t[:yaxis] == "y2", sf.plot.data)
	@test _a_rejects(() -> plot_ecdf!(sf, [1.0, 2.0]; row = 1, col = 2, show = true), sf, "show")
end

@testset "decade labels follow the range a log axis shows" begin
	# plotly.js autoranges a shared axis over the data of every member
	# (concatExtremes): a row on 1..10 under a row on 1e-6..1e6 shows those
	# 13 decades too, so its axes get the step of two full rows.
	shared(rows) = with_style(:ieee) do
		s = subplots(2, 2; sync = false, shared_xaxes = true)
		for c in 1:2, (r, (lo, hi)) in enumerate(rows)
			plot_scatter!(s, [lo, hi], [1.0, 2.0]; row = r, col = c, xscale = "log")
		end
		s
	end
	keys4 = (:xaxis, :xaxis2, :xaxis3, :xaxis4)
	full = shared([(1e-6, 1e6), (1e-6, 1e6)])
	narrow = shared([(1e-6, 1e6), (1.0, 10.0)])
	steps = [_a_ax(full, k, :dtick) for k in keys4]
	@test all(s -> s isa Integer && s >= 2, steps)
	@test [_a_ax(narrow, k, :dtick) for k in keys4] == steps
	@test _A._finalize_figure!(narrow) === false
	# A one-sided limit (`minallowed`) is where plotly starts the axis: the
	# step is ceil(decades / 8) as on the two-sided range showing the same
	# decades (1e-12 to the padded end of the data, 10^(1 + 0.05 / 0.9)).
	one = with_style(() -> plot_scatter([1.0, 10.0], [1.0, 2.0]; xscale = "log"), :ieee)
	xrange!(one, (1e-12, nothing))
	two = with_style(() -> plot_scatter([1.0, 10.0], [1.0, 2.0]; xscale = "log"), :ieee)
	xrange!(two, (1e-12, exp10(1 + 0.05 / 0.9)))
	@test _a_ax(one, :xaxis, :dtick) == _a_ax(two, :xaxis, :dtick) == 2
	@test _A._finalize_figure!(one) === false
end

@testset "linear tick settings of the user are not log-tick leftovers" begin
	# Integer steps from 0 with linear minor ticks look like the decades the
	# log-tick fit writes, but nothing marks this axis as ever logarithmic.
	fig = plot_scatter(0:10, collect(0.0:0.1:1.0))
	relayout!(fig; xaxis_tick0 = 0, xaxis_dtick = 2, xaxis_minor_tickmode = "linear", xaxis_minor_tick0 = 0,
		xaxis_minor_dtick = 1, xaxis_minor_ticks = "outside")
	@test _A._finalize_figure!(fig) === false
	@test (_a_ax(fig, :xaxis, :tick0), _a_ax(fig, :xaxis, :dtick)) == (0, 2)
	@test (_a_ax(fig, :xaxis, :minor, :tickmode), _a_ax(fig, :xaxis, :minor, :dtick)) == ("linear", 1)
	# The decades the fit wrote still go when a log axis becomes linear
	# (axes-ticks-03): one-decade ("D1" minor) and k-decade steps, through the
	# `xscale` keyword and through a raw type change under a style.
	for data in (exp10.(range(0, 5; length = 6)), exp10.(range(-6, 7; length = 14)))
		f = with_style(() -> plot_scatter(data, 1:length(data); xscale = "log"), :ieee)
		@test _a_ax(f, :xaxis, :dtick) isa Integer
		plot_scatter!(f, [1.0], [1.0]; xscale = "linear")
		@test _a_ax(f, :xaxis, :dtick) === nothing && _a_ax(f, :xaxis, :minor, :tickmode) === nothing
		@test _A._finalize_figure!(f) === false
		g = with_style(() -> plot_scatter(data, 1:length(data)), :ieee)
		relayout!(g; xaxis_type = "log")
		_A._finalize_figure!(g)
		@test _a_ax(g, :xaxis, :minor, :dtick) == (_a_ax(g, :xaxis, :dtick) == 1 ? "D1" : 1)
		relayout!(g; xaxis_type = "linear")
		_A._finalize_figure!(g)
		@test _a_ax(g, :xaxis, :dtick) === nothing && _a_ax(g, :xaxis, :minor, :tickmode) === nothing
		@test _A._finalize_figure!(g) === false
	end
	# Under the default look a fit of labels every k >= 2 decades bears none
	# of those marks (minor step 1, no power format, no style tick font); the
	# record of the step it wrote tells it from the user's ticks (its
	# `dtick = 4` stayed on the 1e-6..1e7 linear axis: 1001 ticks crammed at
	# 0), and goes with the fit.
	data = exp10.(range(-6, 7; length = 14))
	g = plot_scatter(data, collect(1.0:14))
	figsize!(g, 252, 200)
	relayout!(g; xaxis_type = "log")
	_A._finalize_figure!(g)
	k = _a_ax(g, :xaxis, :dtick)
	@test k isa Integer && k >= 2 && _a_ax(g, :xaxis, :minor, :dtick) == 1
	@test _A._fin_meta_get(g.layout, _A._AXES_LOG_FIT_META_KEY)[:xaxis] == [k]
	figsize!(g, 1400, 400)
	@test _a_ax(g, :xaxis, :dtick) === nothing && _A._fin_meta_get(g.layout, _A._AXES_LOG_FIT_META_KEY) === nothing
	figsize!(g, 252, 200)
	@test _a_ax(g, :xaxis, :dtick) == k
	relayout!(g; xaxis_type = "linear")
	@test _A._finalize_figure!(g) === true
	@test _a_ax(g, :xaxis, :dtick) === nothing && _a_ax(g, :xaxis, :tick0) === nothing &&
		_a_ax(g, :xaxis, :minor, :tickmode) === nothing
	@test _A._fin_meta_get(g.layout, _A._AXES_LOG_FIT_META_KEY) === nothing
	@test _A._finalize_figure!(g) === false
	# A cell of a grid, through the cell form of `update_xaxes!`.
	sf = subplots(1, 2; sync = false)
	plot_scatter!(sf, exp10.(range(-3, 6; length = 30)), collect(1.0:30.0); row = 1, col = 1)
	plot_scatter!(sf, 1:30, collect(1.0:30.0); row = 1, col = 2)
	figsize!(sf, :ieee)
	update_xaxes!(sf; row = 1, col = 1, type = "log")
	@test _a_ax(sf, :xaxis, :dtick) isa Integer && _a_ax(sf, :xaxis, :minor, :dtick) == 1
	update_xaxes!(sf; row = 1, col = 1, type = "linear")
	@test _a_ax(sf, :xaxis, :dtick) === nothing && _a_ax(sf, :xaxis, :minor, :tickmode) === nothing
	@test _A._finalize_figure!(sf) === false
end

@testset "the bar-label room replaces only the include the finalizer wrote" begin
	bars() = plot_bar(["a", "b"], [100.0, 80.0]; text = ["100", "80"], textposition = "outside")
	fig = bars()
	@test only(_a_ax(fig, :yaxis, :autorangeoptions, :include)) > 100
	relayout!(fig; yaxis_autorangeoptions_include = [200])
	# The run drops the record of the include it wrote, and says it wrote
	# (it returned `false` while the figure's JSON changed).
	before = _a_json(fig)
	@test _A._finalize_figure!(fig) === true && _a_json(fig) != before
	@test _A._fin_meta_get(fig.layout, _A._AXES_BAR_ROOM_META_KEY) === nothing
	@test _A._finalize_figure!(fig) === false
	@test _a_ax(fig, :yaxis, :autorangeoptions, :include) == [200]
	# The room the finalizer wrote follows the figure size: a shorter axis
	# needs a larger share of its range for the same label.
	room = bars()
	before = only(_a_ax(room, :yaxis, :autorangeoptions, :include))
	figsize!(room, 700, 300)
	@test only(_a_ax(room, :yaxis, :autorangeoptions, :include)) > before
	@test _A._finalize_figure!(room) === false
end

@testset "equal-aspect fields on shared y axes, log axes after vector fields" begin
	# The constraint of an equal-aspect field moves to the cell's x axis
	# (plotly.js ignores scaleanchor on a matched axis), also from a relayout!.
	xs = range(0, 4; length = 41); ys = range(0, 2; length = 21)
	F = [sin(2x) * cos(3y) for x in xs, y in ys]
	for st in (:default, :aps)
		sf = with_style(st) do
			g = subplots(1, 3; sync = false, shared_yaxes = true)
			foreach(c -> plot_heatmap!(g, xs, ys, c .* F; row = 1, col = c, equalar = true), 1:3)
			g
		end
		@test _A._finalize_figure!(sf) === false
		for k in (2, 3)
			@test _a_ax(sf, Symbol("yaxis$k"), :scaleanchor) === nothing
			@test _a_ax(sf, Symbol("xaxis$k"), :scaleanchor) == "y$k"
		end
	end
	sf = subplots(1, 2; sync = false, shared_yaxes = true)
	foreach(c -> plot_scatter!(sf, [0.0, 4], [0.0, 2]; row = 1, col = c), 1:2)
	relayout!(sf; yaxis2_scaleanchor = "x2", yaxis2_scaleratio = 2)
	_A._finalize_figure!(sf)
	@test _a_ax(sf, :xaxis2, :scaleanchor) == "y2" && _a_ax(sf, :xaxis2, :scaleratio) ≈ 0.5
	@test _a_ax(sf, :yaxis2, :scaleanchor) === nothing && _A._finalize_figure!(sf) === false
	# A log axis added after a vector field is settled by the call itself.
	U = [-(j - 2.5) for i in 1:5, j in 1:4]; V = [(i - 3.0) for i in 1:5, j in 1:4]
	lx = collect(range(0.5, 10; length = 8)); ly = 10 .^ range(0, 4; length = 8)
	for st in (:aps, :ieee)
		f = with_style(() -> plot_streamlines(collect(1.0:5), collect(1.0:4), U, V), st)
		plot_scatter!(f, lx, ly; yscale = "log", legend = "log")
		@test _a_ax(f, :yaxis, :dtick) == 1 && _A._finalize_figure!(f) === false
		g = with_style(() -> subplots(1, 1; sync = false), st)
		plot_quiver!(g, [1.0, 2, 3], [1.0, 2, 3], [1.0, 0, -1], [0.5, 1, 0.2])
		plot_scatter!(g, lx, ly; yscale = "log", legend = "log")
		@test _A._finalize_figure!(g) === false
	end
end

@testset "axis label flags of the wrong type are ArgumentErrors" begin
	f = plot_scatter(1:3, 1:3)
	sf = subplots(1, 2; sync = false)
	plot_scatter!(sf, 1:3, 1:3; row = 1, col = 1)
	s3 = plot_scatter3d([1.0, 2], [1.0, 2], [1.0, 2])
	for (call, fig, needle) in ((() -> xlabel!(f, "x"; wrap = 1), f, "xlabel!: `wrap` must be true or false"),
			(() -> ylabel!(f, "y"; secondary_y = 1), f, "ylabel!: `secondary_y` must be true or false"),
			(() -> xlabel!(f, 3), f, "xlabel!: the title must be a string"),
			(() -> ylabel!(sf, :y; row = 1, col = 1), sf, "ylabel!: the title must be a string"),
			(() -> zlabel!(s3, 1.5), s3, "zlabel!: the title must be a string"))
		@test _a_rejects(call, fig, needle)
	end
	@test xlabel!(f, "time (s)"; wrap = false) === nothing
	@test replace(_a_ax(f, :xaxis, :title, :text), " " => " ") == "time (s)"
end
