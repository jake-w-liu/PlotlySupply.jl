import SHA

const _PLOTLYJS_SOURCE_SHA256 =
	"4b29097454a18212a93c807946f475714bbc18c54cada8ae062589156330013f"
const _PLOTLYJS_LICENSE_SHA256 =
	"8c45d9eaf50c2f72dd9c7ab9ef440788ba58a3538484b5c51c1f17d5128752e7"

# Typesets one `$...$` label with MathJax 4 (math_typeset below). plotly.js
# converts the TeX without telling MathJax anything about the label, so the
# math was sized for a 16 px page font, `\text{...}` never had the label's
# font, and tables and frames lost the lines that MathJax draws through a
# style sheet plotly.js does not insert. Here, for the label being drawn:
# - MathJax gets the metrics of the label's own font (em, x-height, family), so
#   math has the x-height of the text around it.
# - Text runs are drawn in the label's font, weight and style when
#   `set_default_mathtext!(; inherit_text_font)` says so, or, without a
#   setting, when the figure's style names a font family (every journal
#   preset). Otherwise they are drawn in the math font.
# - The rules of MathJax's style sheet for tables and errors are written on
#   the elements they select, so they survive export.
# - The svg gets its size in px. MathJax gives it in `ex`, which would be read
#   again with whatever font surrounds the svg in the figure.
# - The svg spans at least the line box of the label's font, with its baseline
#   at y = 0 of the viewBox. An unpainted rectangle carries that box, because
#   browsers measure an svg inside an svg by its painted content. plotly.js
#   then lays out a math label exactly like a plain label of the same font.
# - Overlines, long arrows and tall delimiters are stretched with straight bars,
#   which MathJax draws half as long again as needed inside an svg that hides
#   the rest. Browsers measure the hidden part too, so a legend was half as wide
#   again as its `\overline{...}`. The bars are drawn at their visible size.
# - The rectangle also says by how many px the math rises above and drops below
#   the line box (`data-rise`, `data-drop`), for `math_ticks`.
# MathJax measures text runs once per family and text, for the x-height of the
# label it met first; the cache is cleared for each label.
# plotly.js strips every `$` from the label, so a `$$...$$` one says by `display`
# that it is display math.
# `function (doc, div, tex, display, config)` returns the function that MathJax
# repeats until every font file the label needs has loaded.
const _TYPESET_MATH_JS = raw"""function (doc, div, tex, display, config) {
  var SVG_NS = "http://www.w3.org/2000/svg";
  var output = doc.outputJax, css = window.getComputedStyle(config.label);
  var layout = config.gd.layout, meta = layout && layout.meta, own = meta && meta.plotlysupply;
  var family = own && own.style && own.style.font_family;
  var inherit = window.__plotlysupplyInheritTextFont;
  if (typeof inherit !== "boolean") inherit = typeof family === "string" && family.trim() !== "";
  var bold = parseInt(css.fontWeight, 10) >= 600, italic = css.fontStyle !== "normal";
  div.style.fontFamily = css.fontFamily;
  div.style.fontWeight = css.fontWeight;
  div.style.fontStyle = css.fontStyle;
  var probe = document.createElementNS(SVG_NS, "svg");
  var line = probe.appendChild(document.createElementNS(SVG_NS, "text"));
  line.textContent = "x";
  div.appendChild(probe);
  var box = line.getBBox();
  div.removeChild(probe);
  var metrics = output.getMetricsFor(div, false);
  // The visible part of the bars in `piece`, an svg with one stretched glyph.
  function visibleBars(piece) {
    // From the attribute: `viewBox.baseVal` holds single precision numbers.
    var glyph = piece.firstChild, view = (piece.getAttribute("viewBox") || "").split(" ").map(Number);
    var place = ["x", "y", "width", "height"].map(function (name) { return +piece.getAttribute(name); });
    var scale = /^scale\(([^,]+),([^)]+)\)$/.exec(glyph.getAttribute("transform") || "");
    if (!scale || view[2] !== place[2] || view[3] !== place[3]) return null;
    var bar = probe.appendChild(document.createElementNS(SVG_NS, "path")), outline = "";
    div.appendChild(probe);
    glyph.getAttribute("d").split("M").slice(1).forEach(function (contour) {
      bar.setAttribute("d", "M" + contour);
      var box = bar.getBBox();
      var left = Math.max(box.x * scale[1], view[0]), right = Math.min((box.x + box.width) * scale[1], view[0] + view[2]);
      var top = Math.max(box.y * scale[2], view[1]), bottom = Math.min((box.y + box.height) * scale[2], view[1] + view[3]);
      if (right > left && bottom > top) outline += "M" + left + " " + top + "H" + right + "V" + bottom + "H" + left + "Z";
    });
    div.removeChild(probe);
    probe.removeChild(bar);
    bar.setAttribute("d", outline);
    bar.setAttribute("data-c", glyph.getAttribute("data-c"));
    bar.setAttribute("transform", "translate(" + (place[0] - view[0]) + "," + (place[1] - view[1]) + ")");
    return bar;
  }
  return function () {
    output.unknownCache.clear();
    output.factory.getNodeClass("mtext").INHERITFONTS = {
      "normal": ["", italic, bold], "bold": ["", italic, true],
      "italic": ["", true, bold], "bold-italic": ["", true, true]
    };
    var node = doc.convert(tex, {
      display: display, em: metrics.em, ex: metrics.ex, containerWidth: metrics.containerWidth,
      scale: metrics.scale, family: inherit ? metrics.family : ""
    });
    ["mtable", "merror"].forEach(function (kind) {
      var styles = output.factory.getNodeClass(kind).styles;
      Object.keys(styles).forEach(function (selector) {
        node.querySelectorAll(selector).forEach(function (element) {
          Object.keys(styles[selector]).forEach(function (name) {
            element.setAttribute(name, styles[selector][name]);
          });
        });
      });
    });
    node.querySelectorAll("svg svg").forEach(function (piece) {
      var bars = piece.childNodes.length === 1 && piece.firstChild.nodeName === "path" && visibleBars(piece);
      if (bars) piece.parentNode.replaceChild(bars, piece);
    });
    var svg = node.querySelector("svg");
    // Rows parted by `\\` or `\newline` outside an array: MathJax makes the svg
    // as wide as its container and keeps the box of the rows aside.
    var rows = svg && !svg.getAttribute("viewBox") && svg.getAttribute("data-mjx-viewBox");
    if (rows) {
      svg.setAttribute("viewBox", rows);
      svg.querySelector("g").setAttribute("transform", "scale(1,-1)");
    }
    var view = svg && svg.viewBox.baseVal;
    if (view && view.width > 0 && view.height > 0) {
      var unit = metrics.ex / (1000 * output.font.params.x_height);
      var top = Math.min(view.y, box.y / unit);
      var bottom = Math.max(view.y + view.height, (box.y + box.height) / unit);
      var strut = document.createElementNS(SVG_NS, "rect");
      strut.setAttribute("class", "math-strut");
      strut.setAttribute("x", view.x);
      strut.setAttribute("y", top);
      strut.setAttribute("width", view.width);
      strut.setAttribute("height", bottom - top);
      strut.setAttribute("fill", "none");
      strut.setAttribute("stroke", "none");
      strut.setAttribute("data-rise", box.y - top * unit);
      strut.setAttribute("data-drop", bottom * unit - box.y - box.height);
      svg.appendChild(strut);
      svg.setAttribute("viewBox", [view.x, top, view.width, bottom - top].join(" "));
      svg.setAttribute("width", view.width * unit);
      svg.setAttribute("height", (bottom - top) * unit);
    }
    return node;
  };
}"""

# Texts placed in fractions of the whole figure and insets in an equal-aspect
# host depend on the margins, which plotly.js knows only once it has measured
# the drawn labels. The finalizer writes them for margins it estimates (what a
# stock plotly.js draws, a few px off); these place them for the real ones.
#
# The same goes for what stands against the plot box of an equal-aspect cell: a
# panel label, a title, a legend. `function (layout, name, x, y)`: the px by
# which the decoration `name` at the paper coordinates `x`, `y` moves from the
# box it was written for (`_LT_BOXES_KEY`, src/sci/room_providers.jl) to the
# one its axes are drawn on, `null` for any other. Inside the box it keeps its
# fractions, outside its distance from the edge.
const _PLACE_ON_BOX_JS = raw"""function (layout, name, x, y) {
  var v = ((layout.meta || {})["plotlysupply:boxes"] || {})[name], size = layout._size;
  var axes = v && ["xaxis", "yaxis"].map(function (key, i) { return layout[key + (v[i] > 1 ? v[i] : "")]; });
  if (!axes || !axes[0] || !axes[1] || !(axes[0]._length > 0 && axes[1]._length > 0)) return null;
  function moved(at, from, to, axis) {
    var low = axis._offset, high = low + axis._length;
    if (at <= from + 0.01) return low - from;
    if (at >= to - 0.01) return high - to;
    return low + (at - from) / (to - from) * (high - low) - at;
  }
  function px(value) { return size.l + value * size.w; }
  function py(value) { return size.t + (1 - value) * size.h; }
  return [moved(px(x), px(v[2]), px(v[3]), axes[0]), v[6] ? 0 : moved(py(y), py(v[5]), py(v[4]), axes[1])];
}"""
# `function (options, size, layout)`: the shift of an annotation named
# `plotlysupply:figure:<fx>:<fy>:<dx>:<dy>` (src/api.jl, `coords = :figure`), or
# of one that stands against an equal-aspect box.
const _PLACE_FIGURE_TEXT_JS = raw"""function (options, size, layout) {
  var moved = options.xref === "paper" && options.yref === "paper" &&
    (""" * _PLACE_ON_BOX_JS * raw""")(layout, options.name, options.x, options.y);
  if (moved) {
    options.xshift = (options._input.xshift || 0) + moved[0];
    options.yshift = (options._input.yshift || 0) - moved[1];
    return;
  }
  var part = String(options.name || "").split(":");
  if (part.length !== 6 || part[0] !== "plotlysupply" || part[1] !== "figure") return;
  if (part[2] !== "-") options.xshift = part[2] * (size.l + size.r) - size.l + +part[4];
  if (part[3] !== "-") options.yshift = part[3] * (size.t + size.b) - size.b + +part[5];
}"""
# `function (gd)`: puts every inset still at the domains the finalizer wrote at its
# recorded fractions of the box its host has got (`_FIN_INSET_KEY`,
# src/sci/finalize.jl). An inset with an aspect ratio of its own stays.
const _PLACE_INSETS_JS = raw"""function (gd) {
  var layout = gd._fullLayout, record = (layout.meta || {})["plotlysupply:inset"] || {};
  Object.keys(record).forEach(function (key) {
    var v = record[key], x = layout[key], y = x && x._anchorAxis;
    var host = ["xaxis", "yaxis"].map(function (name, i) { return layout[name + (v[8 + i] > 1 ? v[8 + i] : "")]; });
    if (!y || !host[0] || !host[1] || x._inputDomain || y._inputDomain) return;
    if (!host[0]._inputDomain && !host[1]._inputDomain) return;
    [x, y].forEach(function (axis, i) {
      var written = axis._input.domain, box = host[i].domain, span = box[1] - box[0];
      if (!written || Math.abs(written[0] - v[4 + 2 * i]) + Math.abs(written[1] - v[5 + 2 * i]) > 1e-6) return;
      var domain = [box[0] + v[2 * i] * span, box[0] + v[2 * i + 1] * span];
      if (!(domain[0] >= 0 && domain[1] <= 1 && domain[1] > domain[0])) return;
      axis.domain = domain;
      axis.setScale();
    });
  });
}"""

