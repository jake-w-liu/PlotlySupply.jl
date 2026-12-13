# Documentation examples (README, CHANGELOG, docs/src, docstrings, the gallery)
# run on the current code, the values the docs state (journal presets, colour
# scales) hold, and the reference-shape mutators (hline! ... slope_triangle!)
# draw what they promise. Nothing is rendered: `savefig` calls in examples are
# replaced by a stand-in that writes an empty file.

isdefined(@__MODULE__, :_PLOTLYSUPPLY_TESTUTILS) || include("testutils.jl")
using Test, PlotlySupply

const _DOCS_ROOT = normpath(joinpath(@__DIR__, ".."))
const _DOCS_SRC = joinpath(_DOCS_ROOT, "docs", "src")
_docs_read(rel) = replace(read(joinpath(_DOCS_ROOT, rel), String), "\r\n" => "\n")

# ```julia blocks of a Markdown file as (line of first code line, code).
function _docs_blocks(rel)
    lines = split(_docs_read(rel), '\n')
    blocks = Tuple{Int,String}[]
    i = 1
    while i <= length(lines)
        if occursin(r"^```julia\s*$", lines[i])
            j = i + 1
            while j <= length(lines) && !occursin(r"^```\s*$", lines[j])
                j += 1
            end
            j > length(lines) && error("$rel:$i: unterminated ```julia block")
            push!(blocks, (i + 1, join(lines[i+1:j-1], '\n')))
            i = j + 1
        else
            i += 1
        end
    end
    return blocks
end

# `# fragment` blocks (windows, package installs, placeholders) are not run.
_docs_is_fragment(code) = occursin(r"^\s*#\s*fragment\b", code)

# Stand-in for savefig: writes an empty file per path, returns what savefig would.
function _docs_dry_savefig(args...; kwargs...)
    for a in args
        a isa AbstractString && write(a, "")
        a isa AbstractVector{<:AbstractString} && foreach(p -> write(p, ""), a)
    end
    paths = filter(a -> a isa Union{AbstractString,AbstractVector{<:AbstractString}}, collect(args))
    return isempty(paths) ? UInt8[] : first(paths)
end

function _docs_module()
    mod = Module(gensym(:DocsExample))
    Core.eval(mod, :(using PlotlySupply))
    Core.eval(mod, :(_docs_savefig = $(_docs_dry_savefig)))
    return mod
end

# Evaluate a block with savefig replaced and the file's own line numbers in errors.
function _docs_eval(mod, code; file = "docs", line = 1)
    src = replace(code, r"(?<![\w.])savefig\(" => "_docs_savefig(")
    Base.include_string(mod, "\n"^(line - 1) * src, file)
    return true
end

function _docs_reset_defaults()
    set_default_style!(:default)
    set_default_mathtext!()
    set_default_template!()
    set_default_legend_position!()
end

# Runs `f` inside a temporary directory with package defaults reset around it.
function _docs_sandbox(f)
    _docs_reset_defaults()
    try
        mktempdir(dir -> cd(f, dir))
    finally
        _docs_reset_defaults()
    end
end

_docs_files() = ["README.md", "CHANGELOG.md",
    [joinpath("docs", "src", n) for n in sort!(readdir(_DOCS_SRC)) if endswith(n, ".md")]...]

@testset "documentation examples run" begin
    for rel in _docs_files()
        blocks = filter(b -> !_docs_is_fragment(b[2]), _docs_blocks(rel))
        isempty(blocks) && continue
        @testset "$rel" begin
            mod = _docs_module()
            _docs_sandbox() do
                for (line, code) in blocks
                    @test _docs_eval(mod, code; file = rel, line = line)
                end
            end
        end
    end
end

# Exported names whose docstring PlotlySupply itself attaches.
function _docs_own_names()
    meta = Base.Docs.meta(PlotlySupply)
    return sort!([n for n in names(PlotlySupply) if n !== :PlotlySupply &&
        haskey(meta, Base.Docs.Binding(PlotlySupply, n))])
end

# A docstring block that would open a window is never run by the suite.
const _DOCS_WINDOW_CODE = r"show\s*=\s*true|display\(|sync\s*=\s*true|to_syncplot|(?<![A-Za-z_])subplots\((?![^)]*sync\s*=\s*false)"

@testset "docstring examples run" begin
    meta = Base.Docs.meta(PlotlySupply)
    _docs_sandbox() do
        for name in _docs_own_names(), doc in values(meta[Base.Docs.Binding(PlotlySupply, name)].docs)
            text = join(string.(doc.text))
            for m in eachmatch(r"(?ms)^\s*```(?:julia|jldoctest)[^\n]*\n(.*?)^\s*```", text)
                code = String(m.captures[1])
                (_docs_is_fragment(code) || occursin(_DOCS_WINDOW_CODE, code)) && continue
                @testset "$name" begin
                    _docs_reset_defaults()
                    @test _docs_eval(_docs_module(), code; file = "docstring of $name")
                end
            end
        end
    end
end

# The gallery dry run builds every gallery figure (minutes of compile time), so
# it runs only when PLOTLYSUPPLY_TEST_GALLERY=1 (set by CI).
get(ENV, "PLOTLYSUPPLY_TEST_GALLERY", "") == "1" && @testset "gallery scripts run (dry run)" begin
    gallery = joinpath(_DOCS_ROOT, "docs", "gallery")
    runner = Module(:_GalleryRunner)
    Base.include(runner, joinpath(gallery, "runall.jl"))
    scripts = sort!(filter(f -> endswith(f, ".jl") && f != "runall.jl", readdir(gallery)))
    args0 = copy(ARGS)
    mktempdir() do out
        status = Base.invokelatest(runner.run_gallery, String[out]; render = false)
        @test status == 0
        @test sort(filter(endswith(".png"), readdir(out))) == [f[1:end-3] * ".png" for f in scripts]
        # A finished figure is settled: finalizing it again (as savefig does) changes nothing.
        @test all(((name, fig),) -> !PlotlySupply._finalize_figure!(fig), runner.DRY_FIGURES)
    end
    @test ARGS == args0
end

