# Changing a figure after it was made: plot_*!, the PlotlyBase verbs, updaters, shapes and spans, SyncPlot (fake renderer).
# An update changes what it names, in the right cell; an invalid one changes nothing.
using Test
using PlotlySupply
import Dates

isdefined(@__MODULE__, :_PLOTLYSUPPLY_TESTUTILS) || include("testutils.jl")

const _MU_PB = PlotlySupply.PlotlyBase
_mu_fields(x) = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in (x isa AbstractDict ? x : x.fields))
# `f` raises an ArgumentError mentioning `needle` and leaves `fig` unchanged.
function _mu_atomic(fig, f, needle = "")
    before = json(fig)
    err = try f(); nothing catch e; e end
    return err isa ArgumentError && occursin(needle, err.msg) && json(fig) == before
end
_mu_three() = Plot([scatter(x = [1, 2], y = [1, 2], name = "one"), scatter(x = [3, 4], y = [3, 4], name = "two"),
    scatter(x = [5, 6], y = [5, 6], name = "three")], Layout(title = "old"))
_mu_names(p) = [t[:name] for t in p.data]
# A SyncPlot whose window records the scripts it is sent.
function _mu_syncplot(p::Plot)
    scripts = String[]
    backend = (isopen = w -> true, close = w -> nothing, run = (w, s) -> (push!(scripts, String(s)); "ok"))
    return SyncPlot(p, nothing, :mu_window, "mu-div", PlotlySupply._SyncPlotResources(nothing, backend)), scripts
end
@testset "plot_*! appends series and applies figure options" begin
    fig = plot_scatter(1:3, [1, 2, 3]; title = "Scatter", xlabel = "kept")
    plot_scatter!(fig, 1:3, [3, 2, 1]; color = "red", legend = "added", marker_size = 5, showlegend = false, error_y = [0.1, 0.1, 0.1])
    t = fig.data[2]
    @test (t[:y], t[:name], t[:line][:color], t[:marker][:size], t[:showlegend]) == ([3, 2, 1], "added", "red", 5, false)
    @test haskey(t.fields, :error_y) && !haskey(fig.data[1].fields, :error_y)
    plot_scatter!(fig, [0:3, 1:4], [1:4, 4:7]; mode = ["markers", "lines"], dash = ["dash", "dot"], title = "new",
        yrange = [0, 8], width = 420, height = 320, grid = false, fontsize = 9)
    @test [t[:mode] for t in fig.data[3:4]] == ["markers", "lines"] && [t[:line][:dash] for t in fig.data[3:4]] == ["dash", "dot"]
    _test_cartesian_options(fig; title = "new", xlabel = "kept", yrange = [0, 8], width = 420, height = 320, fontsize = 9, showgrid = false)
    lg = plot_scatter(1:3, [1, 2, 3])
    plot_scatter!(lg, 1:3, [1, 10, 100]; yscale = "log")
    plot_scatter!(lg, 1:3, [2, 20, 200])                       # later calls keep the log axis
    _test_log_axes(lg; x = false, y = true)

    for (ctor, mut) in ((plot_bar, plot_bar!), (plot_box, plot_box!), (plot_violin, plot_violin!), (plot_histogram, plot_histogram!))
        f = ctor([1.0, 2.0, 4.0]; title = "T")
        mut(f, [2.0, 3.0, 5.0]; color = "red", legend = "second")
        @test length(f.data) == 2 && f.data[2][:name] == "second" && _lookup(f.layout, :title, :text) == "T"
    end
    for (ctor, mut, type) in ((plot_heatmap, plot_heatmap!, "heatmap"), (plot_contour, plot_contour!, "contour"))
        U, V = [1.0 2 3; 4 5 6], [6.0 5 4; 3 2 1]
        f = ctor(1:2, 1:3, U; title = "T")
        mut(f, 1:2, 1:3, V; zrange = [0, 7])
        _test_field_trace(f.data[1], type, 1:2, 1:3, U)
        _test_field_trace(f.data[2], type, 1:2, 1:3, V)
        @test (f.data[2][:zmin], f.data[2][:zmax]) == (0, 7) && _lookup(f.layout, :title, :text) == "T"
    end
    s = plot_stem([1.0, 2.0])
    plot_stem!(s, [2.0, 1.0]; color = "crimson")
    @test [t[:mode] for t in s.data] == ["lines", "markers", "lines", "markers"] && _stem_parts(s)[1][2][:marker][:color] == "crimson"
    @test_throws ArgumentError plot_scatter3d!(s, 1:3, 1:3, 1:3)       # a 3-D series on a 2-D figure
    for mut in (plot_scatter!, plot_stem!, plot_bar!, plot_box!)       # x and y series counts differ
        p = plot_scatter(1:3, 1:3)
        @test _mu_atomic(p, () -> mut(p, [1:3], [1:3, 4:6]))
    end