# plotly.js can draw the data of a cartesian subplot off its axes. In
# `_doPlot`, `layoutStyles` first applies the margin pushes recorded so far
# (`doAutoMargin`), then moves each subplot's data layer (`_plots[id].plot`)
# to its axis offsets and sizes the layer's clip, with the offsets the axes
# took before those pushes. When a push was recorded in between (as with a
# MathJax legend above the plot next to MathJax panel tags), `_size` has moved,
# `Axes.draw` rescales the axes to it, and the layers keep the old geometry:
# nothing redraws them, as `doAutoMargin` redraws only when `_replotting` is
# unset (traced: the layer was moved to y = 80 px with `_size.t` = 81 and the
# axis still at 80; the axis then went to 81).
# Measured: every curve 1 px (minimal case) to 17 px (a two-panel figure under
# a four-column math legend) above its value. Polar, ternary, geo, map and 3-D
# subplots are laid out from `_size` when their traces are drawn, after those
# pushes, and kept their frames on the final margins in the same draws.
# `function (gd)` returns a description of every cartesian subplot of the
# drawn `gd` whose data layer offset or clip size differs from its axes (none
# for a figure of large sploms, whose layers plotly.js does not move).
const _SUBPLOT_LAYERS_MISPLACED_JS = raw"""function (gd) {
  var TOLERANCE = 1e-3;
  function translation(node) {
    var text = String(node.getAttribute('transform') || '').trim();
    if (text === '') return [0, 0];
    if (text.indexOf('translate(') !== 0 || text.charAt(text.length - 1) !== ')') return null;
    var parts = text.slice(10, -1).split(',').join(' ').split(' ').filter(function (part) { return part !== ''; });
    if (parts.length < 1 || parts.length > 2) return null;
    var x = parseFloat(parts[0]), y = parts.length > 1 ? parseFloat(parts[1]) : 0;
    return isFinite(x) && isFinite(y) ? [x, y] : null;
  }
  function clipSize(selection, name) {
    var node = selection && typeof selection.node === 'function' ? selection.node() : null;
    return node ? parseFloat(node.getAttribute(name)) : NaN;
  }
  function differs(drawn, axis) { return isFinite(drawn) && Math.abs(drawn - axis) > TOLERANCE; }
  var full = gd._fullLayout, found = [];
  // An axis over another one that shows labels only (a secondary x axis) has a
  // layer without data, which plotly.js leaves where it was.
  function empty(xa, ya) {
    return !(gd._fullData || []).some(function (trace) {
      return trace.visible === true && (!trace.xaxis || !trace.yaxis || (trace.xaxis === xa._id && trace.yaxis === ya._id));
    });
  }
  if (!full || !full._plots || full._hasOnlyLargeSploms) return found;
  for (var id in full._plots) {
    var info = full._plots[id];
    var xa = info && info.xaxis, ya = info && info.yaxis;
    var node = info && info.plot && typeof info.plot.node === 'function' ? info.plot.node() : null;
    if (!node || !xa || !ya || !isFinite(xa._offset) || !isFinite(ya._offset) || empty(xa, ya)) continue;
    var at = translation(node);
    if (!at) continue;
    var w = clipSize(info.clipRect, 'width'), h = clipSize(info.clipRect, 'height');
    if (differs(at[0], xa._offset) || differs(at[1], ya._offset) || differs(w, xa._length) || differs(h, ya._length)) {
      found.push(id + ' (data at ' + at[0] + ', ' + at[1] + ' px in a ' + w + ' x ' + h + ' px clip; axes at ' +
        xa._offset + ', ' + ya._offset + ' px, ' + xa._length + ' x ' + ya._length + ' px)');
    }
  }
  return found;
}"""
# Exports. A redraw with the margins fixed at the pushed size
# (`margin.autoexpand` false) gives layers, clips and axes one geometry; one
# that keeps autoexpand pushed every margin out by another pixel each time.
# `function (gd, api)` checks the drawn `gd` and, while a subplot is
# misplaced, redraws through `api.relayout` (at most twice). It resolves to
# the number of redraws, 0 when every layer is in place (nothing is changed),
# and rejects when a subplot stays off its axes. ES5: it is also patched into
# plotly.js.
const _SETTLE_SUBPLOT_LAYERS_JS = raw"""function (gd, api) {
  var misplaced = """ * _SUBPLOT_LAYERS_MISPLACED_JS * raw""";
  function settle(redraws) {
    var found = misplaced(gd);
    if (found.length === 0) return redraws;
    if (redraws >= 2) {
      throw new Error('subplot ' + found.join('; ') +
        ' still draws its data off its axes after the margins were fixed at the size plotly.js computed');
    }
    var size = gd._fullLayout._size;
    return Promise.resolve(api.relayout(gd, {
      'margin.l': size.l, 'margin.r': size.r, 'margin.t': size.t, 'margin.b': size.b, 'margin.autoexpand': false
    })).then(function () { return settle(redraws + 1); });
  }
  return Promise.resolve().then(function () { return settle(0); });
}"""
# A system missing the requested faces can substitute much wider labels
# (156 px in Times, 200 px in the fallback serif at 8 pt). A margin redraw
# then keeps plotly's automatic 90 degree turn, even when the labels run
# off the page. For a single category axis with a free right margin, try
# an intermediate angle only if the drawn labels actually cross the edge.
# At 90 degrees their screen height is the unrotated width, and their
# reach to the right of the tick is the ascent above the rotation centre.
const _FIT_CLIPPED_CATEGORIES_JS = raw"""function (gd) {
  var f = gd._fullLayout, x = f.xaxis, y = f.yaxis, size = f._size, axis = gd.layout.xaxis || {};
  if (!x || !y || x.type !== 'category' || x.tickangle !== 'auto' || axis.autotickangles ||
      x.side !== 'bottom' || y.side !== 'left' || !x.automargin || !f.margin.autoexpand ||
      !x.autotickangles || x.autotickangles.join() !== '0,30,90' || f.showlegend ||
      x.scaleanchor || y.scaleanchor || x._length !== size.w || y._length !== size.h ||
      !f._plots || !f._plots.xy || Object.keys(f._plots).length !== 1) return;
  var labels = gd.querySelectorAll('g.xtick text');
  if (labels.length < 2 || !/rotate\(90,/.test(labels[0].getAttribute('transform'))) return;
  var paper = f._paper.node().getBoundingClientRect();
  if (!paper.height) return;
  var scale = f.height / paper.height, clipped = false, h = 0, w = 0, start = 0, rise = 0;
  var spacing = 1, last = 0, i;
  for (i = 0; i < labels.length; i++) {
    var tick = labels[i], box = tick.getBoundingClientRect();
    var pos = tick.__data__ && x.c2p(tick.__data__.x) / size.w;
    if (!(pos >= 0 && pos <= 1)) return;
    if ((box.bottom - paper.bottom) * scale > 0.5) clipped = true;
    rise = Math.max(rise, (box.right - paper.left) * scale - size.l - pos * size.w);
    start = Math.max(start, (box.top - paper.bottom) * scale + size.b);
    h = Math.max(h, box.width * scale);
    w = Math.max(w, box.height * scale);
    if (i) spacing = Math.min(spacing, pos - last);
    last = pos;
  }
  if (!clipped || !(spacing > 0 && last > 0)) return;
  var reserved = 0, notes = gd.layout.annotations || [], title = gd.querySelector('g.g-xtitle');
  var gaps = f.meta && f.meta['plotlysupply:titlegap'], gap = gaps && gaps.xaxis;
  if (title) reserved = title.getBoundingClientRect().height * scale +
    (gap && gap[0] === x.title.standoff ? gap[1] : x.title.standoff || x.tickfont.size);
  // Keep the figure captions at their figure fractions, as in _lt_place_figure_annotations!.
  for (i = 0; i < notes.length; i++) {
    var note = notes[i], name = String(note.name || '').split(':');
    if (name[0] !== 'plotlysupply' || name[1] !== 'figure' || name.length !== 6 ||
        +name[3] !== 0 || note.yanchor !== 'bottom' || note.showarrow) return;
    var node = gd.querySelector('g.annotation[data-index="' + i + '"]');
    if (node) reserved += node.getBoundingClientRect().height * scale + Math.max(0, +name[5]) + 4;
  }
  // The last label must fit to the right, neighbours need one pixel of
  // separation normal to the baseline, and the row must fit below the plot.
  for (var angle = 1; angle < 90; angle++) {
    var sin = Math.sin(angle * Math.PI / 180), cos = Math.cos(angle * Math.PI / 180);
    var depth = start + w * sin + h * cos, reach = w * cos + rise * sin;
    var width = Math.min(size.w, Math.floor((f.width - size.l - reach - 2) / last));
    if (width < f.minreducedwidth || width * spacing * sin < h + 1 || reserved + depth > size.b) continue;
    var m = {l: size.l, r: f.width - size.l - width, t: size.t, b: size.b, autoexpand: false};
    var layout = Object.assign({}, gd.layout, {xaxis: Object.assign({}, axis, {tickangle: angle, automargin: false}),
      margin: Object.assign({}, gd.layout.margin, m)});
    if (notes.length) layout.annotations = notes.map(function (a) {
      var parts = a.name.split(':'), b = Object.assign({}, a);
      if (parts[2] !== '-') b.xshift = +parts[2] * (m.l + m.r) - m.l + +parts[4];
      b.yshift = -m.b + +parts[5];
      return b;
    });
    return layout;
  }
}"""