@testset "matplotlib archetype table runs" begin
    text = _docs_read("docs/src/matplotlib.md")
    section = text[first(findfirst("## Figure archetypes from real projects", text)):end]
    data = match(r"(?s)```julia\n(.*?)\n```", section).captures[1]
    rows = String[]
    for line in split(section, '\n')
        startswith(line, "| ") || continue
        cells = split(line, r"(?<!\\)\|")
        length(cells) >= 4 || continue
        cell = strip(cells[3])
        (startswith(cell, "`") && endswith(cell, "`")) && push!(rows, replace(cell[2:end-1], "\\|" => "|"))
    end
    @test length(rows) >= 40
    _docs_sandbox() do
        for code in rows
            mod = _docs_module()
            @test _docs_eval(mod, data) && _docs_eval(mod, code; file = "matplotlib.md: $code")
        end
    end
end

@testset "showcase and papers examples build the stated figures" begin
    # README subplots showcase: axis helpers hit the active cell, colorbars sit by their cells.
    showcase = only(filter(b -> occursin("legend = \"run A\"", b[2]), _docs_blocks("README.md")))
    mod = _docs_module()
    _docs_sandbox(() -> _docs_eval(mod, showcase[2]))
    sf = Base.invokelatest(getfield, mod, :sf)
    lay = sf.fig.layout
    @test lay[:xaxis][:title][:text] == "time" && lay[:yaxis][:title][:text] == "value"
    @test lay[:xaxis][:range] == [0, 100]
    @test get(lay[:xaxis4], :title, nothing) === nothing
    cb(type) = only(filter(t -> t[:type] == type, sf.fig.data))[:colorbar][:x]
    @test cb("contour") < cb("heatmap")

    # papers.md: figure widths are the journals' column widths.
    mod = _docs_module()
    _docs_sandbox() do
        for (line, code) in _docs_blocks("docs/src/papers.md")
            _docs_is_fragment(code) || _docs_eval(mod, code; file = "papers.md", line = line)
        end
    end
    fig(name) = Base.invokelatest(getfield, mod, name)
    @test fig(:fig_conv).fig.layout[:width] ≈ journal_width(:ieee; columns = 2, units = :px)
    @test fig(:fig_fields).fig.layout[:width] ≈ journal_width(:aps; columns = 2, units = :px)
    @test fig(:fig_surf).fig.layout[:width] ≈ journal_width(:nature; columns = 2, units = :px)
    @test fig(:fig_schem).layout[:width] ≈ journal_width(:ieee; units = :px)
end

@testset "journal presets" begin
    for (j, c, w, u) in ((:ieee, 1, 3.5, :in), (:ieee, 2, 7.16, :in), (:aps, 1, 8.6, :cm), (:aps, 2, 17.2, :cm),
            (:nature, 1, 89, :mm), (:nature, 2, 183, :mm), (:elsevier, 1, 90, :mm), (:elsevier, 1.5, 140, :mm),
            (:elsevier, 2, 190, :mm), (:springer, 1, 84, :mm), (:springer, 1.5, 129, :mm),
            (:springer, 2, 174, :mm), (:aip, 1, 3.37, :in), (:aip, 2, 6.69, :in))
        @test journal_width(j; columns = c, units = u) ≈ w
    end
    # Font sizes in pt; style sizes are CSS px (1 px = 0.75 pt).
    for (j, size_pt, ticks) in ((:ieee, 8, "inside"), (:aps, 9, "inside"), (:nature, 7, "outside"),
            (:elsevier, 9, "outside"), (:springer, 8, "outside"), (:aip, 8, "inside"))
        st = with_style(get_default_style, j)
        @test all(s -> s * 0.75 ≈ size_pt, (st.fontsize, st.tick_fontsize, st.label_fontsize, st.legend_fontsize))
        @test all(isapprox.((st.linewidth, st.axis_linewidth, st.tick_length) .* 0.75, (1, 0.75, 3.5)))
        @test st.ticks == ticks && st.cycle === :dash_symbol && st.aspect == 0.75
        @test st.colorway == PlotlySupply.COLOR_CYCLES[:okabe_ito]
        @test st.width ≈ journal_width(j; units = :px)
    end
    @test PlotlySupply.COLOR_CYCLES[:okabe_ito][1] == "#0072B2"
    @test_throws ArgumentError journal_width(:optica)
    fig = plot_scatter(1:3, 1:3)
    @test_throws ArgumentError figsize!(fig, :nature; height = 200, units = :mm)   # over the journal's max height
    @test_throws ArgumentError figsize!(fig, :aip; height = 9, units = :in)
    figsize!(fig, :nature; columns = 2, height = 6, units = :cm)
    @test fig.layout[:width] ≈ 183 * 96 / 25.4 && fig.layout[:height] ≈ 60 * 96 / 25.4
end

@testset "colour scale orientation" begin
    for (name, low, high) in (("Greys", "#FFFFFF", "#000000"), ("Blues", "#F7FBFF", "#08306B"),
            ("Greens", "#F7FCF5", "#00441B"), ("YlGnBu", "#FFFFD9", "#081D58"),
            ("YlOrRd", "#FFFFCC", "#800026"), ("RdBu", "#67001F", "#053061"))
        stops = colormap(name)
        @test (stops[1][2], stops[end][2]) == (low, high)
        @test colormap(name * "_r")[1][2] == high
    end
    fig = plot_heatmap(randn(4, 3); colorscale = [(0, "rgb(0,0,0)"), (1, "rgb(255,255,255)")])
    @test fig.data[1][:colorscale][1][2] in ("rgb(0,0,0)", "#000000")
    # Matrices are U[ix, iy]: plotly gets the transpose (rows along y).
    U = [10xi + yj for xi in 1:3, yj in 1:2]
    @test Matrix(only(plot_heatmap(1:3, 1:2, U).data)[:z]) == [11 21 31; 12 22 32]
    @test_throws ArgumentError plot_heatmap(1:3, 1:2, permutedims(U))
end

