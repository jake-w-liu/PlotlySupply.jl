import SHA

const _PLOTLYJS_MATH_FONT_SOURCE_SHA256 =
	"6d21266ce1bd7d9e5ab4e115989c70c20de0382fd973a8f26ab58619eba4d603"
const _PLOTLYJS_LICENSE_SHA256 =
	"67a26cf80f03ff388f26945dfc1f6caed1a0746ff43871190339b3aee49b94bb"
const _PLOTLYJS_MATH_FONT_SEAM =
	raw""".attr({"pointer-events":"none","data-unformatted":S,"data-math":"Y"});l.node()"""
const _PLOTLYJS_MATH_FONT_REPLACEMENT =
	raw""".attr({"pointer-events":"none","data-unformatted":S,"data-math":"Y"}).style({"font-family":t.node().style.fontFamily,"font-size":r+"px"});l.node()"""
# plotly.js reads a label's font size with parseInt before typesetting it, so
# a fractional size (8 pt = 10.667 px, every journal preset) typeset the math
# at 10 px while the plain labels beside it stay at 10.667 px (L9). The size
# is read whole.
const _PLOTLYJS_MATH_SIZE_SEAM =
	raw"""var r=parseInt(t.node().style.fontSize,10),o={fontSize:r}"""
const _PLOTLYJS_MATH_SIZE_REPLACEMENT =
	raw"""var r=parseFloat(t.node().style.fontSize),o={fontSize:r}"""
# legend.js computeTextDimensions measures and places the legend title's
# MathJax group with `scrollbox.select("g[class*=math-group]")`, which finds
# the group of the first math ENTRY when one comes earlier in the scroll box
# (tm-legend-math-title-clip, measured: the title group kept no transform and
# drew 8.3 px above the legend box, and the title height was the entry's).
# The title reads its own group (class "<legend id>titletext-math-group").
const _PLOTLYJS_LEGEND_TITLE_MATH_SEAM =
	raw"""var a=t.select("g[class*=math-group]"),o=a.node(),s=P(r);"""
const _PLOTLYJS_LEGEND_TITLE_MATH_REPLACEMENT =
	raw"""var a=t.select(n===b?"g[class*=titletext-math-group]":"g[class*=math-group]"),o=a.node(),s=P(r);"""
# plotly.js counts the lines of an axis title by its `<br>` tags only: in
# the automargin room (axes.js approxTitleDepth) and in the title's distance
# from the axis (drawTitle). A math title of several rows (`mathtext` writes
# them as one MathJax array, rows split by `\\`) got the room of one line,
# and its svg, which convertToTspans centres on the title's anchor, grew
# half its extra rows towards the tick labels (tm-twoline-math-axis-title,
# measured: the plot area kept its size for 2 and 3 rows and the x title
# drew 1.7 px into the tick labels under :ieee). Each extra row of a
# `$...$` title gets 1.6 em of room, and the title's anchor moves away from
# the axis by half of it: the svg of 2 and 3 rows measured 1.50 and 1.55 em
# per extra row under :ieee (Times), 1.86 and 1.64 em under :default.
const _PLOTLYJS_AXIS_TITLE_ROOM_SEAM =
	raw"""function St(t){var e=t.title.font.size,r=(t.title.text.match(c.BR_TAG_ALL)||[]).length;return t.title.hasOwnProperty("standoff")?e*(q+r*H):r?e*(r+1)*H:e}"""
const _PLOTLYJS_AXIS_TITLE_ROOM_REPLACEMENT =
	raw"""function St(t){var e=t.title.font.size,r=(t.title.text.match(c.BR_TAG_ALL)||[]).length,_m=/^\$[\s\S]*\$$/.test(t.title.text)?(t.title.text.match(/\\\\/g)||[]).length:0;return _m*1.6*e+(t.title.hasOwnProperty("standoff")?e*(q+r*H):r?e*(r+1)*H:e)}"""
const _PLOTLYJS_AXIS_TITLE_SHIFT_SEAM =
	raw"""}var p,d,m,g,y=Z.getPxPosition(t,e);"""
const _PLOTLYJS_AXIS_TITLE_SHIFT_REPLACEMENT =
	raw"""}/^\$[\s\S]*\$$/.test(e.title.text)&&(r+=(e.title.text.match(/\\\\/g)||[]).length*.8*o);var p,d,m,g,y=Z.getPxPosition(t,e);"""