# The changes PlotlySupply makes to plotly.js. Each entry is
# `name = seam => replacement`: the seam is a piece of the minified bundle that
# occurs exactly once (`_patch_plotlyjs` checks it), and the comment above an
# entry says what plotly.js does without the change.
const _PLOTLYJS_PATCHES = (
	# plotly.js reads a label's font size with parseInt, so a fractional size
	# (8 pt = 10.667 px, every journal preset) typeset the math at 10 px beside
	# plain labels at 10.667 px. The label and its figure go with the size:
	# `_TYPESET_MATH_JS` reads the font and the style from them.
	math_label = raw"""var u=parseInt(e.node().style.fontSize,10),c={fontSize:u},f=e.attr("text-anchor");""" =>
		raw"""var u=parseFloat(e.node().style.fontSize),c={fontSize:u,label:e.node(),gd:t},f=e.attr("text-anchor");""",
	# A math label left a promise behind even when it was typeset at once, and
	# plotly.js then went on asynchronously: a legend pushed the margins after
	# the axes were drawn, and the data stayed up to 62 px off its axes. Only a
	# label that still waits for a file of MathJax leaves one.
	math_promise = raw"""(t&&t._promises||[]).push(new Promise(function(l){e.style("display","none");""" =>
		raw"""(function(_draw){let _done=!1,_p=new Promise(function(_ok){_draw(function(_v){_done=!0,_ok(_v)})});_done||(t&&t._promises||[]).push(_p)})((function(l){e.style("display","none");""",
	# plotly.js caches the box of a math label by its text and its style
	# attribute, which the math group did not have: the same label at two font
	# sizes got the box of the first one.
	math_group = raw""""data-unformatted":i,"data-math":"Y"});g.node().appendChild(v.node())""" =>
		raw""""data-unformatted":i,"data-math":"Y"}).style({"font-family":e.node().style.fontFamily,"font-size":u+"px","font-weight":e.node().style.fontWeight,"font-style":e.node().style.fontStyle});g.node().appendChild(v.node())""",
	# The svg keeps the size `_TYPESET_MATH_JS` gave it.
	math_size = raw"""v.attr({class:o,height:_,preserveAspectRatio:"xMinYMin meet"})""" =>
		raw"""v.attr({class:o,preserveAspectRatio:"xMinYMin meet"})""",
	# plotly.js centred the ink of the math a quarter of the font size above
	# the text baseline, so "$x$", "$x^2$" and a plain "x" sat on three
	# baselines, it clipped glyphs that reach beyond their TeX box, and it
	# ignored the text's `dy`, by which the figure title hangs from its anchor.
	# The baseline of the math (y = 0 of its viewBox) goes on the text baseline.
	math_place = raw"""var l=i.select("g"),u=l.node().getBoundingClientRect(),c=u.width,f=u.height,h=o===void 0?c:o,p=s===void 0?f:s;(c>h||f>p)&&(i.style("overflow","hidden"),u=i.node().getBoundingClientRect(),c=u.width,f=u.height);var d=+e.attr("x"),v=+e.attr("y"),g=n||e.node().getBoundingClientRect().height,m=-g/4;t[0]==="y"?r.attr({transform:"rotate("+[-90,d,v]+")"+a2t(-c/2,m-f/2)}):t[0]==="l"?v=m-f/2:t[0]==="a"&&t.indexOf("atitle")!==0?(d=0,v=m):(d=d-c*(a==="middle"?.5:a==="end"?1:0),v=v+m-f/2),i.attr({x:d,y:v})""" =>
		raw"""var c=+i.attr("width"),f=+i.attr("height"),l=i.node().viewBox.baseVal,m=f*l.y/l.height,d=+e.attr("x"),v=+e.attr("y");t[0]==="y"?r.attr({transform:"rotate("+[-90,d,v]+")"+a2t(-c/2,m)}):t[0]==="l"?v=m:t[0]==="a"&&t.indexOf("atitle")!==0?(d=0,v=m):(d=d-c*(a==="middle"?.5:a==="end"?1:0),v=v+m+(parseFloat(e.attr("dy"))||0)*parseFloat(e.node().style.fontSize)),i.attr({x:d,y:v})""",
	# plotly.js typesets math through promises even when MathJax has nothing
	# left to load, so code that measures or saves a figure right after drawing
	# it found an empty label: an exported 3-D scene, which draws its labels
	# with every frame, lost them, and a math title got no room in the margin.
	# Math is typeset at once. It waits only when MathJax asks for a file, and
	# then for the labels already waiting (`_MATHJAX_LOADER_JS`, src/mathjax.jl).
	math_typeset = raw"""return MathJax._.mathjax.mathjax.handleRetriesFor(function(){return pN.convert(l,{display:!1})}).then(function(u){a.node().appendChild(u)})}""" =>
		raw"""let u=(""" * _TYPESET_MATH_JS * raw""")(pN,a.node(),l,/^\$\$/.test(e),t),c=function(f){a.node().appendChild(f)},w=null;if(!window.__plotlysupplyTypesetting)try{c(u());return}catch(f){if(!f.retry)throw f;w=f}return MathJax._.mathjax.mathjax.handleRetriesFor(function(){if(w){let f=w;w=null;throw f}return u()}).then(c)}""",
	math_sync = raw"""Promise.resolve().then(n).then(o).catch(s=>{up.log("MathJax typesetting failed.",e,s),a&&a.remove(),r()})""" =>
		raw"""let s=l=>{up.log("MathJax typesetting failed.",e,l),a&&a.remove(),r()};try{let l=n();l?l.then(o).catch(s):o()}catch(l){s(l)}""",
	# Glyphs are drawn in place. With MathJax's local cache every label carried
	# its glyph definitions twice (plotly.js copies them), under repeated ids.
	math_output = raw"""{fontCache:"local"}""" => raw"""{fontCache:"none",mtextInheritFont:!0}""",
	# Annotations put math 1 px to the left of where plain text goes.
	math_annotation = raw"""O.select("svg").attr({x:k+Mt-1,y:k+xt})""" => raw"""O.select("svg").attr({x:k+Mt,y:k+xt})""",
	# plotly.js puts the text line of a math tick label at a fixed distance from
	# the axis, so the numerator of a tall fraction lay on the axis line. A label
	# of a horizontal axis moves away by what its math reaches beyond that line.
	math_ticks = raw"""G=Y*{end:-.5,start:.5}[X];Z.attr("transform",$+Y3(G,0))""" =>
		raw"""G=Y*{end:-.5,start:.5}[X],_s=Z.select(".math-strut").node(),_e=0;_s&&t._id.charAt(0)==="x"&&(_e=t.side==="top"===/inside/.test(t.ticklabelposition)?+_s.getAttribute("data-rise"):-_s.getAttribute("data-drop"),fl(B)&&(_e*=Math.abs(Math.cos(B*Math.PI/180))));Z.attr("transform",Y3(0,_e)+$+Y3(G,0))""",
	# legend.js measures and places the legend title's math group with
	# `scrollbox.select("g[class*=math-group]")`, which finds the group of the
	# first math ENTRY when one comes earlier in the scroll box (measured: the
	# title drew 8.3 px above the legend box, with the entry's height). The
	# title reads its own group (class "<legend id>titletext-math-group").
	legend_title_math = raw"""var o=e.select("g[class*=math-group]"),s=o.node(),l=ew.getId(r);""" =>
		raw"""var o=e.select(i===J3?"g[class*=titletext-math-group]":"g[class*=math-group]"),s=o.node(),l=ew.getId(r);""",
	# Math in a legend gets the row height and the baseline of plain legend
	# text (0.3 lines below the middle of its row, one line below the top edge
	# for the title). Math too tall for that is centred in its row. Its top and
	# bottom come from the math itself: `Drawing.bBox` remembers one box per text
	# and style, wherever in the figure it was measured first.
	legend_math = raw"""h=d.height,p=d.width,i===J3?dl.setTranslate(o,u,u+h*.75):dl.setTranslate(o,0,h*.25)""" =>
		raw"""h=Math.max(d.height,f),p=d.width;var _v=s.querySelector("svg"),_b=_v.viewBox.baseVal,_q=+_v.getAttribute("height")/_b.height,_t=_q*_b.y,_d=_q*(_b.y+_b.height);if(i===J3)dl.setTranslate(o,u+Es.titlePad,u+Math.max(f,-_t));else{var _h=(Math.max(h,Es.itemMinHeight)+Es.itemHeightPad)/2;dl.setTranslate(o,0,Math.max(-_t-_h,Math.min(.3*f,_h-_d)))}""",
	# The figure title with `automargin`: a math title hanging from its anchor
	# takes what lies below the anchor (tall math also reaches above it), and
	# moves down like a plain one when plotly.js makes the room.
	math_title_height = raw"""l=sw.bBox(o7.select(e).selectAll(".g-gtitle").node()).height,u=n4t(e,t,l);""" =>
		raw"""_m=o7.select(e).select(".gtitle-math-group svg").node(),l=_m&&dd.isTopAnchor(t)?+_m.getAttribute("y")+ +_m.getAttribute("height")-n+.3*t.font.size:sw.bBox(o7.select(e).selectAll(".g-gtitle").node()).height,u=n4t(e,t,l);""",
	math_title_place = raw"""dy:Fve(t.yanchor)}).call(wV.positionText,o,n);var c=""" =>
		raw"""dy:Fve(t.yanchor)}).call(wV.positionText,o,n);wV.repositionMathGroup(s);var c=""",
	# plotly.js gives every line of an axis title the same room, in the margin
	# and between the title and its tick labels, so a tall formula (a
	# fraction, a matrix, the rows of a wrapped title) ran into the labels and
	# off the page. `layout.meta["plotlysupply:titlebox"]` (axis name =>
	# [above, below], src/sci/axes.jl `_axes_title_box_record!`) holds the px
	# such a title reaches above and below a plain line: the margin takes
	# both, and the title moves away from the labels by the one facing them.
	axis_title_box = raw"""t._selections={},t._tickAngles&&""" =>
		raw"""t._titleBox=(l.meta&&l.meta["plotlysupply:titlebox"]||{})[t._name]||[0,0],t._selections={},t._tickAngles&&""",
	axis_title_room = raw"""(se[ce]+=Mde(t)+(t.title.standoff||0))""" =>
		raw"""(se[ce]+=Mde(t)+t._titleBox[0]+t._titleBox[1]+(t.title.standoff||0))""",
	axis_title_autoshift = raw"""ce==="l"&&(we+=Mde(t))""" => raw"""we+=ce==="l"?Mde(t)+t._titleBox[0]:t._titleBox[1]""",
	axis_title_shift = raw"""}var c=Br.getPxPosition(e,t),f,h,p;""" =>
		raw"""}o+=t._titleBox[t.side==="bottom"||t.side==="right"?0:1];var c=Br.getPxPosition(e,t),f,h,p;""",
	figure_text = raw"""var o=e._fullLayout,s=e._fullLayout._size,l=e._context.edits,u,c;""" =>
		raw"""var o=e._fullLayout,s=e._fullLayout._size,l=e._context.edits,u,c;(""" * _PLACE_FIGURE_TEXT_JS * raw""")(t,s,o);""",
	insets = raw"""}}K5t(e)};cu.finalDraw""" => raw"""}}K5t(e),(""" * _PLACE_INSETS_JS * raw""")(e)};cu.finalDraw""",
	# autorange.js takes the logarithm of an automatic range twice before it compares
	# the range with `autorangeoptions.include`: a log axis never got a lower end below
	# its data, and the first line of `plot_vlines` lay on the frame.
	log_include = raw"""var n=t.d2l(r),o=t.d2l(i);jx.isArrayOrTypedArray(a)""" =>
		raw"""var n=r,o=i;jx.isArrayOrTypedArray(a)""",
	# An axis reserves the margin of its labels at the full domain of the axis
	# it crosses. plotly.js took the domain an equal aspect ratio had narrowed,
	# found room for the y labels beside the narrow plot, and gave the left
	# margin back: every paper fraction (insets, figure texts) then meant
	# another place than the one it was computed for.
	aspect_margin = raw"""t.anchor==="free"?t.position:t._anchorAxis.domain[Ee[0]]""" =>
		raw"""t.anchor==="free"?t.position:(t._anchorAxis._inputDomain||t._anchorAxis.domain)[Ee[0]]""",
	# An axis whose `title.standoff` is the one recorded in
	# `layout.meta["plotlysupply:titlegap"]` (axis name => [standoff, gap px],
	# src/sci/axes.jl `_axes_title_gap_updates!`) asks for its title box to sit
	# exactly `gap` px beyond the union of its tick label boxes, or beyond the
	# axis line and its outside ticks where no label reaches further (no ticks,
	# labels off or inside). plotly.js places a title by formula, so the gap
	# depended on the font and the side, and then only pushes a title out of
	# the labels it overlaps. The first change hands the recorded gap and the
	# axis edge (`base`) to the title; the second measures the drawn boxes of
	# the title and of every tick label and moves the title to the gap, nearer
	# or further, never beyond the paper (its `maxShift`). Every other title is
	# placed as before.
	title_gap = raw"""t.title.hasOwnProperty("standoff")&&(d.pad=0)}return t._titleStandoff=o,b_t.draw""" =>
		raw"""t.title.hasOwnProperty("standoff")&&(d.pad=0);var _G=r.meta&&r.meta["plotlysupply:titlegap"],_g=_G&&_G[t._name];Array.isArray(_g)&&_g[0]===t.title.standoff&&typeof _g[1]==="number"&&isFinite(_g[1])&&(d.gap=_g[1],d.base=c+(t.side==="bottom"||t.side==="right"?1:-1)*(t.ticks==="outside"?t.ticklen:0))}return t._titleStandoff=o,b_t.draw""",
	title_scoot = raw"""Ne=l.maxShift||Te*(Re[l.side]-me[l.side]),tt=0;if(Ne<0)tt=Ne;else{var it=l.offsetLeft||0,Mt=l.offsetTop||0;me.left-=it,me.right-=it,me.top-=Mt,me.bottom-=Mt,l.selection.each(function(){var St=QC.bBox(this);Gx.bBoxIntersect(me,St,te)&&(tt=Math.max(tt,Te*(St[l.side]-me[se])+te))}),tt=Math.min(Ne,tt),a._titleScoot=Math.abs(tt)}if(tt>0||Ne<0){""" =>
		raw"""Ne,tt=0;if(Gxt(l.gap)){var _r=re.node().getBoundingClientRect(),_p=i._paper.node().getBoundingClientRect(),_q=_p.width>0?i.width/_p.width:1,_f={left:(_r.left-_p.left)*_q,right:(_r.right-_p.left)*_q,top:(_r.top-_p.top)*_q,bottom:(_r.bottom-_p.top)*_q},_k=-1/0;Ne=l.maxShift||Te*(Re[l.side]-_f[l.side]),l.selection.each(function(){var St=this.getBoundingClientRect();St.width>0&&St.height>0&&(_k=Math.max(_k,Te*(St[l.side]-_r[se])))}),tt=Math.min(Ne,Math.max(_k*_q,Te*(l.base-_f[se]))+l.gap),a._titleScoot=Math.max(tt,0)}else if((Ne=l.maxShift||Te*(Re[l.side]-me[l.side]))<0)tt=Ne;else{var it=l.offsetLeft||0,Mt=l.offsetTop||0;me.left-=it,me.right-=it,me.top-=Mt,me.bottom-=Mt,l.selection.each(function(){var St=QC.bBox(this);Gx.bBoxIntersect(me,St,te)&&(tt=Math.max(tt,Te*(St[l.side]-me[se])+te))}),tt=Math.min(Ne,tt),a._titleScoot=Math.abs(tt)}if(tt!==0){""",
	# A colorbar with math tick labels never finished: its drawing waits for
	# every pending promise of the figure once the labels are typeset, and by
	# then its own is one of them. It waits for the others.
	colorbar_promise = raw"""n&&n.then&&(e._promises||[]).push(n),e._context.edits.colorbarPosition""" =>
		raw"""n&&n.then&&(n._colorbar=!0,(e._promises||[]).push(n)),e._context.edits.colorbarPosition""",
	colorbar_wait = raw"""[IL.previousPromises,he,se,re,IL.previousPromises,Te]""" =>
		raw"""[IL.previousPromises,he,se,re,function(){var _q=(r._promises||[]).filter(function(_p){return!_p._colorbar});return _q.length?Promise.all(_q):void 0},Te]""",
	# gl-axes3d pushes scene tick labels and axis titles out of the box by the
	# constants tickPad = 18 and labelPad = 30 that no layout attribute
	# reaches. A scene reads its own pair from
	# `layout.meta["plotlysupply:gl3d"][scene id]` (written by PlotlySupply's
	# 3-D framing, src/sci/scene3d.jl) and keeps the constants without it.
	scene_pads = raw"""WWt.merge=function(e,t){for(var r=this,i=0;i<3;++i){var a=t[YWt[i]];if(!a.visible){""" =>
		raw"""WWt.merge=function(e,t){var _g=e.meta&&e.meta["plotlysupply:gl3d"],_h=_g&&t._scene&&_g[t._scene.id];for(var r=this,i=0;i<3;++i){var a=t[YWt[i]];_h&&_h.length>=2&&isFinite(_h[0])&&isFinite(_h[1])&&_h[0]>=0&&_h[1]>=0&&(r.tickPad[i]=+_h[0],r.labelPad[i]=+_h[1]);if(!a.visible){""",
	# gl-axes3d draws the labels of a scene axis along a box edge that hangs off
	# the lowest corner on screen. Seen almost straight along an axis, that edge
	# lies inside the outline of the box, or its labels are not pushed out of it,
	# and the data covers the labels. Such an axis takes an edge on the outline,
	# the one whose labels are pushed farthest out. Corners and faces that tie (a
	# view straight along an axis) are taken in a fixed order, not by the rounding
	# of the camera matrix.
	# `_s3_cube_edges` (src/sci/scene3d.jl) is the same rule.
	scene_face_tie = raw"""X?H=U:Z=U}if(Z>H){P|=1<<I;continue}}}for(var V=7^P,Y=-1,E=0;E<8;++E)E===P||E===V||(Y<0||p[Y][1]>p[E][1])&&(Y=E);""" =>
		raw"""X?H=U:Z=U}if(Z>H*1.0001){P|=1<<I;continue}}}for(var V=7^P,Y=-1,E=0;E<8;++E)E===P||E===V||(Y<0||p[Y][1]>p[E][1]+1e-5)&&(Y=E);""",
	scene_side_tie = raw"""G<0&&(G=j);var O=p[j];O[0]<p[G][0]&&(G=j)""" =>
		raw"""G<0&&(G=j);var O=p[j];O[0]<p[G][0]-1e-5&&(G=j)""",
	scene_label_edge = raw"""for(var ve=w,Pe=P,I=0;I<3;++I)Pe&1<<I?ve[I]=-1:ve[I]=1;return S}""" =>
		raw"""for(var ve=w,Pe=P,I=0;I<3;++I)Pe&1<<I?ve[I]=-1:ve[I]=1;if(h.every(function(_c){return _c[3]>0})){var _a=Math.abs(y[5]/y[0])||1,_H=[],_i,_j,_n;for(_i=0;_i<8;++_i)for(_j=0;_j<8;++_j){var _x=p[_i][0]*_a,_y=p[_i][1],_u=p[_j][0]*_a-_x,_v=p[_j][1]-_y,_l=Math.hypot(_u,_v),_o=_l>1e-4;for(_n=0;_o&&_n<8;++_n)_u*(p[_n][1]-_y)-_v*(p[_n][0]*_a-_x)<-1e-5*_l&&(_o=!1);_o&&_H.push([_x,_y,_u/_l,_v/_l])}var _D=function(_x,_y){for(var _m=1/0,_k=0;_k<_H.length;++_k)_m=Math.min(_m,_H[_k][2]*(_y-_H[_k][1])-_H[_k][3]*(_x-_H[_k][0]));return _m},_M=function(_c,_d){var _q=p[_c],_r=p[_c|1<<_d];return _D((_q[0]+_r[0])/2*_a,(_q[1]+_r[1])/2)};var _P=function(_c){for(var _q=[0,0,0],_w=[0,0,0,0],_j=0;_j<3;++_j)_q[_j]=_j===I?(k[0][_j]+k[1][_j])/2:_c&1<<_j?k[1][_j]+(ve[_j]>0?0:.1/A[5*_j]):k[0][_j]-(ve[_j]>0?.1/A[5*_j]:0);g(_w,_q,f);return-_D(_w[0]/_w[3]*_a,_w[1]/_w[3])};for(I=0;I<3;++I)if(_M(ee[I],I)>.04||!(_P(ee[I])>.01)){var _b=-1/0,_e=ee[I];for(_i=0;_i<8;++_i)if(!(_i&1<<I||_M(_i,I)>.01||[0,1,2].filter(function(_o){return _o!==I&&(_i&1<<_o?ve[_o]<0:ve[_o]>0)}).length!==1)){var _s=_P(_i);_s>_b+1e-3&&(_b=_s,_e=_i)}ee[I]=_e}}return S}""",
	# Power-format tick labels. plotly.js takes the common exponent of a linear
	# axis from the larger END of its range, so ticks 2000 ... 8000 on a range
	# that ends at 1.04e4 read "0.2×10^4" ... "0.8×10^4", and a tick below the
	# largest tick's decade (5000 next to 15000) reads "0.5×10^4". A journal
	# figure never prints a mantissa below 1. The exponent of a linear axis
	# (colorbars included) is taken from its largest tick inside the range (the
	# range end when no tick lies inside), so 2000 ... 8000 print plainly, as
	# matplotlib does. Under exponentformat = "power" every tick label that
	# carries an exponent is written with its own decade: "5×10^3", "1×10^4",
	# "1.5×10^4". Hover labels and the other formats keep plotly's text.
	power_exponent = raw"""var s=Math.max(Math.abs(o[0]),Math.abs(o[1])),l=Math.floor(Math.log(s)/Math.LN10+.01),u=e.minexponent===void 0?3:e.minexponent;""" =>
		raw"""var s=Math.max(Math.abs(o[0]),Math.abs(o[1]));if(e.type==="linear"&&fl(t)&&t>0&&isFinite(o[0])&&isFinite(o[1])){var _p0=fl(e.tick0)?+e.tick0:0,_pa=_p0+Math.ceil((Math.min(o[0],o[1])-_p0)/t-1e-9)*t,_pb=_p0+Math.floor((Math.max(o[0],o[1])-_p0)/t+1e-9)*t,_pm=Math.max(Math.abs(_pa),Math.abs(_pb));_pa<=_pb&&_pm>0&&isFinite(_pm)&&(s=_pm)}var l=Math.floor(Math.log(s)/Math.LN10+.01),u=e.minexponent===void 0?3:e.minexponent;""",
	power_mantissa = raw"""if(s&&(e*=Math.pow(10,-s),n+=s),n===0)""" =>
		raw"""if(s&&o==="power"&&!i&&e>0&&isFinite(e)&&(s=Math.min(s,Math.floor(Math.log(e)/Math.LN10+1e-9))),s&&(e*=Math.pow(10,-s),n+=s),n===0)""",
	# Text and hover templates ("%{z:.2f}" in plot_matrix cells) format numbers
	# through the figure's d3 locale, whose minus sign is the ASCII hyphen in
	# plotly.js' d3-format 1.4, while plotly's own tick and colorbar labels
	# print U+2212. The locale's minus is U+2212 unless the locale gives one,
	# so every number of a figure is written with the same glyph.
	locale_minus = raw"""function Uyt(e,t){return e.decimal=t.charAt(0),e.thousands=t.charAt(1),{numberFormat:""" =>
		raw"""function Uyt(e,t){return e.decimal=t.charAt(0),e.thousands=t.charAt(1),e.minus===void 0&&(e.minus="−"),{numberFormat:""",
	# plotly.js counts a layout shape in the autorange of a data axis without
	# padding, so a reference line (hline!/vline!, any line spanning its cell:
	# drawn from 0 to 1 of the other axis's domain or the paper) below the data
	# lands on the frame, where it cannot be seen. Such a line is padded like
	# data, as matplotlib's axhline/axvline, which join the data limits before
	# the margins are added; a range the user fixes is never changed.
	# A line at a sticky edge of the data (an edge plotly.js does not pad: a bar
	# or histogram baseline, the base of a `fill = "tozeroy"` area, a field's
	# brick edge) is not padded beyond it either, so `hline!(f, 0)` on positive
	# bars keeps the axis starting at 0 with the bars on the spine (`_psStick`:
	# an extreme of the line that equals an unpadded extreme of a visible trace
	# on the same axis loses its padding). A line beyond the data keeps it.
	shape_padding = raw"""function xxe(e){return wxe(e.line.width,e.xsizemode,e.x0,e.x1,e.path,!1)}function _xe(e){return wxe(e.line.width,e.ysizemode,e.y0,e.y1,e.path,!0)}""" =>
		raw"""function xxe(e){var _s=wxe(e.line.width,e.xsizemode,e.x0,e.x1,e.path,!1);return e.type==="line"&&e.xsizemode==="scaled"&&e.x0===e.x1&&/(domain|paper)$/.test(String(e.yref))&&(_s.padded=!0),_s}function _xe(e){var _s=wxe(e.line.width,e.ysizemode,e.y0,e.y1,e.path,!0);return e.type==="line"&&e.ysizemode==="scaled"&&e.y0===e.y1&&/(domain|paper)$/.test(String(e.xref))&&(_s.padded=!0),_s}function _psStick(gd,ax,ends){if(!ends||!ends.opts||!ends.opts.padded)return ends;var data=gd._fullData||[],traces=ax._traceIndices||[];var sticky=function(value){return traces.some(function(index){var trace=data[index],own=trace&&trace.visible===!0&&(trace._extremes||{})[ax._id];return own&&(own.min||[]).concat(own.max||[]).some(function(end){return end.val===value&&!end.pad&&!end.extrapad})})};return ends.min.concat(ends.max).forEach(function(end){sticky(end.val)&&(end.pad=0,end.extrapad=!1)}),ends}""",
	shape_sticky_x = raw"""s=bxe(o,n,d1.paramIsX),s&&(n._extremes[o._id]=Ap.findExtremes(o,s,xxe(n)))""" =>
		raw"""s=bxe(o,n,d1.paramIsX),s&&(n._extremes[o._id]=_psStick(t,o,Ap.findExtremes(o,s,xxe(n))))""",
	shape_sticky_y = raw"""s=bxe(o,n,d1.paramIsY),s&&(n._extremes[o._id]=Ap.findExtremes(o,s,_xe(n)))""" =>
		raw"""s=bxe(o,n,d1.paramIsY),s&&(n._extremes[o._id]=_psStick(t,o,Ap.findExtremes(o,s,_xe(n))))""",
	# A contour drawn with `colornorm = :log` is computed on log10 of the data,
	# so plotly.js labelled its lines with log10 values ("0", "−1", "−1.30103"
	# for the levels 1, 0.1, 0.05). A contour trace whose `meta` carries
	# `plotlysupply_loglabels` (src/api.jl `_contour_add!`) is labelled with the
	# data value 10^v instead: decades as the log colorbar writes them ("1",
	# "10", "10<sup>−2</sup>"), other values with 4 significant digits ("0.05",
	# "250", "2×10<sup>−7</sup>"; `_format_colorbar_number`); a `labelformat`
	# formats the data value.
	contour_log_labels = raw"""return function(l){return STe.tickText(n,l).text}};mf.calcTextOpts=""" =>
		raw"""if(i.meta&&i.meta.plotlysupply_loglabels){var _power=function(mantissa,exponent){if(exponent===0||exponent===1){var plain=parseFloat(mantissa)*(exponent===1?10:1);return Number.isInteger(plain)?String(plain):String(+plain.toPrecision(6))}var decade="10<sup>"+(exponent<0?"−":"")+Math.abs(exponent)+"</sup>";return mantissa==="1"?decade:mantissa+"×"+decade};return function(level){var value=Math.pow(10,level);if(a.labelformat)return STe.tickText(n,value).text;var nearest=Math.round(level);if(Math.abs(level-nearest)<=1e-9)return _power("1",nearest);if(!isFinite(value))return value>0?"∞":"0";var rounded=+value.toPrecision(4);if(rounded>=1e-4&&rounded<1e6)return String(rounded);var exponent=Math.floor(Math.log(rounded)/Math.LN10+1e-12),mantissa=+(rounded/Math.pow(10,exponent)).toPrecision(4);return mantissa>=10&&(mantissa/=10,exponent+=1),mantissa<1&&(mantissa*=10,exponent-=1),_power(String(+mantissa.toPrecision(4)),exponent)}}return function(l){return STe.tickText(n,l).text}};mf.calcTextOpts=""",
	# A contour trace with NaN/missing cells and `connectgaps = false` is
	# clipped to the region with data (clipGaps). plotly.js set that clip on the
	# whole trace group, labels included, so a label placed on a line that ends
	# at a gap came out cut ("0.(" for "0.6"). The clip goes on every child of
	# the group except `g.contourlabels`, and inside `g.contourlines` on each
	# level group, because `g.contourlines` itself carries the clip that cuts
	# the line under every label. Lines, fills and background stay inside the
	# data; labels are drawn whole.
	# `_psGapTest` serves contour_gap_test: the gap region (the same level-0.9
	# contour of the data mask that clipGaps draws) is built as a path in
	# plotly's hidden tester svg, and a label's rotated box (inset 0.5 px) is
	# tested against it at 1 px steps, lengthened along its line by the label
	# height at each end: a label must leave at least that much line between
	# itself and a gap, because a stub of a few px between a hole and a label
	# reads as a minus sign ("-0.5" for "0.5"). The lengthening is not tested
	# beyond the data's outer edge (the perimeter): plotly's own edge cost
	# places labels there, as without gaps.
	contour_gap_clip = raw"""else s=null;jm.setClipUrl(e,s,r)}function nPt(e)""" =>
		raw"""else s=null;jm.setClipUrl(e,null,r),jm.setClipUrl(e.selectAll(function(){return Array.prototype.filter.call(this.childNodes,function(child){return!(child.classList&&(child.classList.contains("contourlabels")||child.classList.contains("contourlines")))})}),s,r),jm.setClipUrl(e.selectAll("g.contourlines").selectAll(function(){return Array.prototype.slice.call(this.childNodes)}),s,r)}function _psGapTest(cd0,plotinfo,perimeter,contours){var trace=cd0.trace;if(trace.connectgaps!==!1||!contours.showlabels||!trace._emptypoints||!trace._emptypoints.length)return null;var mask={level:.9,crossings:{},starts:[],edgepaths:[],paths:[],xaxis:plotinfo.xaxis,yaxis:plotinfo.yaxis,x:cd0.x,y:cd0.y,z:nPt(cd0),smoothing:0};CTe([mask]),LTe([mask]),DTe([mask],{type:"levels"});var region=(mask.prefixBoundary?"M"+perimeter.join("L")+"Z":"")+FTe(mask,perimeter);if(!region)return null;var path=jm.tester.append("path").attr("d",region).node(),svg=path.ownerSVGElement;if(typeof path.isPointInFill!=="function"||!svg)return path.parentNode.removeChild(path),null;var point=svg.createSVGPoint(),xs=perimeter.map(function(p){return p[0]}),ys=perimeter.map(function(p){return p[1]}),x0=Math.min.apply(null,xs),x1=Math.max.apply(null,xs),y0=Math.min.apply(null,ys),y1=Math.max.apply(null,ys);var test=function(x,y,theta,width,height){var cos=Math.cos(theta),sin=Math.sin(theta),half=Math.max(0,width/2-.5),reach=half+height,rise=Math.max(0,height/2-.5),nx=Math.ceil(2*reach)+1,ny=Math.ceil(2*rise)+1;for(var i=0;i<nx;i++)for(var j=0;j<ny;j++){var along=nx>1?2*reach*i/(nx-1)-reach:0,across=ny>1?2*rise*j/(ny-1)-rise:0;point.x=x+along*cos-across*sin,point.y=y+along*sin+across*cos;var outside=point.x<x0||point.x>x1||point.y<y0||point.y>y1;if(!(Math.abs(along)>half&&outside)&&!path.isPointInFill(point))return!0}return!1};return test.path=path,test}function nPt(e)""",
	# A label must sit on a drawn part of its line, never over a gap or across
	# its edge. A location that `_psGapTest` rejects is kept as a placeholder,
	# so the search moves on along the line (its cost rises near every label
	# already placed), but it is neither drawn nor cut out of the line. A trace
	# without gaps (or without labels) is labelled exactly as before.
	contour_gap_test = raw"""tPt(l,x,S,p),rPt(l,d,t,u,p),aPt(l,r,t,u,S)""" =>
		raw"""tPt(l,x,S,p),u._psGap=_psGapTest(u,r,S,p),rPt(l,d,t,u,p),aPt(l,r,t,u,S)""",
	contour_gap_labels = raw"""for(var H=Math.min(Math.ceil(O.len/R),oM.LABELMAX),Z=0;Z<H;Z++){var X=mf.findBestTextLocation(B,O,I,d,D);if(!X)break;mf.addLabelData(X,I,d,p)}})}),g.remove(),mf.drawLabels(h,d,r,f,u?p:null)}l&&!s&&c.remove()}mf.createLines=""" =>
		raw"""for(var H=Math.min(Math.ceil(O.len/R),oM.LABELMAX),Z=0,_retries=0;Z<H;Z++){var X=mf.findBestTextLocation(B,O,I,d,D);if(!X)break;if(i._psGap&&i._psGap(X.x,X.y,X.theta,I.width,I.height)){mf.addLabelData(X,I,d,[]),d[d.length-1]._psGap=1,_retries++<2*H&&Z--;continue}mf.addLabelData(X,I,d,p)}})}),g.remove(),i._psGap&&(i._psGap.path.parentNode&&i._psGap.path.parentNode.removeChild(i._psGap.path),i._psGap=null,d=d.filter(function(label){return!label._psGap})),mf.drawLabels(h,d,r,f,u?p:null)}l&&!s&&c.remove()}mf.createLines=""",
	# plotly.js 4 shows a toolbar button by default that uploads the figure's data
	# to Plotly's cloud service.
	cloud_button = raw"""showSendToCloud:{valType:"boolean",dflt:!0}""" => raw"""showSendToCloud:{valType:"boolean",dflt:!1}""",
	# cartesian/tick_value_defaults.js: a secondary axis gets round tick values of
	# its own. plotly.js 4 puts its ticks at those of the primary axis by default,
	# at values such as 1.415; `tickmode = "sync"` still does.
	# `_stock_copy` (plotlyjs_compat.jl) states the same for a stock plotly.js.
	secondary_ticks = raw"""g="array":h?g="linear":d&&!v?g="sync":g="auto";""" => raw"""g="array":h?g="linear":g="auto";""",
	# cartesian/axes.js: a tick label that would leave the page is taken out of
	# the drawing. plotly.js 4 does so before `automargin` measures the labels, so
	# the margin never grew to hold it: under the 4 px margins of the journal
	# styles an axis that ends on a tick lost its last label. With `automargin`
	# the label stays and the margin grows; `_stock_copy` (plotlyjs_compat.jl)
	# states the same for a stock plotly.js. The labels of a colorbar (the axis
	# without a `_name`) stay too: the finalizer keeps the room for them
	# (`_fin_bar_end_needs`).
	overflow_labels = raw"""if(!(!I||I==="allow")){var B=I.indexOf("hide")!==-1,""" =>
		raw"""if(!(!I||I==="allow"||I==="hide past div"&&(!t._name||t.automargin===!0&&i.margin.autoexpand))){var B=I.indexOf("hide")!==-1,""",
	# cartesian/constraints.js shrinks the domain of an equal-aspect axis to what its
	# data need, and that of an axis without data to nothing: the plot vanished.
	aspect_no_data = raw"""f*=S),l.autorange){var x=l.r2l(l.range[0])""" =>
		raw"""f*=S),l.autorange&&(function(q){return q.min.length+q.max.length>0})(xV.concatExtremes(t,l))){var x=l.r2l(l.range[0])""",
	# It narrows the axes one after another, and an axis overlaying one of them takes
	# the domain that one has at the moment: a second x axis that came first kept the
	# whole domain, its line began outside the plot, and the export was refused.
	overlaid_domain = raw"""Sve(l,f,r)}}}};$6.getAxisGroup""" =>
		raw"""Sve(l,f,r)}}}if(i.length)for(var _q in r)/^[xy]axis[0-9]*$/.test(_q)&&r[_q].overlaying&&r[_q].range&&r[_q].setScale()};$6.getAxisGroup""",
	# titles/index.js removes the text of a title that became empty, but not the
	# typeset math of one that held a formula: it stayed on the page.
	title_math_gone = raw"""Q.exit().remove()),!Y)return f;function ve""" =>
		raw"""Q.exit().remove()),L||f.selectAll("."+ee+"-math-group").remove(),d||f.selectAll("."+t+"-math-group").remove(),!Y)return f;function ve""",
	# plots.js autoMargin: the room for the last tick label can shorten an axis so
	# that it steps differently and needs no room, and without the room the label
	# is back. plotly.js redrew the figure 3 times per item with a margin and
	# stopped in either state, with the label cut at the page edge. From the fifth
	# redraw on, the room an item asks for may only grow.
	margin_grows = raw"""if(!r)delete p[t],delete d[t];else{""" =>
		raw"""if(!r)delete i._reservedMargin[t],i._redrawFromAutoMarginCount>4||(delete p[t],delete d[t]);else{""",
	margin_kept = raw"""p[t]={l:{val:_,size:r.l+v},r:{val:b,size:r.r+v},b:{val:S,size:r.b+v},t:{val:w,size:r.t+v}},d[t]=1}""" =>
		raw"""var _k=i._redrawFromAutoMarginCount>4&&p[t],_n=p[t]={l:{val:_,size:r.l+v},r:{val:b,size:r.r+v},b:{val:S,size:r.b+v},t:{val:w,size:r.t+v}};if(_k)for(var _s in _n)_k[_s].size>_n[_s].size&&(_n[_s]=_k[_s]);d[t]=1}""",
	# The room of a title emptied, or of an axis hidden, in a window was kept: 29 px above
	# the plot, 50 px beside it. (The patch above gives back the strip a hidden legend
	# below the plot had.)
	title_margin_gone = raw"""call(wV.positionText,o,v)}}}};function i4t(""" =>
		raw"""call(wV.positionText,o,v)}return}}var _t="title.automargin";(r._pushmargin[_t]||r._reservedMargin[_t])&&pd.autoMargin(e,_t)};function i4t(""",
	hidden_axis_margin_gone = raw"""i.automargin&&($3.allowAutoMargin(e,xU(i))""" =>
		raw"""i.automargin&&i.visible&&($3.allowAutoMargin(e,xU(i))""",
	# cartesian/axes.js: tick labels turned by 90° in one of these redraws stayed so,
	# although the next margins had room for level labels: a window showed other
	# labels than the export. The angle is kept from the third redraw on, which is
	# enough to end a loop between the two.
	turned_labels = raw"""i._redrawFromAutoMarginCount&&c===90""" =>
		raw"""i._redrawFromAutoMarginCount>2&&c===90""",
	# colorbar/draw.js: with its title in front, the frame of a horizontal bar began
	# at twice the title's width less 10 px and the colours half a title font size
	# behind the title. They stuck out of the frame or left a part of it empty.
	bar_frame = raw"""var St=Be?Math.max(we-10,0):0;""" =>
		raw"""var St=Be?Math.max(Math.round(w.w*U.domain[0])-J-p,0):0;""",
	# ternary.js draws the titles of the bottom corners 1 px under the tick labels.
	ternary_b_title = raw"""o.title.font.size*.83+u""" => raw"""o.title.font.size*1.08+u""",
	ternary_c_title = raw"""s.title.font.size*.83+u""" => raw"""s.title.font.size*1.08+u""",
	# cartesian/axes.js formatLog writes the digits between the decades of a log
	# axis at 0.75 and "10" at 1.25 times the tick font. All labels of such an
	# axis get the font of the other axis; axes with decades only keep 1.25,
	# which the finalizer allows for (`_AXES_LOG_DECADE_FONT`).
	log_decade_size = raw"""+p+"</sup>"),t.fontSize*=1.25):""" => raw"""+p+"</sup>"),l==="D"||(t.fontSize*=1.25)):""",
	log_digit_size = raw"""String(Math.round(Math.pow(10,Sa.mod(o,1)))),t.fontSize*=.75;else throw""" =>
		raw"""String(Math.round(Math.pow(10,Sa.mod(o,1))));else throw""",
	# It also moves "10" down and away from the "9" beside it. The label stays
	# in its row where the two have room (a character is about 0.55 em wide).
	log_decade_row = raw"""if(e.dtick==="D1"){var v=String(t.text).charAt(0);""" =>
		raw"""if(e.dtick==="D1"&&e._id.charAt(0)==="x"&&.0458*Math.abs(e._m)<.3*t.fontSize*(1+String(t.text).replace(/<[^>]*>/g,"").length)){var v=String(t.text).charAt(0);""",
	# parcoords/axisbrush.js: the magenta bar of a selected range is a dashed line whose
	# first dash has no length. PDF viewers draw that dash as a hairline at the foot of
	# every axis. The pattern starts just behind it and does not repeat on the line.
	brush_foot = raw"""function EK(e){e.attr("stroke-dasharray",mir)}""" =>
		raw"""function EK(e){e.attr("stroke-dashoffset",.01).attr("stroke-dasharray",mir)}""",
	brush_top = raw"""return"0,"+e.height""" => raw"""return"0,"+(e.height+1)""",
	# parcoords/lines.js draws 5000 lines per animation frame. An image is taken after
	# the first one and showed no line past the 5000th, or a random part of the rest.
	# They are drawn at once, as plotly.js does while an axis is dragged.
	parcoords_lines = raw"""var q=y?u.lines.blockLineCount:h;""" => raw"""var q=h;""",
	# sankey/render.js moves a diagram to its final size (known once the margins
	# hold the title) in an animation of half a second: an image showed the nodes
	# and links on their way. A static drawing is put in place at once.
	sankey_frame = raw"""u.transition().ease(Nn.ease).duration(Nn.duration).attr("transform",srt)""" =>
		raw"""(n?u:u.transition().ease(Nn.ease).duration(Nn.duration)).attr("transform",srt)""",
	sankey_nodes = raw"""v.transition().ease(Nn.ease).duration(Nn.duration).call(Fre)""" =>
		raw"""(n?v:v.transition().ease(Nn.ease).duration(Nn.duration)).call(Fre)""",
	sankey_node_size = raw"""g.transition().ease(Nn.ease).duration(Nn.duration).call(ort)""" =>
		raw"""(n?g:g.transition().ease(Nn.ease).duration(Nn.duration)).call(ort)""",
	# bar/cross_trace_calc.js puts the ticks on the positions of the bars. The
	# position of a bar with an `offset` is not where it stands: the bins 0..1, 1..2,
	# ... got the ticks 0.5, 1.5, ... instead of their edges.
	offset_ticks = raw"""AA.minDtick(e,t.minDiff,t.distinctPositions[0],r);""" =>
		raw"""AA.minDtick(e,t.minDiff,t.distinctPositions[0],r&&!i.every(function(q){return q[0].trace.offset!==void 0}));""",
	# A text outside its bar stands beyond the error bar, not on it, and the
	# axis keeps the room for it there.
	bar_text_error = raw"""Y=ZLt(n,o,s,l,H,{""" =>
		raw"""Y=(function(){var _e=(b?p:d).c2p(A[(b?"x":"y")+(A.s<0?"s":"h")],!0);_e!=null&&isFinite(_e)&&(b?o=_e:l=_e)}(),ZLt)(n,o,s,l,H,{""",
	bar_text_error_room = raw"""y7t.extendFlat({tozero:g.opts.tozero},{padded:!0})""" =>
		raw"""y7t.extendFlat({tozero:g.opts.tozero,ppadplus:g.opts.ppadplus,ppadminus:g.opts.ppadminus},{padded:!0})""",
	# bar/layout_defaults.js chooses one bar gap for the whole figure, 0 as soon as
	# one subplot has a histogram: the bars of a bar chart beside it touched. The
	# same rule is applied to each subplot, unless the figure sets `bargap`.
	bar_gap = raw"""gap:a.bargap,groupgap:a.bargroupgap};wG(e,r,i,l,p)""" =>
		raw"""gap:(function(){var y=e.layout||{},v=(y.template||{}).layout||{};if(y.bargap!=null||v.bargap!=null)return a.bargap;var g=l.concat(s);return g.some(function(m){var _=m[0].trace;return _.type==="histogram"&&(_.orientation==="h"?i:r).type!=="category"})&&!(a.barmode==="group"&&g.length>1)?0:.2})(),groupgap:a.bargroupgap};wG(e,r,i,l,p)""",
	# heatmap/plot.js rounds the size of the drawn image to whole pixels, and a
	# field ended up to half a pixel before its frame when the plot area is not a
	# whole number of pixels wide (journal widths, equal aspect).
	heatmap_size = raw"""St.attr({height:F,width:R,x:A,y:k,"xlink:href":Z.toDataURL("image/png")})""" =>
		raw"""St.attr({height:M-k,width:T-A,x:A,y:k,"xlink:href":Z.toDataURL("image/png")})""",
	# heatmap/plot.js fits the text of the cells by its number of characters and
	# counted those of the tags: "S<sub>11</sub>" was drawn at a third of its size.
	heatmap_text_size = raw"""for(L=0;L<Ke;L++)at=Math.max(at,He[L].length);st.push(""" =>
		raw"""for(L=0;L<Ke;L++)at=Math.max(at,He[L].replace(/<[^<>]*>/g,"").replace(/&#?\w+;/g,"x").length);st.push(""",
	# plotly.js limits the height of a legend (half the figure, or the plot
	# area beside it) and lets the reader scroll. An image cannot be scrolled:
	# the entries past the limit were missing from it without a word. There the
	# legend is drawn whole, unless it has a `maxheight` of its own.
	static_legend = raw"""A||(A=T?.5:1);let y=T?n.height:s.h;""" =>
		raw"""A||(A=e._context.staticPlot?1/0:T?.5:1);let y=T?n.height:s.h;""",
	# plots.js doAutoMargin caps the paper-coordinate pushes, then adds the
	# space reserved by container-coordinate legends. The two can consume more
	# than the whole plot: at :aps width 325, MathJax and several legends left
	# l=216 and r=120. The reserved space is charged against the same budget,
	# and the reservations are capped when no space for the pushes is left.
	auto_margin_reserve = raw"""V=Math.max(0,r-J),Y=Math.max(0,i-U);if(V){var G=(l+u)/V;""" =>
		raw"""V=Math.max(0,r-J),Y=Math.max(0,i-U);var _psReservedW=o.l+o.r,_psReservedH=o.t+o.b;if(_psReservedW>0)if(_psReservedW>=V){o.l*=V/_psReservedW;o.r*=V/_psReservedW;l=u=V=0}else V-=_psReservedW;if(_psReservedH>0)if(_psReservedH>=Y){o.t*=Y/_psReservedH;o.b*=Y/_psReservedH;f=c=Y=0}else Y-=_psReservedH;if(V){var G=(l+u)/V;""",
	# plotly.js leaves a place out whose name it does not know and says so in
	# the console only. The export warns about it (`_note_export`).
	unknown_country = raw"""y2.log("Unrecognized country name: "+e+".")""" =>
		raw"""(window.__plotlysupplyUnknownPlaces||(window.__plotlysupplyUnknownPlaces=new Map)).set(e,"country names")""",
	unknown_state = raw"""y2.log("Unrecognized US location: "+e+".")""" =>
		raw"""(window.__plotlysupplyUnknownPlaces||(window.__plotlysupplyUnknownPlaces=new Map)).set(e,"USA-states")""",
	# The same for a place it has no outline of on this map (an ISO-3 code, a small
	# state) and an id the user's GeoJSON does not have. Looking the code up as a name
	# records one that is no country at all as unknown.
	missing_outline = raw"""y2.log(`Location with id ${i} does not have a matching topojson feature at this resolution.`)""" =>
		raw"""(window.__plotlysupplyUnknownPlaces||(window.__plotlysupplyUnknownPlaces=new Map)).set(t,"outline"),e==="ISO-3"&&RQt["country names"](t)""",
	missing_feature = raw"""y2.log(["Location *"+u+"*","does not have a matching feature with id-key","*"+t.featureidkey+"*."].join(" "))""" =>
		raw"""(window.__plotlysupplyUnknownPlaces||(window.__plotlysupplyUnknownPlaces=new Map)).set(u,"geojson-id")""",
	# legend/draw.js places a legend before the final axis constraints and
	# automargins settle. Before plot_api.js emits the settled afterplot event,
	# a legend placed against an equal-aspect box moves to the drawn one.
	legend_axes = raw"""function xA(e){var t=e._fullLayout;t._redrawFromAutoMarginCount?t._redrawFromAutoMarginCount--:e.emit("plotly_afterplot")}""" =>
		raw"""function xA(e){var t=e._fullLayout;
if(t._redrawFromAutoMarginCount){t._redrawFromAutoMarginCount--;return}
Object.keys(t.meta&&t.meta["plotlysupply:boxes"]||{}).forEach(function(id){
  var legend=/^legend\d*$/.test(id)&&t.showlegend&&t[id];
  if(!legend||legend.xref!=="paper"||legend.yref!=="paper")return;
  var moved=(""" * _PLACE_ON_BOX_JS * raw""")(t,id,legend.x,legend.y);
  var group=t._infolayer.select("g."+id);
  if(!moved||group.empty())return;
  var h=legend.xanchor==="right"?1:(legend.xanchor==="center"?.5:0);
  var v=legend.yanchor==="bottom"?1:(legend.yanchor==="middle"?.5:0);
  var left=t._size.l+legend.x*t._size.w+moved[0]-h*legend._width;
  var top=t._size.t+(1-legend.y)*t._size.h+moved[1]-v*legend._effHeight;
  if(!isFinite(left)||!isFinite(top))return;
  if(t.margin.autoexpand){
    left=Math.max(0,Math.min(left,t.width-legend._width));
    top=Math.max(0,Math.min(top,t.height-legend._effHeight));
  }
  group.attr("transform","translate("+left+","+top+")");
});
e.emit("plotly_afterplot")}""",
	# Plotly.toImage (savefig svg/png/jpeg/tiff, `to_image`, `download_image` and
	# the modebar's camera button) captures a copy of the figure that it draws
	# in a hidden div. Its subplot layers are settled
	# (`_SETTLE_SUBPLOT_LAYERS_JS`) after the colorbar redraw and the WebGL
	# delay, just before the capture; after a redraw both are repeated. A copy
	# that stays misplaced is removed and the toImage promise rejects.
	# `full-json` captures no drawing and is left as is.
	to_image_settle = raw"""sge.newPlot(v,r,g,m).then(_).then(b).then(w)""" => raw"""sge.newPlot(v,r,g,m).then(_).then(b).then(function(){
if("full-json"===u)return null;
return(""" * _SETTLE_SUBPLOT_LAYERS_JS * raw""")(v,sge).then(function(redraws){if(redraws){_();return b()}}).catch(function(err){
try{sge.purge(v)}catch(e2){}
if(v.parentNode)v.parentNode.removeChild(v);
throw err})}).then(w)""",
	# On screen: pages that set `window.__plotlysupplyRealignLayers = true` (the
	# live window, saved HTML) end every `_doPlot` by running `layoutStyles`
	# again when a data layer is misplaced. With the pushed margins applied it
	# moves every layer, clip, background and axis line to the axes' offsets and
	# leaves the margins as they are, so later edits, legend toggles and resizes
	# still push them (`autoexpand` stays on). That is what a `layoutstyle`
	# relayout (`plot_bgcolor`) runs; `Plotly.react` with the same figure runs
	# nothing and `Plots.resize` returns early for a figure with a size
	# (measured: the layers stayed 1 px off). Every redraw is checked, also those
	# an auto-margin push starts, which emit no `plotly_afterplot`. The export
	# window does not opt in and Plotly.toImage's copy (`_exportedPlot`) is
	# skipped: exports keep their settle step. Both paths perform the
	# clipped-label check. The extra draw uses a private layout with an explicit
	# angle, so it cannot repeat. Plotly reads it synchronously in
	# supplyDefaults. The user's layout is restored for subsequent edits and
	# resizes. The draw counts like a margin redraw, so it emits only one
	# afterplot event.
	realign_layers = raw"""Pa.reselect,Pa.doAutoMargin,Pa.previousPromises);var A=pi.syncOrAsync(x,e)""" => raw"""Pa.reselect,Pa.doAutoMargin,Pa.previousPromises,function(gd){
var fit=(""" * _FIT_CLIPPED_CATEGORIES_JS * raw""")(gd);
if(fit){
  var saved=gd.layout,full=gd._fullLayout;
  full._redrawFromAutoMarginCount=(full._redrawFromAutoMarginCount||0)+1;
  gd.layout=fit;
  try{return Cn._doPlot(gd)}finally{gd.layout=saved}
}
if(typeof window==="undefined"||window.__plotlysupplyRealignLayers!==true||gd._context._exportedPlot)return;
if((""" * _SUBPLOT_LAYERS_MISPLACED_JS * raw""")(gd).length)return mo.layoutStyles(gd)});var A=pi.syncOrAsync(x,e)""",
)

