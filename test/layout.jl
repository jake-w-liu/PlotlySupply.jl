using Test, PlotlySupply, Dates
using PlotlySupply.PlotlyBase
import PlotlySupply.PlotlyBase.JSON

# Layout group: subplots grids and their per-cell verbs, shared axes, insets,
# cell legends and colorbars, the layout the finalizer settles (tight field
# ranges, equal aspect, room for bars and titles, margins), and partial layout
# merges that keep the user's styling.

const _LY = PlotlySupply

_lf(v) = v isa PlotlyBase.PlotlyAttribute ? v.fields : v
_lplot(fig) = fig isa SubplotFigure ? fig.plot : fig
_lay(fig) = _lplot(fig).layout.fields
_ax(fig, key) = _lf(_lay(fig)[key])
_axget(fig, key, name) = get(_lf(get(_lay(fig), key, Dict{Symbol,Any}())), name, nothing)
_dom(fig, key) = Float64.(collect(_ax(fig, key)[:domain]))
_span(d) = d[2] - d[1]
_bar(trace) = _lf(get(trace.fields, :colorbar, nothing))
_margin(fig, side) = get(_lf(get(_lay(fig), :margin, Dict{Symbol,Any}())), side, nothing)
_json(fig) = JSON.json(_lplot(fig))
_settled(fig) = _LY._finalize_figure!(fig) === false
_err(f) = try f(); nothing catch e; e end
_names(fig) = [string(get(_lf(a), :name, "")) for a in get(_lay(fig), :annotations, Any[])]
_annotation(fig, name) = _lf(only(a for a in _lay(fig)[:annotations] if get(_lf(a), :name, "") == name))

# Boxes ([left, top, right, bottom], px of the layout) of the visible elements
# of `fig`'s SVG export (`width` x `height` px, the layout size by default)
# that match each CSS selector of `selectors` (name => selector), measured by
# the export renderer: where plotly.js draws a decoration, which the layout
# alone cannot show. For names in `local_boxes`, report the SVG box before
# transforms, e.g. a tick label's width before rotation. The plot area comes as
# "plotarea:<subplot>" ("plotarea:xy", "plotarea:x2y2", ...).
const _SVG_BOXES_JS = raw"""
(async function(svgText, W, H, selectors, localBoxes) {
  const host = document.createElement('div');
  host.style.position = 'absolute'; host.style.left = '0px'; host.style.top = '0px';
  host.innerHTML = svgText; document.body.appendChild(host);
  try {
    const svg = host.querySelector('svg');
    svg.setAttribute('width', W); svg.setAttribute('height', H);
    await new Promise(r => setTimeout(r, 50));
    const R = svg.getBoundingClientRect();
    const sx = W / R.width, sy = H / R.height;
    const visible = el => {
      for (let e = el; e && e !== svg; e = e.parentElement) {
        const cs = window.getComputedStyle(e);
        if (cs.display === 'none' || cs.visibility === 'hidden' || cs.opacity === '0') return false;
      }
      return true;
    };
    const out = {};
    for (const name in selectors) {
      out[name] = [];
      svg.querySelectorAll(selectors[name]).forEach(el => {
        if (!visible(el)) return;
        if (localBoxes.includes(name)) {
          const b = el.getBBox();
          out[name].push([b.x, b.y, b.x + b.width, b.y + b.height]);
          return;
        }
        const r = el.getBoundingClientRect();
        if (r.width === 0 && r.height === 0) return;
        out[name].push([(r.left - R.left) * sx, (r.top - R.top) * sy, (r.right - R.left) * sx, (r.bottom - R.top) * sy]);
      });
    }
    // The plot areas of the Cartesian subplots ("plotarea:xy", "plotarea:x2y2", ...):
    // the clip rectangle of each subplot's plot group, where it is translated to.
    svg.querySelectorAll('g.overplot > g').forEach(g => {
      const m = /translate\(([-0-9.e]+),\s*([-0-9.e]+)\)/.exec(g.getAttribute('transform') || '');
      const cp = (g.getAttribute('clip-path') || '').match(/#([^)'"]+)/);
      if (!m || !cp) return;
      const rect = svg.querySelector('clipPath[id="' + cp[1] + '"] rect');
      if (!rect) return;
      const x0 = parseFloat(m[1]), y0 = parseFloat(m[2]);
      out['plotarea:' + g.getAttribute('class')] = [[x0, y0, x0 + parseFloat(rect.getAttribute('width')),
        y0 + parseFloat(rect.getAttribute('height'))]];
    });
    return out;
  } finally { host.remove(); }
})
"""
function _svg_boxes(fig, selectors::AbstractDict; width = nothing, height = nothing, local_boxes = String[])
    W = something(width, get(_lay(fig), :width, 700))
    H = something(height, get(_lay(fig), :height, 500))
    svg = String(width === nothing ? savefig(fig; format = "svg") : savefig(fig; format = "svg", width, height))
    js = _SVG_BOXES_JS * "(" * JSON.json(svg) * ", $(W), $(H), " * JSON.json(selectors) * ", " * JSON.json(local_boxes) * ")"
    found = _LY._with_export_window() do ec, app, win, divid
        _LY._ec_run(ec, win, js)
    end
    return Dict(String(k) => [Float64.(b) for b in v] for (k, v) in found)
end
# Whether boxes `a` and `b` overlap by more than `tol` px in both directions.
_boxes_overlap(a, b; tol = 0.5) = min(a[3], b[3]) - max(a[1], b[1]) > tol && min(a[4], b[4]) - max(a[2], b[2]) > tol

function _title_text(axis)
    t = get(_lf(axis), :title, nothing)
    t isa AbstractString && return t
    t === nothing && return nothing
    return get(_lf(t), :text, nothing)
end

# The autorange clamp (clipmin, clipmax) plotly applies to an axis, or nothing.
function _clip(fig, key)
    o = _axget(fig, key, :autorangeoptions)
    o === nothing && return nothing
    o = _lf(o)
    (haskey(o, :clipmin) && haskey(o, :clipmax)) || return nothing
    return (Float64(o[:clipmin]), Float64(o[:clipmax]))
end

const _HX = collect(0.0:0.5:4.0)          # heatmap centres; cell edges at -0.25 and 4.25
const _HY = collect(0.0:0.5:2.0)          # cell edges at -0.25 and 2.25
const _HZ = [sin(a) * cos(b) for a in _HX, b in _HY]

@testset "layout" begin

# ---------------------------------------------------------------------------
# subplots(): grid options
# ---------------------------------------------------------------------------

@testset "subplots: title, size, spacing, ratios and validation" begin
    sf = subplots(1, 2; sync = false)
    @test !any(haskey(_lay(sf), k) for k in (:title, :width, :height))
    t = subplots(2, 1; sync = false, title = "Overview", width = 700, height = 500, window_title = "W")
    @test _lf(_lay(t)[:title])[:text] == "Overview"
    @test (_lay(t)[:width], _lay(t)[:height]) == (700, 500)

    spaced = subplots(1, 3; sync = false, horizontal_spacing = 0.1)
    @test _dom(spaced, :xaxis2)[1] - _dom(spaced, :xaxis)[2] ≈ 0.1

    tall = subplots(2, 1; sync = false, height_ratios = [3, 1])
    @test _dom(tall, :yaxis)[1] > _dom(tall, :yaxis2)[2]
    @test _span(_dom(tall, :yaxis)) ≈ 3 * _span(_dom(tall, :yaxis2))
    wide = subplots(1, 2; sync = false, width_ratios = [1, 2])
    @test _span(_dom(wide, :xaxis2)) ≈ 2 * _span(_dom(wide, :xaxis))
    bl = subplots(2, 1; sync = false, start_cell = "bottom-left", height_ratios = [1, 1])
    @test _span(_dom(bl, :yaxis)) ≈ _span(_dom(bl, :yaxis2))

    for key in (:xaxis, :yaxis2)
        @test _ax(tall, key)[:linecolor] == "#000000" && _ax(tall, key)[:mirror] == true &&
            _ax(tall, key)[:showline] == true
    end

    bad = Any[
        () -> subplots(1, 1; sync = false, width = -1),
        () -> subplots(1, 1; sync = false, height = Inf),
        () -> subplots(true, 1; sync = false),
        () -> subplots(1, 1; sync = false, rows = 2),
        () -> subplots(1, 1; sync = false, legend_inset = (NaN, 0.1)),
        () -> subplots(1, 1; sync = false, legend_borderwidth = -1),
        () -> subplots(1, 1; sync = false, legend_bgcolor = "notacolour"),
        () -> subplots(1, 3; sync = false, horizontal_spacing = 0.5),   # 2 gaps fill the row
        () -> subplots(1, 3; sync = false, horizontal_spacing = -0.1),
        () -> subplots(3, 1; sync = false, vertical_spacing = 0.6),
        () -> subplots(1, 2; sync = false, shared_xaxes = "bogus"),
        () -> subplots(1, 2; sync = false, column_titles = ["a", "b", "c"]),
        () -> subplots(2, 1; sync = false, start_cell = "middle"),
        () -> subplots(2, 1; sync = false, start_cell = "bottom-left", height_ratios = [3, 1]),
        () -> subplots(2, 1; sync = false, height_ratios = [1, 2, 3]),
        () -> subplots(2, 1; sync = false, height_ratios = [1, 0]),
        () -> subplots(2, 1; sync = false, height_ratios = [1, 2], row_heights = [0.5, 0.5]),
        () -> subplots(1, 2; sync = false, width_ratios = [1, 2], column_widths = [0.5, 0.5]),
    ]
    for f in bad
        @test _err(f) isa ArgumentError
    end
    # Counts outside Int are checked before the conversion to Int.
    for (call, needle) in ((() -> subplots(-Int128(2)^70, 1; sync = false), "subplots: `rows` must be positive"),
            (() -> subplots(1, -Int128(2)^70; sync = false), "subplots: `cols` must be positive"),
            (() -> subplots(typemin(Int), 1; sync = false), "subplots: `rows` must be positive"),
            (() -> subplots(Int128(2)^70, 1; sync = false), "subplots: `rows` = 1180591620717411303424 exceeds"))
        e = _err(call)
        @test e isa ArgumentError && startswith(e.msg, needle)
    end
    @test size(subplots(UInt8(2), Int128(1); sync = false).plot.layout.subplots.grid_ref) == (2, 1)
    e = _err(() -> subplots(1, 3; sync = false, horizontal_spacing = 1.5))
    @test e isa ArgumentError && occursin("horizontal_spacing", e.msg)

    # Legend box colours: normalised, defaults from the active template.
    styled = subplots(1, 1; sync = false, legend_bgcolor = "white", legend_bordercolor = "0.5")
    @test (styled.legend_bgcolor, styled.legend_bordercolor, styled.legend_borderwidth) == ("#FFFFFF", "#808080", 1.0)
    named = subplots(1, 1; sync = false, legend_bgcolor = :red, legend_bordercolor = SubString("blue", 1))
    @test (named.legend_bgcolor, named.legend_bordercolor) == ("#FF0000", "#0000FF")
    light = subplots(1, 1; sync = false)
    @test (light.legend_bgcolor, light.legend_bordercolor) == ("rgba(255,255,255,0.72)", "rgba(0,0,0,0.15)")
    dark = with_style(() -> subplots(1, 1; sync = false); template = :plotly_dark)
    @test (dark.legend_bgcolor, dark.legend_bordercolor) == ("rgba(17,17,17,0.72)", "rgba(255,255,255,0.25)")
end

@testset "per-cell mutators leave the figure's font, title and size alone" begin
    font(fig) = deepcopy(_lf(get(_lay(fig), :font, Dict{Symbol, Any}())))
    axis_fonts(fig) = [repr(get(_ax(fig, key), name, nothing)) for key in (:xaxis, :xaxis2, :yaxis, :yaxis2) for name in (:tickfont, :title)]
    for style in (:default, :ieee)
        sf = with_style(style) do
            s = subplots(1, 2; sync = false, title = "Fig")
            plot_scatter!(s, 1:3, [1.0, 2, 3]; row = 1, col = 1, xlabel = "x", legend = "a")
            s
        end
        before = (font(sf), axis_fonts(sf), _lf(_lay(sf)[:title])[:text])
        @test_logs (:warn, r"ignores figure-level keyword\(s\) \[:fontsize\]") with_style(style) do
            plot_scatter!(sf, 1:3, [1.0, 2, 3]; row = 1, col = 2, xlabel = "x", fontsize = 22, legend = "b")
        end
        @test (font(sf), axis_fonts(sf)[1:2], _lf(_lay(sf)[:title])[:text]) == (before[1], before[2][1:2], before[3])
        @test get(_lf(get(_ax(sf, :xaxis2), :title, Dict{Symbol, Any}())), :font, nothing) ==
            get(_lf(get(_ax(sf, :xaxis), :title, Dict{Symbol, Any}())), :font, nothing)
        # `fontsize = 0` leaves it unchanged without a warning; an invalid one
        # is an ArgumentError before any change.
        @test_logs plot_scatter!(sf, 1:3, [2.0, 3, 4]; row = 1, col = 2, fontsize = 0)
        snapshot = _json(sf)
        e = _err(() -> plot_scatter!(sf, 1:3, [1.0, 2, 3]; row = 1, col = 2, fontsize = -1))
        @test e isa ArgumentError && startswith(e.msg, "plot_scatter!: `fontsize`") && _json(sf) == snapshot
    end
end

@testset "grid titles: mathtext, names, fonts, title! and validation" begin
    sf = subplots(2, 2; sync = false, subplot_titles = ["Panel \$a\$" "b"; "c\nd" missing],
        column_titles = ["col \$x\$", "c2"], row_titles = ["r1", "row \$\\alpha\$"],
        x_title = "X \$t\$ (s)", y_title = "Y \$v\$")
    texts = [_lf(a)[:text] for a in _lay(sf)[:annotations]]
    @test texts == ["\$\\text{Panel }a\$", "b", "c<br>d", "\$\\text{col }x\$", "c2",
        "r1", "\$\\text{row }\\alpha\$", "\$\\text{X }t\\text{ (s)}\$", "\$\\text{Y }v\$"]
    @test _names(sf) == ["plotlysupply:title:1:1", "plotlysupply:title:1:2", "plotlysupply:title:2:1",
        "plotlysupply:title!:1:1:column", "plotlysupply:title!:1:2:column",
        "plotlysupply:title!:1:2:row", "plotlysupply:title!:2:2:row",
        "plotlysupply:x_title", "plotlysupply:y_title"]
    # A flat list is read row-major over the occupied cells.
    flat = subplots(2, 2; sync = false, specs = [Spec() Spec(); Spec(colspan = 2) missing], subplot_titles = ["p", "q", "r"])
    @test [_lf(a)[:text] for a in _lay(flat)[:annotations]] == ["p", "q", "r"]
    for f in (() -> subplots(1, 2; sync = false, subplot_titles = ["\$a", "b"]),
              () -> subplots(1, 2; sync = false, subplot_titles = [1, 2]),
              () -> subplots(1, 2; sync = false, subplot_titles = "AB"),
              () -> subplots(1, 2; sync = false, column_titles = ["a"]),
              () -> subplots(2, 1; sync = false, row_titles = ["a", 1]),
              () -> subplots(1, 2; sync = false, x_title = 3),
              () -> subplots(1, 2; sync = false, y_title = "\$x"))
        @test _err(f) isa ArgumentError
    end

    # Sizes: plotly's 16 by default, the style's title size under a journal
    # style; set_fonts! (figure or one cell) restyles them.
    sizes(f) = [_lf(_lf(a)[:font])[:size] for a in _lay(f)[:annotations]]
    plain = subplots(1, 2; sync = false, subplot_titles = ["a" "b"])
    @test all(==(16), sizes(plain))
    ieee = with_style(:ieee) do
        subplots(2, 2; sync = false, subplot_titles = ["a" "b"; "c" "d"], x_title = "X", y_title = "Y")
    end
    jsize = with_style(() -> _LY._active_style().title_fontsize, :ieee)
    @test all(s -> s ≈ jsize, sizes(ieee))
    set_fonts!(ieee; title = 20)
    set_fonts!(ieee; row = 1, col = 2, title = 9)
    @test sizes(ieee) == [20, 9, 20, 20, 20, 20]
    # title! replaces the cell's grid title.
    title!(ieee, "new b"; row = 1, col = 2)
    texts = [_lf(a)[:text] for a in _lay(ieee)[:annotations]]
    @test count(==("new b"), texts) == 1 && !("b" in texts)

    # x_title / y_title sit past the outer tick labels, with margin for them.
    g = subplots(2, 2; sync = false, x_title = "Shared x title", y_title = "Shared y title (units)")
    for r in 1:2, c in 1:2
        plot_scatter!(g, 1:10, 1000 .* (1:10); row = r, col = c)
    end
    yt = _annotation(g, "plotlysupply:y_title")
    xt = _annotation(g, "plotlysupply:x_title")
    @test yt[:xanchor] == "right" && yt[:xshift] < -20
    @test xt[:yanchor] == "top" && xt[:yshift] < -15
    @test _margin(g, :l) > -yt[:xshift] && _margin(g, :b) > -xt[:yshift]
    # They are named so that a user can move them: a title the user moved
    # stays where they put it (a `yshift` of theirs was reset on every
    # finalize), one they did not move follows the figure.
    anns = collect(Any, _lay(g)[:annotations])
    i = findfirst(==("plotlysupply:x_title"), _names(g))
    moved = _lf(anns[i]) isa AbstractDict ? copy(_lf(anns[i])) : Dict{Symbol, Any}(_lf(anns[i]))
    moved[:yshift] = -60
    anns[i] = attr(; moved...)
    relayout!(g; annotations = anns)
    figsize!(g, 520, 380)
    ylabel!(g, "y (units)"; row = 1, col = 1)
    @test _annotation(g, "plotlysupply:x_title")[:yshift] == -60
    @test _annotation(g, "plotlysupply:y_title")[:xshift] < yt[:xshift] - 10
    @test _settled(g)
end

# ---------------------------------------------------------------------------
# Per-cell verbs and the error contract
# ---------------------------------------------------------------------------

@testset "update_*! verbs address one cell, or every cell without row/col" begin
    sf = subplots(1, 2; sync = false)
    domain = _dom(sf, :xaxis2)
    @test update_xaxes!(sf; row = 1, col = 2, showgrid = false, title_text = "t2") === sf
    @test _ax(sf, :xaxis2)[:showgrid] == false && _title_text(_ax(sf, :xaxis2)) == "t2"
    @test _dom(sf, :xaxis2) == domain && get(_ax(sf, :xaxis), :showgrid, true) != false
    @test (sf.current_row, sf.current_col) == (1, 2)
    update_yaxes!(sf; row = 1, col = 1, type = "log")
    @test _ax(sf, :yaxis)[:type] == "log" && !haskey(_ax(sf, :yaxis2), :type)
    update_xaxes!(sf; zeroline = true)
    @test _ax(sf, :xaxis)[:zeroline] == true && _ax(sf, :xaxis2)[:zeroline] == true
    for f in (() -> update_xaxes!(sf; row = 1, showgrid = true),
              () -> update_xaxes!(sf; row = 3, col = 1, showgrid = true),
              () -> update_yaxes!(sf; row = 1, col = 1, secondary_y = true, type = "log"))
        @test _err(f) isa ArgumentError
    end

    sec = subplots(1, 1; sync = false, specs = fill(Spec(secondary_y = true), 1, 1))
    plot_scatter!(sec, [1.0, 2.0], [3.0, 4.0]; secondary_y = true)
    update_yaxes!(sec; row = 1, col = 1, secondary_y = true, type = "log")
    @test _ax(sec, :yaxis2)[:type] == "log" && !haskey(_ax(sec, :yaxis), :type)

    # Annotations and shapes on a cell's axes (paper ones are left alone).
    relayout!(sf; annotations = [attr(text = "a", x = 0, y = 0, xref = "x", yref = "y"),
            attr(text = "b", x = 0, y = 0, xref = "x2", yref = "y2"),
            attr(text = "c", x = 0.5, y = 0.5, xref = "x2 domain", yref = "y2 domain"),
            attr(text = "p", x = 0.5, y = 1, xref = "paper", yref = "paper")],
        shapes = [attr(type = "line", x0 = 0, x1 = 1, y0 = 0, y1 = 1, xref = "x", yref = "y"),
            attr(type = "line", x0 = 0, x1 = 1, y0 = 0, y1 = 1, xref = "x2", yref = "y2")])
    update_annotations!(sf; row = 1, col = 2, font_color = "red")
    @test [get(_lf(get(_lf(a), :font, attr())), :color, nothing) for a in _lay(sf)[:annotations]] ==
        [nothing, "red", "red", nothing]
    update_shapes!(sf; row = 1, col = 1, line_width = 3)
    @test [get(_lf(get(_lf(s), :line, attr())), :width, nothing) for s in _lay(sf)[:shapes]] == [3, nothing]
    update_annotations!(sf; opacity = 0.5)
    @test all(_lf(a)[:opacity] == 0.5 for a in _lay(sf)[:annotations])

    images = subplots(1, 2; sync = false)
    relayout!(images; images = [attr(source = "a.png", xref = "x", yref = "y", x = 0, y = 0, sizex = 1, sizey = 1),
        attr(source = "b.png", xref = "x2 domain", yref = "y2 domain", x = 0, y = 0, sizex = 1, sizey = 1)])
    update_images!(images; row = 1, col = 2, opacity = 0.4)
    @test [get(_lf(i), :opacity, nothing) for i in _lay(images)[:images]] == [nothing, 0.4]

    # Non-Cartesian cells: their own verbs; the wrong family is an ArgumentError.
    scenes = subplots(1, 2; sync = false, specs = [Spec(kind = "scene") Spec(kind = "scene")])
    update_scenes!(scenes; row = 1, col = 2, aspectmode = "cube")
    @test _ax(scenes, :scene2)[:aspectmode] == "cube" && !haskey(_ax(scenes, :scene), :aspectmode)
    update_scenes!(scenes; dragmode = "orbit")
    @test _ax(scenes, :scene)[:dragmode] == "orbit" && _ax(scenes, :scene2)[:dragmode] == "orbit"
    mixed = subplots(1, 3; sync = false, specs = [Spec(kind = "polar") Spec(kind = "ternary") Spec()])
    update_polars!(mixed; row = 1, col = 1, bgcolor = "#eeeeee")
    @test _ax(mixed, :polar)[:bgcolor] == "#eeeeee"
    update_ternaries!(mixed; row = 1, col = 2, sum = 100)
    @test _ax(mixed, :ternary)[:sum] == 100
    for f in (() -> update_polars!(mixed; row = 1, col = 3, bgcolor = "#eeeeee"),
              () -> update_xaxes!(mixed; row = 1, col = 1, showgrid = false),
              () -> update_scenes!(mixed; row = 1, col = 2, aspectmode = "cube"),
              () -> update_annotations!(mixed; row = 1, col = 1, opacity = 1),
              () -> update_annotations!(mixed; row = 1, opacity = 1))
        @test _err(f) isa ArgumentError
    end

    maps = subplots(1, 3; sync = false, specs = [Spec(kind = "geo") Spec(kind = "mapbox") Spec(kind = "map")])
    snapshot = _json(maps)
    @test _err(() -> update_geos!(maps; row = 1, col = 2, showland = true)).msg ==
        "update_geos!: subplot cell (1, 2) is a 'mapbox' cell, not a 'geo' cell."
    @test _err(() -> update_maps!(maps; row = 99, col = 3, zoom = 2)).msg == "update_maps!: `row` must be in 1:1; got 99."
    @test _err(() -> update_maps!(maps; row = 1, col = nothing, zoom = 2)).msg ==
        "update_maps!: `row` and `col` must be provided together."
    @test startswith(_err(() -> update_mapboxes!(maps; row = 1, col = 2, zoom = Inf)).msg, "update_mapboxes!: mapbox: zoom")
    @test startswith(_err(() -> plot_scattermap!(maps, [0.0, 1.0], [0.0, 1.0]; row = 1, col = 2)).msg, "plot_scattermap!: ")
    @test _json(maps) == snapshot
    update_maps!(maps; row = 1, col = 3, zoom = 3)
    map_key = only(first(maps.plot.layout.subplots.grid_ref[1, 3]).layout_keys)
    @test _ax(maps, map_key)[:zoom] == 3
    update_geos!(maps; row = 1, col = 1, showland = true)
    @test _ax(maps, :geo)[:showland] === true
