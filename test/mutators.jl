# Mutators (`plot_*!`), the PlotlyBase verbs (restyle!, relayout!, update!,
# extendtraces!, ...), shape verbs, and SyncPlot model/window bookkeeping on
# fake renderer backends (no Electron window is opened here).
using Test
using PlotlySupply

isdefined(@__MODULE__, :_PLOTLYSUPPLY_TESTUTILS) || include("testutils.jl")

const _MU_PB = PlotlySupply.PlotlyBase

function _mu_error(f)
    try
        f()
    catch err
        return err
    end
    return nothing
end
_mu_throws(f, needle::AbstractString = "") = (err = _mu_error(f); err isa ArgumentError && occursin(needle, err.msg))
# Layout entries as a Symbol-keyed Dict (shapes and images included).
_mu_fields(x) = Dict{Symbol, Any}(Symbol(k) => v for (k, v) in (x isa AbstractDict ? x : x.fields))
_mu_atomic(fig, f, needle::AbstractString = "") = (before = json(fig); _mu_throws(f, needle) && json(fig) == before)

# A SyncPlot whose renderer records the scripts it is sent. With
# `mimic_purge`, the scripts fail like plotly.js on a purged div until a
# script runs Plotly.newPlot or Plotly.react.
function _mu_syncplot(p::Plot; mimic_purge::Bool = false, register::Bool = false, result = "ok")
    scripts = String[]
    purged = Ref(false)
    run = function (window, script)
        text = String(script)
        push!(scripts, text)
        if mimic_purge
            if occursin("Plotly.purge(div)", text)
                purged[] = !occursin("Plotly.newPlot(", text)
            elseif occursin("Plotly.newPlot(", text) || occursin("Plotly.react(", text)
                purged[] = false
            elseif purged[] && any(c -> occursin(c, text), ("Plotly.relayout(", "Plotly.update(", "Plotly.redraw(", "Plotly.restyle("))
                error("plotly.js: the div is purged")
            end
        end
        return result
    end
    backend = (isopen = window -> true, close = window -> nothing, run = run)
    sp = SyncPlot(p, nothing, :mu_window, "mu-div", PlotlySupply._SyncPlotResources(nothing, backend))
    if register
        old, registered = PlotlySupply._register_displayed_syncplot!(p, sp)
        (old === nothing && registered) || error("could not register the fixture")
    end
    return sp, scripts
end

_mu_three() = Plot([scatter(x = [1, 2], y = [1, 2], name = "one", marker = attr(size = 2)),
    scatter(x = [3, 4], y = [3, 4], name = "two"), scatter(x = [5, 6], y = [5, 6], name = "three")], Layout(title = "old"))

@testset "2-D mutators append series and apply figure options" begin
    x = 1:10
    fig = plot_scatter(x, rand(10); title = "Scatter")
    y2 = rand(10)
    @test plot_scatter!(fig, x, y2; color = "red", legend = "added") === nothing
    @test (fig.data[2][:y], fig.data[2][:name], fig.data[2][:line][:color]) == (y2, "added", "red")
    @test _lookup(fig.layout, :title, :text) == "Scatter" && fig.layout[:showlegend] == true
    plot_scatter!(fig, [0:3, 1:4], [rand(4), rand(4)]; mode = ["markers", "lines"], dash = ["dash", "dot"], color = "purple",
        title = "new", xlabel = "x", ylabel = "y", xrange = [0, 4], yrange = [0, 1], width = 420, height = 320, grid = false, fontsize = 9)
    @test [t[:mode] for t in fig.data[3:4]] == ["markers", "lines"] && [t[:line][:dash] for t in fig.data[3:4]] == ["dash", "dot"]
    _test_cartesian_options(fig; title = "new", xlabel = "x", ylabel = "y", xrange = [0, 4], yrange = [0, 1],
        width = 420, height = 320, fontsize = 9, showgrid = false)
    plot_scatter!(fig, [rand(10), rand(10)])
    @test all(t -> t[:x] == 0:9, fig.data[5:6])
    @test length(fig.data) == 6

    s = plot_stem(x, rand(10); title = "Stem")
    plot_stem!(s, x, [rand(10), rand(10)]; color = ["red", "blue"], legend = ["a", "b"], showlegend = [true, false])
    heads, stems = _stem_parts(Plot(s.data[3:end]))
    @test [t[:marker][:color] for t in heads] == ["red", "blue"] && [t[:line][:color] for t in stems] == ["red", "blue"]
    @test _showlegends(heads) == [true, false]
    # The appended series look as the constructor draws them.
    for (sx, sy, c) in ((1:3, [2.0, 4.0, 3.0], "crimson"), ([[1, 2, 3], [4, 5, 6]], [[2.0, 4, 3], [1.0, 3, 5]], ["crimson", "navy"]))
        expected = plot_stem(sx, sy; color = c)
        target = Plot(scatter(x = [0], y = [0]))
        plot_stem!(target, sx, sy; color = c)
        colours(ts) = [(get(get(t.fields, :marker, Dict()), :color, nothing), get(get(t.fields, :line, Dict()), :color, nothing)) for t in ts]
        @test colours(target.data[2:end]) == colours(expected.data)
    end

    for (ctor, mut, colour_of) in ((plot_bar, plot_bar!, t -> t[:marker][:color]), (plot_box, plot_box!, t -> t[:marker][:color]),
            (plot_violin, plot_violin!, t -> t[:line][:color]))
        f = ctor(rand(5); title = "T")
        v = rand(5)
        @test mut(f, v; color = "red", legend = "n") === nothing
        @test (f.data[2][:y], f.data[2][:name], colour_of(f.data[2])) == (v, "n", "red")
        @test _lookup(f.layout, :title, :text) == "T"
    end
    @test (plot_violin!(plot_violin(rand(5)), fill("B", 5), rand(5); side = "negative"); true)
    hf = plot_histogram(randn(50))
    plot_histogram!(hf, randn(50); color = "red", legend = "h2", nbinsx = 20)
    @test (hf.data[2][:type], hf.data[2][:nbinsx], hf.data[2][:marker][:color]) == ("histogram", 20, "red")

    pf = plot_scatterpolar(0:30:330, rand(12); title = "P")
    plot_scatterpolar!(pf, [0:30:90, 15:30:105], [rand(4), rand(4)]; mode = ["lines", "markers"], trange = [0, 120], rrange = [0, 1], grid = false)
    @test _lookup(pf.layout, :polar, :sector) == [0, 120] && _lookup(pf.layout, :polar, :radialaxis, :range) == [0, 1]
    @test _lookup(pf.layout, :polar, :angularaxis, :showgrid) == false && !haskey(pf.layout.fields, :xaxis)
    # Without trange the polar plot stays a full circle.
    g = plot_scatterpolar([0, 90, 180], [1, 2, 3]); plot_scatterpolar!(g, [0, 90, 180], [3, 2, 1]; grid = false)
    @test !haskey(PlotlySupply._symbol_dict(g.layout.fields[:polar]), :sector)

    for (ctor, mut, type) in ((plot_heatmap, plot_heatmap!, "heatmap"), (plot_contour, plot_contour!, "contour"))
        U, U2 = rand(10, 20), rand(10, 20)
        f = ctor(1:10, 1:20, U; title = "T")
        @test mut(f, 1:10, 1:20, U2; title = "Added", zrange = [0, 1], equalar = true) === nothing
        _test_field_trace(f.data[2], type, 1:10, 1:20, U2)
        _test_field_trace(f.data[1], type, 1:10, 1:20, U)
        @test _lookup(f.layout, :title, :text) == "Added"       # an explicit title replaces the figure title
        @test (f.data[2][:zmin], f.data[2][:zmax]) == (0, 1) && _lookup(f.layout, :yaxis, :scaleanchor) == "x"
        mut(f, rand(3, 3); xlabel = "x2")
        @test _lookup(f.layout, :xaxis, :title, :text) == "x2" && _lookup(f.layout, :title, :text) == "Added"
        @test !haskey(f.data[3].fields, :colorscale)
        # Once the axes are logarithmic, implicit coordinates are 1-based.
        lf = ctor(1:10, 1:20, rand(10, 20); xscale = "log", yscale = "log")
        V = rand(10, 20)
        mut(lf, V)
        _test_field_trace(lf.data[2], type, 1:10, 1:20, V)
    end

    q = plot_quiver(1:10, 1:10, rand(10), rand(10); title = "Q")
    @test plot_quiver!(q, 1:10, 1:10, rand(10), rand(10); color = "red", xrange = [0, 6], grid = false) === nothing
    @test q.data[2][:line][:color] == "red" && [p0 for (p0, _) in _quiver_shafts(q.data[2])] == [(i, i) for i in 1:10]
    _test_cartesian_options(q; title = "Q", xrange = [0, 6], showgrid = false)
    @test _mu_atomic(q, () -> plot_quiver!(q, [1.0], [1.0], [1.0, 2.0], [1.0]))
    @test _mu_atomic(q, () -> plot_quiver!(q, [0.0], [0.0], [1.0], [0.0]; sizeref = -1))
    @test _mu_atomic(q, () -> plot_quiver!(q, [floatmax(Float64)], [0.0], [1.0], [0.0]; sizeref = floatmax(Float64)))
end