end

# The regression: a data vector typed for one trace type refused another.
@testset "a trace of another concrete type joins a Plot(scatter(...))" begin
    p = Plot(scatter(x = [1, 2], y = [1, 2]))
    @test isconcretetype(eltype(p.data))
    other = GenericTrace(Dict{Symbol,Any}(:type => "bar", :y => [3, 4]))
    @test typeof(other) != eltype(p.data) && addtraces!(p, other) === p
    plot_bar!(p, [5, 6])
    @test [t[:type] for t in p.data] == ["scatter", "bar", "bar"] && p.data[2][:y] == [3, 4]
end
@testset "a mutator changes one SubplotFigure cell" begin
    for (mut, args, kind) in ((plot_scatter!, ([1, 2], [1, 2]), "xy"), (plot_heatmap!, ([1.0 2; 3 4],), "xy"),
            (plot_scatterpolar!, ([0, 90], [1, 2]), "polar"), (plot_surface!, ([1.0 2; 3 4],), "scene"),
            (plot_pie!, ([1, 2],), "domain"), (plot_scattermap!, ([0.0, 1.0], [1.0, 2.0]), "map"))
        sf = subplots(1, 2; sync = false, specs = [Spec(kind = kind) Spec(kind = kind)])
        for bad in ((not_a_keyword = 1,), (show = true,))
            @test _mu_atomic(sf.fig, () -> mut(sf, args...; row = 1, col = 2, bad...), string(first(keys(bad))))
        end
        @test _mu_atomic(sf.fig, () -> mut(sf, args...; row = 2, col = 1), "row")
        @test mut(sf, args...; row = 1, col = 2) === sf
        wrong = subplots(1, 1; sync = false, specs = reshape([Spec(kind = kind == "xy" ? "domain" : "xy")], 1, 1))
        @test _mu_atomic(wrong.fig, () -> mut(wrong, args...))
    end
    sf = subplots(1, 2; sync = false)
    plot_scatter!(sf, 1:3, 1:3; row = 1, col = 1, xlabel = "left")
    left = json(sf.plot.data[1])
    plot_scatter!(sf, 1:3, [1, 10, 100]; row = 1, col = 2, xlabel = "right", yscale = "log")
    @test (_lookup(sf.plot.layout, :xaxis, :title, :text), _lookup(sf.plot.layout, :xaxis2, :title, :text)) == ("left", "right")
    @test _axis_type(sf.plot, :yaxis) != "log" && _axis_type(sf.plot, :yaxis2) == "log" && json(sf.plot.data[1]) == left
    @test _mu_atomic(sf.plot, () -> plot_waterfall!(sf, ["a"], [1]; row = 1, col = 2), "logarithmic")
    # PlotlyBase verbs take no cell: an error, not a change of the whole figure.
    for (name, call) in (("relayout!", () -> relayout!(sf; row = 1, col = 2, title_text = "t")),
            ("restyle!", () -> restyle!(sf, 1; col = 2, opacity = 0.5)), ("deletetraces!", () -> deletetraces!(sf, 1; row = 1)),
            ("update_shapes!", () -> update_shapes!(sf; row = 1, col = 1, show = true)))
        @test _mu_atomic(sf.plot, call, name * ":")
    end
    # Updaters with row/col reach one cell, without them every cell.
    update_xaxes!(sf; row = 1, col = 2, showgrid = false)
    @test _lookup(sf.plot.layout, :xaxis2, :showgrid) == false && get(sf.plot.layout[:xaxis], :showgrid, true) != false
    update_yaxes!(sf; nticks = 3)
    @test _lookup(sf.plot.layout, :yaxis, :nticks) == _lookup(sf.plot.layout, :yaxis2, :nticks) == 3