end

@testset "cell errors name the public function and change nothing" begin
    sf = subplots(1, 2; sync = false, specs = [Spec(kind = "polar") Spec(kind = "xy")])
    for (call, who) in (
        (() -> add_trace!(sf, scatter(x = [1], y = [1]); row = 1, col = 1), "add_trace!"),
        (() -> plot_scatter!(sf, [1.0], [1.0]; row = 1, col = 1), "plot_scatter!"),
        (() -> plot_scatter!(sf, [1.0], [1.0]; row = true, col = 1), "plot_scatter!"),
        (() -> plot_scatter!(sf, [1.0], [1.0]; show = true), "plot_scatter!"),
        (() -> plot_heatmap!(sf, rand(2, 2); row = 3, col = 1), "plot_heatmap!"),
        (() -> plot!(sf, [1.0, 2.0], [1.0, 2.0]; row = 1, col = 2, secondary_y = true), "plot!"),
        (() -> subplot!(sf, 5), "subplot!"),
        (() -> subplot!(sf, 1, 3), "subplot!"),
    )
        e = _err(call)
        @test e isa ArgumentError && startswith(e.msg, who * ":")
    end
    e = _err(() -> xlabel!(sf, "x"; row = 1, col = 1))
    @test e isa ArgumentError && occursin("this cell is :polar", e.msg)
    e = _err(() -> plot_scatter!(sf, [1.0, 2.0], [1.0, 2.0]; row = 1, col = 2, secondary_y = true))
    @test occursin("secondary y-axis", e.msg)
    @test isempty(sf.plot.data) && (sf.current_row, sf.current_col) == (1, 1)
end

@testset "every exported mutator reaches cell (2, 2); an out-of-grid cell is an ArgumentError" begin
    image = attr(source = "data:image/png;base64,iVBORw0KGgo=", x = 0, y = 1, sizex = 0.2, sizey = 0.2)
    geojson = Dict("type" => "FeatureCollection", "features" => [Dict("type" => "Feature", "id" => "A",
        "properties" => Dict(), "geometry" => Dict("type" => "Polygon",
        "coordinates" => [[[0, 0], [1, 0], [1, 1], [0, 1], [0, 0]]]))])
    grid3(f) = [f(i, j, k) for i in 0.0:1, j in 0.0:1, k in 0.0:1]
    none = sf -> nothing
    xy! = sf -> plot_scatter!(sf, [1.0, 2.0], [1.0, 2.0]; row = 2, col = 2)
    dates! = sf -> plot_scatter!(sf, [Date(2008, 1, 1) + Month(i) for i in 0:24], collect(1.0:25.0); row = 2, col = 2)
    heat! = sf -> plot_heatmap!(sf, [1.0 2.0; 3.0 4.0]; row = 2, col = 2)
    pts3! = sf -> plot_scatter3d!(sf, [0.0, 1], [0.0, 1], [0.0, 1]; row = 2, col = 2)
    calls = Any[
        ("add_hline!", "xy", none, (sf, rc) -> add_hline!(sf, 0.5; rc...)),
        ("add_hrect!", "xy", none, (sf, rc) -> add_hrect!(sf, 0.2, 0.4; rc...)),
        ("add_vline!", "xy", none, (sf, rc) -> add_vline!(sf, 1.5; rc...)),
        ("add_vrect!", "xy", none, (sf, rc) -> add_vrect!(sf, 1, 2; rc...)),
        ("add_shape!", "xy", none, (sf, rc) -> add_shape!(sf, rect(1, 2, 0.1, 0.2); rc...)),
        ("add_layout_image!", "xy", none, (sf, rc) -> add_layout_image!(sf, image; rc...)),
        ("add_recession_bands!", "xy", dates!, (sf, rc) -> add_recession_bands!(sf; rc...)),
        ("add_trace!", "xy", none, (sf, rc) -> add_trace!(sf, scatter(x = [1, 2], y = [1, 2]); rc...)),
        ("addtraces!", "xy", none, (sf, rc) -> addtraces!(sf, scatter(x = [1, 2], y = [1, 2]); rc...)),
        ("annotate!", "xy", none, (sf, rc) -> annotate!(sf, 1, 1, "a"; rc...)),
        ("annotate!", "scene", pts3!, (sf, rc) -> annotate!(sf, 0, 0, 0, "a"; rc...)),
        ("arc!", "xy", none, (sf, rc) -> arc!(sf, 0, 0, 1, 0, 90; rc...)),
        ("arrow!", "xy", none, (sf, rc) -> arrow!(sf, 0, 0, 1, 1; rc...)),
        ("axis_equal!", "xy", xy!, (sf, rc) -> axis_equal!(sf; rc...)),
        ("axis_off!", "xy", none, (sf, rc) -> axis_off!(sf; rc...)),
        ("circle!", "xy", none, (sf, rc) -> circle!(sf, 0, 0, 1; rc...)),
        ("colorbar!", "xy", heat!, (sf, rc) -> colorbar!(sf; rc..., title = "c")),
        ("deletetraces!", "xy", none, (sf, rc) -> deletetraces!(sf, 1; rc...)),
        ("ellipse!", "xy", none, (sf, rc) -> ellipse!(sf, 0, 0, 1, 0.5; rc...)),
        ("extendtraces!", "xy", none, (sf, rc) -> extendtraces!(sf, Dict(:y => [[1.0]]), [1]; rc...)),
        ("figsize!", "xy", none, (sf, rc) -> figsize!(sf, 600, 400; rc...)),
        ("grid!", "xy", none, (sf, rc) -> grid!(sf; rc...)),
        ("hline!", "xy", none, (sf, rc) -> hline!(sf, 0.5; rc...)),
        ("hspan!", "xy", none, (sf, rc) -> hspan!(sf, 0.2, 0.4; rc...)),
        ("inset!", "xy", none, (sf, rc) -> inset!(sf, (0.6, 0.6, 0.3, 0.3); rc...)),
        ("legend_entry!", "xy", none, (sf, rc) -> legend_entry!(sf, "lbl"; rc...)),
        ("movetraces!", "xy", none, (sf, rc) -> movetraces!(sf, 1, 1; rc...)),
        ("panel_labels!", "xy", none, (sf, rc) -> panel_labels!(sf; rc...)),
        ("plot!", "xy", none, (sf, rc) -> plot!(sf, [1.0, 2, 3], [1.0, 2, 3]; rc...)),
        ("plot_area!", "xy", none, (sf, rc) -> plot_area!(sf, [1.0, 2, 3], [1.0, 2, 3]; rc...)),
        ("plot_band!", "xy", none, (sf, rc) -> plot_band!(sf, [1.0, 2, 3], [0.0, 0, 0], [1.0, 1, 1]; rc...)),
        ("plot_bar!", "xy", none, (sf, rc) -> plot_bar!(sf, ["a", "b"], [1, 2]; rc...)),
        ("plot_box!", "xy", none, (sf, rc) -> plot_box!(sf, [1.0, 2, 3]; rc...)),
        ("plot_candlestick!", "xy", none, (sf, rc) -> plot_candlestick!(sf, 1:2, [2, 3], [3, 4], [1.5, 2.5], [2.8, 2.6]; rc...)),
        ("plot_choropleth!", "geo", none, (sf, rc) -> plot_choropleth!(sf, ["Italy"], [2.0]; rc...)),
        ("plot_choroplethmap!", "map", none, (sf, rc) -> plot_choroplethmap!(sf, geojson, ["A"], [1.0]; rc...)),
        ("plot_choroplethmapbox!", "mapbox", none, (sf, rc) -> plot_choroplethmapbox!(sf, geojson, ["A"], [1.0]; rc...)),
        ("plot_complex!", "xy", none, (sf, rc) -> plot_complex!(sf, [1 + 1im, 2 + 0.5im]; rc...)),
        ("plot_contour!", "xy", none, (sf, rc) -> plot_contour!(sf, [1.0 2.0; 3.0 4.0]; rc...)),
        ("plot_densitymap!", "map", none, (sf, rc) -> plot_densitymap!(sf, [0.0, 1], [0.0, 1]; rc...)),
        ("plot_densitymapbox!", "mapbox", none, (sf, rc) -> plot_densitymapbox!(sf, [0.0, 1], [0.0, 1], [1.0, 2]; rc...)),
        ("plot_ecdf!", "xy", none, (sf, rc) -> plot_ecdf!(sf, [1.0, 2, 3]; rc...)),
        ("plot_funnel!", "xy", none, (sf, rc) -> plot_funnel!(sf, [90, 70, 40], ["A", "B", "C"]; rc...)),
        ("plot_funnelarea!", "domain", none, (sf, rc) -> plot_funnelarea!(sf, [3, 2, 1]; rc...)),
        ("plot_heatmap!", "xy", none, (sf, rc) -> plot_heatmap!(sf, [1.0 2.0; 3.0 4.0]; rc...)),
        ("plot_histogram!", "xy", none, (sf, rc) -> plot_histogram!(sf, [1.0, 2, 2, 3]; rc...)),
        ("plot_histogram2d!", "xy", none, (sf, rc) -> plot_histogram2d!(sf, [1.0, 2, 3], [1.0, 2, 3]; rc...)),
        ("plot_hlines!", "xy", none, (sf, rc) -> plot_hlines!(sf, [1.0, 2], 0, 1; rc...)),
        ("plot_image!", "xy", none, (sf, rc) -> plot_image!(sf, fill(UInt8(200), 2, 2, 3); rc...)),
        ("plot_indicator!", "domain", none, (sf, rc) -> plot_indicator!(sf, 5; rc...)),
        ("plot_isosurface!", "scene", none, (sf, rc) -> plot_isosurface!(sf, grid3((i, j, k) -> i), grid3((i, j, k) -> j),
            grid3((i, j, k) -> k), grid3((i, j, k) -> i + j + k); rc...)),
        ("plot_kde!", "xy", none, (sf, rc) -> plot_kde!(sf, [1.0, 2, 2.5, 3, 4]; rc...)),
        ("plot_matrix!", "xy", none, (sf, rc) -> plot_matrix!(sf, [1.0 2.0; 3.0 4.0]; rc...)),
        ("plot_mesh3d!", "scene", none, (sf, rc) -> plot_mesh3d!(sf, [0.0, 1, 0, 0], [0.0, 0, 1, 0], [0.0, 0, 0, 1]; rc...)),
        ("plot_ohlc!", "xy", none, (sf, rc) -> plot_ohlc!(sf, 1:2, [2, 3], [3, 4], [1.5, 2.5], [2.8, 2.6]; rc...)),
        ("plot_parcoords!", "domain", none, (sf, rc) -> plot_parcoords!(sf, ["a" => [1, 2, 3], "b" => [3, 1, 2]]; rc...)),
        ("plot_pcolormesh!", "xy", none, (sf, rc) -> plot_pcolormesh!(sf, 0.0:2, 0.0:2, [1.0 2.0; 3.0 4.0]; rc...)),
        ("plot_pie!", "domain", none, (sf, rc) -> plot_pie!(sf, [1, 2]; rc...)),
        ("plot_polygons!", "xy", none, (sf, rc) -> plot_polygons!(sf, [[0.0, 1.0, 1.0]], [[0.0, 0.0, 1.0]]; rc...)),
        ("plot_polygons3d!", "scene", none, (sf, rc) -> plot_polygons3d!(sf, [[0.0 0 2; 1 0 2; 1 1 2; 0 1 2]]; rc...)),
        ("plot_quiver!", "xy", none, (sf, rc) -> plot_quiver!(sf, [0.0, 1], [0.0, 1], [1.0, 1], [1.0, 1]; rc...)),
        ("plot_quiver3d!", "scene", none, (sf, rc) -> plot_quiver3d!(sf, [0.0, 1], [0.0, 1], [0.0, 1], [1.0, 1], [1.0, 1], [1.0, 1]; rc...)),
        ("plot_sankey!", "domain", none, (sf, rc) -> plot_sankey!(sf, [0, 1], [1, 2], [5, 3]; rc...)),
        ("plot_scatter!", "xy", none, (sf, rc) -> plot_scatter!(sf, [1.0, 2], [1.0, 2]; rc...)),
        ("plot_scatter3d!", "scene", none, (sf, rc) -> plot_scatter3d!(sf, [0.0, 1], [0.0, 1], [0.0, 1]; rc...)),
        ("plot_scattergeo!", "geo", none, (sf, rc) -> plot_scattergeo!(sf, [0.0, 10], [0.0, 10]; rc...)),
        ("plot_scattermap!", "map", none, (sf, rc) -> plot_scattermap!(sf, [0.0, 10], [0.0, 10]; rc...)),
        ("plot_scattermapbox!", "mapbox", none, (sf, rc) -> plot_scattermapbox!(sf, [0.0, 10], [0.0, 10]; rc...)),
        ("plot_scatterpolar!", "polar", none, (sf, rc) -> plot_scatterpolar!(sf, [1.0, 2], [0.0, 90]; rc...)),
        ("plot_segments!", "xy", none, (sf, rc) -> plot_segments!(sf, [0.0], [0.0], [1.0], [1.0]; rc...)),
        ("plot_segments3d!", "scene", none, (sf, rc) -> plot_segments3d!(sf, [0.0], [0.0], [0.0], [1.0], [1.0], [1.0]; rc...)),
        ("plot_stem!", "xy", none, (sf, rc) -> plot_stem!(sf, [1.0, 2], [1.0, 2]; rc...)),
        ("plot_streamlines!", "xy", none, (sf, rc) -> plot_streamlines!(sf, [0.0, 1, 2], [0.0, 1, 2], ones(3, 3), fill(0.5, 3, 3); rc...)),
        ("plot_streamtube!", "scene", none, (sf, rc) -> plot_streamtube!(sf, grid3((i, j, k) -> i), grid3((i, j, k) -> j),
            grid3((i, j, k) -> k), grid3((i, j, k) -> 1.0), grid3((i, j, k) -> 0.0), grid3((i, j, k) -> 0.0); rc...)),
        ("plot_sunburst!", "domain", none, (sf, rc) -> plot_sunburst!(sf, ["root", "a", "b"], ["", "root", "root"]; values = [0, 2, 1], rc...)),
        ("plot_surface!", "scene", none, (sf, rc) -> plot_surface!(sf, [1.0 2.0; 3.0 4.0]; rc...)),
        ("plot_ternary!", "ternary", none, (sf, rc) -> plot_ternary!(sf, [0.2, 0.3], [0.3, 0.3], [0.5, 0.4]; rc...)),
        ("plot_treemap!", "domain", none, (sf, rc) -> plot_treemap!(sf, ["root", "a", "b"], ["", "root", "root"]; values = [0, 2, 1], rc...)),
        ("plot_tricontour!", "xy", none, (sf, rc) -> plot_tricontour!(sf, [0.0, 1, 0, 1], [0.0, 0, 1, 1], [1 2 3; 2 4 3], [0.0, 1, 2, 3]; rc...)),
        ("plot_tripcolor!", "xy", none, (sf, rc) -> plot_tripcolor!(sf, [0.0, 1, 0, 1], [0.0, 0, 1, 1], [1 2 3; 2 4 3], [0.0, 1, 2, 3]; rc...)),
        ("plot_triplot!", "xy", none, (sf, rc) -> plot_triplot!(sf, [0.0, 1, 0, 1], [0.0, 0, 1, 1], [1 2 3; 2 4 3]; rc...)),
        ("plot_violin!", "xy", none, (sf, rc) -> plot_violin!(sf, [1.0, 2, 3, 4]; rc...)),
        ("plot_vlines!", "xy", none, (sf, rc) -> plot_vlines!(sf, [1.0, 2], 0, 1; rc...)),
        ("plot_volume!", "scene", none, (sf, rc) -> plot_volume!(sf, grid3((i, j, k) -> i), grid3((i, j, k) -> j),
            grid3((i, j, k) -> k), grid3((i, j, k) -> i + j + k); rc...)),
        ("plot_waterfall!", "xy", none, (sf, rc) -> plot_waterfall!(sf, ["a", "b"], [1, -1]; rc...)),
        ("plot_wireframe!", "scene", none, (sf, rc) -> plot_wireframe!(sf, [0.0 1; 0 1], [0.0 0; 1 1], [1.0 2.0; 3.0 4.0]; rc...)),
        ("polygon!", "xy", none, (sf, rc) -> polygon!(sf, [0.0, 1, 1], [0.0, 0, 1]; rc...)),
        ("prependtraces!", "xy", none, (sf, rc) -> prependtraces!(sf, Dict(:y => [[1.0]]), [1]; rc...)),
        ("purge!", "xy", none, (sf, rc) -> purge!(sf; rc...)),
        ("react!", "xy", none, (sf, rc) -> react!(sf, sf.plot.data, sf.plot.layout; rc...)),
        ("rectangle!", "xy", none, (sf, rc) -> rectangle!(sf, 0, 0, 1, 1; rc...)),
        ("redraw!", "xy", none, (sf, rc) -> redraw!(sf; rc...)),
        ("relayout!", "xy", none, (sf, rc) -> relayout!(sf; rc..., title_text = "t")),
        ("remove_inset!", "xy", sf -> inset!(sf, (0.6, 0.6, 0.3, 0.3); row = 2, col = 2), (sf, rc) -> remove_inset!(sf, 1; rc...)),
        ("restyle!", "xy", none, (sf, rc) -> restyle!(sf, 1; rc..., opacity = 0.5)),
        ("scene!", "scene", pts3!, (sf, rc) -> scene!(sf; rc..., aspectmode = "cube")),
        ("secondary_xaxis!", "xy", xy!, (sf, rc) -> secondary_xaxis!(sf, x -> 2x, x -> x / 2; rc...)),
        ("set_fonts!", "xy", none, (sf, rc) -> set_fonts!(sf; rc..., size = 14)),
        ("set_legend!", "xy", xy!, (sf, rc) -> set_legend!(sf; rc..., position = :topleft)),
        ("set_template!", "xy", none, (sf, rc) -> set_template!(sf, "plotly_white"; rc...)),
        ("shared_colorbar!", "xy", heat!, (sf, rc) -> shared_colorbar!(sf; rc...)),
        ("slope_guide!", "xy", xy!, (sf, rc) -> slope_guide!(sf, 1; x = (1.0, 2.0), through = (1.0, 1.0), rc...)),
        ("slope_triangle!", "xy", xy!, (sf, rc) -> slope_triangle!(sf, 1.0, 1.0, 1; rc...)),
        ("spines!", "xy", none, (sf, rc) -> spines!(sf; rc..., style = :open)),
        ("subplot!", "xy", none, (sf, rc) -> subplot!(sf, rc.row, rc.col)),
        ("subplot_legends!", "xy", none, (sf, rc) -> subplot_legends!(sf; rc...)),
        ("tight_layout!", "xy", none, (sf, rc) -> tight_layout!(sf; rc...)),
        ("title!", "xy", none, (sf, rc) -> title!(sf, "T"; rc...)),
        ("update!", "xy", none, (sf, rc) -> update!(sf; rc..., title_text = "t")),
        ("update_annotations!", "xy", sf -> annotate!(sf, 1, 1, "a"; row = 2, col = 2), (sf, rc) -> update_annotations!(sf; rc..., opacity = 0.5)),
        ("update_geos!", "geo", none, (sf, rc) -> update_geos!(sf; rc..., showland = true)),
        ("update_images!", "xy", sf -> add_layout_image!(sf, image; row = 2, col = 2), (sf, rc) -> update_images!(sf; rc..., opacity = 0.5)),
        ("update_mapboxes!", "mapbox", none, (sf, rc) -> update_mapboxes!(sf; rc..., zoom = 2)),
        ("update_maps!", "map", none, (sf, rc) -> update_maps!(sf; rc..., zoom = 2)),
        ("update_polars!", "polar", none, (sf, rc) -> update_polars!(sf; rc..., hole = 0.1)),
        ("update_scenes!", "scene", none, (sf, rc) -> update_scenes!(sf; rc..., aspectmode = "cube")),
        ("update_shapes!", "xy", sf -> add_hline!(sf, 0.5; row = 2, col = 2), (sf, rc) -> update_shapes!(sf; rc..., opacity = 0.5)),
        ("update_ternaries!", "ternary", none, (sf, rc) -> update_ternaries!(sf; rc..., sum = 1)),
        ("update_xaxes!", "xy", none, (sf, rc) -> update_xaxes!(sf; rc..., title_text = "t")),
        ("update_yaxes!", "xy", none, (sf, rc) -> update_yaxes!(sf; rc..., title_text = "t")),
        ("view!", "scene", pts3!, (sf, rc) -> view!(sf; rc..., elev = 20, azim = 30)),
        ("vline!", "xy", none, (sf, rc) -> vline!(sf, 0.5; rc...)),
        ("vspan!", "xy", none, (sf, rc) -> vspan!(sf, 0.2, 0.4; rc...)),
        ("xlabel!", "xy", none, (sf, rc) -> xlabel!(sf, "x"; rc...)),
        ("xrange!", "xy", none, (sf, rc) -> xrange!(sf, [0, 1]; rc...)),
        ("xticks!", "xy", none, (sf, rc) -> xticks!(sf, [0.0, 1.0]; rc...)),
        ("ylabel!", "xy", none, (sf, rc) -> ylabel!(sf, "y"; rc...)),
        ("yrange!", "xy", none, (sf, rc) -> yrange!(sf, [0, 1]; rc...)),
        ("yticks!", "xy", none, (sf, rc) -> yticks!(sf, [0.0, 1.0]; rc...)),
        ("zlabel!", "scene", pts3!, (sf, rc) -> zlabel!(sf, "z"; rc...)),
        ("zrange!", "scene", pts3!, (sf, rc) -> zrange!(sf, [0, 1]; rc...)),
    ]
    # A 2 x 2 grid whose cell (2, 2) is of `kind`, with a trace in cell (1, 1).
    function grid(kind)
        specs = kind == "xy" ? [Spec() Spec(); Spec() Spec()] : [Spec() Spec(); Spec() Spec(kind = kind)]
        sf = subplots(2, 2; sync = false, specs = specs)
        plot_scatter!(sf, [1.0, 2.0, 3.0], [1.0, 4.0, 9.0]; row = 1, col = 1)
        subplot!(sf, 1, 1)
        return sf
    end
    for (name, kind, setup, call) in calls
        @testset "$name on a $kind cell" begin
            sf = grid(kind)
            setup(sf)
            first_trace = JSON.json(sf.plot.data[1])
            before = _json(sf)
            e = _err(() -> call(sf, (row = 2, col = 2)))
            if e === nothing
                # Cell (1, 1)'s trace is not touched (purge! clears every cell).
                name == "purge!" || @test JSON.json(sf.plot.data[1]) == first_trace
                name == "subplot!" ? (@test (sf.current_row, sf.current_col) == (2, 2)) : (@test _json(sf) != before)
            else
                # Figure-wide verbs reject a cell: the error names them.
                @test e isa ArgumentError && startswith(e.msg, name * ":")
            end
            fresh = grid(kind)
            setup(fresh)
            snapshot = _json(fresh)
            bad = _err(() -> call(fresh, (row = 99, col = 2)))
            @test bad isa ArgumentError && startswith(bad.msg, name * ":")
            @test _json(fresh) == snapshot
        end
    end
