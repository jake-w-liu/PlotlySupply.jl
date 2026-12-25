# annotate!, the default legend position, log_ticks, the input and validation rules
# of the extended charts, add_trace! routing and the headless exports.
using Test
using PlotlySupply

isdefined(@__MODULE__, :_PLOTLYSUPPLY_TESTUTILS) || include("testutils.jl")

const _API_JSON = PlotlySupply.PlotlyBase.JSON
# `f()` throws an ArgumentError whose message contains `needle`.
function _api_throws(f, needle::AbstractString = "")
    try
        f()
    catch err
        return err isa ArgumentError && occursin(needle, err.msg)
    end
    return false
end
# Such a call also leaves the figure as it was.
_api_atomic(fig, f, needle = "") = (before = json(fig); _api_throws(f, needle) && json(fig) == before)
_api_ann(fig) = [PlotlySupply._symbol_dict(a) for a in fig.layout.fields[:annotations]]

@testset "annotate!" begin
    fig = plot_scatter(1:5, 1:5)
    annotate!(fig, 3, 0.5, "peak"; arrowhead = 2)
    annotate!(fig, 1, 0.1, "start"; showarrow = false)
    @test [a[:text] for a in _api_ann(fig)] == ["peak", "start"] && _api_ann(fig)[2][:showarrow] == false
    annotate!(fig, 2, 2, L"\alpha^2")
    @test last(_api_ann(fig))[:text] == raw"$\alpha^2$"
    # fontsize/color win over a font passthrough; grey levels and Colors.jl values are accepted.
    annotate!(fig, 1, 1, "t"; fontsize = 9, color = "0.35", font = attr(size = 30, color = "red"), font_family = "Arial",
        arrowcolor = :red, bgcolor = PlotlySupply.Colors.RGB(0, 0, 1))
    a = last(_api_ann(fig))
    @test (a[:font][:size], a[:font][:color], a[:font][:family], a[:arrowcolor], a[:bgcolor]) == (9, "#595959", "Arial", "red", "#0000FF")
    annotate!(fig, 2, 2, "a"; showarrow = false, anchor = :topleft, rotation = 30, background = "white",
        background_opacity = 0.5, edgecolor = "black")
    a = last(_api_ann(fig))
    @test (a[:xanchor], a[:yanchor], a[:textangle]) == ("left", "top", -30.0)   # rotation is counter-clockwise
    @test (a[:bgcolor], a[:bordercolor]) == ("rgba(255,255,255,0.5)", "black")
    cat = plot_scatter(["a", "b"], [1, 2])
    annotate!(cat, "b", 2, "category")
    @test only(_api_ann(cat))[:x] == "b"

    # Coordinates: data (converted on log axes), axes fractions, paper, mixed; offset in pixels, y up.
    lg = plot_scatter(1:100, (1:100) .^ 2; xscale = "log", yscale = "log")
    annotate!(lg, 50, 1000, "knee"; offset = (30, 20))
    a = last(_api_ann(lg))
    @test (a[:x], a[:y], a[:ax], a[:ay]) == (log10(50), 3.0, 30, -20)
    annotate!(lg, 0.02, 0.95, "(a)"; coords = :axes, showarrow = false, offset = (4, -2))
    a = last(_api_ann(lg))
    @test (a[:xref], a[:yref], a[:xshift], a[:yshift]) == ("x domain", "y domain", 4, -2)
    annotate!(lg, 0.5, 100, "log y"; xcoords = :axes)
    @test (last(_api_ann(lg))[:xref], last(_api_ann(lg))[:y]) == ("x domain", 2.0)
    annotate!(lg, 0.5, 1.02, "caption"; coords = :paper, showarrow = false)
    @test (last(_api_ann(lg))[:xref], last(_api_ann(lg))[:yref]) == ("paper", "paper")
    annotate!(lg, 10, 100, "tail"; xytext = (100, 10_000))   # arrow from the text at xytext
    @test (last(_api_ann(lg))[:axref], last(_api_ann(lg))[:ax], last(_api_ann(lg))[:ay]) == ("x", 2.0, 4.0)

    for (call, needle) in (
        (() -> annotate!(lg, 0, 10, "zero"), "cannot be placed on logarithmic"),
        (() -> annotate!(lg, 1, 1, "x"; coords = :pixels), "`coords` must be :data, :axes, :paper or :figure"),
        (() -> annotate!(lg, 1, 1, "x"; xref = "x7"), "does not have"),
        (() -> annotate!(lg, 1, 1, "x"; arowhead = 2), "unknown keyword `arowhead`"),
        (() -> annotate!(lg, 1, 1, "x"; offset = (1, 1), ax = 3), "`offset` and `ax`"),
        (() -> annotate!(lg, 1, 1, "cost \$5"), "`text`"),
        (() -> annotate!(lg, 1, 1, "x"; row = 1, col = 1), "a single figure has one cell"),
        (() -> annotate!(lg, 1, 1, "x"; anchor = :left, xanchor = "left"), "`anchor` and `xanchor`"),
        (() -> annotate!(lg, 1, 1, "x"; color = 0.5), "`color` must be a colour"),
        (() -> annotate!(lg, 1, 1, "x"; xytext = (1, 2), showarrow = false), "`xytext` places the text away"),
        (() -> annotate!(lg, 0.5, -0.1, "x"; coords = :figure), "`y` = -0.1 is outside the figure"),
    )
        @test _api_atomic(lg, call, needle)
    end
    @test _api_throws(() -> annotate!(plot_pie([1, 2]), 0.5, 0.5, "x"), "`coords = :data` needs Cartesian")

    # :figure is a fraction of the whole canvas at any size; a bottom caption gets margin.
    px(a, W, H, m) = (m.l + a[:x] * (W - m.l - m.r) + get(a, :xshift, 0), m.b + a[:y] * (H - m.t - m.b) + get(a, :yshift, 0))
    margins(f) = (; (s => _lookup(f.layout, :margin, s) for s in (:l, :r, :t, :b))...)
    ff = plot_scatter(1:3, 1:3; width = 600, height = 400)
    relayout!(ff; margin = attr(l = 60, r = 40, t = 50, b = 40))
    annotate!(ff, 0.25, 0.75, "inside"; coords = :figure, showarrow = false)
    for (W, H) in ((600, 400), (1000, 700))
        @test all(px(only(_api_ann(ff)), W, H, margins(ff)) .≈ (0.25W, 0.75H))
    end
    annotate!(ff, 0.5, 0.0, "Caption line one<br>line two"; coords = :figure, showarrow = false)
    m = margins(ff)
    @test m.b > 40 && (m.l, m.r, m.t) == (60, 40, 50)
    @test all(px(last(_api_ann(ff)), 600, 400, m) .≈ (300, 0.0))
    @test all(px(_api_ann(ff)[1], 600, 400, m) .≈ (150, 300))

    # SubplotFigure: the active cell or row/col; :axes on a pie cell uses the cell domain.
    sf = subplots(2, 1; sync = false)
    plot_scatter!(sf, 1:3, [1, 2, 3]; row = 2, col = 1)
    annotate!(sf, 2, 2, "active")
    @test (only(_api_ann(sf.fig))[:xref], only(_api_ann(sf.fig))[:yref]) == ("x2", "y2")
    @test _api_atomic(sf.fig, () -> annotate!(sf, 1, 1, "bad"; row = 3, col = 1), "`row` must be in 1:2")
    pies = subplots(1, 2; sync = false, specs = [Spec(kind = "domain") Spec(kind = "domain")])
    annotate!(pies, 0.5, 1.0, "right pie"; row = 1, col = 2, coords = :axes, showarrow = false)
    @test only(_api_ann(pies.fig))[:xref] == "paper" && only(_api_ann(pies.fig))[:x] > 0.5

    # fit = (width, height) in data units: the largest font that fits, never above fontsize.
    box = plot_scatter([0.0, 10.0], [0.0, 5.0]; mode = "markers", xrange = (0, 10), yrange = (0, 5))
    annotate!(box, 5, 4, "box"; fit = (2, 0.5), fontsize = 30)
    small = last(_api_ann(box))
    annotate!(box, 5, 1, "x"; fit = (4, 2))
    @test small[:showarrow] == false && small[:font][:size] < 30 && last(_api_ann(box))[:font][:size] == 12.0
    annotate!(box, 5, 2.5, "the quick brown fox jumps over the lazy dog"; fit = (4, 1), wrap = true)
    @test occursin("<br>", last(_api_ann(box))[:text])
    for (kw, needle) in (((fit = (1, 1), showarrow = true), "cannot draw an arrow"), ((fit = (0, 1),), "must be positive"),
            ((wrap = true,), "`wrap = true`"))
        @test _api_atomic(box, () -> annotate!(box, 1, 1, "x"; kw...), needle)
    end
