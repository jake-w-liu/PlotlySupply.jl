module FiguresTests
# Small figures of the forms papers use, each under a style it once failed in: drawn,
# no text may leave the page, lie on other text or (titles) on a plot, and finalizing
# the figure again may not move anything.
include(joinpath(@__DIR__, "testutils.jl"))
using Dates

const X = 0:0.1:10
_field(nx, ny) = [sin(3i / nx) * cos(5j / ny) for i in 1:nx, j in 1:ny]
_line!(sf, i, j; kw...) = plot_scatter!(sf, X, sin.(X); row = i, col = j, xlabel = "t (s)", ylabel = "E (V/m)", kw...)
_heat!(sf, i, j; kw...) = plot_heatmap!(sf, 1:24, 1:16, _field(24, 16); row = i, col = j, xlabel = "x (mm)", ylabel = "y (mm)", kw...)
_kinds(r, c, kind) = subplots(r, c; sync = false, specs = fill(Spec(kind = kind), r, c))
function _grid(fill!, r, c; size = nothing, kw...)
    sf = subplots(r, c; sync = false, kw...)
    fill!(sf)
    size === nothing || figsize!(sf, size...)
    return sf
end
_model(fig) = PlotlySupply._plot_obj(fig isa SubplotFigure ? fig.fig : fig)

