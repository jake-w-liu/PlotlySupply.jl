# Performance

## Allocations in 2.2.0

A single series of one million bars allocated 0.47 MiB after the layout
change, down from 76.83 MiB. On linear axes with sorted numeric positions,
the layout scans the data for the extremes and smallest spacing. Custom
widths, bases, gaps in the data and error bars still use the full geometry.

For 40 series of 1,000 bars with outside labels, allocations fell from
838.10 to 67.27 MiB. The layout now measures the stack once per axis.
Finding the centre of a map with a million points went from 81.20 to
15.29 MiB. Only longitudes need sorting.

These checks used Julia 1.13.5 and PlotlyBase 0.11.0 on an Apple M5. The
[benchmark report](https://github.com/jake-w-liu/PlotlySupply.jl/blob/main/benchmark/RESULTS.md)
gives the inputs, byte counts and source revisions.

## The precompile workload

While Julia builds the package image, `src/precompile.jl` runs a
[PrecompileTools](https://github.com/JuliaLang/PrecompileTools.jl) workload.
It exercises 1-D plots and their mutators, fields, meshes, vector fields,
3-D scenes, subplot cells, publication styling and export preparation.
The workload opens no window. `using PlotlySupply` leaves `ElectronCall`
unloaded until a window or static export needs it.

The table gives the quickest of three fresh processes per case in a
separate run on the same machine. The two revisions ran in turn. The
development build predates the allocation checks above. Release 2.1.0
used PlotlyBase 0.8 and the development build used 0.11.

| In a fresh process | 2.1.0 | Development build `b6150f4` |
|---|---:|---:|
| `using PlotlySupply` | 1.02 s | 1.30 s |
| first `plot_scatter` | 0.37 s | 0.21 s |
| first `plot_heatmap` | 0.37 s | 0.17 s |
| first `subplots` + `plot_scatter!` + `plot_heatmap!` | 0.77 s | 0.40 s |
| first `savefig` to HTML | 0.45 s | 0.58 s |
| first `savefig` to PNG | 3.7 s | 4.2 s |
| first `savefig` to PDF | 3.8 s | 4.3 s |

In the development build, opening the first export window took 3.3 s.
In the same session, the second PNG took 0.05 s and the second PDF took
0.13 s. Building the package image took 115 s and produced 135 MiB.
For 2.1.0 the corresponding figures were 83 s and 115 MiB.

### Turning it off

To build the image without the workload (faster precompilation, slower first
figure), set the PrecompileTools preference in the active environment and
restart Julia:

```julia
# fragment: changes the project's LocalPreferences.toml
using Preferences, PlotlySupply
set_preferences!(PlotlySupply, "precompile_workload" => false; force = true)
```

## Working with large figures

- Pass multiple series to one `plot_scatter` call when possible. Each
  `plot_scatter!` call recomputes the data extents and, for named series,
  the automatic legend placement.
- Changing a label or a layout property keeps the existing data arrays.
  In the development build above, a `relayout!` call on a scatter plot
  with one million points allocated 0.06 MiB.
- The export window accepts supported dense numeric arrays of at least
  50,000 elements as typed arrays under `x`, `y`, `z`, `r`, `theta`, `lat`
  and `lon`. Rendering can still dominate the time. In an SVG scatter plot
  each marker requires its own element.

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