@testset "documented behaviours" begin
    # One-sided limits.
    fig = plot_scatter(1:10, (1:10) .^ 2)
    yrange!(fig, (0, nothing))
    @test fig.layout[:yaxis][:autorange] === true && fig.layout[:yaxis][:autorangeoptions][:minallowed] == 0
    xrange!(fig, (nothing, 12))
    @test fig.layout[:xaxis][:autorangeoptions][:maxallowed] == 12
    @test_throws ArgumentError yrange!(fig, (nothing, 0))   # beyond all data
    @test_throws ArgumentError yrange!(fig, (1, 1))
    yrange!(fig, nothing)
    @test fig.layout[:yaxis][:autorange] === true && !haskey(fig.layout[:yaxis], :range)
    logfig = plot_scatter([1e-2, 1, 1e3], [1.0, 2, 3]; xscale = "log", xrange = (1e-3, nothing))
    @test logfig.layout[:xaxis][:autorangeoptions][:minallowed] ≈ -3
    # Log axes: ranges and annotations in data units become log10.
    f = [1.0, 10, 100, 1000]; g = [1.0, 50, 100, 20]
    @test plot_scatter(f, g; xscale = "log", xrange = [1, 1000]).layout[:xaxis][:range] == [0.0, 3.0]
    @test_throws ArgumentError plot_scatter(f, g; xscale = "log", xrange = [0, 3])
    lf = plot_scatter(f, g; xscale = "log"); annotate!(lf, 10, 50, "peak")
    @test lf.layout[:annotations][1][:x] == 1.0
    # A paper style labels a log axis of two or more decades at decades only.
    x = 10.0 .^ range(-3, 1; length = 20)
    paper = with_style(() -> plot_scatter(x, x .^ 2; xscale = "log", yscale = "log"), :ieee)
    plain = plot_scatter(x, x .^ 2; xscale = "log", yscale = "log")
    PlotlySupply._finalize_figure!(paper); PlotlySupply._finalize_figure!(plain)
    @test paper.layout[:xaxis][:dtick] == 1 && !haskey(plain.layout[:xaxis], :dtick)
    # Quiver kinds and their keyword errors.
    qx = [0.0, 1, 2]; qy = [0.0, 1, 0]; u = [1.0, 2, 3]; v = [0.0, 1, 1]
    @test plot_quiver(qx, qy, u, v).data[1][:type] == "scatter"
    @test plot_quiver(qx, qy, u, v; style = :triangle, pivot = :tip, scale = :uniform).data[1][:fill] == "toself"
    @test !isempty(plot_quiver(qx, qy, u, v; style = :triangle, colorby = :magnitude, colorscale = "viridis").data)
    for kw in ((colorby = :magnitude, color = "red"), (style = :square,), (pivot = :nose,))
        @test_throws ArgumentError plot_quiver(qx, qy, u, v; kw...)
    end
    # Maps: `trace` is the only pass-through; `legend` names choropleth traces.
    @test_throws ArgumentError plot_scattergeo([2.35], [48.86]; hovertemplate = "x")
    @test plot_scattergeo([2.35], [48.86]; trace = attr(hovertemplate = "%{lat}")).data[1][:hovertemplate] == "%{lat}"
    chor = plot_choropleth(["France"], [1.0]; locationmode = "country names", legend = "GDP")
    @test chor.data[1][:name] == "GDP" && chor.data[1][:showlegend] === true
    # annotate! coordinate systems.
    fig = plot_scatter(1:3, 1:3)
    annotate!(fig, 0.5, 0.02, "Source"; coords = :figure, showarrow = false)
    annotate!(fig, 0.1, 0.9, "(a)"; coords = :axes, showarrow = false)
    @test length(fig.layout[:annotations]) == 2
    @test_throws ArgumentError annotate!(fig, 0.5, 1.5, "x"; coords = :figure, showarrow = false)
    # 3-D helpers return nothing on a Plot, the figure on a SubplotFigure.
    f3 = plot_surface(rand(5, 5))
    @test view!(f3; elev = 20, azim = 30) === nothing
    sf3 = subplots(1, 1; sync = false, specs = fill(Spec(kind = "scene"), 1, 1))
    plot_surface!(sf3, rand(5, 5))
    @test view!(sf3; elev = 20, azim = 30) === sf3
    # Tick keywords on any 2-D constructor.
    @test plot_waterfall(["a", "b"], [1.0, 2]; yticks = [0, 1, 2]).layout[:yaxis][:tickvals] == [0.0, 1.0, 2.0]
    @test plot_matrix(rand(3, 3); xticks = [1, 2], xticklabels = ["a", "b"]).layout[:xaxis][:ticktext] == ["a", "b"]
    # Shared axes: a range set on any cell goes to the shared root; the label to the bottom cell.
    sf = subplots(2, 2; sync = false, shared_xaxes = true, shared_yaxes = true)
    for r in 1:2, c in 1:2
        plot_scatter!(sf, 1:5, rand(5); row = r, col = c)
    end
    xrange!(sf, (1, 10); row = 1, col = 1)
    xlabel!(sf, "x"; row = 1, col = 1)
    @test sf.fig.layout[:xaxis3][:range] == [1, 10] && sf.fig.layout[:xaxis3][:title][:text] == "x"
    @test sf.fig.layout[:xaxis][:matches] == "x3"
    @test_throws ArgumentError relayout!(sf; row = 1)
    # update_xaxes! on one cell leaves the others; row/col need a grid.
    sf = subplots(1, 2; sync = false)
    plot_scatter!(sf, 1:3, [1, 2, 3]; row = 1, col = 1); plot_scatter!(sf, 1:3, [3, 2, 1]; row = 1, col = 2)
    update_xaxes!(sf; row = 1, col = 2, title_text = "x")
    @test !haskey(sf.fig.layout[:xaxis], :title) && haskey(sf.fig.layout[:xaxis2], :title)
    @test_throws ArgumentError update_xaxes!(plot_scatter(1:3, 1:3); row = 1, col = 1, title_text = "x")
    # Other 2.0 behaviours the migration page states.
    @test length(plot_stem(1:5, [1, 2, 3, 2, 1]).data) == 2
    bar = plot_bar([4.0, 2.0, 7.0]; orientation = "h").data[1]
    @test bar[:x] == [4.0, 2.0, 7.0] && collect(bar[:y]) == 0:2
    @test plot_bar(["a", "b", "c"], [1.0, 2, 3]; color = ["red", "green", "blue"]).data[1][:marker][:color] == ["red", "green", "blue"]
    @test_throws ArgumentError plot_scatter(1:3, [1, 2])
    @test_throws ArgumentError plot_scatter(1:3, [1, 2, 3]; yrange = ("a", "b"))
    @test plot_scatterpolar(0:10, 1:11; rrange = (nothing, 12)) isa Plot
    @test_throws ArgumentError panel_labels!(subplots(1, 2; sync = false); row = 1, col = 1)
    band = with_style(() -> plot_band(1:3, [1, 1, 1], [2, 2, 2]), :ieee)
    @test !occursin("99, 110, 250", string(band.data[1][:fillcolor])) && string(band.data[1][:fillcolor]) != "#636EFA"
    lf = plot_scatter(1:3, 1:3)
    xlabel!(lf, "a very long x axis title that has to be written on one line only"; wrap = false)
    @test occursin(" ", lf.layout[:xaxis][:title][:text])   # no-break spaces keep one line
    @test plot_scatter(1:5, 1:5; simplify = true).data[1][:line][:simplify] === true
