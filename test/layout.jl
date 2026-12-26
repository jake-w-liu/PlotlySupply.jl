using Test, PlotlySupply
using PlotlySupply.PlotlyBase
import PlotlySupply.PlotlyBase.JSON
isdefined(@__MODULE__, :_PLOTLYSUPPLY_TESTUTILS) || include("testutils.jl")

# Subplot grids and the layout engine; checks are relations between boxes.
_lf(v) = v isa PlotlyBase.PlotlyAttribute ? v.fields : v
_lplot(fig) = fig isa SubplotFigure ? fig.plot : fig
_lay(fig) = _lplot(fig).layout.fields
_ax(fig, key) = _lf(_lay(fig)[key])
_axget(fig, key, name) = get(_lf(get(_lay(fig), key, Dict{Symbol,Any}())), name, nothing)
_dom(fig, key) = Float64.(collect(_ax(fig, key)[:domain]))
_span(d) = d[2] - d[1]
_bar(trace) = _lf(get(trace.fields, :colorbar, nothing))
_margin(fig, side) = _lf(_lay(fig)[:margin])[side]
_json(fig) = JSON.json(_lplot(fig))
_settled(fig) = PlotlySupply._finalize_figure!(fig) === false
_err(f) = try f(); nothing catch e; e end
_text(a) = (t = get(_lf(a), :title, nothing); t === nothing ? nothing : get(_lf(t), :text, nothing))
_annotations(fig) = [_lf(a) for a in get(_lay(fig), :annotations, Any[])]
_annotation(fig, name) = only(a for a in _annotations(fig) if get(a, :name, "") == name)
_argerr(f, fragment = "") = (e = _err(f); e isa ArgumentError && occursin(fragment, e.msg))
_clip(fig, key) = PlotlySupply._fin_sticky_clip(get(_lay(fig), key, nothing))

const _HX, _HY = collect(0.0:0.5:4.0), collect(0.0:0.5:2.0)   # cell edges at -0.25 and 4.25 / 2.25
const _HZ = [sin(a) * cos(b) for a in _HX, b in _HY]
@testset "layout" begin
@testset "labels at the ends of axes and colorbars stay on the page" begin
    z = [i * j / 100 for i in 1:10, j in 1:10]
    bar(; kw...) = (f = plot_heatmap(1:10, 1:10, z; crange = [0, 1]); colorbar!(f; kw...); f)
    tight() = (f = plot_scatter(0:4, 0:4; xrange = [0, 4]); tight_layout!(f; pad = 1); f)
    for (draw, selector, count) in ((() -> plot_scatter(0:4, 0:4; yrange = [0, 4]), "g.ytick text", 5), (tight, "g.xtick text", 5),
            (bar, "g.cbaxis text", 6),
            (() -> bar(side = :bottom, ticks = [0, 1], ticklabels = ["nothing", "everything"]), "g.cbaxis text", 2))
        boxes, W, H = _svg_boxes(with_style(draw, :ieee), [selector])
        drawn = filter(b -> b[3] > b[1] && b[1] >= 0 && b[2] >= 0 && b[3] <= W && b[4] <= H, boxes[selector])
        @test length(drawn) == count
    end
end

@testset "axis titles stay on the page without tick labels" begin
    for off in ((tickmode = "array", tickvals = Float64[]), (showticklabels = false,), (ticklabelposition = "inside",))
        fig = with_style(() -> plot_scatter(1:4, 1:4; xlabel = "gypsy", ylabel = "Tbdf"), :ieee)
        update_xaxes!(fig; off...)
        update_yaxes!(fig; off...)
        boxes, width, height = _svg_boxes(fig, ["g.g-xtitle", "g.g-ytitle"])
        x, y, plot = only(boxes["g.g-xtitle"]), only(boxes["g.g-ytitle"]), only(boxes["plot"])
        # Half the IEEE label size, allowing rounding to the nearest CSS pixel.
        half_line = (8 * 96 / 72) / 2  # 8 pt at 96 CSS pixels per inch
        @test x[2] - plot[4] ≈ half_line atol = 0.5
        @test plot[1] - y[3] ≈ half_line atol = 0.5
        @test height > x[4] && y[1] > 0
    end
end

@testset "subplots: size, title, spacing, ratios, spans" begin
    sf = subplots(2, 1; sync = false, title = "Overview", width = 700, height = 500)
    @test _text(_lay(sf)) == "Overview" && (_lay(sf)[:width], _lay(sf)[:height]) == (700, 500)
    spaced = subplots(1, 3; sync = false, horizontal_spacing = 0.1)
    @test _dom(spaced, :xaxis2)[1] - _dom(spaced, :xaxis)[2] ≈ 0.1
    tall = subplots(2, 1; sync = false, height_ratios = [3, 1])
    @test _dom(tall, :yaxis)[1] > _dom(tall, :yaxis2)[2]          # row 1 is on top
    @test _span(_dom(tall, :yaxis)) ≈ 3 * _span(_dom(tall, :yaxis2))
    wide = subplots(1, 2; sync = false, width_ratios = [1, 2])
    @test _span(_dom(wide, :xaxis2)) ≈ 2 * _span(_dom(wide, :xaxis))
    bottom = subplots(2, 1; sync = false, start_cell = "bottom-left")
    @test _dom(bottom, :yaxis)[2] < _dom(bottom, :yaxis2)[1]
    # A spanning cell covers its neighbours' rows/columns; no two cells overlap.
    span = subplots(2, 2; sync = false, specs = [Spec(rowspan = 2) Spec(); missing Spec()])
    boxes = [(_dom(span, Symbol(:xaxis, k)), _dom(span, Symbol(:yaxis, k))) for k in ("", 2, 3)]
    @test boxes[1][2][1] ≈ boxes[3][2][1] && boxes[1][2][2] ≈ boxes[2][2][2]
    for (i, (x, y)) in enumerate(boxes), (u, v) in boxes[i+1:end]
        @test x[2] <= u[1] || u[2] <= x[1] || y[2] <= v[1] || v[2] <= y[1]
    end
end