# Keep XMLSerializer's attribute quotes and retire the old quote placeholders.
const _PLOTLYJS_SVG_QUOTE_TRANSFORMS = (
	raw"""var e=this.style.fontFamily;e&&-1!==e.indexOf('"')&&t.style("font-family",e.replace(l,c));var r=this.style.fontWeight;""" =>
		raw"""var r=this.style.fontWeight;""",
	raw"""p.selectAll(".gradient_filled,.pattern_filled").each((function(){var t=n.select(this),e=this.style.fill;e&&-1!==e.indexOf("url(")&&t.style("fill",e.replace(l,c));var r=this.style.stroke;r&&-1!==r.indexOf("url(")&&t.style("stroke",r.replace(l,c))})),"pdf"!==e&&"eps"!==e""" =>
		raw""""pdf"!==e&&"eps"!==e""",
	raw"""return"&lt;"===t?"&#60;":"&rt;"===t?"&#62;":""" =>
		raw"""return"&quot;"===t?t:"&lt;"===t?"&#60;":"&rt;"===t?"&#62;":""",
	raw""".replace(u,"'"),i.isIE()&&(w=(w=(w=w.replace(/"/gi,"'"))""" =>
		raw""",i.isIE()&&(w=(w=(w=w.replace(/"/gi,"'"))""",
)
# gl-axes3d pushes scene tick labels and axis titles out of the box by the
# constants tickPad = 18 and labelPad = 30 that no layout attribute reaches.
# A scene reads its own pair from `layout.meta["plotlysupply:gl3d"][scene id]`
# (written by PlotlySupply's 3-D framing, src/sci/scene3d.jl) and keeps the
# constants without it.
const _PLOTLYJS_GL3D_PAD_SEAM =
	raw"""o.prototype.merge=function(t,e){for(var r=this,o=0;o<3;++o){var s=e[a[o]];s.visible?("""
const _PLOTLYJS_GL3D_PAD_REPLACEMENT =
	raw"""o.prototype.merge=function(t,e){var _g=t.meta&&t.meta["plotlysupply:gl3d"],_h=_g&&e._scene&&_g[e._scene.id];for(var r=this,o=0;o<3;++o){var s=e[a[o]];_h&&_h.length>=2&&isFinite(_h[0])&&isFinite(_h[1])&&_h[0]>=0&&_h[1]>=0&&(r.tickPad[o]=+_h[0],r.labelPad[o]=+_h[1]);s.visible?("""
# Power-format tick labels (D21, vm-powerfmt). plotly.js takes the common
# exponent of a linear axis from the larger END of its range (axes.js
# autoTickRound), so ticks 2000 ... 8000 on a range that ends at 1.04e4 read
# "0.2×10^4" ... "0.8×10^4", and a tick below the largest tick's decade
# (5000 next to 15000) reads "0.5×10^4". A journal figure never prints a
# mantissa below 1. (a) The exponent of a linear axis (colorbars included)
# is taken from its largest tick inside the range (the range end when no
# tick lies inside), so 2000 ... 8000 print plainly, as matplotlib does.
# (b) Under exponentformat = "power" every tick label that carries an
# exponent is written with its own decade, so its mantissa is in [1, 10):
# "5×10^3", "1×10^4", "1.5×10^4". Hover labels and the other formats keep
# plotly's text.
const _PLOTLYJS_POWER_EXPONENT_SEAM =
	raw"""var l=Math.max(Math.abs(s[0]),Math.abs(s[1])),c=Math.floor(Math.log(l)/Math.LN10+.01),u=void 0===t.minexponent?3:t.minexponent;"""
const _PLOTLYJS_POWER_EXPONENT_REPLACEMENT =
	raw"""var l=Math.max(Math.abs(s[0]),Math.abs(s[1]));if("linear"===t.type&&i(e)&&e>0&&isFinite(s[0])&&isFinite(s[1])){var _p0=i(t.tick0)?+t.tick0:0,_pa=_p0+Math.ceil((Math.min(s[0],s[1])-_p0)/e-1e-9)*e,_pb=_p0+Math.floor((Math.max(s[0],s[1])-_p0)/e+1e-9)*e,_pm=Math.max(Math.abs(_pa),Math.abs(_pb));_pa<=_pb&&_pm>0&&isFinite(_pm)&&(l=_pm)}var c=Math.floor(Math.log(l)/Math.LN10+.01),u=void 0===t.minexponent?3:t.minexponent;"""
const _PLOTLYJS_POWER_MANTISSA_SEAM =
	raw"""if(t+=d,c&&(t*=Math.pow(10,-c),o+=c),0===o)"""
const _PLOTLYJS_POWER_MANTISSA_REPLACEMENT =
	raw"""if(t+=d,c&&"power"===l&&!n&&t>0&&isFinite(t)&&(c=Math.min(c,Math.floor(Math.log(t)/Math.LN10+1e-9))),c&&(t*=Math.pow(10,-c),o+=c),0===o)"""
# apia-11: text and hover templates ("%{z:.2f}" in plot_matrix cells) format
# numbers through the figure's d3 locale, whose minus sign is the ASCII
# hyphen in plotly.js' d3-format 1.4, while plotly's own tick and colorbar
# labels print U+2212. The locale's minus is U+2212 unless the locale gives
# one, so every number of a figure is written with the same glyph.
const _PLOTLYJS_LOCALE_MINUS_SEAM =
	raw"""s._d3locale=function(t,e){return t.decimal=e.charAt(0),t.thousands=e.charAt(1),{numberFormat:"""
