# Public plotting API: constructors, their keywords, ranges and ticks,
# templates and legends, SubplotFigure routing, the extended charts, maps,
# annotate! and the headless exports (json, html).
using Test
using PlotlySupply

isdefined(@__MODULE__, :_PLOTLYSUPPLY_TESTUTILS) || include("testutils.jl")

const _API_PB = PlotlySupply.PlotlyBase

# `f()` throws an ArgumentError whose message contains `needle`.
function _api_throws(f, needle::AbstractString = "")
    try
        f()
    catch err
        err isa ArgumentError || return false
        return occursin(needle, err.msg)
    end
    return false
end

# A call that throws such an error leaves the figure exactly as it was.
_api_atomic(fig, f, needle::AbstractString = "") = (before = json(fig); _api_throws(f, needle) && json(fig) == before)

_api_scale(name) = PlotlySupply._resolve_colorscale(name; who = "test").scale
_api_has(obj, key) = haskey(PlotlySupply._symbol_dict(obj), key)
_api_ann(fig) = [PlotlySupply._symbol_dict(a) for a in fig.layout.fields[:annotations]]

@testset "2-D constructors: traces and figure options" begin
    x = 1:10
    y = rand(10)
    opts = (title = "T", xlabel = "x", ylabel = "y", xrange = [0, 10], yrange = [0, 1], width = 500, height = 400)

    fig = plot_scatter(x, y; opts..., grid = false, fontsize = 12)
    tr = only(fig.data)
    @test (tr[:type], tr[:mode]) == ("scatter", "lines")
    @test tr[:x] == x && tr[:y] == y
    _test_cartesian_options(fig; opts..., fontsize = 12, showgrid = false)

    y2 = [rand(10), rand(10)]
    fig = plot_scatter(x, y2; legend = ["a", "b"], mode = ["markers", "lines+markers"], color = ["red", "blue"], dash = ["dash", "dot"])
    @test [t[:y] for t in fig.data] == y2 && all(t -> t[:x] == x, fig.data)
    @test [t[:name] for t in fig.data] == ["a", "b"]
    @test [t[:mode] for t in fig.data] == ["markers", "lines+markers"]
    @test [t[:line][:color] for t in fig.data] == ["red", "blue"]
    @test [t[:line][:dash] for t in fig.data] == ["dash", "dot"]
    @test fig.layout[:showlegend] == true
    # Scalar options apply to every series; a shorter vector falls back to the default.
    fig = plot_scatter([0:3, 1:4], [rand(4), rand(4)]; mode = "markers", color = "purple", legend = "g")
    @test all(t -> (t[:mode], t[:line][:color], t[:name]) == ("markers", "purple", "g"), fig.data)
    @test [t[:x] for t in fig.data] == [0:3, 1:4]
    @test plot_scatter(1:10, [sin.(1:10), cos.(1:10)]; mode = ["markers"]).data[2][:mode] == "lines"
    # A one-element vector option on a single series is that series' value.
    tr = only(plot_scatter([1.0, 2, 3]; mode = ["markers"], color = ["red"], dash = ["dot"], legend = ["foo"]).data)
    @test (tr[:mode], tr[:name], tr[:line][:color], tr[:line][:dash]) == ("markers", "foo", "red", "dot")
    # y only: implicit 0-based x, an unnamed series has no legend entry.
    fig = plot_scatter(y2)
    @test all(t -> t[:x] == 0:9 && t[:name] == "" && t[:showlegend] == false, fig.data)
    @test !haskey(plot_scatter(1:5, rand(5)).layout.fields, :legend)
    @test isempty(only(plot_scatter(Float64[]).data)[:y])
    # Default spines are black, mirrored lines.
    for axis in (:xaxis, :yaxis)
        @test (_lookup(fig.layout, axis, :showline), _lookup(fig.layout, axis, :mirror), _lookup(fig.layout, axis, :linecolor)) ==
              (true, true, "#000000")
    end
    # fontsize = 0 (default) leaves the template's font alone.
    @test !haskey(plot_bar(1:5, rand(5)).layout.fields, :font)
    @test _lookup(plot_bar(1:5, rand(5); fontsize = 14).layout, :font, :size) == 14
end

@testset "plot_stem" begin
    x = 1:10
    y = rand(10)
    fig = plot_stem(x, y; title = "T", xrange = [0, 10], yrange = [0, 1], grid = false)
    heads, stems = _stem_parts(fig)
    @test only(heads)[:x] == x && only(heads)[:y] == y
    # One stem per point from y = 0, gap-separated.
    @test only(stems)[:x] == collect(Iterators.flatten((xi, xi, nothing) for xi in x))
    @test only(stems)[:y] == collect(Iterators.flatten((0, yi, nothing) for yi in y))
    @test only(heads)[:legendgroup] == only(stems)[:legendgroup]
    @test only(stems)[:line][:color] == "black"
    _test_cartesian_options(fig; title = "T", xrange = [0, 10], yrange = [0, 1], showgrid = false)

    fig = plot_stem(x, [rand(10), rand(10)]; legend = ["a", "b"], color = ["red", "blue"], showlegend = [true, false])
    heads, stems = _stem_parts(fig)
    @test [t[:name] for t in heads] == ["a", "b"]
    @test [t[:marker][:color] for t in heads] == ["red", "blue"]
    @test [t[:line][:color] for t in stems] == ["red", "blue"]
    @test _showlegends(heads) == [true, false] && _showlegends(stems) == [false, false]
    @test !haskey(heads[1].fields, :line)
    @test isempty(only(first(_stem_parts(plot_stem(Float64[]))))[:y])
end

@testset "bar, histogram, box, violin" begin
    x = 1:10
    y = rand(10)
    tr = only(plot_bar(x, y; title = "T").data)
    @test (tr[:type], tr[:x], tr[:y]) == ("bar", x, y)
    fig = plot_bar(x, [rand(10), rand(10)]; legend = ["a", "b"], color = ["red", "blue"])
    @test [t[:marker][:color] for t in fig.data] == ["red", "blue"]
    @test only(plot_bar([3, 2, 4], ["a", "b", "c"]; orientation = "h").data)[:orientation] == "h"
    @test plot_bar(["a", "b"], [[1, 2], [3, 4]]; barmode = "stack").layout[:barmode] == "stack"
    @test haskey(only(plot_bar([3, 2, 4]; error_y = [0.2, 0.3, 0.1]).data).fields, :error_y)

    h = randn(200)
    tr = only(plot_histogram(h; nbinsx = 30).data)
    @test (tr[:type], tr[:x], tr[:nbinsx]) == ("histogram", h, 30)
    fig = plot_histogram([randn(100), randn(100) .+ 1]; legend = ["a", "b"], histnorm = "probability")
    @test all(t -> t[:histnorm] == "probability", fig.data)
    # Several series overlay on shared bins.
    @test fig.layout[:barmode] == "overlay" && fig.data[1][:bingroup] == fig.data[2][:bingroup]
    @test !haskey(plot_histogram([randn(10)]).layout.fields, :barmode)
    # On a log x axis the histogram is binned in log10 and drawn as bars.
    tr = only(plot_histogram(exp.(randn(200)); xscale = "log").data)
    @test tr[:type] == "bar" && sum(tr[:y]) == 200

    for (ctor, type, mode) in ((plot_box, "box", :boxmode), (plot_violin, "violin", :violinmode))
        g = fill("A", 20)
        v = randn(20)
        tr = only(ctor(g, v; title = "T").data)
        @test (tr[:type], tr[:x], tr[:y]) == (type, g, v)
        multi = [randn(20), randn(20) .+ 1]
        fig = ctor(g, multi; legend = ["a", "b"], color = ["red", "blue"])
        @test all(t -> t[:x] == g, fig.data) && [t[:y] for t in fig.data] == multi
        @test [t[:line][:color] for t in fig.data] == ["red", "blue"]
        # Several boxes at one x sit side by side.
        @test fig.layout[mode] == "group"
        @test fig.layout[mode] == ctor(multi).layout[mode]
        @test !haskey(ctor([randn(5)]).layout.fields, mode)
        @test [t[:x] for t in ctor([g, fill("B", 20)], multi).data] == [g, fill("B", 20)]
    end
    @test only(plot_box([1, 2, 3], [[1.0, 2, 3]]; points = true).data)[:boxpoints] == "all"
    @test only(plot_violin([1, 2, 3], [[1.0, 2, 3]]; points = true, side = "positive").data)[:points] == "all"
    @test only(plot_violin(randn(5); side = "positive").data)[:side] == "positive"
end

@testset "plot_scatterpolar" begin
    theta = 0:0.1:2pi
    r = sin.(theta)
    fig = plot_scatterpolar(theta, r; title = "T", trange = [0, 360], rrange = [0, 1], grid = false, width = 500)
    tr = only(fig.data)
    @test (tr[:type], tr[:theta], tr[:r]) == ("scatterpolar", theta, r)
    polar = fig.layout[:polar]
    @test polar[:sector] == [0, 360] && polar[:radialaxis][:range] == [0, 1]
    @test polar[:radialaxis][:showgrid] == false && polar[:angularaxis][:showgrid] == false
    @test !haskey(fig.layout.fields, :xaxis)
    _test_cartesian_options(fig; title = "T", width = 500)
    # Without trange the plot is a full circle (no sector).
    @test !haskey(plot_scatterpolar([0, 90, 180], [1, 2, 3]).layout.fields[:polar], :sector)
    fig = plot_scatterpolar([0:30:90, 15:30:105], [rand(4), rand(4)]; mode = ["lines", "markers"], color = "red")
    @test [t[:mode] for t in fig.data] == ["lines", "markers"]
    @test [t[:theta] for t in fig.data] == [0:30:90, 15:30:105]
end

@testset "heatmap and contour: orientation, colour, equal aspect" begin
    for (ctor, type) in ((plot_heatmap, "heatmap"), (plot_contour, "contour"))
        U = rand(10, 20)
        fig = ctor(1:10, 1:20, U; zrange = [0, 1], colorscale = "Viridis", equalar = true, title = "T", xrange = [0, 10])
        tr = only(fig.data)
        # U[ix, iy] is drawn at (x[ix], y[iy]).
        _test_field_trace(tr, type, 1:10, 1:20, U)
        @test (tr[:zmin], tr[:zmax]) == (0, 1)
        @test tr[:colorscale] == _api_scale("Viridis")
        @test (fig.layout[:yaxis][:scaleanchor], fig.layout[:yaxis][:scaleratio]) == ("x", 1)
        _test_cartesian_options(fig; title = "T", xrange = [0, 10])
        @test !haskey(fig.layout.fields, :scene)
        plain = ctor(U)
        _test_field_trace(only(plain.data), type, 0:9, 0:19, U)
        @test !haskey(only(plain.data).fields, :colorscale)
        @test !haskey(plain.layout[:yaxis], :scaleanchor)
        # A single row or column still draws, with the aspect lock.
        thin = ctor([0.0], [0.0, 1.0, 2.0], rand(1, 3); equalar = true)
        @test _lookup(thin.layout, :yaxis, :scaleanchor) == "x"
        # Implicit coordinates start at 1 on a log axis (0 cannot be drawn).
        _test_field_trace(only(ctor(U; xscale = "log").data), type, 1:10, 0:19, U)
        # Plotly reads the transpose: rows along y.
        small = only(ctor([10, 20], [100, 200, 300], [11 12 13; 21 22 23]).data)
        @test Matrix(small[:z]) == [11 21; 12 22; 13 23]
        @test _API_PB.JSON.json(small[:z]) == "[[11,12,13],[21,22,23]]"
    end