end

@testset "Insets follow their host in raw plot mutations and export copies" begin
    sf = subplots(1, 2; sync = false)
    plot_scatter!(sf, 1:3, [1.0, 2, 3]; row = 1, col = 2)
    plot_heatmap!(sf, 1:5, 1:4, [a + b for a in 1:5, b in 1:4]; row = 1, col = 1,
        colorbar_title = "value")
    k = inset!(sf, (1.05, 0.0, 0.25, 1.0); row = 1, col = 1)
    plot_scatter!(sf, 1:4, [1.0, 3, 2, 4]; inset = k)
    inset_key = sf.insets[k].xkey
    fractions(p) = ((host_lo, host_hi) = _ax(p, :xaxis)[:domain];
        (_ax(p, inset_key)[:domain] .- host_lo) ./ (host_hi - host_lo))
    @test fractions(sf.plot) ≈ [1.05, 1.30]
    before = _json(sf)
    for (w, h) in ((350, 300), (1400, 500))
        p = PlotlySupply._finalize_export_copy(sf.plot, (width = w, height = h))
        @test fractions(p) ≈ [1.05, 1.30]
    end
    @test _json(sf) == before
    deletetraces!(sf, 2)
    @test fractions(sf.plot) ≈ [1.05, 1.30]
    @test !PlotlySupply._finalize_figure!(sf)

    remove_inset!(sf, k)
    @test !haskey(sf.plot.layout.fields, inset_key)
    k = inset!(sf, (0.15, 0.2, 0.2, 0.3); row = 1, col = 2)
    @test sf.insets[k].xkey == inset_key
    @test only(PlotlySupply._fin_insets(sf.plot, nothing)).col == 2
end

@testset "Turned x tick labels keep the decorations below them clear" begin
    # The room below an x axis counted one level line of tick labels, so
    # decorations placed there ran into labels turned by `xticks!(...; angle)`
    # or by plotly's automatic turn of overlapping labels (30 deg, or 90 deg
    # when the ticks are too close for 30), and into the axis title below them.
    sel = Dict("tick" => "g.xtick text", "title" => "g.g-xtitle", "bar" => "g.colorbar rect.cbfill",
        "bartitle" => "g.colorbar g.cbtitle", "note" => "g.annotation")
    clear(boxes, a, b) = !any(_boxes_overlap(p, q) for p in boxes[a], q in boxes[b])
    z = [sin(i / 2) * cos(j / 2) for i in 1:10, j in 1:5]
    bar = plot_heatmap(collect(0.0125:0.0001:0.0134), collect(1.0:5.0), z; xlabel = "position (m)")
    xticks!(bar; angle = 90, format = ".5f")
    colorbar!(bar; side = :bottom, title = "level")
    boxes = _svg_boxes(bar, sel)
    @test !isempty(boxes["tick"]) && length(boxes["bar"]) == 1
    @test all(clear(boxes, a, b) for a in ("tick", "title"), b in ("bar", "bartitle"))
    @test _settled(bar)

    x = collect(range(0.0, 1.0; length = 21))
    note = plot_scatter(x .* 1e-3 .+ 0.0125, x .^ 2; xlabel = "position (m)", ylabel = "y")
    xticks!(note; angle = 90, format = ".5f")
    annotate!(note, 0.5, 0.0, "Source: simulation"; coords = :figure, showarrow = false, anchor = :bottom)
    boxes = _svg_boxes(note, sel)
    @test length(boxes["note"]) == 1 && clear(boxes, "note", "tick") && clear(boxes, "note", "title")
    @test _settled(note)

    grid = subplots(2, 1; sync = false)
    plot_scatter!(grid, x .* 1e-3 .+ 0.0125, x .^ 2; row = 1, col = 1, xlabel = "position (m)", ylabel = "y")
    plot_scatter!(grid, x, x .^ 2; row = 2, col = 1, xlabel = "x", ylabel = "y")
    xticks!(grid; row = 1, col = 1, angle = 90, format = ".5f")
    title!(grid, "Lower panel"; row = 2, col = 1)
    boxes = _svg_boxes(grid, sel)
    upper = filter(b -> b[2] < boxes["plotarea:x2y2"][1][2], boxes["title"])
    @test length(upper) == 1 && !_boxes_overlap(upper[1], boxes["plotarea:x2y2"][1])
    @test !any(_boxes_overlap(upper[1], n) for n in boxes["note"])
    @test !any(_boxes_overlap(t, boxes["plotarea:x2y2"][1]) for t in boxes["tick"])
    @test _settled(grid)

    # Long category names that plotly turns by itself.
    cats = ["category number $k with a long name" for k in 1:6]
    auto = with_style(:ieee) do
        f = plot_bar(cats, collect(1.0:6.0); xlabel = "category", ylabel = "value")
        annotate!(f, 0.5, 0.0, "Source: survey data"; coords = :figure, showarrow = false, anchor = :bottom)
        f
    end
    boxes = _svg_boxes(auto, sel)
    @test length(boxes["note"]) == 1 && clear(boxes, "note", "tick") && clear(boxes, "note", "title")
    @test _settled(auto)

    # A 200 px wide category (also seen with a substituted serif on Linux)
    # runs off this 252 px page at plotly's automatic 90 degree turn. An
    # intermediate angle fits the ticks, title and caption at the same size.
    set_fonts!(auto; family = "Verdana, DejaVu Sans, sans-serif")
    before = _json(auto)
    wide = _svg_boxes(auto, sel)
    @test length(wide["tick"]) == length(cats)
    @test all(b -> 0 <= b[1] < b[3] <= 336 && 0 <= b[2] < b[4] <= 252, wide["tick"])
    @test maximum(b -> b[4], wide["tick"]) < only(wide["title"])[2] < only(wide["title"])[4] < only(wide["note"])[2]
    @test _json(auto) == before && _settled(auto)
    # An explicit angle belongs to the caller, also when it reaches beyond
    # the page. A vertical label's box is much taller than it is wide.
    xticks!(auto; angle = 90)
    upright = _svg_boxes(auto, sel)
    @test length(upright["tick"]) == length(cats)
    @test all(b -> b[4] - b[2] > 5 * (b[3] - b[1]), upright["tick"])
end

@testset "Turned x tick labels are counted as deep as plotly.js draws them" begin
    # plotly.js sets the baseline of an x tick label beyond the ticks by a
    # share of the font size that depends on the side and on an explicit
    # tickangle of ±90, and turns the label about the point half a font size
    # above it: its own 90 deg turn reaches 0.5 font sizes further than an
    # explicit 90 deg one (the room counted 3 px too little below a bottom
    # axis at 12 px, 5 px above a top one, and 3 px too much for an explicit
    # 90 deg). Category names are measured, so the room is compared with the
    # labels drawn in the export.
    cases = ((:auto, 90), (:auto, 30), (:explicit, 90), (:explicit, -90), (:explicit, 45))
    # Use a known face to check the whole estimate. For plotly's default
    # stack the planner reserves the widest candidate, while the browser
    # picks the first installed face (e.g. Liberation Sans on Ubuntu).
    known_face = Sys.islinux() ? "DejaVu Sans" : "Arial"
    for family in (known_face, nothing), side in ("bottom", "top"), (kind, angle) in cases
        if kind === :auto
            names = angle == 90 ? ["c$k" for k in 1:12] : ["label $k" for k in 1:6]
            fig = plot_bar(names, collect(1.0:length(names)); xlabel = "category")
            figsize!(fig, angle == 90 ? 196 : 316, 300)
        else
            fig = plot_bar(["label $k" for k in 1:4], collect(1.0:4.0); xlabel = "category")
            xticks!(fig; angle)
        end
        relayout!(fig; xaxis_side = side)
        family === nothing || relayout!(fig; xaxis_tickfont_family = family)
        boxes = _svg_boxes(fig, Dict("tick" => "g.xtick text", "local" => "g.xtick text"); local_boxes = ["local"])
        area = boxes["plotarea:xy"][1]
        drawn = side == "bottom" ? maximum(b[4] for b in boxes["tick"]) - area[4] :
            area[2] - minimum(b[2] for b in boxes["tick"])
        layout = _lplot(fig).layout
        plan = _LY._room_plan(fig)
        dom = _LY._fin_domain(layout, :xaxis)
        len = (dom[2] - dom[1]) * plan.Wp
        predicted, width, _ = _LY._fin_x_label_angle(layout, :xaxis, plan.accs, len)
        @test predicted == angle
        turned = _LY._fin_x_turned_labels_px(layout, :xaxis, plan.accs, len)
        @test turned !== nothing
        counted = something(turned, 0.0) + _LY._fin_tick_len(_ax(fig, :xaxis))
        # A font substitution can shorten the level label by several px.
        # Check that it still fits and isolate the rotation geometry using
        # the browser's unturned width projected onto the vertical axis.
        actual_width = maximum(b[3] - b[1] for b in boxes["local"])
        @test counted >= drawn - 1.5
        @test abs(counted - (width - actual_width) * abs(sind(angle)) - drawn) <= 1.5
        if family === known_face
            @test abs(counted - drawn) <= 1.5
        end
    end
end

@testset "Power ticks in a wide face clear the bottom colorbar" begin
    x = collect(range(1e-5, 1.7e-4; length = 18))
    y = collect(1.0:24.0)
    z = [Float64((i + j) % 11) for i in eachindex(x), j in eachindex(y)]
    for family in ("Verdana", "Arial")
        fig = with_style(() -> plot_heatmap(x, y, z; xlabel = "frequency (Hz)", ylabel = "amplitude (V)"), :ieee)
        colorbar!(fig; side = :bottom)
        set_fonts!(fig; family)
        figsize!(fig, 205, 250)
        plan = _LY._room_plan(fig)
        # The widest adjacent pair, 1×10⁻⁴ and 1.5×10⁻⁴, turns in Verdana.
        # These are the metrics for each named face, independent of the
        # fonts on the machine running the tests.
        angle, _, _ = _LY._fin_x_label_angle(_lplot(fig).layout, :xaxis, plan.accs, plan.Wp)
        @test angle == (family == "Verdana" ? 30 : 0)
        # Give the renderer a measured fallback on hosts without either
        # face. At 240 px even the wider fallback fits without turning.
        set_fonts!(fig; family = family * ", DejaVu Sans, sans-serif")
        for width in (205, 240)
            figsize!(fig, width, 250)
            boxes = _svg_boxes(fig, Dict("title" => "g.g-xtitle", "bar" => "g.colorbar rect.cbfill"))
            @test only(boxes["title"])[4] < only(boxes["bar"])[2]
            @test _settled(fig)
        end
    end
end

@testset "An equal-aspect inset is fitted inside its host's fitted box" begin
    # An inset that is itself fitted for equal aspect keeps the fractions of
    # its host's plot box it was made with: it was fitted to the paper
    # rectangle of its creation, which an equal-aspect host fitted at
    # another size leaves (above the host's top edge at 700 x 500 px, about
    # 100 px above it at 400 x 800).
    sf = subplots(1, 1; sync = false)
    plot_heatmap!(sf, collect(1.0:40), collect(1.0:20), [sin(a / 7) * cos(b / 5) for a in 1:40, b in 1:20];
        equalar = true)
    k = inset!(sf, (0.6, 0.6, 0.35, 0.35))
    plot_heatmap!(sf, collect(1.0:10), collect(1.0:10), [a * b for a in 1:10, b in 1:10];
        inset = k, equalar = true, showscale = false)
    ix, iy = sf.insets[k].xkey, sf.insets[k].ykey
    inside(lo, hi, f) = (lo + f[1] * (hi - lo), lo + f[2] * (hi - lo))
    for size in (nothing, (400, 800), (700, 500))
        size === nothing || figsize!(sf, size...)
        hy = _dom(sf, :yaxis)
        # The square inset fills the height of its rectangle (0.35 of a box
        # twice as wide as tall) at the host's fractions 0.6 .. 0.95.
        @test _dom(sf, iy) ≈ collect(inside(hy..., (0.6, 0.95))) atol = 1e-6
        @test _dom(sf, ix)[1] > _dom(sf, :xaxis)[1] && _dom(sf, ix)[2] < _dom(sf, :xaxis)[2]
        @test _settled(sf)
    end
end

@testset "Resizing keeps room for axes after decorations raise both margins" begin
    x = range(0, 1; length = 12)
    ys = [[sin(4t + i) + 0.3i * t + 3i for t in x] for i in 1:3]
    gx = range(-2, 2; length = 15)
    sf = subplots(1, 2; sync = false)
    plot_contour!(sf, gx, gx, [exp(-a^2 - b^2) for a in gx, b in gx]; row = 1, col = 1)
    plot_scatter!(sf, x, ys; row = 1, col = 2, mode = "lines+markers",
        legend = ["s1", "s2 a long legend entry name", "s3 a long legend entry name"])
    xlabel!(sf, "position \$x/\\lambda\$ (normalised)"; row = 1, col = 2)
    secondary_xaxis!(sf, v -> 2v, v -> v / 2; row = 1, col = 2, title = "twice x")
    panel_labels!(sf)
    figsize!(sf, 520, 210)
    @test _margin(sf, :t) + _margin(sf, :b) <= 210 - PlotlySupply._FIN_MIN_PLOT_PX
    @test _settled(sf)
    @test !isempty(savefig(sf; format = "svg"))
end

@testset "Raw subplot resize refits fields before committing" begin
    function resize_fixture()
        x, y = 0.0:2.0, 0.0:4.0
        z = [a + b for a in x, b in y]
        sf = subplots(1, 2; sync = false, width = 700, height = 450)
        plot_heatmap!(sf, x, y, z; row = 1, col = 1, equalar = true)
        plot_heatmap!(sf, x, y, 0.5 .* z; row = 1, col = 2, equalar = true)
        shared_colorbar!(sf; side = :bottom, title = "field")
        xrange!(sf, (0.15, 1.85); row = 1, col = 1)
        return sf
    end
    for live in (false, true)
        sf = resize_fixture()
        expected = _LY._finalize_export_copy(sf.plot, (width = 370, height = 450))
        scripts, fail = String[], Ref(false)
        if live
            backend = (isopen = w -> true, close = w -> nothing, run = (w, s) -> begin
                push!(scripts, String(s))
                if fail[]
                    fail[] = false
                    error("resize renderer failure")
                end
                return "ok"
            end)
            setfield!(sf, :fig, SyncPlot(sf.plot, nothing, :test_window, "test-div",
                _LY._SyncPlotResources(nothing, backend)))
        end
        @test relayout!(sf, Dict("width" => 370); height = 450) === sf
        @test _dom(sf, :xaxis) ≈ _dom(expected, :xaxis)
        @test _dom(sf, :yaxis2) ≈ _dom(expected, :yaxis2)
        @test _lf(_ax(sf, :coloraxis)[:colorbar])[:len] ≈ _lf(_ax(expected, :coloraxis)[:colorbar])[:len]
        @test _axget(sf, :xaxis, :range) == [0.15, 1.85]
        @test _settled(sf)
        @test length(scripts) == Int(live)
        before = _json(sf)
        @test_throws ArgumentError relayout!(sf, Dict(1 => true); width = 400)
        @test _json(sf) == before
        if live
            fail[] = true
            @test occursin("resize renderer failure", sprint(showerror, _err(() -> relayout!(sf; width = 400))))
            @test _json(sf) == before
        end
    end
end

@testset "Equal-aspect plots settle their tick room" begin
    for style in (:default, :publication, :ieee)
        f = with_style(style) do
            plot_scatter(1:5, [0.21, 0.66, 0.43, 0.92, 0.35])
        end
        axis_equal!(f)
        xrange!(f, (0, 10))
        tight_layout!(f)
        yrange!(f, (-1, 3))
        @test _settled(f)
        if style === :default
            reserved = _margin(f, :r)
            @test reserved > 4
            relayout!(f; xaxis_showticklabels = false)
            PlotlySupply._finalize_figure!(f)
            @test _settled(f) && _margin(f, :r) < reserved
        end
    end
end

@testset "Container legends share the renderer margin budget" begin
    sf = with_style(:aps) do
        f = subplots(3, 2; sync = false)
        x = 10 .^ range(0, 4; length = 12)
        plot_scatter!(f, x, [x .^ -1, x .^ -2]; row = 1, col = 2, xscale = "log", yscale = "log",
            mode = "lines+markers", legend = ["\$h^{-1}\$", "\$h^{-2}\$"])
        t = range(0, 1; length = 12)
        plot_scatter!(f, t, [[sin(4v + i) + 0.3i * v + 3i for v in t] for i in 1:3]; row = 2, col = 1,
            mode = "lines+markers", legend = ["s1 a long legend entry name", "s2", "s3 a long legend entry name"])
        g = range(-2, 2; length = 15)
        plot_contour!(f, g, g, [exp(-a^2 - b^2) for a in g, b in g]; row = 3, col = 1)
        legend_entry!(f, "model"; legend_target = :figure, color = "red")
        set_legend!(f; legend_target = :figure, position = :outside_left)
        f
    end
    @test !isempty(savefig(sf; format = "svg"))
end

@testset "A shared bottom colorbar settles on an equal-aspect spanning grid" begin
    x = range(0, 4; length = 20)
    y = range(0, 6; length = 30)
    z = [sin(3a) * cos(2b) for a in x, b in y]
    for (style, title) in ((:ieee, "I"), (:nature, "I"), (:nature, ""))
        sf = with_style(style) do
            fig = subplots(4, 3; sync = false,
                specs = [Spec(rowspan = 4) Spec() Spec(); missing Spec() Spec();
                    missing Spec() Spec(); missing Spec() Spec()])
            plot_heatmap!(fig, x, y, z; row = 1, col = 1, equalar = true)
            plot_heatmap!(fig, x, y, z; row = 3, col = 2, equalar = true, colorbar_title = title)
            shared_colorbar!(fig; side = :bottom)
        end
        @test _settled(sf)
        bar = _lf(_lf(sf.plot.layout.fields[:coloraxis])[:colorbar])
        @test bar[:y] < min(_dom(sf, :yaxis)[1], _dom(sf, :yaxis6)[1])
    end
end

@testset "A small figure keeps the plot its colorbars need" begin
    # plotly.js draws a colorbar `len` of the plot height less its pads and a
    # title above or below it (its height + 5 px), and fails the whole draw
    # for a bar left without length ("Something went wrong with axis
    # scaling"): the default margins (60 + 50 px) left a 300 x 120 px heatmap
    # a 10 px plot, too short for the title "c", and a 300 x 110 px one none.
    z = [1.0 2.0; 3.0 4.0; 5.0 6.0]
    for H in (100, 110, 120, 130), title in ("c", "", "two<br>lines")
        f = plot_heatmap([0.0, 1.0, 2.0], [0.0, 1.0], z; colorbar_title = title)
        figsize!(f, 300, H)
        @test !isempty(savefig(f; format = "svg"))
        @test _settled(f)
    end
    # A figure tall enough keeps its margins, and one made tall again gets
    # back the margins lowered for it.
    tall = plot_heatmap([0.0, 1.0, 2.0], [0.0, 1.0], z; colorbar_title = "c")
    figsize!(tall, 300, 200)
    @test (_margin(tall, :t), _margin(tall, :b)) == (60, 50)
    figsize!(tall, 300, 120)
    @test _margin(tall, :t) + _margin(tall, :b) < 110
    figsize!(tall, 300, 200)
    @test (_margin(tall, :t), _margin(tall, :b)) == (60, 50)
    @test _settled(tall)
end

@testset "A hairline equal-aspect field over a bottom colorbar settles" begin
    # A field 15000 times as wide as tall (its box under a px) with a long
    # bar title below it: the free height was searched with the bottom margin
    # the engine had raised for the height before (136 -> 128 -> 136 px on
    # successive finalizes), and at a fixed height the field was fitted at one
    # margin and not at the margin that fit wrote, which then gave it back
    # (two states within every finalize).
    z = [sin(i / 2) + cos(j / 3) for i in 1:5, j in 1:30]
    f = with_style(:nature) do
        h = plot_heatmap(collect(1.0:5.0) .* 1e5, collect(1.0:30.0), z; equalar = true,
            xlabel = "\$x\$ (mm)", ylabel = "amplitude (V)")
        colorbar!(h; side = :bottom, title = "normalised transmitted power through the device (a.u.)")
        h
    end
    before = _json(f)
    @test _settled(f)
    @test _settled(f)
    @test _json(f) == before