end
@testset "restyle!, relayout!, update!" begin
    p = _mu_three()
    given = Dict{Symbol,Any}(:name => ["a", "b"])
    restyle!(p, [1, 2, 3], given)                              # values cycle; the Dict is the caller's
    @test _mu_names(p) == ["a", "b", "a"] && given == Dict{Symbol,Any}(:name => ["a", "b"])
    update!(p, [1, 2], Dict(:opacity => [0.2, 0.4]); layout = Layout(title = "new"))
    @test p.layout[:title] == "new" && [get(t.fields, :opacity, nothing) for t in p.data] == [0.2, 0.4, nothing]
    q = plot_scatter(1:3, [4, 5, 6]; title = "T", color = "red")
    relayout!(q; title_font_size = 20)                         # a nested setter keeps the text
    @test (_lookup(q.layout, :title, :text), _lookup(q.layout, :title, :font, :size)) == ("T", 20)
    # dotted and String keys are property paths
    restyle!(q, 1, Dict(Symbol("marker.color") => "blue"))
    relayout!(q, Dict("xaxis.title.text" => "XT"))
    update!(q, 1, Dict(Symbol("line.width") => 3))
    @test (q.data[1][:marker][:color], _lookup(q.layout, :xaxis, :title, :text), q.data[1][:line][:width], q.data[1][:line][:color]) ==
        ("blue", "XT", 3, "red")
    # nothing removes what it addresses
    restyle!(q, 1; marker_color = nothing)
    relayout!(q; xaxis_title = nothing)
    @test !haskey(q.data[1][:marker], :color) && !haskey(q.layout[:xaxis], :title)
    # a text for a title keeps the settings the title has
    t = with_style(() -> plot_scatter(1:3, 1:3), :ieee)
    relayout!(t; title = "New")
    @test (_lookup(t.layout, :title, :text), _lookup(t.layout, :title, :automargin)) == ("New", true)
    # a range written with a new axis type is in its units, also when it equals the old one
    r = plot_scatter(1:3, [1, 10, 100])
    for range in ((0, 3), [0, 3])
        relayout!(r; yaxis_type = "linear", yaxis_range = range)
        relayout!(r; yaxis_type = "log", yaxis_range = range)
        @test r.layout[:yaxis][:range] === range
    end
    relayout!(r; yaxis_type = "linear")
    @test r.layout[:yaxis][:range] == [1, 1000]
    # new annotations are in the units of the new axis type, also at an old place; old ones keep their data values
    n = plot_scatter(1:4, [1, 10, 100, 1000])
    annotate!(n, 2, 100, "old")
    relayout!(n; yaxis_type = "log", annotations = [attr(x = 2, y = 100, text = "new")])
    @test n.layout[:annotations][1][:y] == 100
    relayout!(n; yaxis_type = "linear", annotations = [attr(x = 2, y = 100, text = "old")])
    relayout!(n; yaxis_type = "log")
    @test n.layout[:annotations][1][:y] == 2 && !occursin("plotlysupplymark", _MU_PB.JSON.json(n.layout))
    # also when the call adds an annotation of its own (a math title)
    c = subplots(1, 2; sync = false)
    annotate!(c, 2, 100, "A"; row = 1, col = 1)
    plot_heatmap!(c, 1:3, [1, 10, 100], [1 2 3; 4 5 6; 7 8 9]; row = 1, col = 1, yscale = "log", colorbar_title = raw"$u$")
    @test only(a[:y] for a in c.fig.layout[:annotations] if a[:text] == "A") == 2
    # A call for one cell writes into the list of annotations it finds.
    annotate!(c, 2, 100, "B"; row = 1, col = 2)
    update_annotations!(c; row = 1, col = 2, text = "new", font_size = 30)
    @test [(a[:text], PlotlySupply._cmn_mapping_get(PlotlySupply._cmn_mapping_get(a, :font), :size) == 30) for a in c.fig.layout[:annotations] if a[:text] in ("A", "B", "new")] ==
        [("A", false), ("new", true)]
    # a number of ticks equal to the one the layout wrote is the user's
    w = plot_scatter(range(1e6, 1.2e6; length = 9), 1:9; width = 200, height = 200)
    own = w.layout[:xaxis][:nticks]
    figsize!(w, 900, 400)
    @test !haskey(w.layout[:xaxis], :nticks)
    # also on an axis read from JSON, whose keys are strings
    w = plot_scatter(range(1e6, 1.2e6; length = 9), 1:9; width = 200, height = 200)
    w.layout.fields[:xaxis] = Dict{String, Any}(String(key) => value for (key, value) in PlotlySupply._symbol_dict(w.layout.fields[:xaxis]))
    relayout!(w; title = "t"); figsize!(w, 900, 400)
    @test !haskey(w.layout[:xaxis], :nticks)
    figsize!(w, 200, 200)
    update_xaxes!(w; nticks = own)
    figsize!(w, 900, 400)
    @test w.layout[:xaxis][:nticks] == own
    for call in (p -> restyle!(p, [1, 4], Dict(:name => ["x"])), p -> update!(p, [1, 4], Dict(:name => ["x"]); layout = Layout(title = "no")),
            p -> restyle!(p; y = Float64[]), p -> restyle!(p, 1, Dict(2.5 => 1)), p -> relayout!(p, Dict(1 => 2)),
            p -> relayout!(p, Dict("annotations[0].text" => "x")), p -> movetraces!(p, [1, 2], [3]))
        p = _mu_three()
        @test _mu_atomic(p, () -> call(p))
    end