@testset "subplots: invalid options" begin
    two(; kw...) = () -> subplots(1, 2; sync = false, kw...)
    col(; kw...) = () -> subplots(2, 1; sync = false, kw...)
    for (call, fragment) in (
            (two(width = -1), "width"), (two(legend_bgcolor = "notacolour"), "legend_bgcolor"),
            (() -> subplots(0, 1; sync = false), "`rows` must be positive"),
            (two(horizontal_spacing = 1.5), "horizontal_spacing"), (two(shared_xaxes = "bogus"), "shared_xaxes"),
            (col(height_ratios = [1, 0]), "height_ratios"), (col(start_cell = "bottom-left", height_ratios = [3, 1]), "height_ratios"),
            (two(column_titles = ["a"]), ""), (two(subplot_titles = ["\$a", "b"]), ""),
            (two(insets = [PlotlyBase.Inset(cell = (1, 2), l = 0.7, w = 0.5)]), "reaches outside its cell"),
            (two(specs = [Spec(kind = "polar") Spec()], insets = [PlotlyBase.Inset(cell = (1, 1))]), "not a Cartesian"))
        @test _argerr(call, fragment)
    end
end

@testset "grid titles" begin
    sf = subplots(2, 2; sync = false, subplot_titles = ["Panel \$a\$" "b"; "c\nd" missing],
        column_titles = ["col", "c2"], row_titles = ["r1", "r2"], x_title = "Shared x", y_title = "Shared y (units)")
    @test [a[:text] for a in _annotations(sf)] ==
        ["\$\\text{Panel }a\$", "b", "c<br>d", "col", "c2", "r1", "r2", "Shared x", "Shared y (units)"]
    # set_fonts! restyles all titles or one cell's; title! replaces the cell's.
    set_fonts!(sf; title = 20)
    set_fonts!(sf; row = 1, col = 2, title = 9)
    title!(sf, "new a"; row = 1, col = 1)
    @test _lf(_annotation(sf, "plotlysupply:title:1:2")[:font])[:size] == 9
    @test _annotation(sf, "plotlysupply:title:1:1")[:text] == "new a"
    # Titles and x_title/y_title clear the tick labels; one the user moved stays.
    sf = subplots(2, 2; sync = false, x_title = "Shared x", y_title = "Shared y (units)",
        subplot_titles = ["one" "two"; "three" "four"], row_titles = ["r1", "r2"])
    foreach(k -> plot_scatter!(sf, 1:10, 1000 .* (1:10); row = (k + 1) ÷ 2, col = 2 - k % 2), 1:4)
    @test isempty(_collisions(sf))
    moved = [copy(a) for a in _annotations(sf)]
    moved[findfirst(a -> a[:name] == "plotlysupply:x_title", moved)][:yshift] = -60
    relayout!(sf; annotations = [attr(; a...) for a in moved])
    figsize!(sf, 520, 380)
    @test _annotation(sf, "plotlysupply:x_title")[:yshift] == -60 && _settled(sf)
end

@testset "update_*! verbs address one cell, or all without row/col" begin
    sf = subplots(1, 2; sync = false)
    update_xaxes!(sf; row = 1, col = 2, showgrid = false, title_text = "t2")
    @test _ax(sf, :xaxis2)[:showgrid] == false && _text(_ax(sf, :xaxis2)) == "t2" && !haskey(_ax(sf, :xaxis), :showgrid)
    update_xaxes!(sf; zeroline = true)      # no row/col: every cell
    @test _ax(sf, :xaxis)[:zeroline] == _ax(sf, :xaxis2)[:zeroline] == true
    @test _argerr(() -> update_xaxes!(sf; row = 1, showgrid = true))      # row without col
    # Secondary y axis: overlays the cell's primary one, addressed by secondary_y.
    sec = subplots(1, 1; sync = false, specs = fill(Spec(secondary_y = true), 1, 1))
    plot_scatter!(sec, [1.0, 2.0], [1.0, 2.0])
    update_yaxes!(sec; row = 1, col = 1, secondary_y = true, type = "log")
    plot_scatter!(sec, [1.0, 2.0], [1.0, 1000.0]; secondary_y = true, yrange = [1, 1000])
    @test _ax(sec, :yaxis2)[:range] ≈ [0.0, 3.0] && _ax(sec, :yaxis2)[:overlaying] == "y" && !haskey(_ax(sec, :yaxis), :type)
    @test _ax(sec, :yaxis2)[:showgrid] == false && !haskey(_ax(sec, :yaxis), :showgrid)      # one set of grid lines
    # Non-Cartesian cells have their own verbs; the wrong family is an error.
    m = subplots(2, 3; sync = false, specs = [Spec(kind = "scene") Spec(kind = "polar") Spec(kind = "ternary");
        Spec(kind = "geo") Spec(kind = "map") Spec()])
    update_scenes!(m; row = 1, col = 1, aspectmode = "cube")
    update_polars!(m; row = 1, col = 2, hole = 0.1)
    update_ternaries!(m; row = 1, col = 3, sum = 100)
    update_geos!(m; row = 2, col = 1, showland = true)
    update_maps!(m; row = 2, col = 2, zoom = 3)
    @test (_ax(m, :scene)[:aspectmode], _ax(m, :polar)[:hole], _ax(m, :ternary)[:sum], _ax(m, :geo)[:showland],
        _ax(m, :map)[:zoom]) == ("cube", 0.1, 100, true, 3)
    before = _json(m)
    @test _argerr(() -> update_geos!(m; row = 2, col = 2, showland = true), "is a 'map' cell, not a 'geo' cell")
    @test _argerr(() -> plot_scatter!(m, [1.0], [1.0]; row = 1, col = 2), "plot_scatter!:")
    @test _argerr(() -> xlabel!(m, "x"; row = 1, col = 2), ":polar")
    @test _argerr(() -> plot_scatter!(m, [1.0], [1.0]; row = 2, col = 3, secondary_y = true), "secondary y-axis")
    @test _json(m) == before
    # A Smith chart cell: its labels and legend stay clear of the chart next to it.
    s = subplots(1, 2; sync = false, specs = [Spec(kind = "smith") Spec()])
    add_trace!(s, scattersmith(real = [0.5, 1, 2], imag = [0.5, 0, -1], name = "S11"); row = 1, col = 1)
    plot_scatter!(s, 1:3, 1:3; row = 1, col = 2)
    title!(s, "Reflection"; row = 1, col = 1); panel_labels!(s); legend_entry!(s, "open"; row = 1, col = 1)
    boxes, _, _ = _svg_boxes(s, ("g.smithlayer", "g.legend", "g.annotation", "g.ytick text"))
    chart = only(boxes["g.smithlayer"])
    @test !any(b -> _overlap(chart, b), vcat(boxes["g.legend"], boxes["plot"], boxes["g.annotation"], boxes["g.ytick text"]))
    @test length(boxes["g.annotation"]) == 3 && length(s.plot.data) == 3
