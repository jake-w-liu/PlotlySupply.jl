# Helpers shared by the test files. A file that needs them starts with
#     isdefined(@__MODULE__, :_PLOTLYSUPPLY_TESTUTILS) || include("testutils.jl")
# so that it also runs on its own: `julia --project=. test/<file>.jl`.
using Test, PlotlySupply

const _PLOTLYSUPPLY_TESTUTILS = true

# The package-wide defaults as text. A test file must leave them as it found
# them, or every later file of the run measures something else.
_package_defaults() = sprint() do io
    for default in (:_ACTIVE_STYLE, :_DEFAULT_TEMPLATE, :_DEFAULT_LEGEND_POSITION, :_MATHTEXT_SETTINGS)
        dump(io, getfield(PlotlySupply, default)[]; maxdepth = typemax(Int))
    end
end

struct _UnsupportedTrace <: AbstractTrace end

# Wait for the event. Use the channel's own deadline for abandoned replies
# as the backstop if Electron never sends it.
_wait_for_lifecycle(predicate) =
    timedwait(() -> predicate() === true, PlotlySupply._EC_SETTLE_TIMEOUT_S[]) === :ok

# The renderer holds the reply until the test releases it. Interrupt only
# once Julia has written the request and is waiting for that reply.
function _interrupt_request(f, app)
    state = PlotlySupply._ec_state(app)
    task = @async try
        f()
    catch err
        err isa InterruptException || rethrow()
        err
    end
    try
        @test _wait_for_lifecycle(() -> istaskdone(task) ||
            (islocked(app.comm_lock) && state.inflight === nothing))
    finally
        istaskdone(task) || schedule(task, InterruptException(); error = true)
    end
    @test fetch(task) isa InterruptException
    @test PlotlySupply._ec_owed(app) == 1
end

# Nested field of a layout, trace or attribute, e.g.
# `_lookup(fig.layout, :scene, :xaxis, :range)`; a missing level throws a KeyError.
function _lookup(obj, keys::Symbol...)
    for k in keys
        d = obj isa Union{PlotlyBase.Layout, PlotlyBase.GenericTrace} ? obj.fields : obj
        d isa PlotlyBase.PlotlyAttribute && (d = d.fields)
        d isa AbstractDict || throw(ArgumentError("_lookup: cannot index $(typeof(d)) with :$k"))
        obj = haskey(d, k) ? d[k] : haskey(d, String(k)) ? d[String(k)] : throw(KeyError(k))
    end
    return obj
end

# The figure options a constructor wrote; only the ones passed are checked.
function _test_cartesian_options(fig; title = nothing, xlabel = nothing, ylabel = nothing, xrange = nothing,
        yrange = nothing, width = nothing, height = nothing, fontsize = nothing, showgrid = nothing)
    for (path, want) in ((:title, :text) => title, (:xaxis, :title, :text) => xlabel, (:yaxis, :title, :text) => ylabel,
            (:xaxis, :range) => xrange, (:yaxis, :range) => yrange, (:width,) => width, (:height,) => height,
            (:font, :size) => fontsize, (:xaxis, :showgrid) => showgrid, (:yaxis, :showgrid) => showgrid)
        want === nothing || @test _lookup(fig.layout, path...) == want
    end
end

# A heatmap/contour trace draws `U[ix, iy]` at `(x[ix], y[iy])`: plotly.js gets
# the transpose of `U` (rows along y) with `transpose = true`.
function _test_field_trace(tr, type, x, y, U)
    @test tr[:type] == type && tr[:x] == x && tr[:y] == y
    @test tr[:transpose] === true && Matrix(tr[:z]) == permutedims(U)
end

# Axis type ("log", "linear", ...), "-" when none was written.
_axis_type(fig, axis::Symbol = :xaxis) =
    string(get(PlotlySupply._symbol_dict(get(fig.layout.fields, axis, nothing)), :type, "-"))

# Which of the two axes are logarithmic, with power-of-ten labels.
function _test_log_axes(fig; x::Bool, y::Bool)
    for (axis, islog) in ((:xaxis, x), (:yaxis, y))
        @test (_axis_type(fig, axis) == "log") == islog
        islog && @test _lookup(fig.layout, axis, :exponentformat) == "power"
    end
end

# plot_stem draws a trace of heads (markers) and one of stems (lines) per series.
function _stem_parts(fig)
    heads, stems = ([t for t in fig.data if t[:mode] == mode] for mode in ("markers", "lines"))
    @test length(heads) == length(stems) == length(fig.data) ÷ 2
    return heads, stems
end

# (tail, tip) of every arrow of a plot_quiver trace: its segments of two points
# (arrowheads have three), separated by `nothing`.
function _quiver_shafts(tr)
    points = [x === nothing ? nothing : (x, y) for (x, y) in zip(tr[:x], tr[:y])]
    gaps = [0; findall(isnothing, points); length(points) + 1]
    segments = [points[(a + 1):(b - 1)] for (a, b) in zip(gaps, gaps[2:end])]
    return [(s[1], s[2]) for s in segments if length(s) == 2]
