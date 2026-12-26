# PlotlySupply benchmarks

Load time, time to first figure (TTFX), the cost of the precompile workload,
scaling of the hot paths with the problem size, and what a figure keeps of the
caller's data. [RESULTS.md](RESULTS.md) includes the 2.2.0 allocation checks and the
last quiet-machine timing comparison.

## Running

```sh
julia --project=benchmark -e 'using Pkg; Pkg.instantiate()'
julia --project=benchmark benchmark/benchmarks.jl            # tens of minutes
julia --project=benchmark benchmark/benchmarks.jl --quick    # a few minutes
```

`benchmarks.jl` prints every table and writes them to `benchmark/RESULTS.md`
with the UTC date, commit, machine, Julia version and load average. Use
`--output FILE` to keep a local run separate from the recorded results.

| option | effect |
|---|---|
| `--quick` | smaller sizes and fewer calls |
| `--repeats N` | fresh processes per TTFX scenario (default 3) |
| `--no-electron` | skip the png/pdf scenarios (they start Electron) |
| `--no-ttfx`, `--no-scaling` | skip a part |
| `--precompile-cost` | also time a rebuild of the package image (minutes) |
| `--baseline DIR` | also measure the environment in `DIR` (for example a checkout of an older commit), interleaved run by run with this one |
| `--baseline-note TEXT` | what the baseline is, for the report |
| `--output FILE` | write the report elsewhere |

The parts also run alone: `benchmark/ttfx.jl`, `benchmark/scaling.jl`
(`--quick`, `--only constructors|repeated|figure|memory`) and
`benchmark/precompile_cost.jl` (`--repeats N`).

The benchmark environment resolves its own dependency versions. For a
before/after comparison of the package alone both sides must load the same versions:
compare the `Manifest.toml` of the two trees first. The recorded timing comparison used PlotlyBase 0.8 for 2.1.0 and 0.11 for
the development checkout.

Timings are minima over fresh processes (TTFX) or repeated calls (scaling),
reported with the median/maximum so the noise is visible. Allocated bytes are
deterministic, unlike wall-clock times, which depend on the machine's load.

## Recorded run

[RESULTS.md](RESULTS.md) holds the last recorded run with its date, commit, machine and
load; the page "Performance" of the manual explains the numbers. Record a run only on a
quiet machine, and compare times only within one report, where the baseline and the
current tree were measured in turn.