end

@testset "row/col route traces and decorations into one cell" begin
    grid3 = [i for i in 0.0:1, j in 0.0:1, k in 0.0:1]
    cases = Any[
        "xy" => [plot_scatter! => ([1, 2], [1, 2]), plot_bar! => (["a", "b"], [1, 2]), plot_histogram! => ([1.0, 2, 2],),
            plot_heatmap! => ([1.0 2; 3 4],), plot_contour! => ([1.0 2; 3 4],), plot_box! => ([1.0, 2, 3],),
            plot_quiver! => ([0.0, 1], [0.0, 1], [1.0, 1], [1.0, 1]), add_hline! => (0.5,), annotate! => (1, 1, "a")],
        "polar" => [plot_scatterpolar! => ([1.0, 2], [0.0, 90])],
        "scene" => [plot_surface! => ([1.0 2; 3 4],), plot_volume! => (grid3, grid3, grid3, grid3)],
        "geo" => [plot_scattergeo! => ([0.0, 10], [0.0, 10])],
        "map" => [plot_scattermap! => ([0.0, 10], [0.0, 10])],
        "domain" => [plot_pie! => ([1, 2],)],
        "ternary" => [plot_ternary! => ([0.2, 0.3], [0.3, 0.3], [0.5, 0.4])],
    ]
    for (kind, calls) in cases, (f, args) in calls
        sf = subplots(2, 2; sync = false, specs = [Spec() Spec(); Spec() Spec(kind = kind)])
        plot_scatter!(sf, [1, 2], [1, 4]; row = 1, col = 1)
        first_trace, before = JSON.json(sf.plot.data[1]), _json(sf)
        @test _argerr(() -> f(sf, args...; row = 9, col = 2), "$(nameof(f)):")
        @test _json(sf) == before
        f(sf, args...; row = 2, col = 2)
        @test _json(sf) != before && JSON.json(sf.plot.data[1]) == first_trace
        if kind == "xy"      # the new trace or decoration refers to the cell's axes
            new = length(sf.plot.data) > 1 ? [t.fields for t in sf.plot.data[2:end]] :
                [_lf(a) for k in (:shapes, :annotations) for a in get(_lay(sf), k, Any[])]
            @test !isempty(new) && all(t -> startswith(t[haskey(t, :xaxis) ? :xaxis : :xref], "x4"), new)
        end
    end
end

@testset "the active cell, purge! and figure-level keywords" begin
    r = subplots(2, 2; sync = false)
    plot!(r, 1:10, 1:10)
    xlabel!(r, "time"); xrange!(r, [0, 100])
    subplot!(r, 2, 2)
    plot_heatmap!(r, rand(3, 3))
    @test _text(_ax(r, :xaxis)) == "time" && _ax(r, :xaxis)[:range] == [0, 100] && !haskey(_ax(r, :xaxis4), :range)
    @test r.plot.data[2][:xaxis] == "x4" && _argerr(() -> subplot!(r, 7), "subplot!:")
    # A per-cell plot call cannot change the figure's font size.
    @test_logs (:warn, r"ignores figure-level keyword") plot_scatter!(r, 1:3, 1:3; row = 1, col = 2, fontsize = 22)
    @test !haskey(_lf(get(_lay(r), :font, Dict())), :size)
    purge!(r)
    @test isempty(r.plot.data) && !haskey(_ax(r, :xaxis), :range)
end

@testset "cells keep their own modes, axis types, colour axes and aspect" begin
    sf = subplots(1, 2; sync = false)
    plot_bar!(sf, ["Q1", "Q2"], [[1.0, 2.0], [3.0, 4.0]]; row = 1, col = 1)
    plot_histogram!(sf, [[1.0, 2, 2], [2.0, 3, 3]]; row = 1, col = 2)
    # Histograms overlay inside their own cell only.
    @test get(_lay(sf), :barmode, "group") != "overlay" && sf.plot.data[3][:offsetgroup] == sf.plot.data[4][:offsetgroup]
    @test !haskey(sf.plot.data[1].fields, :offsetgroup)
    @test_logs (:warn, r"WHOLE figure") plot_bar!(sf, ["Q1"], [[1.0], [2.0]]; barmode = "stack", row = 1, col = 1)
    # A log cell takes ranges in data units and rejects non-positive ones.
    lg = subplots(1, 2; sync = false)
    update_xaxes!(lg; row = 1, col = 2, type = "log")
    plot_scatter!(lg, [1.0, 100.0], [1.0, 2.0]; row = 1, col = 2, xrange = [1, 100])
    @test _ax(lg, :xaxis2)[:range] ≈ [0.0, 2.0] && !haskey(_ax(lg, :xaxis), :type)
    @test _argerr(() -> plot_scatter!(lg, [1.0, 2.0], [1.0, 2.0]; row = 1, col = 2, xrange = [-1, 100]), "logarithmic")
    # equalar ties a cell's y axis to its own x axis.
    eq = subplots(2, 2; sync = false)
    plot_heatmap!(eq, rand(3, 3); row = 2, col = 1, equalar = true)
    @test _ax(eq, :yaxis3)[:scaleanchor] == "x3" && !haskey(_ax(eq, :yaxis), :scaleanchor)
    # shared_coloraxis: one scale and one bar, right of both scenes.
    s3 = subplots(1, 2; sync = false, specs = [Spec(kind = "scene") Spec(kind = "scene")])
    foreach(c -> plot_surface!(s3, c .* [1.0 2; 3 4]; row = 1, col = c, shared_coloraxis = true), 1:2)
    @test all(t -> t[:coloraxis] == "coloraxis", s3.plot.data) && _lf(_ax(s3, :coloraxis)[:colorbar])[:x] > 1