end

@testset "a free-sized field with two colorbars and a math bar title settles" begin
    # The free size is searched with the margins the engine raised given
    # back; the top margin raised for the second bar's math title then came
    # back for the old size, and the solve at the size found settled on
    # another layout (the title in a raised margin, not in the blank above
    # the box) from which the search returned the old size: 163 <-> 159 px
    # on every pass, every finalize writing.
    xs = collect(1.0:20.0); ys = collect(1.0:10.0)
    Z = [2 + sin(a / 3) * cos(b / 2) for a in xs, b in ys]
    for style in (:nature, :elsevier)
        f = with_style(style) do
            g = plot_heatmap(xs, ys, Z; equalar = true, xlabel = "x (mm)", ylabel = "y (mm)")
            plot_contour!(g, xs, ys, Z .^ 2; coloring = "lines", colorbar_title = "\$\\psi\$")
            g
        end
        before = _json(f)
        @test _settled(f) && _settled(f) && _json(f) == before
    end
    @test _lay(with_style(:nature) do
        g = plot_heatmap(xs, ys, Z; equalar = true, xlabel = "x (mm)", ylabel = "y (mm)")
        plot_contour!(g, xs, ys, Z .^ 2; coloring = "lines", colorbar_title = "\$\\psi\$")
        g
    end)[:height] == 152
    # A math title above each bar settles too (each took its own row of room
    # above the area, and the size found from one state led to another on
    # every pass: 180 -> 193 -> 179 -> 183 px).
    for style in (:nature, :publication, :springer)
        f = with_style(style) do
            g = plot_heatmap(xs, ys, Z; equalar = true, xlabel = "x (mm)", ylabel = "y (mm)")
            plot_contour!(g, xs, ys, Z .^ 2; coloring = "lines", colorbar_title = "\$\\phi\$ (rad)")
            colorbar!(g; side = :right, title = "\$\\psi\$", title_side = :top)
            g
        end
        before = _json(f)
        @test _settled(f) && _settled(f) && _json(f) == before
    end
    # A search that converges keeps the size it finds, and follows the
    # figure: a give-up after three moves within a finalize kept this field
    # at its 700 x 500 px base size (351 px in 2.0.1), and kept it there after
    # the contour was deleted.
    f = with_style(:publication) do
        g = plot_heatmap(xs, ys, Z; equalar = true, xlabel = "x (mm)", ylabel = "y (mm)")
        plot_contour!(g, xs, ys, Z .^ 2; coloring = "lines", colorbar_title = "\$\\phi\$ (rad)")
        g
    end
    @test (_lay(f)[:width], _lay(f)[:height]) == (700, 351) && _settled(f)
    deletetraces!(f, 2)
    direct = with_style(() -> plot_heatmap(xs, ys, Z; equalar = true, xlabel = "x (mm)", ylabel = "y (mm)"), :publication)
    @test _lay(f)[:height] == _lay(direct)[:height] < 351 && _settled(f)
end

@testset "the math titles of bars beside one plot area share one row of room" begin
    # The titles sit side by side, one above each bar, but each took its own
    # room above the area: two titles under :ieee raised the top margin to
    # 70 px (either alone to 37), and a free-sized field grew 44 px taller.
    xs = collect(1.0:20.0); ys = collect(1.0:10.0)
    Z = [2 + sin(a / 3) * cos(b / 2) for a in xs, b in ys]
    one = with_style(() -> plot_heatmap(xs, ys, Z; xlabel = "x (mm)", ylabel = "y (mm)", colorbar_title = "\$|E|\$"), :ieee)
    two = with_style(:ieee) do
        g = plot_heatmap(xs, ys, Z; xlabel = "x (mm)", ylabel = "y (mm)", colorbar_title = "\$|E|\$")
        plot_contour!(g, xs, ys, Z .^ 2; coloring = "lines", colorbar_title = "\$\\phi\$")
        g
    end
    @test _lay(two)[:margin][:t] == _lay(one)[:margin][:t] && _settled(two)
    # Below the bars as well: in the upper cell of a shared-x grid the titles
    # hang below the cell, and two opened the gap between the rows from 43
    # to 81 px.
    domains = map((false, true)) do both
        sf = with_style(:ieee) do
            s = subplots(2, 1; sync = false, shared_xaxes = true)
            plot_heatmap!(s, xs, ys, Z; row = 1, col = 1, ylabel = "y (mm)")
            both && plot_contour!(s, xs, ys, Z .^ 2; row = 1, col = 1, coloring = "lines")
            colorbar!(s; row = 1, col = 1, title = "\$\\frac{P}{P_0}\$", title_side = :bottom)
            plot_scatter!(s, xs, sin.(xs); row = 2, col = 1, xlabel = "x (mm)", ylabel = "v")
            s
        end
        @test _settled(sf)
        (_ax(sf, :yaxis)[:domain], _ax(sf, :yaxis2)[:domain])
    end
    @test domains[1] == domains[2]
end

@testset "Math titles stay within the page and clear of turned tick labels" begin
    # Adjacent titles share a row. The second used to run off the right
    # edge at a journal width, including when the plot reached its minimum.
    title = "power density (W/m\$^2\$)"
    sel = Dict("note" => "g.annotation .annotation-text-math-group", "tick" => "g.xtick text")
    for (style, first_title, ylabel) in ((:ieee, "\$|E|\$", ""),
            (:aip, title, "normalised transmitted power through the device (a.u.)"),
            (:aps, "\$|J|\$", "y"))
        crowded = style !== :ieee
        x = crowded ? collect(100.0:100:2800) : collect(1.0:13)
        y = crowded ? collect(1.0:10) : collect(1.0:27)
        z = [crowded ? (i / 100 * j) % 100 + 0.5 : 2 + sin(i) * cos(j / 3) for i in x, j in y]
        f = with_style(style) do
            g = plot_heatmap(x, y, z; colorbar_title = first_title, ylabel)
            plot_contour!(g, x, y, z .^ 2; coloring = "lines", colorbar_title = title)
            g
        end
        # Even a short title must leave its neighbour space to move left.
        style === :aps && figsize!(f, 510, 280)
        notes = _svg_boxes(f, sel)["note"]
        @test length(notes) == 2
        @test notes[1][3] < notes[2][1] < notes[2][3] <= _lay(f)[:width]
        @test _settled(f)
        if style === :aip
            set_fonts!(f; family = "Verdana, DejaVu Sans, sans-serif")
            wide = _svg_boxes(f, sel)["note"]
            @test length(wide) == 2
            @test 0 <= wide[1][1] < wide[1][3] < wide[2][1] < wide[2][3] <= _lay(f)[:width]
            @test _settled(f)
        end
        deletetraces!(f, 2)
        @test _settled(f)
    end
    x = collect(range(5e3, 1.7e5; length = 14))
    y = collect(1.0:22)
    z = [Float64((i + j) % 11 * 100) for i in eachindex(x), j in eachindex(y)]
    for (style, math, width) in ((:aps, "\$\\frac{P}{P_0}\$", 230),
                                (:elsevier, "\$\\log_{10} I\$", 230), (:aps, "\$\\log_{10} I\$", 285))
        f = with_style(() -> plot_heatmap(x, y, z; xlabel = "x", ylabel = "amplitude (V)"), style)
        colorbar!(f; title = math, title_side = :bottom)
        figsize!(f, width, 240)
        for angle in (nothing, 30, -30, 0)
            angle === nothing || xticks!(f; angle)
            b = _svg_boxes(f, sel)
            note = only(b["note"])
            @test !isempty(b["tick"]) && all(t -> !_boxes_overlap(t, note), b["tick"])
            @test note[3] <= _lay(f)[:width]
            @test _settled(f)
        end
    end
end

@testset "a compressed grid resized to a journal width settles" begin
    # The margins the engine raised were written back with a size the search
    # found for a grid too, and the grid settled one finalize late (the
    # block_diagram gallery figure after `figsize!(sf, :ieee; columns = 2)`).
    sf = with_style(:ieee) do
        s = subplots(2, 1; sync = false, height_ratios = [0.75, 1])
        figsize!(s, :ieee; columns = 2, aspect = 0.5)
        plot_scatter!(s, Float64[], Float64[]; row = 1, col = 1, xrange = (0, 10), yrange = (0, 1.5), equalar = true)
        annotate!(s, 9.1, 1.36, "\$a\\,e^{-i\\omega\\tau}u_k\$"; row = 1, col = 1, showarrow = false)
        axis_off!(s; row = 1, col = 1)
        x = collect(range(0, 18; length = 200))
        plot_scatter!(s, x, sin.(x); row = 2, col = 1, color = "black")
        xlabel!(s, "\$x\$ (\$\\mu\$m)"; row = 2, col = 1)
        panel_labels!(s; labels = :abc, format = "({})", bold = true)
        s
    end
    @test _settled(sf)
    figsize!(sf, :ieee; columns = 2)
    @test _settled(sf)
end

@testset "forwarded PlotlyBase verbs, purge! and window verbs on a SubplotFigure" begin
    sf = subplots(1, 2; sync = false)
    plot_scatter!(sf, [1.0, 2.0], [1.0, 2.0]; row = 1, col = 1)
    plot_scatter!(sf, [1.0, 2.0], [3.0, 4.0]; row = 1, col = 2)
    plot_scatter!(sf, [1.0, 2.0], [5.0, 6.0]; row = 1, col = 2)
    first_y = sf.plot.data[1][:y]
    @test movetraces!(sf, 1) === sf && sf.plot.data[3][:y] == first_y
    @test deletetraces!(sf, 3) === sf && length(sf.plot.data) == 2
    extendtraces!(sf, Dict(:y => Vector[[9.0]]), [1], -1)
    @test sf.plot.data[1][:y][end] == 9.0
    prependtraces!(sf, Dict(:y => Vector[[0.0]]), [2], -1)
    @test sf.plot.data[2][:y][1] == 0.0
    update!(sf, [1], Dict(:opacity => 0.3)); restyle!(sf, 2; opacity = 0.6)
    @test (sf.plot.data[1][:opacity], sf.plot.data[2][:opacity]) == (0.3, 0.6)
    @test relayout!(sf; hovermode = "x") === sf && _lay(sf)[:hovermode] == "x"
    @test redraw!(sf) === sf

    # addtraces! at an index, into a cell.
    ins = subplots(1, 2; sync = false)
    plot_scatter!(ins, [1.0, 2.0], [1.0, 2.0]; row = 1, col = 1)
    plot_scatter!(ins, [1.0, 2.0], [3.0, 4.0]; row = 1, col = 1)
    @test addtraces!(ins, 2, scatter(x = [1, 2], y = [0, 0], name = "inserted"); row = 1, col = 2) === ins
    @test ins.plot.data[2][:name] == "inserted" && ins.plot.data[2][:xaxis] == "x2"
    @test_throws ArgumentError("addtraces!: insertion index must be in 1:4; got 5.") addtraces!(ins, 5, scatter(y = [1]); row = 1, col = 1)
    @test length(ins.plot.data) == 3

    # purge! drops traces and layout settings, keeps the grid.
    p = subplots(2, 1; sync = false, height_ratios = [3, 1], title = "T")
    domain = _dom(p, :yaxis)
    plot_scatter!(p, [1.0, 2.0], [1.0, 2.0]; row = 2, col = 1)
    relayout!(p; hovermode = "x")
    @test purge!(p) === p
    @test isempty(p.plot.data) && !haskey(_lay(p), :hovermode) && !haskey(_lay(p), :title)
    @test _dom(p, :yaxis) == domain && (p.current_row, p.current_col) == (1, 1)
    plot_scatter!(p, [1.0, 2.0], [1.0, 2.0]; row = 2, col = 1)
    @test p.plot.data[1][:yaxis] == "y2"

    # Constructor settings return even after a mutation switches legend mode.
    options = (sync = false, compress = false, per_subplot_legends = false,
        legend_position = :bottomleft, legend_inset = (0.1, 0.2),
        legend_bgcolor = "#ffeecc", legend_bordercolor = "#112233", legend_borderwidth = 2)
    original = subplots(1, 2; options...)
    reset = subplots(1, 2; options...)
    subplot_legends!(reset; position = :topright, inset = (0.01, 0.02), frame = false)
    @test reset.per_subplot_legends
    purge!(reset)
    @test !PlotlySupply._fin_compress_grid(reset.plot.layout)
    for key in PlotlySupply._SUBPLOT_LEGEND_MODE_METADATA_FIELDS
        @test getproperty(reset, key) == getproperty(original, key)
    end
    for grid in (original, reset)
        plot_scatter!(grid, 1:2, [1, 3]; row = 1, col = 2, legend = "series")
    end
    @test _json(reset) == _json(original)

    # A figure without a window.
    w = subplots(1, 1; sync = false)
    @test isopen(w) == false && close(w) === nothing
    @test_throws ArgumentError to_image(w)
    @test_throws ArgumentError download_image(w)

    # Axis helpers act on the active cell; row/col reach another one.
    r = subplots(2, 2; sync = false)
    plot!(r, 1:100, cumsum(ones(100)); legend = "run A")
    xlabel!(r, "time"); xrange!(r, [0, 100])
    subplot!(r, 2, 2)
    plot_heatmap!(r, rand(30, 30))
    xlabel!(r, "seconds"; row = 1, col = 1)
    @test _title_text(_ax(r, :xaxis)) == "seconds" && _ax(r, :xaxis)[:range] == [0, 100]
    @test !haskey(_ax(r, :xaxis4), :range)
    @test _err(() -> xrange!(plot_scatter(1:3, 1:3), [0, 1, 2])) isa ArgumentError
end

@testset "figure-wide modes: barmode and boxmode stay per cell unless asked" begin
    sf = subplots(1, 2; sync = false)
    plot_bar!(sf, ["Q1", "Q2"], [[1.0, 2.0], [3.0, 4.0]]; row = 1, col = 1)
    plot_histogram!(sf, [randn(50), randn(50)]; row = 1, col = 2)
    @test get(_lay(sf), :barmode, "group") != "overlay"
    # The histograms overlay inside their cell through one offset group.
    @test sf.plot.data[3][:offsetgroup] == sf.plot.data[4][:offsetgroup]
    @test !haskey(sf.plot.data[1].fields, :offsetgroup)
    # An explicit mode is figure-wide, with a warning when it changes another cell.
    ex = subplots(1, 2; sync = false)
    plot_bar!(ex, ["Q1"], [[1.0], [2.0]]; barmode = "group", row = 1, col = 1)
    @test_logs (:warn, r"WHOLE figure") plot_bar!(ex, ["Q1"], [[1.0], [2.0]]; barmode = "stack", row = 1, col = 2)
    @test _lay(ex)[:barmode] == "stack"
    @test_logs plot_bar!(ex, ["Q1"], [[1.0], [2.0]]; barmode = "stack", row = 1, col = 1)
    # Automatic box mode only fills an unset value.
    bx = subplots(1, 2; sync = false)
    plot_box!(bx, [randn(10), randn(10)]; row = 1, col = 2)
    @test _lay(bx)[:boxmode] == "group"
    relayout!(bx; boxmode = "overlay")
    plot_box!(bx, [randn(10), randn(10)]; row = 1, col = 1)
    @test _lay(bx)[:boxmode] == "overlay"
    # Bar gaps are figure-wide; an invalid one changes nothing.
    gp = subplots(1, 2; sync = false)
    plot_histogram!(gp, [1.0, 2, 2, 3]; row = 1, col = 1)
    @test !haskey(_lay(gp), :bargap)
    plot_bar!(gp, ["a", "b"], [1, 2]; row = 1, col = 2, bargap = 0.25, bargroupgap = 0.05)
    @test (_lay(gp)[:bargap], _lay(gp)[:bargroupgap]) == (0.25, 0.05)
    snap = _json(gp)
    @test_throws ArgumentError plot_bar!(gp, ["a"], [1]; row = 1, col = 1, bargap = 2.0)
    @test _json(gp) == snap
end

@testset "cells keep their own axis type, colour axes and style cycle" begin
    # A log cell: ranges are data units, validated, and a histogram is binned in log space.
    sf = subplots(1, 2; sync = false)
    update_xaxes!(sf; row = 1, col = 2, type = "log")
    plot_scatter!(sf, [1.0, 10.0, 100.0], [1.0, 2.0, 3.0]; row = 1, col = 2, xrange = [1, 100])
    @test _ax(sf, :xaxis2)[:range] ≈ [0.0, 2.0]
    e = _err(() -> plot_scatter!(sf, [1.0, 10.0], [1.0, 2.0]; row = 1, col = 2, xrange = [-1, 100]))
    @test e isa ArgumentError && startswith(e.msg, "plot_scatter!:") && occursin("logarithmic", e.msg)
    @test length(sf.plot.data) == 1 && !haskey(_ax(sf, :xaxis), :type)
    plot_histogram!(sf, exp10.(range(0, 3; length = 200)); row = 1, col = 2)
    @test sf.plot.data[end][:type] == "bar" && sf.plot.data[end][:xaxis] == "x2"
    lin = subplots(1, 2; sync = false)
    plot_histogram!(lin, exp10.(range(0, 3; length = 200)); row = 1, col = 2)
    @test lin.plot.data[end][:type] == "histogram"
    sec = subplots(1, 1; sync = false, specs = fill(Spec(secondary_y = true), 1, 1))
    plot_scatter!(sec, [1.0, 2.0], [1.0, 2.0])
    update_yaxes!(sec; row = 1, col = 1, secondary_y = true, type = "log")
    plot_scatter!(sec, [1.0, 2.0], [1.0, 1000.0]; secondary_y = true, yrange = [1, 1000])
    @test _ax(sec, :yaxis2)[:range] ≈ [0.0, 3.0] && _ax(sec, :yaxis2)[:overlaying] == "y"

    # A numbered colour axis reaches the figure; its bar goes next to the cell.
    c = subplots(1, 2; sync = false)
    plot_pcolormesh!(c, [0.0, 1.0, 2.0], [0.0, 1.0, 2.0], [1.0 2.0; 3.0 4.0]; row = 1, col = 2, coloraxis = "coloraxis3")
    ca = _ax(c, :coloraxis3)
    @test (ca[:cmin], ca[:cmax]) == (1.0, 4.0) && only(c.plot.data)[:coloraxis] == "coloraxis3"
    @test _lf(ca[:colorbar])[:x] > _dom(c, :xaxis2)[2] && !haskey(_lay(c), :coloraxis)

    # Equal aspect anchors each cell's y axis to its own x axis.
    eq = subplots(2, 2; sync = false)
    plot_heatmap!(eq, collect(1.0:3), collect(1.0:3), rand(3, 3); row = 2, col = 1, equalar = true)
    plot_quiver!(eq, [0.0, 1], [0.0, 1], [0.5, 0.5], [0.2, 0.2]; row = 2, col = 2)
    @test (_ax(eq, :yaxis3)[:scaleanchor], _ax(eq, :yaxis4)[:scaleanchor]) == ("x3", "x4")
    @test !haskey(_ax(eq, :xaxis), :scaleanchor)

    # Each cell starts its own dash cycle (as each matplotlib Axes does); a
    # field family takes no cycle position.
    cyc = subplots(1, 2; sync = false)
    with_style(; cycle = :dash) do
        plot_scatter!(cyc, [1.0, 2.0], [1.0, 2.0]; row = 1, col = 1)
        plot_contour!(cyc, [1.0 2.0; 3.0 4.0]; row = 1, col = 2)
        plot_scatter!(cyc, [1.0, 2.0], [2.0, 2.0]; row = 1, col = 2)
        plot_scatter!(cyc, [1.0, 2.0], [3.0, 2.0]; row = 1, col = 1)
    end
    dash(t) = haskey(t.fields, :line) ? get(_lf(t[:line]), :dash, nothing) : nothing
    @test [dash(t) for t in cyc.plot.data] == ["solid", nothing, "solid", "dash"]

    # shared_coloraxis = true links the surfaces already drawn: one bar, one scale.
    s3 = subplots(1, 2; sync = false, specs = [Spec(kind = "scene") Spec(kind = "scene")])
    plot_surface!(s3, rand(3, 3); row = 1, col = 1, colorscale = "Viridis", shared_coloraxis = true)
    plot_surface!(s3, 5 .+ rand(3, 3); row = 1, col = 2, shared_coloraxis = true)
    @test all(get(t.fields, :coloraxis, nothing) == "coloraxis" for t in s3.plot.data)
    @test _ax(s3, :coloraxis)[:colorscale] == [Any[t, c] for (t, c) in colormap("Viridis")]
    @test _lf(_ax(s3, :coloraxis)[:colorbar])[:x] > 1.0
    plain = subplots(1, 2; sync = false, specs = [Spec(kind = "scene") Spec(kind = "scene")])
    plot_surface!(plain, rand(3, 3); row = 1, col = 1)
    plot_surface!(plain, rand(3, 3); row = 1, col = 2)
    @test all(!haskey(t.fields, :coloraxis) for t in plain.plot.data)
end

# ---------------------------------------------------------------------------
# Insets and legends
# ---------------------------------------------------------------------------

