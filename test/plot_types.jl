using Test, PlotlySupply
isdefined(@__MODULE__, :_PLOTLYSUPPLY_TESTUTILS) || include("testutils.jl")

# Functional tests of the 2-D plot types: the scatter family (plot_scatter,
# plot_stem, plot_area, plot_scatterpolar, plot!), the stats family (plot_bar,
# plot_histogram, plot_box, plot_violin, plot_histogram2d), the fields
# (plot_heatmap, plot_contour, plot_quiver, plot_image, plot_matrix,
# plot_streamlines) and the 2-D meshes (plot_polygons, plot_pcolormesh,
# plot_tripcolor, plot_triplot, plot_tricontour).

const _PT_JSON = PlotlySupply.PlotlyBase.JSON
const _PT_Dates = PlotlySupply.Dates
const _PT_Colors = PlotlySupply.Colors

struct _PT_NonReal <: Number
    value::Float64
end

_pt_plot(fig) = PlotlySupply._plot_obj(fig)
_pt_has(obj, keys...) = try
    _lookup(obj, keys...)
    true
catch err
    err isa KeyError || rethrow()
    false
end
_pt_get(obj, keys...; default = nothing) = _pt_has(obj, keys...) ? _lookup(obj, keys...) : default
_pt_axis(fig, key) = _pt_get(_pt_plot(fig).layout, key; default = Dict{Symbol, Any}())
_pt_err(f) = try
    f()
    nothing
catch err
    err
end
_pt_msg(f) = (e = _pt_err(f); e isa ArgumentError ? e.msg : repr(e))
# What plotly.js receives (non-finite numbers as null).
_pt_wire(x) = _PT_JSON.parse(_PT_JSON.json(x; PlotlySupply._JSON_NONFINITE_AS_NULL...))
_pt_snapshot(fig) = (p = _pt_plot(fig); (repr(p.layout.fields), [repr(t.fields) for t in p.data]))
# The figure is unchanged by a call that must throw an ArgumentError.
function _pt_rejects(call, fig)
    before = _pt_snapshot(fig)
    err = _pt_err(call)
    return err isa ArgumentError && _pt_snapshot(fig) == before
end
# One-sided axis limit as plotly receives it: (autorange, minallowed, maxallowed),
# or (:pinned, range) on an axis whose range is fixed.
function _pt_limit(fig, key)
    ax = _pt_axis(fig, key)
    _pt_get(ax, :autorange; default = true) === false && return (:pinned, collect(_lookup(ax, :range)))
    return (_pt_get(ax, :autorange; default = true), _pt_get(ax, :autorangeoptions, :minallowed),
        _pt_get(ax, :autorangeoptions, :maxallowed))
end
# A SyncPlot whose renderer records every script it is sent.
function _pt_syncplot(p)
    scripts = String[]
    backend = (isopen = w -> true, close = w -> nothing, run = (w, s) -> (push!(scripts, String(s)); "ok"))
    return SyncPlot(p, nothing, :pt_window, "pt-div", PlotlySupply._SyncPlotResources(nothing, backend)), scripts
end
function _pt_inset_sf()
    sf = subplots(1, 1; sync = false)
    inset!(sf, (0.55, 0.55, 0.4, 0.4))
    return sf
end
_pt_line_color(t) = _pt_get(t, :line, :color)
_pt_traces(fig, type) = [t for t in _pt_plot(fig).data if get(t.fields, :type, "scatter") == type]

# ─── scatter family ─────────────────────────────────────────────────────────

@testset "plot_scatter: series, modes and per-series keywords" begin
    x = collect(1.0:5.0)
    y = [1.0, 3.0, 2.0, 5.0, 4.0]
    ycopy = copy(y)
    f = plot_scatter(x, y; legend = "data")
    # User arrays are stored by reference and left unchanged.
    @test f.data[1][:x] === x && f.data[1][:y] === y && y == ycopy
    @test f.data[1][:mode] == "lines" && f.data[1][:name] == "data"
    @test collect(plot_scatter([5.0, 6.0]).data[1][:x]) == [0, 1]
    column = view([1.0 4.0; 2.0 5.0; 3.0 6.0], :, 1)
    @test plot_scatter(column).data[1][:y] === column

    nested = [[1.0, 2, 3], [3.0, 2, 1]]
    @test length(plot_scatter(nested).data) == 2
    @test length(plot_scatter(0:2, Any[[1.0, 2, 3], [3.0, 2, 1]]).data) == 2
    # Per-series vectors: missing entries take the default, surplus is ignored.
    g = plot_scatter(nested; legend = ["a"], color = ["red", "blue", "ignored"])
    @test [t[:name] for t in g.data] == ["a", ""]
    @test [_pt_line_color(t) for t in g.data] == ["red", "blue"]
    @test _showlegends(plot_scatter(nested; legend = ["a", "b"], showlegend = [false, true]).data) == [false, true]
    modes(fig) = [t[:mode] for t in fig.data]
    @test modes(plot_scatter(nested; mode = ["markers", ""])) == ["markers", "lines"]
    @test modes(plot_scatter(nested; mode = "markers+lines+text", text = "t")) == fill("markers+lines+text", 2)

    # Markers: matplotlib symbol names, hollow faces, markevery.
    m = plot_scatter(1:10, [collect(1:10), collect(2:11)]; mode = "lines+markers", marker_symbol = ["o", "x"],
        marker_color = ["white", ""], marker_line_width = [2, 0], markevery = [2, [1, 5]], line_shape = ["hv", "spline"])
    @test _marker_symbols(m.data) == ["circle", "x-thin"]
    @test _lookup(m.data[1], :marker, :color) == "white"
    @test _lookup(m.data[1], :marker, :line, :width) == 2
    @test !isempty(_lookup(m.data[1], :marker, :line, :color))      # the white face keeps a coloured edge
    @test m.data[1][:selectedpoints] == collect(0:2:9) && m.data[2][:selectedpoints] == [0, 4]
    @test [_lookup(t, :line, :shape) for t in m.data] == ["hv", "spline"]
    @test _lookup(plot_scatter(x, y; mode = "markers", marker_symbol = "s", marker_color = "none").data[1], :marker, :symbol) == "square-open"
    @test plot_scatter(x, y; markevery = 3).data[1][:mode] == "lines+markers"
    s = plot_scatter(1:3, [1, 2, 3]; color = :red, marker_size = 7.5, linewidth = 1.25, opacity = 0.5, dash = "5px,10px")
    @test _lookup(s.data[1], :line, :color) == "red" && _lookup(s.data[1], :line, :width) == 1.25
    @test _lookup(s.data[1], :line, :dash) == "5px,10px" && _marker_sizes(s.data) == [7.5] && s.data[1][:opacity] == 0.5

    # Text labels: plain text with math converted; every label stays visible
    # under markevery.
    t = plot_scatter(1:3, [1, 2, 3]; text = ["a", L"\alpha", 3], textposition = "top center", textsize = 14, mode = "markers")
    @test t.data[1][:mode] == "markers+text" && t.data[1][:text] == ["a", "α", "3"]
    @test t.data[1][:textposition] == "top center" && _lookup(t.data[1], :textfont, :size) == 14
    me = plot_scatter(1:6, 1:6; mode = "lines+markers+text", markevery = 2, text = string.('a':'f'))
    @test _lookup(me.data[1], :unselected, :textfont, :color) == _lookup(me.data[1], :textfont, :color)
    @test _lookup(me.data[1], :unselected, :marker, :opacity) == 0

    # Fill, clipping, line simplification.
    a = plot_scatter(1:3, [1, 2, 3]; fill = "tozeroy", fillcolor = "rgba(0,0,255,0.2)", clip = false)
    @test a.data[1][:fill] == "tozeroy" && a.data[1][:fillcolor] == "rgba(0,0,255,0.2)" && a.data[1][:cliponaxis] === false
    @test !haskey(plot_scatter(1:3, [1, 2, 3]).data[1].fields, :cliponaxis)
    @test _lookup(plot_scatter(1:3, [1.0, 2, 3]; simplify = false).data[1], :line, :simplify) === false

    # Colours: grey levels, Colorants, CSS names.
    for (value, expected) in (("0.35", "#595959"), (_PT_Colors.RGB(1, 0, 0), "#FF0000"),
            (_PT_Colors.RGBA(0, 0, 1, 0.5), "rgba(0,0,255,0.5)"), (:navy, "navy"))
        @test _pt_line_color(plot_scatter(1:3, [1.0, 2, 3]; color = value).data[1]) == expected
    end
    @test occursin("invalid colour", _pt_msg(() -> plot_scatter(1:3, [1.0, 2, 3]; color = "notacolour")))
end

@testset "plot_scatter: error bars" begin
    f = plot_scatter(1:3, [1.0, 2, 3]; error_y = [0.1, 0.2, 0.3], error_x = ([0.1, 0.1, 0.1], [0.4, 0.5, 0.6]))
    @test _lookup(f.data[1], :error_y, :type) == "data" && _lookup(f.data[1], :error_y, :array) == [0.1, 0.2, 0.3]
    @test _lookup(f.data[1], :error_x, :symmetric) === false
    @test _lookup(f.data[1], :error_x, :array) == [0.4, 0.5, 0.6] && _lookup(f.data[1], :error_x, :arrayminus) == [0.1, 0.1, 0.1]
    nested = [[1.0, 2, 3], [3.0, 2, 1]]
    g = plot_scatter(nested; error_y = ([[0.1, 0.1, 0.1], [0.2, 0.2, 0.2]], [[0.3, 0.3, 0.3], [0.4, 0.4, 0.4]]))
    @test _lookup(g.data[2], :error_y, :arrayminus) == [0.2, 0.2, 0.2] && _lookup(g.data[2], :error_y, :array) == [0.4, 0.4, 0.4]
    @test all(_lookup(t, :error_y, :array) == [0.5, 0.5, 0.5] for t in plot_scatter(nested; error_y = [0.5, 0.5, 0.5]).data)
    @test plot_scatter(1:3, [1.0, 2, 3]; error_y = [0.1, missing, 0.2]) isa Plot
    for bad in ([0.1, 0.2], [0.1, -0.2, 0.1], ["a", "b", "c"], 0.1, ([0.1, 0.1, 0.1],))
        @test _pt_err(() -> plot_scatter(1:3, [1.0, 2, 3]; error_y = bad)) isa ArgumentError
    end
end

@testset "plot_scatter: axes, ticks, ranges and figure options" begin
    f = plot_scatter(1:3, [1, 2, 3]; title = "T", xlabel = "X", ylabel = "Y", xrange = [0, 4], yrange = (0, 5),
        width = 640, height = 480, fontsize = 13, grid = false)
    _test_cartesian_options(f; title = "T", xlabel = "X", ylabel = "Y", xrange = [0, 4], yrange = [0, 5],
        width = 640, height = 480, fontsize = 13, showgrid = false)
    @test _lookup(plot_scatter(1:3, 1:3; title = L"\sin(x)").layout, :title, :text) == "\$\\sin(x)\$"
    g = plot_scatter(1:3, 1:3; grid = :y)
    @test _lookup(g.layout, :xaxis, :showgrid) === false && _lookup(g.layout, :yaxis, :showgrid) === true
    e = plot_scatter(1:3, [1, 2, 3]; equalar = true)
    @test _lookup(e.layout, :yaxis, :scaleanchor) == "x" && _lookup(e.layout, :yaxis, :scaleratio) == 1

    # Log axes: power-of-ten labels, ranges in data units.
    lg = plot_scatter([1, 10, 100], [1.0, 2, 3]; xscale = "log", xrange = [1, 1000])
    _test_log_axes(lg; x = true, y = false)
    @test _lookup(lg.layout, :xaxis, :range) ≈ [0.0, 3.0]
    @test _pt_err(() -> plot_scatter(1:3, [1.0, 2, 3]; yscale = "log", yrange = [0, 10])) isa ArgumentError

    # Ticks: explicit values/labels, formats, the :decades preset on a log axis.
    t = plot_scatter(1:3, [1, 10, 100]; xticks = [1, 2, 3], xticklabels = ["a", "b", "c"], yscale = "log", ytickformat = ".0f")
    @test _lookup(t.layout, :xaxis, :tickmode) == "array" && _lookup(t.layout, :xaxis, :tickvals) == [1, 2, 3]
    @test _lookup(t.layout, :xaxis, :ticktext) == ["a", "b", "c"] && _lookup(t.layout, :yaxis, :tickformat) == ".0f"
    d = _pt_axis(plot_scatter([1, 10, 100], [1.0, 2, 3]; xscale = "log", xticks = :decades), :xaxis)
    @test _lookup(d, :dtick) == 1 && _lookup(d, :tickmode) == "linear"
    auto = plot_scatter([1, 10, 100], [1.0, 2, 3]; xscale = "log", xticks = [1, 100])
    plot_scatter!(auto, [1, 10], [1.0, 2]; xticks = :auto)
    @test !_pt_has(auto.layout, :xaxis, :tickvals)
    for bad in ((; xticklabels = ["a"]), (; xticks = [1, 2], xticklabels = ["a"]), (; yscale = "log", yticks = [0, 1]),
            (; yticks = :decades))
        @test _pt_err(() -> plot_scatter(1:3, [1, 2, 3]; bad...)) isa ArgumentError
    end

    # Automatic range forms store no range; one-sided limits fix one end.
    for automatic in (nothing, [0, 0], (nothing, nothing))
        @test !_pt_has(plot_scatter(1:3, [1.0, 2, 3]; xrange = automatic).layout, :xaxis, :range)
    end
    @test _pt_limit(plot_scatter(1:3, [1.0, 2, 3]; yrange = (0, nothing)), :yaxis) == (true, 0, nothing)
    @test _pt_limit(plot_scatter(1:5, [1.0, 10, 100, 1e3, 1e4]; yscale = "log", yrange = (nothing, 1e6)), :yaxis) == (true, nothing, 6)
    days = _PT_Dates.Date(2020, 1, 1) .+ _PT_Dates.Day.(0:9)
    @test _pt_limit(plot_scatter(days, 1.0:10; xrange = (_PT_Dates.Date(2019, 12, 20), nothing)), :xaxis)[2] ==
        1000 * _PT_Dates.datetime2unix(_PT_Dates.DateTime(2019, 12, 20))
    eq = _lookup(plot_scatter(1:5, [1.0, 2, 3, 4, 5]; equalar = true, yrange = (0, nothing)).layout, :yaxis, :range)
    @test eq[1] == 0 && eq[2] >= 5                                # an equal-aspect axis pins the open end
    for bad in ([1, 2, 3], [5], [2, 2], (false, true), ("a", "b"), [0, Inf], (missing, 2))
        @test _pt_err(() -> plot_scatter(1:3, [1.0, 2, 3]; xrange = bad)) isa ArgumentError
    end
end

@testset "plot_scatter: the default legend is placed away from the data" begin
    placement(f) = (l = _lookup(_pt_plot(f).layout, :legend); (_lookup(l, :xanchor), _lookup(l, :yanchor)))
    @test placement(plot_scatter(1:10, (10:-1:1) .^ 2; legend = "falling")) == ("right", "top")
    @test placement(plot_scatter(1:10, (1:10) .^ 2; legend = "rising")) == ("left", "top")
    # The placement follows appended series.
    moved = plot_scatter([0, 10, 5], [0, 0, 10]; mode = "markers", legend = "a")
    @test placement(moved) == ("right", "top")
    plot_scatter!(moved, [10], [10]; mode = "markers", legend = "b")
    @test placement(moved) == ("left", "top")
    # A position the user chose stays.
    user = plot_scatter(1:10, (1:10) .^ 2; legend = "rising")
    set_legend!(user; position = :bottomright)
    plot_scatter!(user, 1:10, 100 .- (1:10) .^ 2; legend = "falling")
    @test placement(user) == ("right", "bottom")
    # A shared raw trace does not share layout ownership with another Plot.
    original = plot_scatter([0, 10, 5], [0, 0, 10]; mode = "markers", legend = "a")
    borrowed = Plot(copy(original.data), deepcopy(original.layout))
    @test original.data[1] === borrowed.data[1]
    set_legend!(borrowed; position = :bottomleft, dedupe = false)
    plot_scatter!(original, [10], [10]; mode = "markers", legend = "b")
    @test placement(original) == ("left", "top")
    @test placement(borrowed) == ("left", "bottom")
    empty_plot = Plot()
    set_legend!(empty_plot; position = :topright, dedupe = false)
    plot_scatter!(empty_plot, 1:10, (1:10) .^ 2; legend = "rising")
    @test placement(empty_plot) == ("right", "top")

    # After zooming, a failed live append must preserve the old automatic
    # position's ownership so the retry can still move it.
    function zoomed_markers()
        fig = plot_scatter([0, 10, 5], [0, 0, 10]; mode = "markers", legend = "a")
        xrange!(fig, (0, 5.15))
        return fig
    end
    control = zoomed_markers()
    plot_scatter!(control, [5], [10]; mode = "markers", legend = "b")
    @test placement(control) == ("left", "top")
    live_model = zoomed_markers()
    @test placement(live_model) == ("right", "top")
    failure = ErrorException("legend renderer failed")
    fail_next = Ref(true)
    function render_live(_, _)
        fail_next[] || return "ok"
        fail_next[] = false
        throw(failure)
    end
    backend = (isopen = w -> true, close = w -> nothing, run = render_live)
    resources = PlotlySupply._SyncPlotResources(nothing, backend)
    live = SyncPlot(live_model, nothing, :pt_window, "pt-div", resources)
    before = _pt_snapshot(live_model)
    @test _pt_err(() -> plot_scatter!(live, [5], [10]; mode = "markers", legend = "b")) === failure
    @test _pt_snapshot(live_model) == before
    plot_scatter!(live, [5], [10]; mode = "markers", legend = "b")
    @test placement(live_model) == placement(control)
end

@testset "plot_scatter!, plot! and the style cycle" begin
    p = plot_scatter(1:3, [1, 2, 3]; grid = false)
    @test plot_scatter!(p, 1:3, [3, 2, 1]; legend = "b") === nothing
    @test plot!(p, [5, 6]; mode = "markers") === nothing
    @test length(p.data) == 3 && p.data[2][:name] == "b" && p.data[3][:mode] == "markers"
    @test _lookup(p.layout, :xaxis, :showgrid) === false           # grid = nothing leaves it
    plot_scatter!(p, 1:3, [1, 1, 1]; grid = true)
    @test _lookup(p.layout, :xaxis, :showgrid) === true
    @test startswith(_pt_msg(() -> plot!(p, 1:3, [1.0])), "plot!:")

    # Twin y axis: created once, reused, with its own scale and range.
    tw = plot_scatter(1:3, [1, 2, 3]; ylabel = "left")
    plot_scatter!(tw, 1:3, [10, 100, 1000]; secondary_y = true, ylabel = "right", yscale = "log", yrange = [1, 1000])
    plot_stem!(tw, 1:3, [5, 50, 500]; secondary_y = true)
    y2 = _pt_axis(tw, :yaxis2)
    @test all(t[:yaxis] == "y2" for t in tw.data[2:end]) && !haskey(tw.layout.fields, :yaxis3)
    @test _lookup(y2, :overlaying) == "y" && _lookup(y2, :side) == "right" && _lookup(y2, :type) == "log"
    @test _lookup(y2, :range) ≈ [0.0, 3.0] && _lookup(y2, :title, :text) == "right"
    @test _lookup(tw.layout, :yaxis, :title, :text) == "left" && _axis_type(tw, :yaxis) != "log"

    # The active style's cycle styles unset keywords; explicit ones win.
    f = with_style(:default; cycle = :dash_marker) do
        g = plot_scatter([[1, 2, 3], [3, 2, 1]])
        plot_scatter!(g, [1, 2, 3]; dash = "longdash")
        g
    end
    @test [_lookup(t, :line, :dash) for t in f.data] == ["solid", "dash", "longdash"]
    @test _marker_symbols(f.data[1:2]) == ["circle", "square"]
    @test all(!haskey(t.fields, :line) for t in plot_scatter([[1, 2, 3], [3, 2, 1]]).data)