end

@testset "default legend position" begin
    previous = get_default_legend_position()
    try
        set_default_legend_position!(:bottomleft)
        @test get_default_legend_position() == :bottomleft
        L = plot_scatter(1:10, 10:-1:1; legend = "t").layout.fields[:legend]
        @test (L[:xanchor], L[:yanchor]) == ("left", "bottom")
        @test subplots(1, 2; sync = false).legend_position == :bottomleft
        @test_throws ArgumentError set_default_legend_position!(:nowhere)
        @test get_default_legend_position() == :bottomleft
    finally
        set_default_legend_position!(previous)
    end
end

@testset "log_ticks" begin
    @test log_ticks(1e-3, 1; subs = (1, 2, 5)) == [0.001, 0.002, 0.005, 0.01, 0.02, 0.05, 0.1, 0.2, 0.5, 1.0]
    @test log_ticks(1, 1e-3; subs = [5, 2, 1, 2]) == log_ticks(1e-3, 1; subs = (1, 2, 5))
    @test log_ticks(4, 32; base = 2) == [4.0, 8.0, 16.0, 32.0]
    @test log_ticks(2, 3) == Float64[]
    # Correctly rounded decimal values far from 1.
    @test log_ticks(1e-300, 1e300) == [parse(Float64, "1e$k") for k in -300:300]
    for (args, kw, needle) in (((0, 1), (;), "`lo` must be finite and positive"), ((1, Inf), (;), "`hi` must be finite"),
            ((1, 10), (base = 1,), "`base` must be"), ((1, 10), (subs = (10,),), "[1, base)"),
            ((1, 10), (subs = (),), "must not be empty"), ((1, 1e300), (base = 1.0001,), "spans more than"))
        @test _api_throws(() -> log_ticks(args...; kw...), needle)
    end