@testset "insets: registration, routing, own axes, removal and validation" begin
    sf = subplots(1, 2; sync = false, insets = [PlotlyBase.Inset(cell = (1, 2), l = 0.5, w = 0.4, b = 0.5, h = 0.4)])
    rec = only(sf.insets)
    hx, hy = _dom(sf, :xaxis2), _dom(sf, :yaxis2)
    @test (rec.row, rec.col, rec.xref, rec.yref) == (1, 2, "x3", "y3")
    @test collect(rec.xdomain) ≈ [hx[1] + 0.5 * _span(hx), hx[1] + 0.9 * _span(hx)]
    @test collect(rec.ydomain) ≈ [hy[1] + 0.5 * _span(hy), hy[1] + 0.9 * _span(hy)]
    @test _ax(sf, :xaxis3)[:automargin] == false

    # Inset traces use the host cell's legend.
    plot_scatter!(sf, 1:3, [1.0, 2.0, 3.0]; legend = "host", row = 1, col = 2)
    plot_scatter!(sf, 1:3, [3.0, 2.0, 1.0]; legend = "inset", row = 1, col = 2, inset = 1)
    @test (sf.plot.data[2][:xaxis], sf.plot.data[2][:yaxis]) == ("x3", "y3")
    @test sf.plot.data[1][:legend] == sf.plot.data[2][:legend]
    @test inset!(sf, (0.1, 0.1, 0.3, 0.3); row = 1, col = 1) == 2
    subplot!(sf, 1, 1)
    @test update_xaxes!(sf; inset = 1, type = "log") === sf
    @test _ax(sf, :xaxis3)[:type] == "log" && !haskey(_ax(sf, :xaxis2), :type)
    @test (sf.current_row, sf.current_col) == (1, 2)
    snap = _json(sf)
    for (call, fragment) in ((() -> update_xaxes!(sf; inset = 3, type = "log"), "unknown inset id 3"),
            (() -> update_xaxes!(sf; row = 1, col = 1, inset = 1, type = "log"), "belongs to cell (1, 2)"),
            (() -> update_xaxes!(sf; row = 1, inset = 1, type = "log"), "together"),
            (() -> plot_scatter!(sf, [1.0], [1.0]; row = 1, col = 2, inset = 5), "inset"))
        e = _err(call)
        @test e isa ArgumentError && occursin(fragment, e.msg)
    end
    @test _json(sf) == snap
    # purge! keeps the grid's insets and drops inset!'s.
    purge!(sf)
    @test length(sf.insets) == 1 && sf.insets[1].xkey == :xaxis3

    for (insets, fragment) in (([PlotlyBase.Inset(cell = (2, 2))], "outside the 1 × 2 grid"),
            ([PlotlyBase.Inset(cell = (1, 2), colspan = 2)], "colspan/rowspan"),
            ([PlotlyBase.Inset(cell = (1, 2), l = 0.7, w = 0.5)], "reaches outside its cell"),
            ([PlotlyBase.Inset(cell = (1, 2), b = NaN)], "`insets[1].b`"),
            ([PlotlyBase.Inset(cell = (1, 2), h = "half")], "`insets[1].h`"),
            (true, "vector of `Inset"))
        e = _err(() -> subplots(1, 2; sync = false, insets = insets))
        @test e isa ArgumentError && startswith(e.msg, "subplots:") && occursin(fragment, e.msg)
    end
    e = _err(() -> subplots(1, 2; sync = false, specs = [Spec(kind = "polar") Spec()], insets = [PlotlyBase.Inset(cell = (1, 1))]))
    @test e isa ArgumentError && occursin("not a Cartesian", e.msg)

    # Every family routes into an inset of a non-(1, 1) cell, host untouched.
    r = subplots(1, 2; sync = false)
    k = inset!(r, (0.55, 0.55, 0.4, 0.4); row = 1, col = 2)
    plot_scatter!(r, 1:3, [1.0, 2.0, 3.0]; legend = "s", row = 1, col = 2, inset = k)
    plot_heatmap!(r, rand(3, 4); row = 1, col = 2, inset = k)
    plot_bar!(r, ["a", "b"], [1.0, 2.0]; row = 1, col = 2, inset = k)
    @test all(t[:xaxis] == r.insets[k].xref && t[:yaxis] == r.insets[k].yref for t in r.plot.data)
    @test !haskey(_ax(r, :xaxis2), :range)
    # The inset's colorbar is right of the host cell, level with the inset.
    bar = _bar(r.plot.data[2])
    @test bar[:x] >= _dom(r, :xaxis2)[2]
    iy = _dom(r, r.insets[k].ykey)
    @test bar[:y] ≈ (iy[1] + iy[2]) / 2 && bar[:len] ≈ _span(iy)

    # equalar on an inset constrains the inset's axes inside its rectangle.
    q = subplots(1, 1; sync = false)
    plot_scatter!(q, _HX, sin.(_HX))
    k = inset!(q, (0.5, 0.5, 0.45, 0.45))
    plot_heatmap!(q, _HX, _HY, _HZ; inset = k, equalar = true)
    ik = q.insets[k]
    @test _axget(q, ik.ykey, :scaleanchor) == ik.xref && _axget(q, :yaxis, :scaleanchor) === nothing
    xd, yd = _dom(q, ik.xkey), _dom(q, ik.ykey)
    @test ik.xdomain[1] - 1e-9 <= xd[1] && xd[2] <= ik.xdomain[2] + 1e-9
    @test ik.ydomain[1] - 1e-9 <= yd[1] && yd[2] <= ik.ydomain[2] + 1e-9

    # remove_inset! takes the inset's colorbar title with it.
    m = subplots(1, 1; sync = false)
    plot_scatter!(m, 1:3, [1.0, 2, 3]; legend = "main")
    k = inset!(m, (0.55, 0.55, 0.4, 0.4))
    plot_heatmap!(m, 1:15, 1:12, rand(15, 12); inset = k, colorbar_title = "\$u\$ (V)")
    @test count(n -> occursin("colorbar_title", n), _names(m)) == 1
    remove_inset!(m, k)
    @test count(n -> occursin("colorbar_title", n), _names(m)) == 0
end

@testset "legends: figure legend options, cell legends inside their cell" begin
    sf = subplots(1, 2; sync = false, per_subplot_legends = false, legend_position = :bottomleft,
        legend_bgcolor = "#123456", legend_bordercolor = "#654321", legend_borderwidth = 2)
    plot_scatter!(sf, [1.0, 2.0], [1.0, 2.0]; row = 1, col = 2, legend = "a")
    lg = _ax(sf, :legend)
    @test (lg[:bgcolor], lg[:bordercolor], lg[:borderwidth], lg[:xanchor], lg[:yanchor]) ==
        ("#123456", "#654321", 2, "left", "bottom")
    # A legend the user placed is kept by later mutators.
    relayout!(sf; legend = attr(x = 0.5, y = 0.5, xanchor = "center", yanchor = "middle"))
    plot_scatter!(sf, [1.0, 2.0], [2.0, 3.0]; row = 1, col = 1, legend = "b")
    @test _ax(sf, :legend)[:x] == 0.5
    out = subplots(1, 2; sync = false, per_subplot_legends = false, legend_position = :outside_bottom)
    plot_scatter!(out, 1:3, [1.0, 2.0, 3.0]; legend = "only", row = 1, col = 2)
    @test _ax(out, :legend)[:yref] == "container" && _lay(out)[:showlegend] == true

    # Per-subplot legends (the default): one per cell, inside it; insets and
    # secondary axes use the host's; added and inserted traces join theirs.
    cells = subplots(1, 2; sync = false)
    add_trace!(cells, scatter(x = [1, 2], y = [1, 2], name = "a"); row = 1, col = 1)
    add_trace!(cells, scatter(x = [1, 2], y = [1, 2], name = "b"); row = 1, col = 2)
    @test [t[:legend] for t in cells.plot.data] == ["legend", "legend2"]
    addtraces!(cells, 1, scatter(x = [1, 2], y = [2, 3], name = "c"); row = 1, col = 2)
    @test cells.plot.data[1][:legend] == cells.plot.data[3][:legend] != cells.plot.data[2][:legend]
    for (i, xkey) in ((1, :xaxis2), (2, :xaxis))
        box = _ax(cells, Symbol(cells.plot.data[i][:legend]))
        @test _dom(cells, xkey)[1] <= box[:x] <= _dom(cells, xkey)[2]
    end
    sec = subplots(2, 1; sync = false, specs = fill(Spec(secondary_y = true), 2, 1))
    plot_scatter!(sec, 1:3, [1.0, 2.0, 3.0]; legend = "a", row = 1, col = 1)
    plot_scatter!(sec, 1:3, [1.0, 2.0, 3.0]; legend = "b", row = 2, col = 1)
    plot_scatter!(sec, 1:3, [3.0, 2.0, 1.0]; legend = "c", row = 2, col = 1, secondary_y = true)
    @test [t[:legend] for t in sec.plot.data] == ["legend", "legend2", "legend2"]

    # The legend stays clear of the cell's colorbar, whatever the position.
    for position in (:topright, :right, :bottomright, :top, :bottomleft)
        placed = subplots(1, 1; sync = false, legend_position = position)
        plot_heatmap!(placed, rand(3, 3))
        plot_scatter!(placed, 1:3, [1.0, 2.0, 3.0]; legend = "s")
        box = _ax(placed, :legend)
        @test _dom(placed, :xaxis)[1] <= box[:x] <= _dom(placed, :xaxis)[2] < _bar(placed.plot.data[1])[:x]
    end

    # Cell legends take the style's legend font; a font the user set is kept.
    with_style(:publication) do
        f = subplots(1, 2; sync = false)
        plot_scatter!(f, 1:3, [1.0, 2.0, 3.0]; legend = "a", row = 1, col = 1)
        plot_scatter!(f, 1:3, [1.0, 2.0, 3.0]; legend = "b", row = 1, col = 2)
        @test _lf(_ax(f, :legend2)[:font])[:size] == _LY._active_style().legend_fontsize
        relayout!(f; legend2 = attr(font = attr(size = 20, color = "red")))
        plot_scatter!(f, 1:3, [3.0, 2.0, 1.0]; legend = "c", row = 1, col = 2)
        @test _lf(_ax(f, :legend2)[:font])[:size] == 20
    end

    # Rule-placed cell legends of a row do not reach the next cell.
    x = collect(range(0.0, 1.0; length = 30))
    row = with_style(:nature) do
        s = subplots(1, 3; sync = false)
        for c in 1:3
            plot_scatter!(s, x, x .^ c; row = 1, col = c, legend = ["model $c"], xlabel = "x", ylabel = "y")
        end
        figsize!(s, :nature; columns = 2)
        s
    end
    for (c, id) in enumerate((:legend, :legend2))
        lg = _ax(row, id)
        haskey(lg, :x) || continue
        @test lg[:x] < _dom(row, Symbol(:xaxis, c + 1))[1]
    end
end

# ---------------------------------------------------------------------------
# Shared axes
# ---------------------------------------------------------------------------

# Shared-axis groups of `sf` read from `matches`: root => members.
function _match_groups(sf)
    fields = _lay(sf)
    groups = Dict{Symbol, Vector{Symbol}}()
    for (key, axis) in fields
        occursin(r"^[xy]axis\d*$", String(key)) || continue
        a = _lf(axis)
        (haskey(a, :overlaying) || !haskey(a, :matches)) && continue
        root = Symbol(String(key)[1], "axis", String(a[:matches])[2:end])
        haskey(fields, root) && push!(get!(() -> Symbol[root], groups, root), key)
    end
    return groups
end

# Group invariants: tick settings and one-sided limits equal on every member,
# range/autorange on the root only, no title on a member with hidden labels.
function _group_problems(sf)
    problems = String[]
    inset_keys = Set(k for i in sf.insets for k in (i.xkey, i.ykey))
    for (root, members) in _match_groups(sf)
        axes = Dict(m => _ax(sf, m) for m in members)
        for name in (:type, :tickvals, :ticktext, :tickformat, :dtick, :tickfont, :tickangle)
            considered = name in (:tickfont, :tickangle) ? filter(!in(inset_keys), members) : members
            length(unique(JSON.json(get(axes[m], name, nothing)) for m in considered)) <= 1 ||
                push!(problems, "$root: $name differs")
        end
        length(unique(JSON.json(get(_lf(get(axes[m], :autorangeoptions, attr())), :minallowed, nothing))
            for m in members)) <= 1 || push!(problems, "$root: limits differ")
        for m in members
            m !== root && (haskey(axes[m], :range) || haskey(axes[m], :autorange)) &&
                push!(problems, "$m states a range")
            t = _title_text(axes[m])
            get(axes[m], :showticklabels, true) === false && t isa AbstractString && !isempty(t) &&
                push!(problems, "$m (hidden labels) has a title")
        end
    end
    return problems
end

@testset "shared axes: one group per sharing mode, types and ranges on the root" begin
    cells = ((1, 1), (1, 2), (2, 1), (2, 2))
    key(sf, letter, (r, c)) = (t = _LY._cell_target(sf; row = r, col = c); letter === :x ? t.xkey : t.ykey)
    for letter in (:x, :y), mode in (true, "rows", "columns", "all"), scale in (:log, :reversed)
        sf = subplots(2, 2; sync = false, (letter === :x ? (shared_xaxes = mode,) : (shared_yaxes = mode,))...)
        for (i, cell) in enumerate(cells)
            base = Float64[2i + j for j in 1:5]
            x, y = letter === :x ? (base, [1.0, 3, 2, 5, 4]) : ([1.0, 3, 2, 5, 4], base)
            skw = cell == (1, 1) && scale === :log ? (letter === :x ? (xscale = "log",) : (yscale = "log",)) : NamedTuple()
            plot_scatter!(sf, x, y; row = cell[1], col = cell[2], skw...)
        end
        scale === :reversed && (letter === :x ? update_xaxes!(sf; row = 1, col = 1, autorange = "reversed") :
            update_yaxes!(sf; row = 1, col = 1, autorange = "reversed"))
        (letter === :x ? xrange! : yrange!)(sf, [4.0, 9.0]; row = 1, col = 2)
        @test isempty(_group_problems(sf))
        groups = _match_groups(sf)
        g11 = only(r for (r, m) in groups if key(sf, letter, (1, 1)) in m)
        g12 = only(r for (r, m) in groups if key(sf, letter, (1, 2)) in m)
        # The scale set on (1, 1) is the whole group's; the range set on
        # (1, 2) is stated on its group's root.
        scale === :log && @test all(m -> _axget(sf, m, :type) == "log", groups[g11])
        @test _axget(sf, g12, :autorange) === false
        want = scale === :log && g12 == g11 ? log10.([4.0, 9.0]) : [4.0, 9.0]
        @test Float64.(_axget(sf, g12, :range)) ≈ want
        scale === :reversed && g12 != g11 && @test _axget(sf, g11, :autorange) == "reversed"
        # Tick labels show on the bottom row (x) / first column (y) only.
        hidden = letter === :x ? key(sf, :x, (1, 1)) : key(sf, :y, (1, 2))
        mode in (true, "all", letter === :x ? "columns" : "rows") &&
            @test _axget(sf, hidden, :showticklabels) === false
    end
    # Unshared grids get no groups and no autorange entries.
    plain = subplots(2, 2; sync = false)
    @test isempty(_match_groups(plain))
    @test all(_lf(a) isa AbstractDict && !haskey(_lf(a), :autorange) for (k, a) in _lay(plain) if occursin(r"^[xy]axis", String(k)))
    # Shared roots autorange explicitly; a fixed range on one group leaves the others autoranging.
    sh = subplots(2, 2; sync = false, shared_xaxes = true, shared_yaxes = true)
    plot_scatter!(sh, 1:3, [1, 2, 3]; row = 2, col = 1, xrange = (0, 5))
    roots = collect(keys(_match_groups(sh)))
    fixed = [r for r in roots if _axget(sh, r, :range) !== nothing]
    @test length(fixed) == 1
    @test all(_axget(sh, r, :autorange) === true for r in setdiff(roots, fixed))
end

@testset "shared axes: helpers, keywords and relayout! act on the group" begin
    # Ticks and range set through one cell reach every member; the title sits
    # on the member that shows tick labels.
    sf = subplots(2, 1; sync = false, shared_xaxes = true)
    plot_scatter!(sf, 1:10, collect(1.0:10.0); row = 1, col = 1, xrange = [2, 5])
    @test !haskey(_ax(sf, :xaxis), :range) && _ax(sf, :xaxis2)[:range] == [2, 5]
    xticks!(sf, [4.0, 6.0], ["a", "b"]; row = 1, col = 1)
    @test _ax(sf, :xaxis)[:ticktext] == _ax(sf, :xaxis2)[:ticktext] == ["a", "b"]
    xlabel!(sf, "quantity"; row = 1, col = 1)
    @test _title_text(_ax(sf, :xaxis2)) == "quantity" && _title_text(_ax(sf, :xaxis)) === nothing
    # An x scale on one member types the group.
    plot_scatter!(sf, [1.0, 10.0, 100.0], [1.0, 2.0, 3.0]; row = 2, col = 1, xscale = "log")
    @test _ax(sf, :xaxis)[:type] == _ax(sf, :xaxis2)[:type] == "log"
    # update_xaxes!/relayout! ranges on a follower move to the root; clearing restores autorange.
    u = subplots(2, 1; sync = false, shared_xaxes = true)
    plot_scatter!(u, 1:10, collect(1.0:10.0); row = 2, col = 1)
    update_xaxes!(u; row = 1, col = 1, range = [1, 4])
    @test _ax(u, :xaxis2)[:range] == [1, 4] && _ax(u, :xaxis2)[:autorange] === false && !haskey(_ax(u, :xaxis), :range)
    relayout!(u; xaxis_range = [0, 5])
    @test _ax(u, :xaxis2)[:range] == [0, 5]
    xrange!(u, nothing; row = 1, col = 1)
    @test !haskey(_ax(u, :xaxis2), :range) && _ax(u, :xaxis2)[:autorange] !== false
    for call in (s -> relayout!(s; yaxis2_type = "log"), s -> relayout!(s; yaxis2 = attr(type = "log")),
                 s -> update!(s; layout = Layout(yaxis2_type = "log")))
        s = subplots(1, 2; sync = false, shared_yaxes = true)
        @test call(s) === s
        @test (_axget(s, :yaxis, :type), _axget(s, :yaxis2, :type)) == ("log", "log")
    end
    s = subplots(1, 2; sync = false)
    relayout!(s; yaxis2_type = "log")
    @test _axget(s, :yaxis, :type) === nothing
    @test_throws ArgumentError relayout!(subplots(1, 2; sync = false, shared_yaxes = true); row = 1, yaxis2_type = "linear")

    # One-sided limits reach every member and replace the earlier one.
    lim(s, k) = Dict(_lf(_axget(s, k, :autorangeoptions)))
    l = subplots(2, 1; sync = false, shared_xaxes = true)
    plot_scatter!(l, 1:10, collect(1.0:10); row = 2, col = 1, xrange = (nothing, 20))
    @test lim(l, :xaxis) == lim(l, :xaxis2) == Dict(:maxallowed => 20)
    plot_scatter!(l, 1:10, collect(1.0:10); row = 1, col = 1, xrange = (-5, nothing))
    @test lim(l, :xaxis) == lim(l, :xaxis2) == Dict(:minallowed => -5)

    # A secondary y axis is not a member of the y group.
    sy = subplots(1, 2; sync = false, shared_yaxes = true, specs = [Spec(secondary_y = true) Spec()])
    plot_scatter!(sy, 1:3, [1.0, 2.0, 3.0]; row = 1, col = 1)
    plot_scatter!(sy, 1:3, [10.0, 20.0, 30.0]; row = 1, col = 1, secondary_y = true, yscale = "log")
    seckey = Symbol("yaxis", sy.plot.data[2][:yaxis][2:end])
    @test _axget(sy, seckey, :type) == "log" && _axget(sy, :yaxis, :type) != "log"

    # Styling the hidden-label axes keeps the shown title's text.
    col = subplots(3, 1; sync = false, shared_xaxes = true)
    for r in 1:3
        plot_scatter!(col, 1:3, [1.0, 2.0, 3.0]; row = r, col = 1)
    end
    xlabel!(col, "position"; row = 3, col = 1)
    set_fonts!(col; label = 8, units = :pt)
    update_xaxes!(col; title_font_size = 11)
    @test _title_text(_ax(col, :xaxis3)) == "position" && _lf(_lf(_ax(col, :xaxis3)[:title])[:font])[:size] == 11

    # An inset sharing x keeps its own tick font and angle, takes the group's ticks.
    ins = subplots(2, 1; sync = false, shared_xaxes = true)
    plot_scatter!(ins, 1:10, collect(1.0:10); row = 1, col = 1)
    plot_scatter!(ins, 1:10, collect(1.0:10); row = 2, col = 1)
    k = inset!(ins, (0.6, 0.6, 0.3, 0.3); row = 1, col = 1, sharex = true)
    ik = ins.insets[k].xkey
    font = _lf(_axget(ins, ik, :tickfont))[:size]
    set_fonts!(ins; row = 2, col = 1, tick = 7)
    xticks!(ins; angle = 30, inset = k)
    @test _lf(_axget(ins, :xaxis, :tickfont))[:size] == 7 && _lf(_axget(ins, ik, :tickfont))[:size] == font
    @test _axget(ins, ik, :tickangle) == 30 && _axget(ins, :xaxis, :tickangle) === nothing
    xticks!(ins, [2.0, 4.0]; inset = k)
    @test _axget(ins, :xaxis, :tickvals) == _axget(ins, ik, :tickvals) == [2.0, 4.0]
end

@testset "shared axes: styling and layout calls keep the group invariants" begin
    function build(mode)
        kw = mode === :x ? (shared_xaxes = true,) : (shared_xaxes = "all", shared_yaxes = "all")
        sf = subplots(2, 2; sync = false, specs = [Spec() Spec(); Spec() Spec(secondary_y = true)],
            subplot_titles = ["a" "b"; "c" "d"], kw...)
        for r in 1:2, c in 1:2
            plot_scatter!(sf, [1.0, 2.0, 4.0], [1.0, 3.0, 2.0] .* (r + c); row = r, col = c)
        end
        plot_scatter!(sf, [1.0, 2.0, 4.0], [10.0, 20.0, 15.0]; row = 2, col = 2, secondary_y = true)
        inset!(sf, (0.55, 0.55, 0.4, 0.4); row = 1, col = 1, sharex = true, sharey = true)
        xlabel!(sf, "x of (1,1)"; row = 1, col = 1)
        return sf
    end
    calls = [
        sf -> set_fonts!(sf; tick = 9, label = 10, title = 12),
        sf -> set_template!(sf, "plotly_dark"),
        sf -> tight_layout!(sf),
        sf -> xticks!(sf; angle = 20, inset = 1),
        sf -> spines!(sf; style = :open),
        sf -> xticks!(sf, [1.0, 2.0, 4.0]; row = 1, col = 2),
        sf -> xrange!(sf, (0, nothing); row = 1, col = 1),
        sf -> relayout!(sf; xaxis4 = attr(tickprefix = "~"), xaxis_range = [0, 5]),
        sf -> update_xaxes!(sf; row = 1, col = 2, autorangeoptions = attr(minallowed = 0)),
        sf -> with_style(() -> plot_scatter!(sf, [1.0, 10.0, 1e3, 1e5], [1.0, 10.0, 1e3, 1e5]; row = 2, col = 1,
            xscale = "log", yscale = "log"), :ieee),
        sf -> xlabel!(sf, "A very long shared axis title that runs well past the width of its column "^2; row = 1, col = 2),
        sf -> plot_heatmap!(sf, [1.0 2 3; 4 5 6]; row = 1, col = 2),
        sf -> panel_labels!(sf),
        sf -> figsize!(sf, :ieee),
        sf -> remove_inset!(sf, 1),
    ]
    for mode in (:x, :all), call in calls
        sf = build(mode)
        call(sf)
        @test isempty(_group_problems(sf))
        @test _settled(sf)
    end