end
@testset "trace list verbs" begin
    reversed = _mu_three()
    movetraces!(reversed, 3, 1)
    @test _mu_names(reversed) == ["two", "three", "one"]
    @test _mu_atomic(reversed, () -> movetraces!(reversed, 2, 2))
    p = _mu_three()
    movetraces!(p, [1, 3], [2, 1])
    @test _mu_names(p) == ["three", "two", "one"]
    h = plot_heatmap(1:3, 1:3, reshape(1:9, 3, 3); colorbar_title = "E")
    plot_heatmap!(h, 1:3, 1:3, reshape(9:-1:1, 3, 3); colorbar_title = "H")   # tick labels as wide
    x() = [_lookup(trace, :colorbar, :x) for trace in h.data]
    before, first_trace = x(), h.data[1]
    movetraces!(h, 1)                                          # the bars stand in the order of the traces
    @test h.data[2] === first_trace && x() == before && !PlotlySupply._finalize_figure!(h)
    movetraces!(p, 1)
    addtraces!(p, scatter(y = [9], name = "four"))
    deletetraces!(p, 1, 3)
    @test _mu_names(p) == ["one", "four"]
    # extend/prepend keep at most the given number of points
    e = Plot([scatter(x = [1, 2, 3], y = [10, 20, 30]), scatter(x = [1], y = [1])])
    extendtraces!(e, Dict(:x => [[4, 5]], :y => [[40, 50]]), [1], 3)
    @test (e.data[1][:x], e.data[1][:y], e.data[2][:y]) == ([3, 4, 5], [30, 40, 50], [1])
    prependtraces!(e, Dict(:x => [[-1, 0]], :y => [[-10, 0]]), [1], 4)
    @test (e.data[1][:x], e.data[1][:y]) == ([-1, 0, 3, 4], [-10, 0, 30, 40])
    extendtraces!(e, [2]; y = [[2.5]])                         # integer data takes a float
    @test e.data[2][:y] == [1.0, 2.5]
    for call in (p -> extendtraces!(p, Dict(:z => [[1.0]]), [1]), p -> extendtraces!(p, Dict(:y => [[1.0]]), [3]),
            p -> prependtraces!(p, Dict(:y => [[1], [2]]), [1]))
        @test _mu_atomic(e, () -> call(e))
    end
    @test purge!(e) === e && isempty(e.data) && e.layout == Layout()
end
@testset "non-mutating verbs and react!" begin
    src = Plot([scatter(y = [1, 2, 3], name = "a"), scatter(y = [3, 2, 1])], Layout(title = "source", annotations = [attr(text = "note")]),
        [frame(name = "f", data = [scatter(y = [3, 2, 1])])]; config = PlotConfig(staticPlot = true))
    before = json(src)
    for op in (copy, p -> restyle(p, Dict(:name => "r")), p -> relayout(p; title = "l"), p -> addtraces(p, scatter(y = [4])),
            p -> deletetraces(p, 2), p -> extendtraces(p, Dict(:y => [[4]]), [1], -1), p -> react(p, [scatter(y = [9])], Layout(title = "x")))
        clone = op(src)
        @test clone !== src && clone.config.staticPlot === true && length(clone.frames) == 1
        clone.data[1].fields[:y][1] = 99                        # nothing is shared with the source
        @test json(src) == before
    end
    react!(src, [scatter(y = [7])], Layout(title = "reacted"))
    @test length(src.data) == 1 && src.data[1][:y] == [7] && src.layout.fields[:title] == "reacted" && !haskey(src.layout.fields, :annotations)
    # The layout may hold another kind of dictionary than the figure's.
    react!(src, [scatter(y = [1])], Layout(Dict{Symbol,Any}(:title => "given")))
    @test src.data[1][:y] == [1] && src.layout.fields[:title] == "given"
    other = Plot([scatter(y = [1])], Layout(Dict{Symbol,Any}(:title => "given")))
    react!(other, [scatter(y = [2])], Layout(title = "new"))
    @test other.data[1][:y] == [2] && other.layout.fields[:title] == "new"
    purge!(other)
    @test isempty(other.data) && !haskey(other.layout.fields, :title)