end

@testset "plot_stem" begin
    y = [1.0, -2.0, 3.0]
    f = plot_stem(1:3, y; baseline = -0.5, color = "crimson", marker_symbol = "s", marker_size = 9.5, linewidth = 2, legend = "s")
    heads, stems = _stem_parts(f)
    @test f.data[1] === stems[1]                                   # stems drawn below the heads
    @test heads[1][:y] === y && heads[1][:name] == "s"
    @test stems[1][:y][1:6] == [-0.5, 1.0, nothing, -0.5, -2.0, nothing]
    @test stems[1][:x][1:3] == [1, 1, nothing]
    @test _pt_line_color(stems[1]) == "crimson" && _lookup(stems[1], :line, :width) == 2
    @test _marker_symbols(heads) == ["square"] && _marker_sizes(heads) == [9.5]
    @test stems[1][:legendgroup] == heads[1][:legendgroup] && stems[1][:showlegend] === false
    plain = plot_stem(y)
    @test _pt_line_color(plain.data[1]) == "black"                 # thin black stems by default
    @test !any(PlotlySupply._trace_will_showlegend, plain.data)    # unnamed: no legend entry
    # Several series: one legend group per series, unique across appends.
    g = plot_stem([randn(5), randn(5)]; legend = ["a", "b"])
    plot_stem!(g, 0:4, randn(5); legend = "c")
    groups = unique(t[:legendgroup] for t in g.data)
    @test length(g.data) == 6 && length(groups) == 3
    for bad in ((; baseline = Inf), (; marker_symbol = "nope"), (; linewidth = -1))
        @test _pt_err(() -> plot_stem(1:3, y; bad...)) isa ArgumentError
    end
    # Stems take the ink of the figure's template, also in a SubplotFigure
    # cell (whose traces are built in a scratch figure without a template).
    stem_ink(p) = [_pt_line_color(t) for t in p.data if get(t.fields, :hoverinfo, nothing) == "skip"]
    dark = plot_scatter(1:3, y)
    set_template!(dark, :plotly_dark)
    plot_stem!(dark, 1:3, y)
    ink = PlotlySupply._style_ink(dark)
    @test ink == "#f2f5fa" && stem_ink(dark) == [ink]
    sf = subplots(1, 2; sync = false)
    set_template!(sf, :plotly_dark)
    plot_stem!(sf, 1:3, y; row = 1, col = 2)
    @test stem_ink(sf.plot) == [ink]
    light = subplots(1, 1; sync = false)
    plot_stem!(light, 1:3, y)
    @test stem_ink(light.plot) == ["black"]
end

@testset "plot_area" begin
    f = plot_area(1:3, [1.0, 2.0, 3.0]; stack = true, legend = "a")
    plot_area!(f, 1:3, [1.0, 1.0, 1.0]; stack = true, legend = "b")
    @test all(t[:stackgroup] == "one" for t in f.data) && !haskey(f.data[1].fields, :fill)
    g = plot_area(1:3, [1.0, 2.0, 3.0]; hatch = "//", color = :teal)
    @test g.data[1][:fill] == "tozeroy" && haskey(g.data[1].fields, :fillpattern) && _pt_line_color(g.data[1]) == "teal"
    _test_log_axes(plot_area(1:3, [1, 10, 100]; yscale = "log", xscale = "log"); x = true, y = true)
    # A gap cannot be filled: an error, also when stacked.
    @test occursin("has a gap", _pt_msg(() -> plot_area(1:5, [1.0, 2, NaN, 2, 1])))
    @test occursin("of series 2", _pt_msg(() -> plot_area(1:3, [[1.0, 2, 3], [1.0, missing, 3]]; stack = true)))
    @test occursin("`x` has a gap", _pt_msg(() -> plot_area([1.0, NaN, 3.0], [1, 2, 3])))
    @test occursin("`x` of series 2 has a gap",
        _pt_msg(() -> plot_area([[1, 2, 3], [1, missing, 3]], [[1, 2, 3], [1, 2, 3]]; stack = true)))
    @test _pt_rejects(() -> plot_area!(g, [1.0, Inf, 3.0], [[1, 2, 3], [3, 2, 1]]), g)
    x = [1, nothing, 3]
    @test _pt_wire(plot_scatter(x, [1, 2, 3]).data[1][:x]) == x
    @test _pt_err(() -> plot_area(1:3, [1.0, 2.0, 3.0]; hatch = "?")) isa ArgumentError
end

@testset "plot_scatterpolar" begin
    f = plot_scatterpolar([0, 90, 180], [1, 2, 3]; fill = "toself", direction = "clockwise", rotation = 90,
        thetaunit = "radians", rrange = (0, 3), trange = [0, 180], legend = "p")
    @test f.data[1][:type] == "scatterpolar" && f.data[1][:r] == [1, 2, 3] && f.data[1][:theta] == [0, 90, 180]
    @test f.data[1][:fill] == "toself" && f.data[1][:thetaunit] == "radians"
    polar = _lookup(f.layout, :polar)
    @test _lookup(polar, :angularaxis, :direction) == "clockwise" && _lookup(polar, :angularaxis, :rotation) == 90
    @test _lookup(polar, :radialaxis, :range) == [0, 3] && _lookup(polar, :sector) == [0, 180]
    # Radial tick labels sit off the 0° spoke, at the sector start, or where asked.
    radial_angle(fig) = _lookup(fig.layout, :polar, :radialaxis, :angle)
    @test radial_angle(plot_scatterpolar([0, 90], [1, 2])) != 0
    @test radial_angle(plot_scatterpolar([0, 90], [1, 2]; trange = (90, 180))) == 90
    kept = plot_scatterpolar([0, 90], [1, 2]; rlabel_angle = 135)
    plot_scatterpolar!(kept, [0, 90], [2, 3])
    @test radial_angle(kept) == 135
    # One-sided radial limit.
    @test _lookup(plot_scatterpolar([0, 90, 180], [1.0, 2, 3]; rrange = (0, nothing)).layout,
        :polar, :radialaxis, :autorangeoptions, :minallowed) == 0
    # A new radial range replaces the earlier one of either kind. A two-sided
    # range is written with `autorange = false`: plotly.js autoranges an axis
    # that keeps `autorange = true` beside a range (it drew 0-3 for [0, 5]
    # after a one-sided limit). A one-sided limit drops an earlier range on a
    # Plot. Both also in a SubplotFigure cell, whose polar layout the
    # delegate merges (keys it leaves there are not read by plotly.js).
    @test _lookup(f.layout, :polar, :radialaxis, :autorange) === false
    θ = [0.0, 90, 180]
    cell = subplots(1, 1; sync = false, specs = fill(Spec(kind = "polar"), 1, 1))
    plot_scatterpolar!(cell, θ, [1.0, 2, 3]; rrange = (0, nothing), row = 1, col = 1)
    for (fig, kw) in ((plot_scatterpolar(θ, [1.0, 2, 3]; rrange = (0, nothing)), NamedTuple()), (cell, (row = 1, col = 1)))
        plot_scatterpolar!(fig, θ, [2.0, 4, 6]; rrange = [0, 10], kw...)
        radial = _lookup(_pt_plot(fig).layout, :polar, :radialaxis)
        @test _lookup(radial, :range) == [0, 10] && _lookup(radial, :autorange) === false
        fig isa SubplotFigure || @test !_pt_has(radial, :autorangeoptions)
        plot_scatterpolar!(fig, θ, [2.0, 4, 6]; rrange = (nothing, 8), kw...)
        radial = _lookup(_pt_plot(fig).layout, :polar, :radialaxis)
        @test _lookup(radial, :autorange) === true && _lookup(radial, :autorangeoptions, :maxallowed) == 8
        fig isa SubplotFigure || @test !_pt_has(radial, :range)
    end
    for bad in ((; thetaunit = "grad"), (; direction = "left"), (; rotation = NaN), (; fill = "tozeroy"),
            (; line_shape = "hv"), (; trange = (10, 10)), (; rlabel_angle = NaN), (; rrange = [1]))
        @test _pt_err(() -> plot_scatterpolar([0, 90], [1, 2]; bad...)) isa ArgumentError
    end
end

@testset "scatter family: SubplotFigure cells and insets" begin
    sf = subplots(2, 2; sync = false, specs = [Spec() Spec(kind = "polar"); Spec(secondary_y = true) Spec()])
    @test plot_scatter!(sf, 1:3, [1, 2, 3]; row = 2, col = 1, legend = "left") === sf
    plot_scatter!(sf, 1:3, [30, 20, 10]; row = 2, col = 1, secondary_y = true)
    plot_scatterpolar!(sf, [0, 90, 180], [1, 2, 3]; row = 1, col = 2)
    plot_stem!(sf, 1:3, [1, -1, 2]; row = 2, col = 2, xscale = "log", xrange = (0.5, 10))
    plot_area!(sf, 1:3, [1, 2, 3]; row = 2, col = 2)
    d = sf.plot.data
    @test (d[1][:xaxis], d[1][:yaxis]) == ("x2", "y2") && d[2][:yaxis] == "y3" && d[3][:subplot] == "polar"
    @test all(t[:xaxis] == "x3" && t[:yaxis] == "y4" for t in d[4:end])
    @test _lookup(sf.plot.layout, :xaxis3, :range) ≈ log10.([0.5, 10]) && !_pt_has(sf.plot.layout, :xaxis, :range)
    @test _pt_rejects(() -> plot_scatter!(sf, 1:3, [1, 2]; row = 1, col = 1), sf)
    ins = _pt_inset_sf()
    plot_scatter!(ins, 1:3, [1.0, 10, 100]; inset = 1, yscale = "log", xlabel = "ix")
    @test ins.plot.data[1][:xaxis] == "x2" && _lookup(ins.plot.layout, :yaxis2, :type) == "log"
    @test _lookup(ins.plot.layout, :xaxis2, :title, :text) == "ix" && _axis_type(ins, :yaxis) != "log"
    @test _pt_err(() -> plot_scatter!(plot_scatter(1:3, 1:3), 1:3, 1:3; inset = 1)) isa ArgumentError
end

@testset "scatter family: errors are ArgumentErrors raised before any change" begin
    M = [1.0 4.0; 2.0 5.0; 3.0 6.0]
    for call in (() -> plot_scatter([1, 2], [1.0, 2.0, 3.0]), () -> plot_scatter(1:3, M),
            () -> plot_scatter(view(M, :, 1:2)), () -> plot_scatter([1 + 2im, 3 + 4im]),
            () -> plot_scatter(Any[[1.0, 2.0], 3.0]), () -> plot_stem([1, 2], [1.0, 2, 3]),
            () -> plot_area(1:3, M), () -> plot_scatterpolar([0, 90], [1.0, 2, 3]),
            () -> plot_scatter(1:3, 1:3; mode = "lnes"), () -> plot_scatter(1:3, 1:3; opacity = 1.5),
            () -> plot_scatter(1:3, 1:3; colour = "red"), () -> plot_scatter(1:3, 1:3; width = -1))
        @test _pt_err(call) isa ArgumentError
    end
    @test occursin("eachcol", _pt_msg(() -> plot_scatter(1:3, M)))
    @test occursin("plot_complex", _pt_msg(() -> plot_scatter([1 + 2im, 3 + 4im])))
    for (mutate!, args) in ((plot_scatter!, (1:3, [1, 2, 3])), (plot_stem!, (1:3, [1, 2, 3])),
            (plot_area!, (1:3, [1, 2, 3])), (plot_scatterpolar!, ([0, 90, 180], [1, 2, 3])), (plot!, (1:3, [1, 2, 3])))
        # A polar trace joins a polar figure only.
        p = mutate! === plot_scatterpolar! ? plot_scatterpolar([0, 90, 180], [1, 2, 3]) : plot_scatter(1:3, [1, 2, 3])
        @test _pt_rejects(() -> mutate!(p, args[1], [1.0]), p)
        @test _pt_rejects(() -> mutate!(p, args...; show = true), p)
        @test _pt_rejects(() -> mutate!(p, args...; colour = "red"), p)
        @test _pt_rejects(() -> mutate!(p, args...; row = 2), p)
        @test mutate!(p, args...; row = nothing, col = nothing) === nothing
    end
    q = plot_scatter(1:3, [1, 2, 3])
    @test _pt_rejects(() -> plot_scatter!(q, 1:3, [1, 2, 3]; secondary_y = true, yscale = "log", yrange = [0, 10]), q)
    @test _pt_rejects(() -> plot_scatter!(q, 1:3, [1, 2, 3]; yscale = "log", yticks = [-1, 1]), q)
    @test _pt_rejects(() -> plot_scatter!(q, 1:3, [1, 2, 3]; fillcolor = "nope"), q)
end

@testset "secondary_xaxis!: a second label row below the axis" begin
    f = plot_scatter([1.0, 2, 3, 5, 6], [1.0, 2, 3, 2, 1]; mode = "markers")
    secondary_xaxis!(f, identity, identity; side = :bottom, ticks = [2, 5.5], ticklabels = ["g1", "g2"], title = "groups")
    row = _pt_axis(f, :xaxis2)
    @test _lookup(row, :side) == "bottom" && _lookup(row, :overlaying) == "x" && _lookup(row, :matches) == "x"
    @test _lookup(row, :tickvals) == [2.0, 5.5] && _lookup(row, :ticktext) == ["<br>g1", "<br>g2"]
    @test _lookup(row, :title, :text) == "groups"
    t = plot_scatter([1.0, 2], [1.0, 2])
    relayout!(t; xaxis_side = "top")
    @test _pt_rejects(() -> secondary_xaxis!(t, identity, identity; side = :top), t)
end

# ─── stats family ───────────────────────────────────────────────────────────

@testset "plot_bar" begin
    values = [3.0, 5.0, 2.0]
    v = plot_bar(values)
    @test collect(v.data[1][:x]) == [0, 1, 2] && v.data[1][:y] == values && !haskey(v.data[1].fields, :orientation)
    h = plot_bar(values; orientation = "h")
    @test h.data[1][:x] == values && collect(h.data[1][:y]) == [0, 1, 2] && h.data[1][:orientation] == "h"
    # The two-argument horizontal form is plotly's: x holds the values.
    p = plot_bar([3, 2, 4], ["a", "b", "c"]; orientation = "h")
    @test p.data[1][:x] == [3, 2, 4] && p.data[1][:y] == ["a", "b", "c"]
    @test length(plot_bar([1:3, 1:5]).data) == 2                    # ragged series

    f = plot_bar(["a", "b"], [[1.0, 2.0], [3.0, 4.0]]; text = [["low", "\$\\alpha\$"], [3, missing]], textposition = "outside",
        texttemplate = "%{y:.1f}", base = [0.5, 1], opacity = 0.8, hatch = ["//", "x"], error_y = ([0.1, 0.2], [0.3, 0.4]),
        color = [:red, "blue"], barmode = "stack", bargap = 0.4, bargroupgap = 0.1)
    t1, t2 = f.data
    @test t1[:text] == ["low", "α"] && t2[:text] == Any[3, ""] && t1[:textposition] == "outside"
    @test t1[:texttemplate] == "%{y:.1f}" && t1[:base] == [0.5, 1.0] && t1[:opacity] == 0.8
    @test _lookup(t1, :marker, :pattern, :shape) == "/" && _lookup(t2, :marker, :pattern, :shape) == "x"
    @test _lookup(t1, :marker, :color) == "red" && _lookup(t2, :marker, :color) == "blue"
    @test _lookup(t1, :error_y, :array) == [0.3, 0.4] && _lookup(t1, :error_y, :arrayminus) == [0.1, 0.2]
    @test _lookup(f.layout, :barmode) == "stack" && _lookup(f.layout, :bargap) == 0.4 && _lookup(f.layout, :bargroupgap) == 0.1
    @test _lookup(plot_bar([3.0, 5.0], ["a", "b"]; orientation = "h", error_x = [0.5, 0.25]).data[1], :error_x, :array) == [0.5, 0.25]

    # Per-bar colours, hatches and widths.
    @test _lookup(plot_bar(["a", "b", "c"], values; color = ["grey", "steelblue", "grey"]).data[1], :marker, :color) ==
        ["grey", "steelblue", "grey"]
    @test _lookup(plot_bar(["a", "b"], [1.0, 2]; color = ["0.2", _PT_Colors.RGB(0, 0, 1)]).data[1], :marker, :color) == ["#333333", "#0000FF"]
    @test _lookup(plot_bar([1.0, 2, 3]; hatch = ["/", "", "x"]).data[1], :marker, :pattern, :shape) == ["/", "", "x"]
    @test plot_bar([1.0, 2, 3]; barwidth = [0.1, 0.2, 0.3]).data[1][:width] == [0.1, 0.2, 0.3]
    days = _PT_Dates.Date(2024, 1, 1) .+ _PT_Dates.Day.(0:9)
    @test plot_bar(days, 1:10; barwidth = 0.8).data[1][:width] == 0.8 * 86_400_000   # days on a date axis
    for gap in (missing, nothing, NaN, Inf, -Inf)
        @test plot_bar([gap; days], 1:11; barwidth = 0.8).data[1][:width] == 0.8 * 86_400_000
    end
    @test plot_bar(_PT_Dates.DateTime.(days), 1:10; barwidth = 0.8).data[1][:width] == 0.8 * 86_400_000
    years = ["2024", "2025", "2026"]
    @test plot_bar(years, 1:3; barwidth = 0.8).data[1][:width] == 0.8
    @test plot_bar(years, 1:3; xscale = "date", barwidth = 0.8).data[1][:width] == 0.8 * 86_400_000
    date_scale = plot_bar([0, 86_400_000], [1, 2]; xscale = "date", barwidth = 0.8)
    @test date_scale.data[1][:width] == 0.8 * 86_400_000
    plot_bar!(date_scale, [1, 2], [1, 2]; xscale = "linear", barwidth = 0.8)
    @test _axis_type(date_scale, :xaxis) == "linear" && date_scale.data[end][:width] == 0.8

    tw = plot_scatter([1, 2], [3, 4])
    @test _pt_rejects(() -> plot_bar!(tw, [1, 2], [1, 2]; orientation = "h", secondary_y = true,
        yscale = "log", yrange = (0, 2)), tw)
    @test !haskey(tw.layout.fields, :yaxis2)
    plot_bar!(tw, [1, 2], days[1:2]; orientation = "h", secondary_y = true, barwidth = [0.8, 0.5])
    @test tw.data[end][:yaxis] == "y2" && tw.data[end][:width] == [0.8, 0.5] .* 86_400_000
    plot_bar!(tw, [2, 3], days[1:2]; orientation = "h", secondary_y = true, barwidth = 0.25)
    @test tw.data[end][:yaxis] == "y2" && tw.data[end][:width] == 0.25 * 86_400_000
    tw = plot_scatter([1, 2], [3, 4])
    plot_bar!(tw, [1, 2]; orientation = "h", secondary_y = true)
    @test tw.data[end][:yaxis] == "y2" && !haskey(tw.data[end].fields, :width)

    # An earlier trace establishes the type of an undeclared position axis.
    dates = _PT_Dates.DateTime.(days[1:2])
    epoch_ms = 1000 .* _PT_Dates.datetime2unix.(dates)
    fig = plot_scatter(dates, [1, 2])
    plot_bar!(fig, epoch_ms, [3, 4]; barwidth = 0.8)
    @test fig.data[end][:width] == 0.8 * 86_400_000
    plot_bar!(fig, epoch_ms, [3, 4]; xscale = "linear", barwidth = 0.8)
    @test fig.data[end][:width] == 0.8

    fig = plot_scatter([1, 2], [1, 2])
    plot_scatter!(fig, [1, 2], dates; secondary_y = true)
    plot_bar!(fig, [3, 4], epoch_ms; secondary_y = true, orientation = "h", barwidth = 0.8)
    @test fig.data[end][:yaxis] == "y2" && fig.data[end][:width] == 0.8 * 86_400_000

    grid = subplots(1, 2; sync = false, specs = [Spec() Spec(secondary_y = true)])
    plot_scatter!(grid, [1, 2], [2, 3]; row = 1, col = 1)
    plot_scatter!(grid, dates, [1, 2]; row = 1, col = 2)
    plot_bar!(grid, epoch_ms, [3, 4]; row = 1, col = 2, secondary_y = true, barwidth = 0.8)
    @test grid.plot.data[end][:xaxis] == "x2" && grid.plot.data[end][:width] == 0.8 * 86_400_000
    plot_bar!(grid, [1, 2], [3, 4]; row = 1, col = 1, barwidth = 0.8)
    @test grid.plot.data[end][:width] == 0.8

    mixed = plot_scatter([dates[1], 2], [1, 2])
    plot_bar!(mixed, [1, 2], [3, 4]; barwidth = 0.8)
    @test mixed.data[end][:width] == 0.8

    # Log value axis: data-unit range and ticks; outside labels get room.
    lg = plot_bar([1, 2, 3], [[0.045, 0.11, 0.32], [0.038, 0.07, 0.15]]; yscale = "log", yrange = (0.03, 0.5), yticks = [0.03, 0.1, 0.4])
    @test _lookup(lg.layout, :yaxis, :range) ≈ log10.([0.03, 0.5]) && _lookup(lg.layout, :yaxis, :tickvals) == [0.03, 0.1, 0.4]
    _test_log_axes(lg; x = false, y = true)
    room = plot_bar(["a", "b", "c"], [3, 2, 5]; text = ["3", "2", "5"], textposition = "outside")
    @test only(_lookup(room.layout, :yaxis, :autorangeoptions, :include)) > 5

    for bad in ((; text = ["one"]), (; textposition = "top"), (; base = [0, Inf]), (; opacity = 1.5), (; hatch = "o"),
            (; error_y = [0.1]), (; barmode = "stacked"), (; color = ["red", "blue", "green"]), (; barwidth = 0), (; bargap = 1.5),
            (; orientation = "horizontal"), (; text = "\$x"))
        @test _pt_err(() -> plot_bar([1, 2]; bad...)) isa ArgumentError
    end