const FIGURES = [
    # colour bars
    ("two-line bar titles at the side", :default, () -> _grid(1, 2) do sf
        for j in 1:2; _heat!(sf, 1, j); colorbar!(sf; row = 1, col = j, title = "Electric field<br>(V/m)", title_side = :right); end
    end),
    ("long bar titles at the side", :ieee, () -> _grid(3, 1; size = (336, 420)) do sf
        for i in 1:3; _heat!(sf, i, 1); colorbar!(sf; row = i, col = 1, title = "Time-averaged electric field (V/m)", title_side = :right); end
    end),
    ("shared bar of contours", :default, () -> _grid(2, 2) do sf
        for i in 1:2, j in 1:2; plot_contour!(sf, 1:24, 1:16, _field(24, 16); row = i, col = j, equalar = true, xlabel = "x", ylabel = "y"); end
        shared_colorbar!(sf; title = "E (V/m)")
    end),
    ("shared bar beside a line plot", :elsevier, () -> _grid(2, 2) do sf
        _heat!(sf, 1, 1; equalar = true); _heat!(sf, 1, 2; equalar = true); _heat!(sf, 2, 1; equalar = true); _line!(sf, 2, 2)
        shared_colorbar!(sf; title = "E (V/m)")
    end),
    ("bottom bar and caption", :default, () -> begin
        f = plot_heatmap(1:24, 1:16, _field(24, 16); xlabel = "x (mm)", ylabel = "y (mm)")
        colorbar!(f; side = :bottom, title = "E (V/m)")
        annotate!(f, 0.5, 0, "Figure 1: field of the first mode."; coords = :figure, showarrow = false)
        f
    end),
    ("bottom bar with its title at the side", :ieee, () -> begin
        f = plot_heatmap(1:18, 1:29, _field(18, 29); xlabel = "x", ylabel = "y")
        colorbar!(f; side = :bottom, title = "Temperature (K)", title_side = :right)
        f
    end),
    ("bar title and legend", :default, () -> begin
        f = plot_heatmap(1:24, 1:16, _field(24, 16); colorbar_title = "Electric field strength (V/m)")
        plot_scatter!(f, 1:24, 8 .+ 4 .* sin.(1:24); legend = "contour of the core")
        set_legend!(f; position = :outside_right)
        f
    end),
    # titles
    ("long math panel titles", :default, () -> _grid(1, 3) do sf
        for j in 1:3; _line!(sf, 1, j); title!(sf, raw"Reflection at normal incidence for $\varepsilon_r = 2$"; row = 1, col = j); end
    end),
    ("row titles", :default, () -> _grid(sf -> foreach(i -> _line!(sf, i, 1), 1:3), 3, 1; size = (700, 480),
        row_titles = ["Low temperature phase", raw"Intermediate phase at $T = 300$ K", "High temperature phase"])),
    ("axis titles with markup", :default, () -> _grid(2, 1; size = (700, 300)) do sf
        for i in 1:2; plot_scatter!(sf, X, sin.(X); row = i, col = 1, xlabel = "x", ylabel = "Current density (A/cm<sup>2</sup>)"); end
    end),
    ("long x title beside a tall legend", :default, () -> begin
        f = plot_scatter(X, sin.(X); xlabel = "Normalised transmitted power averaged over angles (a.u.)", ylabel = "y", legend = "Reference solution 1")
        for k in 2:12; plot_scatter!(f, X, k .* sin.(X); legend = "Reference solution $k"); end
        set_legend!(f; position = :outside_right); figsize!(f, 520, 300)
        f
    end),
    ("axis title without tick labels", :nature, () -> begin
        f = plot_scatter(X, sin.(X); xlabel = "Wavelength (nm)", ylabel = "Intensity (arb. units)")
        yticks!(f, Float64[])
        f
    end),
    # tick labels
    ("numbers, boxes and error bars", :default, () -> _grid(1, 3) do sf
        _line!(sf, 1, 1)
        plot_bar!(sf, ["A", "B", "C"], [1e5, 3e5, 2e5]; row = 1, col = 2, ylabel = "Force (N)")
        plot_scatter!(sf, 1:9, 1.234e-4 .* (1:9); error_y = fill(1e-5, 9), row = 1, col = 3, ylabel = "Strain")
    end),
    ("names on the y axis", :default, () -> _grid(1, 2) do sf
        _line!(sf, 1, 1)
        plot_bar!(sf, [3, 5, 2], ["Transmission", "Reflection", "Absorption"]; orientation = "h", row = 1, col = 2, ylabel = "Channel")
    end),
    ("dates in two lines above a title", :default, () -> _grid(2, 1) do sf
        for i in 1:2; plot_scatter!(sf, DateTime(2024, 1, 1) .+ Hour.(0:6:240), sin.(1:41); row = i, col = 1, xlabel = "Date", ylabel = "y"); end
        title!(sf, "Second panel"; row = 2, col = 1)
    end),
    ("fractions as tick labels", :aps, () -> begin
        f = plot_scatter(0:0.1:3.2, sin.(0:0.1:3.2); xlabel = raw"$\theta$", ylabel = "y")
        xticks!(f, [0, pi / 2, pi], ["0", raw"$\dfrac{\pi}{2}$", raw"$\pi$"])
        f
    end),
    ("offset text above a panel with a label", :ieee, () -> _grid(1, 2) do sf
        for j in 1:2; plot_scatter!(sf, X, 1e-5 .* X; row = 1, col = j, xlabel = "Position along the waveguide (mm)", ylabel = "Loss"); yticks!(sf; offset = :auto, row = 1, col = j); end
        panel_labels!(sf)
    end),
    ("offset text of a long x axis", :aps, () -> begin
        f = plot_scatter(1e6 .* X, sin.(X); xlabel = "Frequency of the exciting plane wave in the vacuum (Hz)", ylabel = "E")
        xticks!(f; offset = :auto)
        f
    end),
    # legends, labels
    ("figure legend below an x title", :default, () -> _grid(1, 2; x_title = "Frequency (GHz)") do sf
        for j in 1:2; _line!(sf, 1, j; legend = "model $j"); end
        set_legend!(sf; position = :outside_bottom)
    end),
    ("panel labels above a figure legend", :default, () -> _grid(1, 2) do sf
        for j in 1:2; _line!(sf, 1, j; legend = "model $j"); end
        panel_labels!(sf; position = :bottomright); set_legend!(sf; position = :outside_bottom)
    end),
    ("legend above a cell resized last", :ieee, () -> _grid(1, 2; size = (380, 200)) do sf
        for j in 1:2, k in 1:3; plot_scatter!(sf, X, k .* sin.(X); row = 1, col = j, legend = "sample $k"); end
        for j in 1:2; set_legend!(sf; row = 1, col = j, position = :outside_top, ncols = 3); end
    end),
    # discs, triangles, gauges
    ("polar cells", :elsevier, () -> begin
        sf = _kinds(1, 2, "polar")
        for j in 1:2; plot_scatterpolar!(sf, 0:5:360, 1 .+ cosd.(0:5:360); row = 1, col = j); title!(sf, "Pattern $j"; row = 1, col = j); end
        sf
    end),
    ("small polar cells", :elsevier, () -> begin
        sf = _kinds(2, 2, "polar")
        for i in 1:2, j in 1:2; plot_scatterpolar!(sf, 0:5:360, 30 .* (1 .+ cosd.(0:5:360)); row = i, col = j); end
        sf
    end),
    ("ternary cells", :default, () -> begin
        sf = _kinds(1, 2, "ternary")
        for j in 1:2
            plot_ternary!(sf, [0.2, 0.5, 0.3], [0.3, 0.2, 0.5], [0.5, 0.3, 0.2]; row = 1, col = j, alabel = "Clay (%)", blabel = "Silt (%)", clabel = "Sand (%)")
            title!(sf, "Mixture $j"; row = 1, col = j)
        end
        sf
    end),
    ("bullet gauge", :ieee, () -> plot_indicator(270; reference = 200, gauge_range = (0, 300), gauge_shape = "bullet", title = "Load")),
    # equal aspect
    ("equal aspect with a second x axis", :default, () -> begin
        f = plot_heatmap(1:20, 1:20, _field(20, 20); equalar = true, xlabel = "x")
        secondary_xaxis!(f, v -> 2v, v -> v / 2; title = "2x")
        f
    end),
    ("common title beside a field, resized last", :default, () -> _grid(1, 2; size = (700, 500), y_title = "Common title") do sf
        _line!(sf, 1, 1); _heat!(sf, 1, 2; equalar = true)
    end),
    # The room for "18" shortens the axis, which is then labelled every 5.
    ("last tick label at the page edge", :default, () -> begin
        source = read(joinpath(pkgdir(PlotlySupply), "docs", "gallery", "block_diagram.jl"), String)
        scope = Module(:BlockDiagram)
        Base.include_string(scope, replace(source, r"^savefig\(.*$"m => ""))
        Base.invokelatest(getfield, scope, :fig)
    end),
]

