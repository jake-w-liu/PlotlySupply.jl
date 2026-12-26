# Performance

The numbers on this page come from `benchmark/RESULTS.md`, unless a sentence says
otherwise: Apple M5 (10 cores, 32 GB), macOS, Julia 1.13.5, one thread, against
release 2.1.0, both measured in turn at a load average of 6 to 9. Each time is the
smallest of three fresh processes. Release 2.1.0 ran with the packages of its time
(PlotlyBase 0.8), so a difference can also come from a dependency.

## The precompile workload

While the package image is built, `src/precompile.jl` runs a
[PrecompileTools](https://github.com/JuliaLang/PrecompileTools.jl) workload:
the 1-D families with their mutators and figure options, fields, meshes, vector
fields, 3-D, a `SubplotFigure` with cell mutators, the publication style, and the in-process
side of every export. It starts no window, touches no network and no file, and
changes no package setting. `ElectronCall` stays lazily loaded: `using
PlotlySupply` does not start or load the export backend.

| In a fresh process | 2.1.0 | 2.2.0 |
|---|---:|---:|
| `using PlotlySupply` | 1.02 s | 1.30 s |
| first `plot_scatter` | 0.37 s | 0.21 s |
| first `plot_heatmap` | 0.37 s | 0.17 s |
| first `subplots` + `plot_scatter!` + `plot_heatmap!` | 0.77 s | 0.40 s |
| first `savefig` to HTML | 0.45 s | 0.58 s |
| first `savefig` to PNG | 3.7 s | 4.2 s |
| first `savefig` to PDF | 3.8 s | 4.3 s |

Most of the first PNG or PDF is the first export window (3.3 s): Electron starts and
loads the page in 0.9 s, and Julia compiles the window code of ElectronCall. Later exports
in the session take 0.05 s for a PNG and 0.13 s for a PDF of the same figure, and
5 ms for HTML. A second export window takes 0.49 s (0.27 s in 2.1.0).

The price of the workload is paid once per installation or update: building the package
image took 115 s (83 s for 2.1.0) and the image has 135 MB (115 MB).

### Turning it off

To build the image without the workload (faster precompilation, slower first
figure), set the PrecompileTools preference in the active environment and
restart Julia:

```julia
# fragment: changes the project's LocalPreferences.toml
using Preferences, PlotlySupply
set_preferences!(PlotlySupply, "precompile_workload" => false; force = true)
```

## Scaling

- Constructors keep a reference to your arrays instead of a copy: `plot_scatter` allocates
  0.4 MB and `plot_histogram` 0.4 MB for 10 000 or 1 000 000 values, and `plot_heatmap` and
  `plot_contour` about 1 MB from 250 x 250 to 2000 x 2000. The recorded run predates
  a change to `plot_bar`. For one series of bars at sorted numeric positions on linear
  axes, the layout now measures the extent directly. Stacked bars and bars with
  custom widths, bases or errors still use the full rectangle geometry.
- Changing a figure does not copy its data: `plot_scatter!` with ten points on
  a figure of 1 000 000 points allocates 0.3 MB, `relayout!` 0.06 MB and `xlabel!` 0.5 MB.
- The layout pass, `set_legend!`, `tight_layout!` (1 to 500 traces), JSON, HTML
  and the model side of an export (10 000 to 1 000 000 points) grow about in proportion to the data.
- Dense numeric arrays of at least 50 000 elements under `x`, `y`, `z`,
  `r`, `theta`, `lat` and `lon` go to the export window as typed arrays instead of JSON text.

What takes time:

- Every change of a figure reads the extent of the data of every trace. 200 unnamed
  `plot_scatter!` calls go from 0.4 to 2.9 ms per call, named ones from 1.3 to 9 ms, because the
  place of the legend is searched again. Pass all series to one `plot_scatter` call
  when there are many.
- On a grid of 6 x 6 cells a `plot_heatmap!` takes 22 ms for the first cells and 51 ms for the last.
- An SVG export of 1 000 000 markers is slow, because plotly.js draws
  every marker as an element of its own.
- PNG exports of long noisy lines and areas take time in proportion to their
  length (measured separately): a line of 100 000 random values takes 0.3 s (3.7 s in 2.1.0), one of
  1 000 000 values 3.3 s, and an area under 100 000 values 2 s (15 s).

## Running the benchmarks

```julia
# fragment: shell commands, start a Julia benchmark run
# julia --project=benchmark -e 'using Pkg; Pkg.instantiate()'
# julia --project=benchmark benchmark/benchmarks.jl [--quick] [--baseline DIR] [--precompile-cost]
```

`benchmark/README.md` lists the options; the tables of the last recorded run
are in `benchmark/RESULTS.md`. For a before and after comparison, run
both sides with the same `Manifest.toml`: the benchmark environment resolves
its own dependency versions.