end

@testset "plot_histogram" begin
    a, b = randn(200), 0.1 .* randn(200)
    o = plot_histogram([a, b]; nbinsx = 20)
    @test _lookup(o.layout, :barmode) == "overlay" && all(t[:opacity] == 0.6 for t in o.data)
    @test o.data[1][:bingroup] == o.data[2][:bingroup] && o.data[1][:nbinsx] == 20
    @test !haskey(plot_histogram(randn(50)).data[1].fields, :opacity)
    st = plot_histogram([randn(20), randn(20)]; barmode = "stack")
    @test _lookup(st.layout, :barmode) == "stack" && !haskey(st.data[1].fields, :opacity)

    # Explicit bins are counted in Julia; the last bin is closed.
    data = [1.0, 2, 2, 3, 3, 3, 4, 4, 4, 4]
    eb = plot_histogram(data; bins = (1, 4, 1))
    @test eb.data[1][:x] == [1.0, 2.0, 3.0] && eb.data[1][:y] == [1.0, 2.0, 7.0]
    @test plot_histogram(data; bins = (1, 4, 1), histnorm = "probability").data[1][:y] ≈ [0.1, 0.2, 0.7]
    cu = plot_histogram(collect(range(-3, 3; length = 100)); bins = (-4, 5, 0.5), cumulative = true, histnorm = "probability", hatch = "//", color = "red")
    @test issorted(cu.data[1][:y]) && last(cu.data[1][:y]) ≈ 1
    @test _lookup(cu.data[1], :marker, :pattern, :shape) == "/" && _lookup(cu.data[1], :marker, :color) == "red"
    s = randn(100)
    hz = plot_histogram(s; orientation = "h", nbinsx = 10)
    @test hz.data[1][:y] == s && hz.data[1][:orientation] == "h" && hz.data[1][:nbinsy] == 10

    # A log binning axis: equal-width bins in decades, binned in Julia.
    ld = exp.(randn(2000))
    lt = plot_histogram(ld; xscale = "log").data[1]
    left, right = lt[:x], lt[:x] .+ lt[:width]
    @test lt[:type] == "bar" && sum(lt[:y]) == 2000 && right[1:(end - 1)] ≈ left[2:end]
    @test all(isapprox.(diff(log10.(left)), log10(right[1] / left[1]); atol = 1e-9))
    @test first(left) <= minimum(ld) && last(right) >= maximum(ld)
    dens = plot_histogram(ld; xscale = "log", histnorm = "probability density").data[1]
    @test sum(dens[:y] .* dens[:width]) ≈ 1
    @test sum(plot_histogram([-1.0, 0.0, 1.0, 2.0, 30.0]; xscale = "log").data[1][:y]) == 3   # non-positive samples dropped
    @test plot_histogram(ld; yscale = "log").data[1][:type] == "histogram"                     # a log count axis

    for bad in ((; bins = (0, 1, 0.1), nbinsx = 5), (; bins = (1, 0, 0.1)), (; bins = (0, 1)), (; nbinsx = -1),
            (; histnorm = "count"), (; orientation = "x"), (; opacity = -0.1))
        @test _pt_err(() -> plot_histogram(s; bad...)) isa ArgumentError
    end
    @test _pt_err(() -> plot_histogram([-1.0, 0.0]; xscale = "log")) isa ArgumentError
end

@testset "plot_box and plot_violin" begin
    s = randn(30)
    hb = plot_box(s; orientation = "h")
    @test hb.data[1][:x] == s && hb.data[1][:orientation] == "h"
    b = plot_box(s; boxmean = "sd", notched = true, jitter = 0.3, pointpos = -1.8, points = "all").data[1]
    @test b[:boxmean] == "sd" && b[:notched] === true && b[:jitter] == 0.3 && b[:pointpos] == -1.8 && b[:boxpoints] == "all"
    v = plot_violin(s; box = true, meanline = true, side = "negative", points = true).data[1]
    @test _lookup(v, :box, :visible) === true && _lookup(v, :meanline, :visible) === true
    @test v[:side] == "negative" && v[:points] == "all"
    @test plot_violin([1.0, 10, 100, 1000, 50]; yscale = "log").data[1][:spanmode] == "hard"   # the kernel stays in the data
    # Series with distinct names get their own slots; colliding ones are grouped.
    for (ctor, key) in ((plot_box, :boxmode), (plot_violin, :violinmode))
        @test !haskey(ctor([randn(20), randn(20)]; legend = ["A", "B"]).layout.fields, key)
        @test _lookup(ctor([randn(20), randn(20)]).layout, key) == "group"
    end
    c = plot_box([1.0, 2, 3, 4]; color = "0.35").data[1]
    @test _lookup(c, :marker, :color) == "#595959" && _lookup(c, :line, :color) == "#595959"
    for bad in ((; boxmean = "mean"), (; jitter = 2), (; pointpos = 3), (; points = "none"))
        @test _pt_err(() -> plot_box(s; bad...)) isa ArgumentError
    end
    @test _pt_err(() -> plot_violin(s; side = "left")) isa ArgumentError
end

@testset "plot_histogram2d" begin
    x, y = 1 .+ 9 .* rand(100), rand(100)
    lin = plot_histogram2d(x, y; colorscale = "viridis", crange = (0, 10), showscale = false, colorbar_title = "count",
        colorbar_ticks = [0, 5, 10], colorbar_ticklabels = ["none", "some", "many"]).data[1]
    @test lin[:type] == "histogram2d" && lin[:zmin] == 0 && lin[:zmax] == 10 && lin[:showscale] === false
    @test _lookup(lin, :colorbar, :title, :text) == "count" && _lookup(lin, :colorbar, :ticktext) == ["none", "some", "many"]
    @test lin[:colorscale] isa AbstractVector
    shared = plot_histogram2d(x, y; coloraxis = :shared, crange = (1, 9))
    @test shared.data[1][:coloraxis] == "coloraxis" && _lookup(shared.layout, :coloraxis, :cmax) == 9
    # A math colour-bar title is drawn as an annotation, as for plot_heatmap
    # (plotly.js typesets it rotated over the bar): on the trace's bar, after
    # binning in Julia, on a shared colour axis and when appended.
    appended = plot_scatter(1:3, 1:3)
    plot_histogram2d!(appended, x, y; colorbar_title = L"\rho")
    for (fig, keys) in ((plot_histogram2d(x, y; colorbar_title = L"\rho"), (:data, :colorbar)),
            (plot_histogram2d(x, y; colorbar_title = L"\rho", colornorm = :log), (:data, :colorbar)),
            (plot_histogram2d(x, y; colorbar_title = L"\rho", coloraxis = :shared), (:coloraxis, :colorbar)),
            (appended, (:data, :colorbar)))
        bar_owner = keys[1] === :data ? fig.data[end] : _lookup(fig.layout, keys[1])
        @test any(a -> _lookup(a, :text) == "\$\\rho\$", _lookup(fig.layout, :annotations))
        @test !_pt_has(bar_owner, keys[2], :title)
    end

    # On a log axis the counts are binned in Julia, in decades.
    lg = plot_histogram2d(x, y; xscale = "log", xrange = (1, 100))
    t = lg.data[1]
    @test t[:type] == "heatmap" && sum(sum(r) for r in t[:customdata]) == 100
    @test all(isapprox.(diff(log10.(t[:x])), log10(t[:x][2] / t[:x][1]); atol = 1e-9))
    @test _lookup(lg.layout, :xaxis, :range) ≈ [0.0, 2.0]
    # A log colour norm: empty bins stay blank.
    d = [1.0, 1, 1, 2, 3]
    ln = plot_histogram2d(d, d; colornorm = :log).data[1]
    @test ln[:type] == "heatmap" && ln[:z] == [Any[log10(3), nothing], Any[nothing, log10(2)]]
    @test ln[:customdata] == [Any[3.0, 0.0], Any[0.0, 2.0]]

    for bad in ((; colorscale = "no-such-map"), (; cmid = 1, colornorm = :log), (; colorbar_ticklabels = ["a"]),
            (; coloraxis = "axis7"), (; histnorm = "counts"), (; xscale = "log", xrange = (0, 10)), (; colornorm = :sqrt))
        @test _pt_err(() -> plot_histogram2d(x, y; bad...)) isa ArgumentError
    end
    @test _pt_err(() -> plot_histogram2d(x, y[1:10])) isa ArgumentError
    @test _pt_err(() -> plot_kde([1e308, -1e308, 0])) isa ArgumentError     # a curve beyond the float range
end

@testset "stats family: mutators, cells and styles" begin
    p = plot_scatter(1:3, 1:3; grid = false)
    plot_histogram!(p, [randn(20), randn(20)]; grid = true)
    @test _lookup(p.layout, :barmode) == "overlay" && _lookup(p.layout, :xaxis, :showgrid) === true
    @test plot_bar!(p, [1.0, 2, 3]; orientation = "h", showlegend = [false]) === nothing
    @test p.data[end][:showlegend] === false && collect(p.data[end][:y]) == [0, 1, 2]
    plot_box!(p, randn(10); secondary_y = true, ylabel = "right")
    @test p.data[end][:yaxis] == "y2" && _lookup(p.layout, :yaxis2, :title, :text) == "right"

    sf = subplots(1, 2; sync = false)
    plot_bar!(sf, ["Q1", "Q2"], [[1.0, 2.0], [3.0, 4.0]]; row = 1, col = 1)
    plot_histogram!(sf, [randn(50), randn(50)]; row = 1, col = 2, yticks = [0, 5])
    h1, h2 = sf.plot.data[3], sf.plot.data[4]
    # The two histograms overlay in their cell under the figure-wide "group".
    @test h1[:xaxis] == "x2" && h1[:offsetgroup] == h2[:offsetgroup] && h1[:opacity] == 0.6
    @test _lookup(sf.plot.layout, :yaxis2, :tickvals) == [0, 5] && !_pt_has(sf.plot.layout, :yaxis, :tickvals)
    # A per-cell bar mode that re-arranges the bars of another cell warns.
    @test_logs (:warn, r"figure-wide bar mode") plot_bar!(sf, ["a", "b"], [[1, 2], [3, 4]]; barmode = "stack", row = 1, col = 2)
    @test _lookup(sf.plot.layout, :barmode) == "stack"
    ins = _pt_inset_sf()
    plot_violin!(ins, exp.(randn(20)); inset = 1, yscale = "log")
    @test ins.plot.data[1][:yaxis] == "y2" && _lookup(ins.plot.layout, :yaxis2, :type) == "log"

    # A publication style sets error-bar widths; the default style sets none.
    with_style(:ieee) do
        @test _pt_has(plot_bar(["a", "b"], [1.0, 2]; error_y = [0.1, 0.2]).data[1], :error_y, :thickness)
    end
    @test !_pt_has(plot_bar(["a"], [1.0]; error_y = [0.1]).data[1], :error_y, :thickness)
end

@testset "stats family: errors are ArgumentErrors raised before any change" begin
    M = [1.0 4.0; 2.0 5.0; 3.0 6.0]
    for call in (() -> plot_bar(["a", "b"], [1, 2, 3]), () -> plot_bar(M), () -> plot_histogram(view(M, :, 1:2)),
            () -> plot_box(["a", "b"], [1.0, 2.0, 3.0]), () -> plot_violin([[1.0, 2.0], [1im]]),
            () -> plot_histogram2d(M, M), () -> plot_bar([1 + 2im, 3im]), () -> plot_bar([1, 2]; xrange = (1, 2, 3)),
            () -> plot_box(randn(5); grid = :z), () -> plot_bar([1, 2]; color = "nope"))
        @test _pt_err(call) isa ArgumentError
    end
    @test occursin("eachcol", _pt_msg(() -> plot_bar(M)))
    @test startswith(_pt_msg(() -> plot_bar([1, 2]; colour = "red")), "plot_bar: unsupported keyword argument(s) `colour`")
    for mutate! in (f -> plot_bar!(f, [1, 2]; yrange = (1, 2, 3)), f -> plot_histogram!(f, [randn(5), randn(5)]; bins = (1, 0, 1)),
            f -> plot_box!(f, randn(5); width = -5), f -> plot_violin!(f, randn(5); yscale = "log", yrange = (-1, 1)),
            f -> plot_histogram2d!(f, randn(5), randn(5); colorscale = "nope"), f -> plot_bar!(f, [1, 2]; show = true),
            f -> plot_histogram!(f, randn(5); colour = "red"),
            f -> plot_bar!(f, M), f -> plot_violin!(f, randn(5); inset = 1))
        fig = plot_scatter(1:3, 1:3; title = "keep")
        @test _pt_rejects(() -> mutate!(fig), fig)
        sf = subplots(1, 1; sync = false)
        @test _pt_rejects(() -> mutate!(sf), sf)
    end
    fig = plot_scatter(1:3, 1:3)
    @test _pt_rejects(() -> plot_box!(fig, randn(5); secondary_y = "yes"), fig)
    sf = subplots(1, 1; sync = false)
    @test _pt_rejects(() -> plot_box!(sf, randn(5); secondary_y = "yes"), sf)
    @test _pt_rejects(() -> plot_scatter!(sf, 1:3, 1:3; secondary_y = 1), sf)
    @test _pt_rejects(() -> plot_bar!(sf, [1, 2]; secondary_y = "yes"), sf)
end

# ─── 2-D fields ─────────────────────────────────────────────────────────────

# An asymmetric field on a non-uniform grid: U[ix, iy] = x[ix] + 10 y[iy].
const _PT_X = [0.0, 1.0, 3.0, 6.0]
const _PT_Y = [10.0, 20.0, 40.0]
const _PT_U = [xi + 10 * yi for xi in _PT_X, yi in _PT_Y]
const _PT_G = [Float64(i + 10j) for i in 1:4, j in 1:3]