# `stamp` is the (size, mtime) of the four files the asset depends on (source,
# source LICENSE, patched copy, copied LICENSE) as of the last full integrity
# check; `script` memoises the inline `<script>` text of the HTML export for
# that stamp. A call whose files still carry the stamp skips the read, hash and
# regex work (about 90 ms for the 4.8 MB text); a changed stamp falls back to
# the full digest check.
mutable struct _PlotlyJSCompatAsset
	source::String
	directory::String
	path::String
	digest::String
	stamp::Vector{Tuple{Int64,Float64}}
	script::Union{Nothing,String}
end
_PlotlyJSCompatAsset(source, directory, path, digest) =
	_PlotlyJSCompatAsset(source, directory, path, digest, Tuple{Int64,Float64}[], nothing)

function _plotlyjs_stamp(paths)
	stamp = Tuple{Int64,Float64}[]
	for path in paths
		st = stat(path)
		push!(stamp, (Int64(st.size), Float64(st.mtime)))
	end
	return stamp
end
_plotlyjs_asset_files(asset::_PlotlyJSCompatAsset) =
	(asset.source, joinpath(dirname(asset.source), "LICENSE"), asset.path, joinpath(asset.directory, "LICENSE"))

mutable struct _PlotlyJSCompatAssetState
	lock::ReentrantLock
	asset::Union{Nothing,_PlotlyJSCompatAsset}
	unpublished::Set{String}
	atexit_registered::Bool