end

_showlegends(traces) = [t[:showlegend] for t in traces]

# ── What a figure draws ──────────────────────────────────────────────

const _SVG_BOXES_JS = raw"""
(async function(svg_text, W, H, selectors) {
  const host = document.createElement('div');
  host.style.cssText = 'position:absolute;left:0;top:0';
  host.innerHTML = svg_text; document.body.appendChild(host);
  try {
    const svg = host.querySelector('svg');
    svg.setAttribute('width', W); svg.setAttribute('height', H);
    svg.getBoundingClientRect(); // start loading any fonts used by the new SVG
    await document.fonts.ready;
    const R = svg.getBoundingClientRect(), out = {plot: []};
    for (const s of selectors) {
      out[s] = [];
      for (const el of svg.querySelectorAll(s)) {
        const r = el.getBoundingClientRect();
        if (r.width > 0 && r.height > 0) out[s].push([r.left - R.left, r.top - R.top, r.right - R.left, r.bottom - R.top]);
      }
    }
    for (const g of svg.querySelectorAll('g.overplot > g')) {
      const m = /translate\(([-0-9.e]+),\s*([-0-9.e]+)\)/.exec(g.getAttribute('transform') || '');
      const cp = (g.getAttribute('clip-path') || '').match(/#([^)'"]+)/);
      const rect = cp && svg.querySelector('clipPath[id="' + cp[1] + '"] rect');
      if (m && rect) out.plot.push([+m[1], +m[2], +m[1] + +rect.getAttribute('width'), +m[2] + +rect.getAttribute('height')]);
    }
    return out;
  } finally { host.remove(); }
})
"""
# ("g-x2title" and "g-y3title" are the titles of later axes)
const _TITLE_SELECTORS = ["g.g-gtitle", "g[class^='g-x'][class\$='title']", "g[class^='g-y'][class\$='title']", "g.cbtitle"]
const _LEGENDS = "g.infolayer > g[class^=legend]"        # "legend", "legend2", ...
const _TEXT_SELECTORS = [_TITLE_SELECTORS; _LEGENDS; "g.xtick text"; "g.ytick text"; "g.annotation"; "g.cbaxis text"; "g.slicetext"; "text.axis-title";
    "g.angularaxistick text"; "g.radialaxistick text"]

# Drawn boxes [left, top, right, bottom] in px per CSS selector, "plot" for the
# Cartesian plot areas, and the size of the figure.
function _svg_boxes(fig, selectors = _TEXT_SELECTORS)
    layout = PlotlySupply._plot_obj(fig isa SubplotFigure ? fig.fig : fig).layout.fields
    W, H = get(layout, :width, 700), get(layout, :height, 500)
    svg = String(savefig(fig; format = "svg"))
    js = _SVG_BOXES_JS * "(" * join(PlotlyBase.JSON.json.((svg, W, H, selectors)), ",") * ")"
    found = PlotlySupply._with_export_window((ec, app, win, divid) -> PlotlySupply._ec_run(ec, win, js))
    return Dict(String(k) => [Float64.(b) for b in v] for (k, v) in found), W, H
end
# Opposite edges can each round by half a CSS pixel.
_overlap(a, b, px = 1) = min(a[3], b[3]) - max(a[1], b[1]) > px && min(a[4], b[4]) - max(a[2], b[2]) > px

# Text (and legend boxes) that leave the page, lie on other text, or, for
# titles, on a plot area.
function _collisions(fig)
    boxes, W, H = _svg_boxes(fig)
    items = [(s, b) for s in _TEXT_SELECTORS for b in boxes[s]]
    bad = Any[("off page", s, b) for (s, b) in items if b[1] < -1 || b[2] < -1 || b[3] > W + 1 || b[4] > H + 1]
    for i in eachindex(items), j in i+1:length(items)
        # Turned labels of one axis have overlapping upright boxes, and at the corner
        # of two axes the empty corners of the text boxes may meet.
        ticks = all(item -> endswith(item[1], "tick text"), (items[i], items[j]))
        ticks && items[i][1] == items[j][1] && continue
        # Allow for the descender space at a corner, in the actual tick font.
        clearance = ticks ? max(1, minimum(box[4] - box[2] for (_, box) in (items[i], items[j])) *
            PlotlySupply._TEXT_LINE_BELOW_EM / PlotlySupply._TEXT_PLAIN_LINE_EM) : 1
        _overlap(items[i][2], items[j][2], clearance) && push!(bad, (items[i], items[j]))
    end
    for (s, b) in items, area in boxes["plot"]
        s in _TITLE_SELECTORS && _overlap(b, area) && push!(bad, (s, b, "plot", area))
    end
    return bad
end
