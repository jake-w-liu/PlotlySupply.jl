using PlotlySupply

module ResultsDemoGallery
include("gallery/runall.jl")
end

const RESULTS_DEMO_FIGURES = (
	"mdd_convergence_band",
	"param_heatmaps",
	"topo_cutplanes",
)

function build_results_demo(outdir::AbstractString)
	mkpath(outdir)
	mktempdir() do scratch
		status = ResultsDemoGallery.run_gallery([scratch, RESULTS_DEMO_FIGURES...]; render = false)
		status == 0 || error("A results demo gallery script failed.")
		figures = Dict(ResultsDemoGallery.DRY_FIGURES)
		for name in RESULTS_DEMO_FIGURES
			savefig(figures[name * ".png"], joinpath(outdir, name * ".json"))
		end
	end

	renderer = PlotlySupply._plotlyjs_render_asset_path()
	cp(renderer, joinpath(outdir, "plotly.min.js"); force = true)
	cp(joinpath(dirname(renderer), "LICENSE"), joinpath(outdir, "plotly-LICENSE.txt"); force = true)
	page = read(joinpath(@__DIR__, "results_demo.html"), String)
	write(joinpath(outdir, "index.html"),
		replace(page, "<!-- MathJax configuration -->" => PlotlySupply._mathjax_head_html()))
	return nothing
end

if abspath(PROGRAM_FILE) == @__FILE__
	length(ARGS) == 1 || error("Usage: julia --project=. docs/results_demo.jl OUTPUT_DIRECTORY")
	build_results_demo(only(ARGS))
end