end
_PlotlyJSCompatAssetState() =
	_PlotlyJSCompatAssetState(ReentrantLock(), nothing, Set{String}(), false)
const _PLOTLYJS_COMPAT_ASSET_STATE = _PlotlyJSCompatAssetState()

_plotlyjs_text_digest(text::AbstractString) = bytes2hex(SHA.sha256(IOBuffer(text)))
_plotlyjs_file_digest(path::AbstractString) =
	open(io -> bytes2hex(SHA.sha256(io)), path)
_remove_plotlyjs_compat_directory(path) = rm(path; recursive = true, force = true)

function _patch_plotlyjs(source::AbstractString)
	# Each seam is searched once and the result put together from the places
	# found, so nothing else can change (0.1 s; counting and replacing them
	# separately took 0.4 s of the first export).
	places = map(collect(pairs(_PLOTLYJS_PATCHES))) do (name, (seam, replacement))
		at = findfirst(seam, source)
		found = at === nothing ? 0 : findnext(seam, source, nextind(source, first(at))) === nothing ? 1 : 2
		found == 1 || error("Plotly.js patch `$name`: its seam must occur exactly once in the bundle, found $(found == 2 ? "several" : "none")")
		(name, at, replacement)
	end
	sort!(places; by = place -> first(place[2]))
	out = IOBuffer(; sizehint = ncodeunits(source) + sum(place -> ncodeunits(place[3]), places))
	from, before = firstindex(source), nothing
	for (name, at, replacement) in places
		first(at) >= from || error("Plotly.js patches `$before` and `$name`: their seams overlap")
		write(out, SubString(source, from, prevind(source, first(at))), replacement)
		from, before = nextind(source, last(at)), name
	end
	write(out, SubString(source, from))
	return String(take!(out))