end

@testset "a change of axis scale keeps a user range" begin
    h = plot_scatter([1.0, 10.0, 1000.0], [1.0, 2.0, 3.0]; xscale = "log", xrange = (1, 1000))
    plot_scatter!(h, [2.0], [1.0]; xscale = "linear")
    @test _lookup(h.layout, :xaxis, :range) ≈ [1.0, 1000.0]
    plot_scatter!(h, [3.0], [1.0]; xscale = "log")
    @test _lookup(h.layout, :xaxis, :range) ≈ [0.0, 3.0]
    k = plot_scatter([1.0, 10.0], [1.0, 2.0]; xrange = (-5, 10))
    @test _api_atomic(k, () -> plot_scatter!(k, [2.0], [1.0]; xscale = "log"), "cannot be shown on a \"log\" axis")
end

@testset "nested series inputs" begin
    xs = UnitRange{Int}[10:12, 20:22]
    for values in (UnitRange{Int}[1:3, 4:6], view([[1, 2, 3], [4, 5, 6]], :), [view(v, 1:3) for v in ([1, 2, 3, 9], [4, 5, 6, 9])],
            LinRange([1.0, 2.0], [3.0, 4.0], 2))
        fig = plot_scatter(values)
        @test [collect(t[:y]) for t in fig.data] == [collect(values[1]), collect(values[2])]
    end
    for (ctor, n) in ((plot_stem, 4), (plot_bar, 2), (plot_box, 2), (plot_violin, 2), (plot_scatterpolar, 2), (plot_area, 2))
        @test length(ctor(xs, UnitRange{Int}[1:3, 4:6]).data) == n
    end
    @test _api_throws(() -> plot_scatter(xs[1:1], [1:3, 4:6]))