end

@testset "plot_quiver" begin
    x = 1:10
    u = rand(10) .+ 0.1
    v = rand(10)
    fig = plot_quiver(x, x, u, v; color = "red", sizeref = 0.5, xrange = [0, 10])
    tr = only(fig.data)
    @test (tr[:type], tr[:mode], tr[:line][:color]) == ("scatter", "lines", "red")
    @test !haskey(tr.fields, :fill)
    # Shafts start at the points; the longest is 2/3 * sizeref long, the others scale.
    shafts = _quiver_shafts(tr)
    speed = hypot.(u, v)
    @test length(shafts) == 10
    for (i, (p0, p1)) in enumerate(shafts)
        @test p0 == (x[i], x[i])
        @test collect(p1 .- p0) ≈ [u[i], v[i]] ./ maximum(speed) .* (2 / 3 * 0.5)
    end
    @test fig.layout[:yaxis][:scaleanchor] == "x"
    # Arrowheads point back from the tip.
    q = only(plot_quiver([10.0], [20.0], [3.0], [0.0]).data)
    @test q[:x][1:2] ≈ [10.0, 10 + 2 / 3] && q[:x][3] === nothing
    @test q[:x][4] < q[:x][2] && q[:x][6] < q[:x][2] && q[:y][4] < q[:y][2] < q[:y][6]
    @test isempty(only(plot_quiver(Float64[], Float64[], Float64[], Float64[]).data)[:x])
    # Non-finite vectors are skipped, zero vectors draw nothing.
    mixed = @test_logs (:warn, r"skipped 1") plot_quiver([0.0, 10.0], [0.0, 10.0], [2.0, NaN], [0.0, 0.0])
    @test length(only(mixed.data)[:x]) == 7
    zero_q = @test_logs (:warn, r"zero magnitude") plot_quiver([0.0, 1.0], [0.0, 1.0], [0.0, 0.0], [0.0, 0.0])
    @test isempty(only(zero_q.data)[:x])
    # Extreme magnitudes still give finite arrows of the full length.
    for w in (1e308, floatmax(Float64), nextfloat(0.0))
        xv, yv = only(plot_quiver([0.0], [0.0], [w], [w]).data)[:x], only(plot_quiver([0.0], [0.0], [w], [w]).data)[:y]
        @test all(z -> z === nothing || isfinite(z), xv)
        @test hypot(xv[2] - xv[1], yv[2] - yv[1]) ≈ 2 / 3 rtol = 2e-15
    end
    @test _api_throws(() -> plot_quiver([1.0], [1.0], [1.0, 2.0], [1.0]))
    @test _api_throws(() -> plot_quiver([0.0], [0.0], [1.0], [0.0]; sizeref = -1))
    @test _api_throws(() -> plot_quiver([0.0], [0.0], [1.0], [0.0]; sizeref = NaN))
    @test _api_throws(() -> plot_quiver([0.0], [0.0], Any["bad"], [0.0]))
end

@testset "3-D constructors" begin
    X = [i for i in 1:10, j in 1:20]
    Y = [j for i in 1:10, j in 1:20]
    Z = rand(10, 20)
    scene_opts = (xlabel = "x", ylabel = "y", zlabel = "z", xrange = [0, 10], yrange = [0, 20], zrange = [0, 1])
    fig = plot_surface(X, Y, Z; title = "T", colorscale = "Viridis", aspectmode = "cube", grid = false, showaxis = false, scene_opts...)
    tr = only(fig.data)
    @test (tr[:type], tr[:x], tr[:y], tr[:z]) == ("surface", X, Y, Z)
    @test tr[:colorscale] == _api_scale("Viridis")
    _test_scene_options(fig; aspectmode = "cube", showgrid = false, visible = false, scene_opts...)
    _test_cartesian_options(fig; title = "T")
    @test !haskey(fig.layout.fields, :xaxis) && !haskey(fig.layout.fields, :yaxis)
    C = rand(10, 20)
    tr = only(plot_surface(Z; surfacecolor = C).data)
    @test tr[:x] == 0:9 && tr[:y] == 0:19 && tr[:surfacecolor] == C
    # shared_coloraxis puts the colour scale on one layout colour axis.
    shared = plot_surface(X, Y, Z; surfacecolor = C, shared_coloraxis = true, colorscale = "Viridis")
    @test only(shared.data)[:coloraxis] == "coloraxis" && !haskey(only(shared.data).fields, :colorscale)
    @test _lookup(shared.layout, :coloraxis, :colorscale) == _api_scale("Viridis")
    # An empty colorscale gives the shared axis the default surface scale (not plotly's diverging autocolorscale).
    @test _lookup(plot_surface(Z; shared_coloraxis = true, colorscale = "").layout, :coloraxis, :colorscale) ==
        _lookup(plot_surface(Z; shared_coloraxis = true).layout, :coloraxis, :colorscale)

    fig = plot_scatter3d(1:10, 1:10, rand(10); mode = "markers", color = "red", legend = "t", perspective = false)
    tr = only(fig.data)
    @test (tr[:type], tr[:mode], tr[:name], tr[:line][:color]) == ("scatter3d", "markers", "t", "red")
    @test fig.layout[:scene][:camera][:projection][:type] == "orthographic"
    # Shared 1-D x/y broadcast over several z series.
    fig = plot_scatter3d(1:3, 1:3, [[1.0, 2, 3], [4.0, 5, 6]]; legend = ["a", "b"], mode = ["markers", "lines"])
    @test length(fig.data) == 2 && collect(fig.data[2][:x]) == [1, 2, 3] && fig.data[2][:z] == [4.0, 5, 6]

    u, v, w = rand(10), rand(10), rand(10)
    fig = @test_logs (:warn, r"plot_quiver3d: `colorscale` is ignored") plot_quiver3d(1:10, 1:10, 1:10, u, v, w;
        color = "red", colorscale = "Viridis", sizeref = 0.5, zrange = [0, 10])
    tr = only(fig.data)
    @test tr[:type] == "cone" && (tr[:u], tr[:v], tr[:w]) == (u, v, w)
    @test (tr[:sizemode], tr[:sizeref], tr[:anchor]) == ("scaled", 0.5, "cm")
    # One uniform colour, no colour bar.
    @test tr[:colorscale] == [[0, "red"], [1, "red"]] && tr[:showscale] == false
    @test only(plot_quiver3d([0.0], [0.0], [0.0], [1.0], [0.0], [0.0]; color = ["red"]).data)[:colorscale] == [[0, "red"], [1, "red"]]
    @test !haskey(only(plot_quiver3d([0.0], [0.0], [0.0], [1.0], [0.0], [0.0]).data).fields, :colorscale)
    _test_scene_options(fig; zrange = [0, 10])
end

@testset "scale, marker and legend keywords across series types" begin
    y = rand(10) .+ 0.1
    for (name, build) in (
        ("scatter", kw -> plot_scatter(1:10, y; kw...)),
        ("stem", kw -> plot_stem(1:10, y; kw...)),
        ("bar", kw -> plot_bar(1:10, y; kw...)),
        ("box", kw -> plot_box(y; kw...)),
        ("violin", kw -> plot_violin(y; kw...)),
        ("heatmap", kw -> plot_heatmap(1:3, 1:4, rand(3, 4); kw...)),
        ("contour", kw -> plot_contour(1:3, 1:4, rand(3, 4); kw...)),
    )
        @testset "$name" begin
            _test_log_axes(build((xscale = "log", yscale = "log")); x = true, y = true)
            _test_log_axes(build((yscale = "log",)); x = false, y = true)
        end
    end
    # Data stay in data units on a log axis.
    @test only(plot_scatter(1:10, y; xscale = "log").data)[:x] == 1:10
    @test _api_throws(() -> plot_scatter(1:2, [1, 2]; xscale = "logarithmic"), "`xscale` must be one of")

    two = [rand(10), rand(10)]
    for (name, build) in (
        ("scatter", kw -> plot_scatter(1:10, two; kw...).data),
        ("scatterpolar", kw -> plot_scatterpolar(1:10, two; kw...).data),
        ("scatter3d", kw -> plot_scatter3d([1:10, 1:10], [1:10, 1:10], two; kw...).data),
    )
        @testset "$name markers" begin
            traces = build((mode = "markers", marker_size = [8, 12], marker_symbol = ["circle", "square"], showlegend = [true, false]))
            @test _marker_sizes(traces) == [8, 12] && _marker_symbols(traces) == ["circle", "square"]
            @test _showlegends(traces) == [true, false]
            traces = build((marker_size = 6, marker_symbol = "diamond", showlegend = true))
            @test _marker_sizes(traces) == [6, 6] && _marker_symbols(traces) == ["diamond", "diamond"]
            @test _showlegends(traces) == [true, true]
        end
    end
    for build in (kw -> plot_bar(two; kw...), kw -> plot_histogram(two; kw...), kw -> plot_box(two; kw...), kw -> plot_violin(two; kw...))
        @test _showlegends(build((showlegend = [true, false],)).data) == [true, false]
        @test _showlegends(build((showlegend = false,)).data) == [false, false]
    end
    # Entries beyond the number of series are ignored.
    @test _showlegends(plot_bar([1, 2, 3]; showlegend = [true, false, true]).data) == [true]

    # Error bars per series.
    @test only(plot_scatter(1:5, rand(5); error_y = fill(0.1, 5)).data)[:error_y][:array] == fill(0.1, 5)
    m = plot_scatter(1:3, [[1, 2, 3], [4, 5, 6]]; error_y = [[0.1, 0.1, 0.1], [0.2, 0.2, 0.2]])
    @test m.data[2][:error_y][:array] == [0.2, 0.2, 0.2] && m.data[2][:error_y][:visible] == true
    @test !any(t -> haskey(t.fields, :error_y), plot_scatter([1:3, 1:3], [1:3, 4:6]; error_y = Vector{Vector{Float64}}()).data)
end

@testset "nested series inputs" begin
    ranges = UnitRange{Int}[1:3, 4:6]
    xs = UnitRange{Int}[10:12, 20:22]
    for values in (ranges, view([[1, 2, 3], [4, 5, 6]], :), [view(v, 1:3) for v in ([1, 2, 3, 9], [4, 5, 6, 9])],
            AbstractVector[1:3, view([4, 5, 6, 9], 1:3)], LinRange([1.0, 2.0], [3.0, 4.0], 2))
        fig = plot_scatter(values)
        @test length(fig.data) == 2
        @test [collect(t[:y]) for t in fig.data] == [collect(values[1]), collect(values[2])]
        @test collect(fig.data[1][:x]) == 0:(length(values[1]) - 1)
    end
    @test isempty(plot_scatter(AbstractVector[]).data)
    for (ctor, n) in ((plot_scatter, 2), (plot_stem, 4), (plot_bar, 2), (plot_box, 2), (plot_violin, 2),
            (plot_scatterpolar, 2), (plot_area, 2))
        @test length(ctor(xs, ranges).data) == n
    end
    @test length(plot_scatter3d(xs, xs, ranges).data) == 2
    @test length(plot_histogram(ranges).data) == 2
    # x and y series counts must agree.
    @test _api_throws(() -> plot_scatter(xs[1:1], ranges))
    @test _api_throws(() -> plot_scatter(xs, 1:3))