end

# ---------------------------------------------------------------------------
# Reference shapes: hline! vline! hspan! vspan! circle! ellipse! rectangle!
# polygon! arrow! arc! slope_guide! slope_triangle!
# ---------------------------------------------------------------------------

# Nested field or `nothing`: `_rf(shape, :line, :color)`.
function _rf(x, keys::Symbol...)
    for k in keys
        x isa PlotlySupply.PlotlyBase.PlotlyAttribute && (x = x.fields)
        x isa PlotlySupply.PlotlyBase.GenericTrace && (x = x.fields)
        x = x isa AbstractDict ? get(x, k, nothing) : nothing
        x === nothing && return nothing
    end
    return x
end
_rplot(f) = f isa SubplotFigure ? f.plot : f isa SyncPlot ? f.plot : f
_shapes(f) = get(_rplot(f).layout.fields, :shapes, Any[])
_annots(f) = get(_rplot(f).layout.fields, :annotations, Any[])
_ref_json(f) = PlotlySupply.PlotlyBase.JSON.json(_rplot(f))
_path_points(p) = [parse.(Float64, split(m.captures[1], ",")) for m in eachmatch(r"[ML]([^ ]+)", p)]
_refs(s) = (_rf(s, :xref), _rf(s, :yref))

# An ArgumentError whose message contains `needle`, and the figure unchanged.
function _rejects(f, fig, needle)
    before = _ref_json(fig)
    err = try
        f(); nothing
    catch e
        e
    end
    return err isa ArgumentError && occursin(needle, err.msg) && _ref_json(fig) == before
end

@testset "hline!/vline!" begin
    fig = plot_scatter([0.0, 10.0], [0.0, 5.0])
    n0 = length(fig.data)
    @test hline!(fig, 3) === nothing
    s = _shapes(fig)[end]
    @test _rf(s, :type) == "line"
    @test (_rf(s, :xref), _rf(s, :x0), _rf(s, :x1), _rf(s, :yref), _rf(s, :y0), _rf(s, :y1)) == ("x domain", 0, 1, "y", 3.0, 3.0)
    @test (_rf(s, :line, :color), _rf(s, :line, :width), _rf(s, :layer)) == ("#000000", 1.0, "above")
    @test length(fig.data) == n0   # no legend, no legend entry

    hline!(fig, Any[1, 2.5]; color = :red, dash = "--", linewidth = 2.5, opacity = 0.4, layer = "between", legend = "refs")
    new = _shapes(fig)[end-1:end]
    @test [_rf(x, :y0) for x in new] == [1.0, 2.5]
    @test all(x -> (_rf(x, :line, :color), _rf(x, :line, :dash), _rf(x, :line, :width), _rf(x, :opacity), _rf(x, :layer)) ==
        ("#FF0000", "dash", 2.5, 0.4, "between"), new)
    proxy = fig.data[end]   # one legend entry drawn like the lines
    @test length(fig.data) == n0 + 1 && proxy[:name] == "refs" && proxy[:showlegend] === true
    @test (_rf(proxy, :line, :color), _rf(proxy, :line, :dash)) == ("#FF0000", "dash")

    vline!(fig, view([5.0, 6.0, 7.0], 2:3); dash = "5px, 2px")
    new = _shapes(fig)[end-1:end]
    @test [_rf(x, :x0) for x in new] == [6.0, 7.0]
    @test all(x -> _refs(x) == ("x", "y domain") && (_rf(x, :y0), _rf(x, :y1)) == (0, 1), new)
    @test _rf(new[1], :line, :dash) == "5px,2px"

    k, nd = length(_shapes(fig)), length(fig.data)
    hline!(fig, 4); hline!(fig, 4)
    @test length(_shapes(fig)) == k + 2   # additive
    hline!(fig, Float64[]; legend = "none")
    @test length(_shapes(fig)) == k + 2 && length(fig.data) == nd   # empty vector draws nothing

    # Labels are plain text (shape labels do not typeset MathJax).
    hline!(fig, 2; label = "\$T_c\$ limit", labelpos = :end, fontsize = 14)
    s = _shapes(fig)[end]
    @test !occursin('$', _rf(s, :label, :text)) && occursin("limit", _rf(s, :label, :text))
    @test (_rf(s, :label, :textposition), _rf(s, :label, :font, :size)) == ("end", 14.0)
    hline!(fig, 2; label = "mid", labelpos = :mid)
    @test _rf(_shapes(fig)[end], :label, :textposition) == "middle"

    # On log axes shapes stay in data units; non-positive positions are rejected.
    lf = plot_scatter([1.0, 1000.0], [1.0, 1e6]; xscale = "log", yscale = "log")
    hline!(lf, 100); vline!(lf, [10, 30])
    @test [_rf(_shapes(lf)[1], :y0); [_rf(s, :x0) for s in _shapes(lf)[2:3]]] == [100.0, 10.0, 30.0]
    @test _rejects(() -> hline!(lf, 0), lf, "cannot be placed on a logarithmic axis")
    @test _rejects(() -> vline!(lf, [10, -1]), lf, "`x[2]` = -1.0 cannot be placed")

end

const _Dates = Base.require(Base.PkgId(Base.UUID("ade2ca70-3891-5945-98fb-dc099432e06a"), "Dates"))