end

# ---------------------------------------------------------------------------
# What the finalizer settles: field ranges, equal aspect, room, margins
# ---------------------------------------------------------------------------

@testset "the range estimate of a shared axis is the group's" begin
    # The first cell's own y data stay in 0..1; the group shows up to 2×10⁴.
    sy = subplots(1, 2; sync = false, shared_yaxes = true)
    plot_scatter!(sy, [0.0, 1.0], [0.0, 1.0]; row = 1, col = 1)
    plot_scatter!(sy, [0.0, 1.0], [0.0, 2e4]; row = 1, col = 2)
    p = _lplot(sy)
    accs = _LY._fin_collect_axes(p)
    for key in (:yaxis, :yaxis2)
        lo, hi = _LY._fin_shown_range(p.layout, key, accs)
        @test lo ≈ -1000 && hi ≈ 21000
    end
end

@testset "the category labels of an x axis are read once per finalize" begin
    # The category labels of an x axis: each distinct text classified once
    # (a box plot of 3e5 samples in four categories classified every sample,
    # 70 ms on every finalize), in order, Symbols as text; a text that reads
    # as a number or a date makes an untyped axis no category axis.
    cats(values) = (f = Plot(PlotlySupply.PlotlyBase.box(x = values, y = rand(length(values))));
        _LY._fin_x_categories(f.layout, :xaxis, _LY._fin_collect_axes(f)))
    @test cats(repeat(["beta", "alpha", "beta", "gamma"], 1000)) == ["beta", "alpha", "gamma"]
    @test cats([:a, :b, :a]) == ["a", "b"]
    @test cats(["a", "2", "b"]) === nothing && cats(["a", "2020-01-02"]) === nothing && cats([1, 2]) === nothing
    big = plot_box(rand(["alpha", "beta", "gamma", "delta"], 300_000), randn(300_000))
    @test sort(_LY._fin_x_categories(big.layout, :xaxis, _LY._fin_collect_axes(big))) == ["alpha", "beta", "delta", "gamma"]
end

@testset "the shared groups of a grid are read once per finalize" begin
    # A grid of shared axes asked for its `matches` groups for every axis in
    # every margin estimate (each a scan of the whole layout: an 8 x 8 shared
    # grid was built in 3 s, 1.1 s in 2.0.1); they are read once per run, with
    # the same estimates.
    sf = subplots(3, 3; sync = false, shared_xaxes = true, shared_yaxes = true)
    for r in 1:3, c in 1:3
        plot_scatter!(sf, collect(1.0:5.0) .* c, collect(1.0:5.0) .* 10.0^r; row = r, col = c)
    end
    p = _lplot(sf)
    accs = _LY._fin_collect_axes(p)
    keys9 = [k for k in keys(p.layout.fields) if occursin(r"^[xy]axis\d*$", String(k))]
    plain = Dict(k => get(accs, k, nothing) for k in keys9 if get(accs, k, nothing) !== nothing)
    @test all(_LY._fin_shown_range(p.layout, k, accs) == _LY._fin_shown_range(p.layout, k, plain) for k in keys9)
    groups = accs.memo[:match_members]
    @test 1 <= length(groups) <= 6 && all(m -> m isa Vector{Symbol}, values(groups))
end

@testset "the range estimate pads the traces plotly.js pads" begin
    # plotly.js 2.35.2 (scatter calcAxisExpansion) pads the x extremes of a
    # scatter only with markers, text or y error bars, and its y extremes
    # unless it fills to x; heatmaps are tight. Every extent was padded by
    # 5 %: x = 1:5 drawn as a line, which plotly.js ranges to [1, 5], was
    # estimated at [0.8, 5.2].
    shown(f, key) = (p = _lplot(f); _LY._fin_shown_range(p.layout, key, _LY._fin_collect_axes(p)))
    y = [1.0, 4.0, 9.0, 16.0, 25.0]
    line = plot_scatter(1:5, y; mode = "lines")
    @test shown(line, :xaxis) == (1.0, 5.0)
    @test all(shown(line, :yaxis) .≈ (-0.2, 26.2))
    for mode in ("markers", "lines+markers", "text")
        @test all(shown(plot_scatter(1:5, y; mode, text = string.(1:5)), :xaxis) .≈ (0.8, 5.2))
    end
    # y error bars pad x; a fill to zero x pads the data end but not 0, and
    # leaves y tight
    errs = plot_scatter(1:5, y; mode = "lines", error_y = fill(1.0, 5))
    @test all(shown(errs, :xaxis) .≈ (0.8, 5.2))
    filled = plot_scatter(1:5, y; mode = "lines")
    restyle!(filled, 1; fill = "tozerox")
    @test all(shown(filled, :xaxis) .≈ (0.0, 5.25)) && shown(filled, :yaxis) == (1.0, 25.0)
    # plotly's default mode: lines and markers below 20 points, lines from 20
    few = Plot(scatter(x = 1:5, y = y))
    many = Plot(scatter(x = 1:20, y = collect(1.0:20.0)))
    @test all(shown(few, :xaxis) .≈ (0.8, 5.2)) && shown(many, :xaxis) == (1.0, 20.0)
    # a padded trace pads only its own extremes: markers inside a line's span
    mixed = plot_scatter(1:5, y; mode = "lines")
    plot_scatter!(mixed, [2.0, 3.0], [5.0, 6.0]; mode = "markers")
    @test shown(mixed, :xaxis) == (1.0, 5.0)
    # what the tick-label estimate counts: a line up to 975 shows no "1000"
    up = plot_scatter(collect(0.0:25.0:975.0), collect(1.0:40.0); mode = "lines")
    lo, hi = shown(up, :xaxis)
    @test hi == 975.0 && _LY._fin_tick_chars(_ax(up, :xaxis), lo, hi, 400.0, false, false) == 3
end

@testset "a thinned horizontal colorbar settles" begin
    # The thinning measures plotly's automatic labels ("0.15", "0.25"), also
    # while the bar holds the two values it wrote: measured on those, a pass
    # found the automatic count fitting, handed the bar back, and the next
    # thinned it again (every finalize wrote, 4 rounds each).
    z = reshape(collect(range(0.12, 0.28; length = 100)), 10, 10)
    for len in (0.18, 0.19, 0.2, 0.21)
        fig = plot_heatmap(z)
        colorbar!(fig; side = :bottom, len = len)
        before = _json(fig)
        @test _settled(fig) && _json(fig) == before
        @test _LY._FIN_LAST_ROUNDS[] == 1
        values = get(_bar(fig.data[1]), :tickvals, nothing)
        @test values isa AbstractVector && length(values) >= 2 && issubset(values, [0.15, 0.2, 0.25])
    end
    # Explicit values are labelled with their own decimals (an array tick is
    # formatted on a step a hundred times finer, trailing zeros dropped):
    # "0.125" is 5 characters, "0.25" 4.
    est(values) = _LY._fin_tick_chars(Dict{Symbol, Any}(:tickvals => values), 0.0, 0.5, 300.0, false, true)
    @test est([0, 0.125, 0.25, 0.375, 0.5]) == 5
    @test est([0.15, 0.25]) == 4 && est([0.2, 0.4]) == 3 && est([1, 2]) == 1
end

@testset "a short colorbar shows two tick labels" begin
    # plotly.js rounds the rough tick step up to the next of 2, 5, 10 x 10^k
    # strictly above it (Lib.roundUp): nticks = 2 over [0.25, 1.25] gives a
    # step of 1 and one label, so the bar gets two values instead.
    @test _LY._fin_auto_tick_step(0.25, 1.25, 2) == 1.0
    @test _LY._fin_auto_tick_count(0.25, 1.25, 2) == 1
    # Render probes: a y axis over [0, 2.5] at 100 px is labelled 0/1/2, an x
    # axis over [0, 10] at 300 px 0/5/10.
    @test _LY._fin_nice_step(2.5, 100.0, true) == 1.0
    @test _LY._fin_nice_step(10.0, 300.0, false) == 5.0
    fig = plot_heatmap([0.0, 1.0, 2.0], [0.0, 1.0], [0.25 1.25; 0.75 0.25; 1.25 0.25]; colorbar_title = "c")
    figsize!(fig, 300, 140)
    @test _settled(fig)
    svg = String(savefig(fig; format = "svg"))
    labels = [m.captures[1] for m in eachmatch(r"<g class=\"[xy]cb[^\"]*tick\"><text[^>]*>([^<]*)</text>", svg)]
    @test length(labels) >= 2
end

@testset "tick label estimates: huge decades and unabbreviated numbers" begin
    # Decades past 1e308 (10^p overflows Float64) are counted from p.
    big = plot_scatter([1.0, 2.0], [1.0, 1e300]; yscale = "log")
    @test yticks!(big; format = ".1e") === nothing
    @test _settled(big)
    @test _LY._fin_log_label_chars(309, "none", 3.0) > 300
    # exponentformat "none" writes every digit with thousands separators
    # (numSeparate): "50,000" and "100,000" where B writes "50k".
    est(format, lo, hi) = _LY._fin_tick_chars(Dict{Symbol, Any}(:exponentformat => format), lo, hi, 300.0, false, true)
    @test est("none", 0.0, 50000.0) == 6 && est("B", 0.0, 50000.0) == 3
    @test _LY._fin_log_label_chars(5, "none", 3.0) == 7 && _LY._fin_log_label_chars(5, "B", 3.0) == 4
end

@testset "tick label estimates follow a d3 tickformat" begin
    # A d3 `tickformat` writes the tick labels; the estimate counted
    # plotly's own labels: "0.0126" where ".4r" draws "0.01260".
    est(fmt, values) = _LY._fin_tick_chars(Dict{Symbol, Any}(:tickformat => fmt, :tickvals => values),
        0.0, 1.0, 300.0, false, true)
    @test est(".4r", [0.0126]) == 7
    @test est(".2f", [0.5, -2.25]) == 5          # "−2.25"
    @test est(".1%", [0.0126]) == 4              # "1.3%"
    @test est(",.0f", [12345.678]) == 6          # "12,346"
    @test est("~s", [1.5e6]) == 4                # "1.5M"
    @test est(".2e", [-0.0049]) == 8             # "−4.90e-3"
    @test est("\$.2f", [-0.0049]) == 5           # "$0.00": no sign on a zero
    @test est(".3s", [0.0]) == 4 && est(".4r", [0.0]) == 5   # "0.00", "0.000"
    # a format plotly.js refuses ("+.1f" becomes "~+.1f") leaves plotly's labels
    @test est("+.1f", [0.0126]) == est("", [0.0126])
    # automatic ticks of a linear axis, decades of a log axis
    @test _LY._fin_tick_chars(Dict{Symbol, Any}(:tickformat => ".3f"), 0.0, 10.0, 300.0, false, true) == 6
    @test _LY._fin_tick_chars(Dict{Symbol, Any}(:tickformat => ".0e"), -3.0, 3.0, 300.0, true, true) == 4
    # what plotly.js draws
    f = plot_scatter([0.0126, 0.0127], [1.0, 2.0]; mode = "markers")
    relayout!(f; xaxis_tickmode = "array", xaxis_tickvals = [0.0126], xaxis_tickformat = ".4r")
    svg = String(savefig(f; format = "svg", width = 400, height = 300))
    labels = [m[1] for m in eachmatch(r"<g class=\"xtick\"><text[^>]*>([^<]*)</text>", svg)]
    @test labels == ["0.01260"] && est(".4r", [0.0126]) == length(labels[1])
    # Extreme formats and values are counted, never thrown from the
    # finalizer (the figure could not be changed or exported after): a
    # percentage past floatmax, precision and width past Int.
    big = plot_scatter(1:3, [1e306, 5e306, 1e307])
    relayout!(big; yaxis_tickformat = ".0%")
    @test _err(() -> plot_scatter!(big, 1:3, [2e306, 3e306, 4e306])) === nothing && _settled(big)
    @test est(".0%", [1e307]) isa Int && est(".99999999999999999999f", [1.5]) isa Int &&
        est("99999999999999999999.2f", [1.5]) isa Int && est(".2f", [1e308]) isa Int
    wide = plot_scatter(1:3, [1.0, 2.0, 3.0])
    @test _err(() -> yticks!(wide; format = ".99999999999999999999f")) === nothing
end

@testset "the text estimates of a figure without a style read its font family" begin
    # The estimates measured text in the family of the figure's style; a
    # figure without one (the default look) took plotly's default list
    # whatever its `layout.font.family`: after set_fonts!(f; family = "Courier
    # New") a 91-character x title was left on one line and drawn from -28 to
    # 728 px on a 700 px page.
    long = "temperature of the sample measured at the probe position near the inlet of the channel (K)"
    f = plot_scatter(1:10, sin.(1:10); xlabel = long)
    @test !occursin("<br>", _title_text(_ax(f, :xaxis)))
    set_fonts!(f; family = "Courier New")
    p = _lplot(f)
    @test _LY._with_figure_style(_LY._text_scope_family, p) == "Courier New"
    @test occursin("<br>", _title_text(_ax(f, :xaxis))) && _settled(f)
    box = only(_svg_boxes(f, Dict("x" => "g.g-xtitle"))["x"])
    @test box[1] >= 0 && box[3] <= 700
    # The figure still carries no style, and math is drawn as before (it
    # inherits the text font only under a style that sets one).
    @test _LY._figure_recorded_style(p) === nothing
    @test _LY._with_figure_style(_LY._text_inherits_text_font, p) == false
    # Without a family of its own nothing changes.
    plain = plot_scatter(1:10, sin.(1:10); xlabel = "x")
    @test _LY._with_figure_style(_LY._text_scope_family, _lplot(plain)) == ""
end

@testset "a title is not broken narrower than its widest word" begin
    # A word wider than the room keeps a row of its own; breaking the other
    # rows narrower than it adds rows and no width. In a crowded 2 x 3 :aps
    # grid "frequency f (Hz)" took three rows, "frequency" / "f" / "(Hz)",
    # and ran into the turned tick labels of the cell below.
    @test _LY._fin_wrap_title("frequency f (Hz)", 5) == "frequency<br>f (Hz)"
    @test _LY._fin_wrap_title("time of flight in the sample (s)", 12) == "time of<br>flight in<br>the sample<br>(s)"
    @test _LY._fin_wrap_title("a b c", 1) == "a<br>b<br>c"
    math = "\$\\text{frequency }f\\text{ (Hz)}\$"
    word = _LY._text_extent("\$\\text{frequency}\$", 10.0)[1]
    wrapped = _LY._fin_wrap_math_title(math, word / 2, 10.0)
    @test _LY._fin_math_title_rows(wrapped) == 1
    @test occursin("{\\text{frequency}}\\\\{f\\text{ (Hz)}}", wrapped)
end

@testset "default title sizes are rounded as plotly.js rounds them" begin
    # plotly.js 2.35.2 draws a title that sets no size at Math.round(1.2 x)
    # the size of its text (Lib.bigFont; a figure title at 1.4 x), which
    # rounds a half up. The estimates rounded the half to even: over 8.75 px
    # text a 10 px title, where plotly.js draws 11 px.
    @test _LY._plotly_round(10.5) == 11 && _LY._plotly_round(11.5) == 12 && _LY._plotly_round(-2.5) == -2
    @test _LY._plotly_big_font(8.75) == 11 && _LY._plotly_big_font(12) == 14
    titled(size; kw...) = (f = plot_scatter(1:3, 1:3; xlabel = "\$x\$ title", ylabel = "y title", kw...);
        relayout!(f; font_size = size); f)
    auto = _lplot(titled(8.75)).layout
    given = titled(8.75)
    relayout!(given; xaxis_title_font_size = 11, yaxis_title_font_size = 11)
    given = _lplot(given).layout
    @test _LY._axes_title_font_size(auto, :xaxis, auto.fields[:xaxis]) == 11
    # each estimate reads the default title as the 11 px one plotly.js draws
    @test _LY._fin_title_push(auto.fields[:xaxis], 8.75) == _LY._fin_title_push(given.fields[:xaxis], 8.75)
    @test _LY._room_y_title_overhang(auto, :yaxis) == _LY._room_y_title_overhang(given, :yaxis)
    @test _LY._fin_math_xtitle_px(auto) == _LY._fin_math_xtitle_px(given) > 0
    top(layout) = _LY._axes_top_axis_depth(layout, Dict{Symbol, Any}(:title => Dict{Symbol, Any}(:text => "t"), :side => "top"))
    top11(layout) = _LY._axes_top_axis_depth(layout, Dict{Symbol, Any}(:title => Dict{Symbol, Any}(:text => "t",
        :font => Dict{Symbol, Any}(:size => 11)), :side => "top"))
    @test top(auto) == top11(auto)
    # a colorbar title over 8.75 px tick labels
    bar(size) = (h = plot_heatmap(rand(4, 4); colorbar_title = "intensity", width = 300, height = 300);
        h.data[1][:colorbar_tickfont_size] = 8.75; size === nothing || (h.data[1][:colorbar_title_font_size] = size);
        p = _lplot(h); _LY._fin_bar_plot_needs(_LY._fin_collect_bars(p, Any[])[1], p.layout))
    @test bar(nothing) == bar(11)
    # the figure title (1.4 x 7.5 = 10.5 -> 11) and the 3-D axis titles
    figure = plot_scatter(1:3, 1:3; title = "T")
    relayout!(figure; font_size = 7.5)
    @test _LY._legend_title_font_size(_lplot(figure), Dict{Symbol, Any}()) == 11
    scene = plot_scatter3d([1, 2], [1, 2], [1, 2])
    relayout!(scene; font_size = 8.75)
    @test _LY._s3_axis_labels(_lplot(scene), :scene)[1].title_size == 11
    # a category axis puts one label per bigFont px of its tick font: 21
    # categories on 210 px at 8.75 px take a step of two
    cats = plot_bar(["c$(i)" for i in 1:21], ones(21))
    relayout!(cats; xaxis_tickfont_size = 8.75)
    p = _lplot(cats)
    step = _LY._fin_x_label_set(p.layout, :xaxis, _LY._fin_collect_axes(p), 210.0, false)[2]
    @test step ≈ 2 * 210 / 21
end

@testset "a settled figure is not changed by a second finalize" begin
    # Constructors and mutators leave figures settled (one representative per
    # layout feature: titles, log colour, polar legend, scene, map, grid with
    # bars and legends, equal aspect with overlays, figure annotation).
    x = collect(range(0.1, 3.0; length = 40))
    θ = collect(range(0, 2π; length = 91))
    function grid_fig()
        with_style(:ieee) do
            sf = subplots(1, 2; sync = false)
            plot_scatter!(sf, x, x .^ 2; row = 1, col = 1, legend = "model", xlabel = "x", ylabel = "y")
            plot_heatmap!(sf, _HX, _HY, _HZ; row = 1, col = 2, colorbar_title = "E")
            sf
        end
    end
    function overlay_fig()
        f = plot_heatmap(_HX, _HY, _HZ; equalar = true)
        plot_quiver!(f, [1.0, 2.0], [1.0, 1.0], [0.2, 0.2], [0.1, 0.1]; legend = "v")
        xlabel!(f, "x (mm)")
        f
    end
    function caption_fig()
        f = plot_scatter(1:5, [1.0, 3, 2, 5, 4]; legend = "a")
        set_legend!(f; position = :outside_bottom)
        annotate!(f, 0.5, 0.01, "Source: simulation"; coords = :figure, showarrow = false, anchor = :bottom)
        f
    end
    figs = Any[
        () -> plot_scatter(x, sin.(x); title = "\$t\$ (s)", xlabel = repeat("a long axis title ", 6)),
        () -> plot_histogram2d(randn(60), randn(60); colornorm = :log, colorbar_title = "count"),
        () -> plot_scatterpolar(θ, [abs.(cos.(2 .* θ)), 0.5 .+ 0.3 .* cos.(θ)]; thetaunit = "radians", legend = ["a", "b"]),
        () -> plot_surface(1:5, 1:4, rand(5, 4); colorbar_title = "\$\\Phi\$ (V)"),
        () -> plot_choropleth(["USA", "CAN"], [1.0, 2.0]),
        grid_fig, overlay_fig, caption_fig,
    ]
    for build in figs
        fig = build()
        before = _json(fig)
        @test _settled(fig)
        @test _json(fig) == before
    end
end

@testset "a `matches` reference to a missing axis creates no axis" begin
    # plotly.js drops a `matches` naming an axis that neither the layout nor a
    # trace has: the axis stays its own group, keeps its tight field range,
    # and no axis appears for the reference (the first finalize created
    # `xaxis5`, the second one wrote its autorange).
    fig = plot_heatmap(_HX, _HY, _HZ)
    clip = _clip(fig, :xaxis)
    relayout!(fig; xaxis_matches = "x5")
    _LY._finalize_figure!(fig)
    @test !haskey(_lay(fig), :xaxis5)
    @test _clip(fig, :xaxis) == clip !== nothing
    @test _settled(fig)
    # Through a chain, the last axis that exists is the root.
    sf = subplots(1, 2; sync = false)
    plot_heatmap!(sf, _HX, _HY, _HZ; row = 1, col = 1)
    plot_heatmap!(sf, _HX, _HY, _HZ; row = 1, col = 2)
    relayout!(sf.plot; xaxis_matches = "x2", xaxis2_matches = "x7")
    _LY._finalize_figure!(sf)
    @test !haskey(_lay(sf), :xaxis7)
    @test _clip(sf, :xaxis) == _clip(sf, :xaxis2) !== nothing
    @test _settled(sf)
end