end

@testset "insets" begin
    sf = subplots(1, 2; sync = false, insets = [PlotlyBase.Inset(cell = (1, 2), l = 0.5, w = 0.4, b = 0.5, h = 0.4)])
    # The inset's x and y domains as fractions of its host's.
    fractions(f, k, host) = map((f.insets[k].xkey, f.insets[k].ykey), host) do key, h
        (_dom(f, key) .- _dom(f, h)[1]) ./ _span(_dom(f, h))
    end
    @test all(fractions(sf, 1, (:xaxis2, :yaxis2)) .≈ ([0.5, 0.9], [0.5, 0.9]))
    plot_scatter!(sf, 1:3, [1, 2, 3]; legend = "host", row = 1, col = 2)
    plot_scatter!(sf, 1:3, [3, 2, 1]; legend = "inset", row = 1, col = 2, inset = 1)
    @test (sf.plot.data[2][:xaxis], sf.plot.data[2][:yaxis]) == (sf.insets[1].xref, sf.insets[1].yref)
    @test sf.plot.data[1][:legend] == sf.plot.data[2][:legend]
    k = inset!(sf, (0.1, 0.1, 0.3, 0.3); row = 1, col = 1)
    plot_heatmap!(sf, rand(3, 4); row = 1, col = 1, inset = k, colorbar_title = "\$u\$ (V)")
    update_xaxes!(sf; inset = 1, type = "log")
    @test _ax(sf, sf.insets[1].xkey)[:type] == "log" && !haskey(_ax(sf, :xaxis2), :type)
    iy, bar = _dom(sf, sf.insets[k].ykey), _bar(sf.plot.data[3])      # its bar stands level with it
    @test bar[:y] ≈ sum(iy) / 2 && bar[:len] ≈ _span(iy)
    @test _argerr(() -> update_xaxes!(sf; row = 1, col = 1, inset = 1, type = "log"), "belongs to cell (1, 2)")
    figsize!(sf, 350, 300)      # a resize keeps the inset in its place inside the host
    @test all(fractions(sf, 1, (:xaxis2, :yaxis2)) .≈ ([0.5, 0.9], [0.5, 0.9]))
    remove_inset!(sf, k)
    @test !any(a -> occursin("colorbar_title", string(get(a, :name, ""))), _annotations(sf))
    # An equal-aspect inset stays inside the plot box of an equal-aspect host.
    q = subplots(1, 1; sync = false)
    plot_heatmap!(q, rand(40, 20); equalar = true)
    k = inset!(q, (0.6, 0.6, 0.35, 0.35))
    plot_heatmap!(q, rand(10, 10); inset = k, equalar = true, showscale = false)
    figsize!(q, 400, 800)
    x, y = fractions(q, k, (:xaxis, :yaxis))
    @test y ≈ [0.6, 0.95]
    @test (x[1] > first(y) || x[1] ≈ first(y)) && (x[2] < last(y) || x[2] ≈ last(y))
    @test x[1] < x[2] && _settled(q)
end

@testset "legends: one per cell, or one for the figure" begin
    cells = subplots(1, 2; sync = false)
    foreach(c -> add_trace!(cells, scatter(x = [1, 2], y = [1, 2], name = "n$c"); row = 1, col = c), 1:2)
    @test [t[:legend] for t in cells.plot.data] == ["legend", "legend2"]
    @test _dom(cells, :xaxis2)[1] <= _ax(cells, :legend2)[:x] <= _dom(cells, :xaxis2)[2]
    # A legend stays between its cell's plot and colorbar.
    for position in (:topright, :right)
        p = subplots(1, 1; sync = false, legend_position = position)
        plot_heatmap!(p, rand(3, 3))
        plot_scatter!(p, 1:3, [1, 2, 3]; legend = "s")
        @test _dom(p, :xaxis)[1] <= _ax(p, :legend)[:x] <= _dom(p, :xaxis)[2] < _bar(p.plot.data[1])[:x]
    end
    one = subplots(1, 2; sync = false, per_subplot_legends = false, legend_position = :bottomleft,
        legend_bgcolor = "white", legend_borderwidth = 2)
    plot_scatter!(one, [1, 2], [1, 2]; row = 1, col = 2, legend = "a")
    lg = _ax(one, :legend)
    @test (lg[:bgcolor], lg[:borderwidth], lg[:xanchor], lg[:yanchor]) == ("#FFFFFF", 2, "left", "bottom")
    relayout!(one; legend = attr(x = 0.5, y = 0.5))          # a legend the user placed stays
    plot_scatter!(one, [1, 2], [2, 3]; row = 1, col = 1, legend = "b")
    @test _ax(one, :legend)[:x] == 0.5
    # The outside legend gets margin, which is given back when it moves inside.
    out = subplots(1, 2; sync = false)
    plot_scatter!(out, 1:3, [1, 2, 3]; row = 1, col = 2, legend = "a long legend entry")
    right = _margin(out, :r)
    set_legend!(out; position = :outside_right)
    @test _margin(out, :r) > right
    set_legend!(out; position = :topleft)
    @test _margin(out, :r) == right
end

# Shared-axis groups read from `matches`, as sets of axis keys.
function _groups(sf)
    groups = Dict{String,Set{Symbol}}()
    for (key, axis) in _lay(sf)
        m = match(r"^([xy])axis\d*$", String(key))
        (m === nothing || !haskey(_lf(axis), :matches)) && continue
        root = _lf(axis)[:matches]
        push!(get!(groups, root, Set([Symbol(m[1], "axis", root[2:end])])), key)
    end
    return Set(values(groups))
end