@testset "scale, marker and legend keywords on mutators" begin
    fig = plot_scatter(1:10, rand(10))
    plot_scatter!(fig, 1:10, rand(10); xscale = "log", yscale = "log", marker_size = 5, marker_symbol = "square", showlegend = false)
    _test_log_axes(fig; x = true, y = true)
    @test (_marker_sizes(fig.data[2:2]), _marker_symbols(fig.data[2:2]), _showlegends(fig.data[2:2])) == ([5], ["square"], [false])
    plot_scatter!(fig, [rand(10), rand(10)]; marker_size = [4, 8], showlegend = [true, false])
    @test _marker_sizes(fig.data[3:4]) == [4, 8] && _showlegends(fig.data[3:4]) == [true, false]
    _test_log_axes(fig; x = true, y = true)                    # later calls keep the log axes
    # A histogram appended to a log x axis is log-binned bars.
    h = plot_histogram(randn(100))
    plot_histogram!(h, exp.(randn(100)); xscale = "log")
    @test h.data[2][:type] == "bar" && sum(h.data[2][:y]) == 100
    for (ctor, mut) in ((plot_box, plot_box!), (plot_violin, plot_violin!), (plot_bar, plot_bar!))
        f = ctor(rand(5) .+ 0.1)
        mut(f, [rand(5), rand(5)]; showlegend = [true, false])
        @test _showlegends(f.data[2:3]) == [true, false]
    end
    for (mut, base) in ((plot_scatterpolar!, () -> plot_scatterpolar(0:10:350, rand(36))), (plot_scatter3d!, () -> plot_scatter3d(1:36, 1:36, rand(36))))
        f = base()
        args = mut === plot_scatterpolar! ? (0:10:350, [rand(36), rand(36)]) : ([1:36, 1:36], [1:36, 1:36], [rand(36), rand(36)])
        mut(f, args...; marker_size = [4, 8], marker_symbol = ["circle", "square"], showlegend = [true, false])
        @test _marker_sizes(f.data[2:3]) == [4, 8] && _marker_symbols(f.data[2:3]) == ["circle", "square"]
        @test _showlegends(f.data[2:3]) == [true, false]
    end
    # Vector style entries beyond the number of series are ignored, as in the constructor.
    style = (mode = ["markers", "lines", "lines+markers"], color = ["crimson", "navy", "green"], legend = ["first", "second", "surplus"])
    xs = UnitRange{Int}[1:3, 4:6]
    expected = plot_scatter(xs, xs; style...)
    target = Plot(scatter(x = [0], y = [0]))
    plot_scatter!(target, xs, xs; style...)
    @test [t[:name] for t in target.data[2:3]] == [t[:name] for t in expected.data] == ["first", "second"]
    @test [t[:mode] for t in target.data[2:3]] == [t[:mode] for t in expected.data]
    # Error bars only on the new trace.
    e = plot_scatter(1:3, [1, 2, 3]); plot_scatter!(e, 1:3, [3, 2, 1]; error_y = [0.1, 0.1, 0.1])
    @test haskey(e.data[2].fields, :error_y) && !haskey(e.data[1].fields, :error_y)
    # Nested distributions set their grouping mode unless the figure has one.
    for (mut, key, auto, existing) in ((plot_histogram!, :barmode, "overlay", "group"), (plot_box!, :boxmode, "group", "overlay"), (plot_violin!, :violinmode, "group", "overlay"))
        p = plot_scatter(1:3, 1:3)
        mut(p, UnitRange{Int}[1:3, 4:6])
        @test p.layout.fields[key] == auto
        p = plot_scatter(1:3, 1:3)
        p.layout.fields[key] = existing
        mut(p, UnitRange{Int}[1:3, 4:6])
        @test p.layout.fields[key] == existing
    end
    b = plot_histogram(UnitRange{Int}[1:3, 4:6])
    plot_bar!(b, UnitRange{Int}[1:3, 4:6]; barmode = "stack")
    @test b.layout.fields[:barmode] == "stack"
    n = length(b.data)
    plot_bar!(b, UnitRange{Int}[]; barmode = "group")
    @test length(b.data) == n && b.layout.fields[:barmode] == "group"
    # Mismatched x/y series counts are refused before any change.
    for mut in (plot_scatter!, plot_stem!, plot_bar!, plot_box!, plot_violin!, plot_scatterpolar!, plot_area!)
        p = plot_scatter(1:3, 1:3)
        @test _mu_atomic(p, () -> mut(p, xs[1:1], xs))
    end
end

@testset "3-D mutators" begin
    X = [i for i in 1:10, j in 1:20]
    Y = [j for i in 1:10, j in 1:20]
    Z, Z2, C = rand(10, 20), rand(10, 20), rand(10, 20)
    s = plot_surface(X, Y, Z; title = "S")
    @test plot_surface!(s, X, Y, Z2; zlabel = "Added", color = C) === nothing
    @test s.data[2][:z] == Z2 && s.data[2][:surfacecolor] == C && s.data[1][:z] == Z
    _test_scene_options(s; zlabel = "Added")
    plot_surface!(s, rand(5, 5))
    @test s.data[3][:x] == 0:4
    # shared_coloraxis binds every surface to one colour axis.
    sh = plot_surface(rand(3, 3))
    plot_surface!(sh, rand(3, 3); color = rand(3, 3), shared_coloraxis = true, colorscale = "")
    plot_surface!(sh, rand(3, 3); color = rand(3, 3), shared_coloraxis = true, colorscale = "Viridis")
    @test all(t -> t[:coloraxis] == "coloraxis", sh.data)
    @test _lookup(sh.layout, :coloraxis, :colorscale) == PlotlySupply._resolve_colorscale("Viridis"; who = "t").scale

    s3 = plot_scatter3d(1:4, 1:4, rand(4))
    plot_scatter3d!(s3, [1:4, 1:4], [1:4, 1:4], [rand(4), rand(4)]; mode = ["markers", "lines"], color = "orange", legend = "traj",
        aspectmode = "cube", perspective = false, zrange = [0, 1], grid = false, showaxis = false, title = "s3")
    @test [t[:mode] for t in s3.data[2:3]] == ["markers", "lines"] && all(t -> t[:name] == "traj", s3.data[2:3])
    _test_scene_options(s3; zrange = [0, 1], aspectmode = "cube", showgrid = false, visible = false)
    @test _lookup(s3.layout, :scene, :camera, :projection, :type) == "orthographic"
    plot_scatter3d!(s3, 1:3, 1:3, [[7.0, 8, 9]])
    @test length(s3.data) == 4

    q3 = plot_quiver3d(1:4, 1:4, 1:4, rand(4), rand(4), rand(4))
    u = rand(4)
    plot_quiver3d!(q3, 1:4, 1:4, 1:4, u, rand(4), rand(4); color = "magenta", xrange = [0, 5])
    @test q3.data[2][:u] == u && q3.data[2][:colorscale] == [[0, "magenta"], [1, "magenta"]]
    _test_scene_options(q3; xrange = [0, 5])
    # A 3-D mutator refuses a Cartesian figure.
    p = plot_scatter(1:3, 1:3)
    @test _mu_atomic(p, () -> plot_scatter3d!(p, 1:3, 1:3, 1:3))
end

@testset "extended mutators: options, preserved settings, validation" begin
    # Cartesian extended mutators apply axis options; grid persists until changed.
    fin = (1:3, [1.0, 2.0, 3.0], [2.0, 3.0, 4.0], [0.0, 1.0, 2.0], [1.5, 2.5, 3.5])
    for (mut, args) in ((plot_area!, (1:3, [2.0, 1.0, 3.0])), (plot_candlestick!, fin), (plot_ohlc!, fin),
            (plot_histogram2d!, ([1.0, 2.0, 3.0], [3.0, 2.0, 1.0])), (plot_waterfall!, (["a", "b"], [1.0, -0.5])), (plot_funnel!, ([3.0, 2.0], ["a", "b"])))
        f = plot_scatter(1:3, 1:3)
        @test mut(f, args...; xlabel = "X", grid = false) === nothing
        @test _lookup(f.layout, :xaxis, :title, :text) == "X"
        @test _lookup(f.layout, :xaxis, :showgrid) === false && _lookup(f.layout, :yaxis, :showgrid) === false
        mut(f, args...)
        @test _lookup(f.layout, :xaxis, :showgrid) === false
        mut(f, args...; grid = true)
        @test _lookup(f.layout, :yaxis, :showgrid) === true
    end
    c = plot_scatter(1:3, [1, 2, 3])
    plot_candlestick!(c, fin...; ylabel = "price", xrange = (0, 4))
    @test _lookup(c.layout, :yaxis, :title, :text) == "price" && _lookup(c.layout, :xaxis, :range) == [0, 4]
    @test _mu_atomic(c, () -> plot_candlestick!(c, fin...; secondary_y = true), "secondary y axis")
    # Tick keywords are checked before the trace is added.
    fu = plot_funnel([3.0, 2.0, 1.0], ["a", "b", "c"])
    plot_funnel!(fu, [1.0], ["d"]; yticks = ["a", "d"])
    @test _lookup(fu.layout, :yaxis, :tickvals) == ["a", "d"]
    @test _mu_atomic(fu, () -> plot_funnel!(fu, [1.0], ["e"]; xticklabels = ["x"]), "plot_funnel!: `xticklabels` needs `yticks`") ||
          _mu_atomic(fu, () -> plot_funnel!(fu, [1.0], ["e"]; xticklabels = ["x"]), "`xticklabels` needs `xticks`")

    # A SubplotFigure cell's log value axis blocks waterfall/funnel there only.
    sf = subplots(1, 2; sync = false)
    plot_scatter!(sf, [1, 10], [1, 10]; row = 1, col = 1, xscale = "log", yscale = "log")
    @test _mu_atomic(sf.fig, () -> plot_waterfall!(sf, ["a"], [1]; row = 1, col = 1), "logarithmic")
    @test plot_waterfall!(sf, ["a"], [1]; row = 1, col = 2) === sf
    # An explicit linear scale wins over a log cell.
    lc = subplots(1, 1; sync = false)
    plot_scatter!(lc, 1:3, [1, 10, 100]; yscale = "log")
    @test plot_ohlc!(lc, 1:2, [1, 2], [2, 3], [0, 1], [1, 2]; yscale = "linear") === lc
    @test _lookup(lc.fig.layout, :yaxis, :type) == "linear"

    # Ternary: new corner titles keep the axes' other settings.
    t = plot_ternary([0.2, 0.3], [0.3, 0.4], [0.5, 0.3]; alabel = "old-a")
    t.layout.fields[:ternary][:aaxis][:tickfont] = attr(color = "blue")
    plot_ternary!(t, [0.4, 0.1], [0.2, 0.6], [0.4, 0.3]; alabel = "new-a", blabel = "B")
    @test (_lookup(t.layout, :ternary, :aaxis, :title, :text), _lookup(t.layout, :ternary, :baxis, :title, :text)) == ("new-a", "B")
    @test _lookup(t.layout, :ternary, :aaxis, :tickfont, :color) == "blue"
    @test _mu_atomic(t, () -> plot_ternary!(t, [1], [1], [1]; alabel = "\$x"), "`alabel`")

    # 3-D extended mutators apply scene options and keep the axis styling.
    x, y, z, v = [0.0, 1.0, 0.0, 0.0], [0.0, 0.0, 1.0, 0.0], [0.0, 0.0, 0.0, 1.0], [0.0, 1.0, 2.0, 3.0]
    for call in ((f; kw...) -> plot_mesh3d!(f, x, y, z; i = [0], j = [1], k = [2], kw...), (f; kw...) -> plot_isosurface!(f, x, y, z, v; kw...),
            (f; kw...) -> plot_volume!(f, x, y, z, v; kw...), (f; kw...) -> plot_streamtube!(f, x, y, z, v, v, v; kw...))
        f = plot_scatter3d(x, y, z)
        f.layout.fields[:scene][:xaxis] = attr(title = attr(text = "old", font = attr(color = "red")), tickfont = attr(color = "blue"))
        @test call(f; xlabel = "new-x", aspectmode = "cube", title = "T", xrange = [0.0, 5.0]) === nothing
        @test length(f.data) == 2
        @test _lookup(f.layout, :scene, :xaxis, :title, :text) == "new-x"
        @test _lookup(f.layout, :scene, :xaxis, :title, :font, :color) == "red"
        @test _lookup(f.layout, :scene, :xaxis, :tickfont, :color) == "blue"
        @test _lookup(f.layout, :scene, :aspectmode) == "cube" && _lookup(f.layout, :scene, :xaxis, :range) == [0.0, 5.0]
    end
    mesh = plot_mesh3d(x, y, z; i = [0], j = [1], k = [2])
    for kw in ((i = [0],), (i = 0, j = 0, k = 0), (i = reshape([0], 1, 1), j = reshape([0], 1, 1), k = reshape([0], 1, 1)))
        @test _mu_atomic(mesh, () -> plot_mesh3d!(mesh, x, y, z; kw...))
    end
    img = plot_image(reshape(collect(0:11), 2, 2, 3))
    @test _mu_atomic(img, () -> plot_image!(img, zeros(UInt8, 2, 2, 2)))

    # Extended mutators: validation before writing; title and font options apply.
    for (mut, args, bad) in ((plot_pie!, ([3, 4],), ([1, -2],)), (plot_sunburst!, (["b"], [""]), (["a", "a"], ["", ""])),
            (plot_sankey!, ([0], [1], [1]), ([0], [1], [NaN])), (plot_indicator!, (2,), (NaN,)))
        target = Plot()
        @test _mu_atomic(target, () -> mut(target, bad...))
        @test mut(target, args...; title = "Flows", fontsize = 11) === nothing
        @test _lookup(target.layout, :title, :text) == "Flows" && _lookup(target.layout, :font, :size) == 11
    end
    for invalid! in (p -> plot_choropleth!(p, ["USA"], [1.0, 2.0]), p -> plot_scattergeo!(p, [0.0], [1.0, 2.0]),
            p -> plot_scattermapbox!(p, [0.0], [1.0, 2.0]))
        p = Plot()
        @test _mu_atomic(p, () -> invalid!(p))
    end
    # A user template survives every mutator.
    for (mk, add!) in ((() -> plot_scatter(1:5, rand(5)), g -> plot_scatter!(g, 1:5, rand(5))), (() -> plot_heatmap(rand(3, 3)), g -> plot_heatmap!(g, rand(3, 3))),
            (() -> plot_pie([1, 2]), g -> plot_pie!(g, [3, 4])), (() -> plot_waterfall(["a"], [1]), g -> plot_waterfall!(g, ["b"], [2])),
            (() -> plot_choropleth(["USA"], [1.0]), g -> plot_choropleth!(g, ["CAN"], [2.0])))
        g = mk(); set_template!(g, "plotly_dark"); add!(g)
        @test g.layout.fields[:template] == PlotlySupply._resolve_template(:plotly_dark)
    end
    # Pie-like mutators add the legend styling.
    # (A pie joins a domain figure only: a Cartesian Plot refuses it.)
    pf = Plot(GenericTrace("pie"; values = [1, 2, 3]))
    plot_pie!(pf, [3, 2, 1]; labels = ["a", "b", "c"])
    @test pf.layout.fields[:showlegend] === true && haskey(pf.layout.fields, :legend)