@testset "reference shapes: errors leave the figure unchanged" begin
    fig = plot_scatter([0, 1], [0, 1])
    for (call, needle) in (
            (() -> hline!(fig, 1; show = true), "`show` is not accepted"),
            (() -> hline!(fig, 1; colour = "red"), "unsupported keyword argument `colour`"),
            (() -> hline!(fig, NaN), "`y` must be a finite real number"),
            (() -> hline!(fig, Any[1, missing]), "`y[2]` must be a finite real number"),
            (() -> hline!(fig, "1"), "`y` must be a real number"),
            (() -> hline!(fig, 1; color = "notacolour"), "invalid colour"),
            (() -> hline!(fig, 1; dash = "wavy"), "`dash` must be"),
            (() -> hline!(fig, 1; linewidth = -1), "`linewidth` must be >= 0"),
            (() -> hline!(fig, 1; opacity = 1.5), "`opacity` must lie in [0, 1]"),
            (() -> hline!(fig, 1; layer = "top"), "`layer` must be one of"),
            (() -> hline!(fig, 1; row = 1, col = 1), "select a SubplotFigure cell"),
            (() -> hline!(fig, 1; label = "cost \$5"), ""),   # odd `$`
            (() -> vline!(fig, 1; secondary_y = true), "unsupported keyword argument `secondary_y`"),
            (() -> hspan!(fig, 0, Inf), "`y1` must be a finite real number"),
            (() -> circle!(fig, 0, 0, 0), "`r` must be positive"),
            (() -> ellipse!(fig, 0, 0, 1, -1), "`b` must be positive"),
            (() -> rectangle!(fig, 0, 0, 2, 1; rounded = 0.6), "exceeds half the shorter side"),
            (() -> polygon!(fig, [0, 1], [0, 1]), "a closed polygon needs at least 3 vertices"),
            (() -> polygon!(fig, [0], [0]; closed = false), "an open polyline needs at least 2 vertices"),
            (() -> polygon!(fig, [0, 1], [0, 1, 2]), "must have the same length"),
            (() -> arrow!(fig, 1, 1, 1, 1), "the start (1.0, 1.0) and end point coincide"),
            (() -> arrow!(fig, 0, 0, 1, 1; head = :tail), "`head` must be one of"),
            (() -> arrow!(fig, 0, 0, 1, 1; offset = (1, 2, 3)), "`offset` must have exactly 2 elements"),
            (() -> arc!(fig, 0, 0, 1, 10, 10), "`theta0` and `theta1` coincide"),
            (() -> arc!(fig, 0, 0, 1, 0, 400), "spans more than one full turn"),
            (() -> slope_guide!(fig, 2; through = (1, 1)), "the `x` keyword"),
            (() -> slope_guide!(fig, 2; x = (0, 1), through = (0, 1)), "`through[1]` must be non-zero"),
            (() -> slope_guide!(fig, -1; x = (-1, 1), through = (1, 1)), "a negative `order` has a pole at x = 0"),
            (() -> slope_triangle!(fig, 0.5, 0.5, 0), "needs a non-zero `order`"),
            (() -> slope_triangle!(fig, 0.5, 0.5, 1; width = 0), "`width` must be non-zero"))
        @test _rejects(call, fig, needle)
    end
    # Length-defined shapes have no meaning on a log axis.
    lf = plot_scatter([1, 100], [1, 100]; xscale = "log", yscale = "log")
    for call in (() -> circle!(lf, 10, 10, 1), () -> ellipse!(lf, 10, 10, 1, 1),
            () -> rectangle!(lf, 2, 2, 5, 5; rounded = 1), () -> arc!(lf, 10, 10, 1, 0, 90))
        @test _rejects(call, lf, "defined by lengths in data units")
    end
    @test _rejects(() -> slope_guide!(lf, 2; x = (0, 1), through = (1, 1)), lf, "`x[1]` = 0.0 cannot be placed")
    # Non-Cartesian targets, and a malformed layout.shapes, are rejected.
    polar = plot_scatterpolar([0.0, 90.0], [1.0, 2.0])
    @test _rejects(() -> hline!(polar, 1), polar, "needs Cartesian x/y axes")
    bad = plot_scatter([0, 1], [0, 1])
    bad.layout.fields[:shapes] = attr(type = "line")
    @test _rejects(() -> hline!(bad, 1; legend = "x"), bad, "layout.shapes must be a vector")
end

@testset "hspan!/vspan!" begin
    fig = plot_scatter([0, 10], [0, 1])
    @test hspan!(fig, 0.6, 0.2) === nothing
    s = _shapes(fig)[end]
    @test (_rf(s, :type), _rf(s, :xref), _rf(s, :x0), _rf(s, :x1), _rf(s, :y0), _rf(s, :y1)) == ("rect", "x domain", 0, 1, 0.6, 0.2)
    @test (_rf(s, :fillcolor), _rf(s, :opacity), _rf(s, :line, :width), _rf(s, :layer)) == ("#CCCCCC", 0.3, 0, "below")
    n = length(fig.data)
    vspan!(fig, 2, 4; color = :orange, opacity = 0.5, edgecolor = "black", legend = "event", label = "E", labelpos = :top_left)
    s = _shapes(fig)[end]
    @test (_rf(s, :yref), _rf(s, :x0), _rf(s, :x1)) == ("y domain", 2.0, 4.0)
    @test (_rf(s, :fillcolor), _rf(s, :line, :color), _rf(s, :line, :width)) == ("#FFA500", "#000000", 1.0)
    @test (_rf(s, :label, :text), _rf(s, :label, :textposition)) == ("E", "top left")
    proxy = fig.data[end]   # a filled-square legend sample
    @test length(fig.data) == n + 1 && proxy[:mode] == "markers" && _rf(proxy, :marker, :symbol) == "square"
    @test _rf(proxy, :marker, :color) == "#FFA500"
    # Outline: linewidth alone outlines in the fill colour; an explicit 0 draws none.
    hspan!(fig, 0, 1; color = "blue", linewidth = 2)
    @test (_rf(_shapes(fig)[end], :line, :color), _rf(_shapes(fig)[end], :line, :width)) == ("#0000FF", 2.0)
    hspan!(fig, 0, 1; edgecolor = "red", linewidth = 0)
    @test _rf(_shapes(fig)[end], :line, :width) == 0
    hspan!(fig, 0, 1; color = "none", edgecolor = "red")
    @test _rf(_shapes(fig)[end], :fillcolor) === nothing
end