@testset "shared axes: groups per sharing mode" begin
    cells = ((1, 1), (1, 2), (2, 1), (2, 2))
    for letter in ("x", "y"), mode in (true, "rows", "columns", "all")
        sf = subplots(2, 2; sync = false, Dict(Symbol("shared_", letter, "axes") => mode)...)
        foreach(((r, c),) -> plot_scatter!(sf, 1:3, [1, 3, 2] .* r .* c; row = r, col = c), cells)
        direction = mode === true ? (letter == "x" ? "columns" : "rows") : mode
        sharing(r, c) = direction == "rows" ? r : direction == "columns" ? c : 0
        key(i) = Symbol(letter, "axis", i == 1 ? "" : i)
        want = Set(Set(key(i) for (i, cell) in enumerate(cells) if sharing(cell...) == g)
            for g in unique(sharing(cell...) for cell in cells))
        @test _groups(sf) == want
    end
    @test isempty(_groups(subplots(2, 2; sync = false)))
end

@testset "shared axes: settings on one cell act on the group" begin
    sf = subplots(2, 1; sync = false, shared_xaxes = true)
    plot_scatter!(sf, 1:10, 1:10; row = 1, col = 1, xrange = [2, 5])
    # The range lives on the group's root (the bottom axis); the upper one has no labels.
    @test _ax(sf, :xaxis2)[:range] == [2, 5] && !haskey(_ax(sf, :xaxis), :range)
    @test _ax(sf, :xaxis)[:showticklabels] == false
    xticks!(sf, [4.0, 6.0], ["a", "b"]; row = 1, col = 1)
    xlabel!(sf, "quantity"; row = 1, col = 1)
    plot_scatter!(sf, [1.0, 10.0], [1.0, 2.0]; row = 2, col = 1, xscale = "log")
    @test _ax(sf, :xaxis)[:ticktext] == _ax(sf, :xaxis2)[:ticktext] == ["a", "b"]
    @test _text(_ax(sf, :xaxis2)) == "quantity" && _text(_ax(sf, :xaxis)) === nothing
    @test _ax(sf, :xaxis)[:type] == _ax(sf, :xaxis2)[:type] == "log"
    relayout!(sf; xaxis_range = [0, 2])
    @test _ax(sf, :xaxis2)[:range] == [0, 2]
    xrange!(sf, (0.5, nothing); row = 1, col = 1)      # one-sided limits reach every member
    @test all(k -> _lf(_axget(sf, k, :autorangeoptions))[:minallowed] ≈ log10(0.5), (:xaxis, :xaxis2))
    # Figure-wide styling keeps the group and its shown title.
    set_template!(sf, "plotly_dark"); set_fonts!(sf; tick = 9); tight_layout!(sf); panel_labels!(sf)
    @test _groups(sf) == Set([Set([:xaxis, :xaxis2])]) && _text(_ax(sf, :xaxis2)) == "quantity" && _settled(sf)
    # A secondary y axis stays out of the y group.
    sy = subplots(1, 2; sync = false, shared_yaxes = true, specs = [Spec(secondary_y = true) Spec()])
    plot_scatter!(sy, 1:3, [1, 2, 3]; row = 1, col = 1)
    plot_scatter!(sy, 1:3, [10, 20, 30]; row = 1, col = 1, secondary_y = true, yscale = "log")
    @test length(only(_groups(sy))) == 2 && _axget(sy, :yaxis, :type) != "log"
end

@testset "field ranges are tight on the cell edges" begin
    p = plot_heatmap(_HX, _HY, _HZ)
    @test _clip(p, :xaxis) == (-0.25, 4.25) && _clip(p, :yaxis) == (-0.25, 2.25)
    plot_scatter!(p, [5.5], [1.0]; mode = "markers")           # data outside widens that side
    @test _clip(p, :xaxis)[1] == -0.25 && _clip(p, :xaxis)[2] > 5.5 && _clip(p, :yaxis) == (-0.25, 2.25)
    @test all(_clip(plot_heatmap([1, 10, 100], [0, 1], zeros(3, 2); xscale = "log"), :xaxis) .≈ (10^-0.5, 10^2.5))
    u = plot_heatmap(_HX, _HY, _HZ)                            # a user range wins
    xrange!(u, (1, 2))
    @test _axget(u, :xaxis, :range) == [1, 2]
    xrange!(u, nothing)
    @test _axget(u, :xaxis, :range) === nothing && _clip(u, :xaxis) == (-0.25, 4.25)
end

@testset "equal aspect: equal units, fitted size, bar beside the box" begin
    # Drawn px per data unit agree in x and y (the cell edges span 4.5 x 2.5).
    areas(f) = _svg_boxes(f)[1]["plot"]
    function equal_units(box)
        w, h = box[3] - box[1], box[4] - box[2]
        # The cells are square. Each span can lose one CSS pixel when
        # its two edges are rounded independently.
        ratio = length(_HX) / length(_HY)
        return abs(w - ratio * h) <= 1 + ratio
    end
    g = plot_heatmap(_HX, _HY, _HZ; equalar = true)
    @test equal_units(only(areas(g)))
    @test _lay(g)[:width] == 700 && _lay(g)[:height] < 500      # a wide field drops blank height
    bar, yd = _bar(g.data[1]), _dom(g, :yaxis)
    @test bar[:x] > _dom(g, :xaxis)[2] && bar[:len] ≈ _span(yd) && bar[:y] ≈ sum(yd) / 2
    tall = plot_heatmap(_HY, _HX, permutedims(_HZ); equalar = true)
    @test _lay(tall)[:height] == 500 && _lay(tall)[:width] < 700
    # An explicit size and a journal width are kept.
    figsize!(g, 400, 300)
    @test (_lay(g)[:width], _lay(g)[:height]) == (400, 300)
    @test equal_units(only(areas(g)))
    j = with_style(() -> plot_heatmap(_HX, _HY, _HZ; equalar = true, colorbar_title = "f"), :ieee)
    @test _lay(j)[:width] == journal_width(:ieee; columns = 1, units = :px)
    q = plot_scatter(1:5, 1:5)
    figsize!(q, :ieee; columns = 1)
    @test (_lay(q)[:width], _lay(q)[:height]) == (336, 252)
    figsize!(q, 89, 60; units = :mm)
    @test _lay(q)[:width] ≈ 89 / 25.4 * 96 && _lay(q)[:height] ≈ 60 / 25.4 * 96
    # Grid cells keep equal units side by side; compress = false keeps the page.
    pair(; kw...) = (sf = subplots(1, 2; sync = false, kw...);
        foreach(c -> plot_heatmap!(sf, _HX, _HY, _HZ; row = 1, col = c, equalar = true), 1:2); sf)
    sf = pair()
    a = areas(sf)
    @test length(a) == 2 && all(equal_units, a) && !_overlap(a...)
    @test _lay(sf)[:height] < get(_lay(pair(; compress = false)), :height, 500) == 500