end

# Sample arguments for every exported constructor/mutator pair, with the
# subplot kind a SubplotFigure cell needs for them.
function _mu_samples()
    U = [1.0 2.0 3.0; 4.0 5.0 6.0]
    g = [0.0, 1.0]
    X3, Y3, Z3 = [x for x in g, y in g, z in g], [y for x in g, y in g, z in g], [z for x in g, y in g, z in g]
    V3 = X3 .+ Y3 .+ Z3
    geojson = Dict("type" => "FeatureCollection", "features" => [Dict("type" => "Feature", "id" => "A", "properties" => Dict(),
        "geometry" => Dict("type" => "Polygon", "coordinates" => [[[0, 0], [1, 0], [1, 1], [0, 0]]]))])
    tri = ([0.0, 1.0, 0.0], [0.0, 0.0, 1.0], [1 2 3])
    fin = ([1, 2], [1.0, 2.0], [2.0, 3.0], [0.5, 1.5], [1.5, 2.5])
    return Dict{Symbol, Tuple{Tuple, NamedTuple, String}}(
        :plot_area => (([1, 2, 3], [1.0, 2.0, 3.0]), (;), "xy"),
        :plot_band => (([1, 2, 3], [0.0, 0.0, 0.0], [1.0, 2.0, 3.0]), (;), "xy"),
        :plot_bar => (([1, 2, 3], [1.0, 2.0, 3.0]), (;), "xy"),
        :plot_box => (([1.0, 2.0, 3.0],), (;), "xy"),
        :plot_candlestick => (fin, (;), "xy"),
        :plot_choropleth => ((["FRA", "DEU"], [1.0, 2.0]), (;), "geo"),
        :plot_choroplethmap => ((geojson, ["A"], [1.0]), (;), "map"),
        :plot_choroplethmapbox => ((geojson, ["A"], [1.0]), (;), "mapbox"),
        :plot_complex => (([1.0 + 1im, 2.0 - 1im],), (;), "xy"),
        :plot_contour => ((U,), (;), "xy"),
        :plot_densitymap => (([0.0, 1.0], [1.0, 2.0]), (;), "map"),
        :plot_densitymapbox => (([0.0, 1.0], [1.0, 2.0], [1.0, 2.0]), (;), "mapbox"),
        :plot_ecdf => (([1.0, 2.0, 3.0],), (;), "xy"),
        :plot_funnel => (([3.0, 2.0, 1.0], ["a", "b", "c"]), (;), "xy"),
        :plot_funnelarea => (([3.0, 2.0, 1.0],), (;), "domain"),
        :plot_heatmap => ((U,), (;), "xy"),
        :plot_histogram => (([1.0, 2.0, 2.0, 3.0],), (;), "xy"),
        :plot_histogram2d => (([1.0, 2.0, 3.0], [1.0, 2.0, 3.0]), (;), "xy"),
        :plot_hlines => (([1.0, 2.0], 0.0, 1.0), (;), "xy"),
        :plot_image => ((fill(UInt8(128), 2, 3, 3),), (;), "xy"),
        :plot_indicator => ((42,), (;), "domain"),
        :plot_isosurface => ((X3, Y3, Z3, V3), (;), "scene"),
        :plot_kde => (([1.0, 2.0, 2.5, 3.0],), (;), "xy"),
        :plot_matrix => (([1.0 2.0; 3.0 4.0],), (;), "xy"),
        :plot_mesh3d => ((g[[1, 2, 1, 1]], g[[1, 1, 2, 1]], g[[1, 1, 1, 2]]), (; i = [0, 0, 0, 1], j = [1, 2, 3, 2], k = [2, 3, 1, 3]), "scene"),
        :plot_ohlc => (fin, (;), "xy"),
        :plot_parcoords => ((["a" => [1.0, 2.0], "b" => [3.0, 4.0]],), (;), "domain"),
        :plot_pcolormesh => (([0.0, 1.0, 2.0], [0.0, 1.0], [1.0; 2.0;;]), (;), "xy"),
        :plot_pie => (([1.0, 2.0],), (;), "domain"),
        :plot_polygons => (([[0.0, 1.0, 1.0]], [[0.0, 0.0, 1.0]]), (;), "xy"),
        :plot_polygons3d => (([[0.0 0.0 0.0; 1.0 0.0 0.0; 0.0 1.0 0.0]],), (;), "scene"),
        :plot_quiver => (([0.0, 1.0], [0.0, 1.0], [1.0, 1.0], [0.0, 1.0]), (;), "xy"),
        :plot_quiver3d => (([0.0], [0.0], [0.0], [1.0], [0.0], [0.0]), (;), "scene"),
        :plot_sankey => (([0], [1], [1.0]), (;), "domain"),
        :plot_scatter => (([1, 2, 3], [1.0, 2.0, 3.0]), (;), "xy"),
        :plot_scatter3d => (([1.0, 2.0], [1.0, 2.0], [1.0, 2.0]), (;), "scene"),
        :plot_scattergeo => (([0.0, 1.0], [1.0, 2.0]), (;), "geo"),
        :plot_scattermap => (([0.0, 1.0], [1.0, 2.0]), (;), "map"),
        :plot_scattermapbox => (([0.0, 1.0], [1.0, 2.0]), (;), "mapbox"),
        :plot_scatterpolar => (([0.0, 90.0], [1.0, 2.0]), (;), "polar"),
        :plot_segments => (([0.0], [0.0], [1.0], [1.0]), (;), "xy"),
        :plot_segments3d => (([0.0], [0.0], [0.0], [1.0], [1.0], [1.0]), (;), "scene"),
        :plot_stem => (([1.0, 2.0, 3.0],), (;), "xy"),
        :plot_streamlines => (([0.0, 1.0, 2.0], [0.0, 1.0, 2.0], ones(3, 3), ones(3, 3)), (;), "xy"),
        :plot_streamtube => ((vec(X3), vec(Y3), vec(Z3), ones(8), zeros(8), zeros(8)), (;), "scene"),
        :plot_sunburst => ((["root", "a"], ["", "root"]), (;), "domain"),
        :plot_surface => ((U,), (;), "scene"),
        :plot_ternary => (([0.2, 0.3], [0.3, 0.3], [0.5, 0.4]), (;), "ternary"),
        :plot_treemap => ((["root", "a"], ["", "root"]), (;), "domain"),
        :plot_tricontour => ((tri..., [1.0, 2.0, 3.0]), (;), "xy"),
        :plot_tripcolor => ((tri..., [1.0, 2.0, 3.0]), (;), "xy"),
        :plot_triplot => (tri, (;), "xy"),
        :plot_violin => (([1.0, 2.0, 3.0],), (;), "xy"),
        :plot_vlines => (([1.0, 2.0], 0.0, 1.0), (;), "xy"),
        :plot_volume => ((X3, Y3, Z3, V3), (;), "scene"),
        :plot_waterfall => ((["a", "b"], [1.0, -0.5]), (;), "xy"),
        :plot_wireframe => (([0.0, 1.0], [0.0, 1.0], [1.0 2.0; 3.0 4.0]), (;), "scene"),
    )