@testset "circle!/ellipse!/rectangle!/polygon!" begin
    fig = plot_scatter([0, 10], [0, 10])
    @test circle!(fig, 2, 3, 1.5; fillcolor = "lightblue", label = "\$\\Omega\$", legend = "disk") === nothing
    s = _shapes(fig)[end]
    @test (_rf(s, :type), _rf(s, :x0), _rf(s, :x1), _rf(s, :y0), _rf(s, :y1)) == ("circle", 0.5, 3.5, 1.5, 4.5)
    @test _rf(s, :label, :text) == "Ω"
    @test fig.data[end][:name] == "disk" && _rf(fig.data[end], :marker, :symbol) == "square"
    circle!(fig, 5, 5, 1; dash = "dot", edgecolor = "red", legend = "ring")   # unfilled: a line sample
    @test _rf(_shapes(fig)[end], :fillcolor) === nothing && fig.data[end][:mode] == "lines"

    ellipse!(fig, 1, 2, 2, 1; angle = 90)   # semi-axis a = 2 rotated onto +y
    s = _shapes(fig)[end]
    pts = _path_points(_rf(s, :path))
    @test _rf(s, :type) == "path" && endswith(_rf(s, :path), " Z")
    @test pts[1] ≈ [1.0, 4.0] atol = 1e-12
    @test all(p -> isapprox(((p[2] - 2) / 2)^2 + (p[1] - 1)^2, 1; atol = 1e-12), pts)
    ellipse!(fig, 0, 0, 1, 1; angle = π / 2, degrees = false)
    @test _path_points(_rf(_shapes(fig)[end], :path))[1] ≈ [0.0, 1.0] atol = 1e-12

    rectangle!(fig, 4, 1, 1, 3)
    s = _shapes(fig)[end]
    @test (_rf(s, :type), _rf(s, :x0), _rf(s, :y0), _rf(s, :x1), _rf(s, :y1)) == ("rect", 4.0, 1.0, 1.0, 3.0)
    rectangle!(fig, 1, 1, 4, 3; rounded = 0.5)
    @test _rf(_shapes(fig)[end], :path) == "M1.5,1.0 L3.5,1.0 Q4.0,1.0 4.0,1.5 L4.0,2.5 Q4.0,3.0 3.5,3.0 " *
        "L1.5,3.0 Q1.0,3.0 1.0,2.5 L1.0,1.5 Q1.0,1.0 1.5,1.0 Z"
    polygon!(fig, [0, 1, 0.5], Any[0, 0, 1]; fillcolor = :gold)
    @test (_rf(_shapes(fig)[end], :path), _rf(_shapes(fig)[end], :fillcolor)) == ("M0.0,0.0 L1.0,0.0 L0.5,1.0 Z", "#FFD700")
    polygon!(fig, 1:3, [1, 2, 1]; closed = false)
    @test _rf(_shapes(fig)[end], :path) == "M1.0,1.0 L2.0,2.0 L3.0,1.0"
    # On log axes polygons and plain rectangles are placed in data units.
    lf = plot_scatter([1, 100], [1, 100]; xscale = "log", yscale = "log")
    polygon!(lf, [2, 50, 50], [2, 2, 50])
    @test _rf(_shapes(lf)[end], :path) == "M2.0,2.0 L50.0,2.0 L50.0,50.0 Z"
end

@testset "arrow!" begin
    fig = plot_scatter([0, 10], [0, 5])
    @test arrow!(fig, 1, 1, 9, 2) === nothing
    a = _annots(fig)[end]
    @test (_rf(a, :x), _rf(a, :y), _rf(a, :ax), _rf(a, :ay)) == (9.0, 2.0, 1.0, 1.0)   # tip at the end point
    @test (_rf(a, :axref), _rf(a, :ayref), _rf(a, :showarrow), _rf(a, :arrowside)) == ("x", "y", true, "end")
    @test (_rf(a, :arrowcolor), _rf(a, :arrowwidth)) == ("#000000", 1.0)
    # No box around the empty text: plotly's default 1 px pad and 1 px
    # border started the shaft 1.5 px after the start point.
    @test (_rf(a, :borderpad), _rf(a, :borderwidth)) == (0, 0)
    arrow!(fig, 1, 1, 9, 2; head = :start, headsize = 2, linewidth = 3, color = :red)
    a = _annots(fig)[end]
    @test (_rf(a, :arrowside), _rf(a, :startarrowsize), _rf(a, :arrowwidth), _rf(a, :arrowcolor)) == ("start", 2.0, 3.0, "#FF0000")
    arrow!(fig, 1, 1, 9, 2; head = "both")
    @test _rf(_annots(fig)[end], :arrowside) == "end+start"
    # A label sits at the midpoint (or the chosen end), shifted by `offset` px.
    arrow!(fig, 0, 0, 4, 2; text = "L", offset = (0, 10), fontsize = 13, color = "blue")
    t = _annots(fig)[end]
    @test (_rf(t, :showarrow), _rf(t, :x), _rf(t, :y), _rf(t, :yshift)) == (false, 2.0, 1.0, 10.0)
    @test (_rf(t, :font, :color), _rf(t, :font, :size)) == ("#0000FF", 13.0)
    arrow!(fig, 0, 0, 4, 2; text = "e", textpos = "end")
    @test (_rf(_annots(fig)[end], :x), _rf(_annots(fig)[end], :y)) == (4.0, 2.0)
    # head = :none draws a line shape.
    ka = length(_annots(fig))
    arrow!(fig, 0, 0, 3, 3; head = :none, color = "green")
    s = _shapes(fig)[end]
    @test length(_annots(fig)) == ka
    @test (_rf(s, :type), _rf(s, :x0), _rf(s, :y1), _rf(s, :line, :color)) == ("line", 0.0, 3.0, "#008000")
    # On log axes annotation coordinates are log10; the label is at the visual midpoint.
    lf = plot_scatter([1, 1000], [1, 1e6]; xscale = "log", yscale = "log")
    arrow!(lf, 1, 1e4, 10, 100; text = "m")
    a, t = _annots(lf)[end-1:end]
    @test (_rf(a, :x), _rf(a, :y), _rf(a, :ax), _rf(a, :ay)) == (1.0, 2.0, 0.0, 4.0)
    @test (_rf(t, :x), _rf(t, :y)) == (0.5, 3.0)
end