end
@testset "typed Dicts given by the user keep their settings" begin
    # String-keyed attributes are the attributes they name (no second "title").
    for write! in (p -> relayout!(p; xaxis_title_font_size = 11), p -> update_xaxes!(p; title_font_size = 11))
        p = plot_scatter(1:3, 1:3)
        relayout!(p, Dict(:xaxis => Dict{Any,Any}("title" => Dict("text" => "keep"))))
        write!(p)
        @test count("\"title\"", _MU_PB.JSON.json(p.layout[:xaxis])) == 1
        @test p.layout[:xaxis][:title][:text] == "keep" && p.layout[:xaxis][:title][:font][:size] == 11
    end
    # A narrowly typed axis Dict takes what layout writes; a user range wins.
    for given in (Dict(:showgrid => true), Dict("showgrid" => true), Dict("range" => [0, 1], "showgrid" => true))
        h = plot_heatmap(rand(4, 4); equalar = true)
        relayout!(h, Dict(:xaxis => given))
        PlotlySupply._finalize_figure!(h)
        @test h.layout[:xaxis][:showgrid] === true && haskey(h.layout[:xaxis], :range)
        @test !haskey(given, "range") || h.layout[:xaxis][:range] == [0, 1]
        @test count("\"range\"", _MU_PB.JSON.json(h.layout[:xaxis])) == 1
    end