end

@testset "templates" begin
    fig = plot_scatter(1:10, rand(10))
    serialized(v) = _API_PB.JSON.parse(_API_PB.JSON.json(v; allownan = true))
    for name in (:plotly_dark, :ggplot2, :seaborn, :simple_white, :presentation, :xgridoff, :ygridoff, :gridon)
        set_template!(fig, string(name))
        @test fig.layout.fields[:template] isa _API_PB.Template
        @test serialized(fig.layout)["template"] == serialized(PlotlySupply._resolve_template(name))
    end
    # An unknown name warns and falls back to the default.
    @test_logs (:warn,) set_template!(fig, "none")
    @test fig.layout.fields[:template] == PlotlySupply._resolve_template(:plotly_white)
    # Compound names and Template objects; a default applies to new figures.
    previous = get_default_template()
    custom = _API_PB.Template(layout = attr(paper_bgcolor = "rgb(12, 34, 56)"))
    try
        set_template!(fig, " plotly_white + xgridoff ")
        @test fig.layout.fields[:template] == PlotlySupply._resolve_template("plotly_white+xgridoff")
        @test set_default_template!("plotly_white + xgridoff") === Symbol("plotly_white+xgridoff")
        @test plot_scatter(1:3, 1:3).layout.fields[:template] == PlotlySupply._resolve_template("plotly_white+xgridoff")
        @test set_default_template!(custom) === custom
        @test get_default_template() === custom
        @test serialized(plot_scatter(1:3, 1:3).layout)["template"] == serialized(PlotlySupply._resolve_template(custom))
    finally
        set_default_template!(previous)
    end
    @test get_default_template() == previous
end

@testset "legend placement" begin
    x = 1:10
    falling = collect(10.0:-1:1) ./ 10
    fig = plot_scatter(x, falling; legend = "trace")
    L = fig.layout.fields[:legend]
    # The top right is free of data: the legend goes there, translucent.
    @test (L[:xanchor], L[:yanchor], L[:bgcolor]) == ("right", "top", "rgba(255,255,255,0.72)")
    @test L[:x] ≈ 0.98 && L[:y] ≈ 0.97
    for (position, anchors) in (
        (:topleft, ("left", "top")), (:top, ("center", "top")), (:right, ("right", "middle")),
        (:center, ("center", "middle")), (:left, ("left", "middle")), (:bottomright, ("right", "bottom")),
        (:bottom, ("center", "bottom")), (:bottomleft, ("left", "bottom")), (:outside_top, ("center", "bottom")),
        (:upper_left, ("left", "top")), ("top-right", ("right", "top")), (:lower_right, ("right", "bottom")),
    )
        set_legend!(fig; position = position)
        @test (fig.layout.fields[:legend][:xanchor], fig.layout.fields[:legend][:yanchor]) == anchors
    end
    set_legend!(fig; position = :outside_left)
    @test (fig.layout.fields[:legend][:xanchor], fig.layout.fields[:legend][:xref]) == ("left", "container")
    set_legend!(fig; position = :outside_bottom)
    @test (fig.layout.fields[:legend][:yanchor], fig.layout.fields[:legend][:yref]) == ("bottom", "container")
    # Outside right: just beyond the plot area, and kept when traces are added.
    set_legend!(fig; position = :outside_right, inset = (0.02, 0.03))
    @test fig.layout.fields[:legend][:xanchor] == "left" && 1.002 < fig.layout.fields[:legend][:x] < 1.02
    plot_scatter!(fig, x, collect(1.0:10.0) ./ 10; legend = "next")
    @test fig.layout.fields[:legend][:xanchor] == "left"
    @test_throws r"set_legend!: unknown legend position :nowhere" set_legend!(fig; position = :nowhere)
    # showlegend = true forces a legend for an unnamed trace.
    plain = plot_scatter(1:5, rand(5))
    set_legend!(plain; position = :topright, showlegend = true)
    @test plain.layout.fields[:showlegend] == true && haskey(plain.layout.fields, :legend)

    previous = get_default_legend_position()
    try
        set_default_legend_position!(:bottomleft)
        @test get_default_legend_position() == :bottomleft
        L = plot_scatter(x, falling; legend = "t").layout.fields[:legend]
        @test (L[:xanchor], L[:yanchor]) == ("left", "bottom")
    finally
        set_default_legend_position!(previous)
    end

    # Pie-like traces get the default legend styling.
    pie_fig = plot_pie([3, 2, 1]; labels = ["a", "b", "c"])
    @test pie_fig.layout.fields[:showlegend] === true
    @test all(k -> haskey(pie_fig.layout.fields[:legend], k), (:x, :y, :xanchor, :yanchor, :bgcolor))
end

@testset "default legend avoids markers when a corner is free" begin
    # A deterministic stream (splitmix64), independent of the global RNG.
    state = UInt64(0x2024)
    function draw()
        state += 0x9e3779b97f4a7c15
        z = state
        z = (z ⊻ (z >> 30)) * 0xbf58476d1ce4e5b9
        z = (z ⊻ (z >> 27)) * 0x94d049bb133111eb
        z ⊻= z >> 31
        return Float64(z >> 11) / Float64(UInt64(1) << 53)
    end
    pad = PlotlySupply._SCAT_LEGEND_AUTORANGE_PAD
    window(v) = (lo = minimum(v); hi = maximum(v); s = (hi - lo) / (1 - 2pad); (lo - pad * s, hi + pad * s))
    function covered(xs, ys, pl, bw, bh)
        u0 = pl[:xanchor] == "left" ? pl[:x] : pl[:xanchor] == "right" ? pl[:x] - bw : pl[:x] - bw / 2
        v0 = pl[:yanchor] == "bottom" ? pl[:y] : pl[:yanchor] == "top" ? pl[:y] - bh : pl[:y] - bh / 2
        (xl, xh), (yl, yh) = window(xs), window(ys)
        return count(i -> u0 <= (xs[i] - xl) / (xh - xl) <= u0 + bw && v0 <= (ys[i] - yl) / (yh - yl) <= v0 + bh, eachindex(xs))
    end
    placements = map(PlotlySupply._scat_position_placement, PlotlySupply._SCAT_LEGEND_POSITIONS)
    free_cases = 0
    violations = 0
    for _ in 1:200
        n = 3 + floor(Int, 100 * draw()^2)
        xs = sort!([10 * draw() for _ in 1:n])
        ys = [draw() for _ in 1:n]
        fig = plot_scatter(xs, ys; mode = "markers", legend = "a")
        w, h = PlotlySupply._scat_legend_figure_px(fig.layout)
        bw = min(0.6, (PlotlySupply._SCAT_LEGEND_SAMPLE_PX + PlotlySupply._SCAT_LEGEND_CHAR_PX) / w)
        bh = min(0.6, (PlotlySupply._SCAT_LEGEND_PAD_PX + PlotlySupply._SCAT_LEGEND_ROW_PX) / h)
        L = fig.layout.fields[:legend]
        chosen = findfirst(pl -> all(k -> L[k] == pl[k], (:x, :y, :xanchor, :yanchor)), placements)
        @test chosen !== nothing
        chosen === nothing && continue
        counts = [covered(xs, ys, pl, bw, bh) for pl in placements]
        if any(==(0), counts)
            free_cases += 1
            counts[chosen] == 0 || (violations += 1)
        end
    end
    @test violations == 0
    @test free_cases > 50
end

@testset "axis ranges: validation, log axes in data units, one-sided limits" begin
    for (kw, needle) in (
        ((xrange = [1, 1],), "plot_scatter: `xrange`: the range bounds must differ"),
        ((xrange = [1, 2, 3],), "must have exactly 2 elements"),
        ((yrange = [true, false],), "not Bool"),
        ((xrange = (1, Inf),), "bounds must be finite"),
        ((yrange = [missing, 1],), "an open bound of a one-sided limit is written `nothing`"),
        ((xrange = (0, 10), xscale = "log"), "bounds on a logarithmic axis are data values and must be positive"),
        ((xscale = "linear", xrange = ("a", "b")), "bounds on a linear axis must be numbers"),
    )
        @test _api_throws(() -> plot_scatter([1.0, 2.0], [1.0, 2.0]; kw...), needle)
    end
    # The automatic sentinels write no range; reversed ranges flip the axis.
    @test !_api_has(plot_scatter([1.0, 2.0], [1.0, 2.0]; xrange = [nothing, nothing]).layout[:xaxis], :range)
    @test !_api_has(plot_scatter([1.0, 2.0], [1.0, 2.0]; xrange = [0, 0]).layout[:xaxis], :range)
    @test _lookup(plot_scatter([1.0, 2.0], [1.0, 2.0]; yrange = (5, -5)).layout, :yaxis, :range) == [5, -5]

    # Log axes take data units (stored as log10), reversed too.
    p = plot_scatter([1.0, 10.0, 100.0], [1.0, 2.0, 3.0]; xscale = "log", xrange = (1, 1000))
    @test _lookup(p.layout, :xaxis, :range) == [0.0, 3.0]
    xrange!(p, (1000, 10))
    @test _lookup(p.layout, :xaxis, :range) == [3.0, 1.0]
    @test _api_atomic(p, () -> xrange!(p, (-1, 10)), "must be positive")
    # A scale switch keeps the data interval; one that cannot show it is refused.
    h = plot_scatter([1.0, 10.0, 1000.0], [1.0, 2.0, 3.0]; xscale = "log", xrange = (1, 1000))
    plot_scatter!(h, [2.0], [1.0]; xscale = "linear")
    @test _lookup(h.layout, :xaxis, :type) == "linear" && _lookup(h.layout, :xaxis, :range) ≈ [1.0, 1000.0]
    plot_scatter!(h, [3.0], [1.0]; xscale = "log")
    @test _lookup(h.layout, :xaxis, :range) ≈ [0.0, 3.0]
    k = plot_scatter([1.0, 10.0], [1.0, 2.0]; xrange = (-5, 10))
    @test _api_atomic(k, () -> plot_scatter!(k, [2.0], [1.0]; xscale = "log"), "the current x range (-5, 10) cannot be shown on a \"log\" axis")
    plot_scatter!(k, [2.0], [1.0]; xscale = "log", xrange = (1, 100))
    @test _lookup(k.layout, :xaxis, :range) ≈ [0.0, 2.0]
    ky = plot_scatter([1.0, 2.0], [1.0, 10.0]; yrange = (0, 10))
    @test _api_throws(() -> plot_scatter!(ky, [2.0], [1.0]; yscale = "log"), "clear the range first with `yrange!(fig, nothing)`")
    # An autoranged axis has nothing to convert.
    free = plot_scatter([1.0, 10.0], [1.0, 2.0])
    plot_scatter!(free, [2.0], [1.0]; xscale = "log")
    @test !_api_has(free.layout[:xaxis], :range) && _lookup(free.layout, :xaxis, :exponentformat) == "power"
    # A range set before the traces stays as set.
    f = plot_scatter([1.0, 10.0], [1.0, 2.0]; xscale = "log")
    plot_bar!(f, [5.0], [1.0]; xrange = (10, 1000))
    @test _lookup(f.layout, :xaxis, :range) ≈ [1.0, 3.0]

    # Dates and categories pass through unconverted.
    d = plot_scatter(["2020-01-01", "2020-03-01"], [1.0, 2.0])
    xrange!(d, ("2020-01-01", "2020-02-01"))
    @test _lookup(d.layout, :xaxis, :range) == ["2020-01-01", "2020-02-01"]
    num = plot_scatter([1.0, 2.0], [1.0, 2.0])
    @test _api_throws(() -> xrange!(num, ("2020-01-01", "2020-02-01")), "bounds on a linear axis must be numbers")

    # One-sided limits: the open end follows the data.
    q = plot_scatter([1.0, 2.0, 3.0], [1.0, 4.0, 2.0])
    yrange!(q, (0, nothing))
    @test _lookup(q.layout, :yaxis, :autorange) === true
    @test _lookup(q.layout, :yaxis, :autorangeoptions, :minallowed) == 0
    @test !_api_has(q.layout[:yaxis], :range)
    yrange!(q, (-1, 5))
    @test _lookup(q.layout, :yaxis, :range) == [-1, 5] && !_api_has(q.layout[:yaxis], :autorangeoptions)
    # A fixed end beyond all the data would show nothing.
    @test _api_atomic(q, () -> yrange!(q, (20, nothing)), "fixes one end of the axis beyond all of its data")
    lg = plot_scatter([1.0, 10.0], [1.0, 2.0]; xscale = "log")
    xrange!(lg, (0.1, nothing))
    @test _lookup(lg.layout, :xaxis, :autorangeoptions, :minallowed) ≈ -1.0

    # A twin y axis takes its own scale and range.
    t = plot_scatter([1.0, 2.0], [1.0, 2.0])
    plot_scatter!(t, [1.0, 2.0], [10.0, 1000.0]; secondary_y = true, yscale = "log", yrange = (1, 1e4), ylabel = "P")
    @test _lookup(t.layout, :yaxis2, :type) == "log" && _lookup(t.layout, :yaxis2, :range) ≈ [0.0, 4.0]
    @test _lookup(t.layout, :yaxis2, :overlaying) == "y"
    @test !_api_has(t.layout[:yaxis], :type) || _lookup(t.layout, :yaxis, :type) != "log"