end

function _mu_pairs()
    found = Tuple{Symbol, Symbol}[]
    for name in names(PlotlySupply)
        text = string(name)
        (startswith(text, "plot_") && !endswith(text, "!")) || continue
        bang = Symbol(text, "!")
        isdefined(PlotlySupply, bang) && push!(found, (name, bang))
    end
    return sort!(found)
end

@testset "every plot_* pair: same keywords, unknown keywords and `show` rejected before any change" begin
    guard = (:row, :col, :secondary_y, :inset, :show)
    slurp(k) = endswith(string(k), "...")
    own(f) = [m for m in methods(f) if m.module === PlotlySupply]
    first_arg(m) = (ps = Base.unwrap_unionall(m.sig).parameters; length(ps) >= 2 ? ps[2] : Union{})
    kws(ms) = Set{Symbol}(k for m in ms for k in Base.kwarg_decl(m) if !slurp(k))
    samples = _mu_samples()
    unknown = (not_a_keyword_xyz = 1,)
    rejects(err, who, key) = err isa ArgumentError && startswith(err.msg, "$who: ") && occursin(string(key), err.msg)
    pairs = _mu_pairs()
    @test length(pairs) >= 50
    for (ctor_name, mut_name) in pairs
        @testset "$mut_name" begin
            ctor, mut = getfield(PlotlySupply, ctor_name), getfield(PlotlySupply, mut_name)
            # The mutator takes the constructor's keywords (`show` excepted) plus the cell selectors.
            figure_methods = [m for m in own(mut) if Plot <: first_arg(m)]
            @test setdiff(kws(own(ctor)), (:show,)) == setdiff(kws(figure_methods), guard)
            @test any(m -> first_arg(m) === SubplotFigure, own(mut))
            @test haskey(samples, ctor_name)
            haskey(samples, ctor_name) || continue
            args, kw, kind = samples[ctor_name]
            err = _mu_error(() -> ctor(args...; kw..., unknown...))
            @test (err isa MethodError && occursin("not_a_keyword_xyz", sprint(showerror, err))) || rejects(err, ctor_name, :not_a_keyword_xyz)
            fig = ctor(args...; kw...)
            before = json(fig)
            @test rejects(_mu_error(() -> mut(fig, args...; kw..., unknown...)), mut_name, :not_a_keyword_xyz)
            @test rejects(_mu_error(() -> mut(fig, args...; kw..., show = true)), mut_name, :show)
            @test rejects(_mu_error(() -> mut(fig, args...; kw..., row = 1, col = 1)), mut_name, "row")
            @test json(fig) == before
            sf = kind == "xy" ? subplots(1, 2; sync = false) : subplots(1, 2; sync = false, specs = [Spec(kind = kind) Spec(kind = kind)])
            before = json(sf.plot)
            @test rejects(_mu_error(() -> mut(sf, args...; kw..., row = 1, col = 2, show = true)), mut_name, :show)
            @test json(sf.plot) == before
            @test mut(sf, args...; kw..., row = 1, col = 2) === sf
            @test json(sf.plot) != before
            # A cell of the wrong kind is refused.
            wrong = subplots(1, 1; sync = false, specs = reshape([Spec(kind = kind == "xy" ? "domain" : "xy")], 1, 1))
            @test _mu_atomic(wrong.fig, () -> mut(wrong, args...; kw...))
        end
    end
    # Subplot titles take mathtext like other labels.
    mixed = "Field \$E_z\$ (V/m)"
    sf = subplots(1, 2; sync = false, subplot_titles = [mixed, "plain"])
    @test [a[:text] for a in sf.plot.layout.fields[:annotations]] == [plot_scatter(1:2, 1:2; title = mixed).layout.fields[:title][:text], "plain"]
end

@testset "restyle!, relayout!, update!: values, order, removal" begin
    p = _mu_three()
    names_in = Dict{Symbol,Any}(:name => ["a", "b"])
    restyle!(p, [1, 2, 3], names_in)
    # Vector values cycle over the traces; the caller's Dict is not changed.
    @test [t[:name] for t in p.data] == ["a", "b", "a"] && names_in == Dict{Symbol,Any}(:name => ["a", "b"])
    restyle!(p, 1; x = [10, 20])
    @test p.data[1][:x] == 10
    update!(p, [1, 2], Dict(:opacity => [0.2, 0.4]); layout = Layout(title = "new"), marker_symbol = ["circle", "square"])
    @test p.layout[:title] == "new" && [t[:opacity] for t in p.data[1:2]] == [0.2, 0.4]
    @test [t[:marker][:symbol] for t in p.data[1:2]] == ["circle", "square"]
    # Keyword arguments apply in PlotlyBase's order.
    q = Plot([scatter(y = [1, 2], marker = attr(size = 1))])
    restyle!(q, 1; marker = attr(size = 10), marker_size = 5)
    @test q.data[1][:marker][:size] == 5
    r = Plot([scatter(y = [1, 2])], Layout(xaxis = attr(range = [0, 1])))
    relayout!(r; xaxis_title_text = "A", xaxis = attr(title = attr(text = "B")))
    @test r.layout[:xaxis][:title][:text] == "B"
    # Nested title setters work on string and attribute titles.
    for fig in (plot_scatter(1:3, [4, 5, 6]; title = "T"), Plot(scatter(y = [1]), Layout(title = "T")))
        relayout!(fig; title_x = 0.5, title_font_size = 20)
        @test (fig.layout.fields[:title][:text], fig.layout.fields[:title][:x], fig.layout.fields[:title][:font][:size]) == ("T", 0.5, 20)
    end
    t = Plot(scatter(y = [1, 2]), Layout(title = "T"))
    relayout!(t; title = "plain")
    @test t.layout.fields[:title] == "plain"
    # nothing removes what it addresses.
    n = Plot([scatter(y = [1, 2], marker = attr(color = "red", size = 4))])
    restyle!(n, 1; marker_color = nothing)
    @test n.data[1][:marker] == Dict{Any,Any}(:size => 4)
    update!(n, 1; name = "n", layout = Layout(title = nothing))
    @test !haskey(n.layout.fields, :title) && n.data[1][:name] == "n"
    relayout!(n; yaxis = attr(range = [1, 2])); relayout!(n; yaxis_range = nothing)
    @test !haskey(n.layout[:yaxis], :range)
    # ... but nothing inside arbitrary-JSON attributes is data.
    m = Plot([scatter(y = [1])], Layout(meta = Dict(:a => nothing)))
    relayout!(m; meta = Dict(:b => nothing, :c => 1))
    @test m.layout.fields[:meta] == Dict{Any,Any}(:a => nothing, :b => nothing, :c => 1)
    relayout!(m; meta = Dict("d" => Dict("value" => 2), "e" => nothing))
    @test m.layout.fields[:meta] == Dict(:a => nothing, :b => nothing, :c => 1, :d => Dict(:value => 2), :e => nothing)
    @test _mu_atomic(m, () -> relayout!(m; meta = Dict(1 => 2)), "relayout!:")
    # Dotted Symbol keys are property paths.
    d = Plot([scatter(y = [1, 2], marker = attr(color = "green"))], Layout(title = "T"))
    restyle!(d, 1, Dict(Symbol("marker.color") => "red"))
    relayout!(d, Dict(Symbol("xaxis.title.text") => "XT"))
    update!(d, 1, Dict(Symbol("line.width") => 3))
    @test (d.data[1][:marker][:color], d.layout[:xaxis][:title][:text], d.data[1][:line][:width]) == ("red", "XT", 3)
    @test !haskey(d.data[1].fields, Symbol("marker.color"))
    for call in (() -> relayout!(d, Dict(Symbol("annotations[0].text") => "x")), () -> relayout!(d, Dict(Symbol("xaxis..range") => [0, 1])),
            () -> restyle!(d, 1, Dict(Symbol("marker.") => 1)))
        @test _mu_atomic(d, call)
    end

    # Invalid calls change nothing.
    for (call, E) in ((p -> restyle!(p, [1, 4], Dict(:name => ["x"])), ArgumentError),
            (p -> update!(p, [1, 4], Dict(:name => ["x"]); layout = Layout(title = "new")), ArgumentError),
            (p -> movetraces!(p, [1, 9], [3, 1]), ArgumentError), (p -> movetraces!(p, [1, 2], [3]), ArgumentError),
            (p -> movetraces!(p, 9), ArgumentError), (p -> restyle!(p; y = Float64[]), ArgumentError),
            (p -> update!(p; y = Float64[]), ArgumentError), (p -> restyle!(p, 1; y = Float64[]), ArgumentError),
            (p -> update!(p, 1, "abc"), ArgumentError), (p -> restyle!(p, 1, Dict(2.5 => 1)), ArgumentError),
            (p -> relayout!(p, Dict(1 => 2)), ArgumentError))
        p = _mu_three()
        before = json(p)
        @test_throws E call(p)
        @test json(p) == before
    end
    @test startswith(sprint(showerror, _mu_error(() -> restyle!(_mu_three(); y = Float64[]))), "ArgumentError: restyle!:")
    e = _mu_three()
    @test restyle!(e, Int[]; y = Float64[]) === e
    restyle!(e; y = (Float64[],))
    @test all(t -> isempty(t[:y]), e.data)
    # An axis given as a typed Dict takes the attributes the finalizer writes
    # (the range of an equal-aspect field): the write raised a MethodError
    # (cannot convert a Vector to Bool), and every later finalize, export and
    # live-window call of the figure threw.
    x = collect(range(-2, 2; length = 21))
    h = plot_heatmap(x, x, [exp(-(a^2 + b^2)) for a in x, b in x]; equalar = true)
    relayout!(h, Dict(:xaxis => Dict(:showgrid => true)))
    @test _mu_error(() -> PlotlySupply._finalize_figure!(h)) === nothing
    @test h.layout[:xaxis][:showgrid] === true && h.layout[:xaxis][:range] == [-2.1, 2.1]
    @test PlotlySupply._finalize_figure!(h) === false
    @test _mu_error(() -> savefig(h; format = :json)) === nothing
    # String keys too (a Symbol-keyed write into them failed the same way),
    # taken as the attributes they name, with no second "showgrid" beside them.
    for given in (Dict(:xaxis => Dict("showgrid" => true)), Dict("xaxis" => Dict("showgrid" => true)),
            Dict(:xaxis => Dict{String, Any}("showgrid" => true, "title" => "x (m)")))
        s = plot_heatmap(x, x, [exp(-(a^2 + b^2)) for a in x, b in x]; equalar = true)
        relayout!(s, given)
        @test _mu_error(() -> PlotlySupply._finalize_figure!(s)) === nothing
        axis = s.layout.fields[:xaxis]
        @test axis[:showgrid] === true && axis[:range] == [-2.1, 2.1] && !haskey(axis, "showgrid")
        @test PlotlySupply._finalize_figure!(s) === false && _mu_error(() -> plot_scatter!(s, [0.0], [0.0])) === nothing
    end
    t = plot_scatter(1:10, collect(1.0:10.0))
    relayout!(t, Dict(:xaxis => Dict("title" => join(fill("long", 40), " "))))
    @test _mu_error(() -> PlotlySupply._finalize_figure!(t)) === nothing
    # A mapping that holds the value as it converts it keeps its types (an
    # Int margin mapping stores a raise of 90.0 px as 90, as in 2.0.1).
    margin = Dict{Symbol, Int}(:t => 60)
    fields = Dict{Symbol, Any}(:margin => margin)
    PlotlySupply._set_plotly_property_path!(fields, [:margin, :t], 90.0)
    @test fields[:margin] === margin && margin[:t] === 90
    # ... but a Bool is no number to it, nor a number a Bool (the autorange
    # an equal-aspect field writes was stored as 0 in an Int mapping).
    u = plot_heatmap(x, x, [exp(-(a^2 + b^2)) for a in x, b in x]; equalar = true)
    relayout!(u, Dict(:xaxis => Dict(:nticks => 6)))
    PlotlySupply._finalize_figure!(u)
    @test u.layout[:xaxis][:autorange] === false && u.layout[:xaxis][:nticks] == 6
    flags = Dict{Symbol, Bool}(:showgrid => true)
    fields = Dict{Symbol, Any}(:xaxis => flags)
    PlotlySupply._set_plotly_property_path!(fields, [:xaxis, :nticks], 1)
    @test fields[:xaxis][:nticks] === 1 && fields[:xaxis][:showgrid] === true
    # A mapping whose values are mappings converted a new one it was given
    # into a copy, and the write went into the original, which nothing held
    # (the bar-label room of an axis given as nested Dicts was lost, and the
    # top label clipped).
    fields = Dict{Symbol, Any}(:m => Dict(:title => Dict(:text => "x")))
    PlotlySupply._set_plotly_property_path!(fields, [:m, :tickfont, :size], 10)
    @test fields[:m][:tickfont][:size] == 10 && fields[:m][:title][:text] == "x"
    bars = plot_bar(["a", "b"], [100.0, 80.0]; text = ["100", "80"], textposition = "outside")
    relayout!(bars, Dict(:yaxis => Dict(:title => Dict(:text => "count"))))
    PlotlySupply._finalize_figure!(bars)
    @test only(bars.layout[:yaxis][:autorangeoptions][:include]) > 100 && bars.layout[:yaxis][:title][:text] == "count"
    @test PlotlySupply._finalize_figure!(bars) === false
    # The finalizer reads and writes attributes under Symbol keys: a String
    # key of the caller's is read as its Symbol (the "range" given was
    # ignored and the fit's range written; a Dict{Any,Any} then held both,
    # and the JSON two "range" keys).
    for given in (Dict("range" => [0, 1]), Dict{Any, Any}("range" => [0, 1]), Dict{Any, Any}("range" => [0, 1], :showgrid => true))
        v = plot_heatmap(rand(4, 4); equalar = true)
        relayout!(v, Dict(:xaxis => given))
        plot_scatter!(v, [0.5], [0.5])
        axis = v.layout.fields[:xaxis]
        @test axis[:range] == [0, 1] && !any(k -> k isa AbstractString, keys(PlotlySupply._symbol_dict(axis)))
        @test count("\"range\"", PlotlySupply.PlotlyBase.JSON.json(axis)) == 1
        @test PlotlySupply._finalize_figure!(v) === false
    end
    w = plot_scatter(1:10, collect(1.0:10.0))
    relayout!(w, Dict(:xaxis => Dict{Any, Any}("title" => join(fill("long", 40), " "))))
    PlotlySupply._finalize_figure!(w)
    @test count("\"title\"", PlotlySupply.PlotlyBase.JSON.json(w.layout.fields[:xaxis])) == 1
    # The keyword setters and the layout updaters widen them too (a raw
    # MethodError from PlotlyBase's setter, 2.0.1 too).
    for call in (f -> relayout!(f; xaxis_range = [0, 5]), f -> update_xaxes!(f; title_text = "t"),
            f -> update_xaxes!(f; title_font_size = 9))
        k = plot_scatter(1:3, [1.0, 2.0, 3.0])
        relayout!(k, Dict(:xaxis => Dict(:showgrid => true, :title => Dict(:text => "x"))))
        @test _mu_error(() -> call(k)) === nothing && k.layout[:xaxis][:showgrid] === true
    end
    pol = plot_scatterpolar([0, 90, 180], [1, 2, 3])
    relayout!(pol, Dict(:polar => Dict(:radialaxis => Dict(:range => [0, 5]))))
    @test _mu_error(() -> plot_scatterpolar!(pol, [45, 135], [2, 4])) === nothing
    @test _mu_error(() -> update_polars!(pol; radialaxis_title_text = "r")) === nothing