end

@testset "pie and hierarchy charts" begin
    for ctor in (plot_pie, plot_funnelarea)
        @test _api_throws(() -> ctor([1, Inf]), "finite")
        @test _api_throws(() -> ctor([1, 2]; labels = ["a"]), "`labels` must have one entry")
        @test _api_throws(() -> ctor(Int[]), "`values` is empty")
        # Slice labels are drawn without MathJax: math becomes text.
        @test only(ctor([1, 2]; labels = [raw"$\beta_1$", "x"]).data)[:labels][1] == "<i>β</i><sub>1</sub>"
    end
    for ctor in (plot_sunburst, plot_treemap)
        labels, parents = ["2023", "2024", "Q1", "Q1"], ["", "", "2023", "2024"]
        ids = ["2023", "2024", "2023/Q1", "2024/Q1"]
        @test only(ctor(labels, parents; ids, values = [1, 2, 1, 2]).data)[:ids] == ids
        for (args, kw, needle) in (((labels, parents), (ids = ["a", "b", "c", "a"],), "`ids` must be unique"),
                ((["a", "b"], [""]), (;), ""), ((["a", "b"], ["", "a"]), (values = [1, -1],), "non-negative"),
                ((["a", "b"], ["", "a"]), (branchvalues = "sum",), "`branchvalues`"),
                ((["a", "b"], ["", "a"]), (colorscale = "no_such_map",), "unknown colorscale"))
            @test _api_throws(() -> ctor(args...; kw...), needle)
        end
        # A colour scale colours by value; explicit colours win.
        m = only(ctor(["a", "b"], ["", "a"]; values = [10, 3], colorscale = "Viridis").data)[:marker]
        @test m[:colors] == [10, 3] && haskey(PlotlySupply._symbol_dict(m), :colorscale)
        @test only(ctor(["a", "b"], ["", "a"]; values = [2, 1], colors = ["red", "blue"], colorscale = "Viridis").data)[:marker][:colors] == ["red", "blue"]
        tr = only(ctor([raw"$\alpha$", "b"], ["", raw"$\alpha$"]).data)
        @test (tr[:labels], tr[:ids]) == (["<i>α</i>", "b"], [raw"$\alpha$", "b"])
    end
end