end

@testset "tick keywords and log_ticks" begin
    f = plot_scatter(1:3, [1, 10, 100]; xticks = [1, 2, 3], xticklabels = ["a", "b", "c"])
    @test (_lookup(f.layout, :xaxis, :tickmode), _lookup(f.layout, :xaxis, :tickvals), _lookup(f.layout, :xaxis, :ticktext)) ==
          ("array", [1, 2, 3], ["a", "b", "c"])
    @test _api_throws(() -> plot_scatter(1:3, [1, 2, 3]; xticks = [1, 2], xticklabels = ["a"]), "got 1 tick labels for 2 tick values")
    @test _api_throws(() -> plot_scatter(1:3, [1, 2, 3]; yticklabels = ["a"]), "`yticklabels` needs `yticks`")
    # :decades labels powers of ten on a log axis only.
    d = plot_scatter(1:20, exp10.(range(-1, 2; length = 20)); yscale = "log", yticks = :decades)
    @test (_lookup(d.layout, :yaxis, :tickmode), _lookup(d.layout, :yaxis, :dtick), _lookup(d.layout, :yaxis, :exponentformat)) ==
          ("linear", 1, "power")
    @test _api_throws(() -> plot_scatter(1:3, [1, 2, 3]; yticks = :decades), "the `:decades` tick preset")
    @test _api_throws(() -> plot_scatter(1:3, [1, 2, 3]; yticks = :tens), "unknown tick preset :tens")
    # Many decades: every second one is labelled.
    wide = plot_scatter(1:20, exp10.(range(-6, 7; length = 20)); yscale = "log", yticks = :decades)
    @test _lookup(wide.layout, :yaxis, :dtick) == 2
    # Date tick values become ISO strings.
    day(n) = PlotlySupply.Dates.Date(2024, 1, n)
    c = plot_candlestick([day(1), day(2)], [1, 2], [2, 3], [0.5, 1.5], [1.8, 2.2]; xticks = [day(1), day(2)], xtickformat = "%b %d")
    @test _lookup(c.layout, :xaxis, :tickvals) == ["2024-01-01", "2024-01-02"]

    @test log_ticks(1e-3, 1; subs = (1, 2, 5)) == [0.001, 0.002, 0.005, 0.01, 0.02, 0.05, 0.1, 0.2, 0.5, 1.0]
    @test log_ticks(1, 1e-3; subs = [5, 2, 1, 2]) == log_ticks(1e-3, 1; subs = (1, 2, 5))
    @test log_ticks(4, 32; base = 2) == [4.0, 8.0, 16.0, 32.0]
    @test log_ticks(1, 100; subs = 1:9) == vcat(1.0:9.0, 10.0:10.0:90.0, 100.0)
    @test log_ticks(2, 3) == Float64[]
    # The values are the correctly rounded decimal literals, far from 1 too.
    @test log_ticks(1e-300, 1e300) == [parse(Float64, "1e$(k)") for k in -300:300]
    @test log_ticks(1, 3.0^40; base = 3) == [Float64(big(3)^k) for k in 0:40]
    for (call, needle) in (
        (() -> log_ticks(0, 1), "log_ticks: `lo` must be finite and positive"),
        (() -> log_ticks(1, Inf), "`hi` must be finite"),
        (() -> log_ticks(1, 10; base = 1), "`base` must be finite and greater than 1"),
        (() -> log_ticks(1, 10; subs = (10,)), "[1, base)"),
        (() -> log_ticks(1, 10; subs = ()), "must not be empty"),
        (() -> log_ticks(1, 1e300; base = 1.0001), "spans more than"),
    )
        @test _api_throws(call, needle)
    end
end