end

@testset "colorbars sit beside their cell, or below it" begin
    two = plot_heatmap(_HX, _HY, _HZ)
    plot_contour!(two, _HX, _HY, 2 .* _HZ)
    @test 1 < _bar(two.data[1])[:x] < _bar(two.data[2])[:x]
    # An inner cell gives up width for its bar; the last column keeps it.
    plain, sf = subplots(1, 2; sync = false), subplots(1, 2; sync = false)
    foreach(c -> plot_heatmap!(sf, _HX, _HY, 1e4 .* _HZ; row = 1, col = c), 1:2)
    @test _dom(sf, :xaxis)[2] < _bar(sf.plot.data[1])[:x] < _dom(sf, :xaxis2)[1]
    @test _dom(sf, :xaxis)[2] < _dom(plain, :xaxis)[2] && _dom(sf, :xaxis2)[2] == 1
    shared_colorbar!(sf)                                        # one bar: the cell widens again
    @test _dom(sf, :xaxis)[2] ≈ _dom(plain, :xaxis)[2]
    # side = :bottom in an upper row: below its cell and above the next row.
    rows = subplots(2, 1; sync = false, vertical_spacing = 0.2)
    foreach(r -> plot_heatmap!(rows, _HX, _HY, _HZ; row = r, col = 1), 1:2)
    colorbar!(rows; row = 1, col = 1, side = :bottom, title = "bottom")
    bar = _bar(rows.plot.data[1])
    @test bar[:orientation] == "h" && _dom(rows, :yaxis2)[2] < bar[:y] < _dom(rows, :yaxis)[1]
    # A small figure still draws its bar (plotly fails on one with no length).
    f = plot_heatmap(_HX, _HY, _HZ; colorbar_title = "two<br>lines")
    figsize!(f, 300, 100)
    @test occursin("cbfill", String(savefig(f; format = "svg"))) && _settled(f)
end

@testset "panel labels" begin
    sf = subplots(2, 2; sync = false)
    foreach(k -> plot_scatter!(sf, 1:3, 1:3; row = (k + 1) ÷ 2, col = 2 - k % 2), 1:4)
    panel_labels!(sf; labels = :roman)
    panel_labels!(sf)                      # replaces them
    @test [a[:text] for a in _annotations(sf)] == ["(a)", "(b)", "(c)", "(d)"]
    label = _annotation(sf, "plotlysupply:panel_label:2:1")
    @test label[:y] ≈ _dom(sf, :yaxis3)[2] && label[:yanchor] == "bottom" && isempty(_collisions(sf))
    @test _argerr(() -> panel_labels!(sf; row = 1, col = 1), "cells")
end

