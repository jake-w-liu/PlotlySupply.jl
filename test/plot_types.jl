using Test, PlotlySupply

isdefined(@__MODULE__, :_PLOTLYSUPPLY_TESTUTILS) || include("testutils.jl")

# The 2-D plot functions: one table for the common behaviour, then one testset per feature.

const _PT_Dates = PlotlySupply.Dates
_pt_plot(fig) = PlotlySupply._plot_obj(fig)
_pt_msg(f) = try
    f(); "no error"
catch e
    e isa ArgumentError ? e.msg : repr(e)
end
# What plotly.js receives (non-finite numbers as null).
_pt_wire(x) = PlotlySupply.PlotlyBase.JSON.parse(PlotlySupply.PlotlyBase.JSON.json(x; PlotlySupply._JSON_NONFINITE_AS_NULL...))
_pt_snapshot(fig) = (p = _pt_plot(fig); (repr(p.layout.fields), [repr(t.fields) for t in p.data]))
# `call` throws an ArgumentError and leaves `fig` as it was.
function _pt_rejects(call, fig)
    before = _pt_snapshot(fig)
    err = try call(); nothing catch e; e end
    return err isa ArgumentError && _pt_snapshot(fig) == before
end
# Each (call, words) pair must fail with an ArgumentError containing the words.
_pt_errors(cases...) = foreach(((call, words),) -> @test(occursin(words, _pt_msg(call))), cases)
_pt_has(obj, keys...) = try _lookup(obj, keys...); true catch e; e isa KeyError ? false : rethrow() end

const _PT_X = [0.0, 1.0, 3.0, 6.0]
const _PT_Y = [10.0, 20.0, 40.0]
const _PT_U = [x + 10y for x in _PT_X, y in _PT_Y]          # U[ix, iy] on a non-uniform grid
const _PT_TX, _PT_TY = [0.0, 1.0, 0.0, 1.0, 0.5], [0.0, 0.0, 1.0, 1.0, 0.5]    # a unit square cut into 4 triangles
const _PT_TRI = [1 2 5; 2 4 5; 4 3 5; 3 1 5]

# ─── every plot function ────────────────────────────────────────────────────
# name => (arguments, trace type, (trace field => value) checks). The kind of a
# figure ("xy" or "domain") follows from the trace type.
const _PT_CASES = let x = [1.0, 2.0, 3.0], y = [2.0, 5.0, 3.0], Z = [1.0 2.0; 3.0 4.0]
    ohlc = (x, [2.0, 3, 4], [3.0, 4, 5], [1.0, 2, 3], [2.5, 3.5, 4.5])
    tri = (_PT_TX, _PT_TY, _PT_TRI)
    (
        :plot_scatter => ((x, y), "scatter", (:x => x, :y => y)),
        :plot_stem => ((x, y), "scatter", ()),
        :plot_area => ((x, y), "scatter", (:x => x, :y => y, :fill => "tozeroy")),
        :plot_bar => ((x, y), "bar", (:x => x, :y => y)),
        :plot_histogram => ((y,), "histogram", (:x => y,)),
        :plot_box => ((y,), "box", (:y => y,)),
        :plot_violin => ((y,), "violin", (:y => y,)),
        :plot_histogram2d => ((x, y), "histogram2d", (:x => x, :y => y)),
        :plot_scatterpolar => (([0, 90, 180], y), "scatterpolar", (:theta => [0, 90, 180], :r => y)),
        :plot_heatmap => ((Z,), "heatmap", ()),
        :plot_contour => ((Z,), "contour", ()),
        :plot_quiver => ((x, y, y, x), "scatter", ()),
        :plot_streamlines => ((0:3, 0:2, ones(4, 3), zeros(4, 3)), "scatter", ()),
        :plot_image => ((zeros(UInt8, 2, 2, 3),), "image", ()),
        :plot_matrix => ((Z,), "heatmap", ()),
        :plot_polygons => (([[0.0, 1.0, 0.5]], [[0.0, 0.0, 1.0]]), "scatter", (:fill => "toself",)),
        :plot_pcolormesh => (([0.0, 1.0], [0.0, 1.0], fill(2.0, 1, 1)), "heatmap", ()),
        :plot_tripcolor => ((tri..., [1.0, 2, 3, 4]), "scatter", ()),
        :plot_triplot => (tri, "scatter", (:mode => "lines",)),
        :plot_tricontour => ((tri..., _PT_TX), "scatter", ()),
        :plot_band => ((x, y .- 1, y .+ 1), "scatter", (:fill => "toself",)),
        :plot_segments => ((x, y, x .+ 1, y), "scatter", ()),
        :plot_vlines => ((x, 0, 1), "scatter", ()),
        :plot_hlines => ((y, 0, 1), "scatter", ()),
        :plot_ecdf => ((y,), "scatter", (:x => [2.0, 2, 3, 5], :y => [0, 1 / 3, 2 / 3, 1])),
        :plot_kde => ((y,), "scatter", ()),
        :plot_complex => (([1 + 2im, 3 - 1im],), "scatter", (:x => [1, 3], :y => [2, -1])),
        :plot_candlestick => (ohlc, "candlestick", (:x => x, :close => ohlc[5])),
        :plot_ohlc => (ohlc, "ohlc", (:x => x, :open => ohlc[2])),
        :plot_waterfall => ((["a", "b"], [2.0, -1.0]), "waterfall", (:x => ["a", "b"], :y => [2.0, -1.0])),
        :plot_funnel => (([3.0, 2.0], ["a", "b"]), "funnel", (:x => [3.0, 2.0], :y => ["a", "b"])),
        :plot_ternary => (([1.0, 2], [2.0, 1], [1.0, 1]), "scatterternary", (:a => [1.0, 2], :b => [2.0, 1], :c => [1.0, 1])),
        :plot_funnelarea => (([3.0, 2.0],), "funnelarea", (:values => [3.0, 2.0],)),
        :plot_pie => (([3.0, 2.0],), "pie", (:values => [3.0, 2.0],)),
        :plot_sunburst => ((["a", "b"], ["", "a"]), "sunburst", (:labels => ["a", "b"], :parents => ["", "a"])),
        :plot_treemap => ((["a", "b"], ["", "a"]), "treemap", (:labels => ["a", "b"], :parents => ["", "a"])),
        :plot_indicator => ((42.0,), "indicator", (:value => 42.0,)),
        :plot_sankey => (([0], [1], [3.0]), "sankey", ()),
        :plot_parcoords => ((["a" => [1.0, 2.0], "b" => [2.0, 1.0]],), "parcoords", ()),
    )
end
const _PT_OTHER_KIND = ("scatterpolar", "scatterternary", "pie", "funnelarea", "sunburst", "treemap", "indicator", "sankey", "parcoords")
# Functions whose series take a legend name through `legend`.
const _PT_NO_LEGEND = (:plot_heatmap, :plot_contour, :plot_image, :plot_matrix, :plot_pcolormesh, :plot_tripcolor,
    :plot_tricontour, :plot_pie, :plot_funnelarea, :plot_sunburst, :plot_treemap, :plot_indicator, :plot_sankey,
    :plot_parcoords, :plot_histogram2d)