@testset "arc!" begin
    fig = plot_scatter([-2, 2], [-2, 2])
    @test arc!(fig, 0, 0, 1, 0, 90) === nothing
    path = _rf(_shapes(fig)[end], :path)
    pts = _path_points(path)
    @test !endswith(path, "Z") && isempty(_annots(fig))
    @test pts[1] ≈ [1.0, 0.0] atol = 1e-12
    @test pts[end] ≈ [0.0, 1.0] atol = 1e-12
    @test all(p -> isapprox(hypot(p...), 1; atol = 1e-12) && p[1] >= -1e-12 && p[2] >= -1e-12, pts)   # CCW quarter
    # Clockwise arc with an end head: the head points along the travel (-y at theta = 0).
    arc!(fig, 1, 1, 2, π / 2, 0; degrees = false, arrow = :end, color = "green", linewidth = 2)
    a = _annots(fig)[end]
    @test (_rf(a, :x), _rf(a, :y)) == (3.0, 1.0)
    @test _rf(a, :ax) ≈ 3.0 atol = 1e-12
    @test _rf(a, :ay) > 1.0
    @test (_rf(a, :arrowcolor), _rf(_shapes(fig)[end], :line, :color)) == ("#008000", "#008000")
    k = length(_annots(fig))
    arc!(fig, 0, 0, 1, 0, 90; arrow = :both)
    @test length(_annots(fig)) == k + 2
end

@testset "slope_guide!" begin
    h = [0.1, 0.05, 0.025]
    fig = plot_scatter(h, 3 .* h .^ 2; xscale = "log", yscale = "log")
    @test slope_guide!(fig, 2; x = (0.01, 0.1), through = (0.1, 0.02), label = "\$O(h^2)\$") === nothing
    tr = fig.data[end]
    @test tr[:x] == [0.01, 0.1] && tr[:y] ≈ [0.02 * 0.1^2, 0.02]
    @test tr[:showlegend] === false && _rf(tr, :line, :dash) == "dash" && _rf(tr, :line, :color) == "#777777"
    a = _annots(fig)[end]
    @test _rf(a, :x) ≈ log10(sqrt(0.01 * 0.1))   # midpoint on the log axis
    @test (_rf(a, :xanchor), _rf(a, :yanchor)) == ("right", "bottom")   # rising: label up-left
    slope_guide!(fig, -1; x = [0.01, 0.1], through = (0.01, 1.0), labelpos = :end, label = "s", legend = "guide")
    @test fig.data[end][:y] ≈ [1.0, 0.1]
    @test fig.data[end][:showlegend] === true && fig.data[end][:name] == "guide"
    @test (_rf(_annots(fig)[end], :x), _rf(_annots(fig)[end], :xanchor)) == (log10(0.1), "left")
    # The slope in decades is the order.
    for order in (2, 1, 0.5, -1, -1.5)
        slope_guide!(fig, order; x = (0.01, 0.1), through = (0.03, 0.3))
        t = fig.data[end]
        @test (log10(t[:y][end]) - log10(t[:y][1])) / (log10(t[:x][end]) - log10(t[:x][1])) ≈ order
    end
    # Linear axes: the curve is sampled (a straight line needs two points).
    lin = plot_scatter([0, 2], [0, 4])
    slope_guide!(lin, 2; x = (0, 2), through = (1, 1))
    @test length(lin.data[end][:x]) == 64 && lin.data[end][:y] ≈ lin.data[end][:x] .^ 2
    slope_guide!(lin, 1; x = (0, 2), through = (1, 3))
    @test lin.data[end][:y] == [0.0, 6.0]
    # The style's line width applies unless one is given.
    with_style(; linewidth = 3) do
        f = plot_scatter([1.0, 10.0], [1.0, 100.0]; xscale = "log", yscale = "log")
        slope_guide!(f, 2; x = (1, 10), through = (1, 1))
        @test _rf(f.data[end], :line, :width) == 3
        slope_triangle!(f, 2, 2, 1; linewidth = 2)
        @test _rf(f.data[end], :line, :width) == 2
    end
end

@testset "slope_triangle!" begin
    fig = plot_scatter([1, 100], [1, 1e4]; xscale = "log", yscale = "log")
    @test slope_triangle!(fig, 10, 1, 2; width = 0.5) === nothing
    tr = fig.data[end]
    x1, y1 = 10 * 10^0.5, 10.0
    @test tr[:x] ≈ [10, x1, x1, 10] && tr[:y] ≈ [1, 1, y1, 1]   # below: right angle at (x1, y0)
    run, rise = _annots(fig)[end-1:end]
    @test (_rf(run, :text), _rf(rise, :text)) == ("1", "2")
    @test (_rf(run, :yanchor), _rf(rise, :xanchor)) == ("top", "left")
    slope_triangle!(fig, 10, 1, 2; width = 0.5, below = false, fillcolor = "lightblue", labels = ("", "p"))
    tr = fig.data[end]
    @test tr[:x] ≈ [10, 10, x1, 10] && tr[:y] ≈ [1, y1, y1, 1] && tr[:fill] == "toself"
    @test length(_annots(fig)) == 3   # the empty label is omitted
    # Linear axes: width is a fraction of the x range.
    lin = plot_scatter(0:10, 20 .- 1.5 .* (0:10))
    slope_triangle!(lin, 2, 16, -1.5)
    @test lin.data[end][:x] ≈ [2, 2, 5, 2] && lin.data[end][:y] ≈ [16, 11.5, 11.5, 16]
    @test _rf(_annots(lin)[end], :text) == "-1.5"
end