@testset "plot_heatmap: orientation, shapes and data forms" begin
    x, y, U = _PT_X, _PT_Y, _PT_U
    _test_field_trace(plot_heatmap(x, y, U).data[1], "heatmap", x, y, U)
    z = _pt_wire(plot_heatmap(x, y, U).data[1])["z"]
    @test all(z[ix][iy] == x[ix] + 10 * y[iy] for ix in 1:4, iy in 1:3)
    @test plot_heatmap([0.0, 1, 2, 4, 8], [0.0, 1, 3, 9], U) isa Plot          # cell edges
    @test collect(plot_heatmap(U).data[1][:x]) == 0:3                          # implicit 0-based axes
    @test collect(plot_heatmap(U; xscale = "log").data[1][:x]) == 1:4          # ... 1-based on a log axis
    @test _pt_wire(plot_heatmap(view(U, 1:3, :)).data[1])["z"][3] == U[3, :]
    @test _pt_wire(plot_heatmap(y, x, U').data[1])["z"][2] == U[:, 2]
    @test _pt_wire(plot_heatmap(Union{Missing, Float64}[1.0 missing; NaN 4.0]).data[1])["z"] == [[1.0, nothing], [nothing, 4.0]]
    @test _pt_wire(plot_heatmap([true false; false true; true true]).data[1])["z"] == [[1, 0], [0, 1], [1, 1]]
    @test plot_heatmap(["a", "b", "c", "d"], ["p", "q", "r"], U).data[1][:x] == ["a", "b", "c", "d"]
    # Wrong shapes point at the fix.
    msg = _pt_msg(() -> plot_heatmap(x, y, permutedims(U)))
    @test occursin("(length(x), length(y)) = (4, 3)", msg) && occursin("permutedims(U)", msg)
    @test occursin("meshgrid", _pt_msg(() -> plot_heatmap([xi for xi in x, yi in y], [yi for xi in x, yi in y], U)))
    @test occursin("abs.(U)", _pt_msg(() -> plot_heatmap(x, y, complex.(U))))
    @test occursin("positive", _pt_msg(() -> plot_heatmap(x, y, U; xscale = "log")))
    for bad in (() -> plot_heatmap([0.0, NaN, 1.0, 2.0], y, U), () -> plot_heatmap(x, y, rand(4, 3, 2)),
            () -> plot_heatmap(x, y, Any[1 2 3; "a" 2 3; 1 2 3; 1 2 3]))
        @test _pt_err(bad) isa ArgumentError
    end
end

@testset "plot_heatmap: colour mapping, colour bar, text and orientation keywords" begin
    x, y, U = _PT_X, _PT_Y, _PT_U
    cs = plot_heatmap(x, y, U; colorscale = "Viridis").data[1][:colorscale]
    @test uppercase(cs[1][2]) == "#440154" && uppercase(cs[end][2]) == "#FDE725"
    @test haskey(plot_heatmap(U; colorscale = "plasma").data[1].fields, :colorscale)
    t = _pt_wire(plot_heatmap(x, y, U; crange = (0, 500)).data[1])
    @test t["zmin"] == 0 && t["zmax"] == 500
    @test _pt_wire(plot_heatmap(x, y, U; zrange = [0, 500]).data[1])["zmax"] == 500   # an alias of crange
    @test occursin("alias", _pt_msg(() -> plot_heatmap(x, y, U; zrange = [0, 1], crange = [0, 2])))
    @test _pt_wire(plot_heatmap(x, y, U; cmid = 0).data[1])["zmid"] == 0
    # Log norm: log10 values, raw values in the hover, decade ticks.
    L = [10.0^(ix + iy) for ix in 1:4, iy in 1:3]
    lt = _pt_wire(plot_heatmap(x, y, L; colornorm = :log).data[1])
    @test lt["z"][2][3] ≈ 5.0 && lt["customdata"][3][2] ≈ 1e5 && "10<sup>3</sup>" in lt["colorbar"]["ticktext"]
    # Discrete levels: a stepped colour scale.
    dt = _pt_wire(plot_heatmap(x, y, U; levels = [0, 100, 200, 500]).data[1])
    @test dt["zmin"] == 0 && dt["zmax"] == 500 && dt["colorbar"]["tickvals"] == [0, 100, 200, 500] && length(dt["colorscale"]) == 6
    bt = _pt_wire(plot_heatmap(x, y, U; showscale = false, colorbar_title = "E", colorbar_title_side = :right,
        colorbar_ticks = [0, 250], colorbar_ticklabels = ["lo", "hi"]).data[1])
    @test bt["showscale"] == false && bt["colorbar"]["title"]["text"] == "E" && bt["colorbar"]["title"]["side"] == "right"
    @test bt["colorbar"]["tickvals"] == [0, 250] && bt["colorbar"]["ticktext"] == ["lo", "hi"]
    # A math colour-bar title is drawn as an annotation.
    mt = plot_heatmap(U; colorbar_title = L"\alpha")
    @test any(a -> _lookup(a, :text) == "\$\\alpha\$", _lookup(mt.layout, :annotations))
    @test !_pt_has(mt.data[1], :colorbar, :title)
    sh = plot_heatmap(x, y, U; coloraxis = :shared, crange = (0, 500))
    plot_heatmap!(sh, x, y, 2 .* U; coloraxis = :shared)
    @test all(t[:coloraxis] == "coloraxis" for t in sh.data) && _lookup(sh.layout, :coloraxis, :cmax) == 500
    # A log colour axis shared by several calls keeps decade ticks over its
    # whole range (each call wrote ticks over its own data, so a narrow last
    # call left "10", "16" on a bar of six decades): in either order, in
    # SubplotFigure cells, for a 2-D histogram binned in Julia and within
    # explicit limits; ticks a call gives stay.
    wide = [10.0^(ix + iy) for ix in 0:3, iy in 0:3]       # 1 .. 1e6
    narrow = [10.0 + ix + iy for ix in 0:3, iy in 0:3]     # 10 .. 16
    decades(top) = (collect(0.0:top), [k == 0 ? "1" : k == 1 ? "10" : "10<sup>$(k)</sup>" for k in 0:top])
    log_bar(fig) = (b = (_pt_plot(fig).layout, :coloraxis, :colorbar);
        (collect(Float64, _lookup(b..., :tickvals)), collect(_lookup(b..., :ticktext))))
    for (first_z, second_z) in ((wide, narrow), (narrow, wide))
        f = plot_heatmap(0:3, 0:3, first_z; colornorm = :log, coloraxis = :shared)
        plot_heatmap!(f, 5:8, 0:3, second_z; colornorm = :log, coloraxis = :shared)
        @test log_bar(f) == decades(6)
        cells = subplots(1, 2; sync = false)
        plot_heatmap!(cells, 0:3, 0:3, first_z; row = 1, col = 1, colornorm = :log, coloraxis = :shared)
        plot_heatmap!(cells, 0:3, 0:3, second_z; row = 1, col = 2, colornorm = :log, coloraxis = :shared)
        @test log_bar(cells) == decades(6)
    end
    counts = plot_heatmap(0:3, 0:3, wide; colornorm = :log, coloraxis = :shared)
    plot_histogram2d!(counts, collect(range(10, 11; length = 200)), collect(range(0, 1; length = 200));
        colornorm = :log, coloraxis = :shared)
    @test log_bar(counts) == decades(6)
    limited = plot_heatmap(0:3, 0:3, wide; colornorm = :log, coloraxis = :shared, crange = (1, 1e4))
    plot_heatmap!(limited, 5:8, 0:3, narrow; colornorm = :log, coloraxis = :shared)
    @test log_bar(limited) == decades(4)
    own = plot_heatmap(0:3, 0:3, wide; colornorm = :log, coloraxis = :shared)
    plot_heatmap!(own, 5:8, 0:3, narrow; colornorm = :log, coloraxis = :shared, colorbar_ticks = [10, 15])
    @test log_bar(own)[1] == log10.([10, 15])

    T = ["ix$(ix)iy$(iy)" for ix in 1:4, iy in 1:3]
    tt = _pt_wire(plot_heatmap(x, y, U; text = T, textsize = 9).data[1])
    @test all(tt["text"][iy][ix] == T[ix, iy] for ix in 1:4, iy in 1:3) && tt["texttemplate"] == "%{text}" && tt["textfont"]["size"] == 9
    @test plot_heatmap(x, y, U; texttemplate = "%{z:.1f}").data[1][:texttemplate] == "%{z:.1f}"
    @test _lookup(plot_heatmap(x, y, U; origin = :upper).layout, :yaxis, :autorange) == "reversed"
    @test _lookup(plot_heatmap(x, y, U; origin = :upper, yrange = (10, 40)).layout, :yaxis, :range) == [40, 10]
    g = _pt_wire(plot_heatmap(x, y, U; xgap = 1, ygap = 2).data[1])
    @test g["xgap"] == 1 && g["ygap"] == 2
    @test plot_heatmap(U; interpolation = :bilinear).data[1][:zsmooth] == "best"
    @test !haskey(plot_heatmap(U).data[1].fields, :zsmooth)
    for bad in ((; colorscale = "NoSuchMap"), (; crange = [2, 1]), (; colornorm = :sqrt), (; colorbar_ticklabels = ["a"]),
            (; coloraxis = "axis9"), (; colorbar_title_side = :left), (; text = fill("a", 3, 4)), (; origin = :middle),
            (; xgap = -1), (; interpolation = :cubic), (; tight = 1))
        @test _pt_err(() -> plot_heatmap(x, y, U; bad...)) isa ArgumentError
    end
end

@testset "fields: axes, ranges and the settled view" begin
    x, y, U = _PT_X, _PT_Y, _PT_U
    f = plot_heatmap(x, y, U; title = "T", xlabel = "\$x\$ (m)", ylabel = "y", xrange = [0, 6], yrange = (10, 40),
        xticks = [0, 3, 6], xticklabels = ["a", "b", "c"], ytickformat = ".1f", width = 600, height = 400, fontsize = 14,
        equalar = true, grid = false)
    _test_cartesian_options(f; title = "T", xrange = [0, 6], yrange = [10, 40], width = 600, height = 400, fontsize = 14, showgrid = false)
    @test _lookup(f.layout, :xaxis, :ticktext) == ["a", "b", "c"] && _lookup(f.layout, :yaxis, :tickformat) == ".1f"
    @test _lookup(f.layout, :yaxis, :scaleanchor) == "x"
    # The view of a field is the field itself: its cell edges, pinned when the
    # aspect is locked; a later trace outside it widens the view.
    G = _PT_G
    pinned = plot_heatmap(G; equalar = true)
    @test _lookup(pinned.layout, :xaxis, :range) == [-0.5, 3.5] && _lookup(pinned.layout, :xaxis, :autorange) === false
    plot_scatter!(pinned, [10.0], [1.0]; mode = "markers")
    widened = _lookup(pinned.layout, :xaxis, :range)
    @test widened[1] == -0.5 && widened[2] > 10
    fixed = plot_heatmap(G; xrange = (1, 3))
    plot_scatter!(fixed, [10.0], [1.0]; mode = "markers")
    @test _lookup(fixed.layout, :xaxis, :range) == [1, 3]                       # the user's range stays
    # A settled figure: finalizing it again changes nothing.
    @test PlotlySupply._finalize_figure!(pinned) == false
    # Range keywords: data units on a log axis, one-sided limits, dates.
    @test _lookup(plot_heatmap([1.0, 10.0, 100.0], [1.0, 2.0], rand(3, 2); xscale = "log", xrange = (1, 1000)).layout,
        :xaxis, :range) == [0.0, 3.0]
    @test _pt_limit(plot_heatmap(G; xrange = (nothing, 3)), :xaxis) == (true, nothing, 3)
    @test _pt_limit(plot_heatmap(G; origin = :upper, yrange = (0.5, nothing)), :yaxis) == ("reversed", nothing, 0.5)
    @test _pt_limit(plot_heatmap(0:9, 0:4, rand(10, 5); equalar = true, xrange = (2, nothing)), :xaxis) == (:pinned, [2.0, 9.5])
    D = _PT_Dates
    days = collect(D.Date(2024, 1, 1):D.Day(1):D.Date(2024, 1, 10))
    dd = plot_heatmap(days, 1:3, rand(10, 3); xrange = (D.Date(2024, 1, 3), D.Date(2024, 1, 6)), xticks = [D.Date(2024, 1, 4)])
    @test collect(_lookup(dd.layout, :xaxis, :range)) == [D.Date(2024, 1, 3), D.Date(2024, 1, 6)]
    @test _lookup(dd.layout, :xaxis, :tickvals) == ["2024-01-04"]
    @test _pt_limit(plot_contour(days, 1:3, rand(10, 3); xrange = (D.Date(2024, 1, 3), nothing)), :xaxis) == (true, 1704240000000, nothing)
    for bad in ([1], [2, 2], (true, false), (missing, 2), (Inf, nothing), (10, nothing))
        @test _pt_err(() -> plot_heatmap(G; xrange = bad)) isa ArgumentError
    end
    @test _pt_err(() -> plot_heatmap([1.0, 10.0], [1.0, 2.0], rand(2, 2); xscale = "log", xrange = (0, 10))) isa ArgumentError
end

@testset "plot_contour" begin
    x, y, U = _PT_X, _PT_Y, _PT_U
    _test_field_trace(plot_contour(x, y, U).data[1], "contour", x, y, U)
    u = _pt_wire(plot_contour(x, y, U; levels = 100:100:400).data[1])
    @test u["autocontour"] == false && u["contours"]["start"] == 100 && u["contours"]["end"] == 400 && u["contours"]["size"] ≈ 100
    @test plot_contour(x, y, U; levels = 7).data[1][:ncontours] == 7
    @test plot_contour(x, y, U; ncontours = 5).data[1][:ncontours] == 5
    # Uneven filled levels: one band per interval, in distinct colours, and a
    # colour bar with ticks at the levels.
    f = plot_contour(x, y, U; levels = [100, 150, 300, 500], colorbar_title = "b")
    bands = [_pt_wire(t) for t in _pt_traces(f, "contour")]
    @test [(b["contours"]["operation"], b["contours"]["value"]) for b in bands] ==
        [(">", 150), ("][", [150, 300]), ("<", 300)]
    @test all(b["contours"]["type"] == "constraint" && b["showlegend"] == false for b in bands)
    @test length(unique(b["fillcolor"] for b in bands)) == 3
    carrier = _pt_wire(only(_pt_traces(f, "scatter")))
    @test carrier["marker"]["cmin"] == 100 && carrier["marker"]["cmax"] == 500
    @test carrier["marker"]["colorbar"]["tickvals"] == [100, 150, 300, 500] && carrier["marker"]["colorbar"]["title"]["text"] == "b"
    labelled = _pt_traces(plot_contour(x, y, U; levels = [100, 150, 300, 500], showlabels = true), "contour")
    @test all(!get(_pt_wire(t)["contours"], "showlabels", false) for t in labelled[1:3])
    @test [t[:contours][:start] for t in labelled[4:end] if t[:contours][:showlabels]] == [100, 150, 300, 500]
    @test all(t.fields[:z] === labelled[1].fields[:z] for t in labelled)
    # Uneven line levels: one trace per level in its level's colour.
    levels = [11.0, 13.0, 20.0, 33.0]
    l = plot_contour(_PT_G; levels = levels, coloring = "lines", colorscale = "Viridis", showlabels = true)
    lines = _pt_traces(l, "contour")
    @test [(_lookup(t, :contours, :start), _lookup(t, :contours, :end)) for t in lines] == [(v, v) for v in levels]
    @test length(unique(_pt_line_color(t) for t in lines)) == 4
    @test all(_lookup(t, :contours, :labelfont, :color) == _pt_line_color(t) for t in lines)
    @test length(plot_contour(_PT_G; levels = 12:4:32, coloring = "lines").data) == 1       # even levels: plotly's own
    # One labelled level in one colour (an overlay).
    o = _pt_wire(plot_contour(x, y, U; levels = [200], linecolor = "white", showlabels = true, labelformat = ".0f",
        linewidth = 2, dash = :dash).data[1])
    @test o["contours"]["coloring"] == "none" && o["contours"]["showlabels"] == true && o["contours"]["labelformat"] == ".0f"
    @test o["line"] == Dict("color" => "white", "width" => 2, "dash" => "dash") && o["showscale"] == false
    @test collect(plot_contour(U; yscale = "log").data[1][:y]) == 1:3
    too_many = big(typemax(Int)) + 1
    for bad in ((; levels = 5, ncontours = 5), (; levels = [3, 2]), (; linecolor = "white", coloring = :lines),
            (; coloring = :stripes), (; dash = "wiggly"), (; linecolor = "notacolour"), (; levels = [1.0], coloring = :fill),
            (; levels = too_many), (; ncontours = too_many),
            (; levels = [1e250, nextfloat(1e250), 1e251], colornorm = :log))
        @test _pt_err(() -> plot_contour(x, y, U; bad...)) isa ArgumentError
    end
    @test _pt_err(() -> plot_contour([0.0, 1, 2, 4, 8], [0.0, 1, 3, 9], U)) isa ArgumentError      # no cell edges
    hm = plot_heatmap(x, y, U)
    @test plot_contour!(hm, x, y, U; levels = [150.0], linecolor = "white") === nothing
    @test hm.data[2][:showscale] == false && _pt_line_color(hm.data[2]) == "white"
end

@testset "plot_contour: shared colour axes" begin
    x, y, U = _PT_X, _PT_Y, _PT_U
    # A single-colour overlay has no colour scale: it is not bound to a shared
    # colour axis and leaves the axis alone (it wrote `showscale = false`
    # there, which hid the shared bar).
    for fig in (plot_heatmap(x, y, U; coloraxis = :shared, colorscale = "viridis"), subplots(1, 1; sync = false))
        kw = fig isa SubplotFigure ? (row = 1, col = 1) : NamedTuple()
        fig isa SubplotFigure && plot_heatmap!(fig, x, y, U; coloraxis = :shared, colorscale = "viridis", kw...)
        scale = _lookup(_pt_plot(fig).layout, :coloraxis, :colorscale)
        plot_contour!(fig, x, y, U; levels = [150.0], linecolor = "white", coloraxis = :shared, kw...)
        overlay = _pt_plot(fig).data[end]
        @test !_pt_has(_pt_plot(fig).layout, :coloraxis, :showscale)
        @test _lookup(_pt_plot(fig).layout, :coloraxis, :colorscale) == scale
        @test !haskey(overlay.fields, :coloraxis) && overlay[:showscale] == false && _pt_line_color(overlay) == "white"
    end

    # plotly.js 2.35.2 cannot bind a contour coloured by its levels (filled
    # bands, level-coloured lines) to a colour axis other trace types share:
    # it reported the axis "linked to incompatible colorscales" and dropped it
    # from every member, which then drew two bars, each trace over its own
    # range. Such a contour takes the axis' colour scale and limits
    # (`zmin`/`zmax`) instead, and an invisible carrier joins the axis. The
    # limits are those of the axis, else the extent of its members and of the
    # contour, as the axis shows them.
    xa = collect(range(0, 1; length = 21)); xb = collect(range(2, 3; length = 21)); yb = collect(range(0, 1; length = 11))
    H = [a for a in xa, b in yb]                  # 0 .. 1
    C = [10 * (a - 2) for a in xb, b in yb]       # 0 .. 10
    function shared_contour(kw; subplot = false)
        fig = subplot ? subplots(1, 2; sync = false) : plot_heatmap(xa, yb, H; coloraxis = :shared)
        subplot && plot_heatmap!(fig, xa, yb, H; coloraxis = :shared, row = 1, col = 1)
        plot_contour!(fig, xb, yb, C; coloraxis = :shared, (subplot ? (row = 1, col = 2) : NamedTuple())..., kw...)
        return fig
    end
    for kw in ((;), (coloring = "fill",), (coloring = "lines",), (ncontours = 5,)), subplot in (false, true)
        p = _pt_plot(shared_contour(kw; subplot))
        contour_trace = only(t for t in p.data if t[:type] == "contour")
        carrier = only(t for t in p.data if t[:type] == "scatter")
        axis(key) = _lookup(p.layout, :coloraxis, key)
        @test p.data[1][:coloraxis] == "coloraxis" && !haskey(contour_trace.fields, :coloraxis)
        @test _lookup(carrier, :marker, :coloraxis) == "coloraxis"
        @test (axis(:cmin), axis(:cmax)) == (0.0, 10.0)
        @test (contour_trace[:zmin], contour_trace[:zmax], contour_trace[:zauto]) == (0.0, 10.0, false)
        @test contour_trace[:colorscale] == axis(:colorscale) && contour_trace[:showscale] === false
    end
    # The heatmap keeps its look: an axis without a scale gets the one plotly
    # chooses for its limits (the template's sequential scale for 0 .. 10,
    # its diverging scale across zero).
    template_scale(kind) = PlotlySupply._colorscale_stops(
        PlotlySupply._template_layout_fields(_pt_plot(plot_heatmap(H)).layout.fields[:template])[:colorscale][kind];
        who = "test")
    @test _lookup(shared_contour((;)).layout, :coloraxis, :colorscale) == template_scale(:sequential)
    mixed = plot_heatmap(xa, yb, H .- 0.5; coloraxis = :shared)
    plot_contour!(mixed, xb, yb, C; coloraxis = :shared)
    @test _lookup(mixed.layout, :coloraxis, :colorscale) == template_scale(:diverging)
    # Lines at uniform levels are drawn one trace per level, in the colour of
    # their level on the axis (plotly.js spreads the colours of its own line
    # contours over the levels, not over the axis' limits).
    lined = plot_heatmap(xa, yb, H; coloraxis = :shared, colorscale = "viridis")
    plot_contour!(lined, xb, yb, C ./ 10; levels = 0.2:0.2:0.8, coloring = "lines", coloraxis = :shared)
    lines = _pt_traces(lined, "contour")
    viridis = PlotlySupply._colorscale_stops("viridis"; who = "test")
    @test length(lines) == 4 && all(t -> !haskey(t.fields, :coloraxis), lines)
    @test [_pt_line_color(t) for t in lines] == PlotlySupply._sample_colorscale(viridis, collect(0.2:0.2:0.8))
    @test (_lookup(lined.layout, :coloraxis, :cmin), _lookup(lined.layout, :coloraxis, :cmax)) == (0.0, 1.0)
    # A contour drawn first fixes the limits a later heatmap is drawn with.
    later = plot_contour(xb, yb, C; coloraxis = :shared)
    plot_heatmap!(later, xa, yb, H; coloraxis = :shared)
    @test (_lookup(later.layout, :coloraxis, :cmin), _lookup(later.layout, :coloraxis, :cmax)) == (0.0, 10.0)
    @test !haskey(only(_pt_traces(later, "contour")).fields, :coloraxis)
    # colornorm = :log: limits in decades, decade ticks over them.
    lg = plot_heatmap(xa, yb, 10 .^ (2 .* H); coloraxis = :shared, colornorm = :log)
    plot_contour!(lg, xb, yb, 10 .^ (C ./ 2.5); coloraxis = :shared, colornorm = :log)
    @test (_lookup(lg.layout, :coloraxis, :cmin), _lookup(lg.layout, :coloraxis, :cmax)) == (0.0, 4.0)
    @test _lookup(lg.layout, :coloraxis, :colorbar, :ticktext) == ["1", "10", "10<sup>2</sup>", "10<sup>3</sup>", "10<sup>4</sup>"]
    # 2-D histogram counts are computed by plotly.js, so the limits of an axis
    # they share are unknown: `crange` is asked for.
    hc = plot_histogram2d(collect(range(0, 1; length = 50)), collect(range(0, 1; length = 50)); coloraxis = :shared)
    @test _pt_rejects(() -> plot_contour!(hc, xb, yb, C; coloraxis = :shared), hc)
    @test occursin("crange", _pt_msg(() -> plot_contour!(hc, xb, yb, C; coloraxis = :shared)))
    plot_contour!(hc, xb, yb, C; coloraxis = :shared, crange = (0, 20))
    @test _lookup(hc.layout, :coloraxis, :cmax) == 20

    # Rendered: one bar, the shared axis'.
    bars(fig) = [m.captures[1] for m in eachmatch(r"class=\"([^\"]*colorbar)\"", String(savefig(fig; format = "svg")))]
    @test bars(shared_contour((;))) == ["cbcoloraxis colorbar"]
    @test bars(shared_contour((coloring = "lines",); subplot = true)) == ["cbcoloraxis colorbar"]
    overlay = plot_heatmap(x, y, U; coloraxis = :shared)
    plot_contour!(overlay, x, y, U; levels = [150.0], linecolor = "white", coloraxis = :shared)
    @test bars(overlay) == ["cbcoloraxis colorbar"]
end

@testset "plot_quiver" begin
    f = plot_quiver([0.0, 1.0], [0.0, 1.0], [1.0, 0.0], [0.0, 2.0])
    shafts = _quiver_shafts(f.data[1])
    # The longest arrow is 2/3 of sizeref (one data unit by default) long.
    @test shafts[1][1] == (0.0, 0.0) && collect(shafts[1][2]) ≈ [1 / 3, 0.0]
    @test shafts[2][1] == (1.0, 1.0) && collect(shafts[2][2]) ≈ [1.0, 5 / 3]
    @test !occursin("NaN", _PT_JSON.json(f)) && f.data[1][:showlegend] == false
    @test _lookup(f.layout, :yaxis, :scaleanchor) == "x"                         # equal aspect by default
    @test !_pt_has(plot_quiver([0.0], [0.0], [1.0], [1.0]; equalar = false).layout, :yaxis, :scaleanchor)
    half = only(_quiver_shafts(plot_quiver([0.0], [0.0], [3.0], [4.0]; sizeref = 0.3).data[1]))
    @test hypot((half[2] .- half[1])...) ≈ 0.2
    n = plot_quiver([0.0], [0.0], [1.0], [1.0]; legend = "velocity", color = :red, linewidth = 2).data[1]
    @test n[:name] == "velocity" && n[:showlegend] == true && _pt_wire(n)["line"] == Dict("color" => "red", "width" => 2)
    # Grid forms: each arrow starts at its grid point and points along (u, v).
    qx, qy = [0.0, 1.0, 3.0], [0.0, 2.0]
    qu = [1.0 * ix for ix in 1:3, iy in 1:2]
    qv = [1.0 * iy for ix in 1:3, iy in 1:2]
    gs = _quiver_shafts(plot_quiver(qx, qy, qu, qv).data[1])
    for (k, (ix, iy)) in enumerate((ix, iy) for iy in 1:2 for ix in 1:3)
        (tail, tip) = gs[k]
        @test tail == (qx[ix], qy[iy]) && atan(tip[2] - tail[2], tip[1] - tail[1]) ≈ atan(qv[ix, iy], qu[ix, iy])
    end
    @test occursin("permutedims(u)", _pt_msg(() -> plot_quiver(qx, qy, permutedims(qu), permutedims(qv))))
    # Pivots, uniform length, triangle glyphs.
    sh(; kw...) = Float64.(plot_quiver([0.0, 1.0], [0.0, 0.0], [1.0, 2.0], [0.0, 0.0]; kw...).data[1][:x][1:2])
    @test sh(pivot = :middle) ≈ [-1 / 6, 1 / 6] && sh(pivot = "tip") ≈ [-1 / 3, 0.0] && sh(scale = :uniform) ≈ [0.0, 2 / 3]
    tri = plot_quiver([0.0, 1.0], [0.0, 0.0], [1.0, 2.0], [0.0, 0.0]; style = :triangle, color = "red", opacity = 0.5).data[1]
    @test tri[:fill] == "toself" && tri[:fillcolor] == "red" && tri[:opacity] == 0.5
    # On a log axis the glyphs are laid out in decades.
    lg = plot_quiver([1.0, 10.0], [0.0, 1.0], [1.0, 1.0], [0.0, 0.0]; xscale = "log", equalar = false).data[1]
    @test Float64.(lg[:x][1:2]) ≈ [1.0, exp10(2 / 3)]
    # Colour by magnitude: binned glyphs, one legend entry, one colour bar.
    c = plot_quiver([0.0, 1.0, 2.0], [0.0, 0.0, 0.0], [1.0, 2.0, 3.0], [0.0, 0.0, 0.0]; colorby = :magnitude,
        colorscale = "Viridis", legend = "E", colorbar_title = "|E|")
    glyphs = [t for t in c.data if !haskey(t.fields, :marker)]
    @test length(unique(_pt_line_color(t) for t in glyphs)) == 3 && count(t -> t[:showlegend] == true, glyphs) == 1
    cm = _lookup(only(t for t in c.data if haskey(t.fields, :marker)), :marker)
    @test _lookup(cm, :cmin) == 1 && _lookup(cm, :cmax) == 3 && _lookup(cm, :colorbar, :title, :text) == "|E|"
    skipped = @test_logs (:warn, r"skipped 1 vector") plot_quiver([0.0, 1.0], [0.0, 0.0], [NaN, 1.0], [1.0, 0.0])
    @test length(_quiver_shafts(skipped.data[1])) == 1
    for bad in ((; color = "nope"), (; sizeref = -1), (; style = :circle), (; pivot = :center), (; scale = :log),
            (; headwidth = 0.3), (; colorscale = "Viridis"), (; color = :red, colorby = :magnitude), (; colorby = [1.0]))
        @test _pt_err(() -> plot_quiver([0.0, 1.0], [0.0, 0.0], [1.0, 2.0], [0.0, 0.0]; bad...)) isa ArgumentError
    end
    @test _pt_err(() -> plot_quiver([0.0], [1.0], [1.0], [1.0]; xscale = "log")) isa ArgumentError
end

@testset "plot_quiver: colorby values are checked at their own index" begin
    # Every colorby value is checked, also one at a zero vector (which draws
    # nothing), and a bad one is named by its index in `colorby`, not among
    # the drawn vectors.
    x, y, v = [0.0, 1.0, 2.0, 3.0], zeros(4), zeros(4)
    msg(u, cb) = _pt_msg(() -> plot_quiver(x, y, u, v; colorby = cb))
    @test occursin("entry 3 is \"bad\"", msg([0.0, 1.0, 1.0, 1.0], Any[1.0, 2.0, "bad", 4.0]))
    @test occursin("entry 2 is \"bad\"", msg([1.0, 0.0, 1.0, 1.0], Any[1.0, "bad", 3.0, 4.0]))
    @test occursin("entry 4 is 1 + 2im", msg([0.0, 0.0, 1.0, 1.0], Any[1.0, 2.0, 3.0, 1 + 2im]))
    @test occursin("entry 5 (colorby[2, 2]) is \"bad\"",
        _pt_msg(() -> plot_quiver([0.0, 1.0, 2.0], [0.0, 1.0], ones(3, 2), zeros(3, 2); colorby = Any[1.0 4.0; 2.0 "bad"; 3.0 6.0])))
    f = plot_quiver(x, y, ones(4), v)
    @test _pt_rejects(() -> plot_quiver!(f, x, y, [1.0, 0.0, 1.0, 1.0], v; colorby = Any[1.0, true, 3.0, 4.0]), f)
    # missing and nothing (and non-finite numbers) leave a vector uncoloured.
    ok = plot_quiver(x, y, ones(4), v; colorby = Any[1.0, missing, nothing, NaN])
    @test _lookup(only(t for t in ok.data if haskey(t.fields, :marker)), :marker, :cmin) == 0.5
end

@testset "plot_image" begin
    rgb = zeros(UInt8, 2, 3, 3)
    rgb[1, 1, 1] = 255                                       # top-left red
    rgb[2, 3, 3] = 255                                       # bottom-right blue
    f = plot_image(rgb)
    t = _pt_wire(f.data[1])
    @test t["z"][1][1] == [255, 0, 0] && t["z"][2][3] == [0, 0, 255] && !haskey(t, "colormodel")
    yr = _lookup(f.layout, :yaxis, :range)
    @test yr[1] > yr[2] && _lookup(f.layout, :yaxis, :scaleanchor) == "x"        # row 1 at the top, square pixels
    @test plot_image(zeros(UInt8, 2, 2, 4)).data[1][:colormodel] == "rgba256"
    @test plot_image(zeros(2, 2, 4)).data[1][:colormodel] == "rgba"
    @test plot_image(rgb; colormodel = "hsl").data[1][:colormodel] == "hsl"
    nested = [[[255, 0, 0], [0, 255, 0]], [[0, 0, 255], [9, 9, 9]]]
    @test _pt_wire(plot_image(nested).data[1])["z"] == nested
    C = _PT_Colors
    @test _pt_wire(plot_image([C.RGB(1, 0, 0) C.RGB(0, 1, 0)]).data[1])["z"] == [[[255, 0, 0], [0, 255, 0]]]
    ta = _pt_wire(plot_image([C.RGBA(1, 0, 0, 0.5) C.RGBA(0, 1, 0, 1)]).data[1])
    @test ta["z"][1][1] == [255, 0, 0, 128] && ta["colormodel"] == "rgba256"
    # Extent and origin.
    img = zeros(UInt8, 2, 4, 3)
    img[1, 1, 1] = 255
    e = plot_image(img; extent = (0, 4, 0, 2))
    @test (e.data[1][:x0], e.data[1][:dx], e.data[1][:y0], e.data[1][:dy]) == (0.5, 1.0, 0.5, 1.0)
    @test _lookup(e.layout, :yaxis, :range) == [0.0, 2.0] && _pt_wire(e.data[1])["z"][2][1] == [255, 0, 0]
    @test _pt_wire(plot_image(img; extent = (0, 4, 0, 2), origin = :lower).data[1])["z"][1][1] == [255, 0, 0]
    @test _lookup(plot_image(img; extent = (4, 0, 0, 2)).layout, :xaxis, :range) == [4.0, 0.0]
    @test _lookup(plot_image(img; origin = :lower).layout, :yaxis, :range) == [-0.5, 1.5]
    # Bilinear smoothing: an RGBA PNG source of the image's size.
    bil = plot_image(rgb; interpolation = :bilinear).data[1].fields
    @test !haskey(bil, :z) && startswith(bil[:source], "data:image/png;base64,")
    png = PlotlySupply.Base64.base64decode(bil[:source][23:end])
    @test png[1:8] == UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
    @test reinterpret(UInt32, reverse(png[17:24])) == UInt32[2, 3]               # IHDR height, width
    for bad in (() -> plot_image(rand(3, 3)), () -> plot_image(rand(3)), () -> plot_image(zeros(UInt8, 2, 2, 2)),
            () -> plot_image(zeros(UInt8, 0, 2, 3)), () -> plot_image(rgb; colormodel = "rgba"),
            () -> plot_image(rgb; colormodel = "cmyk"), () -> plot_image([[[1, 2, 3], [1, 2]]]),
            () -> plot_image(img; extent = (0, 0, 0, 2)), () -> plot_image(img; origin = :left),
            () -> plot_image(img; interpolation = "lanczos"))
        @test _pt_err(bad) isa ArgumentError
    end
    @test occursin("plot_heatmap", _pt_msg(() -> plot_image(rand(3, 3))))
    hm = plot_heatmap(_PT_G)
    @test plot_image!(hm, img) === nothing
    r = _lookup(hm.layout, :yaxis, :range)
    @test r[1] > r[2]
end

@testset "plot_matrix" begin
    A = [1.0 2.0 3.0 4.0 5.0; 6.0 7.0 8.0 9.0 10.0; 11.0 12.0 13.0 14.0 15.0]
    f = plot_matrix(A; xlabels = ["a", "b", "c", "d", "e"], ylabels = [:r1, :r2, :r3])
    t = _pt_wire(f.data[1])
    # A[i, j] is drawn at column j (x = j), row i (y = i), row 1 at the top.
    @test all(t["z"][j][i] == A[i, j] for i in 1:3, j in 1:5) && t["texttemplate"] == "%{z:.2f}"
    yr = _lookup(f.layout, :yaxis, :range)
    @test yr[1] > yr[2] && _lookup(f.layout, :yaxis, :scaleanchor) == "x"
    @test _lookup(f.layout, :xaxis, :ticktext) == ["a", "b", "c", "d", "e"] && _lookup(f.layout, :yaxis, :ticktext) == ["r1", "r2", "r3"]
    @test !haskey(plot_matrix(A; annotate = false).data[1].fields, :texttemplate)
    @test plot_matrix(A; fmt = ".0f").data[1][:texttemplate] == "%{z:.0f}"
    tl = _pt_wire(plot_matrix(A; text = [string(i, ",", j) for i in 1:3, j in 1:5]).data[1])
    @test all(tl["text"][i][j] == "$i,$j" for i in 1:3, j in 1:5)
    tc = _pt_wire(plot_matrix(A; crange = (-15, 15), cmid = 0, colorbar_title = "v").data[1])
    @test tc["zmin"] == -15 && tc["zmax"] == 15 && tc["colorbar"]["title"]["text"] == "v"
    @test !_pt_has(plot_matrix(rand(40, 3)).layout, :yaxis, :tickvals)          # automatic ticks beyond 30 rows
    @test _lookup(plot_matrix([1.0 2 3; 4 5 6]; xticklabels = ["a", "b", "c"]).layout, :xaxis, :tickvals) == [1, 2, 3]
    for bad in ((; xlabels = ["a"]), (; text = fill("x", 5, 3)), (; fmt = ""), (; xlabels = 1:5, xticks = [1, 2]))
        @test _pt_err(() -> plot_matrix(A; bad...)) isa ArgumentError
    end
    @test _pt_err(() -> plot_matrix(complex.(A))) isa ArgumentError
end

# Polylines of the line traces of a streamline figure (gap-separated).
function _pt_polylines(fig)
    lines = Vector{Vector{NTuple{2, Float64}}}()
    for t in fig.data
        get(t.fields, :mode, "") in ("lines", "lines+markers") || continue
        cur = NTuple{2, Float64}[]
        for (a, b) in zip(t[:x], t[:y])
            a === nothing ? (isempty(cur) || push!(lines, cur); cur = NTuple{2, Float64}[]) : push!(cur, (a, b))
        end
        isempty(cur) || push!(lines, cur)
    end
    return lines
end

@testset "plot_streamlines" begin
    sx = collect(range(-2.0, 2.0; length = 41))
    sy = collect(range(-1.0, 1.0; length = 21))
    Uu, Vu = ones(41, 21), zeros(41, 21)
    # Uniform flow to +x: horizontal lines running left to right, one arrowhead each.
    f = plot_streamlines(sx, sy, Uu, Vu)
    lines = _pt_polylines(f)
    @test length(lines) >= 5 && all(all(p[2] ≈ l[1][2] for p in l) && issorted(first.(l)) for l in lines)
    @test all(-2 <= p[1] <= 2 && -1 <= p[2] <= 1 for l in lines for p in l)
    m = _pt_wire(f.data[1])["marker"]
    @test f.data[1][:mode] == "lines+markers" && count(>(0), m["size"]) == length(lines) && m["symbol"] == "arrow"
    # A counter-clockwise vortex turns counter-clockwise; a rigid rotation draws circles.
    Uv = [-yi for xi in sx, yi in sy]
    Vv = [xi for xi in sx, yi in sy]
    vt = plot_streamlines(sx, sy, Uv, Vv; arrows = false)
    @test vt.data[1][:mode] == "lines"
    @test sum(a[1] * b[2] - b[1] * a[2] for l in _pt_polylines(vt) for (a, b) in zip(l[1:(end - 1)], l[2:end])) > 0
    g = [tanh(2s) / tanh(2) for s in range(-1, 1; length = 21)]                   # a non-uniform grid
    circle = only(_pt_polylines(plot_streamlines(g, g, [-b for a in g, b in g], [a for a in g, b in g];
        seeds = [(0.6, 0.0)], direction = :forward, maxlength = pi * 0.6)))
    @test maximum(p -> abs(hypot(p...) - 0.6), circle) < 1e-4
    # Seeds, forward integration and the length limit.
    seeded = only(_pt_polylines(plot_streamlines(sx, sy, Uu, Vu; seeds = [(-1.5, 0.25)], direction = :forward)))
    @test all(seeded[1] .≈ (-1.5, 0.25)) && seeded[end][1] ≈ 2.0
    short = only(_pt_polylines(plot_streamlines(sx, sy, Uu, Vu; seeds = [-1.5 0.25], direction = :forward, maxlength = 0.25)))
    @test short[end][1] ≈ -0.5 atol = 0.06                                         # 0.25 domain widths of 4
    # On a log axis the flow is integrated in decades: (1, 1) gives y = log10(x) + c.
    lx = exp10.(range(0, 2; length = 21))
    for l in _pt_polylines(plot_streamlines(lx, collect(range(0, 1; length = 21)), ones(21, 21), ones(21, 21);
            xscale = "log", seeds = [(1.0, 0.0)], direction = :forward))
        @test maximum(p -> abs((p[2] - log10(p[1])) - (l[1][2] - log10(l[1][1]))), l) < 1e-9
    end
    # NaN marks regions without flow.
    Un = copy(Uu)
    Un[21:41, :] .= NaN
    paths = _pt_polylines(plot_streamlines(sx, sy, Un, Vu))
    @test all(p[1] <= 1e-9 for l in paths for p in l)
    Um = map(v -> isnan(v) ? missing : v, Un)
    @test _pt_polylines(plot_streamlines(sx, sy, Um, Vu)) == paths
    @test all(==(1.0), @view(Un[1:20, :])) && all(isnan, @view(Un[21:41, :]))
    # Colour by speed: binned traces and a colour bar over the field's speeds
    # (hypot(U, V) at the grid nodes, 0 at the origin up to hypot(2, 1)).
    sp = plot_streamlines(sx, sy, Uv, Vv; colorby = :speed, colorscale = "Viridis", colorbar_title = "|v|")
    cm = _pt_wire(sp.data[end])["marker"]
    @test cm["colorbar"]["title"]["text"] == "|v|" && cm["cmin"] == 0 && cm["cmax"] ≈ hypot(2, 1)
    @test length(unique(_pt_line_color(t) for t in sp.data[1:(end - 1)])) > 1 && !any(t -> t[:showlegend], sp.data)
    zero_field = @test_logs (:warn, r"no streamline") plot_streamlines(sx, sy, Vu, Vu)
    @test isempty(zero_field.data[1][:x])
    for bad in ([(5.0, 0.0)], [1.0, 2.0], [(NaN, 0.0)])
        @test _pt_rejects(() -> plot_streamlines!(zero_field, sx, sy, Vu, Vu; seeds = bad), zero_field)
    end
    wide = collect(0.0:10.0:100.0)
    large_speed = plot_streamlines(wide, wide, fill(1e308, 11, 11), zeros(11, 11);
        seeds = [(50.0, 50.0)], direction = :forward, colorby = :speed, colornorm = :log)
    @test !isempty(_pt_polylines(large_speed))
    @test _lookup(large_speed.data[end], :marker, :cmin) < 308 < _lookup(large_speed.data[end], :marker, :cmax)
    hm = plot_heatmap(sx, sy, hypot.(Uv, Vv))
    @test plot_streamlines!(hm, sx, sy, Uv, Vv; color = "white", legend = "flow", linewidth = 2) === nothing
    @test _pt_wire(hm.data[2])["line"] == Dict("color" => "white", "width" => 2) && hm.data[2][:showlegend] == true
    for bad in ((; seeds = [(5.0, 0.0)]), (; seeds = [1.0, 2.0]), (; colorby = :speed, color = "red"), (; colorscale = "Viridis"),
            (; colorby = :angle), (; density = 0), (; direction = :up), (; crange = (0, 1)),
            (; density = 1e308), (; density = 1e6), (; maxlength = 1e308))
        @test _pt_err(() -> plot_streamlines(sx, sy, Uv, Vv; bad...)) isa ArgumentError
    end
    @test _pt_err(() -> plot_streamlines(reverse(sx), sy, Uu, Vu)) isa ArgumentError
    @test _pt_err(() -> plot_streamlines(sx, sy, Uu, zeros(41, 20))) isa ArgumentError
end

@testset "plot_streamlines: speed colours span the speeds of the field" begin
    # The automatic colour limits of colorby = :speed are the range of
    # hypot(U, V) over the grid nodes (matplotlib's norm over its colour grid),
    # so a streamline of a rigid rotation, which keeps one speed, takes one
    # colour.
    g = collect(range(-1, 1; length = 41))
    U, V = [-b for a in g, b in g], [a for a in g, b in g]
    bar(fig, key) = _lookup(fig.data[end], :marker, key)
    colours(fig) = unique(_pt_line_color(t) for t in fig.data[1:(end - 1)] if !isempty(t[:x]))
    one = plot_streamlines(g, g, U, V; seeds = [(0.5, 0.0)], colorby = :speed)
    @test bar(one, :cmin) == 0 && bar(one, :cmax) ≈ sqrt(2)
    @test length(colours(one)) == 1
    @test length(colours(plot_streamlines(g, g, U, V; seeds = [(0.5, 0.0), (0.9, 0.0)], colorby = :speed))) == 2
    # Under a log norm: the decades of the positive node speeds (0.05 to √2).
    lg = plot_streamlines(g, g, U, V; seeds = [(0.5, 0.0)], colorby = :speed, colornorm = :log)
    @test bar(lg, :cmin) ≈ log10(0.05) && bar(lg, :cmax) ≈ log10(sqrt(2)) && length(colours(lg)) == 1
end

@testset "plot_streamlines: a streamline stops at a gap beside the grid edge" begin
    # No flow in the two cells beside the edge x = 10 that share the node
    # (10, 5) (NaN there): a line running into them ends before them, also
    # when its last step would have ended on the edge.
    g = collect(0.0:10.0)
    U, V = ones(11, 11), ones(11, 11)
    U[11, 6] = V[11, 6] = NaN
    in_gap(p) = p[1] > 9 + 1e-9 && 4 < p[2] < 6
    crosses_gap(l) = any(k -> any(s -> in_gap(l[k] .+ s .* (l[k + 1] .- l[k])), range(0, 1; length = 101)), 1:(length(l) - 1))
    for x0 in (5.9, 5.95)
        line = only(_pt_polylines(plot_streamlines(g, g, U, V; seeds = [(x0, 0.0)], direction = :forward, arrows = false)))
        @test !crosses_gap(line) && line[end][1] > 9.7
    end
    # A line that leaves the grid through cells with flow ends on the edge.
    line = only(_pt_polylines(plot_streamlines(g, g, U, V; seeds = [(8.0, 0.0)], direction = :forward, arrows = false)))
    @test line[end][1] ≈ 10 && line[end][2] ≈ 2
end

@testset "plot_streamlines: the occupancy grid sets the spacing on any field grid" begin
    # A uniform flow is represented exactly on every grid, so its streamlines
    # and the occupancy cells they cross do not depend on the grid: a 2 x 2
    # grid draws the lines a fine one draws. At density 1 horizontal lines
    # fill the 30 occupancy rows.
    lines(n, u, v; kw...) = (g = range(0, 1; length = n); _pt_polylines(plot_streamlines(g, g, fill(u, n, n), fill(v, n, n); kw...)))
    grids = (2, 3, 5, 11, 16, 21, 31, 61, 121)
    @test [length(lines(n, 1.0, 0.0)) for n in grids] == fill(30, length(grids))
    for (u, v) in ((1.0, 0.5), (0.3, 1.0), (-1.0, 0.2), (1.0, 1.0)), density in (1, 2)
        counts = [length(lines(n, u, v; density = density)) for n in grids]
        @test allequal(counts)
    end
end

@testset "fields: mutators, SubplotFigure cells and insets" begin
    U, G = _PT_U, _PT_G
    sf = subplots(2, 2; sync = false)
    @test plot_heatmap!(sf, _PT_X, _PT_Y, U; row = 2, col = 2, equalar = true, xlabel = "x") === sf
    @test (sf.plot.data[end][:xaxis], sf.plot.data[end][:yaxis]) == ("x4", "y4")
    @test _lookup(sf.plot.layout, :yaxis4, :scaleanchor) == "x4" && !_pt_has(sf.plot.layout, :yaxis, :scaleanchor)
    plot_quiver!(sf, [1.0, 2.0], [1.0, 2.0], [1.0, 1.0], [1.0, 0.0]; row = 1, col = 2, legend = "q")
    @test sf.plot.data[end][:xaxis] == "x2" && _lookup(sf.plot.layout, :yaxis2, :scaleanchor) == "x2"
    plot_contour!(sf, G; row = 2, col = 1, yscale = "log")
    @test collect(sf.plot.data[end][:y]) == 1:3 && _axis_type(sf, :yaxis3) == "log"
    plot_matrix!(sf, [1 2; 3 4]; row = 1, col = 1)
    plot_image!(sf, zeros(UInt8, 2, 2, 3); row = 2, col = 1)
    plot_streamlines!(sf, collect(0.0:0.5:2.0), collect(0.0:0.5:1.0), ones(5, 3), zeros(5, 3); row = 1, col = 2)
    @test sf.plot.data[end][:xaxis] == "x2"
    # Coordinates are checked against the cell's log axis.
    sl = subplots(1, 2; sync = false)
    plot_heatmap!(sl, [1.0, 2.0, 4.0, 8.0], _PT_Y, U; row = 1, col = 2, xscale = "log")
    @test _pt_rejects(() -> plot_heatmap!(sl, _PT_X, _PT_Y, U; row = 1, col = 2), sl)
    ins = _pt_inset_sf()
    plot_heatmap!(ins, rand(3, 3); inset = 1, equalar = true)
    @test ins.plot.data[1][:xaxis] == "x2" && _lookup(ins.plot.layout, :yaxis2, :scaleanchor) == "x2"
    # secondary_y on a Plot: the twin takes the trace and the y keywords.
    for call in ((f; kw...) -> plot_heatmap!(f, 0:3, 0:2, G; kw...),
            (f; kw...) -> plot_quiver!(f, [1.0, 2.0], [1.0, 2.0], [1.0, 0.0], [0.0, 1.0]; kw...))
        f = plot_scatter(1:3, [10.0, 20.0, 30.0])
        call(f; secondary_y = true, ylabel = "right", yrange = (0, 4))
        @test all(t[:yaxis] == "y2" for t in f.data[2:end]) && _lookup(f.layout, :yaxis2, :range) == [0, 4]
        @test _lookup(f.layout, :yaxis2, :title, :text) == "right" && !_pt_has(f.layout, :yaxis, :range)
    end
    # Mutators keep the axis title styling the user set.
    p = plot_scatter([1, 2, 3]; xlabel = "old")
    relayout!(p, xaxis_title_font = attr(color = "red", size = 30))
    plot_heatmap!(p, rand(3, 3); xlabel = "new")
    @test _lookup(p.layout, :xaxis, :title, :text) == "new" && _lookup(p.layout, :xaxis, :title, :font, :color) == "red"
    # A publication style reaches colour bars and overlay line widths.
    with_style(:ieee) do
        ref = _lookup(plot_heatmap(G).data[1], :colorbar, :tickfont, :size)
        f = plot_scatter(1:3, 1:3)
        plot_heatmap!(f, G)
        @test _lookup(f.data[end], :colorbar, :tickfont, :size) == ref
    end
    with_style(; linewidth = 3) do
        @test _lookup(plot_quiver([0.0], [0.0], [1.0], [1.0]).data[1], :line, :width) == 3
    end
end

@testset "fields: errors are ArgumentErrors raised before any change" begin
    G = _PT_G
    calls = (
        (plot_heatmap!, (G,)), (plot_contour!, (G,)), (plot_quiver!, ([1.0], [1.0], [1.0], [1.0])),
        (plot_image!, (zeros(UInt8, 2, 2, 3),)), (plot_matrix!, (G,)),
        (plot_streamlines!, (0:3, 0:2, ones(4, 3), ones(4, 3))),
    )
    for (mutate!, args) in calls
        p = plot_heatmap(G)
        @test _pt_rejects(() -> mutate!(p, args...; show = true), p)
        @test _pt_rejects(() -> mutate!(p, args...; bogus = 1), p)
        @test _pt_rejects(() -> mutate!(p, args...; secondary_y = 1), p)
        sf = subplots(1, 2; sync = false)
        @test _pt_rejects(() -> mutate!(sf, args...; row = 1, col = 2, show = true), sf)
        @test mutate!(sf, args...; row = 1, col = 2) === sf
    end
    p = plot_heatmap(G)
    @test _pt_rejects(() -> plot_heatmap!(p, _PT_X, _PT_Y, permutedims(_PT_U)), p)
    @test _pt_rejects(() -> plot_heatmap!(p, G; xrange = (10, nothing)), p)
    @test _pt_rejects(() -> plot_quiver!(p, [1.0], [1.0], [1.0], [1.0]; pivot = 1), p)
    @test startswith(_pt_msg(() -> plot_heatmap(G; bogus = 1)), "plot_heatmap: unsupported keyword argument(s) `bogus`")
end

# ─── 2-D meshes ─────────────────────────────────────────────────────────────

const _PT_QX = [0.0, 1.0, 2.0, 0.0, 1.0, 2.0]
const _PT_QY = [0.0, 0.0, 0.0, 1.0, 1.0, 1.0]
const _PT_QUADS = [1 2 5 4; 2 3 6 5]
const _PT_TX = [0.0, 1.0, 0.0, 1.0, 0.5]
const _PT_TY = [0.0, 0.0, 1.0, 1.0, 0.5]
const _PT_TRI = [1 2 5; 2 4 5; 4 3 5; 3 1 5]
const _PT_SQX = [0.0, 1.0, 0.0, 1.0]
const _PT_SQY = [0.0, 0.0, 1.0, 1.0]
const _PT_SQTRI = [1 2 4; 1 4 3]

_pt_fills(fig) = [t for t in _pt_plot(fig).data if get(t.fields, :fill, "") == "toself"]
_pt_carrier(fig) = only(t for t in _pt_plot(fig).data if get(t.fields, :x, nothing) == Any[nothing])
# Closed rings of a gap-separated fill trace, as vertex sets.
function _pt_rings(t)
    cur, out = NTuple{2, Float64}[], Set{NTuple{2, Float64}}[]
    for (a, b) in zip(t[:x], t[:y])
        a === nothing ? (push!(out, Set(cur)); cur = NTuple{2, Float64}[]) : push!(cur, (a, b))
    end
    isempty(cur) || push!(out, Set(cur))
    return out
end
_pt_nrings(fig) = sum((length(_pt_rings(t)) for t in _pt_fills(fig)); init = 0)
# Fill colour of the cell with these vertices.
function _pt_cell_color(fig, xs, ys)
    want = Set(zip(Float64.(xs), Float64.(ys)))
    for t in _pt_fills(fig), r in _pt_rings(t)
        r == want && return t[:fillcolor]
    end
    return nothing
end
_pt_q1, _pt_q2 = ([0, 1, 1, 0], [0, 0, 1, 1]), ([1, 2, 2, 1], [0, 0, 1, 1])

@testset "plot_polygons" begin
    f = plot_polygons(_PT_QX, _PT_QY, _PT_QUADS, [0.2, 0.9]; colorbar_title = "T")
    @test length(_pt_fills(f)) == 2 && length(f.data) == 3                    # one fill per colour + the colour bar
    lo, hi = _pt_cell_color(f, _pt_q1...), _pt_cell_color(f, _pt_q2...)
    @test lo != hi && startswith(lo, "#4") && startswith(hi, "#F")            # Viridis: dark low end, yellow high end
    cm = _lookup(_pt_carrier(f), :marker)
    @test _lookup(cm, :cmin) == 0.2 && _lookup(cm, :cmax) == 0.9 && _lookup(cm, :showscale) === true
    @test _lookup(cm, :colorbar, :title, :text) == "T"
    t = _pt_fills(f)[1]
    @test t[:showlegend] === false && _pt_line_color(t) == t[:fillcolor]       # seamless: outlined in the fill colour
    @test _lookup(f.layout, :yaxis, :scaleanchor) == "x"
    # Connectivity forms: index vectors of mixed sizes, integral floats.
    px = [0.0, 1.0, 0.0, 2.0, 3.0, 3.0, 2.0, 4.0, 5.0, 5.5, 4.5, 4.0]
    py = [0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 1.0, 0.0, 0.0, 1.0, 1.5, 1.0]
    mixed = plot_polygons(px, py, [[1, 2, 3], (4, 5, 6, 7), [8, 9, 10, 11, 12]], [1.0, 2.0, 3.0])
    @test sort([length(r) for t in _pt_fills(mixed) for r in _pt_rings(t)]) == [3, 4, 5]
    @test _pt_nrings(plot_polygons(_PT_QX, _PT_QY, Float64.(_PT_QUADS), [1.0, 2.0])) == 2
    @test isempty(plot_polygons(Vector{Float64}[], Vector{Float64}[]).data)
    # Uniform colour and legend.
    u = plot_polygons([[0.0, 1.0, 0.5]], [[0.0, 0.0, 1.0]]; color = :red, legend = "mesh")
    @test length(u.data) == 1 && u.data[1][:fillcolor] == "#FF0000" && u.data[1][:showlegend] === true && u.data[1][:name] == "mesh"
    plot_polygons!(u, [[2.0, 3.0, 2.5]], [[0.0, 0.0, 1.0]])
    @test u.data[2][:fillcolor] != u.data[1][:fillcolor]                       # the next cycle colour
    # Missing / non-finite values leave their cells out.
    xx, yy = vcat(collect(0.0:4.0), collect(0.0:4.0)), vcat(zeros(5), ones(5))
    cells = [[i, i + 1, 6 + i, 5 + i] for i in 1:4]
    gaps = plot_polygons(xx, yy, cells, [1.0, NaN, missing, 3.0])
    @test _pt_nrings(gaps) == 2 && _lookup(_pt_carrier(gaps), :marker, :cmax) == 3.0
    @test isempty(plot_polygons(xx, yy, cells, [missing, NaN, NaN, missing]).data)
    # Colour norms.
    cr = _lookup(_pt_carrier(plot_polygons(_PT_QX, _PT_QY, _PT_QUADS, [-1.0, 3.0]; cmid = 0)), :marker)
    @test (_lookup(cr, :cmin), _lookup(cr, :cmax)) == (-3.0, 3.0)
    @test (_lookup(_pt_carrier(plot_polygons(_PT_QX, _PT_QY, _PT_QUADS, [2.0, 2.0])), :marker, :cmin)) == 1.5
    lg = _lookup(_pt_carrier(plot_polygons(xx[[1:4; 6:9]], yy[[1:4; 6:9]], [[i, i + 1, 5 + i, 4 + i] for i in 1:3],
        [1.0, 10.0, 100.0]; colornorm = :log)), :marker)
    @test (_lookup(lg, :cmin), _lookup(lg, :cmax)) == (0.0, 2.0) && _lookup(lg, :colorbar, :ticktext) == ["1", "10", "10<sup>2</sup>"]
    bands = plot_polygons(xx, yy, cells, [0.5, 1.5, 3.0, 5.0]; levels = [0, 1, 2, 4])
    @test length(_pt_fills(bands)) == 3 && _lookup(_pt_carrier(bands), :marker, :colorbar, :tickvals) == [0.0, 1.0, 2.0, 4.0]
    @test _pt_cell_color(bands, [3, 4, 4, 3], [0, 0, 1, 1]) == _pt_cell_color(bands, [2, 3, 3, 2], [0, 0, 1, 1])  # above the top: last band
    @test length(_pt_fills(plot_polygons(xx, yy, cells, [0.0, 0.4, 0.6, 1.0]; ncolors = 2))) == 2
    sh = plot_polygons(_PT_QX, _PT_QY, _PT_QUADS, [0.0, 1.0]; coloraxis = :shared)
    plot_polygons!(sh, _PT_QX .+ 3, _PT_QY, _PT_QUADS, [10.0, 0.5]; coloraxis = :shared, equalar = false)
    @test (_lookup(sh.layout, :coloraxis, :cmin), _lookup(sh.layout, :coloraxis, :cmax)) == (0.0, 1.0)
    @test _pt_cell_color(sh, [3, 4, 4, 3], [0, 0, 1, 1]) == _pt_cell_color(sh, _pt_q2...)                   # clipped to the shared top
    # Style keywords and hover markers at the cell centroids.
    s = plot_polygons(_PT_QX, _PT_QY, _PT_QUADS, [0.0, 1.0]; edgecolor = "black", edgewidth = 2, opacity = 0.4, hatch = "/")
    @test all(_pt_line_color(t) == "#000000" && _lookup(t, :line, :width) == 2 && t[:opacity] == 0.4 &&
        _lookup(t, :fillpattern, :shape) == "/" for t in _pt_fills(s))
    h = plot_polygons(_PT_QX, _PT_QY, _PT_QUADS, [0.25, missing]; hover = true).data[end]
    @test h[:mode] == "markers" && h[:x] == [0.5] && h[:y] == [0.5] && h[:customdata] == [0.25]
    fo = plot_polygons(_PT_QX .+ 1, _PT_QY .+ 1, _PT_QUADS, [0.0, 1.0]; title = "Mesh", xscale = "log", xrange = (1, 3), equalar = false)
    @test _lookup(fo.layout, :xaxis, :range) ≈ [0.0, log10(3)] && _axis_type(fo, :xaxis) == "log"
    @test !_pt_has(fo.layout, :yaxis, :scaleanchor)
    for (call, needle) in (
            (() -> plot_polygons(_PT_QX, _PT_QY, [1 2 7 4], [1.0]), "refers to node 7, outside 1:6"),
            (() -> plot_polygons(_PT_QX, _PT_QY, [0 1 4 3], [1.0]), "1-based"),
            (() -> plot_polygons(_PT_QX, _PT_QY, [1 2], [1.0]), "at least 3 nodes"),
            (() -> plot_polygons(Float64[], Float64[], zeros(Int, 0, 0)), "plot_polygons: `cells` is a 0x0 matrix"),
            (() -> plot_polygons(_PT_QX, _PT_QY, zeros(Int, 0, 0), Float64[]), "plot_polygons: `cells` is a 0x0 matrix"),
            (() -> plot_polygons(_PT_QX, _PT_QY[1:5], _PT_QUADS), "`x` has 6 nodes but `y` has 5"),
            (() -> plot_polygons(_PT_QX, _PT_QY, _PT_QUADS, [1.0]), "`values` has 1 entries for 2 cells"),
            (() -> plot_polygons([[0.0, 1.0, 0.0]], [[0.0, 0.0]]), "polygon 1 has 3 x and 2 y"),
            (() -> plot_polygons(_PT_QX, _PT_QY, _PT_QUADS, [1.0, 2.0]; color = "red"), "uniform-colour mesh"),
            (() -> plot_polygons(_PT_QX, _PT_QY, _PT_QUADS; crange = (0, 1)), "maps cell values to colours"),
            (() -> plot_polygons(_PT_QX, _PT_QY, _PT_QUADS, [1.0, 2.0]; levels = [2, 1]), "strictly increasing"),
            (() -> plot_polygons(_PT_QX, _PT_QY, _PT_QUADS, [1.0, 2.0]; ncolors = 0), "`ncolors` must be an integer"),
            (() -> plot_polygons(_PT_QX, _PT_QY, _PT_QUADS; xscale = "log"), "x axis is logarithmic"),
            (() -> plot_polygons(_PT_QX, _PT_QY, _PT_QUADS; bogus = 1), "unsupported keyword argument(s) `bogus`"),
            (() -> plot_polygons(_PT_QX, _PT_QY, _PT_QUADS; show = 1), "`show` must be true or false"))
        @test occursin(needle, _pt_msg(call))
    end
    # A 0 x 0 cells matrix is rejected before the figure changes.
    f0 = plot_polygons(_PT_QX, _PT_QY, _PT_QUADS, [0.2, 0.9])
    @test _pt_rejects(() -> plot_polygons!(f0, _PT_QX, _PT_QY, zeros(Int, 0, 0)), f0)
end

@testset "plot_pcolormesh" begin
    X = [i + 0.1j for i in 0:2, j in 0:3]
    Y = [j + 0.05i for i in 0:2, j in 0:3]
    C = reshape(collect(1.0:6.0), 2, 3)
    # Curvilinear: one polygon per cell, cell (i, j) between nodes (i, j) and (i+1, j+1).
    f = plot_pcolormesh(X, Y, C; hover = true)
    @test _pt_nrings(f) == 6 && f.data[end][:customdata] == collect(1.0:6.0)
    @test _pt_cell_color(f, [X[2, 2], X[3, 2], X[3, 3], X[2, 3]], [Y[2, 2], Y[3, 2], Y[3, 3], Y[2, 3]]) !== nothing
    N = [10.0i + j for i in 1:3, j in 1:4]                  # node values: each cell is the mean of its corners
    @test plot_pcolormesh(X, Y, N; hover = true).data[end][:customdata] ≈
        vec([(N[i, j] + N[i + 1, j] + N[i + 1, j + 1] + N[i, j + 1]) / 4 for i in 1:2, j in 1:3])
    # Finite node means survive sums outside Float64, on either drawing path.
    huge = [1e308 1e308; 1e308 -1e308]
    mesh = plot_pcolormesh([0, 1], [0, 1], huge; colornorm = :log, hover = true)
    @test _pt_wire(mesh.data[1])["z"] == [[log10(5e307)]]
    @test only(only(_pt_wire(mesh.data[1])["customdata"])) ≈ 5e307
    curv = plot_pcolormesh([0.0 0.1; 1.0 1.1], [0.0 1.0; 0.0 1.0], huge; colornorm = :log, hover = true)
    @test curv.data[end][:customdata] ≈ [5e307]
    huge[1, 1] = Inf
    @test _pt_wire(plot_pcolormesh([0, 1], [0, 1], huge; colornorm = :log, crange = (1, 100)).data[1])["z"] == [[nothing]]
    @test _pt_wire(mesh.data[1])["z"] == [[log10(5e307)]]
    # Rectilinear: one heatmap whose rows are C[:, j].
    x, y = [0.0, 1.0, 3.0], [0.0, 2.0, 3.0, 5.0]
    h = plot_pcolormesh(x, y, C).data[1]
    @test h[:type] == "heatmap" && h[:x] == x && h[:y] == y && h[:zmin] == 1.0 && h[:zmax] == 6.0
    @test _pt_wire(h)["z"] == [[C[1, j], C[2, j]] for j in 1:3]
    @test _pt_wire(plot_pcolormesh(reverse(x), y, C).data[1])["z"] == [[C[2, j], C[1, j]] for j in 1:3]
    Cn = copy(C)
    Cn[2, 1] = NaN
    lt = _pt_wire(plot_pcolormesh(x, y, Cn; colornorm = :log, hover = true).data[1])
    @test lt["z"][1][2] === nothing && lt["z"][2][1] ≈ log10(C[1, 2]) && lt["customdata"][2][1] == C[1, 2]
    @test !_pt_has(plot_pcolormesh(x, y, C).layout, :yaxis, :scaleanchor)      # matplotlib's auto aspect
    @test _lookup(plot_pcolormesh(x, y, C; equalar = true).layout, :yaxis, :scaleanchor) == "x"
    # Edges, hatches and log axes draw polygons.
    @test _pt_nrings(plot_pcolormesh(x, y, C; edgewidth = 1)) == 6
    @test _pt_nrings(plot_pcolormesh(x .+ 1, y, C; xscale = "log")) == 6
    for (call, needle) in ((() -> plot_pcolormesh(X, Y, ones(3, 3)), "(one value per cell)"),
            (() -> plot_pcolormesh(X, Y[:, 1:3], C), "`X` is 3x4 but `Y` is 3x3"),
            (() -> plot_pcolormesh(X, Y, C; color = "red"), "unsupported keyword argument(s) `color`"),
            (() -> plot_pcolormesh(0:2, 0:2, Any[1.0 "a"; 3.0 4.0]), "must be real numbers or missing"))
        @test occursin(needle, _pt_msg(call))
    end
end

@testset "plot_tripcolor" begin
    f = plot_tripcolor(_PT_TX, _PT_TY, _PT_TRI, [1.0, 2.0, 3.0, 4.0]; hover = true)
    @test _pt_nrings(f) == 4 && f.data[end][:customdata] == [1.0, 2.0, 3.0, 4.0]
    v = [0.0, 3.0, 6.0, 9.0, 12.0]                              # node values: the mean of the vertices
    @test plot_tripcolor(_PT_TX, _PT_TY, _PT_TRI, v; hover = true).data[end][:customdata] ≈ [sum(v[_PT_TRI[i, :]]) / 3 for i in 1:4]
    sq = [1 2 4; 1 4 3; 1 2 3; 2 4 3]                         # 4 nodes and 4 triangles
    @test plot_tripcolor(_PT_SQX, _PT_SQY, sq, [1.0, 2.0, 3.0, 4.0]; values_at = :cells, hover = true).data[end][:customdata] == [1.0, 2.0, 3.0, 4.0]
    masked = plot_tripcolor(_PT_TX, _PT_TY, _PT_TRI, [1.0, 2.0, 3.0, 40.0]; mask = [false, false, false, true])
    @test _pt_nrings(masked) == 3 && _lookup(_pt_carrier(masked), :marker, :cmax) == 3.0
    @test all(_lookup(t, :line, :width) == 0.5 for t in _pt_fills(plot_tripcolor(_PT_TX, _PT_TY, _PT_TRI, [1.0, 2, 3, 4]; edges = true)))
    # Gouraud shading: a linear field is reproduced exactly; outside pixels are gaps.
    lin(x, y) = 2.0 + 3.0x - 1.5y
    tx, ty = [0.0, 4.0, 1.0], [0.0, 1.0, 3.0]
    g = plot_tripcolor(tx, ty, [1 2 3], lin.(tx, ty); shading = :gouraud, resolution = 64).data[1]
    xc, yc, z = g[:x], g[:y], _pt_wire(g)["z"]
    filled = [(i, j) for j in eachindex(yc), i in eachindex(xc) if z[j][i] !== nothing]
    @test g[:type] == "heatmap" && length(xc) == 64 && !isempty(filled) && z[end][1] === nothing
    @test maximum(abs(z[j][i] - lin(xc[i], yc[j])) for (i, j) in filled) < 1e-12
    @test (g[:zmin], g[:zmax]) == extrema(lin.(tx, ty))
    @test isempty(plot_tripcolor(_PT_SQX, _PT_SQY, _PT_SQTRI, [0.0, 1, 1, 2]; shading = :gouraud, mask = [true, true]).data)
    for (call, needle) in (
            (() -> plot_tripcolor(_PT_TX, _PT_TY, _PT_TRI, [1.0, 2.0]), "one per node (5) or one per triangle (4)"),
            (() -> plot_tripcolor(_PT_TX, _PT_TY, permutedims(_PT_TRI), _PT_TX), "pass the transpose"),
            (() -> plot_tripcolor(_PT_TX, _PT_TY, [1 2 6], _PT_TX), "refers to node 6, outside 1:5"),
            (() -> plot_tripcolor(_PT_TX, _PT_TY, _PT_TRI, _PT_TX; mask = [true]), "`mask` has 1 entries"),
            (() -> plot_tripcolor(_PT_TX, _PT_TY, _PT_TRI, _PT_TX; shading = :phong), "`shading` must be :flat or :gouraud"),
            (() -> plot_tripcolor(_PT_TX, _PT_TY, _PT_TRI, [1.0, 2, 3, 4]; shading = :gouraud), "one entry per node (5)"),
            (() -> plot_tripcolor(_PT_TX .+ 1, _PT_TY, _PT_TRI, _PT_TX; shading = :gouraud, xscale = "log"), "shading = :flat"),
            (() -> plot_tripcolor([0.0, 1, 2], [0.0, 1, 2], [1 2 3], [1.0, 2, 3]; shading = :gouraud), "no area"))
        @test occursin(needle, _pt_msg(call))
    end
end

@testset "plot_triplot and plot_tricontour" begin
    t = plot_triplot(_PT_SQX, _PT_SQY, _PT_SQTRI).data[1]
    edges = Set(minmax((t[:x][k], t[:y][k]), (t[:x][k + 1], t[:y][k + 1])) for k in 1:3:length(t[:x]))
    @test length(edges) == 5 && ((0.0, 0.0), (1.0, 1.0)) in edges            # the shared diagonal once
    @test _pt_line_color(t) == "#000000" && t[:showlegend] === false
    s = plot_triplot(_PT_SQX, _PT_SQY, _PT_SQTRI; linewidth = 2, dash = "--", opacity = 0.5, legend = "mesh", mask = [false, true]).data[1]
    @test count(isnothing, s[:x]) == 2 && _lookup(s, :line, :dash) == "dash" && _lookup(s, :line, :width) == 2
    @test s[:opacity] == 0.5 && s[:name] == "mesh" && s[:showlegend] === true
    @test _pt_err(() -> plot_triplot(_PT_SQX, _PT_SQY, _PT_SQTRI; dash = "wavy")) isa ArgumentError

    # v = x on the unit square: the 0.5 level is the line x = 0.5.
    c = plot_tricontour(_PT_SQX, _PT_SQY, _PT_SQTRI, _PT_SQX; levels = [0.5]).data[1]
    @test all(==(0.5), c[:x]) && sort(c[:y]) == [0.0, 0.5, 1.0]
    # Rescaling the values, even over an overflowing span, leaves the geometry.
    wide = ifelse.(_PT_SQX .== 0, -1e308, 1e308)
    cross = only(plot_tricontour(_PT_SQX, _PT_SQY, _PT_SQTRI, wide; levels = [0.0]).data)
    @test cross[:x] == c[:x] && cross[:y] == c[:y]
    auto = plot_tricontour(_PT_SQX, _PT_SQY, _PT_SQTRI, wide; levels = 3)
    @test length(auto.data) == 3 && all(t -> all(0 .< t[:x] .< 1), auto.data)
    @test length(unique(_pt_line_color(t) for t in auto.data)) == 3
    tiny = nextfloat(0.0)
    short = only(plot_tricontour(_PT_SQX, _PT_SQY, _PT_SQTRI, 2tiny .* _PT_SQX).data)
    @test short[:x] == c[:x] && occursin("4.94066×10<sup>−324</sup>", short[:hovertemplate])
    @test isempty(plot_tricontour(_PT_SQX, _PT_SQY, _PT_SQTRI, tiny .* _PT_SQX).data)
    @test_throws ArgumentError plot_tricontour(_PT_SQX, _PT_SQY, _PT_SQTRI, _PT_SQX; levels = big(typemax(Int)) + 1)
    # A peak in the middle gives a closed loop.
    loop = plot_tricontour(_PT_TX, _PT_TY, _PT_TRI, [0.0, 0.0, 0.0, 0.0, 1.0]; levels = [0.5]).data[1]
    @test (loop[:x][1], loop[:y][1]) == (loop[:x][end], loop[:y][end])
    # A level count picks round levels inside the data; each level its own colour.
    n = plot_tricontour(_PT_SQX, _PT_SQY, _PT_SQTRI, _PT_SQX .+ _PT_SQY; levels = 3)
    @test [t[:hovertemplate] for t in n.data] == ["0.5<extra></extra>", "1<extra></extra>", "1.5<extra></extra>"]
    @test length(unique(_pt_line_color(t) for t in n.data)) == 3
    @test isempty(plot_tricontour(_PT_SQX, _PT_SQY, _PT_SQTRI, ones(4)).data)
    fixed = plot_tricontour(_PT_SQX, _PT_SQY, _PT_SQTRI, _PT_SQX; levels = [0.25, 0.75], color = :red, dash = ":")
    @test all(_pt_line_color(t) == "#FF0000" && _lookup(t, :line, :dash) == "dot" for t in fixed.data)
    # Labels: one per level, at the middle of its line, in its colour.
    lab = plot_tricontour(_PT_SQX, _PT_SQY, _PT_SQTRI, _PT_SQX; levels = [0.25, 0.75], showlabels = true, label_fontsize = 9)
    l = lab.data[end]
    @test l[:mode] == "text" && l[:text] == ["0.25", "0.75"] && l[:x] ≈ [0.25, 0.75] && l[:y] ≈ [0.5, 0.5]
    @test _lookup(l, :textfont, :color) == [_pt_line_color(t) for t in lab.data[1:2]]
    small = plot_tricontour(_PT_TX, _PT_TY, _PT_TRI, 1e-6 .* (2 .* _PT_TX .+ 3 .* _PT_TY); showlabels = true, levels = 4)
    @test small.data[end][:text] == ["10<sup>−6</sup>", "2×10<sup>−6</sup>", "3×10<sup>−6</sup>", "4×10<sup>−6</sup>"]
    @test sort(plot_tricontour(_PT_SQX, _PT_SQY, _PT_SQTRI, [0.0, 1.0, NaN, 1.0]; levels = [0.5]).data[1][:y]) == [0.0, 0.5]
    # A triangle lost to a gap cannot widen the plotted range of levels.
    x = [0.0, 1, 0, 2, 3, 2]
    y = [0.0, 0, 1, 0, 0, 1]
    triangles = [1 2 3; 4 5 6]
    values = [0.0, 1, 2, 1e6, 1e6, NaN]
    only_valid = plot_tricontour(x, y, triangles, values; levels = 3, mask = [false, true])
    with_gap = plot_tricontour(x, y, triangles, values; levels = 3)
    @test length(with_gap.data) == 3
    @test [t[:hovertemplate] for t in with_gap.data] == [t[:hovertemplate] for t in only_valid.data]
    for (call, needle) in (
            (() -> plot_tricontour(_PT_SQX, _PT_SQY, _PT_SQTRI, _PT_SQX; levels = [0.5, 0.2]), "strictly increasing"),
            (() -> plot_tricontour(_PT_SQX, _PT_SQY, _PT_SQTRI, _PT_SQX; levels = 0), "must be >= 1"),
            (() -> plot_tricontour(_PT_SQX, _PT_SQY, _PT_SQTRI, [1.0, 2.0]), "`values` has 2 entries for 4 nodes"),
            (() -> plot_tricontour(_PT_SQX, _PT_SQY, [1 2 1e308; 2 3 4], _PT_SQX), "refers to node 1.0e308"))
        @test occursin(needle, _pt_msg(call))
    end
end

@testset "meshes: mutators, SubplotFigure cells and errors before any change" begin
    sf = subplots(1, 2; sync = false)
    @test plot_polygons!(sf, _PT_QX, _PT_QY, _PT_QUADS, [0.0, 4.0]; row = 1, col = 2, coloraxis = "coloraxis2") === sf
    @test all(t[:xaxis] == "x2" for t in sf.plot.data) && _lookup(sf.plot.layout, :yaxis2, :scaleanchor) == "x2"
    # A later call on another cell shares the numbered colour axis.
    plot_tripcolor!(sf, _PT_TX, _PT_TY, _PT_TRI, [0.0, 8.0, 8.0, 8.0]; row = 1, col = 1, coloraxis = "coloraxis2")
    @test _lookup(sf.plot.layout, :coloraxis2, :cmax) == 4.0
    plot_pcolormesh!(sf, [0.0, 1.0, 2.0], [0.0, 1.0], [1.0 2.0]'; row = 1, col = 1)
    plot_tricontour!(sf, _PT_TX, _PT_TY, _PT_TRI, _PT_TX; row = 1, col = 2, levels = [0.5], yticks = [0, 0.5, 1])
    @test sf.plot.data[end][:yaxis] == "y2" && _lookup(sf.plot.layout, :yaxis2, :tickvals) == [0, 0.5, 1]
    @test_logs (:warn, r"ignores figure-level keyword") plot_polygons!(sf, _PT_QX, _PT_QY, _PT_QUADS; row = 1, col = 1, title = "t")
    ins = _pt_inset_sf()
    plot_tripcolor!(ins, _PT_TX, _PT_TY, _PT_TRI, _PT_TX; inset = 1)
    @test all(t[:xaxis] == "x2" for t in ins.plot.data) && _lookup(ins.plot.layout, :yaxis2, :scaleanchor) == "x2"
    p = plot_scatter(1:3, [10.0, 20.0, 30.0])
    plot_pcolormesh!(p, 0:4, 0:3, _PT_G; secondary_y = true, yrange = (0, 4))
    @test p.data[2][:yaxis] == "y2" && _lookup(p.layout, :yaxis2, :range) == [0, 4]
    with_style(; linewidth = 3) do
        @test _lookup(plot_triplot(_PT_TX, _PT_TY, _PT_TRI).data[1], :line, :width) == 3
    end

    calls = ((plot_polygons!, (_PT_QX, _PT_QY, _PT_QUADS)), (plot_pcolormesh!, ([0.0, 1.0], [0.0, 1.0], ones(1, 1))),
        (plot_tripcolor!, (_PT_TX, _PT_TY, _PT_TRI, _PT_TX)), (plot_triplot!, (_PT_TX, _PT_TY, _PT_TRI)),
        (plot_tricontour!, (_PT_TX, _PT_TY, _PT_TRI, _PT_TX)))
    for (mutate!, args) in calls
        fig = plot_polygons([[0.0, 1.0, 0.5]], [[0.0, 0.0, 1.0]])
        @test _pt_rejects(() -> mutate!(fig, args...; show = true), fig)
        @test _pt_rejects(() -> mutate!(fig, args...; row = 1, col = 1), fig)
        @test _pt_rejects(() -> mutate!(fig, args...; nope = 1), fig)
        cell = subplots(1, 2; sync = false)
        @test _pt_rejects(() -> mutate!(cell, args...; row = 3, col = 1), cell)
        @test _pt_rejects(() -> mutate!(cell, args...; row = 1), cell)
    end
    p3 = Plot(PlotlySupply.PlotlyBase.scatter3d(x = [1], y = [1], z = [1]))
    @test occursin("plot_polygons!: this figure is a 3-D scene plot; a Cartesian (x/y) trace cannot be added",
        _pt_msg(() -> plot_polygons!(p3, [[0.0, 1.0, 0.5]], [[0.0, 0.0, 1.0]])))
end

@testset "meshes: log colour bars of a shared axis label its whole range" begin
    # Log polygons joining a shared 1..1e6 log colour axis widened its
    # limits but wrote the decade ticks of their own value: the six-decade
    # bar showed the single tick "12".
    wide = [10.0^(ix + iy) for ix in 0:3, iy in 0:3]       # 1 .. 1e6
    decades(top) = (collect(0.0:top), [k == 0 ? "1" : k == 1 ? "10" : "10<sup>$(k)</sup>" for k in 0:top])
    log_bar(fig) = (b = (_pt_plot(fig).layout, :coloraxis, :colorbar);
        (collect(Float64, _lookup(b..., :tickvals)), collect(_lookup(b..., :ticktext))))
    square = ([[5.0, 6.0, 6.0, 5.0]], [[0.0, 0.0, 1.0, 1.0]])
    f = plot_heatmap(0:3, 0:3, wide; colornorm = :log, coloraxis = :shared)
    plot_polygons!(f, square..., [12.0]; colornorm = :log, coloraxis = :shared)
    @test (_lookup(f.layout, :coloraxis, :cmin), _lookup(f.layout, :coloraxis, :cmax)) == (0.0, 6.0)
    @test log_bar(f) == decades(6)
    t = plot_heatmap(0:3, 0:3, wide; colornorm = :log, coloraxis = :shared)
    plot_tripcolor!(t, _PT_TX .+ 5, _PT_TY, _PT_TRI, [12.0, 13.0, 14.0, 15.0]; colornorm = :log, coloraxis = :shared)
    @test log_bar(t) == decades(6)
    # Ticks a call gives, and the ticks of a mesh alone on its axis, stay.
    own = plot_heatmap(0:3, 0:3, wide; colornorm = :log, coloraxis = :shared)
    plot_polygons!(own, square..., [12.0]; colornorm = :log, coloraxis = :shared, colorbar_ticks = [10, 100])
    @test log_bar(own)[1] == [1.0, 2.0]
    alone = plot_polygons(square..., [12.0]; colornorm = :log, coloraxis = :shared)
    @test log_bar(alone)[2] == ["12"]
    # An axis with a member of a linear norm is not one log scale: the decade
    # ticks over its whole range labelled the plain values of a 0..50
    # heatmap "1", "10⁷", ..., "10⁴⁹". The log call keeps the ticks of its
    # own values there, as in 2.0.1 (one colour axis maps every member
    # through one norm; `shared_colorbar!` refuses such a mix).
    linear = reshape(collect(range(0, 50; length = 16)), 4, 4)
    for add! in ((f -> plot_polygons!(f, square..., [12.0]; colornorm = :log, coloraxis = :shared)),
            (f -> plot_tripcolor!(f, _PT_TX .+ 5, _PT_TY, _PT_TRI, [12.0, 13.0, 14.0, 15.0]; colornorm = :log, coloraxis = :shared)),
            (f -> plot_heatmap!(f, 5:8, 0:3, wide; colornorm = :log, coloraxis = :shared)))
        f = plot_heatmap(0:3, 0:3, linear; coloraxis = :shared)
        add!(f)
        labels = log_bar(f)[2]
        @test !isempty(labels) && all(l -> !occursin("<sup>", l) || parse(Int, match(r"<sup>(\d+)</sup>", l)[1]) <= 6, labels)
    end
end

@testset "meshes: a SubplotFigure cell shares a colour axis with the other cells" begin
    # A mesh in one cell joining a colour axis that a heatmap in another
    # cell uses with automatic limits wrote limits over its own values only
    # ((49.5, 50.5) where a Plot gets (0, 50.5)), so the heatmap was clamped.
    z = reshape(collect(range(0, 50; length = 16)), 4, 4)
    square = ([[5.0, 6.0, 6.0, 5.0]], [[0.0, 0.0, 1.0, 1.0]])
    limits(fig) = (_lookup(_pt_plot(fig).layout, :coloraxis, :cmin), _lookup(_pt_plot(fig).layout, :coloraxis, :cmax))
    p = plot_heatmap(0:3, 0:3, z; coloraxis = :shared)
    plot_polygons!(p, square..., [50.0]; coloraxis = :shared)
    @test limits(p) == (0.0, 50.5)
    for range_kw in (NamedTuple(), (xrange = (4, 7),))
        sf = subplots(1, 2; sync = false)
        plot_heatmap!(sf, 0:3, 0:3, z; row = 1, col = 1, coloraxis = :shared)
        plot_polygons!(sf, square..., [50.0]; row = 1, col = 2, coloraxis = :shared, range_kw...)
        @test limits(sf) == (0.0, 50.5)
    end
    sf = subplots(1, 2; sync = false)
    plot_heatmap!(sf, 0:3, 0:3, z; row = 1, col = 1, coloraxis = :shared)
    plot_tripcolor!(sf, _PT_TX, _PT_TY, _PT_TRI, fill(50.0, 4); row = 1, col = 2, coloraxis = :shared)
    @test limits(sf) == (0.0, 50.5)
    # The log decade ticks span the members of every cell.
    wide = [10.0^(ix + iy) for ix in 0:3, iy in 0:3]
    cells = subplots(1, 2; sync = false)
    plot_heatmap!(cells, 0:3, 0:3, wide; row = 1, col = 1, colornorm = :log, coloraxis = :shared)
    plot_polygons!(cells, square..., [12.0]; row = 1, col = 2, colornorm = :log, coloraxis = :shared)
    @test limits(cells) == (0.0, 6.0)
    @test collect(Float64, _lookup(cells.plot.layout, :coloraxis, :colorbar, :tickvals)) == collect(0.0:6.0)
end

# ─── shared mutator transaction on a live window ────────────────────────────

@testset "plot-type mutators on a SyncPlot: one renderer transaction, none on error" begin
    calls = (
        sp -> plot_scatter!(sp, 1:3, [3, 2, 1]; legend = "b"), sp -> plot_stem!(sp, 1:3, [1, 2, 3]),
        sp -> plot_area!(sp, 1:3, [1, 2, 3]), sp -> plot!(sp, 1:3, [2, 2, 2]),
        sp -> plot_bar!(sp, [1, 2]; secondary_y = true), sp -> plot_histogram!(sp, [randn(20), randn(20)]),
        sp -> plot_box!(sp, randn(10)), sp -> plot_violin!(sp, randn(10)), sp -> plot_histogram2d!(sp, randn(30), randn(30)),
        sp -> plot_heatmap!(sp, _PT_G), sp -> plot_contour!(sp, _PT_G), sp -> plot_quiver!(sp, [1.0], [1.0], [1.0], [0.0]),
        sp -> plot_streamlines!(sp, 0:3, 0:2, ones(4, 3), ones(4, 3)), sp -> plot_image!(sp, zeros(UInt8, 2, 2, 3)),
        sp -> plot_matrix!(sp, _PT_G), sp -> plot_polygons!(sp, [[0.0, 1.0, 0.5]], [[0.0, 0.0, 1.0]]),
        sp -> plot_tripcolor!(sp, _PT_TX, _PT_TY, _PT_TRI, _PT_TX; shading = :gouraud),
        sp -> plot_tricontour!(sp, _PT_TX, _PT_TY, _PT_TRI, _PT_TX; levels = [0.5]),
    )
    for call in calls
        sp, scripts = _pt_syncplot(plot_scatter(1:3, 1:3))
        @test call(sp) === nothing
        @test length(sp.plot.data) >= 2 && !isempty(scripts)
    end
    sp, scripts = _pt_syncplot(plot_scatter(1:3, 1:3; title = "keep"))
    for bad in (sp -> plot_scatter!(sp, 1:3, [1, 2]), sp -> plot_bar!(sp, [1, 2]; error_y = [0.1]),
            sp -> plot_heatmap!(sp, _PT_G; show = true), sp -> plot_triplot!(sp, _PT_TX, _PT_TY, _PT_TRI; dash = "zigzag"))
        @test _pt_rejects(() -> bad(sp), sp)
    end
    @test isempty(scripts)
end

@testset "constructors: unknown keywords, kinds of figure, bins and coordinates" begin
    x = [1.0, 2.0, 3.0]; y = [1.0, 3.0, 2.0]
    Z = [1.0 2.0 3.0; 4.0 5.0 6.0; 7.0 8.0 9.0]
    o = [1.0, 2.0, 3.0]; h = o .+ 1; l = o .- 0.5; c = o .+ 0.5
    # Every constructor rejects an unknown keyword itself, naming it.
    calls = ((plot_stem, (x, y)), (plot_area, (x, y)), (plot_bar, (y,)), (plot_histogram, (y,)), (plot_box, (y,)),
        (plot_violin, (y,)), (plot_histogram2d, (x, y)), (plot_scatterpolar, (x, y)), (plot_heatmap, (Z,)),
        (plot_contour, (Z,)), (plot_quiver, (x, y, y, x)), (plot_image, (zeros(UInt8, 2, 2, 3),)),
        (plot_candlestick, (x, o, h, l, c)), (plot_ohlc, (x, o, h, l, c)), (plot_waterfall, (["a", "b"], [1.0, 2.0])),
        (plot_funnel, ([3.0, 2.0], ["a", "b"])), (plot_funnelarea, ([3.0, 2.0],)), (plot_pie, ([1.0, 2.0],)),
        (plot_sunburst, (["a", "b"], ["", "a"])), (plot_treemap, (["a", "b"], ["", "a"])), (plot_indicator, (3.0,)),
        (plot_sankey, ([0], [1], [1.0])), (plot_parcoords, (["a" => x, "b" => y],)), (plot_ternary, (x, y, x)),
        (plot_band, (x, y .- 0.5, y .+ 0.5)), (plot_segments, (x, y, x .+ 0.5, y .+ 0.5)), (plot_vlines, (x, 1.0, 2.0)),
        (plot_hlines, (y, 1.0, 2.0)), (plot_ecdf, (y,)), (plot_kde, (y,)), (plot_complex, (cis.(x),)),
        (plot_matrix, (Z,)), (plot_streamlines, (x, x, Z, Z')))
    for (ctor, args) in calls
        @test startswith(_pt_msg(() -> ctor(args...; bogus_kw = 1)), "$(nameof(ctor)): unsupported keyword argument(s) `bogus_kw`")
    end
    # A trace of another subplot kind is refused by a Plot of one kind.
    s = plot_surface(x, x, Z)
    pol = plot_scatterpolar([0.0, 90, 180], [1.0, 2, 3])
    cart = plot_scatter(x, y)
    pie = plot_pie([1.0, 2, 3])
    for (call, fig) in ((() -> plot_scatter!(s, x, y), s), (() -> plot_scatter!(pol, x, y), pol),
            (() -> plot_heatmap!(pie, x, x, Z), pie), (() -> plot_scatterpolar!(cart, [0.0, 90], [1.0, 2]), cart),
            (() -> plot_pie!(cart, [1.0, 2]), cart), (() -> plot_sunburst!(cart, ["a", "b"], ["", "a"]), cart),
            (() -> plot_sankey!(cart, [0], [1], [1.0]), cart), (() -> plot_sankey!(pol, [0], [1], [1.0]), pol),
            (() -> plot_parcoords!(cart, ["a" => [1, 2], "b" => [2, 1]]), cart), (() -> plot_indicator!(cart, 42), cart))
        @test _pt_rejects(call, fig)
    end
    for (who, call) in (("plot_sankey!", () -> plot_sankey!(cart, [0], [1], [1.0])),
            ("plot_parcoords!", () -> plot_parcoords!(cart, ["a" => [1, 2], "b" => [2, 1]])),
            ("plot_indicator!", () -> plot_indicator!(cart, 42)))
        @test startswith(_pt_msg(call), "$(who): this figure is a Cartesian (x/y) plot; a pie/domain trace cannot be added")
    end
    # The domain traces join a domain figure (or an empty one).
    dom = plot_pie([1.0, 2])
    plot_sankey!(dom, [0], [1], [1.0]); plot_parcoords!(dom, ["a" => [1, 2], "b" => [2, 1]]); plot_indicator!(dom, 42)
    @test [t[:type] for t in dom.data] == ["pie", "sankey", "parcoords", "indicator"]
    empty_fig = Plot()
    plot_indicator!(empty_fig, 42)
    @test only(empty_fig.data)[:type] == "indicator"
    sun = plot_sunburst(["a", "b"], ["", "a"])
    plot_treemap!(sun, ["c", "d"], ["", "c"])
    @test length(sun.data) == 2
    # Explicit bins count only the samples inside them, also far outside ones.
    for (v, scale) in (([0.5, 1.5, 1e300], ""), ([0.5, 1.5, -1e300], ""), ([0.5, 1.5, 1e300], "log"))
        f = plot_histogram(v; bins = (scale == "log" ? 0.1 : 0, 3, 1), xscale = scale)
        @test sum(f.data[1][:y]) == 2
        @test PlotlySupply._finalize_figure!(f) === false
    end
    # Automatic bin counts are bounded like explicit bins.
    lx = exp.(range(-2, 2; length = 200))
    @test startswith(_pt_msg(() -> plot_histogram(lx; xscale = "log", nbinsx = 10^6)), "plot_histogram:")
    @test 1 <= length(plot_histogram(lx; xscale = "log", nbinsx = 40).data[1][:y]) <= 41
    # Time and Period values are not coordinates; dates are.
    D = _PT_Dates
    for (who, call) in (("plot_bar", () -> plot_bar(["a", "b", "c"], [D.Day(1), D.Day(2), D.Day(7)])),
            ("plot_histogram", () -> plot_histogram([D.Day(1), D.Day(2), D.Day(5)])),
            ("plot_box", () -> plot_box([D.Minute(1), D.Minute(3), D.Minute(9)])),
            ("plot_candlestick", () -> plot_candlestick([D.Time(1), D.Time(2)], o[1:2], h[1:2], l[1:2], c[1:2])))
        @test startswith(_pt_msg(call), "$(who): `") && occursin("DateTime", _pt_msg(call))
    end
    @test plot_bar([D.Date(2024, 1, 1), D.Date(2024, 1, 2)], [1, 2]) isa Plot
end

@testset "non-real numeric coordinates cannot become category labels" begin
    data = _PT_NonReal.([1.0, 4.0, 9.0])
    x = 1:3
    for (who, call) in (("plot_scatter", () -> plot_scatter(x, data)),
            ("plot_bar", () -> plot_bar(x, Any[1.0, data[2], 9.0])),
            ("plot_histogram", () -> plot_histogram(data)),
            ("plot_box", () -> plot_box(data)))
        msg = _pt_msg(call)
        @test startswith(msg, "$(who): ") && occursin("strip the units", msg)
    end
    dates = [_PT_Dates.Date(2024, 1, i) for i in 1:3]
    categories = ["first", "second", "third"]
    @test only(plot_scatter(dates, categories).data).fields[:x] === dates
    @test only(plot_bar(categories, x).data).fields[:x] === categories
end

@testset "rational data reach plotly.js as numbers" begin
    # JSON.jl writes a Rational as {"num": .., "den": ..}, which plotly.js
    # cannot draw; every figure PlotlySupply writes has numbers instead.
    q = [1 // 2, 1 // 3, 1 // 4]
    rational_json(s) = occursin("\"num\"", s) || occursin("\"den\"", s)
    figures = Any[
        plot_scatter(1:3, q), plot_scatter(q, 1:3), plot_scatter(1:3, Real[1, 1 // 2, 2.0]),
        plot_scatter(1:3, [1.0, 2.0, 3.0]; error_y = [1 // 10, 1 // 10, 1 // 10], error_x = (q, q)),
        plot_stem(1:3, q), plot_area(1:3, q), plot_scatterpolar(q, [0, 90, 180]),
        plot_bar([1, 2, 3], q; base = 1 // 2, error_y = q), plot_histogram(q), plot_box(q), plot_violin([q; 1 // 5]),
        plot_heatmap([1 // 2 1 // 3; 1 // 4 1 // 5]), plot_contour([1 // 2 1 // 3 1; 1 // 4 1 // 5 2; 1 2 3]),
        plot_surface([1 // 2 1 // 3; 1 // 4 1 // 5]), plot_scatter3d(q, q, q), plot_pie(q),
        plot_candlestick([1, 2], [1 // 2, 1], [2, 3], [0, 1 // 3], [1, 2]),
    ]
    for fig in figures
        p = _pt_plot(fig)
        @test !rational_json(json(fig)) && !rational_json(PlotlySupply._json_js(p.data))
        @test !rational_json(String(savefig(fig; format = "json")))
    end
    fig = plot_scatter(1:3, q; xrange = (1 // 2, 7 // 2))
    add_hrect!(fig, 1 // 4, 3 // 4)
    wire = _pt_wire(_pt_plot(fig))
    @test wire["data"][1]["y"] == [0.5, 1 / 3, 0.25] && wire["layout"]["xaxis"]["range"] == [0.5, 3.5]
    @test (wire["layout"]["shapes"][1]["y0"], wire["layout"]["shapes"][1]["y1"]) == (0.25, 0.75)
    @test _pt_plot(fig).data[1][:y] === q                          # the figure keeps the caller's vector
    model = tempname()
    try
        PlotlySupply._write_syncplot_model(model, _pt_plot(fig))
        @test !rational_json(read(model, String))
    finally
        rm(model; force = true)
    end
end

@testset "contours over huge spans, marker symbols of plotly.js 2.35.2" begin
    X = [1.0, 2.0, 3.0]
    Zh = [1e308 -1e308 0; 0 1 2; 3 4 5]
    @test occursin("largest Float64", _pt_msg(() -> plot_contour(X, X, Zh)))
    @test occursin("largest Float64", _pt_msg(() -> plot_contour(X, X, [1.0 2 3; 4 5 6; 7 8 9]; levels = [-1e308, 0, 1e308])))
    fig = plot_scatter(1:3, 1:3)
    @test _pt_rejects(() -> plot_contour!(fig, X, X, Zh), fig)
    # Levels of the user's over such data are drawn.
    @test PlotlySupply._finalize_figure!(plot_contour(X, X, Zh; levels = [0.0, 2.0, 4.0])) === false
    for symbol in ("arrow", "arrow-open", "arrow-wide", "53", "153")
        f = plot_scatter([1.0, 2.0], [1.0, 2.0]; mode = "markers", marker_symbol = symbol)
        @test _lookup(f.data[1], :marker, :symbol) == symbol
    end
    @test occursin("unknown marker symbol", _pt_msg(() -> plot_scatter([1.0], [1.0]; marker_symbol = "arrow-sideways")))
end

@testset "histogram bin geometry and integer limits" begin
    huge_count = big(typemax(Int)) + 1
    @test PlotlySupply._stats_auto_bin_count(-0.5, 100_000_999.5, 1000.0, "plot_histogram2d") == 100_001
    @test occursin("`nbinsx`", _pt_msg(() -> plot_histogram([1, 2]; nbinsx = huge_count)))
    @test occursin("`nbinsy`", _pt_msg(() -> plot_histogram2d([1, 2], [1, 2]; nbinsy = huge_count)))
    @test occursin("distinct finite bin edges", _pt_msg(() -> plot_histogram([1e17, nextfloat(1e17)];
        bins = (1e17, nextfloat(1e17), 0.5), histnorm = "density")))
    @test occursin("positive on a logarithmic axis",
        _pt_msg(() -> plot_histogram([1e-290, 1e290]; xscale = "log")))
    @test startswith(_pt_msg(() -> plot_histogram2d([-1e308, 1e308], [1.0, 2.0]; colornorm = :log)),
        "plot_histogram2d:")
    # One automatic axis can expand the actual grid beyond the declared limit.
    x = [zeros(4095); 1.0]
    y = [zeros(4094); 1e4; 1e8]
    @test occursin("At most 10000000 cells", _pt_msg(() -> plot_histogram2d(x, y; nbinsx = 100_000, colornorm = :log)))
    ordinary = only(plot_histogram([0.0, 0.5, 1.0, 2.0]; bins = (0, 2, 1), histnorm = "probability density").data)
    @test ordinary[:y] == [0.5, 0.5] && ordinary[:width] == [1.0, 1.0]
end

@testset "KDE density is invariant under changes of units" begin
    data = [1.0, 1.1, 1.15, 1.26, 1.3]
    for (scale, rule) in ((1e160, :scott), (1e-170, :silverman))
        reference = only(plot_kde(data; bandwidth = rule, npoints = 31).data)
        scaled = only(plot_kde(scale .* data; bandwidth = rule, npoints = 31).data)
        @test scaled[:x] ./ scale ≈ reference[:x] rtol = 1e-13
        @test scaled[:y] .* scale ≈ reference[:y] rtol = 1e-13
    end
    @test occursin("`npoints`", _pt_msg(() -> plot_kde(data; npoints = big(typemax(Int)) + 1)))
end

@testset "advanced chart coordinate validation" begin
    for (a, b, c) in ((Int8[60], Int8[50], Int8[30]), (UInt8[200], UInt8[56], UInt8[0]))
        trace = only(plot_ternary(a, b, c).data)
        @test trace.fields[:a] === a && trace.fields[:b] === b && trace.fields[:c] === c
    end
    @test_throws ArgumentError plot_ternary([0], [0], [0])
    data = [2.0, 1.0]
    categories = ["first", "second"]
    waterfall = plot_waterfall(categories, data)
    funnel = plot_funnel(data, categories)
    @test only(waterfall.data).fields[:x] === categories
    @test only(funnel.data).fields[:y] === categories
    @test _pt_rejects(() -> plot_waterfall!(waterfall, Any[1, 2im], data), waterfall)
    @test _pt_rejects(() -> plot_funnel!(funnel, data, Any[1, _PT_Dates.Day(1)]), funnel)
end