end

@testset "trace list verbs" begin
    p = _mu_three()
    movetraces!(p, [1, 3], [2, 1])
    @test [t[:name] for t in p.data] == ["three", "two", "one"]
    p = _mu_three()
    movetraces!(p, 2)
    @test [t[:name] for t in p.data] == ["one", "three", "two"]
    addtraces!(p, scatter(y = [9]))
    deletetraces!(p, 1)
    @test [t[:name] for t in p.data[1:2]] == ["three", "two"] && length(p.data) == 3

    # extend/prepend with a point limit, in every call form.
    e = Plot(scatter(x = [1, 2, 3], y = [10, 20, 30]))
    extendtraces!(e, Dict(:x => [[4, 5]], :y => [[40, 50]]), [1], 3)
    @test (e.data[1][:x], e.data[1][:y]) == ([3, 4, 5], [30, 40, 50])
    prependtraces!(e, Dict(:x => [[-1, 0]], :y => [[-10, 0]]), [1], 4)
    @test e.data[1][:x] == [-1, 0, 3, 4]
    extendtraces!(e, Dict(:x => [[6]], :y => [[60]]), [1], 0)
    @test isempty(e.data[1][:x])
    multi = Plot([scatter(x = [1, 2], y = [10, 20]), scatter(x = [3, 4], y = [30, 40])])
    extendtraces!(multi, Dict(:x => [[5, 6], [7, 8]], :y => [[50, 60], [70, 80]]), [1, 2], Dict(:x => [2, 3], :y => [1, 4]))
    @test (multi.data[1][:x], multi.data[1][:y], multi.data[2][:x]) == ([5, 6], [60], [4, 7, 8])
    k = Plot(scatter(y = [1]))
    @test extendtraces!(k, [1]; y = [2]) === k
    @test prependtraces!(k; y = [0]) === k
    @test extendtraces!(k, 1; y = [3]) === k
    @test prependtraces!(k, Dict(:y => [[-1]]), 1) === k
    @test k.data[1][:y] == [-1, 0, 1, 2, 3]
    two = Plot([scatter(x = [1, 2, 3], y = [1, 2, 3]), scatter(x = [1, 2, 3], y = [1, 2, 3])])
    extendtraces!(two, [1, 2], 3; y = [[4], [5, 6]])
    @test (two.data[1][:y], two.data[2][:y]) == ([2, 3, 4], [3, 5, 6])
    two = Plot([scatter(x = [1, 2, 3], y = [1, 2, 3]), scatter(x = [1, 2, 3], y = [1, 2, 3])])
    prependtraces!(two, 1:2, 3; y = UnitRange{Int}[4:4, 5:6])
    @test (two.data[1][:y], two.data[2][:y]) == ([4, 1, 2], [5, 6, 1])
    # Promotion and nested keys as PlotlyBase does.
    pr = Plot([scatter(x = [1, 2], y = [1, 2], marker = attr(color = ["a", "b"]))])
    extendtraces!(pr, Dict(:y => [[2.5]], :marker_color => [["c"]]), [1])
    @test pr.data[1][:y] == [1.0, 2.0, 2.5] && pr.data[1][:marker][:color] == ["a", "b", "c"]
    for call in (p -> extendtraces!(p, Dict(:x => [[9], [10]], :y => [[90]]), [1, 2], 3), p -> prependtraces!(p, Dict(:x => [[9], [10]]), [1, 2], Dict(:y => [2, 2])),
            p -> extendtraces!(p, Dict(:y => [[1.0]]), [1, 1]), p -> extendtraces!(p, Dict(:z => [[1.0]]), [1]), p -> extendtraces!(p, Dict(:y => [[1.0]]), [3]),
            p -> extendtraces!(p, [1]; y = UnitRange{Int}[]))
        p = Plot([scatter(x = [1, 2], y = [10, 20]), scatter(x = [3, 4], y = [30, 40])])
        @test _mu_atomic(p, () -> call(p))
    end

    # purge! empties the figure; redraw! keeps it.
    p = _mu_three()
    @test redraw!(p) === p && length(p.data) == 3
    @test purge!(p) === p && isempty(p.data) && p.layout == Layout()
end

