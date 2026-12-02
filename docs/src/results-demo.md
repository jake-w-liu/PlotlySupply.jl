# Results demo

Explore three synthetic results for convergence, field error, and 3-D cavity modes. Select an example,
then hover to read values, drag to zoom a 2-D plot or rotate a 3-D view, and
double-click to reset a 2-D view.

```@raw html
<iframe src="../assets/results-demo/index.html" title="Interactive PlotlySupply results viewer"
    loading="lazy" style="display: block; width: 100%; height: 27rem; border: 1px solid #aaa;"></iframe>
```

The [Gallery](gallery.md) has static versions of these figures and the rest of
the examples, with a Julia script for each one. The demo uses the
[convergence band](https://github.com/jake-w-liu/PlotlySupply.jl/blob/main/docs/gallery/mdd_convergence_band.jl),
[parameter heatmaps](https://github.com/jake-w-liu/PlotlySupply.jl/blob/main/docs/gallery/param_heatmaps.jl),
and [cut-plane](https://github.com/jake-w-liu/PlotlySupply.jl/blob/main/docs/gallery/topo_cutplanes.jl)
scripts.

To build a local copy from an instantiated package checkout, run

```sh
julia --project=. docs/results_demo.jl demo
python3 -m http.server --bind 127.0.0.1 --directory demo 8000
```

Open `http://127.0.0.1:8000` in a browser. The demo serves its own Plotly.js
and loads MathJax from its CDN for the mathematical labels.