const _PT_NO_COLOR = (:plot_histogram2d, :plot_heatmap, :plot_contour, :plot_image, :plot_matrix, :plot_pcolormesh,
    :plot_tripcolor, :plot_candlestick, :plot_ohlc, :plot_waterfall, :plot_funnelarea, :plot_pie, :plot_sunburst,
    :plot_treemap, :plot_indicator, :plot_sankey, :plot_parcoords)

@testset "$name: data, figure options, mutator, errors" for (name, (args, type, fields)) in _PT_CASES
    ctor, mut = getfield(PlotlySupply, name), getfield(PlotlySupply, Symbol(name, :!))
    named = name in _PT_NO_LEGEND ? NamedTuple() : (legend = "series",)
    cartesian = !(type in _PT_OTHER_KIND)
    labels = cartesian ? (xlabel = "X", ylabel = "Y") : NamedTuple()
    fig = ctor(args...; title = "T", width = 600, height = 400, fontsize = 13, labels..., named...)
    @test fig.data[1][:type] == type
    @test all(f -> collect(fig.data[1][f.first]) == collect(f.second), fields)
    _test_cartesian_options(fig; title = "T", width = 600, height = 400, fontsize = 13, labels...)
    isempty(named) || @test any(t -> get(t.fields, :name, "") == "series", fig.data)
    if !(name in _PT_NO_COLOR)
        @test any(t -> occursin(r"\"red\"|#FF0000", repr(t.fields)), ctor(args...; color = "red").data)
    end
    n = length(fig.data)
    @test mut(fig, args...) === nothing
    @test length(fig.data) > n
    @test occursin("`bogus`", _pt_msg(() -> ctor(args...; bogus = 1)))
    @test _pt_rejects(() -> mut(fig, args...; show = true), fig)
    @test _pt_rejects(() -> mut(fig, args...; bogus = 1), fig)
    # A trace of another kind of figure is refused.
    other = cartesian ? plot_pie([1.0, 2]) : plot_scatter([1.0, 2], [1.0, 2])
    @test _pt_rejects(() -> mut(other, args...), other)
end