@testset "field axes are tight on the cell edges; overlays outside widen them" begin
    p = plot_heatmap(_HX, _HY, _HZ)
    @test _clip(p, :xaxis) == (-0.25, 4.25) && _clip(p, :yaxis) == (-0.25, 2.25)
    @test _axget(p, :xaxis, :range) === nothing        # the axis still autoranges
    # Markers inside the field change nothing; data outside widens that side only.
    plot_scatter!(p, [1.0, 2.0], [1.0, 1.5]; mode = "markers")
    @test _clip(p, :xaxis) == (-0.25, 4.25)
    plot_scatter!(p, [5.5], [-1.0]; mode = "markers")
    lo, hi = _clip(p, :xaxis)
    @test lo == -0.25 && hi > 5.5
    ylo, yhi = _clip(p, :yaxis)
    @test ylo < -1.0 && yhi == 2.25
    # Error bars (an extent not computed) turn the clamp off on that axis.
    e = plot_heatmap(_HX, _HY, _HZ)
    plot_scatter!(e, [1.0], [1.0]; error_y = [0.5])
    @test _clip(e, :yaxis) === nothing && _clip(e, :xaxis) == (-0.25, 4.25)
    @test _clip(plot_scatter([1.0, 2.0], [1.0, 2.0]), :xaxis) === nothing
    # Log axis: data units; origin = :upper reverses y; images span their pixels.
    lg = plot_heatmap([1, 10, 100], [0, 1], zeros(3, 2); xscale = "log")
    @test all(_clip(lg, :xaxis) .≈ (10^-0.5, 10^2.5))
    up = plot_heatmap(_HX, _HY, _HZ; origin = :upper)
    @test _axget(up, :yaxis, :autorange) == "reversed" && _clip(up, :yaxis) == (-0.25, 2.25)
    img = plot_image(rand(UInt8, 4, 6, 3))
    @test _clip(img, :xaxis) == (-0.5, 5.5) && _clip(img, :yaxis) == (-0.5, 3.5)
    # Shared axes: the union over the group.
    sf = subplots(1, 2; sync = false, shared_yaxes = true)
    plot_heatmap!(sf, _HX, _HY, _HZ; row = 1, col = 1)
    plot_heatmap!(sf, _HX, 2 .* _HY, _HZ; row = 1, col = 2)
    @test _clip(sf, :yaxis) == _clip(sf, :yaxis2) == (-0.5, 4.5)
    # Quiver alone is padded on both sides; over a field it is tight on the field.
    q = plot_quiver([0.0, 1.0], [0.0, 1.0], [1.0, 1.0], [1.0, 0.0]; equalar = false)
    lo, hi = extrema(filter(!isnothing, q.data[1][:x]))
    clo, chi = _clip(q, :xaxis)
    @test clo < lo && chi > hi
    over = plot_heatmap(_HX, _HY, _HZ)
    plot_quiver!(over, [0.0, 1.0], [0.0, 1.0], [1.0, 1.0], [1.0, 0.0])
    @test _clip(over, :xaxis) == (-0.25, 4.25)

    # A user range wins; clearing it brings the edges back; user limits are kept.
    u = plot_heatmap(_HX, _HY, _HZ)
    xrange!(u, (1, 2))
    @test _axget(u, :xaxis, :range) == [1, 2] && _axget(u, :xaxis, :autorange) === false
    xrange!(u, nothing)
    @test _axget(u, :xaxis, :range) === nothing && _clip(u, :xaxis) == (-0.25, 4.25)
    own = Plot([heatmap(x = _HX, y = _HY, z = permutedims(_HZ))], Layout(xaxis = attr(autorangeoptions = attr(clipmin = 1))))
    _LY._finalize_figure!(own)
    @test Dict(_lf(_axget(own, :xaxis, :autorangeoptions))) == Dict(:clipmin => 1)
    @test _clip(own, :yaxis) == (-0.25, 2.25)
end

@testset "equal aspect: pinned ranges, fitted size, bar beside the box" begin
    g = plot_heatmap(_HX, _HY, _HZ; equalar = true)
    @test _axget(g, :yaxis, :scaleanchor) == "x"
    @test _axget(g, :xaxis, :range) == [-0.25, 4.25] && _axget(g, :yaxis, :range) == [-0.25, 2.25]
    # No size given: a wide field keeps the width and drops blank height.
    @test _lay(g)[:width] == 700 && _lay(g)[:height] < 500
    xd, yd = _dom(g, :xaxis), _dom(g, :yaxis)
    bar = _bar(g.data[1])
    @test bar[:x] > xd[2] && bar[:len] ≈ _span(yd) && bar[:y] ≈ (yd[1] + yd[2]) / 2
    # A tall field keeps the height and derives the width.
    ty = collect(0.0:0.5:10.0)
    tall = plot_heatmap(_HX, ty, [sin(a) + b for a in _HX, b in ty]; equalar = true)
    @test _lay(tall)[:height] == 500 && _lay(tall)[:width] < 700
    # An explicit size is never changed; a journal width is kept.
    s = plot_heatmap(_HX, _HY, _HZ)
    figsize!(s, 400, 300)
    plot_heatmap!(s, _HX, _HY, _HZ; equalar = true)
    @test (_lay(s)[:width], _lay(s)[:height]) == (400, 300)
    for st in (:ieee, :nature)
        j = with_style(() -> plot_heatmap(_HX, _HY, _HZ; equalar = true, colorbar_title = "f"), st)
        @test _lay(j)[:width] == journal_width(st; columns = 1, units = :px)
    end
    p = plot_quiver(0:0.5:3, 0:0.5:3, [cos(b) for a in 0:0.5:3, b in 0:0.5:3], [sin(a) for a in 0:0.5:3, b in 0:0.5:3])
    figsize!(p, :ieee; columns = 1)
    @test (_lay(p)[:width], _lay(p)[:height]) == (336, 252)
    # Dropping the constraint unpins the range; the clamp stays.
    relayout!(g; yaxis_scaleanchor = nothing)
    _LY._finalize_figure!(g)
    @test _axget(g, :xaxis, :range) === nothing && _clip(g, :xaxis) == (-0.25, 4.25)
    # A one-sided linked limit is resolved to a full range.
    f = plot_heatmap(collect(0:9), collect(0:4), rand(10, 5))
    xrange!(f, (2, nothing))
    plot_heatmap!(f, collect(0:9), collect(0:4), rand(10, 5); equalar = true)
    r = _axget(f, :xaxis, :range)
    @test r[1] == 2 && 9 < r[2] <= 9.5 + 1e-9

    # Grid cells are fitted inside their own grid cell, square-unit cells of a
    # row keep one size, and compress = false keeps the page.
    Z = [sin(0.4i) * cos(0.3j) for i in 1:12, j in 1:12]
    pair(; kw...) = (sf = subplots(1, 2; sync = false, kw...);
        foreach(c -> plot_heatmap!(sf, Z; row = 1, col = c, equalar = true, xlabel = "x", ylabel = "y"), 1:2); sf)
    sf = pair()
    @test _lay(sf)[:width] == 700 && _lay(sf)[:height] < 480
    @test _span(_dom(sf, :xaxis)) ≈ _span(_dom(sf, :xaxis2)) && _span(_dom(sf, :yaxis)) ≈ _span(_dom(sf, :yaxis2))
    @test _dom(sf, :xaxis)[2] < _dom(sf, :xaxis2)[1]
    @test get(_lay(pair(; compress = false)), :height, 500) == 500
    u = pair(); figsize!(u, 640, 480)
    @test (_lay(u)[:width], _lay(u)[:height]) == (640, 480)
    # A shared bottom bar keeps its length through later finalizes.
    shared_colorbar!(sf; side = :bottom, title = "u")
    len = _lf(_ax(sf, :coloraxis)[:colorbar])[:len]
    @test _settled(sf) && _lf(_ax(sf, :coloraxis)[:colorbar])[:len] == len

    # Insets follow the plot box plotly draws for an equal-aspect host: its
    # x domain narrowed (constrain = "domain", toward the right) to the
    # width the square units take at the y axis's pixel scale.
    h = subplots(1, 1; sync = false)
    figsize!(h, 700, 400)
    plot_heatmap!(h, [sin(0.4i) * cos(0.3j) for i in 1:9, j in 1:13]; equalar = true)
    inset!(h, (0.6, 0.6, 0.35, 0.35))
    plot_scatter!(h, 1:3, 1:3; inset = 1)
    hx, hy = _dom(h, :xaxis), _dom(h, :yaxis)
    @test _axget(h, :xaxis, :constrain) == "domain" && _axget(h, :xaxis, :constraintoward) == "right"
    pw = 700 - _margin(h, :l) - _margin(h, :r)
    ph = 400 - _margin(h, :t) - _margin(h, :b)
    px_per_unit = _span(hy) * ph / _span(_axget(h, :yaxis, :range))
    drawn = min(_span(hx), _span(_axget(h, :xaxis, :range)) * px_per_unit / pw)
    hx = [hx[2] - drawn, hx[2]]
    @test collect(_dom(h, h.insets[1].xkey)) ≈ [hx[1] + 0.6 * _span(hx), hx[1] + 0.95 * _span(hx)] atol = 1e-6
    @test collect(_dom(h, h.insets[1].ykey)) ≈ [hy[1] + 0.6 * _span(hy), hy[1] + 0.95 * _span(hy)] atol = 1e-6
end

@testset "colorbars: side by side, beside their cell, below on side = :bottom" begin
    one = plot_heatmap(_HX, _HY, _HZ)
    @test _bar(one.data[1]) === nothing || get(_bar(one.data[1]), :x, nothing) === nothing   # plotly's place
    two = plot_heatmap(_HX, _HY, _HZ)
    plot_contour!(two, _HX, _HY, 2 .* _HZ)
    a, b = _bar(two.data[1]), _bar(two.data[2])
    @test a[:x] > 1 && b[:x] > a[:x] && a[:xanchor] == "left"
    # A bar the user placed stays; colorbar! with a position releases ours.
    u = Plot([heatmap(x = _HX, y = _HY, z = permutedims(_HZ)),
        contour(x = _HX, y = _HY, z = permutedims(_HZ), colorbar = attr(x = 0.3))], Layout())
    _LY._finalize_figure!(u)
    @test _bar(u.data[2])[:x] == 0.3
    e = plot_heatmap(_HX, _HY, _HZ; equalar = true)
    colorbar!(e; title = "kept")
    @test _bar(e.data[1])[:x] > _dom(e, :xaxis)[2]
    colorbar!(e; x = 1.2)
    @test _bar(e.data[1])[:x] == 1.2

    # An inner cell gives up the width its bars need: they end before the next cell.
    sf = subplots(1, 2; sync = false)
    plot_heatmap!(sf, _HX, _HY, 1e4 .* _HZ; row = 1, col = 1)
    plot_contour!(sf, _HX, _HY, 2 .* _HZ; row = 1, col = 1)
    plot_scatter!(sf, _HX, sin.(_HX); row = 1, col = 2)
    plain = subplots(1, 2; sync = false)
    xd, gd = _dom(sf, :xaxis), _dom(plain, :xaxis)
    @test xd[1] == gd[1] && xd[2] < gd[2]
    a, b = _bar(sf.plot.data[1]), _bar(sf.plot.data[2])
    @test xd[2] < a[:x] < b[:x] < _dom(sf, :xaxis2)[1]
    @test a[:len] ≈ _span(_dom(sf, :yaxis))
    # The columns stay equal, and the cell below stays aligned.
    g = subplots(2, 3; sync = false)
    plot_heatmap!(g, _HX, _HY, 1e4 .* _HZ; row = 1, col = 1)
    plot_scatter!(g, _HX, sin.(_HX); row = 1, col = 2)
    @test _dom(g, :xaxis4) ≈ _dom(g, :xaxis) && _span(_dom(g, :xaxis2)) ≈ _span(_dom(g, :xaxis))
    # A user domain is kept; the bar follows it.
    relayout!(g; xaxis_domain = [0.0, 0.2], xaxis4_domain = [0.0, 0.2])
    _LY._finalize_figure!(g)
    @test _dom(g, :xaxis) == [0.0, 0.2] && 0.2 < _bar(g.plot.data[1])[:x] < 0.3
    # Without the bar (shared colour axis, showscale = false) the cell widens again.
    st = subplots(1, 2; sync = false)
    plot_heatmap!(st, _HX, _HY, 1e4 .* _HZ; row = 1, col = 1)
    plot_heatmap!(st, _HX, _HY, _HZ; row = 1, col = 2)
    @test _dom(st, :xaxis)[2] < gd[2]
    shared_colorbar!(st; cells = [(1, 1), (1, 2)])
    @test _dom(st, :xaxis)[2] ≈ gd[2]
    sw = subplots(1, 2; sync = false)
    plot_heatmap!(sw, _HX, _HY, 1e4 .* _HZ; row = 1, col = 1, showscale = false)
    @test _dom(sw, :xaxis)[2] ≈ gd[2]
    # A cell in the last column keeps its width; the margin holds the bars.
    last = subplots(1, 2; sync = false)
    plot_heatmap!(last, _HX, _HY, _HZ; row = 1, col = 2)
    @test _dom(last, :xaxis2)[2] == 1.0

    # side = :bottom: a horizontal bar below the x title; moving it back to
    # the right restores a vertical bar.
    h = plot_heatmap(_HX, _HY, _HZ)
    xlabel!(h, "x label")
    colorbar!(h; side = :bottom, title = "Amplitude")
    bar = _bar(h.data[1])
    # (plotly's own automargin makes room for a lone bar; no margin is written.)
    @test bar[:orientation] == "h" && bar[:yanchor] == "top" && bar[:y] < -0.1 && bar[:len] ≈ 1.0
    colorbar!(h; side = :right)
    @test _bar(h.data[1])[:orientation] == "v"
    # In an upper grid row the bottom bar stays out of the row below.
    rows = subplots(2, 2; sync = false, vertical_spacing = 0.2)
    for r in 1:2, c in 1:2
        plot_heatmap!(rows, _HX, _HY, _HZ; row = r, col = c)
        xlabel!(rows, "x label"; row = r, col = c)
    end
    colorbar!(rows; row = 1, col = 1, side = :bottom, title = "bottom")
    bar = _bar(rows.plot.data[1])
    @test bar[:y] < _dom(rows, :yaxis)[1] && bar[:y] - bar[:thickness] / 400 > _dom(rows, :yaxis3)[2]
    @test _dom(rows, :yaxis2) ≈ _dom(rows, :yaxis) && _span(_dom(rows, :yaxis3)) ≈ _span(_dom(rows, :yaxis))
    # A shared bottom bar of a row goes below the x titles.
    row = subplots(1, 3; sync = false)
    for c in 1:3
        plot_heatmap!(row, _HX, _HY, c .* _HZ; row = 1, col = c)
        xlabel!(row, "x title"; row = 1, col = c)
    end
    shared_colorbar!(row; side = :bottom, title = "shared")
    sb = _lf(_ax(row, :coloraxis)[:colorbar])
    @test sb[:orientation] == "h" && sb[:y] < -0.1 && sb[:len] ≈ 0.75
    # Shared scene colour axis between grid cells: the scenes give up equal room.
    xs = collect(range(-2, 2; length = 20))
    S = [exp(-(x^2 + y^2)) for y in xs, x in xs]
    sc = subplots(1, 3; sync = false, specs = [Spec(kind = "scene") Spec(kind = "scene") Spec()])
    for c in 1:2
        plot_surface!(sc, xs, xs, S .* c; row = 1, col = c, shared_coloraxis = true, crange = (-2, 2))
    end
    plot_scatter!(sc, xs, S[10, :]; row = 1, col = 3)
    d1, d2 = _ax(sc, :scene)[:domain], _ax(sc, :scene2)[:domain]
    w(d) = _span(_lf(d)[:x])
    @test w(d1) ≈ w(d2) atol = 1e-9
    @test _lf(d2)[:x][2] < _lf(_ax(sc, :coloraxis)[:colorbar])[:x] < _dom(sc, :xaxis)[1]
end

@testset "room for titles, labels and decorations" begin
    # A math colorbar title beside or above the bar gets margin.
    f = plot_heatmap(_HX, _HY, _HZ)
    colorbar!(f; title = raw"$|E|^2$", title_side = :right)
    @test _margin(f, :r) > 50 && any(n -> endswith(n, ":right"), _names(f))
    t = with_style(() -> plot_heatmap(_HX, _HY, _HZ; colorbar_title = raw"$|E|$ (V/m)"), :ieee)
    @test _margin(t, :t) > with_style(() -> _margin(plot_heatmap(_HX, _HY, _HZ; colorbar_title = "plain"), :t), :ieee)
    # The math title of a removed field goes with it.
    r = plot_heatmap(1:15, 1:12, rand(15, 12); colorbar_title = "\$\\phi\$ (V)")
    @test count(n -> occursin("colorbar_title", n), _names(r)) == 1
    deletetraces!(r, 1)
    plot_scatter!(r, 1:15, sin.(1:15); legend = "line")
    @test count(n -> occursin("colorbar_title", n), _names(r)) == 0

    # An axis title longer than its room is wrapped, re-joined when the figure
    # grows; the user's breaks and math titles are kept as written.
    long = "Normalised transmitted power through the split infrared channel"
    sf = subplots(1, 2; sync = false)
    plot_scatter!(sf, 1:10, collect(1.0:10.0); row = 1, col = 1)
    plot_scatter!(sf, 1:10, collect(1.0:10.0); row = 1, col = 2)
    ylabel!(sf, long; row = 1, col = 1)
    figsize!(sf, 336, 200)
    text = _title_text(_ax(sf, :yaxis))
    @test count("<br>", text) >= 2 && replace(text, "<br>" => " ") == long && !occursin('​', text)
    figsize!(sf, 1400, 900)
    @test _title_text(_ax(sf, :yaxis)) == long
    figsize!(sf, 336, 200)
    ylabel!(sf, "first<br>" * long; row = 1, col = 1)
    @test startswith(_title_text(_ax(sf, :yaxis)), "first<br>")
    ylabel!(sf, "\$\\alpha\$ a math title that is much too long for this small figure to show"; row = 1, col = 1)
    @test !occursin("<br>", _title_text(_ax(sf, :yaxis)))
    # x titles of a row wrap within their own cells; short ones stay on one line.
    xx = collect(range(0, 1; length = 50))
    row = with_style(:aps) do
        s = subplots(1, 3; sync = false, shared_yaxes = true)
        for c in 1:3
            plot_scatter!(s, xx, sin.(c .* xx); row = 1, col = c, xlabel = "normalised position xi (a.u.)")
        end
        s
    end
    for k in (:xaxis, :xaxis2, :xaxis3)
        @test occursin("<br>", _title_text(_ax(row, k)))
    end
    @test _title_text(_ax(plot_scatter(xx, xx; xlabel = "x (m)"), :xaxis)) == "x (m)"
    # Joined again, a title gives up only the standoff its wrap wrote: the
    # user's own standoff of 10 px (the wrap's value) was removed with it.
    words = join(fill("word", 30), " ")
    standoff(f) = get(_lf(_ax(f, :xaxis)[:title]), :standoff, nothing)
    own = plot_scatter(1:10, collect(1.0:10.0))
    relayout!(own; xaxis_title = attr(text = words, standoff = 10))
    figsize!(own, 300, 300)
    @test occursin("<br>", _title_text(_ax(own, :xaxis))) && standoff(own) == 10
    figsize!(own, 4000, 300)
    @test _title_text(_ax(own, :xaxis)) == words && standoff(own) == 10
    wrap = plot_scatter(1:10, collect(1.0:10.0); xlabel = words)
    figsize!(wrap, 300, 300)
    @test occursin("<br>", _title_text(_ax(wrap, :xaxis))) && standoff(wrap) == 10
    figsize!(wrap, 4000, 300)
    @test _title_text(_ax(wrap, :xaxis)) == words && standoff(wrap) === nothing
    @test _settled(own) && _settled(wrap)
    # The title gap of a sized style (D24) took any standoff of 10 px on a
    # wrapped title for the wrap's and replaced it: the user's 10 set before
    # the wrap, once the figure took :ieee, and a 10 the user set on a
    # wrapped :ieee title. Only the wrap's own 10 gives way to the gap.
    for (label, make) in (
            ("before the wrap", () -> (f = plot_scatter(1:10, collect(1.0:10.0));
                relayout!(f; xaxis_title = attr(text = words, standoff = 10)); figsize!(f, 300, 300);
                with_style(() -> ylabel!(f, "y"), :ieee); f)),
            ("on a wrapped :ieee title", () -> (f = with_style(() -> plot_scatter(1:10, collect(1.0:10.0); xlabel = words), :ieee);
                relayout!(f; xaxis_title_standoff = 10); f)))
        f = make()
        @test occursin("<br>", _title_text(_ax(f, :xaxis)))
        @test standoff(f) == 10
        # The finalize after the raw standoff drops the gap record of the
        # title, whose standoff is the user's now (and says it wrote).
        _LY._finalize_figure!(f)
        @test _settled(f) && standoff(f) == 10
    end
    ours = plot_scatter(1:10, collect(1.0:10.0); xlabel = words)
    figsize!(ours, 300, 300)
    @test standoff(ours) == 10
    with_style(() -> ylabel!(ours, "y"), :ieee)
    @test standoff(ours) != 10 && _settled(ours)

    # A y title in the gap between cells takes room from both columns alike;
    # figsize! re-solves that room for the new size.
    build() = with_style(:ieee) do
        s = subplots(1, 2; sync = false)
        plot_scatter!(s, 1:10, rand(10); row = 1, col = 1, xlabel = "x", ylabel = "left y")
        plot_scatter!(s, 1:10, 1000 .* rand(10); row = 1, col = 2, xlabel = "x", ylabel = "Amplitude (a.u.)")
        s
    end
    yg = build()
    d1, d2 = _dom(yg, :xaxis), _dom(yg, :xaxis2)
    @test d2[1] > 0.55 + 0.02 && _span(d1) ≈ _span(d2)
    figsize!(yg, :ieee; columns = 2, aspect = 0.38)
    @test _dom(yg, :xaxis2)[1] ≈ 0.55 atol = 1e-9
    figsize!(yg, :ieee; columns = 1, aspect = 0.75)
    @test _dom(yg, :xaxis2) ≈ d2 atol = 1e-6
    # A domain the user set survives a resize.
    ud = build()
    relayout!(ud.plot; xaxis2_domain = [0.8, 1.0])
    figsize!(ud, :ieee; columns = 2, aspect = 0.38)
    @test _dom(ud, :xaxis2) ≈ [0.8, 1.0]

    # Margins the layout raised are given back when the reason goes; a user
    # margin is never lowered.
    lg = subplots(1, 2; sync = false)
    plot_scatter!(lg, 1:5, [1.0, 3, 2, 5, 4]; row = 1, col = 1, legend = "data")
    plot_scatter!(lg, 1:5, [2.0, 1, 4, 3, 5]; row = 1, col = 2, legend = "model")
    m0 = _margin(lg, :r)
    set_legend!(lg; position = :outside_right)
    @test _margin(lg, :r) > something(m0, 0)
    set_legend!(lg; position = :topleft)
    @test _margin(lg, :r) == m0
    um = subplots(1, 1; sync = false)
    plot_heatmap!(um, [1.0 2 3; 4 5 6])
    relayout!(um.plot; margin_r = 120)
    colorbar!(um; side = :bottom)
    @test _margin(um, :r) == 120

    # Decorations plotly does not push margins for get theirs.
    with_style(:ieee) do
        th = collect(0:10:350)
        pol = plot_scatterpolar(th, 1 .+ 0.3 .* cos.(deg2rad.(3 .* th)))
        m = _margin(pol, :t)
        title!(pol, "A polar pattern with a long title")
        @test _margin(pol, :t) > m && _margin(pol, :l) == _margin(pol, :r)
        title!(pol, "T")
        @test _margin(pol, :t) > m                       # margins only grow
        tern = plot_ternary([0.2, 0.3], [0.3, 0.3], [0.5, 0.4])
        @test _margin(tern, :b) > 20 && _margin(tern, :t) > 20 && _margin(tern, :r) > 20
        pc = plot_parcoords(["mass (kg)" => [1.2, 3.4, 2.2], "speed" => [10.0, 30.0, 20.0]])
        @test _margin(pc, :t) > 20 && _margin(pc, :b) > 10 && _margin(pc, :l) > 10
        ind = plot_indicator(72; reference = 65, gauge_range = (0, 100), number_suffix = "%", title = "Availability")
        @test _margin(ind, :l) == _margin(ind, :r) > 12
        # A y offset label gets room above its axis; without one the style's margin stays.
        off = plot_scatter(collect(1.0:10), collect(1.0:10) .* 3e7; xlabel = "x", ylabel = "y")
        yticks!(off; offset = :auto)
        @test _margin(off, :t) > 4
        @test _margin(plot_scatter(collect(1.0:10), collect(1.0:10); xlabel = "x", ylabel = "y"), :t) == 4
        # A math x title clipped by the style's tight margin gets room; a plain one does not.
        @test _margin(plot_scatter(1:10, 1:10; xlabel = "frequency f (Hz)"), :b) == 4
        @test _margin(plot_scatter(1:10, 1:10; xlabel = "frequency \$f\$ (Hz)"), :b) > 4
    end
    # The "×10^k" label of a secondary y axis gets room above it too, and a
    # label wider than its axis's tick labels gets room beside them: under
    # the style's 4 px margins the first was drawn above the page, the
    # second past its left edge.
    big = 1e7 .* (1 .+ collect(1:10) ./ 10)
    twin = with_style(:ieee) do
        s = subplots(1, 1; sync = false, specs = fill(Spec(secondary_y = true), 1, 1))
        plot_scatter!(s, 1:10, collect(1.0:10.0))
        plot_scatter!(s, 1:10, big; secondary_y = true)
        yticks!(s; offset = 7, secondary_y = true)
        s
    end
    single = with_style(:ieee) do
        s = subplots(1, 1; sync = false)
        plot_scatter!(s, 1:10, big)
        yticks!(s; offset = 7)
        s
    end
    for f in (twin, single)
        W, H = _lay(f)[:width], _lay(f)[:height]
        boxes = _svg_boxes(f, Dict("label" => "g.annotation"))["label"]
        @test length(boxes) == 1 && all(b -> b[1] >= 0 && b[2] >= 0 && b[3] <= W && b[4] <= H, boxes)
        @test _settled(f)
    end

    # The left and right margins a parcoords trace needs are capped by the
    # figure width: in a wide, short figure the first dimension title,
    # centred on the first axis, was cut at the page edge (margin.l capped
    # at 0.45 of the 200 px height).
    dims = [attr(label = "Normalised absorption coefficient (1/m)", values = [1.0, 2.0, 3.0]),
        attr(label = "b", values = [3.0, 2.0, 1.0])]
    wide = Plot([PlotlyBase.GenericTrace("parcoords"; dimensions = dims)],
        Layout(width = 800, height = 200, margin = attr(l = 4, r = 4, t = 4, b = 4)))
    _LY._finalize_figure!(wide)
    titles = _svg_boxes(wide, Dict("title" => "text.axis-title"))["title"]
    @test length(titles) == 2 && all(b -> b[1] >= 0 && b[3] <= 800, titles)
    @test _margin(wide, :l) > 0.45 * 200 && _settled(wide)

    # Decorations taller than a small figure still leave a usable plot height.
    big = with_style(:nature) do
        p = plot_scatter(1:5, [1.0, 2, 3, 2, 1]; legend = "a", ylabel = repeat("long left title ", 3),
            xlabel = repeat("a wrapped long x title ", 8))
        plot_scatter!(p, 1:5, [2.0, 1, 2, 3, 2]; legend = "b")
        set_legend!(p; position = :outside_bottom)
        p
    end
    H = _lay(big)[:height]
    @test H - _margin(big, :t) - _margin(big, :b) >= min(64, H / 2) - 1

    # tight_layout!: the last x tick label at the right end keeps its room.
    at_end = plot_scatter(collect(range(0, 10; length = 11)), collect(1.0:11.0); xrange = (0, 10))
    tight_layout!(at_end)
    @test _margin(at_end, :r) > 4
    inside = plot_heatmap(collect(0.0:0.5:10.0), collect(0.0:0.5:4.0), rand(21, 9))
    tight_layout!(inside)
    @test _margin(inside, :r) == 4

    # Panel labels sit on the top of their cell, inside the top margin.
    pl = subplots(2, 1; sync = false)
    plot_scatter!(pl, [0.5, 1.5], [0.25, 0.75]; row = 1, col = 1)
    plot_scatter!(pl, [0.5, 1.5], [0.25, 0.75]; row = 2, col = 1)
    panel_labels!(pl)
    label = _annotation(pl, "plotlysupply:panel_label:1:1")
    @test label[:yref] == "paper" && label[:yanchor] == "bottom" && isapprox(label[:y], _dom(pl, :yaxis)[2]; atol = 1e-6)