@testset "nothing overlaps and nothing leaves the page" begin
    x = collect(range(0.0125, 0.0135; length = 21))
    heat() = plot_heatmap(x, collect(1.0:5.0), [sin(i / 2) * j for i in 1:21, j in 1:5];
        xlabel = "position (m)", ylabel = "amplitude (V)")
    caption!(f) = (annotate!(f, 0.5, 0.0, "Source: simulation"; coords = :figure, showarrow = false, anchor = :bottom); f)
    function bars_below(scale; height = 500, kw...)
        sf = subplots(2, 2; sync = false, width = 500, height = height, subplot_titles = ["A" "B"; "C" "D"])
        for r in 1:2, c in 1:2
            plot_heatmap!(sf, 0:0.1:2, 0:0.1:2, [scale * sin(3x) * cos(3y) for x in 0:0.1:2, y in 0:0.1:2]; row = r, col = c, equalar = true, xlabel = "x (mm)")
            colorbar!(sf; row = r, col = c, side = :bottom, title = "T (K)", kw...)
        end
        return sf
    end
    figures = Any[
        # turned tick labels over a bottom colorbar
        "turned ticks" => () -> (f = heat(); xticks!(f; angle = 90, format = ".5f"); colorbar!(f; side = :bottom, title = "level"); f),
        # categories plotly turns by itself, with a caption, at a journal width
        "categories" => () -> with_style(() -> caption!(plot_bar(["category number $k with a long name" for k in 1:6],
            collect(1.0:6.0); xlabel = "category", ylabel = "value")), :ieee),
        # two math colorbar titles side by side
        "math bar titles" => () -> with_style(:aps) do
            f = plot_heatmap(_HX, _HY, _HZ; colorbar_title = "\$|J|\$")
            plot_contour!(f, _HX, _HY, _HZ .^ 2; coloring = "lines", colorbar_title = "power density (W/m\$^2\$)")
            figsize!(f, 510, 280)
            f
        end,
        # a journal grid: titles, wrapped long labels, legends, a bar
        "journal grid" => () -> with_style(:ieee) do
            sf = subplots(2, 2; sync = false, subplot_titles = ["first" "second"; "third" "fourth"])
            plot_scatter!(sf, 1:10, 1000 .* (1:10); row = 1, col = 1, xlabel = "x", ylabel = "left y", legend = "data")
            plot_heatmap!(sf, _HX, _HY, _HZ; row = 1, col = 2, colorbar_title = "E")
            plot_scatter!(sf, 1:10, sin.(1:10); row = 2, col = 1, ylabel = "Displacement of the free end (mm)")
            plot_scatter!(sf, 1:10, cos.(1:10); row = 2, col = 2, xlabel = "normalised position along the beam (a.u.)")
            figsize!(sf, :ieee; columns = 2)
            panel_labels!(sf)
            sf
        end,
        # secondary axis offset labels past both sides of a tight style
        "offset labels" => () -> with_style(:ieee) do
            s = subplots(1, 1; sync = false, specs = fill(Spec(secondary_y = true), 1, 1))
            plot_scatter!(s, 1:10, collect(1.0:10))
            plot_scatter!(s, 1:10, 1e7 .* (1:10); secondary_y = true)
            yticks!(s; offset = 7, secondary_y = true)
            s
        end,
        # a polar figure given a long title under a tight style
        "polar title" => () -> with_style(() -> (f = plot_scatterpolar(0:10:350, ones(36));
            title!(f, "A polar pattern with a long title"); f), :ieee),
        # a long title in a font set after the figure was built
        "font change" => () -> (f = plot_scatter(1:10, sin.(1:10);
            xlabel = "temperature of the sample measured at the probe position near the inlet of the channel (K)");
            set_fonts!(f; family = "Courier New"); f),
        # column titles over a spanning cell, over panel titles and labels, and over legends
        "column titles" => () -> with_style(:default) do
            sf = subplots(2, 3; sync = false, specs = [Spec(colspan = 2) missing Spec(); Spec() Spec() Spec()], width = 720, height = 440,
                subplot_titles = ["wide" "\$\\frac{a}{b}\$" "third" "fourth" "fifth"], column_titles = ["C1", "\$\\int_0^1 f\$", "a long title of the third column"])
            foreach(((r, c),) -> plot_scatter!(sf, 1:5, (1:5) .^ r; row = r, col = c, legend = "s$c"), ((1, 1), (1, 3), (2, 1), (2, 2), (2, 3)))
            panel_labels!(sf)
            subplot_legends!(sf; position = :outside_top)
            title!(sf, "Figure title")
            sf
        end,
        # pies with small slices and their legends beside a Cartesian cell
        "pies in a grid" => () -> with_style(:default) do
            sf = subplots(2, 2; sync = false, specs = [Spec(kind = "domain") Spec(); Spec() Spec(kind = "domain")], width = 700, height = 520,
                subplot_titles = ["Losses" "Trend"; "Signal" "Share"])
            plot_pie!(sf, [50, 30, 12, 4, 2, 1, 1]; labels = ["copper", "core", "stray", "windage", "bearing", "brush", "other"], row = 1, col = 1)
            foreach(((r, c),) -> plot_scatter!(sf, 1:5, 1:5; row = r, col = c, xlabel = "time (s)", ylabel = "amplitude (V)"), ((1, 2), (2, 1)))
            plot_pie!(sf, [3, 2, 1]; labels = ["alpha", "beta", "gamma"], row = 2, col = 2)
            sf
        end,
        # powers of ten, and labels that turn, on the short bars below small fields
        "short bars below" => () -> bars_below(1e-4),
        "turned bar labels" => () -> bars_below(1.0; height = 600, ticks = -0.9:0.3:0.9),
        # the y title of a spanning cell beside the "10" at the end of its neighbour's axis
        "spanning cell" => () -> with_style(:elsevier) do
            sf = subplots(2, 2; sync = false, specs = [Spec() Spec(rowspan = 2); Spec() missing])
            foreach(r -> plot_scatter!(sf, [0.01, 0.1, 10], 1:3; row = r, col = 1, xscale = "log", xlabel = "t (s)", ylabel = "y"), 1:2)
            plot_heatmap!(sf, _HX, _HY, _HZ; row = 1, col = 2, equalar = false, ylabel = "Normalised transmitted power averaged over angles (a.u.)")
            figsize!(sf, :elsevier; columns = 2)
            sf
        end,
        "two-line math title" => () -> with_style(() -> plot_scatter(1:3, 1:3; title = "First line\nsecond \$\\frac{a}{b}\$"), :ieee),
        "texts beside a pie" => () -> (f = plot_pie([5, 3, 1]; labels = ["a", "b", "c"]);
            restyle!(f, 1; text = [["A long explanatory text of slice a", "Another long text", "short"]], textinfo = "text", textposition = "outside");
            figsize!(f, 400, 300); f),
        "names on a parallel axis" => () -> plot_parcoords([attr(label = "group", values = [1, 2, 3], tickvals = [1, 2, 3],
            ticktext = ["A very long category name", "b", "c"]), attr(label = "v", values = [3.0, 2, 1])]; width = 400, height = 300),
        "parallel coordinates" => () -> with_style(() -> plot_parcoords(["length (mm)" => [1, 2, 3], "gain (dBi)" => [3, 8, 2]]; title = "Design study"), :ieee),
    ]
    for (name, build) in figures
        fig = build()
        bad = _collisions(fig)
        isempty(bad) || @info "collisions" name bad
        @test isempty(bad)
        before = _json(fig)
        @test _settled(fig) && _json(fig) == before
    end
end