const _PLOTLYJS_LOCALE_MINUS_REPLACEMENT =
	raw"""s._d3locale=function(t,e){return t.decimal=e.charAt(0),t.thousands=e.charAt(1),void 0===t.minus&&(t.minus="−"),{numberFormat:"""
# V4 (lead visual review): plotly.js counts a layout shape in the autorange of
# a data axis without padding (shapes/calc_autorange.js), so a reference line
# (hline!/vline!, any line spanning its cell: drawn from 0 to 1 of the other
# axis's domain or the paper) below the data lands on the frame, where it
# cannot be seen (gallery log_bars (b): the 0.8 floor on the bottom spine).
# Such a line is padded like data, as matplotlib's axhline/axvline, which
# join the data limits before the margins are added; a range the user fixes
# is never changed.
# D26: a line at a sticky edge of the data (an edge plotly.js does not pad: a
# bar or histogram baseline, the base of a `fill = "tozeroy"` area, a field's
# brick edge) is not padded beyond it either, so `hline!(f, 0)` on positive
# bars keeps the axis starting at 0 with the bars on the spine
# (`_psStick`: an extreme of the line that equals an unpadded extreme of a
# visible trace on the same axis loses its padding). A line beyond the data
# keeps the padding.
const _PLOTLYJS_SHAPE_PAD_SEAM =
	raw"""function s(t){return c(t.line.width,t.xsizemode,t.x0,t.x1,t.path,!1)}function l(t){return c(t.line.width,t.ysizemode,t.y0,t.y1,t.path,!0)}"""
const _PLOTLYJS_SHAPE_PAD_REPLACEMENT =
	raw"""function s(t){var _s=c(t.line.width,t.xsizemode,t.x0,t.x1,t.path,!1);return"line"===t.type&&"scaled"===t.xsizemode&&t.x0===t.x1&&/(domain|paper)$/.test(String(t.yref))&&(_s.padded=!0),_s}function l(t){var _s=c(t.line.width,t.ysizemode,t.y0,t.y1,t.path,!0);return"line"===t.type&&"scaled"===t.ysizemode&&t.y0===t.y1&&/(domain|paper)$/.test(String(t.xref))&&(_s.padded=!0),_s}function _psStick(t,e,r){if(!r||!r.opts||!r.opts.padded)return r;var n=t._fullData||[],i=e._traceIndices||[],a=e._id,o=function(t){for(var e=0;e<i.length;e++){var r=n[i[e]];if(r&&!0===r.visible){var o=(r._extremes||{})[a];if(o)for(var s=[o.min||[],o.max||[]],l=0;l<2;l++)for(var c=0;c<s[l].length;c++){var u=s[l][c];if(u.val===t&&!u.pad&&!u.extrapad)return!0}}}return!1};return[r.min,r.max].forEach((function(t){t.forEach((function(t){o(t.val)&&(t.pad=0,t.extrapad=!1)}))})),r}"""
const _PLOTLYJS_SHAPE_STICK_SEAM =
	raw""""paper"!==f.xref&&"domain"!==p&&(h=u(c=i.getFromId(t,f.xref),f,a.paramIsX))&&(f._extremes[c._id]=i.findExtremes(c,h,s(f))),"paper"!==f.yref&&"domain"!==d&&(h=u(c=i.getFromId(t,f.yref),f,a.paramIsY))&&(f._extremes[c._id]=i.findExtremes(c,h,l(f)))"""
const _PLOTLYJS_SHAPE_STICK_REPLACEMENT =
	raw""""paper"!==f.xref&&"domain"!==p&&(h=u(c=i.getFromId(t,f.xref),f,a.paramIsX))&&(f._extremes[c._id]=_psStick(t,c,i.findExtremes(c,h,s(f)))),"paper"!==f.yref&&"domain"!==d&&(h=u(c=i.getFromId(t,f.yref),f,a.paramIsY))&&(f._extremes[c._id]=_psStick(t,c,i.findExtremes(c,h,l(f))))"""
# D24 (axis-title gap, src/sci/axes.jl `_axes_title_gap_updates!`): an axis
# whose `title.standoff` is the one recorded in
# `layout.meta["plotlysupply:titlegap"]` (axis name => [standoff, gap px])
# asks for its title box to sit exactly `gap` px beyond the union of its tick
# label boxes. plotly.js places a title by formula (baseline or centre line
# `standoff` px past the labels' depth), so the box gap depends on the font,
# the side and, for MathJax, on the expression; it then only pushes a title
# out of the labels it overlaps (`titles.draw` avoid, scootTitle). The first
# seam hands the recorded gap to the title's avoid options; the second
# measures, once the title is drawn, the rendered boxes of the title and of
# every tick label (getBoundingClientRect, scaled to layout px: Drawing.bBox
# measures a detached clone, which misses a MathJax title's glyph sizes by up
# to 3 px) and moves the title to the gap, nearer or further, never beyond
# the paper (its `maxShift`). Every other title is placed as before.
const _PLOTLYJS_TITLE_GAP_SEAM =
	raw"""e.title.hasOwnProperty("standoff")&&(g.pad=0)}return e._titleStandoff=r,u.draw"""
