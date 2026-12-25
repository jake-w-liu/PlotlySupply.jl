using Test, PlotlySupply
isdefined(@__MODULE__, :_PLOTLYSUPPLY_TESTUTILS) || include("testutils.jl")

# Docstrings, documentation code, the gallery and the shapes of docs/src/shapes.md.
# PLOTLYSUPPLY_TEST_GALLERY=1 (one CI job) also runs every block and the gallery; without
# it only the README runs and the other blocks are checked by the names they call.

const _DOCS_ROOT = pkgdir(PlotlySupply)
const _DOCS_FULL = get(ENV, "PLOTLYSUPPLY_TEST_GALLERY", "") == "1"
const _DOCS_FILES = ["README.md"; [joinpath("docs", "src", n) for n in readdir(joinpath(_DOCS_ROOT, "docs", "src")) if endswith(n, ".md")]]
_docs_blocks(rel) = [String(m[1]) for m in eachmatch(r"(?ms)^```julia[^\n]*\n(.*?)^```",
	replace(read(joinpath(_DOCS_ROOT, rel), String), "\r\n" => "\n"))]

# The names a block calls and the names it defines.
function _docs_names!(calls, defs, x)
	x isa Expr || return
	x.head === :call && x.args[1] isa Symbol && push!(calls, x.args[1])
	x.head in (:(=), :function) && x.args[1] isa Expr && x.args[1].head === :call && push!(defs, x.args[1].args[1])
	x.head === :(=) && x.args[1] isa Symbol && push!(defs, x.args[1])
	foreach(a -> _docs_names!(calls, defs, a), x.args)
end

@testset "exported functions have docstrings, documentation calls existing ones" begin
	own = [n for n in names(PlotlySupply) if (f = getfield(PlotlySupply, n); f isa Function && any(m -> m.module === PlotlySupply, methods(f)))]
	@test [n for n in own if !Base.Docs.hasdoc(PlotlySupply, n)] == Symbol[]
	mod = Module()
	Core.eval(mod, :(using PlotlySupply))     # also brings in what the blocks call from it
	external = (:Date, :Day, :set_preferences!)   # from Dates and Preferences
	for rel in _DOCS_FILES
		calls, defs = Set{Symbol}(), Set{Symbol}()
		for code in _docs_blocks(rel)
			ex = Meta.parseall(code)
			@test !any(a -> a isa Expr && a.head in (:error, :incomplete), ex.args)
			_docs_names!(calls, defs, ex)
		end
		unknown = [c for c in calls if !isdefined(mod, c) && !(c in defs) && !(c in external) && !startswith(string(c), ".")]
		@test (rel, unknown) == (rel, Symbol[])
	end
end
# Runs blocks in one module, in a temporary directory, with `savefig` replaced by
# a stand-in (nothing is rendered). `# fragment` blocks (windows, installs) are skipped.
function _docs_run(codes, file)
	mod = Module(gensym(:DocsExample))
	Core.eval(mod, :(using PlotlySupply))
	Core.eval(mod, :(_docs_savefig(args...; kw...) = first(args)))
	reset() = (set_default_style!(:default); set_default_mathtext!(); set_default_template!(); set_default_legend_position!())
	reset(); try
		mktempdir(dir -> cd(dir) do
			foreach(code -> occursin(r"^\s*#\s*fragment\b", code) ||
				Base.include_string(mod, replace(code, r"(?<![\w.])savefig\(" => "_docs_savefig("), file), codes)
		end)
	finally reset() end
	return true
end

@testset "documentation examples run" begin
	foreach(rel -> @test(_docs_run(_docs_blocks(rel), rel)), _DOCS_FULL ? _DOCS_FILES : ["README.md"])
	window = r"show\s*=\s*true|display\(|sync\s*=\s*true|to_syncplot|(?<![A-Za-z_])subplots\((?![^)]*sync\s*=\s*false)"
	_DOCS_FULL && for (binding, multi) in Base.Docs.meta(PlotlySupply), doc in values(multi.docs),
			m in eachmatch(r"(?ms)^\s*```(?:julia|jldoctest)[^\n]*\n(.*?)^\s*```", join(string.(doc.text)))
		occursin(window, m[1]) || !Base.isexported(PlotlySupply, binding.var) || @test _docs_run([String(m[1])], "docstring of $(binding.var)")
	end
end

_DOCS_FULL && @testset "gallery scripts run (dry run)" begin
	gallery = joinpath(_DOCS_ROOT, "docs", "gallery")
	runner = Module(:_GalleryRunner)
	Base.include(runner, joinpath(gallery, "runall.jl"))
	scripts = sort!(filter(f -> endswith(f, ".jl") && f != "runall.jl", readdir(gallery)))
	mktempdir() do out
		@test Base.invokelatest(() -> runner.run_gallery(String[out]; render = false)) == 0
		@test sort(filter(endswith(".png"), readdir(out))) == [f[1:end-3] * ".png" for f in scripts]
	end