end

function _cleanup_plotlyjs_compat_asset!(
	state::_PlotlyJSCompatAssetState = _PLOTLYJS_COMPAT_ASSET_STATE;
	remove_directory = _remove_plotlyjs_compat_directory,
)
	lock(state.lock) do
		if state.asset !== nothing
			remove_directory(state.asset.directory)
			state.asset = nothing
		end
		for directory in collect(state.unpublished)
			remove_directory(directory)
			delete!(state.unpublished, directory)
		end
	end
	return nothing
end

function _register_plotlyjs_compat_cleanup!(state::_PlotlyJSCompatAssetState)
	state === _PLOTLYJS_COMPAT_ASSET_STATE || return
	state.atexit_registered && return
	atexit() do
		try
			_cleanup_plotlyjs_compat_asset!(state)
		catch err
			@warn "Failed to remove the owned Plotly.js compatibility asset." exception = (err, catch_backtrace())
		end
	end
	state.atexit_registered = true
	return nothing
end

function _plotlyjs_render_asset_path(;
	state::_PlotlyJSCompatAssetState = _PLOTLYJS_COMPAT_ASSET_STATE,
	source_path::AbstractString = _plotlyjs_asset_path(),
	cache_parent::AbstractString = tempdir(),
	write_file = write,
	remove_directory = _remove_plotlyjs_compat_directory,
)
	lock(state.lock) do
		if state.asset !== nothing
			asset = state.asset
			asset.source == abspath(source_path) || error("Plotly.js compatibility source changed")
			isempty(asset.stamp) || _plotlyjs_stamp(_plotlyjs_asset_files(asset)) == asset.stamp &&
				return asset.path
		end
		source = read(source_path, String)
		_plotlyjs_text_digest(source) == _PLOTLYJS_SOURCE_SHA256 ||
			error("The Plotly.js bundle is not the one PlotlySupply patches (version $(_PLOTLYJS_VERSION))")
		license_path = joinpath(dirname(source_path), "LICENSE")
		license = read(license_path, String)
		_plotlyjs_text_digest(license) == _PLOTLYJS_LICENSE_SHA256 ||
			error("The Plotly.js license file is not the one of version $(_PLOTLYJS_VERSION)")
		if state.asset !== nothing && !all(isfile, _plotlyjs_asset_files(state.asset))
			# The asset is a cache derived from the read-only artifact: when a
			# temp cleaner (macOS, systemd-tmpfiles, an HPC scratch purge) has
			# removed it, it is rebuilt below instead of failing every later
			# window and export of the session.
			remove_directory(state.asset.directory)
			state.asset = nothing
		end
		if state.asset !== nothing
			asset = state.asset
			asset.source == abspath(source_path) || error("Plotly.js compatibility source changed")
			_plotlyjs_file_digest(asset.path) == asset.digest ||
				error("The owned Plotly.js compatibility asset changed")
			_plotlyjs_file_digest(joinpath(asset.directory, "LICENSE")) == _PLOTLYJS_LICENSE_SHA256 ||
				error("The owned Plotly.js compatibility license changed")
			asset.stamp = _plotlyjs_stamp(_plotlyjs_asset_files(asset))
			asset.script = nothing
			return asset.path
		end
		patched = _patch_plotlyjs(source)
		digest = _plotlyjs_text_digest(patched)
		_register_plotlyjs_compat_cleanup!(state)
		directory = mktempdir(cache_parent; prefix = "plotlysupply-render-", cleanup = false)
		push!(state.unpublished, directory)
		try
			staged = joinpath(directory, "plotly.part")
			staged_license = joinpath(directory, "LICENSE.part")
			write_file(staged, patched)
			write_file(staged_license, license)
			_plotlyjs_file_digest(staged) == digest || error("Incomplete Plotly.js compatibility write")
			_plotlyjs_file_digest(staged_license) == _PLOTLYJS_LICENSE_SHA256 || error("Incomplete Plotly.js license write")
			path = joinpath(directory, "plotly.min.js")
			Base.Filesystem.rename(staged, path)
			Base.Filesystem.rename(staged_license, joinpath(directory, "LICENSE"))
			asset = _PlotlyJSCompatAsset(abspath(source_path), directory, path, digest)
			asset.stamp = _plotlyjs_stamp(_plotlyjs_asset_files(asset))
			state.asset = asset
			delete!(state.unpublished, directory)
			return path
		catch
			try
				remove_directory(directory)
				delete!(state.unpublished, directory)
			catch cleanup_error
				@warn "Failed to remove an unpublished Plotly.js compatibility asset." directory exception = (cleanup_error, catch_backtrace())
			end
			rethrow()
		end
	end