end
@testset "shapes, lines and spans" begin
    sf = subplots(2, 2; sync = false, specs = [Spec() Spec(); Spec(kind = "polar") Spec(secondary_y = true)])
    plot_scatter!(sf, 1:10, 1:10; row = 1, col = 1)
    plot_scatter!(sf, 1:10, 1:10; row = 2, col = 2)
    shapes(f) = map(_mu_fields, get((f isa SubplotFigure ? f.plot : f).layout.fields, :shapes, []))
    refs(s) = (s[:xref], s[:yref])
    add_hline!(sf, 0.5; row = 2, col = 2, line_dash = "dash")
    s = only(shapes(sf))
    @test refs(s) == ("x3 domain", "y3") && (s[:y0], s[:y1]) == (0.5, 0.5)
    add_vline!(sf, 3; row = 1, col = 2)
    add_hrect!(sf, 0.2, 0.4; row = 2, col = 2, secondary_y = true)
    @test refs.(shapes(sf)[2:3]) == [("x2", "y2 domain"), ("x3 domain", "y4")]
    add_vrect!(sf, 2, 4; row = "all", col = "all", opacity = 0.2)     # every Cartesian cell
    @test Set(refs.(shapes(sf)[4:end])) == Set([(x, "$y domain") for (x, y) in (("x", "y"), ("x2", "y2"), ("x3", "y3"))])
    add_layout_image!(sf, attr(source = "a.png", x = 0, y = 1, sizex = 0.2, sizey = 0.2); row = 2, col = 2)
    @test refs(_mu_fields(only(sf.plot.layout.fields[:images]))) == ("x3 domain", "y3 domain")
    update_shapes!(sf; row = 1, col = 2, opacity = 0.3)
    @test [get(s, :opacity, nothing) == 0.3 for s in shapes(sf)] == [startswith(s[:xref], "x2") for s in shapes(sf)]

    p = plot_scatter(1:3, [1.0, 2.0, 3.0])
    add_hline!(p, [1.5, 2.5]; line_color = "red", opacity = 0.5)
    add_hrect!(p, [0.1, 0.5], [0.2, 0.9])                       # edges pair up
    add_vrect!(p, 1, [1.5, 2.5])
    @test [(s[:y0], s[:y1]) for s in shapes(p)[1:4]] == [(1.5, 1.5), (2.5, 2.5), (0.1, 0.2), (0.5, 0.9)]
    @test [(s[:x0], s[:x1]) for s in shapes(p)[5:6]] == [(1, 1.5), (1, 2.5)]
    @test _mu_fields(shapes(p)[1][:line])[:color] == "red" && shapes(p)[1][:opacity] == 0.5
    for (verb, call) in (("add_hline!", () -> add_hline!(p, NaN)), ("add_hline!", () -> add_hline!(p, 1; line_colour = "red")),
            ("add_hline!", () -> add_hline!(p, 1; opacity = 2)), ("add_hrect!", () -> add_hrect!(p, [0.1, 0.5], [0.2])),
            ("add_vrect!", () -> add_vrect!(p, 1, Inf)), ("add_shape!", () -> add_shape!(p, rect(x0 = 1, x1 = 2, y0 = 0, y1 = nothing))),
            ("add_layout_image!", () -> add_layout_image!(p, attr(source = "a.png", x = 0, y = 1, sizex = -1, sizey = 0.3))))
        @test _mu_atomic(p, call, verb * ":")
    end
    for (verb, call) in (("add_hline!", () -> add_hline!(sf, 0.5; row = 2, col = 1)), ("add_hline!", () -> add_hline!(sf, 1; row = "all")),
            ("add_shape!", () -> add_shape!(sf, 3)))
        @test _mu_atomic(sf.plot, call, verb * ":")
    end

    dated = subplots(1, 2; sync = false)
    plot_scatter!(dated, 1:3, 1:3; row = 1, col = 1)
    plot_scatter!(dated, [Dates.Date(2007, 1, 1) + Dates.Month(i) for i in 0:36], 1:37; row = 1, col = 2)
    add_recession_bands!(dated; row = 1, col = 2)
    band = only(shapes(dated))
    @test refs(band) == ("x2", "y2 domain") && (band[:x0], band[:x1]) == (Dates.Date(2008, 1, 1), Dates.Date(2009, 7, 1))
    @test _mu_atomic(dated.plot, () -> add_recession_bands!(dated; row = 1, col = 1))
end
@testset "SyncPlot: verbs change the model and the window" begin
    sp, scripts = _mu_syncplot(_mu_three())
    for (i, verb!) in enumerate((s -> relayout!(s; title = "x"), s -> restyle!(s, 1; marker_size = 5), s -> update!(s, 1, Dict(:name => "u")),
            s -> addtraces!(s, scatter(y = [3, 4])), s -> movetraces!(s, 1), s -> deletetraces!(s, 3),
            s -> extendtraces!(s, Dict(:y => [[7]]), [1], -1), s -> update_xaxes!(s; range = [0, 3]), redraw!))
        @test verb!(sp) === sp && length(scripts) == i         # one script per verb
    end
    @test _lookup(sp.plot.layout, :title, :text) == "x" && _mu_names(sp.plot) == ["two", "three", "u"]
    before, n = json(sp.plot), length(scripts)
    @test_throws ArgumentError restyle!(sp, [1, 4], Dict(:name => ["x", "y"]))
    @test_throws ArgumentError extendtraces!(sp, Dict(:z => [[1.0]]), [1])
    @test_throws ArgumentError add_hline!(sp, 2; show = true)
    @test json(sp.plot) == before && length(scripts) == n
    @test react!(sp, Plot(scatter(y = [1, 2]))) === sp && sp.plot.data[1][:y] == [1, 2] && length(scripts) == n + 1
    close(sp)
    # The axis updaters leave a settled figure, as `relayout!` does: plotly.js 4 draws no title given as a string.
    for update! in (s -> update_xaxes!(s; title = "t"), s -> relayout!(s; xaxis = attr(title = "t")))
        sp, scripts = _mu_syncplot(plot_heatmap(1:3, 1:3, rand(3, 3); xlabel = "x"))
        update!(sp)
        @test occursin(r"(\"text\"|title\.text\"):\"t\"", scripts[end]) && _lookup(sp.plot.layout, :xaxis, :title, :text) == "t"
        @test !PlotlySupply._finalize_figure!(deepcopy(sp.plot))
        close(sp)
    end
end