@testset "$name ($style)" for (name, style, build) in FIGURES
    fig = with_style(build, style)
    @test isempty(_collisions(fig))
    PlotlySupply._finalize_figure!(fig)
    before = PlotlyBase.JSON.json(_model(fig).layout)
    PlotlySupply._finalize_figure!(fig)
    @test PlotlyBase.JSON.json(_model(fig).layout) == before
end

@testset "marks and frames where they belong" begin
    boxes(f, selectors...) = _svg_boxes(f, collect(selectors))[1]
    layout(f) = _model(f).layout
    # The colours of a horizontal bar fill its frame, with the title in front too.
    f = with_style(FIGURES[findfirst(t -> startswith(t[1], "bottom bar with"), FIGURES)][3], :ieee)
    b = boxes(f, "rect.cbfill", "rect.cboutline")
    @test only(b["rect.cbfill"]) == only(b["rect.cboutline"])
    # A second histogram stands beside the first one, and the bars fill their bins.
    f = plot_histogram([0.1, 0.3, 0.5, 0.7, 0.9]; bins = (0, 1, 0.2), xrange = (0, 1))
    bars, plot = boxes(f, "g.point path")["g.point path"], only(boxes(f)["plot"])
    @test (bars[1][1], bars[end][3]) == (plot[1], plot[3])
    plot_histogram!(f, [0.1, 0.3, 0.5, 0.7, 0.9]; bins = (0, 1, 0.2))
    bars = boxes(f, "g.point path")["g.point path"]
    @test length(bars) == 10 && !any(_overlap(bars[i], bars[j]) for i in 1:10 for j in i+1:10)
    # Nothing to draw, a cell with a curve on the second y axis only, an image with free axes.
    for f in (plot_scatter(Float64[], Float64[]; equalar = true), plot_image(rand(20, 30, 3); extent = (0, 800, 0, 1), equalar = false))
        b, width, height = _svg_boxes(f, String[])
        left, top, right, bottom = only(b["plot"])
        # Each dimension gives more space to data than to both margins combined.
        @test right - left > left + (width - right)
        @test bottom - top > top + (height - bottom)
    end
    sf = subplots(2, 1; sync = false, specs = reshape([Spec(secondary_y = true), Spec()], 2, 1))
    plot_scatter!(sf, X, cos.(X); row = 1, col = 1, secondary_y = true)
    plot_scatter!(sf, X, X; row = 2, col = 1)
    @test maximum(p -> p[4], boxes(sf)["plot"][1:1]) < minimum(p -> p[2], boxes(sf)["plot"][2:2])
    # The links of a Sankey diagram end at its nodes, not at a picture of its animation.
    f = with_style(() -> plot_sankey([1, 1, 2], [3, 4, 4], [5, 3, 4]; label = ["A", "B", "C", "D"], title = "Flow"), :ieee)
    b = boxes(f, "path.sankey-link", "rect.node-rect")
    ends(k, pick, side) = pick(box -> box[side], b[k])
    @test ends("path.sankey-link", minimum, 2) ≈ ends("rect.node-rect", minimum, 2) atol = 1
    @test ends("path.sankey-link", maximum, 4) ≈ ends("rect.node-rect", maximum, 4) atol = 1
    # Panels of a row break the same axis title alike; one power of ten for all labels.
    sf = with_style(FIGURES[findfirst(t -> startswith(t[1], "offset text above"), FIGURES)][3], :ieee)
    PlotlySupply._finalize_figure!(sf)
    @test layout(sf)[:xaxis][:title][:text] == layout(sf)[:xaxis2][:title][:text]
    @test "0.4" in layout(sf)[:yaxis][:ticktext] && any(a -> occursin("10^{-4}", a[:text]), layout(sf)[:annotations])
    # The powers of ten of two y axes: above the numbers of an x axis on top, on the page, and
    # beside a panel label without a row of their own.
    f = with_style(:nature) do
        f = plot_scatter(X, 1e-5 .* X; ylabel = "E")
        plot_scatter!(f, X, 1e6 .* X; secondary_y = true)
        foreach(s -> yticks!(f; offset = :auto, secondary_y = s), (false, true))
        secondary_xaxis!(f, z -> 2z, z -> z / 2)
        f
    end
    b, W, _ = _svg_boxes(f, ["g.annotation", "g.x2tick text"])
    @test length(b["g.annotation"]) == 2 && maximum(x -> x[4], b["g.annotation"]) <= minimum(x -> x[2], b["g.x2tick text"]) + 1
    @test all(x -> x[1] >= -1 && x[3] <= W + 1, b["g.annotation"])
    tops = map((false, true)) do power
        sf = with_style(:ieee) do
            _grid(1, 2) do sf
                for j in 1:2; plot_scatter!(sf, X, 1e-5 .* X; row = 1, col = j); power && yticks!(sf; offset = :auto, row = 1, col = j); end
                panel_labels!(sf)
            end
        end
        minimum(x -> x[2], _svg_boxes(sf)[1]["plot"])
    end
    @test tops[1] ≈ tops[2] atol = 1
    # Notes and error bars: an arrow head, the ink of the style.
    f = with_style(() -> plot_bar(["a", "b"], [1, 2]; error_y = [0.1, 0.1]), :aps)
    annotate!(f, 0, 1, "n"; ax = 20, ay = -20)
    a = only(layout(f)[:annotations])
    @test (a[:arrowhead], a[:arrowcolor], _model(f).data[1][:error_y][:color]) == (1, "#000000", "#000000")
    # The texts of bars keep off the error bars, inside and outside, and stay in the plot.
    for position in ("", "outside"), o in ("v", "h")
        err = o == "v" ? (; error_y = [2, 3]) : (; error_x = [2, 3])
        x, y = o == "v" ? (["a", "b"], [10, 14]) : ([10, 14], ["a", "b"])
        b = boxes(plot_bar(x, y; text = ["10", "14"], textposition = position, orientation = o, err...), "text.bartext", "g.errorbar path")
        @test length(b["text.bartext"]) == 2 && !any(_overlap(t, e, 0) for t in b["text.bartext"], e in b["g.errorbar path"])
        plot = only(b["plot"])
        @test all(t -> t[2] >= plot[2] && t[3] <= plot[3], b["text.bartext"])
    end
    # An automatic legend moves off the curve that a new view brings under it.
    f = plot_scatter(0:0.1:10, 0:0.1:10; legend = "a")
    before = layout(f)[:legend][:xanchor]
    xrange!(f, (0, 5))
    @test (before, layout(f)[:legend][:xanchor]) == ("left", "right")
    # In whatever way the view changes, but not when it was placed by hand, in copies too.
    hump(; kw...) = plot_scatter(1:10, exp.(-((1:10) .- 7) .^ 2); legend = "hump", width = 560, height = 400, kw...)
    exported(f) = PlotlySupply._finalize_export_copy(f, (width = 560, height = 400)).layout[:legend][:xanchor]
    for view! in (f -> xrange!(f, (5, 7)), f -> relayout!(f; xaxis_range = [5, 7]), f -> update_xaxes!(f; range = [5, 7])), copied in (identity, copy, deepcopy)
        f = copied(hump()); view!(f)
        g = hump(); set_legend!(g; position = :topright); g = copied(g); view!(g)
        @test (exported(hump()), exported(f), exported(g)) == ("right", "left", "right")
    end
    # Where nothing is free it goes beside the plot and stays there.
    for (width, height) in ((500, 400), (560, 420))
        f = plot_bar(1:10, 5 .* (1:10); legend = "measured data", width, height)
        yrange!(f, (0, 3))
        places = [(grid!(f); layout(f)[:legend][:x]) for _ in 1:3]
        @test all(>(1), places) && allequal(places)
    end
    # So does a curve over a field, a reference line beyond the data, and another export size.
    f = plot_heatmap(X, X, _field(101, 101)); plot_scatter!(f, X, X; legend = "path")
    @test layout(f)[:legend][:xanchor] == "left"
    f = plot_scatter(X, 10 .* exp.(-X ./ 3); legend = "signal", width = 380, height = 280); vline!(f, 11)
    @test layout(f)[:legend][:xanchor] == "left"
    f = plot_bar(1:5, [[5, 4, 3, 2, 1.0], [5, 4, 3, 2, 1.0]]; legend = ["first series", "second series"], width = 900, height = 600)
    page = PlotlySupply._finalize_export_copy(f, (width = 300, height = 200)).layout
    figsize!(f, 300, 200)
    @test [page[:legend][k] for k in (:x, :y)] == [layout(f)[:legend][k] for k in (:x, :y)]
    # The labels of small slices stand between the pie and the title.
    f = plot_pie([95, 1, 1, 1, 2]; labels = string.('a':'e'), title = "Energy mix", width = 380, height = 280)
    b = boxes(f, "g.slicetext", "g.g-gtitle")
    @test minimum(t -> t[2], b["g.slicetext"]) > only(b["g.g-gtitle"])[4]