const _PLOTLYJS_TITLE_GAP_REPLACEMENT =
	raw"""e.title.hasOwnProperty("standoff")&&(g.pad=0);var _G=n.meta&&n.meta["plotlysupply:titlegap"],_g=_G&&_G[e._name];Array.isArray(_g)&&_g[0]===e.title.standoff&&"number"==typeof _g[1]&&isFinite(_g[1])&&(g.gap=_g[1])}return e._titleStandoff=r,u.draw"""
const _PLOTLYJS_TITLE_SCOOT_SEAM =
	raw"""T=b.maxShift||u*(w[b.side]-f[b.side]),k=0;if(T<0)k=T;else{var A=b.offsetLeft||0,M=b.offsetTop||0;f.left-=A,f.right-=A,f.top-=M,f.bottom-=M,b.selection.each((function(){var t=c.bBox(this);s.bBoxIntersect(f,t,h)&&(k=Math.max(k,u*(t[b.side]-f[o])+h))})),k=Math.min(T,k),y._titleScoot=Math.abs(k)}if(k>0||T<0){"""
const _PLOTLYJS_TITLE_SCOOT_REPLACEMENT =
	raw"""T,k=0;if(i(b.gap)){var _r=a.node().getBoundingClientRect(),_p=g._paper.node().getBoundingClientRect(),_q=_p.width>0?g.width/_p.width:1,_f={left:(_r.left-_p.left)*_q,right:(_r.right-_p.left)*_q,top:(_r.top-_p.top)*_q,bottom:(_r.bottom-_p.top)*_q},_k=-1/0;T=b.maxShift||u*(w[b.side]-_f[b.side]),b.selection.each((function(){var t=this.getBoundingClientRect();t.width>0&&t.height>0&&(_k=Math.max(_k,u*(t[b.side]-_r[o])))})),k=isFinite(_k)?Math.min(T,_k*_q+b.gap):0,y._titleScoot=Math.max(k,0)}else if((T=b.maxShift||u*(w[b.side]-f[b.side]))<0)k=T;else{var A=b.offsetLeft||0,M=b.offsetTop||0;f.left-=A,f.right-=A,f.top-=M,f.bottom-=M,b.selection.each((function(){var t=c.bBox(this);s.bBoxIntersect(f,t,h)&&(k=Math.max(k,u*(t[b.side]-f[o])+h))})),k=Math.min(T,k),y._titleScoot=Math.abs(k)}if(0!==k){"""
# numerics-03: a contour drawn with `colornorm = :log` is computed on log10
# of the data, so plotly.js labelled its lines with log10 values ("0", "−1",
# "−1.30103" for the levels 1, 0.1, 0.05). A contour trace whose `meta`
# carries `plotlysupply_loglabels` (src/api.jl `_contour_add!`) is labelled
# with the data value 10^v instead: decades as the log colorbar writes them
# ("1", "10", "10<sup>−2</sup>"), other values with 4 significant digits
# ("0.05", "250", "2×10<sup>−7</sup>"; `_format_colorbar_number`); a
# `labelformat` formats the data value.
const _PLOTLYJS_CONTOUR_LOG_LABEL_SEAM =
	raw"""return function(t){return l.tickText(s,t).text}},e.calcTextOpts="""
const _PLOTLYJS_CONTOUR_LOG_LABEL_REPLACEMENT =
	raw"""var _L=n.meta&&n.meta.plotlysupply_loglabels,_P=function(t,e){if(0===e||1===e){var r=parseFloat(t)*(1===e?10:1);return Number.isInteger(r)?String(r):String(+r.toPrecision(6))}var n="10<sup>"+(e<0?"−":"")+Math.abs(e)+"</sup>";return"1"===t?n:t+"×"+n};return function(t){if(!_L)return l.tickText(s,t).text;var e=Math.pow(10,t);if(a.labelformat)return l.tickText(s,e).text;var r=Math.round(t);if(Math.abs(t-r)<=1e-9)return _P("1",r);if(!isFinite(e))return e>0?"∞":"0";var n=+e.toPrecision(4);if(n>=1e-4&&n<1e6)return String(n);var i=Math.floor(Math.log(n)/Math.LN10+1e-12),o=+(n/Math.pow(10,i)).toPrecision(4);return o>=10&&(o/=10,i+=1),o<1&&(o*=10,i-=1),_P(String(+o.toPrecision(4)),i)}},e.calcTextOpts="""