@testset "reference shapes on subplots, twin axes, insets, live windows" begin
    sf = subplots(1, 2; sync = false)
    plot_scatter!(sf, [1, 2], [3, 4]; row = 1, col = 1, legend = "a")
    plot_scatter!(sf, [1, 2], [30, 40]; row = 1, col = 2, legend = "b")
    subplot!(sf, 1, 1)
    @test hline!(sf, 35; row = 1, col = 2, legend = "ref") === sf
    @test (sf.current_row, sf.current_col) == (1, 2)   # the targeted cell becomes active
    @test _refs(_shapes(sf)[end]) == ("x2 domain", "y2")
    @test sf.plot.data[end][:legend] == sf.plot.data[2][:legend] != sf.plot.data[1][:legend]   # cell's own legend
    vspan!(sf, 1.2, 1.4; row = 1, col = 2)
    @test _refs(_shapes(sf)[end]) == ("x2", "y2 domain")
    subplot!(sf, 1, 1)
    circle!(sf, 1.5, 3.5, 0.2)
    @test _refs(_shapes(sf)[end]) == ("x", "y")   # default: the active cell
    @test _rejects(() -> hline!(sf, 1; row = 1), sf, "`row` and `col` must be given together")
    @test _rejects(() -> hline!(sf, 1; row = 1, col = 3), sf, "`col` must be in 1:2")
    @test _rejects(() -> hline!(sf, 1; row = 1, col = 2, secondary_y = true), sf, "has no secondary y-axis")
    @test (sf.current_row, sf.current_col) == (1, 1)
    @test slope_triangle!(sf, 1.2, 32, 1; row = 1, col = 2) === sf
    @test (sf.plot.data[end][:xaxis], sf.plot.data[end][:yaxis]) == ("x2", "y2")

    # A plain figure gets a twin y axis on demand; later calls reuse it.
    fig = plot_scatter([0.0, 1.0], [0.0, 1.0])
    hline!(fig, 50; secondary_y = true, legend = "twin")
    @test fig.layout[:yaxis2][:overlaying] == "y" && _refs(_shapes(fig)[end]) == ("x domain", "y2")
    hspan!(fig, 10, 20; secondary_y = true)
    @test _rf(_shapes(fig)[end], :yref) == "y2" && !haskey(fig.layout.fields, :yaxis3)

    # A secondary-y cell and a log-log inset of a grid.
    sf = subplots(2, 2; sync = false, specs = [Spec() Spec(); Spec() Spec(secondary_y = true)])
    plot_scatter!(sf, [0.0, 10.0], [0.0, 100.0]; row = 2, col = 2)
    plot_scatter!(sf, [0.0, 10.0], [5.0, 1.0]; row = 2, col = 2, secondary_y = true)
    hline!(sf, 10.0; row = 2, col = 2)
    yprimary = _rf(_shapes(sf)[end], :yref)
    hline!(sf, 3.0; row = 2, col = 2, secondary_y = true)
    @test _rf(_shapes(sf)[end], :yref) ∉ (yprimary, "y2")
    inset!(sf, (0.05, 0.6, 0.4, 0.35); row = 2, col = 2)
    plot_scatter!(sf, [1.0, 100.0], [1.0, 1e4]; inset = 1, xscale = "log", yscale = "log")
    rec = sf.insets[1]
    hline!(sf, 10.0; inset = 1)
    @test _refs(_shapes(sf)[end]) == ("$(rec.xref) domain", rec.yref)
    slope_guide!(sf, 2; x = (1, 10), through = (1, 10), inset = 1)
    @test (sf.plot.data[end][:xaxis], sf.plot.data[end][:yaxis]) == (rec.xref, rec.yref)
    @test _rejects(() -> circle!(sf, 8.0, 30.0, 0.5; inset = 1), sf, "defined by lengths in data units")
    @test _rejects(() -> hline!(sf, 1; inset = 2), sf, "unknown inset id 2")
    @test (sf.current_row, sf.current_col) == (2, 2)

    # A live window: the model updates; a rejected call sends nothing.
    state = _ImageCommandState()
    push!(state.results, "ok", "ok")
    sp = SyncPlot(plot_scatter([0.0, 1.0], [0.0, 1.0]), nothing, :docs_window, "docs-div",
        PlotlySupply._SyncPlotResources(nothing, _image_command_backend(state)))
    @test hline!(sp, 0.5; legend = "half") === nothing
    @test _rf(_shapes(sp)[end], :y0) == 0.5 && length(state.calls) == 1
    @test _rejects(() -> polygon!(sp, [0, 1], [0, 1, 2]), sp, "must have the same length")
    @test length(state.calls) == 1
    close(sp)
end

@testset "reference shapes: dates, style width, template ink" begin
    D = _Dates
    days = collect(D.Date(2024, 1, 1):D.Day(1):D.Date(2024, 1, 10))
    ts = plot_scatter(days, collect(1.0:10.0))
    vline!(ts, D.Date(2024, 1, 4))
    @test _rf(_shapes(ts)[end], :x0) == "2024-01-04"
    vline!(ts, [D.Date(2024, 1, 5), D.DateTime(2024, 1, 5, 12, 30)])
    @test _rf(_shapes(ts)[end], :x0) == "2024-01-05T12:30:00"
    vspan!(ts, D.Date(2024, 1, 2), D.Date(2024, 1, 3))
    @test (_rf(_shapes(ts)[end], :x0), _rf(_shapes(ts)[end], :x1)) == ("2024-01-02", "2024-01-03")
    arrow!(ts, D.Date(2024, 1, 2), 2.0, D.Date(2024, 1, 5), 8.0; text = "rise")
    head, label = _annots(ts)[end-1:end]
    @test (_rf(head, :x), _rf(head, :ax), _rf(label, :x)) == ("2024-01-05", "2024-01-02", "2024-01-03T12:00:00")
    rectangle!(ts, D.Date(2024, 1, 6), 2.0, D.Date(2024, 1, 8), 4.0)
    @test (_rf(_shapes(ts)[end], :x0), _rf(_shapes(ts)[end], :y1)) == ("2024-01-06", 4.0)
    dy = plot_scatter([1.0, 2.0], [1.0, 2.0])
    relayout!(dy; yaxis_type = "date")
    hline!(dy, D.Date(2024, 3, 1))
    @test _rf(_shapes(dy)[end], :y0) == "2024-03-01"
    @test _rejects(() -> hline!(ts, D.Date(2024, 1, 2)), ts, "can only be placed on a date axis")
    @test _rejects(() -> vspan!(ts, D.Date(2024, 1, 2), 3), ts, "must both be dates or both be numbers")
    blank = Plot()
    vline!(blank, D.Date(2024, 1, 2))   # an empty figure's axis takes dates
    @test _rf(_shapes(blank)[end], :x0) == "2024-01-02"

    draw!(f) = (hline!(f, 1); vline!(f, 1); circle!(f, 0, 0, 1); rectangle!(f, 0, 0, 1, 1); polygon!(f, [0, 1, 1], [0, 0, 1]))
    linewidths(f) = [_rf(s, :line, :width) for s in _shapes(f)]
    # A journal style draws reference lines at its 0.75 pt reference width (= 1 CSS px).
    g = with_style(:ieee) do
        g = plot_scatter(1:3, 1:3); draw!(g); g
    end
    @test all(w -> w ≈ 0.75 * 96 / 72, linewidths(g))
    # A dark template draws them in its light ink, so they stay visible.
    d = plot_scatter(1:3, 1:3)
    relayout!(d; template = PlotlySupply.PlotlyBase.templates[:plotly_dark])
    draw!(d)
    inks = unique(lowercase(_rf(s, :line, :color)) for s in _shapes(d))
    @test length(inks) == 1 && only(inks) != "#000000"
end