end

@testset "an export and the order of the calls move nothing" begin
    layout(f) = _model(f).layout
    build(first) = with_style(:ieee) do
        sf = subplots(4, 2; sync = false)
        first && figsize!(sf, 688, 760)
        for i in 1:4, j in 1:2; _heat!(sf, i, j; equalar = true, colorbar_title = "|E| (V/m)"); title!(sf, "Case $i$j"; row = i, col = j); end
        first || figsize!(sf, 688, 760)
        sf
    end
    a, b = layout(build(true)), layout(build(false))
    @test all(k -> isapprox(a[:margin][k], b[:margin][k]; atol = 1), (:l, :r, :t, :b))
    # Compare paper fractions in the same CSS pixels as the margins.
    paper = a[:height] - a[:margin][:t] - a[:margin][:b]
    @test length(a[:annotations]) == length(b[:annotations])
    @test all(abs(s[:y] - t[:y]) * paper <= 1 for (s, t) in zip(a[:annotations], b[:annotations]))
    sf = _grid(sf -> foreach(i -> _line!(sf, i, 1; ylabel = "a long axis title that needs two lines"), 1:3), 3, 1; size = (336, 420))
    page = PlotlySupply._finalize_export_copy(_model(sf), (width = 336, height = 420)).layout
    @test page[:margin] == layout(sf)[:margin]