@testset "funnel, waterfall, indicator, financial" begin
    # Plotly hides a funnel's value axis; an x title shows it.
    @test _lookup(plot_funnel([2, 1], ["a", "b"]; xlabel = "Users").layout, :xaxis, :visible) === true
    # Its numbers count from the middle of the bars: none are drawn unless asked for.
    @test isempty(_lookup(plot_funnel([2, 1], ["a", "b"]; xlabel = "Users").layout, :xaxis, :tickvals))
    @test _lookup(plot_funnel([2, 1], ["a", "b"]; xlabel = "Users", xticks = [-1, 1]).layout, :xaxis, :tickvals) == [-1, 1]
    cells = subplots(1, 2; sync = false)
    add_trace!(cells, bar(x = [2, 1], y = ["a", "b"], orientation = "h"); row = 1, col = 1)
    foreach(col -> plot_funnel!(cells, [2, 1], ["a", "b"]; row = 1, col = col, xlabel = "Users"), 1:2)
    @test !haskey(cells.plot.layout[:xaxis], :tickvals)  # the bars keep their numbers
    @test isempty(_lookup(cells.plot.layout, :xaxis2, :tickvals))
    log_x = plot_scatter([1, 10], [1, 2]; xscale = "log")
    @test _api_atomic(log_x, () -> plot_funnel!(log_x, [1, 2], ["a", "b"]), "logarithmic")
    @test _api_throws(() -> plot_waterfall(["a"], [1]; measure = ["sum"]), "`measure[1]`")
    @test _api_throws(() -> plot_waterfall(["a", "b"], [1, NaN]), "`y[2]` must be finite")

    @test only(plot_indicator(42).data)[:mode] == "number"
    @test only(plot_indicator(3; gauge_shape = "bullet").data)[:gauge][:shape] == "bullet"
    for (kw, needle) in (((mode = "number+delta",), "no `reference`"), ((gauge_range = [100, 0],), "lo < hi"),
            ((mode = "numbr",), "`mode` must combine"), ((gauge_shape = "round",), "`gauge_shape`"))
        @test _api_throws(() -> plot_indicator(1; kw...), needle)
    end

    for ctor in (plot_candlestick, plot_ohlc)
        fig = ctor(1:3, [1.0, 2.0, 3.0], [2.0, 3.0, 4.0], [0.5, 1.0, 2.0], [1.5, 2.5, 3.5]; yscale = "log", yrange = [0.1, 10])
        @test _lookup(fig.layout, :yaxis, :range) ≈ [-1.0, 1.0]
        @test _api_throws(() -> ctor(1:2, [1, 2], [2, 3], [0, 1], [1, 2]; yscale = "log"), "`low[1]` is on a logarithmic axis")
        # Missing values are gaps.
        @test isnan(only(ctor(1:3, [1.0, NaN, 3.0], [2.0, missing, 4.0], [0.5, nothing, 2.0], [1.5, NaN, 3.5]).data)[:open][2])
    end
    day(n) = PlotlySupply.Dates.Date(2024, 1, n)
    c = plot_candlestick([day(1), day(2)], [1, 2], [2, 3], [0.5, 1.5], [1.8, 2.2]; xticks = [day(1), day(2)])
    @test _lookup(c.layout, :xaxis, :tickvals) == ["2024-01-01", "2024-01-02"]
    # Plotly's range slider would lie on the cell below; one the user asks for stays.
    @test _lookup(c.layout, :xaxis, :rangeslider, :visible) === false
    update_xaxes!(c; rangeslider_visible = true)
    plot_ohlc!(c, [day(1), day(2)], [1, 2], [2, 3], [0.5, 1.5], [1.8, 2.2])
    @test _lookup(c.layout, :xaxis, :rangeslider, :visible) === true
end

@testset "sankey, parcoords, ternary, image" begin
    tr = only(plot_sankey([0], [1], [3]; node_color = [:red, "blue"]).data)
    @test tr[:node][:color] == ["red", "blue"]
    for (args, needle) in ((([-1], [1], [1]), "`source[1]` must be non-negative"), (([0.5], [1], [1]), "`source[1]` must be an integer"),
            (([0], [1], [-2]), "`value[1]` must be non-negative"), ((Int[], Int[], Int[]), "`source` is empty"))
        @test _api_throws(() -> plot_sankey(args...), needle)
    end
    dims = ["mass" => [1.2, 3.4, 2.2], "speed" => [10, 4, 7]]
    tr = only(plot_parcoords(dims; line_color = [1, 2, 3], colorscale = "magma").data)
    @test tr[:line][:color] == [1, 2, 3] && [d[:values] for d in tr[:dimensions]] == last.(dims)
    @test _lookup(plot_parcoords(dims; title = "T").layout, :margin, :t) > _lookup(plot_parcoords(dims).layout, :margin, :t)
    @test _api_throws(() -> plot_parcoords(dims; line_color = [1, 2]), "`line_color` must have one entry")
    @test _api_throws(() -> plot_parcoords(["a" => [1, 2], "b" => [1]]), "same number of values")
    @test _api_throws(() -> plot_ternary([1], [-1], [1]), "`b[1]` must be non-negative")
    with_style(PlotStyle(; linewidth = 3, marker_size = 9)) do
        t = only(plot_ternary([0.5, 0.2], [0.3, 0.5], [0.2, 0.3]; mode = "lines+markers").data)
        @test (t[:line][:width], t[:marker][:size]) == (3, 9)
    end
    rgb = reshape(collect(0:11), 2, 2, 3)   # plotly reads z[row][col] = [r, g, b]
    @test _API_JSON.json(only(plot_image(rgb).data)[:z]) == _API_JSON.json([[[rgb[i, j, c] for c in 1:3] for j in 1:2] for i in 1:2])
    @test _api_throws(() -> plot_image(zeros(UInt8, 2, 2, 2)))
    red, blue = (0xff, 0x00, 0x00), (0x00, 0x00, 0xff)
    colours = [PlotlySupply.Colors.RGB(1, 0, 0) PlotlySupply.Colors.RGB(0, 0, 1)]
    @test all(z -> _API_JSON.json(only(plot_image(z).data)[:z]) == "[[[255,0,0],[0,0,255]]]", (colours, [[red, blue]]))