@testset "copies and non-mutating verbs keep frames and config" begin
    src = Plot(GenericTrace[scatter(y = [1, 2, 3], name = "a"), scatter(y = [3, 2, 1])], Layout(title = attr(text = "source"), annotations = [attr(text = "note")]),
        [frame(name = "f", data = [scatter(y = [3, 2, 1])])]; config = PlotConfig(staticPlot = true, locale = "fr", toImageButtonOptions = Dict(:width => 640)))
    for clone in (copy(src), _MU_PB.fork(src))
        @test clone.divid != src.divid && clone.frames == src.frames && clone.config.locale == "fr"
        clone.data[1].fields[:y][1] = 99
        clone.layout.fields[:annotations][1].fields[:text] = "changed"
        clone.frames[1].fields[:data][1].fields[:y][1] = 77
        clone.config.toImageButtonOptions[:width] = 320
        @test src.data[1][:y] == [1, 2, 3] && src.layout.fields[:annotations][1].fields[:text] == "note"
        @test src.frames[1].fields[:data][1].fields[:y] == [3, 2, 1] && src.config.toImageButtonOptions[:width] == 640
    end
    # Shared arrays stay shared inside the copy.
    payload = [1.0, 2.0, 3.0]
    sh = Plot(GenericTrace[scatter(y = payload)], Layout(meta = Dict(:payload => payload)))
    c = copy(sh)
    @test c.data[1][:y] !== payload && c.layout.fields[:meta][:payload] === c.data[1][:y]
    for op in (p -> restyle(p, Dict(:name => "r")), p -> relayout(p; title = "l"), p -> update(p, Dict(:name => "u"); layout = Layout(title = "u")),
            p -> addtraces(p, scatter(y = [4])), p -> deletetraces(p, 2), p -> movetraces(p, 1), p -> redraw(p),
            p -> extendtraces(p, Dict(:y => [[4]]), [1], -1), p -> prependtraces(p, Dict(:y => [[0]]), [1], -1),
            p -> react(p, [scatter(y = [9])], Layout(title = "react")))
        clone = op(src)
        @test clone !== src && clone.config.staticPlot === true && clone.config.locale == "fr"
        @test length(clone.frames) == 1
    end
    @test length(src.data) == 2 && src.data[1][:y] == [1, 2, 3] && src.layout.fields[:title][:text] == "source"
    # plot(...) materializes views and builds frames/config.
    fr = frame(name = "frame-sentinel", data = [scatter(y = [2, 3])])
    for built in (plot(scatter(y = [1, 2]); frames = [fr]), plot(scatter(y = [1, 2]), Layout(), [fr]), plot([scatter(y = [1, 2])], Layout(), [fr]),
            plot(; frames = [fr]), plot(view(GenericTrace[scatter(y = [1, 2])], :), Layout(); frames = view([fr], :)))
        @test built.frames == [fr] && built.data isa Vector
    end
    @test plot(scatter(x = [1, 2], y = [2, 1]); sync = false) isa Plot
end

@testset "typed attribute mappings in setters and layout updaters" begin
    for write! in (p -> relayout!(p; xaxis_title_font_size = 11),
            p -> relayout!(p, Dict("xaxis.title.font.size" => 11)),
            p -> update_xaxes!(p; title_font_size = 11))
        # A Dict accepting Symbol keys can still hold the String spelling.
        # A second JSON "title" would overwrite the caller's text.
        p = plot()
        given = Dict{Any,Any}("title" => Dict{Any,Any}("text" => "keep"))
        relayout!(p, Dict(:xaxis => given))
        write!(p)
        axis = p.layout[:xaxis]
        @test count("\"title\"", _MU_PB.JSON.json(axis)) == 1
        @test axis[:title][:text] == "keep" && axis[:title][:font][:size] == 11
        @test given == Dict("title" => Dict("text" => "keep"))
    end
    for write! in (p -> restyle!(p, 1; marker_line_width = 3),
            p -> update!(p, 1, Dict("marker.line.width" => 3)))
        p = plot(scatter(y = [1, 2]))
        restyle!(p, 1, Dict(:marker => Dict{Any,Any}("line" => Dict("color" => "red"))))
        write!(p)
        @test p.data[1][:marker][:line] == Dict{Symbol,Any}(:color => "red", :width => 3)
        @test count("\"line\"", _MU_PB.JSON.json(p.data[1][:marker])) == 1
    end

    # Whole-figure and single-cell changes take the same paths, including
    # legacy scalar titles, typed nested values and numbered layout keys.
    for (kind, key, updater!, given, kw, check) in (
            ("xy", :xaxis, update_xaxes!, Dict("title" => "Distance"), (title_font_size = 9,),
                a -> a[:title][:text] == "Distance" && a[:title][:font][:size] == 9),
            ("xy", :yaxis, update_yaxes!, Dict(:nticks => 5), (showgrid = true,),
                a -> a[:showgrid] === true && a[:nticks] === 5),
            ("polar", :polar, update_polars!, Dict(:radialaxis => Dict(:range => [0, 5])), (radialaxis_title_text = "r",),
                a -> a[:radialaxis][:range] == [0, 5] && a[:radialaxis][:title][:text] == "r"),
            ("scene", :scene, update_scenes!, Dict(:xaxis => Dict(:showgrid => true)), (xaxis_title_text = "x",),
                a -> a[:xaxis][:showgrid] === true && a[:xaxis][:title][:text] == "x"),
            ("ternary", :ternary, update_ternaries!, Dict(:aaxis => Dict(:showgrid => true)), (aaxis_title_text = "A",),
                a -> a[:aaxis][:showgrid] === true && a[:aaxis][:title][:text] == "A"),
            ("geo", :geo, update_geos!, Dict(:showland => true), (projection_type = "mercator",),
                a -> a[:showland] === true && a[:projection][:type] == "mercator"))
        sf = subplots(1, 2; sync = false, specs = [Spec(kind = kind) Spec(kind = kind)])
        key2 = Symbol(key, 2)
        relayout!(sf, Dict(key => deepcopy(given), key2 => deepcopy(given)))
        @test updater!(sf; row = 1, col = 2, kw...) === sf
        @test check(sf.plot.layout.fields[key2]) && (sf.current_row, sf.current_col) == (1, 2)
        @test _MU_PB.JSON.json(sf.plot.layout.fields[key]) == _MU_PB.JSON.json(given)
        @test updater!(sf.fig; kw...) === sf.fig
        @test all(k -> check(sf.plot.layout.fields[k]), (key, key2))
    end
    p = plot()
    with = attr(title = "Position")
    update_xaxes!(p, with; title_font_size = 10, labelalias = Dict("a" => "A"))
    @test with[:title] == "Position" && p.layout[:xaxis][:title][:text] == "Position"
    @test p.layout[:xaxis][:title][:font][:size] == 10
    update_xaxes!(p; title = Dict("text" => "x"))
    @test p.layout[:xaxis][:title][:text] == "x" && p.layout[:xaxis][:title][:font][:size] == 10
    @test p.layout[:xaxis][:labelalias] == Dict("a" => "A")
    relayout!(p, Dict(:xaxis2 => Dict(:tickfont => 7)))
    @test _mu_atomic(p, () -> update_xaxes!(p; tickfont_color = "red"), "tickfont")

    sp, scripts = _mu_syncplot(plot())
    try
        relayout!(sp, Dict(:scene => Dict("xaxis" => Dict("title" => "x"))))
        @test update_scenes!(sp; xaxis_title_font_size = 9) === sp
        @test length(scripts) == 2
        title = sp.plot.layout[:scene][:xaxis][:title]
        @test title[:text] == "x" && title[:font][:size] == 9
    finally
        close(sp)
    end
end

@testset "layout updaters" begin
    for (updater!, field) in (update_geos! => :geo, update_mapboxes! => :mapbox, update_scenes! => :scene, update_ternaries! => :ternary,
            update_annotations! => :annotations, update_shapes! => :shapes, update_images! => :images)
        p = Plot([scatter(y = [1, 2])], Layout(geo = attr(showcoastlines = true), mapbox = attr(zoom = 1), scene = attr(aspectmode = "auto"),
            ternary = attr(sum = 1), annotations = [attr(text = "a")], shapes = [attr(type = "line")], images = [attr(source = "i")]))
        @test updater!(p, attr(visible = false); opacity = 0.25) === p
        value = field in (:annotations, :shapes, :images) ? only(p.layout.fields[field]) : p.layout.fields[field]
        @test (value[:visible], value[:opacity]) == (false, 0.25)
    end
    p = plot_scatter(1:3, 1:3)
    @test update_xaxes!(p; showgrid = false) === p && update_xaxes!(p, attr(zeroline = false)) === p
    @test (p.layout[:xaxis][:showgrid], p.layout[:xaxis][:zeroline]) == (false, false)
    for bad in (true, NaN, Inf, "x"), option in (:zoom, :center_lon, :center_lat)
        m = Plot([scatter(y = [1])], Layout(mapbox = attr(zoom = 1)))
        @test _mu_atomic(m, () -> update_mapboxes!(m; NamedTuple{(option,)}((bad,))...))
    end
    # Cell keywords on whole-figure verbs are errors.
    for f in (update_xaxes!, update_yaxes!, update_polars!, update_mapboxes!, update_geos!, update_scenes!, update_ternaries!,
            update_annotations!, update_shapes!, update_images!), key in (:row, :col, :secondary_y, :inset, :show)
        fig = plot_scatter(1:3, [1.0, 2.0, 3.0])
        err = _mu_error(() -> f(fig; key => 1, title_text = "t"))
        @test err isa ArgumentError && startswith(err.msg, "$(nameof(f)):") && occursin("`$(key)`", err.msg)
    end
    sf = subplots(1, 2; sync = false)
    plot_scatter!(sf, 1:3, [1.0, 2.0, 3.0])
    before = json(sf.plot)
    for (name, call) in (("relayout!", () -> relayout!(sf; row = 1, col = 2, title_text = "t")), ("restyle!", () -> restyle!(sf, 1; col = 2, opacity = 0.5)),
            ("update!", () -> update!(sf; inset = 1, title_text = "t")), ("redraw!", () -> redraw!(sf; show = true)),
            ("deletetraces!", () -> deletetraces!(sf, 1; row = 1)), ("extendtraces!", () -> extendtraces!(sf, Dict(:y => [[4.0]]), [1]; row = 1)),
            ("purge!", () -> purge!(sf; keep = true)))
        err = _mu_error(call)
        @test err isa ArgumentError && startswith(err.msg, name * ":")
    end
    @test json(sf.plot) == before
    @test relayout!(sf; title_text = "t") === sf && sf.plot.layout.fields[:title][:text] == "t"
    @test update_xaxes!(sf; showgrid = false) === sf
    # A cell update rejects `show` as the whole-figure call does; the vector
    # updaters also reject the cell selectors they would write into entries.
    add_hline!(sf, 1.5; row = 1, col = 1)
    relayout!(sf; annotations = [attr(text = "a", x = 1, y = 1, xref = "x", yref = "y")])
    before = json(sf.plot)
    for (f, kw) in ((update_xaxes!, (show = true,)), (update_yaxes!, (show = true,)),
            (update_shapes!, (show = true,)), (update_shapes!, (inset = 1,)), (update_shapes!, (secondary_y = true,)),
            (update_annotations!, (show = true, font_color = "red")), (update_images!, (show = true,)))
        err = _mu_error(() -> f(sf; row = 1, col = 1, kw...))
        @test err isa ArgumentError && startswith(err.msg, "$(nameof(f)):") && occursin("`$(first(keys(kw)))`", err.msg)
    end
    @test json(sf.plot) == before
    @test update_shapes!(sf; row = 1, col = 1, line_width = 3) === sf
    @test _mu_fields(_mu_fields(only(sf.plot.layout.fields[:shapes]))[:line])[:width] == 3