end

@testset "state that must not leak or stay behind" begin
    layout(f) = _model(f).layout
    # A TeX macro of one figure does not change the next one.
    vec() = savefig(plot_scatter(1:2, 1:2; title = raw"$\vec{E}$"); format = "svg")
    first = vec()
    savefig(plot_scatter(1:2, 1:2; title = raw"$\renewcommand{\vec}[1]{\mathbf{#1}}\vec{E}$"); format = "svg")
    @test vec() == first
    f = plot_scatter(X, 1e7 .* X); yticks!(f; offset = :auto); spines!(f; left = (0, 1e7)); axis_off!(f)
    @test isempty(get(layout(f), :annotations, [])) && isempty(get(layout(f), :shapes, []))
    f = plot_scatter(1:5, 1:5); spines!(f; bottom = (2, 4)); set_template!(f, "plotly_dark")
    @test all(s -> s[:line][:color] == "#f2f5fa", layout(f)[:shapes])
    # A later map call wins over an old `mapbox` entry.
    f = plot_scattermap([1.0], [2.0]; style = "white-bg"); relayout!(f; mapbox = attr(zoom = 3)); update_maps!(f; zoom = 7)
    @test layout(f)[:map][:zoom] == 7
    # Unnamed traces get no legend "trace 0".
    f = plot_waterfall(["a", "b"], [1, 2]); plot_waterfall!(f, ["a", "b"], [2, 1])
    @test all(t -> t[:showlegend] == false, _model(f).data)
    @test_throws ArgumentError axis_equal!(plot_scatter([1.0, 10], [1.0, 2]; xscale = "log"))
    @test log_ticks(1.0f-3, 1.0f1) == exp10.(-3:1)
    # Too little height for the labels between the panels is reported.
    sf = _grid(sf -> foreach(i -> _line!(sf, i, 1), 1:4), 4, 1; size = (400, 180))
    @test_logs (:warn, r"too small") match_mode = :any savefig(sf; format = "svg")
