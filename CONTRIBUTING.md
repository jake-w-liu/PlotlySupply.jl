# Contributing to PlotlySupply.jl

First off, thank you for considering contributing to PlotlySupply.jl. It's people like you that make open source such a great community.

## Where do I go from here?

If you've noticed a bug or have a feature request, [make one](https://github.com/jake-w-liu/PlotlySupply.jl/issues/new)! It's generally best if you get confirmation of your bug or approval for your feature request this way before starting to code.

### Reporting Bugs

When reporting a bug, please include as much detail as possible. This might include:

- A description of the bug and the behavior you expected.
- A minimal, reproducible example.
- The version of PlotlySupply.jl you are using.
- Your Julia version.

### Suggesting Enhancements

If you have an idea for a new feature, please provide a clear and detailed explanation of the proposed enhancement. Include why you think it would be a valuable addition to the project and, if possible, provide a code snippet or pseudo-code demonstrating its usage.

## Project Scope

PlotlySupply.jl is a high-level plotting layer on top of [PlotlyBase.jl](https://github.com/sglyon/PlotlyBase.jl). It provides scientific 2D and 3D plot functions with a consistent API, renders and exports figures through its own [ElectronCall.jl](https://github.com/IanButterworth/ElectronCall.jl) desktop backend, and ships plotly.js 4.4.0 and MathJax 4.1.3 as lazy artifacts. It does not require PlotlyJS.jl or WebIO.jl.

Contributions should align with this scope. We are particularly interested in:

- Improving existing plotting functions.
- Adding new high-level plotting functions that are commonly used.
- Enhancing documentation and examples.
- Fixing bugs and improving performance.

We are generally not looking to:

- Add highly specialized or niche plot types.
- Replicate the full functionality of PlotlyBase.jl/plotly.js (the raw trace and layout API stays available through the re-exported PlotlyBase names).
- Introduce significant new dependencies.

## Development

1.  Fork the repository and create a new branch from `main`.
2.  Make your changes.
3.  Add tests for your changes (see below).
4.  Ensure your code is well-documented: every exported function needs a complete docstring, because the documentation build (`docs/make.jl`) fails on missing docstrings and on any other Documenter warning. A new page under `docs/src` must be listed in `PAGES` in `docs/make.jl` to appear in the navigation.
5.  Open a pull request.

### Running the tests

The test suite opens real (hidden) Electron windows and exports images, so it needs a display:

- macOS and Windows: run it from a normal desktop session.
- Headless Linux: run it inside a virtual X server, as CI does, e.g.
  `xvfb-run -a -s "-screen 0 1920x1080x24" julia --project -e 'using Pkg; Pkg.test()'`.

Run the whole suite with `julia --project -e 'using Pkg; Pkg.test()'` (or `julia --project=. test/runtests.jl`), and one file with e.g. `julia --project=. test/plot_types.jl`.

- `test/runtests.jl` runs every `test/*.jl` file in name order and `docs.jl` last, so a new file needs no registration. A file loads the shared helpers of `test/testutils.jl` itself (see the first lines of any file). Packages a test loads must be listed in `Project.toml` (`[deps]`, or `[extras]` plus `[targets]`).
- Keep the suite short. Test what a user sees or relies on, once, with the cheapest check that would fail: a value of the figure where that is enough, an export or a window only where the drawing itself is the point. Assert the exception type a call throws (`@test_throws ArgumentError ...`), not `Exception`.
- Derive expected values from the input or the documented behavior. Explain numerical tolerances in terms of the precision of the calculation or output format. Synchronize tasks and windows on events. Keep timing measurements in the benchmarks and avoid fixed sleeps or elapsed-time assertions in tests.
- Each job runs the README examples. With `PLOTLYSUPPLY_TEST_GALLERY=1`, the Linux job on Julia 1.12 also runs the executable manual and docstring examples and renders every gallery script. The examples write to temporary directories. Install Ghostscript for the EPS and outlined PDF examples when running this locally. Use this check when changing plots, layout, exports or the gallery.
- The package has global defaults: the active style (`set_default_style!`), the default template, the default legend position and the mathtext settings. A file that leaves one of them changed fails. Change a default inside `with_style(...) do ... end`, or restore it in a `try ... finally`.

### Publishing documentation and releases

GitHub Pages builds the development manual from `main` and the stable manual
from release tags. Run `bash docs/build_pages.sh /path/to/new-output` to check
the full versioned site locally. Pushes to `main` and release tags trigger the
Documentation workflow.

Before asking JuliaRegistrator to register a release, confirm that all six CI
jobs passed on the exact `main` commit being registered.

## License

By contributing, you agree that your contributions will be licensed under the MIT License.