# D23 (contour labels next to a gap): a contour trace with NaN/missing cells
# and `connectgaps = false` is clipped to the region with data (contour/plot.js
# clipGaps). plotly.js set that clip on the whole trace group, labels
# included, so a label placed on a line that ends at a gap came out cut
# ("0.(" for "0.6"). The clip now goes on every child of the group except
# `g.contourlabels`, and inside `g.contourlines` on each level group, because
# `g.contourlines` itself carries the clip that cuts the line under every
# label (clipLinesForLabels; vm3-10: the gap clip replaced it, and every
# labelled line ran through its labels). Lines, fills and background stay
# inside the data; labels are drawn whole.
const _PLOTLYJS_CONTOUR_GAP_CLIP_SEAM =
	raw"""else c=null;a.setClipUrl(t,c,r)}(s,r,t,y,I)}"""
const _PLOTLYJS_CONTOUR_GAP_CLIP_REPLACEMENT =
	raw"""else c=null;a.setClipUrl(t,null,r),a.setClipUrl(t.selectAll((function(){return Array.prototype.filter.call(this.childNodes,(function(e){return!(e.classList&&(e.classList.contains("contourlabels")||e.classList.contains("contourlines")))}))})),c,r),a.setClipUrl(t.selectAll("g.contourlines").selectAll((function(){return Array.prototype.slice.call(this.childNodes)})),c,r)}(s,r,t,y,I)}"""
# D23, O7: a label must sit on a drawn part of its line, never over a gap or
# across its edge. Before the lines are labelled, the gap region (the same
# level-0.9 contour of the data mask that clipGaps draws) is built as a path
# in plotly's hidden tester svg, and every location plotly's label search
# picks is tested at 1 px steps over the label's rotated box (inset 0.5 px),
# lengthened along its line by the label height at each end: a label must
# leave at least that much line between itself and a gap, because a stub of
# a few px between a hole and a label reads as a minus sign ("-0.5" for
# "0.5"). The lengthening is not tested beyond the data's outer edge (the
# perimeter): plotly's own edge cost places labels there, as without gaps.
# A location whose lengthened box reaches into the gap is kept as a
# placeholder, so the
# search moves on along the line (its cost rises near every label already
# placed), but it is neither drawn nor cut out of the line. A trace without
# gaps (or without labels) is labelled exactly as before.
const _PLOTLYJS_CONTOUR_GAP_TEST_SEAM =
	raw"""}(s,P,I,T),function(t,r,o,s,l){var c=o._context.staticPlot,u=i.ensureSingle(t,"g","contourlines")"""
const _PLOTLYJS_CONTOUR_GAP_TEST_REPLACEMENT =
	raw"""}(s,P,I,T),y._psGap=function(){if(!1!==x.connectgaps||!T.showlabels||!x._emptypoints||!x._emptypoints.length)return null;var p={level:.9,crossings:{},starts:[],edgepaths:[],paths:[],xaxis:l,yaxis:c,x:y.x,y:y.y,z:_(y),smoothing:0};h([p]),f([p]),m([p],{type:"levels"});var d=(p.prefixBoundary?"M"+I.join("L")+"Z":"")+v(p,I);if(!d)return null;var e=a.tester.append("path").attr("d",d).node();if("function"!=typeof e.isPointInFill||!e.ownerSVGElement)return e.parentNode.removeChild(e),null;var q=e.ownerSVGElement.createSVGPoint(),_x0=1/0,_x1=-1/0,_y0=1/0,_y1=-1/0;I.forEach((function(t){t[0]<_x0&&(_x0=t[0]),t[0]>_x1&&(_x1=t[0]),t[1]<_y0&&(_y0=t[1]),t[1]>_y1&&(_y1=t[1])}));var g=function(t,r,n,i,o){var a=Math.cos(n),s=Math.sin(n),b=Math.max(0,i/2-.5),l=b+o,c=Math.max(0,o/2-.5),u=Math.ceil(2*l)+1,h=Math.ceil(2*c)+1;for(var f=0;f<u;f++)for(var p=0;p<h;p++){var d=u>1?2*l*f/(u-1)-l:0,m=h>1?2*c*p/(h-1)-c:0;if(q.x=t+d*a-m*s,q.y=r+d*s+m*a,!(Math.abs(d)>b&&(q.x<_x0||q.x>_x1||q.y<_y0||q.y>_y1))&&!e.isPointInFill(q))return!0}return!1};return g.el=e,g}(),function(t,r,o,s,l){var c=o._context.staticPlot,u=i.ensureSingle(t,"g","contourlines")"""