@testset "SubplotFigure: cells, legends, axis helpers" begin
    sf = subplots(2, 2; sync = false, title = "grid")
    @test (sf.rows, sf.cols, sf.legend_position) == (2, 2, get_default_legend_position())
    @test sf.plot === sf.fig && sf.data === sf.plot.data
    @test sf.plot.layout.fields[:template] == PlotlySupply._resolve_template(get_default_template())
    plot!(sf, 1:5, rand(5); legend = "A")
    subplot!(sf, 1, 2)
    plot_stem!(sf, 1:5, rand(5); legend = "B")
    subplot!(sf, 3)                      # row 2, col 1 (row-major index)
    @test_logs (:warn, r"ignores figure-level keyword\(s\) \[:title\]") plot_contour!(sf, rand(5, 5); title = "c")
    subplot!(sf, 2, 2)
    plot_heatmap!(sf, 1:5, 1:5, rand(5, 5))
    xlabel!(sf, "x22"); ylabel!(sf, "y22"); xrange!(sf, [0, 6]); yrange!(sf, [0, 6])
    @test [t[:type] for t in sf.plot.data] == ["scatter", "scatter", "scatter", "contour", "heatmap"]
    @test [(t[:xaxis], t[:yaxis]) for t in sf.plot.data[[1, 3, 4, 5]]] == [("x", "y"), ("x2", "y2"), ("x3", "y3"), ("x4", "y4")]
    # One legend per cell, placed in that cell.
    @test [t.fields[:legend] for t in sf.plot.data[[1, 3, 4, 5]]] == ["legend", "legend2", "legend3", "legend4"]
    L = sf.plot.layout.fields
    @test L[:legend2][:x] > L[:legend][:x] && L[:legend3][:y] < L[:legend][:y]
    @test (_lookup(sf.plot.layout, :xaxis4, :title, :text), _lookup(sf.plot.layout, :xaxis4, :range)) == ("x22", [0, 6])
    @test set_legend!(sf; position = :bottomleft) === sf && sf.legend_position == :bottomleft
    @test (_lookup(sf.plot.layout, :legend, :xanchor), _lookup(sf.plot.layout, :legend, :yanchor)) == ("left", "bottom")
    @test subplot_legends!(sf) === sf
    # One shared legend without per-cell legends.
    one = subplots(1, 2; sync = false, per_subplot_legends = false)
    plot_scatter!(one, 1:5, rand(5); legend = "A"); plot_scatter!(one, 1:5, rand(5); row = 1, col = 2, legend = "B")
    set_legend!(one; position = :bottomleft)
    @test (one.plot.layout.fields[:legend][:xanchor], haskey(one.plot.layout.fields, :legend2)) == ("left", false)

    # row/col keywords address a cell; scale keywords only touch that cell.
    s = subplots(1, 2; sync = false)
    @test plot_bar!(s, 1:3, [1.0, 10.0, 100.0]; row = 1, col = 2, xscale = "log", yscale = "log") === s
    _test_log_axes(s.plot; x = true, y = true, xaxis = :xaxis2, yaxis = :yaxis2)
    _test_log_axes(s.plot; x = false, y = false)
    @test (s.current_row, s.current_col) == (1, 2)
    # y-only, quiver and field mutators land in the active cell.
    g = subplots(2, 3; sync = false)
    for (r, c, call) in ((1, 1, sf -> plot_scatter!(sf, rand(5))), (1, 2, sf -> plot_bar!(sf, rand(5))),
            (1, 3, sf -> plot_box!(sf, fill("A", 5), randn(5))), (2, 1, sf -> plot_quiver!(sf, 1.0:5.0, 1.0:5.0, rand(5) .+ 0.1, rand(5))))
        subplot!(g, r, c)
        call(g)
        ax = PlotlySupply._cell_target(g; row = r, col = c)
        @test (last(g.plot.data)[:xaxis], last(g.plot.data)[:yaxis]) == (ax.xref, ax.yref)
    end
    @test _lookup(g.plot.layout, :yaxis4, :scaleanchor) == "x4"   # quiver keeps an equal aspect in its cell

    # Errors before any change.
    e = subplots(2, 2; sync = false)
    before = json(e.plot)
    @test _api_throws(() -> plot_scatter!(e, 1:2, 1:2; row = 1), "`row` and `col` must be provided together")
    @test _api_throws(() -> plot_scatter!(e, 1:2, 1:2; row = 3, col = 1), "`row` must be in 1:2")
    @test _api_throws(() -> plot_scatter!(e, 1:2, 1:2; secondary_y = true), "has no secondary y-axis")
    @test _api_throws(() -> plot_scatter!(e, 1:2, 1:2; inset = 1), "this figure has no insets")
    @test json(e.plot) == before && (e.current_row, e.current_col) == (1, 1)
    @test _api_throws(() -> plot_scatter!(subplots(1, 2; sync = false, specs = [Spec() missing]), 1:2, 1:2; row = 1, col = 2), "cell (1, 2) is empty")

    # Secondary y axis in a cell.
    tw = subplots(1, 1; sync = false, specs = fill(Spec(secondary_y = true), 1, 1))
    plot_scatter!(tw, 1:3, [1.0, 2, 3])
    plot_scatter!(tw, 1:3, [10.0, 20, 30]; secondary_y = true)
    ylabel!(tw, "secondary"; secondary_y = true)
    @test last(tw.plot.data)[:yaxis] == "y2" && _lookup(tw.plot.layout, :yaxis2, :title, :text) == "secondary"

    # 3-D and polar cells.
    sc = subplots(2, 2; sync = false, specs = fill(Spec(kind = "scene"), 2, 2))
    X = [Float64(i) for i in 1:3, j in 1:3]
    plot_surface!(sc, X, X', rand(3, 3); row = 1, col = 1)
    plot_surface!(sc, rand(3, 3); row = 1, col = 2)
    plot_scatter3d!(sc, 1.0:3.0, 1.0:3.0, rand(3); row = 2, col = 1)
    plot_quiver3d!(sc, 1.0:3.0, 1.0:3.0, 1.0:3.0, rand(3), rand(3), rand(3); row = 2, col = 2)
    @test [t[:scene] for t in sc.plot.data] == ["scene", "scene2", "scene3", "scene4"]
    pol = subplots(1, 1; sync = false, specs = fill(Spec(kind = "polar"), 1, 1))
    plot_scatterpolar!(pol, 0.0:30.0:330.0, rand(12))
    @test (only(pol.plot.data)[:type], only(pol.plot.data)[:subplot]) == ("scatterpolar", "polar")
    @test _api_atomic(pol.plot, () -> plot_box!(pol, [1:3, 4:6]))

    # Nested histograms overlay within their own cell (no figure-wide barmode).
    hs = subplots(1, 1; sync = false, per_subplot_legends = false)
    plot_histogram!(hs, UnitRange{Int}[1:3, 4:6])
    @test !haskey(hs.plot.layout.fields, :barmode)
    @test allequal(t.fields[:offsetgroup] for t in hs.plot.data)
    plot_box!(hs, UnitRange{Int}[1:3, 4:6])
    @test hs.plot.layout.fields[:boxmode] == "group"
end

@testset "SubplotFigure: add_trace!, addtraces! and routing by trace kind" begin
    sf = subplots(1, 2; sync = false)
    add_trace!(sf, scatter(x = [1, 2], y = [1, 2], name = "t1"); row = 1, col = 1)
    t1, t2 = scatter(x = [1, 2], y = [3, 4], name = "one", legendgroup = "g", showlegend = false), scatter(x = [5, 6], y = [7, 8], name = "two")
    @test addtraces!(sf, t1, t2; row = 1, col = 2) === sf
    @test all(t -> (t[:xaxis], t[:yaxis], t.fields[:legend]) == ("x2", "y2", "legend2"), sf.plot.data[2:3])
    @test (sf.plot.data[2][:showlegend], sf.plot.data[3][:showlegend]) == (false, true)
    @test !haskey(t1.fields, :xaxis)          # the caller's traces are not changed
    @test (sf.current_row, sf.current_col) == (1, 2)
    # A batch with an invalid member adds nothing.
    a = subplots(1, 2; sync = false)
    before = json(a.plot)
    @test_throws ArgumentError addtraces!(a, scatter(x = [1], y = [1]), _UnsupportedTrace(); row = 1, col = 2)
    @test_throws ArgumentError("addtraces!: `row` must be in 1:1; got 2.") addtraces!(a, scatter(x = [1], y = [1]); row = 2, col = 1)
    @test json(a.plot) == before

    specs = [Spec(kind = "domain") Spec(kind = "xy") Spec(kind = "scene"); Spec(kind = "geo") Spec(kind = "ternary") Spec(kind = "mapbox")]
    h = subplots(2, 3; sync = false, per_subplot_legends = false, specs = specs)
    fc = Dict("type" => "FeatureCollection", "features" => Any[])
    calls = (
        () -> plot_pie!(h, [3, 2]; row = 1, col = 1),
        () -> plot_sunburst!(h, ["root", "leaf"], ["", "root"]; row = 1, col = 1),
        () -> plot_treemap!(h, ["root", "leaf"], ["", "root"]; row = 1, col = 1),
        () -> plot_funnelarea!(h, [3, 2]; row = 1, col = 1),
        () -> plot_indicator!(h, 42; row = 1, col = 1),
        () -> plot_sankey!(h, [0], [1], [2.0]; row = 1, col = 1),
        () -> plot_parcoords!(h, ["a" => [1, 2], "b" => [3, 4]]; row = 1, col = 1),
        () -> plot_funnel!(h, [3, 2], ["a", "b"]; row = 1, col = 2),
        () -> plot_waterfall!(h, ["a", "b"], [1.0, -0.5]; row = 1, col = 2),
        () -> plot_area!(h, 1:2, [2.0, 3.0]; row = 1, col = 2),
        () -> plot_candlestick!(h, 1:2, [1.0, 2.0], [2.0, 3.0], [0.5, 1.5], [1.5, 2.5]; row = 1, col = 2),
        () -> plot_histogram2d!(h, [1.0, 2.0], [2.0, 3.0]; row = 1, col = 2),
        () -> plot_image!(h, reshape(UInt8.(0:11), 2, 2, 3); row = 1, col = 2),
        () -> plot_mesh3d!(h, [0.0, 1.0, 0.0], [0.0, 0.0, 1.0], [0.0, 0.0, 0.0]; row = 1, col = 3),
        () -> plot_isosurface!(h, [0.0, 1.0], [0.0, 1.0], [0.0, 1.0], [1.0, 2.0]; row = 1, col = 3),
        () -> plot_streamtube!(h, [0.0, 1.0], [0.0, 1.0], [0.0, 1.0], [1.0, 1.0], [0.0, 0.0], [0.0, 0.0]; row = 1, col = 3),
        () -> plot_choropleth!(h, ["CAN", "USA"], [1.0, 2.0]; row = 2, col = 1),
        () -> plot_scattergeo!(h, [0.0, 1.0], [2.0, 3.0]; row = 2, col = 1),
        () -> plot_ternary!(h, [0.2, 0.3], [0.3, 0.3], [0.5, 0.4]; row = 2, col = 2),
        () -> plot_scattermapbox!(h, [0.0, 1.0], [2.0, 3.0]; row = 2, col = 3),
        () -> plot_choroplethmapbox!(h, fc, ["a", "b"], [1.0, 2.0]; row = 2, col = 3),
        () -> plot_densitymapbox!(h, [0.0, 1.0], [2.0, 3.0], [1.0, 2.0]; row = 2, col = 3),
    )
    for call in calls
        n = length(h.data)
        @test call() === h
        @test length(h.data) == n + 1
    end
    for trace in h.data
        kind = _API_PB.get_subplotkind_from_trace_type(Symbol(trace.fields[:type]))
        kind == "domain" ? (@test haskey(trace.fields, :domain)) :
        kind == "xy" ? (@test (trace[:xaxis], trace[:yaxis]) == ("x", "y")) :   # the first xy cell
        kind == "scene" ? (@test trace.fields[:scene] == "scene") :
        kind == "geo" ? (@test trace.fields[:geo] == "geo") : (@test trace.fields[:subplot] == kind)
    end
    # A trace of the wrong kind for the cell is refused, the figure unchanged.
    r = subplots(1, 2; sync = false, per_subplot_legends = false, specs = [Spec(kind = "domain") Spec(kind = "xy")])
    for call in (() -> plot_scatter!(r, 1:2, [1.0, 2.0]; row = 1, col = 1), () -> plot_pie!(r, [1.0, 2.0]; row = 1, col = 2),
            () -> add_trace!(r, pie(values = [1.0, 2.0]); row = 1, col = 2),
            () -> addtraces!(r, scatter(x = 1:2, y = [1.0, 2.0]), pie(values = [1.0, 2.0]); row = 1, col = 2))
        @test _api_atomic(r.plot, call)
    end
    # Domain and geo traces get per-cell legends too.
    dg = subplots(1, 2; sync = false, specs = [Spec(kind = "domain") Spec(kind = "geo")])
    add_trace!(dg, pie(values = [2.0, 1.0], name = "d"); row = 1, col = 1)
    add_trace!(dg, scattergeo(lon = [0.0], lat = [0.0], name = "g"); row = 1, col = 2)
    @test [t.fields[:legend] for t in dg.data] == ["legend", "legend2"]
end

@testset "insets" begin
    sf = subplots(1, 1; sync = false)
    plot_scatter!(sf, 1:10, 1:10)
    k = inset!(sf, (0.55, 0.55, 0.4, 0.4))
    @test length(sf.insets) == 1
    @test plot_funnel!(sf, [3, 2, 1], ["a", "b", "c"]; inset = k) === sf
    @test plot_candlestick!(sf, 1:2, [1, 2], [2, 3], [0.5, 1.5], [1.5, 2.5]; inset = k) === sf
    @test annotate!(sf, 1, 1, "in"; inset = k) === sf
    @test all(t -> (t[:xaxis], t[:yaxis]) == ("x2", "y2"), sf.fig.data[2:end])
    @test (only(_api_ann(sf.fig))[:xref], only(_api_ann(sf.fig))[:yref]) == ("x2", "y2")
    @test _api_atomic(sf.fig, () -> plot_funnel!(sf, [1], ["a"]; inset = 9), "plot_funnel!: unknown inset id 9")
    @test _api_atomic(sf.fig, () -> plot_waterfall!(sf, ["a"], [1]; inset = k, secondary_y = true), "an inset has no secondary y-axis")
    @test _api_atomic(sf.fig, () -> plot_candlestick!(sf, 1:1, [1], [2], [0.5], [1.5]; inset = true), "`inset` must be an integer")
    # The log-axis checks read the inset's axes, not the host's.
    host = subplots(1, 1; sync = false)
    plot_scatter!(host, 1:3, [1, 10, 100]; yscale = "log", xscale = "log")
    lin = inset!(host, (0.1, 0.5, 0.4, 0.4))
    @test plot_waterfall!(host, ["a", "b"], [1, -2]; inset = lin) === host
    @test _api_throws(() -> plot_waterfall!(host, ["a"], [1]), "plot_waterfall!: the waterfall (y) axis is logarithmic")
end

@testset "extended charts: pie, funnelarea, sunburst, treemap" begin
    f = plot_pie([3, 2, 1]; labels = ["a", "b", "c"], hole = 0.3, colors = ["red", "green", "blue"])
    @test (only(f.data)[:type], only(f.data)[:hole], only(f.data)[:marker][:colors]) == ("pie", 0.3, ["red", "green", "blue"])
    @test only(plot_funnelarea([5, 3, 1]; labels = ["x", "y", "z"]).data)[:type] == "funnelarea"
    for ctor in (plot_pie, plot_funnelarea)
        name = String(nameof(ctor))
        @test _api_throws(() -> ctor([1, -1]), "$(name): `values[2]` must be non-negative")
        @test _api_throws(() -> ctor([1, Inf]), "finite")
        @test _api_throws(() -> ctor([1, 2]; labels = ["a"]), "`labels` must have one entry")
        @test _api_throws(() -> ctor(Int[]), "$(name): `values` is empty")
        @test only(ctor([1, 2]; colors = [:red, "blue"]).data)[:marker][:colors] == ["red", "blue"]
        # Slice labels are drawn without MathJax: math is converted to text.
        labels = only(ctor([1, 2]; labels = ["\$\\beta_1\$", "x"]).data)[:labels]
        @test labels == [PlotlySupply._label_plain("\$\\beta_1\$"), "x"] && !occursin('$', labels[1])
        fig = ctor([1, 2]; title = "Share", width = 500, height = 300.5, fontsize = 14)
        @test (_lookup(fig.layout, :title, :text), fig.layout[:height], _lookup(fig.layout, :font, :size)) == ("Share", 300.5, 14)
    end
    @test _api_throws(() -> plot_pie([1, 2]; hole = 1), "`hole`")

    for ctor in (plot_sunburst, plot_treemap)
        @test only(ctor(["a", "b", "c"], ["", "a", "a"]; values = [10, 3, 2]).data)[:type] == String(nameof(ctor))[6:end]
        # A repeated label needs unique ids.
        labels = ["2023", "2024", "Q1", "Q1"]
        parents = ["", "", "2023", "2024"]
        @test _api_throws(() -> ctor(labels, parents), "\"Q1\" more than once")
        ids = ["2023", "2024", "2023/Q1", "2024/Q1"]
        tr = only(ctor(labels, parents; ids = ids, values = [1, 2, 1, 2], branchvalues = :total).data)
        @test tr[:ids] == ids && tr[:branchvalues] == "total"
        @test _api_throws(() -> ctor(labels, parents; ids = ["a", "b", "c", "a"]), "`ids` must be unique")
        @test _api_throws(() -> ctor(["a", "b"], [""]))
        @test _api_throws(() -> ctor(["a", "b"], ["", "a"]; values = [1]))
        @test _api_throws(() -> ctor(["a", "b"], ["", "a"]; values = [1, -1]), "non-negative")
        @test _api_throws(() -> ctor(["a", "b"], ["", "a"]; branchvalues = "sum"), "`branchvalues`")
        @test _api_throws(() -> ctor(["a", "b"], ["", "a"]; colorscale = "no_such_map"), "unknown colorscale \"no_such_map\"")
        # A colour scale colours by value; explicit colours win.
        m = only(ctor(["a", "b", "c"], ["", "a", "a"]; values = [10, 3, 2], colorscale = "Viridis").data)[:marker]
        @test m[:colors] == [10, 3, 2] && m[:colorscale] == _api_scale("Viridis")
        @test only(ctor(["a", "b"], ["", "a"]; values = [2, 1], colors = ["red", "blue"], colorscale = "Viridis").data)[:marker][:colors] == ["red", "blue"]
        @test !_api_has(only(ctor(["a", "b"], ["", "a"]; colorscale = "Viridis").data)[:marker], :colors)
        # Math labels: plain text shown, original labels kept as ids.
        tr = only(ctor(["\$\\alpha\$", "b"], ["", "\$\\alpha\$"]).data)
        @test (tr[:labels], tr[:ids]) == (["α", "b"], ["\$\\alpha\$", "b"])
    end
end

@testset "extended charts: funnel, waterfall, indicator, area, financial, histogram2d" begin
    f = plot_funnel([100, 60, 30], ["A", "B", "C"]; xlabel = "Users", title = "Conversion", color = [:red, "green", "blue"], legend = "2024", grid = false)
    tr = only(f.data)
    @test (tr[:type], tr[:marker][:color], tr[:name]) == ("funnel", ["red", "green", "blue"], "2024")
    # Plotly hides a funnel's value axis; an x title shows it.
    @test _lookup(f.layout, :xaxis, :visible) === true
    @test !_api_has(plot_funnel([1, 2], ["a", "b"]).layout[:xaxis], :visible)
    @test _api_throws(() -> plot_funnel([1, 2], ["a"]), "`y` must have one entry")
    @test _api_throws(() -> plot_funnel(["x", "y"], ["a", "b"]), "`x[1]` must be a real number")
    log_x = plot_scatter([1, 10], [1, 2]; xscale = "log")
    @test _api_atomic(log_x, () -> plot_funnel!(log_x, [1, 2], ["a", "b"]), "logarithmic")

    w = plot_waterfall(["a", "b", "c"], [10, -3, missing]; measure = [:absolute, :relative, :total], yrange = (-5, 20))
    @test only(w.data)[:measure] == ["absolute", "relative", "total"] && _lookup(w.layout, :yaxis, :range) == [-5, 20]
    @test _api_throws(() -> plot_waterfall(["a", "b"], [1, 2]; measure = ["total"]))
    @test _api_throws(() -> plot_waterfall(["a"], [1]; measure = ["sum"]), "`measure[1]`")
    @test _api_throws(() -> plot_waterfall(["a", "b"], [1, NaN]), "`y[2]` must be finite")
    log_y = plot_scatter([1, 2], [1, 10]; yscale = "log")
    @test _api_atomic(log_y, () -> plot_waterfall!(log_y, ["a"], [1]), "logarithmic")

    plain = only(plot_indicator(42).data)
    @test plain[:mode] == "number" && !haskey(plain.fields, :delta) && !haskey(plain.fields, :gauge)
    tr = only(plot_indicator(72; reference = 50, gauge_range = (0, 100)).data)
    @test tr[:mode] == "number+delta+gauge" || (occursin("delta", tr[:mode]) && occursin("gauge", tr[:mode]))
    @test (tr[:delta][:reference], tr[:gauge][:axis][:range], tr[:gauge][:shape]) == (50, [0, 100], "angular")
    @test only(plot_indicator(3; gauge_shape = "bullet").data)[:gauge][:shape] == "bullet"
    @test _lookup(only(plot_indicator(0.5; number_suffix = "%").data), :number, :suffix) == "%"
    for (kw, needle) in (((mode = "number+delta",), "no `reference`"), ((gauge_range = 0:100,), "exactly 2 elements"),
            ((gauge_range = [100, 0],), "lo < hi"), ((mode = "numbr",), "`mode` must combine"), ((gauge_shape = "round",), "`gauge_shape`"))
        @test _api_throws(() -> plot_indicator(1; kw...), needle)
    end
    @test _api_throws(() -> plot_indicator(NaN), "`value` must be a finite")

    @test only(plot_area(1:5, rand(5)).data)[:fill] == "tozeroy"
    s = plot_area(1:5, [rand(5), rand(5)]; stack = true)
    @test all(t -> t[:stackgroup] == "one", s.data)
    a = only(plot_area([1.0, 2.0]).data)
    @test a[:x] == 0:1

    data = (1:3, [1.0, 2.0, 3.0], [2.0, 3.0, 4.0], [0.5, 1.0, 2.0], [1.5, 2.5, 3.5])
    for ctor in (plot_candlestick, plot_ohlc)
        fig = ctor(data...; yscale = "log", yrange = [0.1, 10], increasing_color = :teal, decreasing_color = "orange", legend = "ACME", xlabel = "day")
        tr = only(fig.data)
        @test tr[:type] == String(nameof(ctor))[6:end]
        @test (tr[:increasing][:line][:color], tr[:decreasing][:line][:color], tr[:name]) == ("teal", "orange", "ACME")
        @test _lookup(fig.layout, :yaxis, :range) ≈ [-1.0, 1.0]
        @test _api_throws(() -> ctor(1:3, [1, 2], [2, 3, 4], [0, 1, 2], [1, 2, 3]), "`open` must have one entry")
        @test _api_throws(() -> ctor(1:2, [1, 2], [2, 3], [0, 1], [1, Inf]), "`close[2]` must be finite")
        @test _api_throws(() -> ctor(1:2, [1, 2], [2, 3], [0, 1], [1, 2]; yscale = "log"), "`low[1]` is on a logarithmic axis")
        # Missing values are gaps.
        @test isnan(only(ctor(1:3, [1.0, NaN, 3.0], [2.0, missing, 4.0], [0.5, nothing, 2.0], [1.5, NaN, 3.5]).data)[:open][2])
    end
    tr = only(plot_histogram2d(randn(50), randn(50); nbinsx = 10, colorscale = "Viridis").data)
    @test tr[:type] == "histogram2d" && tr[:colorscale] == _api_scale("Viridis")

    for (call, needle) in ((() -> plot_funnel(Int[], String[]), "plot_funnel: `x` is empty"),
            (() -> plot_waterfall(String[], Float64[]), "plot_waterfall: `x` is empty"),
            (() -> plot_ohlc(Int[], Int[], Int[], Int[], Int[]), "plot_ohlc: `x` is empty"))
        @test _api_throws(call, needle)
    end
end

@testset "extended charts: sankey, parcoords, ternary, image, 3-D fields" begin
    tr = only(plot_sankey([0, 0, 1], [1, 2, 2], [3, 1, 2]; label = ["a", "b", "c"], node_color = [:red, "green", "blue"], link_color = ["gray", "gray", "black"]).data)
    @test (tr[:type], tr[:link][:value], tr[:node][:color], tr[:link][:color]) == ("sankey", [3, 1, 2], ["red", "green", "blue"], ["gray", "gray", "black"])
    @test plot_sankey([0], [5], [1]; label = ["a", "b"]) isa Plot     # nodes beyond the labels are fine
    for (args, needle) in ((([0], [1, 2], [5]), "`target` must have one entry"), (([-1], [1], [1]), "`source[1]` must be non-negative"),
            (([0.5], [1], [1]), "`source[1]` must be an integer"), (([0], [1], [-2]), "`value[1]` must be non-negative"),
            ((Int[], Int[], Int[]), "plot_sankey: `source` is empty"))
        @test _api_throws(() -> plot_sankey(args...), needle)
    end

    dims = ["mass \$m\$" => [1.2, 3.4, 2.2], "speed" => [10, 4, 7]]
    tr = only(plot_parcoords(dims; line_color = [1, 2, 3], colorscale = "magma").data)
    @test tr[:type] == "parcoords" && tr[:line][:colorscale] == _api_scale("magma")
    @test tr[:dimensions][1][:label] == PlotlySupply._label_plain("mass \$m\$")
    # A title gets its own band above the axis labels.
    @test _lookup(plot_parcoords(dims; title = "T").layout, :margin, :t) > _lookup(plot_parcoords(dims).layout, :margin, :t)
    for (kw, needle) in (((line_color = [1, 2],), "`line_color` must have one entry"), ((colorscale = "viridis",), "pass `line_color` too"))
        @test _api_throws(() -> plot_parcoords(dims; kw...), needle)
    end
    @test _api_throws(() -> plot_parcoords(["a" => [1, 2], "b" => [1]]), "same number of values")

    t = plot_ternary([0.6, 0.2], [0.3, 0.5], [0.1, 0.3]; mode = "lines+markers", color = :teal, marker_size = [8, 12], alabel = "Sand", legend = "soil")
    tr = only(t.data)
    @test (tr[:type], tr[:marker][:color], tr[:line][:color], tr[:marker][:size]) == ("scatterternary", "teal", "teal", [8, 12])
    @test _lookup(t.layout, :ternary, :aaxis, :title, :text) == "Sand"
    @test _api_throws(() -> plot_ternary([1], [-1], [1]), "`b[1]` must be non-negative")
    @test _api_throws(() -> plot_ternary([0], [0], [0]), "positive sum")
    # The active style's line width and marker size apply to ternary traces.
    with_style(PlotStyle(; linewidth = 3, marker_size = 9)) do
        tr = only(plot_ternary([0.5, 0.2], [0.3, 0.5], [0.2, 0.3]; mode = "lines+markers").data)
        @test (tr[:line][:width], tr[:marker][:size]) == (3, 9)
    end

    rgb = reshape(collect(0:11), 2, 2, 3)
    img = only(plot_image(rgb).data)
    # Plotly reads z[row][col] = [r, g, b].
    @test img[:type] == "image"
    @test _API_PB.JSON.json(img[:z]) == _API_PB.JSON.json([[[rgb[i, j, c] for c in 1:3] for j in 1:2] for i in 1:2])
    @test only(plot_image([[[255, 0, 0], [0, 255, 0]]]).data)[:type] == "image"
    @test _api_throws(() -> plot_image(zeros(UInt8, 2, 2, 2)))

    @test only(plot_mesh3d([0, 1, 0], [0, 0, 1], [0, 0, 0]; i = [0], j = [1], k = [2], color = "lightblue").data)[:type] == "mesh3d"
    x, y, z = [0.0, 1.0, 0.0, 0.0], [0.0, 0.0, 1.0, 0.0], [0.0, 0.0, 0.0, 1.0]
    for kw in ((i = [0],), (i = [0, 1], j = [1], k = [2]), (i = [0], j = [1], k = [4]), (intensity = [1.0, 2.0],), (opacity = 1.5,), (i = 0, j = 0, k = 0))
        @test _api_throws(() -> plot_mesh3d(x, y, z; kw...))
    end
    @test _api_throws(() -> plot_mesh3d(x, y[1:3], z))
    iso = plot_isosurface([0, 1, 0, 1], [0, 0, 1, 1], [0, 0, 0, 0], [1.0, 2, 3, 4]; surface_count = 3, zrange = [-1, 1])
    @test only(iso.data)[:surface][:count] == 3 && _lookup(iso.layout, :scene, :zaxis, :range) == [-1, 1]
    @test !haskey(iso.layout.fields, :yaxis)
    @test only(plot_volume([0, 1], [0, 1], [0, 1], [1.0, 2]).data)[:opacity] == 0.1
    @test only(plot_streamtube([0, 1], [0, 0], [0, 0], [1, 1], [0, 0], [0, 0]; sizeref = 0.5).data)[:type] == "streamtube"
end

@testset "geo and mapbox charts" begin
    locations = view(["unused", "USA", "CAN", "unused"], 2:3)
    values = 1.0:2.0
    lon = view([-999.0, -122.4, -73.9, 999.0], 2:3)
    lat = 37.8:2.9:40.7
    fc = Dict("type" => "FeatureCollection", "features" => Any[])

    c = plot_choropleth(locations, values; colorscale = "Blues", scope = "north america", trace = attr(hovertext = 11:12))
    @test (only(c.data)[:type], only(c.data)[:hovertext]) == ("choropleth", 11:12)
    @test _lookup(c.layout, :geo, :scope) == "north america"
    g = only(plot_scattergeo(lon, lat; color = 1:2, marker_size = 8:9, scope = "world", projection = "mercator").data)
    @test (g[:type], g[:marker][:color], g[:marker][:size]) == ("scattergeo", 1:2, 8:9)
    @test only(plot_scattergeo(lon, lat; marker_size = 0).data)[:marker][:size] == 0
    @test !haskey(only(plot_scattergeo(lon, lat).data).fields, :marker)

    m = plot_scattermapbox(lon, lat; zoom = 0, center_lon = -100)
    @test only(m.data)[:type] == "scattermapbox"
    @test (_lookup(m.layout, :mapbox, :style), _lookup(m.layout, :mapbox, :zoom), _lookup(m.layout, :mapbox, :center, :lon)) == ("open-street-map", 0, -100)
    @test !_api_has(_lookup(m.layout, :mapbox, :center), :lat)
    d = plot_densitymapbox(lon, lat, values; radius = 20:21, zoom = 0)
    @test (only(d.data)[:type], only(d.data)[:radius]) == ("densitymapbox", 20:21)
    style = Dict("version" => 8, "sources" => Dict{String,Any}(), "layers" => Any[])
    @test _lookup(plot_scattermapbox(lon, lat; style = style).layout, :mapbox, :style) == style
    t = only(plot_choroplethmapbox(fc, locations, values; featureidkey = "properties.id", marker_line_color = "white", marker_line_width = 0, marker_opacity = 0.75).data)
    @test (t[:type], t[:featureidkey], t[:marker][:opacity], t[:marker][:line][:width]) == ("choroplethmapbox", "properties.id", 0.75, 0)

    for call in (() -> plot_scattergeo([0.0], [1.0, 2.0]), () -> plot_choropleth(["USA"], [1.0, 2.0]),
            () -> plot_scattermapbox([0.0], [1.0, 2.0]), () -> plot_densitymapbox([0.0], [1.0, 2.0], [3.0]),
            () -> plot_choroplethmapbox(fc, ["USA"], [1.0, 2.0]), () -> plot_scattergeo(lon, lat; marker_size = -1),
            () -> plot_scattermapbox(lon, lat; marker_size = [1, -1]), () -> plot_densitymapbox(lon, lat, values; radius = [20, 0]),
            () -> plot_choroplethmapbox(fc, locations, values; marker_opacity = [0.5, 2]))
        @test _api_throws(call)
    end
    for option in (:zoom, :center_lon, :center_lat), bad in (true, NaN, Inf, "not-a-number")
        @test _api_throws(() -> plot_scattermapbox(lon, lat; NamedTuple{(option,)}((bad,))...))
        target = Plot()
        @test _api_atomic(target, () -> plot_densitymapbox!(target, lon, lat, values; NamedTuple{(option,)}((bad,))...))
    end

    # Mutators merge into the existing view and keep what they are not given.
    geo_target = Plot(GenericTrace[], Layout(geo = attr(projection = attr(rotation = attr(lon = 15)))))
    plot_choropleth!(geo_target, locations, values; scope = "north america")
    plot_scattergeo!(geo_target, lon, lat; scope = "world", projection = "orthographic")
    @test (_lookup(geo_target.layout, :geo, :scope), _lookup(geo_target.layout, :geo, :projection, :type)) == ("world", "orthographic")
    @test _lookup(geo_target.layout, :geo, :projection, :rotation, :lon) == 15
    kept = Plot(GenericTrace[], Layout(mapbox = attr(style = "carto-darkmatter", zoom = 7, center = attr(lon = 30, lat = 20))))
    plot_scattermapbox!(kept, lon, lat)
    plot_densitymapbox!(kept, lon, lat, values)
    @test (_lookup(kept.layout, :mapbox, :style), _lookup(kept.layout, :mapbox, :zoom), _lookup(kept.layout, :mapbox, :center, :lat)) == ("carto-darkmatter", 7, 20)
    plot_choroplethmapbox!(kept, fc, locations, values; center_lon = -60)
    @test (_lookup(kept.layout, :mapbox, :center, :lon), _lookup(kept.layout, :mapbox, :center, :lat)) == (-60, 20)

    # Cell-specific view updates on a SubplotFigure.
    sf = subplots(2, 2; sync = false, per_subplot_legends = false, specs = [Spec(kind = "geo") Spec(kind = "geo"); Spec(kind = "mapbox") Spec(kind = "mapbox")])
    domain = deepcopy(sf.layout.fields[:geo2][:domain])
    @test update_geos!(sf; row = 1, col = 2, bgcolor = "red", projection_type = "mercator") === sf
    @test (_lookup(sf.layout, :geo2, :bgcolor), _lookup(sf.layout, :geo2, :projection, :type)) == ("red", "mercator")
    @test !_api_has(sf.layout.fields[:geo], :bgcolor) && sf.layout.fields[:geo2][:domain] == domain
    @test update_mapboxes!(sf; row = 2, col = 2, zoom = 0, center_lon = 12) === sf
    @test _lookup(sf.layout, :mapbox2, :zoom) == 0 && !_api_has(sf.layout.fields[:mapbox], :zoom)
    @test _api_atomic(sf.plot, () -> update_geos!(sf; row = 2, col = 1, bgcolor = "x"))
    @test _api_atomic(sf.plot, () -> update_mapboxes!(sf; row = 2, col = 1, zoom = NaN))
end

@testset "annotate!" begin
    fig = plot_scatter(1:5, rand(5))
    annotate!(fig, 3, 0.5, "peak"; arrowhead = 2)
    annotate!(fig, 1, 0.1, "start"; showarrow = false)
    @test [a[:text] for a in _api_ann(fig)] == ["peak", "start"] && _api_ann(fig)[2][:showarrow] == false
    # Text goes through mathtext.
    annotate!(fig, 2, 2, L"\alpha^2")
    @test last(_api_ann(fig))[:text] == PlotlySupply._label(L"\alpha^2")
    # Font: fontsize/color win over a font passthrough.
    annotate!(fig, 1, 1, "t"; fontsize = 9, color = "blue", font = attr(size = 30, color = "red"), font_family = "Arial")
    @test (last(_api_ann(fig))[:font][:size], last(_api_ann(fig))[:font][:color], last(_api_ann(fig))[:font][:family]) == (9, "blue", "Arial")
    # Colours accept gray levels and Colors.jl values.
    annotate!(fig, 1, 1, "c"; color = "0.35", arrowcolor = :red, bgcolor = PlotlySupply.Colors.RGB(0, 0, 1))
    a = last(_api_ann(fig))
    @test (a[:font][:color], a[:arrowcolor], a[:bgcolor]) == ("#595959", "red", "#0000FF")

    # Coordinate systems: data (log converted), axes fractions, paper, mixed per coordinate.
    lg = plot_scatter(1:100, (1:100) .^ 2; yscale = "log", xscale = "log")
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
    # A leader line from the text at xytext.
    annotate!(lg, 10, 100, "tail"; xytext = (100, 10_000))
    @test (last(_api_ann(lg))[:axref], last(_api_ann(lg))[:ax], last(_api_ann(lg))[:ay]) == ("x", 2.0, 4.0)
    # Anchors, rotation (counter-clockwise), boxes.
    annotate!(fig, 2, 2, "a"; showarrow = false, anchor = :topleft)
    @test (last(_api_ann(fig))[:xanchor], last(_api_ann(fig))[:yanchor]) == ("left", "top")
    annotate!(fig, 1, 4, "r"; showarrow = false, rotation = 30)
    @test last(_api_ann(fig))[:textangle] == -30.0
    annotate!(fig, 5, 2.5, "box"; showarrow = false, background = "white", background_opacity = 0.5, edgecolor = "black")
    @test (last(_api_ann(fig))[:bgcolor], last(_api_ann(fig))[:bordercolor]) == ("rgba(255,255,255,0.5)", "black")
    # Category axes take the category value.
    cat = plot_scatter(["a", "b"], [1, 2])
    annotate!(cat, "b", 2, "category")
    @test only(_api_ann(cat))[:x] == "b"

    n = length(_api_ann(lg))
    for (call, needle) in (
        (() -> annotate!(lg, 0, 10, "zero"), "cannot be placed on logarithmic"),
        (() -> annotate!(lg, 1, 1, "x"; coords = :pixels), "`coords` must be :data, :axes, :paper or :figure"),
        (() -> annotate!(lg, 1, 1, "x"; xref = "x7"), "does not have"),
        (() -> annotate!(lg, 1, 1, "x"; arowhead = 2), "unknown keyword `arowhead`"),
        (() -> annotate!(lg, 1, 1, "x"; offset = (1, 1), ax = 3), "`offset` and `ax`"),
        (() -> annotate!(lg, 1, 1, "cost \$5"), "`text`"),
        (() -> annotate!(lg, 1, 1, "x"; row = 1, col = 1), "a single figure has one cell"),
        (() -> annotate!(lg, 1, 1, "x"; anchor = :left, xanchor = "left"), "`anchor` and `xanchor` set the same thing"),
        (() -> annotate!(lg, 1, 1, "x"; color = 0.5), "`color` must be a colour"),
        (() -> annotate!(lg, 1, 1, "x"; xytext = (1, 2), showarrow = false), "`xytext` places the text away"),
        (() -> annotate!(lg, 0.5, -0.1, "x"; coords = :figure), "`y` = -0.1 is outside the figure"),
    )
        @test _api_atomic(lg, call, needle)
    end
    @test length(_api_ann(lg)) == n
    @test _api_throws(() -> annotate!(plot_pie([1, 2]), 0.5, 0.5, "x"), "`coords = :data` needs Cartesian")

    # coords = :figure: a fraction of the whole canvas at every figure size.
    px(a, W, H, m) = (m.l + a[:x] * (W - m.l - m.r) + get(a, :xshift, 0), m.b + a[:y] * (H - m.t - m.b) + get(a, :yshift, 0))
    margins(f) = (l = _lookup(f.layout, :margin, :l), r = _lookup(f.layout, :margin, :r), t = _lookup(f.layout, :margin, :t), b = _lookup(f.layout, :margin, :b))
    ff = plot_scatter(1:3, 1:3; width = 600, height = 400)
    relayout!(ff; margin = attr(l = 60, r = 40, t = 50, b = 70))
    annotate!(ff, 0.25, 0.75, "inside"; coords = :figure, showarrow = false)
    inside = last(_api_ann(ff))
    for (W, H) in ((600, 400), (1000, 700))
        @test all(px(inside, W, H, margins(ff)) .≈ (0.25 * W, 0.75 * H))
    end
    @test margins(ff) == (l = 60, r = 40, t = 50, b = 70)
    # A bottom caption raises the bottom margin; earlier figure text stays put.
    annotate!(ff, 0.5, 0.0, "Caption line one<br>line two"; coords = :figure, showarrow = false)
    m = margins(ff)
    @test m.b > 70 && (m.l, m.r, m.t) == (60, 40, 50)
    @test all(px(last(_api_ann(ff)), 600, 400, m) .≈ (300, 0.0))
    @test all(px(_api_ann(ff)[1], 600, 400, m) .≈ (150, 300))

    # SubplotFigure: the active cell, or row/col; :axes on a pie cell uses the cell domain.
    sf = subplots(2, 1; sync = false)
    plot_scatter!(sf, 1:3, [1, 2, 3]; row = 2, col = 1)
    annotate!(sf, 2, 2, "active")
    @test (only(_api_ann(sf.fig))[:xref], only(_api_ann(sf.fig))[:yref]) == ("x2", "y2")
    @test _api_atomic(sf.fig, () -> annotate!(sf, 1, 1, "bad"; row = 3, col = 1), "`row` must be in 1:2")
    pies = subplots(1, 2; sync = false, specs = [Spec(kind = "domain") Spec(kind = "domain")])
    annotate!(pies, 0.5, 1.0, "right pie"; row = 1, col = 2, coords = :axes, showarrow = false)
    d = PlotlySupply._cell_target(pies; row = 1, col = 2).xdomain
    @test only(_api_ann(pies.fig))[:xref] == "paper" && only(_api_ann(pies.fig))[:x] ≈ (d[1] + d[2]) / 2
end

@testset "text fitted to a box" begin
    fig = plot_scatter([0.0, 10.0], [0.0, 5.0]; mode = "markers")
    xrange!(fig, (0, 10)); yrange!(fig, (0, 5))
    annotate!(fig, 5, 4, "box"; fit = (2, 0.5), fontsize = 30)
    a = last(_api_ann(fig))
    W, H = PlotlySupply._annotation_plot_px(fig, PlotlySupply._fin_collect_axes(fig))
    tw, th = PlotlySupply._text_extent(a[:text], a[:font][:size])
    # The largest font that fits, never above the requested size.
    @test a[:showarrow] == false && a[:font][:size] < 30
    @test tw + 4 <= 2 / 10 * W && th + 4 <= 0.5 / 5 * H
    annotate!(fig, 5, 1, "x"; fit = (4, 2))
    @test last(_api_ann(fig))[:font][:size] == 12.0
    annotate!(fig, 5, 2.5, "the quick brown fox jumps over the lazy dog"; fit = (4, 1), wrap = true)
    @test last(_api_ann(fig))[:text] == "the quick brown fox<br>jumps over the lazy dog"
    # The export copy is refitted for its size; the live figure is settled.
    sizes(f) = [x[:font][:size] for x in _api_ann(f) if startswith(string(get(x, :name, "")), "plotlysupply:fit:")]
    small = PlotlySupply._finalize_export_copy(fig, (width = 350, height = 250))
    @test sizes(small)[1] < sizes(fig)[1]
    @test PlotlySupply._finalize_figure!(fig) == false
    for (call, needle) in ((() -> annotate!(fig, 1, 1, "x"; fit = (1, 1), showarrow = true), "cannot draw an arrow"),
            (() -> annotate!(fig, 1, 1, "x"; fit = (0, 1)), "must be positive"), (() -> annotate!(fig, 1, 1, "x"; wrap = true), "`wrap = true`"))
        @test _api_atomic(fig, call, needle)
    end
end

@testset "figure captions and bottom legends share the margin" begin
    fig = plot_scatter(1:3, 1:3; width = 600, height = 400, legend = "a")
    plot_scatter!(fig, 1:3, 3:-1:1; legend = "b")
    annotate!(fig, 0.5, 0.0, "Source: simulation"; coords = :figure, showarrow = false, anchor = :bottom)
    set_legend!(fig; position = :outside_bottom, ncols = 2)
    legend = PlotlySupply._symbol_dict(fig.layout.fields[:legend])
    caption = only(_api_ann(fig))
    band = legend[:y] * 400
    # The legend moves above the caption; the margin holds both.
    @test legend[:yref] == "container" && band > 0
    @test _lookup(fig.layout, :margin, :b) >= band + PlotlySupply._legend_box_size(fig, "legend")[2]
    @test caption[:yshift] ≈ -_lookup(fig.layout, :margin, :b)
    plain = plot_scatter(1:3, 1:3; legend = "a")
    set_legend!(plain; position = :outside_bottom)
    @test plain.layout.fields[:legend][:y] == 0.0
end

@testset "headless export, json and grid helpers" begin
    f = plot_scatter(1:5, rand(5); title = "α中文")
    io = IOBuffer(); savefig(io, f; format = "json")
    @test occursin("scatter", String(take!(io)))
    io = IOBuffer(); savefig(io, f; format = "html")
    @test occursin("Plotly", String(take!(io)))
    @test savefig(f; format = "json") isa Vector{UInt8}
    mktempdir() do dir
        path = joinpath(dir, "fig.html")
        savefig(path, f; format = "html")
        @test occursin("<html", lowercase(read(path, String)))
        # An unsupported format is rejected before the destination is opened.
        existing = joinpath(dir, "existing.unsupported")
        write(existing, "sentinel")
        @test_throws r"savefig: unsupported export format \"unsupported\"\. Supported: png, jpeg \(or jpg\), tiff \(or tif\), svg, pdf, eps, html, json\.$" savefig(existing, f; format = "unsupported")
        @test read(existing, String) == "sentinel"
    end
    @test _api_throws(() -> savefig(IOBuffer(), f; format = "unsupported"))
    io = IOBuffer(); savefig(io, subplots(1, 1; sync = false); format = "json")
    @test !isempty(take!(io))

    # json writes non-finite numbers as null (a gap for plotly.js).
    p = plot_scatter(1:2, [3.0, NaN])
    @test occursin("[3.0,null]", json(p))
    @test json(p; nan = "NaN") == _API_PB.JSON.json(p; allownan = true)
    io = IOBuffer()
    @test json(io, Dict("answer" => 42)) === nothing && String(take!(io)) == "{\"answer\":42}"

    g = mgrid(1:3, 1:2)
    @test g[1] == [1 1; 2 2; 3 3] && g[2] == [1 2; 1 2; 1 2] && eltype(g[1]) == Int
    @test eltype(mgrid(1.0:3.0, 1.0:2.0)[1]) == Float64
    Y, X = meshgrid(1:2, 1:3)
    @test size(X) == (3, 2)
end

@testset "package invariants" begin
    # User arrays are neither copied nor changed.
    U = [11 12 13; 21 22 23]
    x = [10, 20]
    tr = only(plot_heatmap(x, [100, 200, 300], U).data)
    @test parent(tr.fields[:z]) === U && tr.fields[:x] === x
    @test U == [11 12 13; 21 22 23]
    loc = ["USA", "CAN"]
    @test only(plot_choropleth(loc, [1.0, 2.0]).data).fields[:locations] === loc
    ids = ["a", "b"]
    @test only(plot_sunburst(["a", "b"], ["", "a"]; ids = ids).data).fields[:ids] === ids
    y = [3.0, 1.0, 2.0]
    plot_scatter(1:3, y; mode = "markers", legend = "a")
    @test y == [3.0, 1.0, 2.0]
    # A settled figure is not changed by a second finalize or by savefig.
    fig = plot_scatter(1:3, [1.0, 2.0, 3.0]; title = "T", legend = "a", xlabel = "x")
    annotate!(fig, 0.5, 0.0, "caption"; coords = :figure, showarrow = false)
    PlotlySupply._finalize_figure!(fig)
    before = json(fig)
    @test PlotlySupply._finalize_figure!(fig) == false
    savefig(IOBuffer(), fig; format = "json")
    savefig(IOBuffer(), fig; format = "html")
    @test json(fig) == before
end

@testset "add_trace! checks row, col and secondary_y" begin
    for make in (() -> plot_scatter(1:3, 1:3), () -> make_subplots(rows = 1, cols = 2))
        fig = make()
        tr = scatter(x = 1:3, y = 3:-1:1)
        for kw in ((row = 0,), (col = 0,), (row = "a",), (row = 1.5,), (secondary_y = true,), (row = 5,))
            @test _api_atomic(fig, () -> add_trace!(fig, tr; kw...), "add_trace!:")
        end
        n = length(fig.data)
        add_trace!(fig, tr; row = 1, col = 1)
        @test length(fig.data) == n + 1
    end
end
