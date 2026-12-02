# Render the figures linked from Examples, Styles, and Figures for papers.
# Usage: julia --project=. docs/render_examples.jl [assets-directory]
using Markdown
using PlotlySupply

const DOCS_SOURCE = joinpath(@__DIR__, "src")

markdown_nodes(path) = Markdown.parse(read(path, String)).content

function render_examples(outdir)
    path = joinpath(DOCS_SOURCE, "example.md")
    env = nothing
    figure_number = 0
    mkpath(joinpath(outdir, "examples"))
    for node in markdown_nodes(path)
        if node isa Markdown.Header
            env = nothing
        elseif node isa Markdown.Code && node.language == "julia"
            env = Module(gensym(:ExampleFigure))
            Core.eval(env, :(using PlotlySupply))
            Base.include_string(env, node.code, path)
            figure_number = 0
        elseif node isa Markdown.Paragraph
            for image in node.content
                image isa Markdown.Image && startswith(image.url, "assets/examples/") || continue
                env === nothing && error("Example image $(image.url) has no Julia code block")
                figure_number += 1
                # Figures appear below their code in the order fig, fig2, fig3, …
                name = figure_number == 1 ? :fig : Symbol("fig", figure_number)
                figure = Base.invokelatest(getfield, env, name)
                savefig(figure, joinpath(outdir, "examples", basename(image.url)); scale = 2)
            end
        end
    end
end

function render_styles(outdir)
    path = joinpath(DOCS_SOURCE, "papers.md")
    example = first(node for node in markdown_nodes(path) if node isa Markdown.Code && node.language == "julia")
    env = Module(gensym(:JournalFigure))
    # The example's PDF goes in a temporary directory. Keep only the PNGs for the site.
    mktempdir() do dir
        cd(dir) do
            Base.include_string(env, example.code, path)
        end
    end
    signal_figure = Base.invokelatest(getfield, env, :signal_figure)
    mkpath(joinpath(outdir, "presets"))
    for preset in (:ieee, :aps, :nature, :elsevier, :springer, :aip)
        figure = Base.invokelatest(signal_figure, preset)
        savefig(figure, joinpath(outdir, "presets", "$(preset).png"); scale = 2)
    end
    mkpath(joinpath(outdir, "style-previews"))
    for style in (:default, :publication)
        figure = Base.invokelatest(signal_figure, style)
        # Use one physical size so the comparison isolates the style.
        figsize!(figure, 3.5, 2.625; units = :in)
        savefig(figure, joinpath(outdir, "style-previews", "$(style).png"); scale = 2)
    end
end

outdir = isempty(ARGS) ? joinpath(DOCS_SOURCE, "assets") : abspath(only(ARGS))
render_examples(outdir)
render_styles(outdir)
