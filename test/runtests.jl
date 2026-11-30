using Test
using PlotlySupply

isdefined(@__MODULE__, :_PLOTLYSUPPLY_TESTUTILS) || include("testutils.jl")

# The whole run is one test set, "PlotlySupply.jl", that `include`s every test
# file inside its own test set, so an error a file raises outside its testsets
# is recorded against that file and the run goes on.
_runtests_t0 = time()
@testset "PlotlySupply.jl" begin
    # Every test/*.jl file: those in `_TEST_FILES_RUN_FIRST` (testutils.jl)
    # first, then the rest in name order. A new file needs no registration.
    for test_file in _test_files_in_run_order(@__DIR__)
        defaults_before = _global_defaults_snapshot()
        registries_before = _global_registries_snapshot()
        file_t0 = time()
        @testset "$(basename(test_file))" begin
            include(test_file)
        end
        # A file that changes a package-wide default must put it back: what it
        # leaves would change every later file of this run.
        leaked = _global_defaults_diff(defaults_before, _global_defaults_snapshot())
        @testset "$(basename(test_file)) leaves the package defaults as it found them" begin
            @test leaked == Symbol[]
        end
        isempty(leaked) || _global_defaults_restore!(defaults_before)
        # What a file added to the registries does not reach the next file.
        isempty(_global_registries_diff(registries_before, _global_registries_snapshot())) ||
            _global_registries_restore!(registries_before)
        println("runtests: ", basename(test_file), " done in ", round(time() - file_t0; digits = 1),
            " s (", round(time() - _runtests_t0; digits = 1), " s total)")
        flush(stdout)
    end
end
