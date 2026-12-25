using Random, Test, PlotlySupply

include("testutils.jl")

# Every test/*.jl file in its own test set, so an error outside a testset is
# recorded against its file and the run goes on. docs.jl is last: the examples
# it runs register styles and colormaps.
const _TEST_FILES = let files = filter(name -> endswith(name, ".jl") && !(name in ("runtests.jl", "testutils.jl", "docs.jl")), readdir(@__DIR__))
    [sort!(files); "docs.jl"]
end

# The same random data in every run: the width of tick labels depends on it.
Random.seed!(1)

@testset "PlotlySupply.jl" begin
    for file in _TEST_FILES
        defaults = _package_defaults()
        seconds = @elapsed @testset "$file" begin
            include(file)
            @test _package_defaults() == defaults
        end
        println("runtests: ", file, " done in ", round(seconds; digits = 1), " s")
        flush(stdout)
    end
end