end

_plotlyjs_render_asset_uri() = _file_uri(_plotlyjs_render_asset_path())

# The `<script>` element that carries Plotly.js `source` inline, preceded by its
# license notice as a comment.
function _plotlyjs_inline_script(source::AbstractString, license::AbstractString)
	occursin(r"</script"i, source) && error("Plotly.js contains a closing-script token and cannot be inlined")
	occursin("*/", license) && error("Plotly.js license cannot be placed in the inline notice")
	return "<script type=\"text/javascript\">\n/*\n" * license * "\n*/\n" * source * "\n</script>"
end

# The inline `<script>` of the compatibility-patched Plotly.js that desktop
# plots and image exports render with (HTML export embeds it instead of
# loading Plotly.js from the CDN, so a saved file draws exactly like them).
# The text is memoised on the asset (one 4.8 MB string per session) and rebuilt
# when the integrity check saw a changed stamp.
function _compatible_plotlyjs_inline_script(; state::_PlotlyJSCompatAssetState = _PLOTLYJS_COMPAT_ASSET_STATE)
	path = _plotlyjs_render_asset_path(; state)
	lock(state.lock) do
		asset = state.asset
		asset === nothing && error("The Plotly.js compatibility asset is not available")
		script = asset.script
		if script === nothing || asset.path != path
			script = _plotlyjs_inline_script(read(path, String), read(joinpath(dirname(path), "LICENSE"), String))
			asset.script = script
		end
		return script
	end
end