end

@testset "calls on one cell of a grid" begin
    fields(sf) = _model(sf).layout.fields
    curves(n; kw...) = _grid(sf -> foreach(j -> plot_scatter!(sf, 1:9, 1:9; row = 1, col = j, legend = "c$j"), 1:n), 1, n; kw...)
    legend_of(sf, name) = only(t[:legend] for t in _model(sf).data if t[:name] == name)
    # A legend stays with its cell when traces are deleted, inserted or drawn again.
    sf = curves(3)
    for j in 1:3; set_legend!(sf; row = 1, col = j, title = "T$j", position = :bottomright); end
    boxes() = [(b[:title][:text], b[:x], b[:y], b[:xanchor], b[:yanchor]) for b in (fields(sf)[k] for k in (:legend, :legend2, :legend3))]
    placed = boxes()
    deletetraces!(sf, 1)
    addtraces!(sf, 1, scatter(x = 1:9, y = 9:-1:1, name = "front"); row = 1, col = 3)
    plot_scatter!(sf, 1:9, 1:9; row = 1, col = 1, legend = "again")
    @test legend_of.(Ref(sf), ["again", "c2", "c3", "front"]) == ["legend", "legend2", "legend3", "legend3"]
    @test boxes() == placed && first.(placed) == ["T1", "T2", "T3"]
    # A new scale converts the limits and notes of the cell, or refuses them, as on one plot.
    sf = curves(2)
    yrange!(sf, (nothing, 1000); row = 1, col = 2); annotate!(sf, 5, 100, "note"; row = 1, col = 2)
    @test_throws ArgumentError (yrange!(sf, (0, nothing); row = 1, col = 1); plot_scatter!(sf, 1:9, 1:9; row = 1, col = 1, yscale = "log"))
    plot_scatter!(sf, 1:9, 1:9; row = 1, col = 2, yscale = "log")
    @test fields(sf)[:yaxis2][:autorangeoptions][:maxallowed] ≈ 3 && only(fields(sf)[:annotations])[:y] ≈ 2
    # A one-sided limit counts all data and the equal aspect of the cell.
    sf = curves(2); axis_equal!(sf; row = 1, col = 2)
    plot_scatter!(sf, 1:3, [0.1, 0.2, 0.3]; row = 1, col = 1, yrange = (1, nothing))
    plot_scatter!(sf, 1:3, 1:3; row = 1, col = 2, yrange = (1, nothing))
    @test fields(sf)[:yaxis][:autorangeoptions][:minallowed] == 1 && fields(sf)[:yaxis2][:range][1] == 1
    # Every column has tick labels, also above an empty cell.
    sf = subplots(2, 2; sync = false, shared_xaxes = "all", specs = [Spec() Spec(); Spec() missing])
    @test [get(fields(sf)[k], :showticklabels, true) for k in (:xaxis, :xaxis2, :xaxis3)] == [false, true, true]
end

end