end

@testset "reference shapes" begin
	fig = plot_scatter([0.0, 10.0], [0.0, 10.0])
	last_shape() = fig.layout[:shapes][end]
	corners() = (s = last_shape(); (s[:type], s[:xref], s[:x0], s[:x1], s[:yref], s[:y0], s[:y1]))
	for (draw!, at, want) in ((hline!, (3,), ("line", "x domain", 0, 1, "y", 3, 3)), (vline!, (4,), ("line", "x", 4, 4, "y domain", 0, 1)),
			(hspan!, (2, 6), ("rect", "x domain", 0, 1, "y", 2, 6)), (vspan!, (2, 4), ("rect", "x", 2, 4, "y domain", 0, 1)),
			(circle!, (2, 3, 1.5), ("circle", "x", 0.5, 3.5, "y", 1.5, 4.5)), (rectangle!, (4, 1, 1, 3), ("rect", "x", 4, 1, "y", 1, 3)))
		draw!(fig, at...)
		@test corners() == want
	end
	path() = [parse.(Float64, split(m[1], ",")) for m in eachmatch(r"[ML]([^ ]+)", last_shape()[:path])]
	polygon!(fig, [0, 1, 0.5], [0, 0, 1])
	@test path() == [[0, 0], [1, 0], [0.5, 1]]
	ellipse!(fig, 1, 2, 2, 1; angle = 90)          # the semi-axis 2 points up
	@test path()[1] ≈ [1, 4] && all(p -> isapprox((p[1] - 1)^2 + ((p[2] - 2) / 2)^2, 1), path())
	arc!(fig, 0, 0, 1, 0, 90)
	@test path()[1] ≈ [1, 0] && path()[end] ≈ [0, 1] && all(p -> isapprox(hypot(p...), 1), path())
	arrow!(fig, 1, 1, 9, 2; head = :both, color = "red")
	a = fig.layout[:annotations][end]; @test [a[k] for k in (:x, :y, :ax, :ay, :arrowside, :arrowcolor)] == [9, 2, 1, 1, "end+start", "#FF0000"]
	hline!(fig, 5; color = :red, dash = "--", legend = "limit")     # one legend entry drawn like the line
	@test (fig.data[end][:name], fig.data[end][:line][:color], fig.data[end][:line][:dash]) == ("limit", "#FF0000", "dash")
	before = json(fig)
	for (call, needle) in ((() -> hline!(fig, NaN), "finite"), (() -> circle!(fig, 0, 0, 0), "`r` must be positive"),
			(() -> polygon!(fig, [0, 1], [0, 1]), "at least 3 vertices"), (() -> arrow!(fig, 1, 1, 1, 1), "coincide"),
			(() -> vline!(fig, 1; colour = "red"), "`colour`"), (() -> arc!(fig, 0, 0, 1, 0, 400), "more than one full turn"))
		@test_throws needle call()
	end
	@test json(fig) == before
	# Log axes: shapes stay in data units, annotations are written in decades.
	lf = plot_scatter([1.0, 1000.0], [1.0, 1e6]; xscale = "log", yscale = "log")
	hline!(lf, 100); arrow!(lf, 1, 1e4, 10, 100)
	a = lf.layout[:annotations][end]; @test lf.layout[:shapes][end][:y0] == 100 && (a[:x], a[:y], a[:ax], a[:ay]) == (1, 2, 0, 4)
	@test_throws "logarithmic" hline!(lf, 0); @test_throws "lengths in data units" circle!(lf, 10, 10, 1)
	# The slope of a guide in decades is its order; a triangle labels run and rise.
	slope_guide!(lf, 2; x = (10, 100), through = (100, 2))
	@test lf.data[end][:x] == [10, 100] && lf.data[end][:y] ≈ [0.02, 2]
	slope_triangle!(lf, 10, 1, 2; width = 0.5)
	@test lf.data[end][:y] ≈ [1, 1, 10, 1]
	@test [t[:text] for t in lf.layout[:annotations][end-1:end]] == ["1", "2"]
	# One cell of a grid.
	sf = subplots(1, 2; sync = false); plot_scatter!(sf, 1:2, 3:4; row = 1, col = 2)
	@test hline!(sf, 3.5; row = 1, col = 2) === sf
	@test (sf.plot.layout[:shapes][end][:xref], sf.plot.layout[:shapes][end][:yref]) == ("x2 domain", "y2")
end