const _PLOTLYJS_CONTOUR_GAP_LABEL_SEAM =
	raw"""for(var n=Math.min(Math.ceil(t.len/B),g.LABELMAX),a=0;a<n;a++){var o=e.findBestTextLocation(this,t,r,x,R);if(!o)break;e.addLabelData(o,r,x,v)}}))})),b.remove(),e.drawLabels(y,x,o,m,p?v:null)}"""
const _PLOTLYJS_CONTOUR_GAP_LABEL_REPLACEMENT =
	raw"""for(var n=Math.min(Math.ceil(t.len/B),g.LABELMAX),a=0,_rt=0;a<n;a++){var o=e.findBestTextLocation(this,t,r,x,R);if(!o)break;if(s._psGap&&s._psGap(o.x,o.y,o.theta,r.width,r.height)){e.addLabelData(o,r,x,[]),x[x.length-1]._psGap=1,_rt++<2*n&&a--;continue}e.addLabelData(o,r,x,v)}}))})),b.remove(),s._psGap&&(s._psGap.el.parentNode&&s._psGap.el.parentNode.removeChild(s._psGap.el),s._psGap=null,x=x.filter((function(t){return!t._psGap}))),e.drawLabels(y,x,o,m,p?v:null)}"""
# plots.js doAutoMargin caps the paper-coordinate pushes, then adds the
# space reserved by container-coordinate legends. The two can consume more
# than the whole plot: at :aps width 325, MathJax and several legends left
# l=216 and r=120. Charge the reserved space against the same budget, and
# cap the reservations themselves when no space for the pushes is left.
const _PLOTLYJS_AUTO_MARGIN_RESERVE_SEAM =
	raw"""J=Math.max(0,r-X),K=Math.max(0,n-$);if(J){var Q=(u+f)/J;Q>1&&(u/=Q,f/=Q)}if(K){var tt=(m+p)/K;tt>1&&(m/=tt,p/=tt)}"""
const _PLOTLYJS_AUTO_MARGIN_RESERVE_REPLACEMENT = raw"""J=Math.max(0,r-X),K=Math.max(0,n-$);
var _psReservedW=s.l+s.r,_psReservedH=s.t+s.b;
if(_psReservedW>0){
  if(_psReservedW>=J){s.l*=J/_psReservedW;s.r*=J/_psReservedW;u=f=J=0}
  else J-=_psReservedW;
}
if(_psReservedH>0){
  if(_psReservedH>=K){s.t*=K/_psReservedH;s.b*=K/_psReservedH;m=p=K=0}
  else K-=_psReservedH;
}
if(J){var Q=(u+f)/J;Q>1&&(u/=Q,f/=Q)}if(K){var tt=(m+p)/K;tt>1&&(m/=tt,p/=tt)}"""
# legend/draw.js anchors an inside legend to the whole paper before the
# final axis constraints and automargins settle. Before plot_api.js emits
# the settled afterplot event, move a package-managed primary legend to
# the solved equal-aspect axes. A marker records the paper placement so
# a user edit or drag of that placement takes precedence.
const _PLOTLYJS_LEGEND_AXES_SEAM =
	raw"""function E(t){var e=t._fullLayout;e._redrawFromAutoMarginCount?e._redrawFromAutoMarginCount--:t.emit("plotly_afterplot")}"""