end

@testset "shape and image verbs" begin
    sf = subplots(2, 2; sync = false, specs = [Spec() Spec(); Spec(kind = "polar") Spec(secondary_y = true)])
    plot_scatter!(sf, 1:10, collect(1.0:10.0); row = 1, col = 1)
    plot_scatter!(sf, 1:10, collect(1.0:10.0); row = 2, col = 2)
    refs(s) = (s = _mu_fields(s); (s[:xref], s[:yref]))
    shapes() = collect(get(sf.plot.layout.fields, :shapes, Any[]))
    cell(r, c; kw...) = PlotlySupply._cell_target(sf; row = r, col = c, kw...)
    t11, t12, t22, t22s = cell(1, 1), cell(1, 2), cell(2, 2), cell(2, 2; secondary_y = true)
    @test add_hline!(sf, 0.5; row = 2, col = 2, line_dash = "dash") === sf
    s = _mu_fields(last(shapes()))
    @test refs(s) == ("$(t22.xref) domain", t22.yref) && (s[:y0], s[:y1], s[:x0], s[:x1]) == (0.5, 0.5, 0, 1)
    @test (sf.current_row, sf.current_col) == (2, 2)
    subplot!(sf, 1, 2)
    add_vline!(sf, 3)
    @test refs(last(shapes())) == (t12.xref, "$(t12.yref) domain")
    add_hrect!(sf, 0.2, 0.4; row = 2, col = 2, secondary_y = true)
    @test refs(last(shapes())) == ("$(t22s.xref) domain", t22s.yref)
    n = length(shapes())
    add_vrect!(sf, 2, 4; row = "all", col = "all", opacity = 0.2)
    @test Set(refs.(shapes()[(n + 1):end])) == Set([(t.xref, "$(t.yref) domain") for t in (t11, t12, t22)])
    n = length(shapes())
    add_hline!(sf, [0.1, 0.9]; row = 1, col = 1)
    @test [_mu_fields(s)[:y0] for s in shapes()[(n + 1):end]] == [0.1, 0.9]
    image = attr(source = "data:image/png;base64,iVBORw0KGgo=", x = 0, y = 1, sizex = 0.2, sizey = 0.2)
    add_layout_image!(sf, image; row = 2, col = 2)
    @test refs(only(sf.plot.layout.fields[:images])) == ("$(t22.xref) domain", "$(t22.yref) domain") && !haskey(image.fields, :xref)
    update_shapes!(sf; row = 1, col = 2, opacity = 0.3)
    on12(s) = replace(_mu_fields(s)[:xref], " domain" => "") == t12.xref
    @test all(s -> get(_mu_fields(s), :opacity, nothing) == 0.3, filter(on12, shapes()))
    before, active = json(sf.plot), (sf.current_row, sf.current_col)
    for (verb, call) in (("add_hline!", () -> add_hline!(sf, 0.5; row = 2, col = 1)), ("add_hline!", () -> add_hline!(sf, 0.5; show = true)),
            ("add_hline!", () -> add_hline!(sf, NaN)), ("add_hline!", () -> add_hline!(sf, Float64[])), ("add_hline!", () -> add_hline!(sf, 1; row = "all")),
            ("add_vrect!", () -> add_vrect!(sf, 1, Inf; row = 1, col = 1)), ("add_shape!", () -> add_shape!(sf, 3)),
            ("add_layout_image!", () -> add_layout_image!(sf, image; row = 2, col = 1)))
        err = _mu_error(call)
        @test err isa ArgumentError && startswith(err.msg, verb * ":")
    end
    @test json(sf.plot) == before && (sf.current_row, sf.current_col) == active

    p = plot_scatter(1:3, [1.0, 2.0, 3.0])
    @test add_hline!(p, 2) === p && refs(only(p.layout.fields[:shapes])) == ("x domain", "y")
    grid = make_subplots(rows = 1, cols = 2)
    add_vline!(grid, 1; col = 2)
    @test refs(only(grid.layout.fields[:shapes])) == ("x2", "y2 domain")
    mixed = make_subplots(rows = 1, cols = 2, specs = [Spec() Spec(kind = "polar")])
    before = deepcopy(mixed.layout)
    for call in (() -> add_hline!(mixed, 1; col = 2), () -> add_hline!(mixed, 1; row = 5), () -> add_hline!(mixed, 1; show = true), () -> add_shape!(mixed, "circle"))
        @test _mu_error(call) isa ArgumentError
    end
    @test mixed.layout == before

    # Recession bands follow the dated cell.
    dated = subplots(1, 2; sync = false)
    plot_scatter!(dated, collect(1.0:3.0), [1.0, 2.0, 3.0]; row = 1, col = 1)
    plot_scatter!(dated, [PlotlySupply.Dates.Date(2007, 1, 1) + PlotlySupply.Dates.Month(i) for i in 0:36], collect(1.0:37.0); row = 1, col = 2)
    @test add_recession_bands!(dated; row = 1, col = 2) === dated
    band = _mu_fields(only(dated.plot.layout.fields[:shapes]))
    @test (band[:xref], band[:yref], band[:x0], band[:x1]) == ("x2", "y2 domain", PlotlySupply.Dates.Date(2008, 1, 1), PlotlySupply.Dates.Date(2009, 7, 1))
    @test _mu_error(() -> add_recession_bands!(dated; row = 1, col = 1)) isa ArgumentError
end

@testset "SyncPlot: verbs commit to the model and the window" begin
    sp, scripts = _mu_syncplot(_mu_three())
    @test relayout!(sp; title = "x") === sp && sp.plot.layout.fields[:title] == "x"
    @test restyle!(sp, 1; marker_size = 5) === sp && sp.plot.data[1][:marker][:size] == 5
    @test update!(sp, 1, Dict(:name => "u"); layout = Layout(title_text = "L")) === sp && sp.plot.data[1][:name] == "u"
    @test addtraces!(sp, scatter(y = [3, 4])) === sp && length(sp.plot.data) == 4
    @test movetraces!(sp, 1) === sp && deletetraces!(sp, 4) === sp
    @test extendtraces!(sp, Dict(:y => [[7]]), [1], -1) === sp
    @test update_xaxes!(sp; range = [0, 3]) === sp && sp.plot.layout[:xaxis][:range] == [0, 3]
    @test redraw!(sp) === sp
    @test length(scripts) == 9                     # one renderer call per verb
    replacement = Plot(scatter(y = [1, 2]), Layout(title = "react"))
    @test react!(sp, replacement) === sp && sp.plot === replacement
    # Failing verbs change neither the model nor the window.
    n = length(scripts)
    before = json(sp.plot)
    @test_throws ArgumentError restyle!(sp, [1, 4], Dict(:name => ["x", "y"]))
    @test_throws ArgumentError update!(sp, [1, 4], Dict(:name => ["x"]); layout = Layout(title = "new"))
    @test_throws ArgumentError extendtraces!(sp, Dict(:z => [[1.0]]), [1])
    @test_throws ArgumentError add_hline!(sp, 2; show = true)
    @test_throws ArgumentError update_annotations!(sp; row = 1, opacity = 0.5)
    @test json(sp.plot) == before && length(scripts) == n
    close(sp)
    # A displayed Plot refreshes its window once per verb.
    p = Plot([scatter(y = [1.0, 2.0])])
    sp, scripts = _mu_syncplot(p; register = true)
    @test extendtraces!(p, Dict(:y => [[3.0]]), [1], 5) === p && relayout!(p; title = "t") === p
    @test length(scripts) == 2 && p.data[1][:y] == [1.0, 2.0, 3.0]
    close(sp)
    # Verbs after purge! update the window without a rebuild.
    for followup in (s -> relayout!(s; title = "x"), s -> update!(s; layout = Layout(title = "y")), s -> redraw!(s), s -> addtraces!(s, scatter(y = [3, 4])))
        sp, scripts = _mu_syncplot(Plot([scatter(y = [1, 2, 3])], Layout(title = "t")); mimic_purge = true)
        purge!(sp)
        @test isempty(sp.plot.data)
        n = length(scripts)
        @test followup(sp) === sp
        @test length(scripts) == n + 1
        close(sp)
    end
    # A SubplotFigure on a SyncPlot sends one script per mutator.
    live = subplots(1, 2; sync = false)
    plot_scatter!(live, 1:3, [1.0, 2.0, 3.0]; row = 1, col = 2)
    sp, scripts = _mu_syncplot(live.plot)
    live.fig = sp
    add_hline!(live, 2.0; row = 1, col = 2)
    _MU_PB.addtraces!(live, scatter(y = [1]), scatter(y = [2]), scatter(y = [3]))
    @test length(scripts) == 2 && length(live.plot.data) == 4
    close(sp)
end

@testset "SyncPlot images and window state" begin
    state = _ImageCommandState()
    plot = Plot(scatter(y = [1, 2, 3]))
    sp = SyncPlot(plot, :fake, Ref(:w), "div", PlotlySupply._SyncPlotResources(nothing, _image_command_backend(state)))
    push!(state.results, "data:image/png;base64,QUFBQQ==")
    @test to_image(sp) == "data:image/png;base64,QUFBQQ=="
    push!(state.results, "img")
    @test to_image(sp; format = "svg", width = 641, height = 479, scale = 2.5) == "img"
    @test all(t -> occursin(t, last(state.calls)[2]), ("\"format\":\"svg\"", "\"width\":641", "\"height\":479", "\"scale\":2.5"))
    push!(state.results, 1)
    @test occursin("non-string result", sprint(showerror, _mu_error(() -> to_image(sp))))
    push!(state.results, nothing)
    @test download_image(sp; format = "jpeg", filename = "plot") === nothing
    @test occursin("Plotly.downloadImage", last(state.calls)[2])
    # A windowless SubplotFigure points to savefig; a closed window is an InvalidStateException.
    raw = subplots(1, 1; sync = false)
    @test_throws ArgumentError to_image(raw)
    @test_throws ArgumentError download_image(raw)
    state.open = false
    @test_throws InvalidStateException to_image(sp)
    @test json(plot) == json(sp.plot)
    # SyncPlot accessors.
    bogus = SyncPlot(Plot(scatter(y = [1])), nothing, nothing, "bogus")
    @test !isopen(bogus)
    @test to_syncplot(sp) === sp