@testset "finalizing again changes nothing" begin
    # Sizes and margins whose search used to oscillate between two states.
    xs, ys = collect(1.0:20), collect(1.0:10)
    Z = [2 + sin(a / 3) * cos(b / 2) for a in xs, b in ys]
    builds = Any[
        () -> with_style(() -> (f = plot_heatmap(xs .* 1e5, ys, Z; equalar = true, xlabel = "x (mm)", ylabel = "y");
            colorbar!(f; side = :bottom, title = "normalised transmitted power through the device (a.u.)"); f), :nature),
        () -> with_style(() -> (f = plot_heatmap(xs, ys, Z; equalar = true);
            plot_contour!(f, xs, ys, Z .^ 2; coloring = "lines", colorbar_title = "\$\\psi\$"); f), :elsevier),
        () -> (f = plot_heatmap(reshape(collect(range(0.12, 0.28; length = 100)), 10, 10));
            colorbar!(f; side = :bottom, len = 0.2); f),
        # The last call moves the cells, and the place of an automatic legend is close to a limit.
        () -> let t = 0:0.5:10, u = range(0, 2.0, 8), w = range(0, 1.0, 9)
            sf = subplots(3, 2; sync = false, row_titles = ["Row 1", "Row 2", "Row 3"], x_title = "Common x", width = 542, height = 672)
            plot_scatter!(sf, t, sin.(t); row = 1, col = 1, xlabel = "\$\\theta\$ (deg)", ylabel = "Normalised transmitted power averaged over angles (a.u.)")
            plot_scatter!(sf, t, 3 .* sin.(t .+ 3); row = 1, col = 1, legend = "exact 3")
            plot_scatter!(sf, exp10.(range(-2, 2, 30)), exp10.(range(0, -1, 30)); row = 2, col = 1, xscale = "log", yscale = "log", legend = "model")
            plot_heatmap!(sf, u, w, [0.01 * sin(3i / 8) * cos(5j / 9) for i in 1:8, j in 1:9]; row = 2, col = 2, xlabel = "Bias (V)", ylabel = "Time (s)")
            plot_contour!(sf, w, w, [0.01 * sin(i / 3) * cos(5j / 9) for i in 1:9, j in 1:9]; row = 3, col = 1, xlabel = "Imaginary part of the permittivity \$\\varepsilon''(\\omega)\$")
            plot_heatmap!(sf, u, 5 .* w, [sin(3i / 8) * cos(5j / 9) for i in 1:8, j in 1:9]; row = 3, col = 2, equalar = true)
            colorbar!(sf; row = 2, col = 2, side = :bottom)
            colorbar!(sf; row = 3, col = 1, side = :bottom, title = "|E| (V/m)", title_side = :right)
            panel_labels!(sf); sf
        end,
        () -> with_style(:ieee) do
            t = 0:0.5:10
            sf = subplots(2, 4; sync = false, specs = [Spec() Spec() Spec() Spec(kind = "domain"); Spec() Spec() Spec(kind = "smith") Spec()])
            plot_scatter!(sf, t, sin.(t .+ 1); row = 1, col = 1)
            for (k, name) in enumerate(("data", "Reference solution 2", "Reference solution 3"))
                plot_scatter!(sf, t, 37.5k .* sin.(t .+ k); row = 1, col = 2, legend = name, xlabel = "Normalised power (a.u.)")
            end
            plot_pie!(sf, [3, 5, 2]; labels = ["alpha", "beta", "gamma"], row = 1, col = 4)
            plot_scatter!(sf, t, sin.(t .+ 1) ./ 100; row = 2, col = 4, xlabel = "Normalised transmitted power averaged over angles (a.u.)")
            plot_scatter!(sf, t, sin.(t .+ 2) ./ 50; row = 2, col = 4, legend = "exact 2")
            secondary_xaxis!(sf, x -> 2x .+ 1, x -> (x .- 1) ./ 2; row = 1, col = 2, title = "t (s)")
            figsize!(sf, :ieee; columns = 2)
            title!(sf, "Sample 3"; row = 1, col = 2); title!(sf, "Sample 3"; row = 2, col = 2)
            title!(sf, "Measured and simulated response of the resonator at room temperature and at 4 K")
            sf
        end,
    ]
    for build in builds
        fig = build()
        before = _json(fig)
        @test _settled(fig) && _json(fig) == before
    end
end

@testset "room for titles; user domains and margins are kept" begin
    long = "Normalised transmitted power through the split infrared channel"
    f = plot_scatter(1:10, 1:10; ylabel = long)
    figsize!(f, 336, 200)
    @test occursin("<br>", _text(_ax(f, :yaxis))) && replace(_text(_ax(f, :yaxis)), "<br>" => " ") == long
    figsize!(f, 1400, 900)
    @test _text(_ax(f, :yaxis)) == long                         # joined again when there is room
    g = subplots(1, 2; sync = false)
    foreach(c -> plot_heatmap!(g, _HZ; row = 1, col = c), 1:2)
    relayout!(g; xaxis2_domain = [0.6, 0.9], margin_r = 120)
    xlabel!(g, "x"; row = 1, col = 1); title!(g, "T"; row = 1, col = 2)
    colorbar!(g; row = 1, col = 1, side = :bottom)
    figsize!(g, :ieee; columns = 2)
    @test _dom(g, :xaxis2) == [0.6, 0.9] && _margin(g, :r) == 120 && _settled(g)
    # Decorations taller than a small figure still leave a usable plot.
    s = with_style(() -> plot_scatter(1:5, 1:5; legend = "a", ylabel = "long left title "^3,
        xlabel = "a wrapped long x title "^8), :nature)
    set_legend!(s; position = :outside_bottom)
    @test _lay(s)[:height] - _margin(s, :t) - _margin(s, :b) >= min(64, _lay(s)[:height] / 2) - 1
    # tight_layout! drops the blank margins.
    f = plot_scatter(0:10, 1:11; xlabel = "x", ylabel = "y", title = "Tight", xrange = (0, 10))
    tight_layout!(f; pad = 0)
    @test _margin(f, :t) == 0 && _lf(_lay(f)[:title])[:pad][:t] == 10 && _settled(f)
    @test _argerr(() -> tight_layout!(f; pad = -1), "pad")
end

@testset "partial layout updates and failed changes keep the user's figure" begin
    f = plot_scatter([0.0], [0.0])
    relayout!(f; xaxis_title = attr(text = "old", font = attr(color = "red")), xaxis_showgrid = false)
    xlabel!(f, "new")
    x = _ax(f, :xaxis)
    @test _text(x) == "new" && _lf(x[:title])[:font][:color] == "red" && x[:showgrid] == false
    pol = plot_scatterpolar([0.0], [1.0])
    relayout!(pol; polar = attr(radialaxis = attr(linecolor = "purple"), angularaxis = attr(rotation = 25)))
    plot_scatterpolar!(pol, [10.0], [2.0]; rrange = [0, 5])
    polar = _ax(pol, :polar)
    @test _lf(polar[:radialaxis])[:linecolor] == "purple" && _lf(polar[:angularaxis])[:rotation] == 25
    p = Plot([scatter(x = [1.0, 2.0], y = [1.0, 2.0])], Layout(xaxis = attr(domain = ["a", "b"])))
    before = _json(p)
    @test _err(() -> plot_scatter!(p, [1.0, 2.0], [3.0, 4.0])) !== nothing
    @test _json(p) == before
end

end