# ─── scatter, stem, area, polar ─────────────────────────────────────────────
@testset "scatter: series, styles, text and error bars" begin
    nested = [[1.0, 2, 3], [3.0, 2, 1]]
    f = plot_scatter(nested; legend = ["a", "b"], color = ["red", "0.35"], mode = ["markers", "lines"], showlegend = [false, true])
    @test collect(f.data[1][:x]) == [0, 1, 2] && [t[:name] for t in f.data] == ["a", "b"]
    @test [_lookup(t, :line, :color) for t in f.data] == ["red", "#595959"]
    @test [t[:mode] for t in f.data] == ["markers", "lines"] && _showlegends(f.data) == [false, true]
    s = plot_scatter(1:6, 1:6; mode = "lines+markers", marker_symbol = "s", marker_size = 7, marker_color = "none",
        linewidth = 1.5, dash = "--", opacity = 0.5, markevery = 2, line_shape = "hv", fill = "tozeroy", clip = false).data[1]
    @test _lookup(s, :marker, :symbol) == "square-open" && _lookup(s, :marker, :size) == 7 && s[:selectedpoints] == [0, 2, 4]
    @test (_lookup(s, :line, :width), _lookup(s, :line, :dash), _lookup(s, :line, :shape)) == (1.5, "dash", "hv")
    @test s[:opacity] == 0.5 && s[:fill] == "tozeroy" && s[:cliponaxis] === false
    t = plot_scatter(1:2, [1, 2]; mode = "markers", text = ["a", L"\alpha"], textposition = "top center", textsize = 14).data[1]
    @test t[:mode] == "markers+text" && t[:text] == ["a", raw"$\alpha$"] && _lookup(t, :textfont, :size) == 14
    e = plot_scatter(1:3, [1.0, 2, 3]; error_y = [0.1, 0.2, 0.3], error_x = ([0.1, 0.1, 0.1], [0.4, 0.5, 0.6])).data[1]
    @test _lookup(e, :error_y, :array) == [0.1, 0.2, 0.3] && _lookup(e, :error_x, :array) == [0.4, 0.5, 0.6]
    @test _lookup(e, :error_x, :arrayminus) == [0.1, 0.1, 0.1]
    q = plot_scatter(1:3, [1 // 2, 1 // 3, 1 // 4])                  # rationals reach plotly.js as numbers
    @test _pt_wire(q.data[1])["y"] == [0.5, 1 / 3, 0.25]
    for (kw, needle) in (((error_y = [0.1],), "error_y"), ((mode = "lnes",), "mode"), ((color = "notacolour",), "invalid colour"),
            ((marker_symbol = "arrow-sideways",), "unknown marker symbol"), ((opacity = 1.5,), "opacity"))
        @test occursin(needle, _pt_msg(() -> plot_scatter(1:3, 1:3; kw...)))
    end
    _pt_errors((() -> plot_scatter(1:3, ones(3, 2)), "eachcol"), (() -> plot_scatter([1 + 2im, 3im]), "plot_complex"),
        (() -> plot_scatter([1, 2], [1.0, 2, 3]), "plot_scatter"))
end

@testset "axes: ranges, log scales, ticks, grid, equal aspect, twin axis" begin
    f = plot_scatter([1, 10, 100], [1, 2, 3]; xscale = "log", xrange = [1, 1000], yrange = (0, nothing), grid = :y,
        yticks = [1, 2], yticklabels = ["a", "b"])
    _test_log_axes(f; x = true, y = false)
    @test _lookup(f.layout, :xaxis, :range) ≈ [0.0, 3.0] && _lookup(f.layout, :yaxis, :autorangeoptions, :minallowed) == 0
    @test _lookup(f.layout, :yaxis, :tickvals) == [1, 2] && _lookup(f.layout, :yaxis, :ticktext) == ["a", "b"]
    @test _lookup(f.layout, :xaxis, :showgrid) === false && _lookup(f.layout, :yaxis, :showgrid) === true
    @test _lookup(plot_scatter(1:3, 1:3; equalar = true).layout, :yaxis, :scaleanchor) == "x"
    p = plot_scatter(1:3, [1, 2, 3]; ylabel = "left")
    plot_scatter!(p, 1:3, [10, 100, 1000]; secondary_y = true, ylabel = "right", yscale = "log", yrange = [1, 1000])
    plot_bar!(p, [1, 2, 3]; secondary_y = true)
    @test all(t -> t[:yaxis] == "y2", p.data[2:3]) && _lookup(p.layout, :yaxis2, :side) == "right"
    @test _lookup(p.layout, :yaxis2, :range) ≈ [0.0, 3.0] && _lookup(p.layout, :yaxis2, :title, :text) == "right"
    @test _lookup(p.layout, :yaxis, :title, :text) == "left" && _axis_type(p, :yaxis) != "log"
    for kw in ((xrange = [2, 2],), (xrange = [1, 2, 3],), (yscale = "log", yrange = [0, 10]), (xticklabels = ["a"],))
        @test _pt_rejects(() -> plot_scatter!(p, 1:3, [1, 2, 3]; kw...), p)
    end
end

@testset "the default legend is placed away from the data" begin
    place(f) = (_lookup(f.layout, :legend, :xanchor), _lookup(f.layout, :legend, :yanchor))
    @test place(plot_scatter(1:10, (10:-1:1) .^ 2; legend = "falling")) == ("right", "top")
    moved = plot_scatter(1:10, (1:10) .^ 2; legend = "rising")
    @test place(moved) == ("left", "top")
    set_legend!(moved; position = :bottomright)
    plot_scatter!(moved, 1:10, 100 .- (1:10) .^ 2; legend = "falling")
    @test place(moved) == ("right", "bottom")                       # the user's position stays
end

@testset "equal aspect by default yields on unlike axes" begin
    linked(f) = _pt_has(_pt_plot(f).layout, :yaxis, :scaleanchor)
    x, y, u = [1.0, 10.0, 100.0], [1.0, 3.0, 1.0], [1.0, 1.0, 0.0]
    @test linked(plot_quiver(x, y, u, u)) && !linked(plot_quiver(x, y, u, u; xscale = "log"))
    _pt_errors((() -> plot_quiver(x, y, u, u; xscale = "log", equalar = true), "same type"),
        (() -> plot_polygons([x], [y]; equalar = 3), "true or false"))
    for add! in (f -> plot_quiver!(f, x, y, u, u), f -> plot_polygons!(f, [x], [y]), f -> plot_triplot!(f, x, y, [1 2 3]),
        f -> plot_tripcolor!(f, x, y, [1 2 3], [1.0]), f -> plot_tricontour!(f, x, y, [1 2 3], y)), scale in ("", "log")
        f = plot_scatter(x, y; xscale = scale); add!(f)
        sf = subplots(1, 2; sync = false); plot_scatter!(sf, x, y; row = 1, col = 1, xscale = scale); add!(sf)
        @test (linked(f), linked(sf.fig)) == (isempty(scale), isempty(scale))
    end
end

@testset "stem and area" begin
    f = plot_stem(1:3, [1.0, -2.0, 3.0]; baseline = -0.5, color = "crimson", legend = "s")
    heads, stems = _stem_parts(f)
    @test stems[1][:y][1:6] == [-0.5, 1.0, nothing, -0.5, -2.0, nothing] && heads[1][:y] == [1.0, -2.0, 3.0]
    @test _lookup(stems[1], :line, :color) == "crimson" && stems[1][:legendgroup] == heads[1][:legendgroup]
    plot_stem!(f, 1:3, [1.0, 1.0, 1.0]; legend = "t")
    @test length(unique(t[:legendgroup] for t in f.data)) == 2
    dark = plot_scatter(1:3, 1:3)
    set_template!(dark, :plotly_dark)
    plot_stem!(dark, 1:3, [1, 2, 3])
    @test _lookup(only(t for t in dark.data if get(t.fields, :hoverinfo, "") == "skip"), :line, :color) != "black"
    a = plot_area(1:3, [[1.0, 2, 3], [1.0, 1, 1]]; stack = true)
    @test all(t -> t[:stackgroup] == "one", a.data)
    @test occursin("gap", _pt_msg(() -> plot_area(1:3, [1.0, NaN, 2.0])))   # a gap cannot be filled
    @test occursin("baseline", _pt_msg(() -> plot_stem(1:3, 1:3; baseline = Inf)))
end

@testset "scatterpolar" begin
    f = plot_scatterpolar([0, 90, 180], [1, 2, 3]; fill = "toself", direction = "clockwise", rotation = 90,
        thetaunit = "radians", rrange = (0, 3), trange = [0, 180], rlabel_angle = 135)
    @test f.data[1][:fill] == "toself" && f.data[1][:thetaunit] == "radians"
    polar = _lookup(f.layout, :polar)
    @test _lookup(polar, :angularaxis, :direction) == "clockwise" && _lookup(polar, :angularaxis, :rotation) == 90
    @test _lookup(polar, :radialaxis, :range) == [0, 3] && _lookup(polar, :sector) == [0, 180]
    @test _lookup(polar, :radialaxis, :angle) == 135
    # A later one-sided limit replaces the range, and back.
    plot_scatterpolar!(f, [0, 90], [2, 8]; rrange = (nothing, 8))
    @test _lookup(f.layout, :polar, :radialaxis, :autorange) === true
    @test !_pt_has(f.layout, :polar, :radialaxis, :range)
    plot_scatterpolar!(f, [0, 90], [2, 8]; rrange = [0, 10])
    @test _lookup(f.layout, :polar, :radialaxis, :autorange) === false
    @test occursin("direction", _pt_msg(() -> plot_scatterpolar([0, 90], [1, 2]; direction = "left")))
end

# ─── statistics ─────────────────────────────────────────────────────────────
@testset "bar" begin
    h = plot_bar([3, 2], ["a", "b"]; orientation = "h")
    @test h.data[1][:x] == [3, 2] && h.data[1][:y] == ["a", "b"] && h.data[1][:orientation] == "h"
    f = plot_bar(["a", "b"], [[1.0, 2.0], [3.0, 4.0]]; text = [["low", L"\alpha"], ["3", "4"]], textposition = "outside",
        base = [0.5, 1], hatch = ["//", "x"], color = [:red, "blue"], barmode = "stack", bargap = 0.4, error_y = [0.1, 0.2])
    a, b = f.data
    @test a[:text] == ["low", "<i>α</i>"] && a[:textposition] == "outside" && a[:base] == [0.5, 1.0]
    @test (_lookup(a, :marker, :pattern, :shape), _lookup(b, :marker, :pattern, :shape)) == ("/", "x")
    @test _lookup(b, :marker, :color) == "blue" && _lookup(a, :error_y, :array) == [0.1, 0.2]
    @test _lookup(f.layout, :barmode) == "stack" && _lookup(f.layout, :bargap) == 0.4
    # plotly.js excludes explicit bases from the running stack.
    for barmode in ("stack", "relative")
        bars = [[10.0, 20], [30.0, 40]]
        opts = (; barmode, text = ["a", "b"], textposition = "outside")
        overlay = plot_bar(bars; opts..., base = 0)
        stacked = plot_bar(bars; opts...)
        upper(p) = maximum(_lookup(p.layout, :yaxis, :autorangeoptions, :include))
        tallest, total = maximum(maximum, bars), maximum(reduce(+, bars))
        @test tallest < upper(overlay) < total < upper(stacked)
        @test tallest <= PlotlySupply._fin_number_extent(overlay, eachindex(bars), :y, false)[2] < total
    end
    # `barwidth` on a date axis is in days; numbers and year strings are not dates.
    days = _PT_Dates.Date(2024, 1, 1) .+ _PT_Dates.Day.(0:3)
    @test plot_bar(days, 1:4; barwidth = 0.8).data[1][:width] == 0.8 * 86_400_000
    @test plot_bar(["2024", "2025"], 1:2; barwidth = 0.8).data[1][:width] == 0.8
    for (kw, needle) in (((text = ["one"],), "text"), ((barmode = "stacked",), "barmode"), ((barwidth = 0,), "barwidth"),
            ((orientation = "horizontal",), "orientation"))
        @test occursin(needle, _pt_msg(() -> plot_bar([1, 2]; kw...)))
    end
    @test occursin("DateTime", _pt_msg(() -> plot_bar([_PT_Dates.Day(1)])))       # a Period is not a value
    # A bare series and the full rectangle calculation (an explicit zero
    # base) must give the same tick range, including repeats and negative bars.
    for orientation in ("h", "v"), positions in ([1, 1, 3, 6], [6, 3, 1, 1], 0:3)
        args = orientation == "h" ? ([-2, 0, 3, 1], positions) : (positions, [-2, 0, 3, 1])
        bare = plot_bar(args...; orientation, bargap = 0.4)
        full = plot_bar(args...; orientation, bargap = 0.4, base = 0)
        for letter in (:x, :y)
            @test PlotlySupply._fin_number_extent(bare, 1:1, letter, false) ==
                PlotlySupply._fin_number_extent(full, 1:1, letter, false)
        end
    end
end

@testset "histograms: overlay, explicit and logarithmic bins, 2-D" begin
    o = plot_histogram([[1.0, 2], [2.0, 3]]; nbinsx = 20)
    @test _lookup(o.layout, :barmode) == "overlay" && o.data[1][:bingroup] == o.data[2][:bingroup] && o.data[1][:nbinsx] == 20
    # Overlaid series in cells on one x axis: slots of their own cell, another
    # series beside them, and no slots once the figure overlays its bars.
    cells = subplots(2, 1; sync = false, shared_xaxes = true)
    for (series, row) in (([[1.0, 2], [2.0, 3]], 1), ([[2.0, 3], [1.0, 2]], 2), ([2.0, 3], 1))
        plot_histogram!(cells, series; row = row, col = 1)
    end
    slots = [(t[:alignmentgroup], t[:offsetgroup]) for t in cells.plot.data]
    @test slots[1] == slots[2] && slots[3] == slots[4] && slots[1][1] == slots[5][1] != slots[3][1] && slots[1][2] != slots[5][2]
    plot_histogram!(cells, [1.0, 2]; row = 1, col = 1, barmode = "overlay")
    @test !any(t -> haskey(t.fields, :offsetgroup) || haskey(t.fields, :alignmentgroup), cells.plot.data)
    # Explicit bins are counted here; the last bin is closed.
    data = [1.0, 2, 2, 3, 3, 3, 4, 4, 4, 4]
    edges(t) = (low = t[:x] .+ t[:offset]; [low; low[end] + t[:width][end]])
    b = plot_histogram(data; bins = (1, 4, 1)).data[1]
    @test edges(b) == [1.0, 2.0, 3.0, 4.0] && b[:x] == [1.5, 2.5, 3.5] && b[:y] == [1.0, 2.0, 7.0]
    @test plot_histogram(data; bins = (1, 4, 1), histnorm = "probability").data[1][:y] ≈ [0.1, 0.2, 0.7]
    @test plot_histogram(data; bins = (1, 4, 1), cumulative = true).data[1][:y] == [1.0, 3.0, 10.0]
    # Decimal edges must stay in their own bins, even after a large translation.
    @test plot_histogram([0.1, 0.2, 0.3]; bins = (0.1, 0.3, 0.2)).data[1][:y] == [3]
    @test plot_histogram([-1e-10, 0.0, 1.0, 1 + 1e-10]; bins = (0, 1, 1)).data[1][:y] == [2]
    for origin in (0.0, 1e9, 1e12)
        t = plot_histogram(origin .+ (0:4) .* 0.1; bins = (origin, origin + 0.4, 0.1)).data[1]
        @test t[:y] == [1, 1, 1, 2] && last(t[:customdata])[3] == "]"
    end
    @test all(isfinite, plot_histogram([1e308, 1.1e308]; bins = (1e308, 1.1e308, 5e306)).data[1][:x])
    # A maximum within roundoff of an automatic edge must be counted.
    x = [-0.07, -0.085]
    @test sum(plot_histogram(exp10.(x); xscale = "log", nbinsx = 2).data[1][:y]) == 2
    h2 = plot_histogram2d(x, ones(2); nbinsx = 2, yscale = "log").data[1]
    @test sum(sum, h2[:z]) == 2
    # A point outside the log domain must not widen the other axis either.
    for options in ((xscale = "log",), (yscale = "log",), (xscale = "log", yscale = "log"))
        a, b = [1.0, 10, 100], [1.0, 2, 3]
        keep = plot_histogram2d(a, b; options...).data[1]
        extra = haskey(options, :xscale) ? (0.0, 1e6) : (1e6, 0.0)
        gaps = plot_histogram2d([a; extra[1]; missing; 1e12], [b; extra[2]; 1e12; NaN]; options...).data[1]
        @test all(k -> keep[k] == gaps[k], (:x, :y, :z))
    end
    @test_throws ArgumentError plot_histogram2d([0.0, 1.0], [1.0, missing]; xscale = "log")
    # A log axis: bins of equal width in decades; non-positive samples dropped.
    l = plot_histogram([-1.0, 1.0, 10.0, 100.0]; xscale = "log", nbinsx = 2).data[1]
    decades = log10.(edges(l))
    @test l[:type] == "bar" && sum(l[:y]) == 3 && first(decades) <= 0
    @test last(decades) >= log10(100) || last(decades) ≈ log10(100)
    @test all(≈(decades[2] - decades[1]), diff(decades))
    # 2-D: counts under a log colour norm, empty bins blank.
    d = [1.0, 1, 1, 2, 3]
    h = plot_histogram2d(d, d; colornorm = :log).data[1]
    @test h[:type] == "heatmap" && h[:z] == [Any[log10(3), nothing], Any[nothing, log10(2)]]
    @test h[:customdata] == [Any[3.0, 0.0], Any[0.0, 2.0]]
    _pt_errors((() -> plot_histogram(data; bins = (1, 0, 0.1)), "bins"), (() -> plot_histogram(data; bins = [0, 10, 20]), "bin edges"), (() -> plot_histogram(data; histnorm = "count"), "histnorm"),
            (() -> plot_histogram2d([1, 2], [1]), "plot_histogram2d"))
end

@testset "box, violin, ECDF and KDE" begin
    s = [1.0, 2.0, 4.0, 8.0]
    b = plot_box(s; boxmean = "sd", notched = true, points = "all", orientation = "h").data[1]
    @test b[:x] == s && b[:boxmean] == "sd" && b[:notched] === true && b[:boxpoints] == "all"
    v = plot_violin(s; box = true, meanline = true, side = "negative").data[1]
    @test _lookup(v, :box, :visible) === true && _lookup(v, :meanline, :visible) === true && v[:side] == "negative"
    @test _lookup(plot_box([s, s]).layout, :boxmode) == "group"
    @test !haskey(plot_violin([s, s]; legend = ["A", "B"]).layout.fields, :violinmode)
    @test occursin("side", _pt_msg(() -> plot_violin(s; side = "left")))
    # A two-point Gaussian KDE against its formula.
    k = plot_kde([0.0, 1.0]; bandwidth = 0.5, npoints = 11).data[1]
    φ(u) = exp(-u^2 / 2) / sqrt(2π)
    @test k[:x][1] ≈ -1.5 && k[:x][end] ≈ 2.5
    @test k[:y] ≈ [(φ(x / 0.5) + φ((x - 1) / 0.5)) / (2 * 0.5) for x in k[:x]]
    @test plot_ecdf([3.0, NaN, 1.0]).data[1][:y] == [0.0, 0.5, 1.0]
end

# ─── fields ─────────────────────────────────────────────────────────────────
@testset "heatmap: orientation, colour mapping, colour bar" begin
    x, y, U = _PT_X, _PT_Y, _PT_U
    _test_field_trace(plot_heatmap(x, y, U).data[1], "heatmap", x, y, U)
    z = _pt_wire(plot_heatmap(x, y, U).data[1])["z"]
    @test all(z[ix][iy] == x[ix] + 10y[iy] for ix in 1:4, iy in 1:3)
    t = plot_heatmap(x, y, U; colorscale = "Viridis", crange = (0, 500), colorbar_title = "E", xgap = 1, origin = :upper,
        interpolation = :bilinear).data[1]
    @test uppercase(t[:colorscale][1][2]) == "#440154" && uppercase(t[:colorscale][end][2]) == "#FDE725"
    @test (t[:zmin], t[:zmax], t[:xgap], t[:zsmooth]) == (0, 500, 1, "best") && _lookup(t, :colorbar, :title, :text) == "E"
    L = [10.0^(ix + iy) for ix in 1:4, iy in 1:3]
    lt = _pt_wire(plot_heatmap(x, y, L; colornorm = :log).data[1])
    @test lt["z"][2][3] ≈ 5 && lt["customdata"][3][2] ≈ 1e5 && "10<sup>3</sup>" in lt["colorbar"]["ticktext"]
    d = _pt_wire(plot_heatmap(x, y, U; levels = [0, 100, 200, 500]).data[1])
    @test d["colorbar"]["tickvals"] == [0, 100, 200, 500] && length(d["colorscale"]) == 6
    # A shared log colour axis labels the decades of all its members.
    wide = [10.0^(i + j) for i in 0:3, j in 0:3]
    f = plot_heatmap(0:3, 0:3, wide; colornorm = :log, coloraxis = :shared)
    plot_heatmap!(f, 5:8, 0:3, clamp.(wide, 10, 16); colornorm = :log, coloraxis = :shared)
    @test _lookup(f.layout, :coloraxis, :colorbar, :tickvals) == 0:6
    _pt_errors((() -> plot_heatmap(x, y, permutedims(U)), "permutedims(U)"), (() -> plot_heatmap(x, y, complex.(U)), "abs.(U)"),
            (() -> plot_heatmap(x, y, U; xscale = "log"), "positive"), (() -> plot_heatmap(x, y, U; crange = [2, 1]), "crange"),
            (() -> plot_heatmap(x, y, U; colorscale = "NoSuchMap"), "unknown colorscale"))
end

@testset "contour: levels, lines, shared colour axis" begin
    x, y, U = _PT_X, _PT_Y, _PT_U
    _test_field_trace(plot_contour(x, y, U).data[1], "contour", x, y, U)
    c = plot_contour(x, y, U; levels = 100:100:400).data[1]
    @test c[:autocontour] === false
    @test (_lookup(c, :contours, :start), _lookup(c, :contours, :end), _lookup(c, :contours, :size)) == (100, 400, 100)
    # Uneven levels: one band per interval and a colour bar ticked at the levels.
    f = plot_contour(x, y, U; levels = [100, 150, 300, 500])
    bands = [_pt_wire(t) for t in f.data if t[:type] == "contour"]
    @test [(b["contours"]["operation"], b["contours"]["value"]) for b in bands] == [(">", 150), ("][", [150, 300]), ("<", 300)]
    @test length(unique(b["fillcolor"] for b in bands)) == 3
    @test _lookup(only(t for t in f.data if t[:type] == "scatter"), :marker, :colorbar, :tickvals) == [100, 150, 300, 500]
    l = plot_contour(x, y, U; levels = [200], linecolor = "white", showlabels = true, linewidth = 2, dash = :dash).data[1]
    @test _lookup(l, :contours, :coloring) == "none" && _lookup(l, :contours, :showlabels) === true && l[:showscale] === false
    @test (_lookup(l, :line, :color), _lookup(l, :line, :width), _lookup(l, :line, :dash)) == ("white", 2, "dash")
    # A contour on a shared colour axis takes the axis' limits and scale.
    s = plot_heatmap(x, y, U ./ 500; coloraxis = :shared, colorscale = "viridis")
    plot_contour!(s, x, y, U; coloraxis = :shared)
    k = only(t for t in s.data if t[:type] == "contour")
    limits = (_lookup(s.layout, :coloraxis, :cmin), _lookup(s.layout, :coloraxis, :cmax))
    @test limits == extrema([vec(U); vec(U ./ 500)]) && (k[:zmin], k[:zmax]) == limits
    @test k[:colorscale] == _lookup(s.layout, :coloraxis, :colorscale) && k[:showscale] === false
    for (kw, needle) in (((levels = [3, 2],), "levels"), ((levels = 5, ncontours = 5), "ncontours"), ((coloring = :stripes,), "coloring"))
        @test occursin(needle, _pt_msg(() -> plot_contour(x, y, U; kw...)))
    end
    @test occursin("largest Float64", _pt_msg(() -> plot_contour([1e308 -1e308; 0 1])))
end

@testset "quiver" begin
    shafts = _quiver_shafts(plot_quiver([0.0, 1.0], [0.0, 1.0], [1.0, 0.0], [0.0, 2.0]).data[1])
    # The longest arrow is 2/3 of sizeref (one data unit by default).
    @test collect(shafts[1][2]) ≈ [1 / 3, 0] && shafts[2][1] == (1.0, 1.0) && collect(shafts[2][2]) ≈ [1, 5 / 3]
    at(; kw...) = Float64.(plot_quiver([0.0, 1.0], [0.0, 0.0], [1.0, 2.0], [0.0, 0.0]; kw...).data[1][:x][1:2])
    @test at(pivot = :middle) ≈ [-1 / 6, 1 / 6] && at(scale = :uniform) ≈ [0, 2 / 3]
    u = [1.0ix for ix in 1:3, iy in 1:2]
    v = [1.0iy for ix in 1:3, iy in 1:2]
    grid = _quiver_shafts(plot_quiver([0.0, 1, 3], [0.0, 2], u, v).data[1])
    @test grid[2][1] == (1.0, 0.0) && (grid[2][2][2] - grid[2][1][2]) / (grid[2][2][1] - grid[2][1][1]) ≈ v[2, 1] / u[2, 1]
    c = plot_quiver([0.0, 1, 2], zeros(3), [1.0, 2, 3], zeros(3); colorby = :magnitude, colorbar_title = "|E|")
    bar = _lookup(only(t for t in c.data if haskey(t.fields, :marker)), :marker)
    @test (_lookup(bar, :cmin), _lookup(bar, :cmax)) == (1, 3) && _lookup(bar, :colorbar, :title, :text) == "|E|"
    @test_logs (:warn, r"skipped 1 vector") plot_quiver([0.0, 1], [0.0, 0], [NaN, 1], [1.0, 0])
    @test occursin("entry 3", _pt_msg(() -> plot_quiver(1:3, 1:3, ones(3), ones(3); colorby = Any[1, 2, "bad"])))
    @test occursin("sizeref", _pt_msg(() -> plot_quiver([0.0], [0.0], [1.0], [1.0]; sizeref = -1)))
end

# Polylines of the line traces of a streamline figure (gap-separated).
function _pt_polylines(fig)
    lines = [NTuple{2, Float64}[]]
    for t in fig.data
        startswith(get(t.fields, :mode, ""), "lines") || continue
        for (a, b) in zip(t[:x], t[:y])
            a === nothing ? push!(lines, NTuple{2, Float64}[]) : push!(lines[end], (a, b))
        end
        push!(lines, NTuple{2, Float64}[])
    end
    return filter(!isempty, lines)
end

@testset "streamlines" begin
    sx, sy = range(-2.0, 2.0; length = 41), range(-1.0, 1.0; length = 21)
    one, zero_ = ones(41, 21), zeros(41, 21)
    # Uniform flow: horizontal lines running left to right.
    lines = _pt_polylines(plot_streamlines(sx, sy, one, zero_))
    # At unit density each row of the occupancy mask admits one straight line.
    @test length(lines) == PlotlySupply._STREAMLINE_MASK_PER_DENSITY
    @test all(l -> all(p -> p[2] ≈ l[1][2], l) && issorted(first.(l)), lines)
    # A rigid rotation on a non-uniform grid draws a circle.
    g = [tanh(2s) / tanh(2) for s in range(-1, 1; length = 21)]
    radius = 0.6
    circle = only(_pt_polylines(plot_streamlines(g, g, [-b for a in g, b in g], [a for a in g, b in g];
        seeds = [(radius, 0.0)], direction = :forward, maxlength = radius * π)))
    # The radial drift of the integrated vertices must be smaller than the
    # error from drawing straight chords between them (the sagitta).
    chord = maximum(hypot((b .- a)...) for (a, b) in zip(circle, Iterators.drop(circle, 1)))
    @test maximum(p -> abs(hypot(p...) - radius), circle) < radius - sqrt(radius^2 - (chord / 2)^2)
    @test circle[2][2] > 0      # counter-clockwise
    # On a log axis the flow is integrated in decades.
    lg = only(_pt_polylines(plot_streamlines(exp10.(range(0, 2; length = 21)), range(0, 1; length = 21), ones(21, 21),
        ones(21, 21); xscale = "log", seeds = [(1.0, 0.0)], direction = :forward)))
    @test last.(lg) ≈ log10.(first.(lg))
    # NaN marks a region without flow; a line also stops at a gap beside the edge.
    Un = copy(one); Un[21:41, :] .= NaN
    @test all(p -> p[1] <= 0, Iterators.flatten(_pt_polylines(plot_streamlines(sx, sy, Un, zero_))))
    U, V = ones(11, 11), ones(11, 11); U[11, 6] = V[11, 6] = NaN
    l = only(_pt_polylines(plot_streamlines(0.0:10, 0.0:10, U, V; seeds = [(5.95, 0.0)], direction = :forward, arrows = false)))
    @test !any(p -> p[1] > 9 && 4 < p[2] < 6, l)
    # The last valid vertex is within one integration step of the right edge.
    @test 0 <= 10 - l[end][1] < PlotlySupply._STREAMLINE_STEP
    # Speed colours span the speeds of the field.
    h = range(-1, 1; length = 41)
    sp = plot_streamlines(h, h, [-b for a in h, b in h], [a for a in h, b in h]; seeds = [(0.5, 0.0)], colorby = :speed)
    @test _lookup(sp.data[end], :marker, :cmin) == 0 && _lookup(sp.data[end], :marker, :cmax) ≈ sqrt(2)
    for (kw, needle) in (((seeds = [(5.0, 0.0)],), "seed (5.0, 0.0)"), ((density = 0,), "density"), ((direction = :up,), "direction"))
        @test occursin(needle, _pt_msg(() -> plot_streamlines(sx, sy, one, zero_; kw...)))
    end
    @test occursin("plot_streamlines", _pt_msg(() -> plot_streamlines(reverse(sx), sy, one, zero_)))
end

@testset "image and matrix" begin
    rgb = zeros(UInt8, 2, 3, 3); rgb[1, 1, 1] = 255
    f = plot_image(rgb)
    @test _pt_wire(f.data[1])["z"][1][1] == [255, 0, 0]
    r = _lookup(f.layout, :yaxis, :range)
    @test r[1] > r[2] && _lookup(f.layout, :yaxis, :scaleanchor) == "x"           # row 1 at the top
    e = plot_image(rgb; extent = (0, 6, 0, 2))
    @test (e.data[1][:x0], e.data[1][:dx], e.data[1][:dy]) == (1.0, 2.0, 1.0)
    sf = subplots(1, 1; sync = false); plot_image!(sf, rgb; yrange = (0, 1))      # so it is in a cell
    @test _lookup(PlotlySupply._cmn_plot(sf).layout, :yaxis, :range) == [1, 0] == _lookup(plot_image(rgb; yrange = (0, 1)).layout, :yaxis, :range)
    @test startswith(plot_image(rgb; interpolation = :bilinear).data[1][:source], "data:image/png;base64,")
    @test occursin("plot_heatmap", _pt_msg(() -> plot_image(rand(3, 3))))
    A = [1.0 2 3; 4 5 6]
    m = plot_matrix(A; xlabels = ["a", "b", "c"], ylabels = ["r1", "r2"], fmt = ".0f")
    z = _pt_wire(m.data[1])["z"]
    @test all(z[j][i] == A[i, j] for i in 1:2, j in 1:3) && m.data[1][:texttemplate] == "%{z:.0f}"
    @test _lookup(m.layout, :xaxis, :ticktext) == ["a", "b", "c"] && _lookup(m.layout, :yaxis, :ticktext) == ["r1", "r2"]
    @test occursin("xlabels", _pt_msg(() -> plot_matrix(A; xlabels = ["a"])))
end

# ─── meshes ─────────────────────────────────────────────────────────────────
_pt_fills(fig) = [t for t in fig.data if get(t.fields, :fill, "") == "toself"]
_pt_bar(fig) = _lookup(only(t for t in fig.data if get(t.fields, :x, nothing) == Any[nothing]), :marker)

@testset "polygons and pcolormesh: cell colours and geometry" begin
    x, y, cells = [0.0, 1, 2, 0, 1, 2], [0.0, 0, 0, 1, 1, 1], [1 2 5 4; 2 3 6 5]
    f = plot_polygons(x, y, cells, [0.2, 0.9]; colorbar_title = "T")
    lo, hi = _pt_fills(f)
    @test startswith(lo[:fillcolor], "#4") && startswith(hi[:fillcolor], "#F")        # Viridis ends
    @test maximum(filter(!isnothing, lo[:x])) == 1 && maximum(filter(!isnothing, hi[:x])) == 2
    bar = _pt_bar(f)
    @test (_lookup(bar, :cmin), _lookup(bar, :cmax)) == (0.2, 0.9) && _lookup(bar, :colorbar, :title, :text) == "T"
    bar = _pt_bar(plot_polygons(x, y, cells, [1.0, 100.0]; colornorm = :log))
    @test (_lookup(bar, :cmin), _lookup(bar, :cmax)) == (0.0, 2.0) && _lookup(bar, :colorbar, :ticktext) == ["1", "10", "10<sup>2</sup>"]
    # Polygons lie on each other in the order given, whatever their values; a mesh keeps one trace per colour.
    square(a, b) = ([a, b, b, a], [a, a, b, b])
    stack = [square(0.0, 4.0), square(1.0, 3.0), square(1.5, 2.0), square(9.0, 10.0)]
    for values in ([9.0, 1, 5, 5], [1.0, 9, 5, 5])
        fills = _pt_fills(plot_polygons(first.(stack), last.(stack), values))
        order = [k for t in fills for k in (0.0, 1.0, 1.5) if k in t[:x]]
        @test order == [0.0, 1.0, 1.5]
    end
    quads = [[i + 11(j - 1), i + 1 + 11(j - 1), i + 1 + 11j, i + 11j] for i in 1:10 for j in 1:10]
    @test length(_pt_fills(plot_polygons([Float64(i) for _ in 1:11 for i in 1:11], [Float64(j) for j in 1:11 for _ in 1:11], quads,
        [mod(k, 7) for k in 1:100]))) == 7
    # Polygons of one colour do not cut holes into each other, whatever their directions.
    turned = _pt_fills(plot_polygons([stack[1][1], reverse(stack[2][1])], [stack[1][2], reverse(stack[2][2])]))[1]
    ring(k) = (turned[:x][k:(k + 4)], turned[:y][k:(k + 4)])
    area((px, py)) = sum(px[i] * py[i + 1] - px[i + 1] * py[i] for i in 1:4) / 2
    @test (area(ring(1)), area(ring(7))) == (16.0, 4.0)
    C = reshape(collect(1.0:6.0), 2, 3)
    X, Y = [i + 0.1j for i in 0:2, j in 0:3], [j + 0.05i for i in 0:2, j in 0:3]
    @test plot_pcolormesh(X, Y, C; hover = true).data[end][:customdata] == 1:6
    N = [10.0i + j for i in 1:3, j in 1:4]                  # node values: each cell is the mean of its corners
    @test plot_pcolormesh(X, Y, N; hover = true).data[end][:customdata] ≈
        vec([sum(N[i:(i + 1), j:(j + 1)]) / 4 for i in 1:2, j in 1:3])
    h = plot_pcolormesh([0.0, 1, 3], [0.0, 2, 3, 5], C).data[1]
    @test h[:type] == "heatmap" && _pt_wire(h)["z"] == [C[:, j] for j in 1:3]
    sf = subplots(1, 2; sync = false)           # a shared colour axis covers the values of every cell
    plot_heatmap!(sf, [0.0 25; 25 0]; row = 1, col = 1, coloraxis = :shared)
    plot_polygons!(sf, [[0.0, 1, 0.5]], [[0.0, 0, 1]], [50.0]; row = 1, col = 2, coloraxis = :shared)
    @test (_lookup(sf.plot.layout, :coloraxis, :cmin), _lookup(sf.plot.layout, :coloraxis, :cmax)) == (0.0, 50.5)
    _pt_errors((() -> plot_polygons(x, y, [1 2 7 4], [1.0]), "outside 1:6"),
            (() -> plot_polygons(x, y, cells, [1.0]), "`values` has 1 entries for 2 cells"),
            (() -> plot_polygons(x, y, zeros(Int, 0, 0)), "0x0 matrix"),
            (() -> plot_pcolormesh(X, Y, ones(3, 3)), "one value per cell"))
end

# An array whose indices start at 0, as an `OffsetArray` may have.
struct _ZeroBased{T, N} <: AbstractArray{T, N}
    parent::Array{T, N}
end
Base.size(a::_ZeroBased) = size(a.parent)
Base.axes(a::_ZeroBased) = map(n -> Base.IdentityUnitRange(0:(n - 1)), size(a.parent))
Base.getindex(a::_ZeroBased{T, N}, i::Vararg{Int, N}) where {T, N} = a.parent[(i .+ 1)...]
Base.setindex!(a::_ZeroBased{T, N}, v, i::Vararg{Int, N}) where {T, N} = a.parent[(i .+ 1)...] = v
# (OffsetArrays defines the same for its arrays.)
Base.similar(::Type{A}, inds::Tuple{I, Vararg{I}}) where {A <: Array, I <: Base.IdentityUnitRange} =
    _ZeroBased(A(undef, map(length, inds)))

@testset "arrays whose indices start elsewhere" begin
    wire(f) = replace(PlotlySupply.PlotlyBase.JSON.json(_pt_wire(_pt_plot(f))), r"\"uid\":\"[^\"]*\"" => "")
    V, C = _PT_U ./ 9, rand(3, 2)
    for (plot, args) in ((plot_scatter, (_PT_X, _PT_X)), (plot_bar, (_PT_X, _PT_X)), (plot_box, (_PT_X,)), (plot_pie, (_PT_Y,)),
        (plot_heatmap, (_PT_X, _PT_Y, _PT_U)), (plot_contour, (_PT_X, _PT_Y, _PT_U)), (plot_streamlines, (_PT_X, _PT_Y, _PT_U, V)),
        (plot_pcolormesh, (_PT_X, _PT_Y, C)), (plot_tripcolor, (_PT_TX, _PT_TY, _PT_TRI, _PT_TX)), (plot_triplot, (_PT_TX, _PT_TY, _PT_TRI)),
        (plot_segments3d, (_PT_TX, _PT_TY, _PT_TX, _PT_TRI[:, 1:2])), (plot_tripcolor, (_PT_TX, _PT_TY, _PT_TRI, _PT_TX[1:4])),
        (plot_polygons, ([[0, 1, 1], [2, 3, 3]], [[0, 0, 1], [0, 0, 1]], [1.0, 2])), (plot_violin, ([_PT_X, _PT_X],)))
        @test wire(plot(map(_ZeroBased, args)...)) == wire(plot(args...))
    end
end

@testset "triangle meshes: tripcolor, triplot, tricontour" begin
    tx, ty, tri = _PT_TX, _PT_TY, _PT_TRI
    v = [0.0, 3, 6, 9, 12]
    @test plot_tripcolor(tx, ty, tri, v; hover = true).data[end][:customdata] ≈ [sum(v[tri[i, :]]) / 3 for i in 1:4]
    # Gouraud shading reproduces a linear field exactly.
    lin(x, y) = 2 + 3x - 1.5y
    g = plot_tripcolor(tx, ty, tri, lin.(tx, ty); shading = :gouraud, resolution = 32).data[1]
    z = _pt_wire(g)["z"]
    centres(edges) = (edges[1:(end - 1)] .+ edges[2:end]) ./ 2
    gx, gy = centres(g[:x]), centres(g[:y])
    @test all(z[j][i] ≈ lin(gx[i], gy[j]) for j in eachindex(gy), i in eachindex(gx) if z[j][i] !== nothing)
    # The raster ends at the mesh, also when the mesh is long and thin.
    thin = [0.0, 1000, 1000, 0], [0.0, 0, 0.1, 0.1], [1 2 3; 1 3 4]
    for (equalar, rows) in ((false, 32), (true, 1))
        g = plot_tripcolor(thin..., thin[2]; shading = :gouraud, resolution = 32, equalar).data[1]
        @test extrema(g[:y]) == (0.0, 0.1) && size(g[:z]) == (32, rows) && length(g[:y]) == rows + 1
    end
    t = plot_triplot(tx, ty, tri).data[1]
    edges = Set(minmax((t[:x][k], t[:y][k]), (t[:x][k + 1], t[:y][k + 1])) for k in 1:3:length(t[:x]))
    @test length(edges) == 8                                                  # shared edges once
    # v = x: the level 0.5 is the line x = 0.5, labelled at its middle.
    c = plot_tricontour(tx, ty, tri, tx; levels = [0.5], showlabels = true)
    @test all(==(0.5), filter(!isnothing, c.data[1][:x])) && extrema(filter(!isnothing, c.data[1][:y])) == (0.0, 1.0)
    @test c.data[end][:text] == ["0.5"] && c.data[end][:y] ≈ [0.5]
    n = plot_tricontour(tx, ty, tri, tx .+ ty; levels = 3)
    @test [t[:hovertemplate] for t in n.data] == ["0.5<extra></extra>", "1<extra></extra>", "1.5<extra></extra>"]
    _pt_errors((() -> plot_tripcolor(tx, ty, permutedims(tri), tx), "pass the transpose"),
            (() -> plot_tripcolor(tx, ty, tri, [1.0, 2]), "one per node (5)"),
            (() -> plot_tricontour(tx, ty, tri, tx; levels = [0.5, 0.2]), "strictly increasing"),
            (() -> plot_triplot(tx, ty, tri; dash = "wavy"), "dash"))
end

# ─── other chart types ──────────────────────────────────────────────────────
@testset "pie, hierarchy, financial, sankey and ternary attributes" begin
    p = plot_pie([3, 2]; labels = ["a", "b"], hole = 0.3, colors = [:red, "blue"]).data[1]
    @test (p[:labels], p[:hole], _lookup(p, :marker, :colors)) == (["a", "b"], 0.3, ["red", "blue"])
    s = plot_sunburst(["a", "b"], ["", "a"]; values = [3, 1], branchvalues = :total).data[1]
    @test s[:values] == [3, 1] && s[:branchvalues] == "total"
    c = plot_candlestick(1:2, [1, 2], [2, 3], [0.5, 1], [1.5, 2]; increasing_color = :teal, decreasing_color = "orange").data[1]
    @test (_lookup(c, :increasing, :line, :color), _lookup(c, :decreasing, :line, :color)) == ("teal", "orange")
    w = plot_waterfall(["a", "b"], [10, missing]; measure = [:absolute, :total]).data[1]
    @test w[:measure] == ["absolute", "total"]
    i = plot_indicator(72; reference = 50, gauge_range = (0, 100)).data[1]
    @test _lookup(i, :delta, :reference) == 50 && _lookup(i, :gauge, :axis, :range) == [0, 100]
    k = plot_sankey([0, 0], [1, 2], [3, 1]; label = ["a", "b", "c"]).data[1]
    @test _lookup(plot_sankey([0, 0.0], [1, 2], [3, 1]).data[1], :node, :label) == ["", "", ""]     # (black without a label)
    @test_logs (:warn, r"indices start at 0") plot_sankey([1, 1], [2, 3], [3, 1]; label = ["a", "b", "c"])
    @test _lookup(k, :link, :source) == [0, 0] && _lookup(k, :link, :target) == [1, 2] && _lookup(k, :link, :value) == [3, 1]
    t = plot_ternary([0.6], [0.3], [0.1]; alabel = "Sand")
    @test _lookup(t.layout, :ternary, :aaxis, :title, :text) == "Sand"
    _pt_errors((() -> plot_pie([1, -1]), "`values[2]` must be non-negative"), (() -> plot_pie([1, 2]; hole = 1), "`hole`"),
            (() -> plot_sunburst(["a", "a"], ["", ""]), "more than once"), (() -> plot_indicator(NaN), "finite"),
            (() -> plot_candlestick(1:2, [1], [2, 3], [0, 1], [1, 2]), "`open`"), (() -> plot_sankey([0], [1, 2], [5]), "`target`"),
            (() -> plot_sankey([0], [1], [0.0]), "positive"),
            (() -> plot_ternary([0], [0], [0]), "positive sum"), (() -> plot_funnel([1, 2], ["a"]), "`y`"))
end

# ─── subplot cells and live windows ─────────────────────────────────────────
@testset "mutators on SubplotFigure cells, insets and live windows" begin
    sf = subplots(2, 2; sync = false, specs = [Spec() Spec(kind = "polar"); Spec(secondary_y = true) Spec()])
    @test plot_scatter!(sf, 1:3, [1, 2, 3]; row = 2, col = 1) === sf
    plot_bar!(sf, [30, 20, 10]; row = 2, col = 1, secondary_y = true)
    plot_scatterpolar!(sf, [0, 90], [1, 2]; row = 1, col = 2)
    plot_heatmap!(sf, _PT_X, _PT_Y, _PT_U; row = 2, col = 2, equalar = true)
    plot_stem!(sf, 1:3, [1, 2, 3]; row = 1, col = 1, xscale = "log")
    d = sf.plot.data
    @test (d[1][:xaxis], d[1][:yaxis], d[2][:yaxis], d[3][:subplot]) == ("x2", "y2", "y3", "polar")
    @test (d[4][:xaxis], d[4][:yaxis], _lookup(sf.plot.layout, :yaxis4, :scaleanchor)) == ("x3", "y4", "x3")
    @test _axis_type(sf, :xaxis) == "log" && _axis_type(sf, :xaxis2) != "log"
    @test _pt_rejects(() -> plot_scatter!(sf, 1:3, [1, 2]; row = 1, col = 1), sf)
    ins = subplots(1, 1; sync = false)
    inset!(ins, (0.55, 0.55, 0.4, 0.4))
    plot_violin!(ins, [1.0, 10, 100]; inset = 1, yscale = "log")
    @test ins.plot.data[1][:yaxis] == "y2" && _lookup(ins.plot.layout, :yaxis2, :type) == "log"
    # On a live window each mutator sends the renderer a script; a failed call none.
    scripts = String[]
    backend = (isopen = w -> true, close = w -> nothing, run = (w, s) -> (push!(scripts, s); "ok"))
    sp = SyncPlot(plot_scatter(1:3, 1:3), nothing, :pt_window, "pt-div", PlotlySupply._SyncPlotResources(nothing, backend))
    @test _pt_rejects(() -> plot_heatmap!(sp, _PT_U; show = true), sp) && isempty(scripts)
    @test plot_heatmap!(sp, _PT_U) === nothing
    @test length(sp.plot.data) == 2 && !isempty(scripts)
end