end

@testset "SyncPlot window lifecycle (fake Electron)" begin
    plot = Plot(scatter(y = [1, 2, 3]), Layout(), [frame(name = "startup-frame", data = [scatter(y = [2, 3, 4])])])
    ec = _LifecycleFakeElectron()
    sp = PlotlySupply._create_syncplot_window(ec, plot; app = :fake, show = false, autoplay = false, timeout_s = 3.25)
    tempdir = getfield(sp, :_resources).tempdir
    window = only(ec.windows)
    _, registered = PlotlySupply._register_displayed_syncplot!(plot, sp)
    @test registered && isopen(sp) && _lifecycle_is_registered(plot, sp)
    # The model (with its frames) is written next to the page, not into it.
    @test occursin("startup-frame", read(joinpath(tempdir, "model.js"), String))
    @test !occursin("startup-frame", read(joinpath(tempdir, "index.html"), String))
    @test :_resources ∉ propertynames(sp)
    # Clones get their own window and files; closing one leaves the source open.
    for op in (copy, _MU_PB.fork, deepcopy, s -> relayout(s; title = "clone"))
        clone = op(sp)
        cw = last(ec.windows)
        @test clone.window === cw && cw !== window && getfield(clone, :_resources).tempdir != tempdir
        @test clone.plot !== sp.plot && clone.plot.frames == sp.plot.frames
        close(clone)
        @test cw.close_calls == 1 && isopen(sp)
    end
    @test sp.layout == plot.layout
    # A SyncPlot nested in a container cannot be deep-copied.
    @test _mu_throws(() -> deepcopy(Any[sp, sp]), "Deepcopy the SyncPlot directly")
    # close is synchronous and idempotent.
    @test close(sp) === nothing
    @test window.close_calls == 1 && !ispath(tempdir) && !isopen(sp) && !_lifecycle_is_registered(plot, sp)
    @test close(sp) === nothing && window.close_calls == 1

    mktempdir() do root
        withenv("TMPDIR" => root) do
            # A failed window construction leaves no files.
            failing = _LifecycleFakeElectron(; fail_window = true)
            @test_throws ErrorException PlotlySupply._create_syncplot_window(failing, plot; app = :fake, show = false)
            @test isempty(readdir(root))
            # An initial render that does not complete closes its window.
            bad = _LifecycleFakeElectron(; run_result = "plotly-not-loaded")
            err = _mu_error(() -> PlotlySupply._create_syncplot_window(bad, plot; app = :fake, show = false))
            @test err isa ErrorException && occursin("initial render did not complete successfully", sprint(showerror, err))
            @test only(bad.windows).close_calls == 1 && isempty(readdir(root))
            # An invalid timeout is an ArgumentError before any window opens.
            for t in (-1.0, Inf, NaN, PlotlySupply._SYNCPLOT_MAX_STARTUP_TIMEOUT_SECONDS + 1)
                fresh = _LifecycleFakeElectron()
                @test _mu_throws(() -> PlotlySupply._create_syncplot_window(fresh, plot; timeout_s = t), "timeout")
                @test isempty(fresh.windows) && isempty(readdir(root))
            end
        end
    end
    # A throwing backend close still releases the package's resources.
    th = _LifecycleFakeElectron(; throw_on_close = true)
    s2 = PlotlySupply._create_syncplot_window(th, Plot(scatter(y = [1])); app = :fake, show = false)
    td = getfield(s2, :_resources).tempdir
    @test_throws ErrorException close(s2)
    @test !ispath(td) && !isopen(s2) && close(s2) === nothing
    only(th.windows).exists = false
    close(only(th.windows).msg_channel)
    # An unknown backend state still closes the window.
    un = _LifecycleFakeElectron(; throw_on_isopen = true)
    s3 = PlotlySupply._create_syncplot_window(un, Plot(scatter(y = [1])); app = :fake, show = false)
    @test !isopen(s3)
    @test close(s3) === nothing && !only(un.windows).exists
end

@testset "shape verbs, compat verbs and structural verbs check their input" begin
    p = plot_scatter(1:10, sin.(1:10))
    sf = subplots(1, 2; sync = false)
    plot_scatter!(sf, 1:10, cos.(1:10); row = 1, col = 2)
    # Shape and image coordinates, attribute names and values.
    for fig in (p, sf)
        cell = fig isa SubplotFigure ? (row = 1, col = 2) : (;)
        @test _mu_atomic(fig, () -> add_shape!(fig, line(x0 = NaN, x1 = 2, y0 = 0, y1 = 1); cell...), "add_shape!:")
        @test _mu_atomic(fig, () -> add_shape!(fig, rect(x0 = 1, x1 = 2, y0 = 0, y1 = nothing); cell...), "add_shape!:")
        @test _mu_atomic(fig, () -> add_layout_image!(fig, attr(source = "a.png", x = 0, y = 1, sizex = -1, sizey = 0.3); cell...), "add_layout_image!:")
        @test _mu_atomic(fig, () -> add_hline!(fig, 0.5; line_colour = "red", cell...), "add_hline!:")
        @test _mu_atomic(fig, () -> add_hline!(fig, 0.5; opacity = 2, cell...), "add_hline!:")
        @test _mu_atomic(fig, () -> add_vrect!(fig, 2, 4; fill_color = "gray", cell...), "add_vrect!:")
        @test _mu_atomic(fig, () -> add_vline!(fig, 2; x0 = 3, cell...), "add_vline!:")
        @test _mu_atomic(fig, () -> add_hline!(fig, 'a'; cell...), "add_hline!:")
        add_shape!(fig, rect(x0 = PlotlySupply.Dates.Date(2020, 1, 1), x1 = PlotlySupply.Dates.Date(2020, 2, 1), y0 = 0, y1 = 1); cell...)
        add_shape!(fig, attr(type = "path", path = "M 0 0 L 1 1 Z"); cell...)
        add_hline!(fig, 0.5; line_color = "red", line_dash = "dash", opacity = 0.5, cell...)
        s = _mu_fields(_mu_fields(PlotlySupply._plot_obj(fig).layout)[:shapes][end])
        @test _mu_fields(s[:line])[:color] == "red" && s[:opacity] == 0.5
        @test PlotlySupply._finalize_figure!(fig) === false
    end
    # Band edges: vectors of one length pair up, a value is shared by every
    # band, vectors of different lengths are rejected (not recycled).
    bands(fig) = [(s[:y0], s[:y1], s[:x0], s[:x1]) for s in map(_mu_fields, PlotlySupply._plot_obj(fig).layout.fields[:shapes])]
    for fig in (plot_scatter(1:3, [1.0, 2.0, 3.0]), subplots(1, 1; sync = false))
        @test _mu_atomic(fig, () -> add_hrect!(fig, [0.1, 0.5], [0.2]), "add_hrect!: `y0` has 2 values but `y1` has 1")
        @test _mu_atomic(fig, () -> add_vrect!(fig, [1, 2, 3], [1.5, 2.5]), "add_vrect!: `x0` has 3 values but `x1` has 2")
        add_hrect!(fig, [0.1, 0.5], [0.2, 0.9])
        add_hrect!(fig, [0.1, 0.5], 0.95)
        add_vrect!(fig, 1, [1.5, 2.5])
        @test bands(fig) == [(0.1, 0.2, 0, 1), (0.5, 0.9, 0, 1), (0.1, 0.95, 0, 1), (0.5, 0.95, 0, 1), (0, 1, 1, 1.5), (0, 1, 1, 2.5)]
    end
    days = [PlotlySupply.Dates.Date(2020, 1, 1), PlotlySupply.Dates.Date(2020, 2, 1)]
    dated_bands = plot_scatter(days, [1.0, 2.0])
    add_vrect!(dated_bands, days, "2020-03-01")
    add_vrect!(dated_bands, days, PlotlySupply.Dates.Date(2020, 3, 1))
    @test [(b[3], b[4]) for b in bands(dated_bands)] == [(days[1], "2020-03-01"), (days[2], "2020-03-01"),
        (days[1], PlotlySupply.Dates.Date(2020, 3, 1)), (days[2], PlotlySupply.Dates.Date(2020, 3, 1))]
    dates = PlotlySupply.Dates.Date(2007, 1, 1):PlotlySupply.Dates.Month(1):PlotlySupply.Dates.Date(2010, 12, 1)
    pr = plot_scatter(collect(dates), rand(length(dates)))
    for kw in ((fillcolor = "nocolor",), (opacity = 2,), (line_bogus = 1,))
        @test _mu_atomic(pr, () -> add_recession_bands!(pr; kw...), "add_recession_bands!:")
    end
    # String-keyed attribute Dicts work like Symbol-keyed ones.
    q = plot_scatter(1:3, 1:3)
    restyle!(q, 1, Dict("opacity" => 0.5))
    restyle!(q, Dict("marker.color" => "red"))
    relayout!(q, Dict("title.text" => "t"))
    @test q.data[1][:opacity] == 0.5 && q.data[1][:marker][:color] == "red" && q.layout[:title][:text] == "t"
    @test _mu_atomic(q, () -> movetraces!(q, [1, 2], [3]), "movetraces!:")
    # react! with a layout the figure cannot hold changes nothing.
    odd = _MU_PB.Layout(IdDict{Symbol, Any}(:title => "odd"))
    @test _mu_atomic(q, () -> react!(q, [_MU_PB.scatter(y = [1, 2])], odd), "react!: the layout is a ")
    # Removing a heatmap leaves a settled figure, the same as its JSON export.
    x3 = [1.0, 2, 3]
    g = subplots(1, 2; sync = false)
    plot_scatter!(g, x3, x3; row = 1, col = 1)
    plot_heatmap!(g, x3, x3, [1.0 2 3; 4 5 6; 7 8 9]; row = 1, col = 2)
    deletetraces!(g.plot, 2)
    @test PlotlySupply._finalize_figure!(g) === false
    @test _MU_PB.JSON.parse(json(g.plot))["layout"]["margin"] == _MU_PB.JSON.parse(String(savefig(g; format = "json")))["layout"]["margin"]
    h = plot_scatter(x3, x3)
    addtraces!(h, heatmap(x = x3, y = x3, z = [1.0 2 3; 4 5 6; 7 8 9]))
    @test PlotlySupply._finalize_figure!(h) === false
end