end

@testset "error contract: invalid input is an ArgumentError raised before any change" begin
    e = _err(() -> plot_area([1.0, 2, 3, 4, 5], [1.0, 2, Inf, 2, 1]))
    @test e isa ArgumentError && startswith(e.msg, "plot_area:") && occursin("Inf", e.msg)
    f = plot_scatter(1:3, [1.0, 2, 3])
    before = _json(f)
    @test_throws ArgumentError plot_area!(f, [1.0, 2, 3], [1.0, Inf, 1])
    @test _json(f) == before
    # A mutation whose layout pass fails leaves the figure as it was.
    p = Plot([scatter(x = [1.0, 2.0], y = [1.0, 2.0])], Layout(xaxis = attr(domain = ["a", "b"])))
    before = _json(p)
    @test _err(() -> plot_scatter!(p, [1.0, 2.0], [3.0, 4.0])) !== nothing
    @test _json(p) == before
end

# ---------------------------------------------------------------------------
# Partial layout merges keep the user's styling
# ---------------------------------------------------------------------------

@testset "partial layout merges keep sibling settings" begin
    # Cartesian: a new title text keeps the title font, tick font and grid.
    seed!(fig, key) = (a = _ax(fig, key); a[:title] = attr(text = "old", font = attr(color = "red", size = 18));
        a[:tickfont] = attr(color = "blue"); a[:showgrid] = false; a)
    function check(fig, key, text)
        a = _ax(fig, key)
        t = _lf(a[:title])
        @test t[:text] == text && _lf(t[:font])[:color] == "red" && _lf(t[:font])[:size] == 18
        @test _lf(a[:tickfont])[:color] == "blue" && a[:showgrid] === false
    end
    raw = plot_scatter([0.0], [0.0])
    seed!(raw, :xaxis); seed!(raw, :yaxis)
    @test plot_scatter!(raw, [1.0], [2.0]; xlabel = "raw-x", ylabel = "raw-y") === nothing
    check(raw, :xaxis, "raw-x"); check(raw, :yaxis, "raw-y")
    sf = subplots(1, 1; sync = false, per_subplot_legends = false)
    domain = collect(seed!(sf, :xaxis)[:domain])
    plot_scatter!(sf, [1.0], [2.0]; xlabel = "subplot-x", row = 1, col = 1)
    check(sf, :xaxis, "subplot-x")
    xlabel!(sf, "direct-x"; row = 1, col = 1)
    check(sf, :xaxis, "direct-x")
    @test collect(_ax(sf, :xaxis)[:domain]) == domain
    hm = plot_heatmap([0.0, 1.0], [0.0, 1.0], [1.0 2.0; 3.0 4.0])
    seed!(hm, :xaxis)
    plot_heatmap!(hm, [0.0, 1.0], [0.0, 1.0], [1.0 2.0; 3.0 4.0]; xlabel = "heat-x")
    check(hm, :xaxis, "heat-x")

    # Polar: ranges and grid keep the axes' fonts, titles, rotation and lines.
    for target in (plot_scatterpolar([0.0], [1.0]),
                   subplots(1, 1; sync = false, per_subplot_legends = false, specs = fill(Spec(kind = "polar"), 1, 1)))
        polar = _lf(get!(_lay(target), :polar, attr()))
        polar[:radialaxis] = attr(range = [0, 9], tickfont = attr(color = "red"), title = attr(text = "radius"), linecolor = "purple")
        polar[:angularaxis] = attr(tickfont = attr(color = "blue"), rotation = 25)
        kw = target isa SubplotFigure ? (row = 1, col = 1) : NamedTuple()
        plot_scatterpolar!(target, [10.0], [2.0]; rrange = [0, 5], trange = [10, 200], grid = false, kw...)
        polar = _ax(target, :polar)
        radial, angular = _lf(polar[:radialaxis]), _lf(polar[:angularaxis])
        @test radial[:range] == [0, 5] && radial[:showgrid] === false && radial[:linecolor] == "purple"
        @test _lf(radial[:tickfont])[:color] == "red" && _title_text(radial) == "radius"
        @test angular[:rotation] == 25 && _lf(angular[:tickfont])[:color] == "blue" && polar[:sector] == [10, 200]
    end

    # Scene: an axis title keeps its font; perspective applies. A per-cell
    # `fontsize` is figure-level: ignored with a warning (`subplots`).
    s3 = subplots(1, 1; sync = false, per_subplot_legends = false, specs = fill(Spec(kind = "scene"), 1, 1))
    _lf(_lay(s3)[:scene])[:xaxis] = attr(title = attr(text = "old-x", font = attr(color = "red")), showgrid = true)
    font_before = deepcopy(_lf(get(_lay(s3), :font, Dict{Symbol, Any}())))
    @test_logs (:warn, r"ignores figure-level keyword\(s\) \[:fontsize\]") plot_surface!(s3, [1.0 2.0; 3.0 4.0]; xlabel = "surface-x", fontsize = 21)
    sx = _lf(_lf(_ax(s3, :scene)[:xaxis]))
    @test _title_text(sx) == "surface-x" && _lf(_lf(sx[:title])[:font])[:color] == "red" && sx[:showgrid] == true
    @test _lf(get(_lay(s3), :font, Dict{Symbol, Any}())) == font_before
    plot_scatter3d!(s3, [0.0, 1.0], [0.0, 1.0], [0.0, 1.0]; perspective = false)
    @test _lf(_lf(_ax(s3, :scene)[:camera])[:projection])[:type] == "orthographic"
    # Ternary axis titles keep their font.
    tn = subplots(1, 1; sync = false, per_subplot_legends = false, specs = fill(Spec(kind = "ternary"), 1, 1))
    _lf(_lay(tn)[:ternary])[:aaxis] = attr(title = attr(text = "old", font = attr(color = "green")))
    plot_ternary!(tn, [0.2, 0.3], [0.3, 0.3], [0.5, 0.4]; alabel = "A")
    aa = _lf(_ax(tn, :ternary)[:aaxis])
    @test _title_text(aa) == "A" && _lf(_lf(aa[:title])[:font])[:color] == "green"
    # Geo: scope and projection update; projection siblings are kept.
    geo = subplots(1, 1; sync = false, per_subplot_legends = false, specs = fill(Spec(kind = "geo"), 1, 1))
    _lf(_lay(geo)[:geo])[:projection] = attr(type = "equirectangular", rotation = attr(lon = 10.0))
    plot_scattergeo!(geo, [0.0], [1.0]; scope = "world", projection = "mercator")
    proj = _lf(_ax(geo, :geo)[:projection])
    @test proj[:type] == "mercator" && _lf(proj[:rotation])[:lon] == 10.0 && _ax(geo, :geo)[:scope] == "world"

    # Maps: a centre update keeps the other coordinate and the bounds; an
    # invalid value is an ArgumentError that changes nothing.
    for kind in (:map, :mapbox), in_grid in (false, true)
        target = in_grid ?
            subplots(1, 1; sync = false, per_subplot_legends = false, specs = fill(Spec(kind = String(kind)), 1, 1)) :
            (kind === :map ? plot_scattermap([0.0], [0.0]; style = "white-bg") : plot_scattermapbox([0.0], [0.0]; style = "white-bg"))
        root = _lf(_lay(target)[kind])
        root[:center] = attr(lon = 1.0, lat = 2.0)
        kind === :map && (root[:bounds] = attr(west = -4.0, east = 4.0, south = -3.0, north = 3.0))
        kw = in_grid ? (row = 1, col = 1) : NamedTuple()
        add! = kind === :map ? plot_scattermap! : plot_scattermapbox!
        upd! = kind === :map ? update_maps! : update_mapboxes!
        add!(target, [1.0], [2.0]; center_lat = 3.0, kw...)
        c = _lf(_ax(target, kind)[:center])
        @test (c[:lon], c[:lat]) == (1.0, 3.0)
        snapshot, n = _json(target), length(_lplot(target).data)
        @test_throws ArgumentError add!(target, [1.0], [2.0]; center_lat = NaN, kw...)
        @test_throws ArgumentError upd!(target; center_lat = NaN, kw...)
        @test_throws ArgumentError upd!(target; bearing = Inf, kw...)
        @test_throws ArgumentError upd!(target; pitch = NaN, kw...)
        @test _json(target) == snapshot && length(_lplot(target).data) == n
        if kind === :map
            upd!(target; center_lat = 4.0, bounds_east = 5.0, kw...)
            b = _lf(_ax(target, :map)[:bounds])
            @test (b[:west], b[:east]) == (-4.0, 5.0) && _lf(_ax(target, :map)[:center])[:lat] == 4.0
        else
            upd!(target; center_lat = 4.0, kw...)
            @test _lf(_ax(target, :mapbox)[:center])[:lon] == 1.0
        end
    end
    mb = plot_scattermapbox([0.0], [0.0]; style = "white-bg")
    snapshot = _json(mb)
    @test_throws ArgumentError plot_scattermapbox!(mb, [1.0], [2.0]; style = "")
    @test _json(mb) == snapshot
end

@testset "settling: equal-aspect fields, bars, polar margins and wrapped titles" begin
    settles(f, n = 3) = all(_ -> _settled(f), 1:n)
    # An equal-aspect field with a colorbar fits once.
    Z = [sin(i / 4) + j / 10 for i in 1:30, j in 1:10]
    for sty in (:default, :ieee)
        @test settles(with_style(() -> plot_heatmap(1:30, 1:10, Z; equalar = true), sty))
        @test settles(with_style(() -> plot_pcolormesh(collect(0.0:30), collect(0.0:10), Z; equalar = true), sty))
    end
    @test settles(plot_quiver([0.0, 1.0, 2.0], [0.0, 0.0, 0.0], [1.0, 0.0, -4.0], [0.0, 2.0, 0.0]; colorby = :magnitude))
    # A bar added after an equal-aspect field is recorded by that call.
    f = plot_heatmap([mod(7i + 3j, 5) / 5 for i in 1:6, j in 1:3]; equalar = true)
    plot_bar!(f, [1.0, 2.0], [1.0, 2])
    @test _settled(f)
    # A plain heatmap above an equal-aspect one keeps its right margin.
    field(nx, ny) = (xx = collect(range(0, 2; length = nx)); yy = collect(range(0, 1; length = ny));
        (xx, yy, [sin(3a) * cos(2b) for a in xx, b in yy]))
    for sty in (:default, :ieee, :aps)
        sf = with_style(sty) do
            sf = subplots(2, 1; sync = false)
            plot_heatmap!(sf, field(8, 10)...; row = 1, col = 1)
            plot_heatmap!(sf, field(8, 5)...; row = 2, col = 1, equalar = true)
            sf
        end
        r = _margin(sf, :r)
        @test settles(sf, 4) && _margin(sf, :r) == r
    end
    # Titles wrapped against each other settle in one call.
    long = "Displacement of the free end of the beam (mm)"
    for sty in (:aps, :ieee)
        sf = with_style(sty) do
            sf = subplots(2, 2; sync = false)
            xlabel!(sf, long; row = 1, col = 2)
            ylabel!(sf, long; row = 1, col = 1)
            sf
        end
        @test settles(sf, 2)
    end
    # Cells sharing a fitted field's x axis are drawn over its x domain.
    for sty in (:nature, :ieee)
        sf = with_style(sty) do
            sf = subplots(3, 1; sync = false, shared_xaxes = true)
            plot_scatter!(sf, 1:9, sin.(1:9); row = 1, col = 1, ylabel = "top")
            plot_heatmap!(sf, field(41, 11)...; row = 2, col = 1, equalar = true, colorbar_title = "\$E\$")
            plot_scatter!(sf, 1:9, cos.(1:9); row = 3, col = 1, xlabel = "x")
            sf
        end
        @test _settled(sf)
        @test _dom(sf, :xaxis) ≈ _dom(sf, :xaxis2) ≈ _dom(sf, :xaxis3)
    end
    words = split("applied magnetic field strength in the sample plane measured with the reference probe at room temperature (kA/m)")
    img = with_style(() -> plot_image([mod(i + 2j + 3c, 9) / 9 for i in 1:8, j in 1:8, c in 1:3];
        xlabel = join(words[1:11], " "), ylabel = join(words[1:7], " ")), :aip)
    @test settles(img)
end

@testset "room: bars beside short cells, domains of the user's, long titles" begin
    # A bar beside a short bottom cell is at most as long as that cell.
    xx = collect(range(0, 4; length = 20)); yy = collect(range(0, 1; length = 10))
    Z = [sin(3a) * cos(2b) for a in xx, b in yy]
    sf = subplots(4, 1; sync = false)
    for r in 1:3
        plot_scatter!(sf, 1:12, sin.(1:12); row = r, col = 1, xlabel = "first line<br>second line")
    end
    plot_heatmap!(sf, xx, yy, Z; row = 4, col = 1, colorbar_title = "normalised power density")
    @test _settled(sf)
    @test _bar(_lplot(sf).data[end])[:len] <= _span(_dom(sf, :yaxis4)) + 1e-9
    # A domain set with relayout! survives later cell decorations.
    for (key, d) in ((:yaxis2, [0.2, 0.8]), (:xaxis2, [0.6, 0.9]))
        g = subplots(1, 2; sync = false)
        foreach(c -> plot_heatmap!(g, Z; row = 1, col = c, colorbar_title = "\$u\$"), 1:2)
        relayout!(g; Dict(Symbol(key, :_domain) => d)...)
        xlabel!(g, "x"; row = 1, col = 1)
        title!(g, "T"; row = 1, col = 2)
        panel_labels!(g)
        @test all(isapprox.(_dom(g, key), d; atol = 1e-9)) && _settled(g)
    end
    # Also on an equal-aspect cell, through a bottom bar of that cell.
    g = subplots(2, 2; sync = false)
    foreach(rc -> plot_scatter!(g, 1:5, 1:5; row = rc[1], col = rc[2]), ((1, 1), (1, 2), (2, 1)))
    plot_heatmap!(g, xx, yy, Z; row = 2, col = 2, equalar = true)
    relayout!(g; yaxis4_domain = [0.05, 0.3])
    xlabel!(g, "x"; row = 1, col = 1)
    colorbar!(g; row = 2, col = 2, side = :bottom)
    @test all(isapprox.(_dom(g, :yaxis4), [0.05, 0.3]; atol = 1e-9)) && _settled(g)
    # Domains of ours come back when their decoration goes.
    g = subplots(1, 2; sync = false)
    foreach(c -> plot_scatter!(g, 1:5, 1:5; row = 1, col = c), 1:2)
    before = _dom(g, :yaxis2)
    title!(g, "T"; row = 1, col = 2)
    title!(g, ""; row = 1, col = 2)
    @test all(isapprox.(_dom(g, :yaxis2), before; atol = 1e-6))
    # A long y title above an :outside_bottom legend wraps to a few lines.
    k = collect(0:60)
    res = [max.(10.0 .^ (-r .* k ./ 10), 1e-14) for r in (0.8, 1.3, 2.0, 2.9, 4.1)]
    f = with_style(:ieee) do
        plot_scatter(k, res; yscale = "log", legend = ["Jacobi", "Gauss-Seidel", "SOR", "CG", "PCG (ILU)"],
            xlabel = "Iteration", ylabel = "Relative residual norm ratio r_k/r_0 (l2)")
    end
    @test _settled(f)
    @test 1 <= count("<br>", _title_text(_ax(f, :yaxis))) <= 2
    # Long math axis titles wrap into rows like plain ones.
    xs = collect(range(0, 1; length = 50))
    m = with_style(:aps) do
        sf = subplots(1, 3; sync = false, shared_yaxes = true)
        for c in 1:3
            plot_scatter!(sf, xs, sin.(c .* xs); row = 1, col = c)
            xlabel!(sf, "normalised position \$\\xi\$"; row = 1, col = c)
        end
        sf
    end
    @test _settled(m)
    @test all(key -> occursin("\\begin{array}", _title_text(_ax(m, key))), (:xaxis2, :xaxis3))
end

@testset "tight_layout! keeps a title placed by the package pinned" begin
    for make in (() -> plot_scatter(1:10, (1:10) .^ 2; xlabel = "x", ylabel = "y", title = "Tight"),
            () -> (f = plot_scatter(1:10, (1:10) .^ 2; xlabel = "x", ylabel = "y"); title!(f, "Tight"); f)), pad in (0, 30)
        f = make()
        tight_layout!(f; pad = pad)
        @test _lf(_lf(_lay(f)[:title])[:pad])[:t] == 10 && _margin(f, :t) == pad
        @test _settled(f)
    end
    # A title set with relayout! takes `pad` as its own.
    f = plot_scatter(1:10, (1:10) .^ 2)
    relayout!(f; title = "Tight")
    tight_layout!(f; pad = 30)
    @test _lf(_lf(_lay(f)[:title])[:pad])[:t] == 30
end

end