end

@testset "add_trace! and addtraces! on SubplotFigure and Plot" begin
    specs = [Spec(kind = "domain") Spec(kind = "xy") Spec(kind = "scene"); Spec(kind = "geo") Spec(kind = "ternary") Spec(kind = "polar")]
    h = subplots(2, 3; sync = false, specs = specs)
    traces = (pie(values = [2.0, 1.0]), scatter(x = [1], y = [1], legendgroup = "g"), scatter3d(x = [1], y = [1], z = [1]),
        scattergeo(lon = [0.0], lat = [0.0]), PlotlySupply.PlotlyBase.scatterternary(a = [1], b = [1], c = [1]), scatterpolar(r = [1], theta = [0]))
    for (n, tr) in enumerate(traces)
        add_trace!(h, tr; row = fld1(n, 3), col = mod1(n, 3))
    end
    d = h.plot.data
    @test haskey(d[1].fields, :domain) && (d[2][:xaxis], d[2][:yaxis]) == ("x", "y")
    @test (d[3][:scene], d[4][:geo], d[5][:subplot], d[6][:subplot]) == ("scene", "geo", "ternary", "polar")
    @test allunique(t.fields[:legend] for t in d)      # one legend per cell
    @test !haskey(traces[2].fields, :xaxis)            # the caller's trace is not changed
    # A wrong kind for the cell, or a bad member of a batch, adds nothing.
    r = subplots(1, 2; sync = false, specs = [Spec(kind = "domain") Spec(kind = "xy")])
    @test _api_atomic(r.plot, () -> add_trace!(r, pie(values = [1.0]); row = 1, col = 2))
    @test _api_atomic(r.plot, () -> plot_scatter!(r, 1:2, [1.0, 2.0]; row = 1, col = 1))
    @test _api_atomic(r.plot, () -> addtraces!(r, scatter(x = [1], y = [1]), _UnsupportedTrace(); row = 1, col = 2))
    for fig in (plot_scatter(1:3, 1:3), make_subplots(rows = 1, cols = 2))
        for kw in ((row = 0,), (col = "a",), (row = 1.5,), (secondary_y = true,), (row = 5,))
            @test _api_atomic(fig, () -> add_trace!(fig, scatter(y = [1]); kw...), "add_trace!:")
        end
    end
end

@testset "headless export, json, grids, user data" begin
    f = plot_scatter(1:2, [3.0, NaN]; title = "α中文")
    @test occursin("[3.0,null]", json(f))   # a gap for plotly.js
    @test occursin("α中文", String(savefig(f; format = "json")))
    mktempdir() do dir
        path = joinpath(dir, "fig.html")
        savefig(path, f)
        @test occursin("<html", lowercase(read(path, String))) && occursin("Plotly", read(path, String))
        # An unsupported format is refused before the destination is opened.
        existing = joinpath(dir, "keep.unsupported")
        write(existing, "sentinel")
        @test_throws r"unsupported export format \"unsupported\"" savefig(existing, f; format = "unsupported")
        @test read(existing, String) == "sentinel"
    end
    g = mgrid(1:3, 1:2)
    @test g[1] == [1 1; 2 2; 3 3] && g[2] == [1 2; 1 2; 1 2] && eltype(g[1]) == Int
    Y, X = meshgrid(1:2, 1:3)
    @test size(X) == (3, 2)
    # User arrays are neither copied nor changed.
    U, x, y = [11 12 13; 21 22 23], [10, 20], [3.0, 1.0, 2.0]
    tr = only(plot_heatmap(x, [100, 200, 300], U).data)
    @test parent(tr.fields[:z]) === U && tr.fields[:x] === x
    plot_scatter(1:3, y; mode = "markers", legend = "a")
    @test U == [11 12 13; 21 22 23] && y == [3.0, 1.0, 2.0]
end