const _PLOTLYJS_LEGEND_AXES_REPLACEMENT = raw"""function E(t){var e=t._fullLayout;
if(e._redrawFromAutoMarginCount){e._redrawFromAutoMarginCount--;return}
var _psPlacement=e.meta&&e.meta["plotlysupply:legendaxes"];
if(Array.isArray(_psPlacement)&&e.showlegend){
  var _psLegend=e.legend,_psX=e.xaxis,_psY=e.yaxis;
  if(_psLegend&&_psLegend.xref==="paper"&&_psLegend.yref==="paper"&&
     _psPlacement[0]===_psLegend.x&&_psPlacement[1]===_psLegend.y&&
     _psPlacement[2]===_psLegend.xanchor&&_psPlacement[3]===_psLegend.yanchor&&
     _psX&&_psY&&(_psX.scaleanchor==="y"||_psY.scaleanchor==="x")&&
     _psX.constrain==="domain"&&_psY.constrain==="domain"){
    var _psGroup=e._infolayer.select("g.legend");
    var _psH=_psLegend.xanchor==="right"?1:(_psLegend.xanchor==="center"?.5:0);
    var _psV=_psLegend.yanchor==="bottom"?1:(_psLegend.yanchor==="middle"?.5:0);
    var _psLeft=_psX._offset+_psLegend.x*_psX._length-_psH*_psLegend._width;
    var _psTop=_psY._offset+(1-_psLegend.y)*_psY._length-_psV*_psLegend._effHeight;
    if(isFinite(_psLeft)&&isFinite(_psTop)&&!_psGroup.empty()){
      if(e.margin.autoexpand){
        _psLeft=Math.max(0,Math.min(_psLeft,e.width-_psLegend._width));
        _psTop=Math.max(0,Math.min(_psTop,e.height-_psLegend._effHeight));
      }
      _psGroup.attr("transform","translate("+_psLeft+","+_psTop+")");
    }
  }
}
t.emit("plotly_afterplot")}"""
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
  if (!full || !full._plots || full._hasOnlyLargeSploms) return found;
  for (var id in full._plots) {
    var info = full._plots[id];
    var xa = info && info.xaxis, ya = info && info.yaxis;
    var node = info && info.plot && typeof info.plot.node === 'function' ? info.plot.node() : null;
    if (!node || !xa || !ya || !isFinite(xa._offset) || !isFinite(ya._offset)) continue;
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
# Plotly.toImage (savefig svg/png/jpeg/tiff, `to_image`, `download_image` and
# the modebar's camera button) captures a copy of the figure that it draws in a
# hidden div. Its subplot layers are settled (`_SETTLE_SUBPLOT_LAYERS_JS`)
# after the colorbar redraw and the WebGL delay, just before the capture; after
# a redraw both are repeated. A copy that stays misplaced is removed and the
# toImage promise rejects. `full-json` captures no drawing and is left as is.
const _PLOTLYJS_TO_IMAGE_SETTLE_SEAM =
	raw"""i.newPlot(k,r,A,M).then(S).then(E).then(C)"""
const _PLOTLYJS_TO_IMAGE_SETTLE_REPLACEMENT = raw"""i.newPlot(k,r,A,M).then(S).then(E).then(function(){
if("full-json"===v)return null;
return(""" * _SETTLE_SUBPLOT_LAYERS_JS * raw""")(k,i).then(function(redraws){if(redraws){S();return E()}}).catch(function(err){
try{i.purge(k)}catch(e2){}
if(k.parentNode)k.parentNode.removeChild(k);
throw err})}).then(C)"""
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
# On screen: pages that set `window.__plotlysupplyRealignLayers = true` (the
# live window, saved HTML) end every `_doPlot` by running `layoutStyles` again
# when a data layer is misplaced. With the pushed margins applied it moves every
# layer, clip, background and axis line to the axes' offsets and leaves the
# margins as they are, so later edits, legend toggles and resizes still push
# them (`autoexpand` stays on). That is what a `layoutstyle` relayout
# (`plot_bgcolor`) runs; `Plotly.react` with the same figure runs nothing and
# `Plots.resize` returns early for a figure with a size (measured: the layers
# stayed 1 px off). Every redraw is checked, also those an auto-margin push
# starts, which emit no `plotly_afterplot`. The export window does not opt in
# and Plotly.toImage's copy (`_exportedPlot`) is skipped: exports keep their
# settle step. Both paths perform the clipped-label check. The extra draw
# uses a private layout with an explicit angle, so it cannot repeat. Plotly
# reads it synchronously in supplyDefaults. Restore the user's layout for
# subsequent edits and resizes. Count the draw like a margin redraw so it
# emits only one afterplot event.
const _PLOTLYJS_REALIGN_LAYERS_SEAM =
	raw"""f.reselect,f.doAutoMargin,f.previousPromises);var C=o.syncOrAsync(S,t)"""
const _PLOTLYJS_REALIGN_LAYERS_REPLACEMENT = raw"""f.reselect,f.doAutoMargin,f.previousPromises,function(gd){
var fit=(""" * _FIT_CLIPPED_CATEGORIES_JS * raw""")(gd);
if(fit){
  var saved=gd.layout,full=gd._fullLayout;
  full._redrawFromAutoMarginCount=(full._redrawFromAutoMarginCount||0)+1;
  gd.layout=fit;
  try{return e._doPlot(gd)}finally{gd.layout=saved}
}
if(typeof window==="undefined"||window.__plotlysupplyRealignLayers!==true||gd._context._exportedPlot)return;
if((""" * _SUBPLOT_LAYERS_MISPLACED_JS * raw""")(gd).length)return k.layoutStyles(gd)});var C=o.syncOrAsync(S,t)"""
const _PLOTLYJS_COMPAT_TRANSFORMS = (
	_PLOTLYJS_MATH_FONT_SEAM => _PLOTLYJS_MATH_FONT_REPLACEMENT,
	_PLOTLYJS_MATH_SIZE_SEAM => _PLOTLYJS_MATH_SIZE_REPLACEMENT,
	_PLOTLYJS_LEGEND_TITLE_MATH_SEAM => _PLOTLYJS_LEGEND_TITLE_MATH_REPLACEMENT,
	_PLOTLYJS_AXIS_TITLE_ROOM_SEAM => _PLOTLYJS_AXIS_TITLE_ROOM_REPLACEMENT,
	_PLOTLYJS_AXIS_TITLE_SHIFT_SEAM => _PLOTLYJS_AXIS_TITLE_SHIFT_REPLACEMENT,
	_PLOTLYJS_GL3D_PAD_SEAM => _PLOTLYJS_GL3D_PAD_REPLACEMENT,
	_PLOTLYJS_POWER_EXPONENT_SEAM => _PLOTLYJS_POWER_EXPONENT_REPLACEMENT,
	_PLOTLYJS_POWER_MANTISSA_SEAM => _PLOTLYJS_POWER_MANTISSA_REPLACEMENT,
	_PLOTLYJS_LOCALE_MINUS_SEAM => _PLOTLYJS_LOCALE_MINUS_REPLACEMENT,
	_PLOTLYJS_SHAPE_PAD_SEAM => _PLOTLYJS_SHAPE_PAD_REPLACEMENT,
	_PLOTLYJS_SHAPE_STICK_SEAM => _PLOTLYJS_SHAPE_STICK_REPLACEMENT,
	_PLOTLYJS_TITLE_GAP_SEAM => _PLOTLYJS_TITLE_GAP_REPLACEMENT,
	_PLOTLYJS_TITLE_SCOOT_SEAM => _PLOTLYJS_TITLE_SCOOT_REPLACEMENT,
	_PLOTLYJS_CONTOUR_LOG_LABEL_SEAM => _PLOTLYJS_CONTOUR_LOG_LABEL_REPLACEMENT,
	_PLOTLYJS_CONTOUR_GAP_CLIP_SEAM => _PLOTLYJS_CONTOUR_GAP_CLIP_REPLACEMENT,
	_PLOTLYJS_CONTOUR_GAP_TEST_SEAM => _PLOTLYJS_CONTOUR_GAP_TEST_REPLACEMENT,
	_PLOTLYJS_CONTOUR_GAP_LABEL_SEAM => _PLOTLYJS_CONTOUR_GAP_LABEL_REPLACEMENT,
	_PLOTLYJS_AUTO_MARGIN_RESERVE_SEAM => _PLOTLYJS_AUTO_MARGIN_RESERVE_REPLACEMENT,
	_PLOTLYJS_LEGEND_AXES_SEAM => _PLOTLYJS_LEGEND_AXES_REPLACEMENT,
	_PLOTLYJS_TO_IMAGE_SETTLE_SEAM => _PLOTLYJS_TO_IMAGE_SETTLE_REPLACEMENT,
	_PLOTLYJS_REALIGN_LAYERS_SEAM => _PLOTLYJS_REALIGN_LAYERS_REPLACEMENT,
	_PLOTLYJS_SVG_QUOTE_TRANSFORMS...,
)

# `stamp` is the (size, mtime) of the four files the asset depends on (source,
# source LICENSE, patched copy, copied LICENSE) as of the last full integrity
# check; `script` memoises the inline `<script>` text of the HTML export for
# that stamp. A call whose files still carry the stamp skips the read, hash and
# regex work (about 90 ms for the 4.4 MB text); a changed stamp falls back to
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

function _patch_plotlyjs_math_fonts(source::AbstractString)
	transforms = _PLOTLYJS_COMPAT_TRANSFORMS
	for (needle, _) in transforms
		count(needle, source) == 1 || error("Plotly.js compatibility seam must occur exactly once")
	end
	# Replace all disjoint seams in one pass to avoid copying the bundle once
	# per patch. The inverse proves that the patches replaced only the seams.
	patched = replace(source, transforms...)
	for (_, replacement) in transforms
		count(replacement, patched) == 1 || error("Plotly.js compatibility inverse seam must occur exactly once")
	end
	inverse = map(p -> last(p) => first(p), transforms)
	restored = replace(patched, inverse...)
	restored == source || error("Plotly.js compatibility inverse did not restore the source")
	return patched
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
		_plotlyjs_text_digest(source) == _PLOTLYJS_MATH_FONT_SOURCE_SHA256 ||
			error("Unexpected Plotly.js source for math-font compatibility")
		license_path = joinpath(dirname(source_path), "LICENSE")
		license = read(license_path, String)
		_plotlyjs_text_digest(license) == _PLOTLYJS_LICENSE_SHA256 ||
			error("Unexpected Plotly.js license for math-font compatibility")
		if state.asset !== nothing && !isfile(state.asset.path)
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
			isfile(joinpath(asset.directory, "LICENSE")) &&
				_plotlyjs_file_digest(joinpath(asset.directory, "LICENSE")) == _PLOTLYJS_LICENSE_SHA256 ||
				error("The owned Plotly.js compatibility license changed or is missing")
			asset.stamp = _plotlyjs_stamp(_plotlyjs_asset_files(asset))
			asset.script = nothing
			return asset.path
		end
		patched = _patch_plotlyjs_math_fonts(source)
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
# The text is memoised on the asset (one 4.4 MB string per session) and rebuilt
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
