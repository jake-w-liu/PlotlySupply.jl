# Figure-level normalisation applied after PlotlySupply builds or mutates a
# figure: fixes that depend on the whole figure rather than on one call.
#
# `_finalize_figure!(fig)` is idempotent, never overrides an explicit user
# setting, reads the figure through `_plot_layout`/`_plot_obj` and writes only
# through `relayout!`/`restyle!`, so it works on a `Plot`, a `SyncPlot` and the
# staged figures used inside PlotlySupply's transactions. It writes nothing when
# nothing changes. Rules (decision D10):
#
# - M1: a geo map with a stated `scope` shows that region whole.
# - M2: Cartesian axes that carry a field trace are "sticky": the autorange is
#   clipped to the union of the field extents (brick edges) and the data of the
#   other traces, so plotly adds no padding.
# - M3: equal-aspect cells are fitted into their cell (or the figure is sized
#   to the field) and their colorbars hug the fitted plot area.
# - M4: several colorbars on the same plot area are placed side by side.
#
# The trace convention the field functions follow is the `meta` marker below
# (`_FIELD_META`, `_FIELD_META_LOOSE`).

const _FIN_AXIS_KEY = r"^[xy]axis([2-9]|[1-9][0-9]+)?$"

# The classification of a layout key or axis reference allocates a string and
# a regex match, and the finalizer asks it for every layout entry many times
# per run (an append to a 6 x 6 grid: thousands of calls). The answers are
# remembered; the tables are bounded (a user's own keys cannot grow them
# without limit) and locked (finalizers of different figures may run on
# different tasks).
const _FIN_KEY_CACHE_LIMIT = 4096
const _FIN_KEY_CACHE_LOCK = ReentrantLock()
const _FIN_IS_AXIS_KEY_CACHE = Dict{Symbol, Bool}()
const _FIN_AXIS_KEY_CACHE = Dict{String, Union{Nothing, Symbol}}()

function _fin_is_axis_key(key)
	key isa Symbol || return false
	@lock _FIN_KEY_CACHE_LOCK begin
		known = get(_FIN_IS_AXIS_KEY_CACHE, key, nothing)
		known === nothing || return known
		answer = occursin(_FIN_AXIS_KEY, String(key))
		length(_FIN_IS_AXIS_KEY_CACHE) < _FIN_KEY_CACHE_LIMIT && (_FIN_IS_AXIS_KEY_CACHE[key] = answer)
		return answer
	end
end

# Layout key of an axis reference: "x" -> :xaxis, "y3" -> :yaxis3; `nothing`
# for anything that is not a Cartesian axis reference.
function _fin_axis_key(ref)
	(ref isa AbstractString || ref isa Symbol) || return nothing
	text = String(ref)
	@lock _FIN_KEY_CACHE_LOCK begin
		haskey(_FIN_AXIS_KEY_CACHE, text) && return _FIN_AXIS_KEY_CACHE[text]
		m = match(r"^([xy])([2-9]|[1-9][0-9]+)?$", text)
		answer = m === nothing ? nothing : Symbol(m.captures[1], "axis", something(m.captures[2], ""))
		length(_FIN_AXIS_KEY_CACHE) < _FIN_KEY_CACHE_LIMIT && (_FIN_AXIS_KEY_CACHE[text] = answer)
		return answer
	end
end

# Axis reference of a layout key: :xaxis -> "x", :yaxis3 -> "y3".
function _fin_axis_ref(key::Symbol)
	name = String(key)
	return string(name[1], name[6:end])
end

_fin_field(mapping, key::Symbol) =
	mapping isa AbstractDict ? get(mapping, key, nothing) :
	mapping isa PlotlyBase.PlotlyAttribute ? get(mapping.fields, key, nothing) :
	nothing

# A fixed axis range: two bounds. Anything else leaves the axis autoranging.
function _fin_has_range(axis)
	range = _fin_field(axis, :range)
	return (range isa AbstractVector || range isa Tuple) && length(range) == 2
end

# The root of the `matches` chain that starts at `key` (`key` itself when it
# matches nothing); `nothing` for a cyclic chain. With `exists` (axis key ->
# whether the figure has that axis), the chain ends at the last axis that
# exists: plotly.js drops a `matches` naming an axis that neither the layout
# nor a trace has, so `key` matching only a missing axis is its own root.
function _fin_match_root(fields::AbstractDict, key::Symbol, exists)
	_fin_axis_key(_fin_field(get(fields, key, nothing), :matches)) === nothing && return key
	root = key
	seen = Set{Symbol}((key,))
	while true
		next = _fin_axis_key(_fin_field(get(fields, root, nothing), :matches))
		(next === nothing || !exists(next)) && return root
		next in seen && return nothing
		push!(seen, next)
		root = next
	end
end

# The axis keys the traces of `data` name (`xaxis`/`yaxis`): with the layout's
# axes, the axes plotly.js draws.
function _fin_trace_axis_keys(data)
	referenced = Set{Symbol}()
	for trace in data
		trace isa GenericTrace || continue
		for key in (:xaxis, :yaxis)
			axis = _fin_axis_key(_fin_string(get(trace.fields, key, nothing)))
			axis === nothing || push!(referenced, axis)
		end
	end
	return referenced
end

function _fin_match_root(fields::AbstractDict, key::Symbol)
	# Most axes match nothing: no table for them.
	_fin_axis_key(_fin_field(get(fields, key, nothing), :matches)) === nothing && return key
	seen = Set{Symbol}((key,))
	root = key
	while true
		next = _fin_axis_key(_fin_field(get(fields, root, nothing), :matches))
		next === nothing && return root
		next in seen && return nothing
		push!(seen, next)
		root = next
	end
end

# plotly.js 4 zooms a geo map to its data unless the layout chooses the view by
# its centre, scale or ranges. A stated `scope` chooses it too: the map shows
# that region whole, not a part of it with cut outlines.
function _fin_geo_scope_updates!(updates::Dict{Symbol, Any}, layout::Layout)
	for (key, geo) in layout.fields
		occursin(r"^geo\d*$", String(key)) || continue
		(_cmn_mapping_get(geo, :scope) === nothing || _cmn_mapping_get(geo, :fitbounds) !== nothing) && continue
		updates[Symbol(key, :_fitbounds)] = false
	end
	return updates
end

# ---------------------------------------------------------------------------
# Field traces (the contract published to the field functions)
# ---------------------------------------------------------------------------

"""
	_FIELD_META = "plotlysupply:field"

`trace.meta` of a trace that draws a field with sticky axis edges (the
default, `tight = true`). The native plotly field types (`heatmap`, `contour`,
`histogram2d`, `histogram2dcontour`, `image`) are fields without it; any other
trace type (the polygon/mesh traces of plot_pcolormesh, plot_tripcolor,
plot_polygons) is a field only with this marker.
"""
const _FIELD_META = "plotlysupply:field"

"""
	_FIELD_META_LOOSE = "plotlysupply:field:loose"

`trace.meta` of a field drawn with `tight = false`: both of its axes keep
plotly's ordinary (padded) autorange, even when a tight field shares them.
"""
const _FIELD_META_LOOSE = "plotlysupply:field:loose"

const _FIN_NATIVE_FIELD_TYPES = ("heatmap", "contour", "histogram2d", "histogram2dcontour", "image")

function _fin_trace_type(trace::GenericTrace)
	value = get(trace.fields, :type, "scatter")
	(value isa AbstractString || value isa Symbol) || return ""
	return String(value)
end

"""
	_fin_field_kind(trace) -> :tight | :loose | nothing

How `_finalize_figure!` treats `trace` (see `_FIELD_META`): `:tight` for a
field with sticky edges, `:loose` for a field drawn with `tight = false`,
`nothing` for every other trace.
"""
function _fin_field_kind(trace)
	trace isa GenericTrace || return nothing
	meta = get(trace.fields, :meta, nothing)
	if meta isa AbstractString
		meta == _FIELD_META_LOOSE && return :loose
		meta == _FIELD_META && return :tight
	elseif meta isa AbstractDict
		# numerics-03: a log-labelled contour (`_contour_mark_log_labels!`)
		# keeps its loose flag in its `meta` Dict (Symbol keys as built,
		# String keys after a JSON round trip).
		flag = get(meta, :plotlysupply_field, get(meta, "plotlysupply_field", nothing))
		flag == "loose" && return :loose
	end
	return _fin_trace_type(trace) in _FIN_NATIVE_FIELD_TYPES ? :tight : nothing
end

# Hidden traces (`visible = false` or "legendonly") take no part in plotly's
# autorange, so they take no part here either.
function _fin_visible(trace::GenericTrace)
	value = get(trace.fields, :visible, true)
	value === false && return false
	(value isa AbstractString || value isa Symbol) && String(value) == "legendonly" &&
		return false
	return true
end

_fin_isreal(value) = value isa Real && !(value isa Bool)
_fin_isfinite_real(value) = _fin_isreal(value) && isfinite(value)

_fin_string(value) =
	(value isa AbstractString || value isa Symbol) ? String(value) : nothing

# ---------------------------------------------------------------------------
# Extents in data units: `(lo, hi)`, `nothing` (no data) or `:unsupported`
# (the trace occupies the axis in a way this module does not compute, which
# turns the sticky range off for that axis).
# ---------------------------------------------------------------------------

# Whether every entry of a coordinate vector is a finite number (positive on
# a log axis). A function barrier that copies nothing: `values` comes out of a
# trace's `Dict{Symbol, Any}`, and collecting it there boxed every element (a
# million-point heatmap axis allocated about 30 MB per scan, K8).
function _fin_all_lvalues(values, islog::Bool)
	for value in values
		_fin_isfinite_real(value) || return false
		islog && !(value > 0) && return false
	end
	return true
end

# l-value (log10 on a log axis) of the `k`-th (1-based) entry of a coordinate
# vector that `_fin_all_lvalues` accepted.
function _fin_lvalue_at(values::AbstractVector, k::Int, islog::Bool)
	x = Float64(values[firstindex(values) + k - 1])
	return islog ? log10(x) : x
end

_fin_from_l(lo::Float64, hi::Float64, islog::Bool) =
	islog ? (exp10(lo), exp10(hi)) : (lo, hi)

# Extent of a heatmap (`bricks = true`) or contour (`bricks = false`) along
# `letter`, with `n` z samples in that direction. This follows plotly.js
# `makeBoundArray` and the heatmap autorange, which reads the first and
# last bound: `n + 1` or more coordinates are brick edges, `n` coordinates are
# centres (edges half a step outside, midpoints between), fewer are
# extrapolated with the last step; on a log axis the same happens to log10 of
# the coordinates (probe p3: centres 1, 2, 10, 50, 1000 on a log axis give the
# range [-0.1505, 3.6505]). Without coordinates the field starts at `x0` with
# step `dx` (defaults 0 and 1). A contour spans its nodes.
function _fin_grid_extent(fields, letter::Char, islog::Bool, n::Int, bricks::Bool)
	n >= 1 || return nothing
	coords = get(fields, Symbol(letter), nothing)
	coords isa Tuple && (coords = collect(coords))
	scaled = _fin_string(get(fields, Symbol(letter, "type"), nothing)) == "scaled"
	if !scaled && coords isa AbstractVector && length(coords) >= 2
		_fin_all_lvalues(coords, islog) || return :unsupported
		m = length(coords)
		c(k) = _fin_lvalue_at(coords, k, islog)
		if !bricks
			first_l, last_l = c(1), c(min(m, n))
		elseif m >= n + 1
			first_l, last_l = c(1), c(n + 1)
		else
			first_l = 1.5 * c(1) - 0.5 * c(2)
			last_l = 1.5 * c(m) - 0.5 * c(m - 1)
			if m < n
				step = last_l - 0.5 * (c(m - 1) + c(m))
				last_l += step * (n - m)
			end
		end
		lo, hi = minmax(first_l, last_l)
		return _fin_from_l(lo, hi, islog)
	end
	(coords === nothing || scaled || (coords isa AbstractVector && length(coords) <= 1)) ||
		return :unsupported
	# x0/dx are data values that plotly converts differently on log axes;
	# such fields keep the ordinary autorange.
	islog && return :unsupported
	start = (!scaled && coords isa AbstractVector && length(coords) == 1) ?
		coords[1] : get(fields, Symbol(letter, "0"), 0)
	step = get(fields, Symbol("d", letter), 1)
	(_fin_isfinite_real(start) && _fin_isfinite_real(step)) || return :unsupported
	v0 = Float64(start)
	dv = step == 0 ? 1.0 : Float64(step)
	return bricks ?
		minmax(v0 - 0.5 * dv, v0 + dv * (n - 0.5)) :
		minmax(v0, v0 + dv * (n - 1))
end

# An image: pixel `i` (0-based) is centred on `x0 + i * dx` (plotly defaults
# 0 and 1), so the extent is half a pixel beyond the outer centres (probe p3:
# a 5 x 3 image spans x = [-0.5, 4.5], y = [2.5, -0.5]). The pixel counts come
# from `z` (a C x W x H array as `plot_image` stores it, nested rows of
# pixels) or from the header of a PNG `source` (Z40).
function _fin_image_extent(fields, letter::Char, islog::Bool)
	islog && return :unsupported
	pixels = _field2d_image_size(fields)
	n = pixels === nothing ? _cmn_grid_count(get(fields, :z, nothing), letter, false) :
		(letter == 'x' ? pixels[1] : pixels[2])
	n === nothing && return :unsupported
	n >= 1 || return nothing
	start = get(fields, Symbol(letter, "0"), 0)
	step = get(fields, Symbol("d", letter), 1)
	(_fin_isfinite_real(start) && _fin_isfinite_real(step)) || return :unsupported
	v0 = Float64(start)
	dv = Float64(step)
	return minmax(v0 - 0.5 * dv, v0 + dv * (n - 0.5))
end

# (lo, hi) of the finite values (positive ones when `islog`), `nothing` when
# there is none, `:unsupported` for a value that is not a real number. A
# function barrier: `values` comes out of a trace's `Dict{Symbol, Any}`, and
# iterating it there would box every element (a million-point range then
# allocates hundreds of MB).
_fin_values_extent(values, islog::Bool) = _fin_values_extent_loop(values, islog)

function _fin_values_extent_loop(values, islog::Bool)
	lo, hi = Inf, -Inf
	for value in values
		(value === nothing || value === missing) && continue
		_fin_isreal(value) || return :unsupported
		x = Float64(value)
		isfinite(x) || continue
		islog && x <= 0 && continue
		lo = min(lo, x)
		hi = max(hi, x)
	end
	return lo <= hi ? (lo, hi) : nothing
end

# Floating-point coordinates on a linear axis: the vectorized scan the
# colour ranges use (same result: finite values only, `nothing` without any).
_fin_values_extent(values::AbstractArray{<:Base.IEEEFloat}, islog::Bool) =
	islog ? _fin_values_extent_loop(values, true) : _cbar_real_extrema(values)

# Data extent of a scatter-type trace: its finite coordinates (positive ones
# on a log axis, as plotly drops the rest), the implicit `x0 + i dx`
# coordinates, and 0 for `fill = "tozerox"/"tozeroy"` (`tozero = false`
# leaves the 0 out). Error bars extend the data in a way not computed here.
function _fin_scatter_extent(fields, letter::Char, islog::Bool; tozero::Bool = true)
	error_bars = get(fields, Symbol("error_", letter), nothing)
	_is_layout_mapping(error_bars) && _cmn_mapping_get(error_bars, :visible) !== false &&
		return :unsupported
	values = get(fields, Symbol(letter), nothing)
	values === nothing && (values = _cmn_implicit_coordinates(fields, letter))
	values === nothing && return nothing
	(values isa AbstractVector || values isa Tuple || values isa Base.Generator) ||
		return :unsupported
	extent = _fin_values_extent(values, islog)
	extent isa Tuple || return extent
	lo, hi = extent
	if tozero && !islog && _fin_string(get(fields, :fill, nothing)) == "tozero$(letter)"
		lo = min(lo, 0.0)
		hi = max(hi, 0.0)
	end
	return (lo, hi)
end

# How plotly.js pads the autorange of a scatter trace along `letter`
# (scatter/calc.js calcAxisExpansion, also for scattergl): `:padded` (its
# extremes get 5 % of the axis length), `:tozero` (padded, while the 0 a
# fill to zero reaches gets none) or `:tight`. x is padded with markers,
# text or visible y error bars, unless the trace fills to y; y is padded
# unless it fills to x. A fill to the next trace is taken for padded (plotly
# pads it to zero for the first trace of a group).
function _fin_scatter_padding(fields, letter::Char)
	fill = something(_fin_string(get(fields, :fill, nothing)), "none")
	if letter == 'x'
		fill == "tozerox" && return :tozero
		fill == "tonextx" && return :padded
		errors = get(fields, :error_y, nothing)
		_is_layout_mapping(errors) && _cmn_mapping_get(errors, :visible) !== false && return :padded
		fill in ("tonexty", "tozeroy") && return :tight
		mode = _fin_scatter_mode(fields)
		return occursin("markers", mode) || occursin("text", mode) ? :padded : :tight
	end
	fill in ("tonextx", "tozerox") && return :tight
	return fill == "tozeroy" ? :tozero : :padded
end

# The `mode` of a scatter trace as plotly.js defaults it: lines and
# markers for fewer than 20 points (scatter PTS_LINESONLY), lines from 20
# points or in a stack group.
function _fin_scatter_mode(fields)
	mode = _fin_string(get(fields, :mode, nothing))
	mode === nothing || return mode
	_fin_string(get(fields, :stackgroup, nothing)) in (nothing, "") || return "lines"
	points = get(fields, :y, get(fields, :x, nothing))
	n = points isa AbstractVector || points isa Tuple ? length(points) : 0
	return n < 20 ? "lines+markers" : "lines"
end

# The part of `extent` (the drawn extent of `trace` along `letter`) whose
# ends plotly.js pads in an autorange (`_fin_scatter_padding`), or
# `nothing`: heatmaps, contours, images and line scatters along x are tight.
function _fin_trace_padded_extent(trace::GenericTrace, letter::Char, islog::Bool, extent)
	extent isa Tuple || return nothing
	_fin_trace_type(trace) in ("scatter", "scattergl") || return nothing
	padding = _fin_scatter_padding(trace.fields, letter)
	padding === :tight && return nothing
	padding === :tozero || return extent
	data = _fin_scatter_extent(trace.fields, letter, islog; tozero = false)
	return data isa Tuple ? data : nothing
end

function _fin_trace_extent(trace::GenericTrace, letter::Char, islog::Bool)
	fields = trace.fields
	type_name = _fin_trace_type(trace)
	if type_name == "heatmap" || type_name == "contour"
		n = _cmn_grid_count(get(fields, :z, nothing), letter, get(fields, :transpose, false) === true)
		n === nothing && return :unsupported
		return _fin_grid_extent(fields, letter, islog, n, type_name == "heatmap")
	elseif type_name == "image"
		return _fin_image_extent(fields, letter, islog)
	elseif type_name == "scatter" || type_name == "scattergl"
		return _fin_scatter_extent(fields, letter, islog)
	end
	# histogram2d(contour) bins, bars, boxes, ...: not computed here.
	return :unsupported
end

# Data-referenced layout shapes (line/rect/circle) and annotations on axis
# `ref`: plotly includes them in the autorange, so the sticky range does too.
# Path shapes, pixel-sized shapes and any such item on a log axis are not
# computed here.
function _fin_layout_item_extent(layout::Layout, ref::String, letter::Char, islog::Bool)
	lo, hi = Inf, -Inf
	ref_key = Symbol(letter, "ref")
	for (container, keys) in (
		(:shapes, (Symbol(letter, "0"), Symbol(letter, "1"))),
		(:annotations, (Symbol(letter),)),
	)
		items = get(layout.fields, container, nothing)
		(items isa AbstractVector || items isa Tuple) || continue
		for item in items
			_is_layout_mapping(item) || continue
			_cmn_mapping_get(item, :visible) === false && continue
			_fin_string(_cmn_mapping_get(item, ref_key, string(letter))) == ref || continue
			islog && return :unsupported
			if container === :shapes
				default_type = _cmn_mapping_get(item, :path) === nothing ? "rect" : "path"
				_fin_string(_cmn_mapping_get(item, :type, default_type)) in ("rect", "line", "circle") ||
					return :unsupported
				_fin_string(_cmn_mapping_get(item, Symbol(letter, "sizemode"))) == "pixel" &&
					return :unsupported
			end
			for key in keys
				value = _cmn_mapping_get(item, key)
				_fin_isfinite_real(value) || return :unsupported
				lo = min(lo, Float64(value))
				hi = max(hi, Float64(value))
			end
		end
	end
	return lo <= hi ? (lo, hi) : nothing
end

# What the traces put on one Cartesian axis. The flags and `image_x` are
# collected for every axis; the extents only when first asked for
# (`get(::_FinAxes, key, default)`, Z81).
mutable struct _FinAxisAcc
	tight::Bool
	loose::Bool
	unsupported::Bool
	image_x::Union{Nothing, Symbol}   # on a y axis: the x axis of an image trace
	# Drawn extent of everything on the axis (data units): what plotly
	# autoranges to.
	lo::Float64
	hi::Float64
	# Extent of the field traces alone (data units); the rest is overlays.
	flo::Float64
	fhi::Float64
	# The extent a sticky field range covers (D16): the fields, the anchor
	# points of overlays that carry them (`_fin_anchor_extent`) and the drawn
	# extent of every other overlay.
	alo::Float64
	ahi::Float64
	# Extent of the traces plotly.js pads in an autorange
	# (`_fin_trace_padded_extent`; data units): `_fin_shown_range` pads
	# only these ends.
	plo::Float64
	phi::Float64
	scanned::Bool
	# Quiver/streamline glyphs on the axis (traces carrying an anchor extent,
	# D16): a group of glyphs without a field is padded on both sides (D13).
	glyphs::Bool
	# (index in `p.data`, field kind) of the visible traces on the axis.
	traces::Vector{Tuple{Int, Union{Nothing, Symbol}}}
end
_FinAxisAcc() = _FinAxisAcc(false, false, false, nothing, Inf, -Inf, Inf, -Inf, Inf, -Inf, Inf, -Inf, true, false,
	Tuple{Int, Union{Nothing, Symbol}}[])

# `extent` is the drawn extent, `anchor` the extent of the anchor points.
function _fin_acc_extend!(acc::_FinAxisAcc, extent, field::Bool = false, anchor = extent)
	if extent isa Tuple
		acc.lo = min(acc.lo, extent[1])
		acc.hi = max(acc.hi, extent[2])
		if field
			acc.flo = min(acc.flo, extent[1])
			acc.fhi = max(acc.fhi, extent[2])
		end
	end
	if anchor === :unsupported
		acc.unsupported = true
	elseif anchor isa Tuple
		acc.alo = min(acc.alo, anchor[1])
		acc.ahi = max(acc.ahi, anchor[2])
	end
	return acc
end

# The extents of the Cartesian axes of a plot: the flags of every axis,
# extents computed per axis on first use and kept for the plot as it is.
# Valid while the traces, the axis types and the data-referenced shapes and
# annotations stay as they are: `_fin_run!` keeps one for the whole run, whose
# writes (ranges, autorange options, domains, colorbar placements, margins,
# the size, paper-referenced annotations) change none of them.
struct _FinAxes
	p::Plot
	accs::Dict{Symbol, _FinAxisAcc}
	# Other facts of the traces read once per run (`_fin_tick_data`, the
	# category label widths of `_fin_x_label_set`).
	memo::Dict{Symbol, Any}
end

Base.keys(axes::_FinAxes) = keys(axes.accs)
Base.haskey(axes::_FinAxes, key) = haskey(axes.accs, key)

function Base.get(axes::_FinAxes, key, default)
	acc = get(axes.accs, key, nothing)
	acc === nothing && return default
	acc.scanned || _fin_scan_axis!(axes.p, key, acc)
	return acc
end

# The flag records of every axis (extents not computed).
_fin_axis_records(axes::_FinAxes) = axes.accs
_fin_axis_records(accs::AbstractDict) = accs

# What `f()` finds about the tick labels of an axis, kept for the run under `key`: the
# fit asks for every axis in every pass. It may read the traces and the axes (kept until
# `_fin_relayout!` writes one: `_fin_forget_labels!`), and nothing else a run writes.
const _FIN_LABELS_KEY = :labels
function _fin_kept(f, layout::Layout, accs, key::Tuple)
	(accs isa _FinAxes && accs.p.layout === layout) || return f()
	return get!(f, get!(() -> Dict{Any, Any}(), accs.memo, _FIN_LABELS_KEY)::Dict{Any, Any}, key)
end
function _fin_forget_labels!(ctx, updates)
	any(key -> occursin(_FIN_LEGEND_UPDATE, String(key)), keys(updates)) && delete!(ctx.memo, _FIN_LEGEND_SIZES_KEY)
	accs = get(ctx.memo, _FIN_AXES_KEY, nothing)
	accs === nothing || !any(key -> occursin(_FIN_LABEL_UPDATE, String(key)), keys(updates)) ||
		delete!(accs.memo, _FIN_LABELS_KEY)
	return nothing
end
const _FIN_AXES_KEY = :axes            # in `ctx.memo`: the `_FinAxes` of the run
const _FIN_LABEL_UPDATE = r"^[xy]axis\d*(?!\d|_domain|_title)"
# The sizes of the legend boxes (`_lt_box_size`), in `ctx.memo`; a box only moved keeps its.
const _FIN_LEGEND_SIZES_KEY = :legend_sizes
const _FIN_LEGEND_UPDATE = r"^legend\d*(?!\d|_(x|y|xref|yref|xanchor|yanchor|orientation)$)"

# Overlays (lines, markers, arrows, shapes) that reach past the field get this
# share of the view's span as padding on that side only, so arrowheads, line
# caps and markers at the frame are not cut off (D10 review, hm_06); the field
# side stays exactly at the field edge. 2.5 % is ~9 px on a 350 px axis, the
# size of a default quiver arrowhead and of a 10 px marker's radius.
const _FIN_OVERLAY_PAD = 0.025

_fin_axis_type(layout::Layout, key::Symbol) =
	something(_fin_string(_cmn_mapping_get(get(layout.fields, key, nothing), :type)), "-")

# D16: the extent of an overlay's anchor points along `letter` (quiver
# positions, streamline seed grid), from `trace.meta` key
# `plotlysupply_anchor_extent` = (xmin, xmax, ymin, ymax) in data units (a pair
# of `nothing` leaves that axis to its drawn extent, `plot_vlines`);
# `nothing` when the trace carries none or it is not four finite numbers in
# order (positive on a log axis), so the drawn extent is used.
const _FIN_ANCHOR_META_KEY = "plotlysupply_anchor_extent"

function _fin_anchor_extent(trace::GenericTrace, letter::Char, islog::Bool)
	meta = get(trace.fields, :meta, nothing)
	meta isa PlotlyBase.PlotlyAttribute && (meta = meta.fields)
	meta isa AbstractDict || return nothing
	value = get(meta, _FIN_ANCHOR_META_KEY, nothing)
	value === nothing && (value = get(meta, Symbol(_FIN_ANCHOR_META_KEY), nothing))
	(value isa AbstractVector || value isa Tuple) && length(value) == 4 || return nothing
	lo, hi = letter == 'x' ? (value[1], value[2]) : (value[3], value[4])
	(_fin_isfinite_real(lo) && _fin_isfinite_real(hi)) || return nothing
	lo <= hi || return nothing
	islog && lo <= 0 && return nothing
	return (Float64(lo), Float64(hi))
end

function _fin_collect_axes(p::Plot)
	layout = p.layout
	accs = Dict{Symbol, _FinAxisAcc}()
	cache = Dict{Any, Union{Nothing, String}}()
	for (index, trace) in enumerate(p.data)
		trace isa GenericTrace || continue
		_cmn_trace_kind(trace, cache) == "xy" || continue
		_fin_visible(trace) || continue
		kind = _fin_field_kind(trace)
		is_image = _fin_trace_type(trace) == "image"
		xkey = _fin_axis_key(get(trace.fields, :xaxis, "x"))
		ykey = _fin_axis_key(get(trace.fields, :yaxis, "y"))
		for (letter, key) in (('x', xkey), ('y', ykey))
			key === nothing && continue
			acc = get!(accs, key) do
				_FinAxisAcc(false, false, false, nothing, Inf, -Inf, Inf, -Inf, Inf, -Inf, Inf, -Inf, false, false,
					Tuple{Int, Union{Nothing, Symbol}}[])
			end
			kind === :tight && (acc.tight = true)
			kind === :loose && (acc.loose = true)
			kind === nothing && _fin_anchor_extent(trace, letter, false) !== nothing && (acc.glyphs = true)
			letter == 'y' && is_image && xkey !== nothing && (acc.image_x = xkey)
			acc.unsupported && continue
			if !(_fin_axis_type(layout, key) in ("-", "linear", "log"))
				acc.unsupported = true
				continue
			end
			push!(acc.traces, (index, kind))
		end
	end
	return _FinAxes(p, accs, Dict{Symbol, Any}())
end

# The extents of axis `key` (a data scan of the traces on it).
function _fin_scan_axis!(p::Plot, key::Symbol, acc::_FinAxisAcc)
	acc.scanned = true
	acc.unsupported && return acc
	layout = p.layout
	letter = String(key)[1]
	islog = _fin_axis_type(layout, key) == "log"
	for (index, kind) in acc.traces
		trace = p.data[index]
		extent = _fin_trace_extent(trace, letter, islog)
		anchor = kind === nothing ? _fin_anchor_extent(trace, letter, islog) : nothing
		# Arrows that draw nothing (a field at rest) keep the axes of their points.
		extent === nothing && anchor !== nothing && (extent = anchor)
		_fin_acc_extend!(acc, extent, kind !== nothing, anchor === nothing ? extent : anchor)
		acc.unsupported && return acc
		padded = _fin_trace_padded_extent(trace, letter, islog, extent)
		if padded !== nothing
			acc.plo = min(acc.plo, padded[1])
			acc.phi = max(acc.phi, padded[2])
		end
	end
	_fin_acc_extend!(acc, _fin_layout_item_extent(layout, _fin_axis_ref(key), letter, islog))
	return acc
end

# ---------------------------------------------------------------------------
# M2: sticky ranges
# ---------------------------------------------------------------------------

"""
	_fin_sticky_clip(axis_attr) -> (lo, hi) | nothing

The clip `_finalize_figure!` wrote on an axis: its signature is an
`autorangeoptions` holding exactly `clipmin = lo`, `clipmax = hi` and
`include = [lo, hi]`, or on an equal-aspect axis only `include = [lo, hi, lo]`
(data units, also on a log axis). Any other `autorangeoptions` was set by the
user and returns `nothing`.
"""
function _fin_sticky_clip(axis)
	opts = _fin_field(axis, :autorangeoptions)
	opts isa PlotlyBase.PlotlyAttribute && (opts = opts.fields)
	opts isa AbstractDict || return nothing
	include = _cmn_mapping_get(opts, :include)
	if length(opts) == 1
		(include isa AbstractVector && length(include) == 3 && all(_fin_isfinite_real, include) &&
			include[1] == include[3] && include[1] < include[2]) || return nothing
		return (Float64(include[1]), Float64(include[2]))
	end
	length(opts) == 3 || return nothing
	lo = _cmn_mapping_get(opts, :clipmin)
	hi = _cmn_mapping_get(opts, :clipmax)
	(_fin_isfinite_real(lo) && _fin_isfinite_real(hi) && lo < hi) || return nothing
	(include isa AbstractVector && length(include) == 2 &&
		_fin_isreal(include[1]) && _fin_isreal(include[2]) &&
		include[1] == lo && include[2] == hi) || return nothing
	return (Float64(lo), Float64(hi))
end

# On an equal-aspect axis the range itself is written and the signature only marks
# it: with a clip there, Autoscale and a double click emptied the plot area or cut
# off half of the data (plotly.js clips the range and then fits the axis to it).
_fin_sticky_signature(lo::Float64, hi::Float64, aspect::Bool) =
	aspect ? attr(include = [lo, hi, lo]) : attr(clipmin = lo, clipmax = hi, include = [lo, hi])
_fin_sticky_clips(axis) = _cmn_mapping_get(_fin_field(axis, :autorangeoptions), :clipmin) !== nothing

function _fin_range_pair(range)
	(range isa AbstractVector || range isa Tuple) && length(range) == 2 || return nothing
	(_fin_isfinite_real(range[1]) && _fin_isfinite_real(range[2])) || return nothing
	return (Float64(range[1]), Float64(range[2]))
end

_fin_close(a::Float64, b::Float64, scale::Float64) = abs(a - b) <= 1e-9 * max(scale, 1e-300)

# How the range of axis `axis` (a group root) is decided:
# - `(:auto, reversed)`: plotly autoranges it (`autorange` true or "reversed",
#   or neither `autorange` nor `range` given; an image trace reverses a y axis
#   by default, `implicit_reversed`);
# - `(:pinned, reversed)`: `_finalize_figure!` fixed it to its own clip (see
#   `_fin_sticky_updates!`);
# - `(:explicit, false)`: anything else - a user range, `autorange = false`,
#   "min"/"max" partial autoranges. Never touched.
function _fin_axis_mode(axis, clip, islog::Bool, implicit_reversed::Bool)
	auto = _fin_field(axis, :autorange)
	range = _fin_field(axis, :range)
	auto === true && return (:auto, false)
	_fin_string(auto) == "reversed" && return (:auto, true)
	auto === nothing && range === nothing && return (:auto, implicit_reversed)
	# A clip left from before the axis became logarithmic can reach <= 0: no
	# log view, so not a pin of ours (the sticky pass then removes it).
	if auto === false && clip !== nothing && !(islog && clip[1] <= 0)
		pair = _fin_range_pair(range)
		if pair !== nothing
			lo, hi = islog ? (log10(clip[1]), log10(clip[2])) : clip
			scale = abs(hi - lo)
			_fin_close(pair[1], lo, scale) && _fin_close(pair[2], hi, scale) && return (:pinned, false)
			_fin_close(pair[1], hi, scale) && _fin_close(pair[2], lo, scale) && return (:pinned, true)
		end
	end
	return (:explicit, false)
end

# Axes tied by an aspect constraint: `scaleanchor` in either direction, and
# the y axis of an image trace without a `scaleanchor` entry (plotly.js
# anchors it to its x axis by default and constrains both to the domain).
function _fin_aspect_axes(layout::Layout, accs)
	linked = Set{Symbol}()
	for (key, axis) in layout.fields
		_fin_is_axis_key(key) || continue
		target = _fin_axis_key(_fin_field(axis, :scaleanchor))
		target === nothing && continue
		push!(linked, key)
		push!(linked, target)
	end
	for (key, acc) in _fin_axis_records(accs)
		acc.image_x === nothing && continue
		_fin_field(get(layout.fields, key, nothing), :scaleanchor) === nothing || continue
		push!(linked, key)
		push!(linked, acc.image_x)
	end
	return linked
end

# The sticky view of an axis group: the union of the field extents and the
# overlays' anchor extents (D16: an overlay with anchor points counts them,
# not its glyphs; any other overlay its drawn extent), padded by
# `_FIN_OVERLAY_PAD` of the span on each side where an overlay reaches past
# the fields (in log10 units on a log axis). Data units.
function _fin_padded_extent(acc::_FinAxisAcc, islog::Bool)
	lo, hi = acc.alo, acc.ahi
	field = isfinite(acc.flo) && isfinite(acc.fhi)
	# D13: quiver/streamline glyphs without a field are all overlay (their
	# drawn extent, in `alo/ahi` by `_fin_sticky_updates!`), padded on both
	# sides: plotly.js autoranges line traces without padding, which cuts the
	# arrowheads at the frame.
	(field || acc.glyphs) || return (lo, hi)
	tol(v) = 1e-12 * max(abs(v), 1.0)
	l(v) = islog ? log10(v) : v
	span = l(hi) - l(lo)
	span > 0 || return (lo, hi)
	pad = _FIN_OVERLAY_PAD * span
	lo_out = !field || lo < acc.flo - tol(acc.flo)
	hi_out = !field || hi > acc.fhi + tol(acc.fhi)
	new_lo = lo_out ? (islog ? exp10(log10(lo) - pad) : lo - pad) : lo
	new_hi = hi_out ? (islog ? exp10(log10(hi) + pad) : hi + pad) : hi
	# Markers and text beside glyphs keep the room plotly.js gives them.
	if !field && acc.plo <= acc.phi && !(islog && acc.plo <= 0)
		wide = _FIN_AUTORANGE_PAD * span
		new_lo = min(new_lo, islog ? exp10(log10(acc.plo) - wide) : acc.plo - wide)
		new_hi = max(new_hi, islog ? exp10(log10(acc.phi) + wide) : acc.phi + wide)
	end
	return (new_lo, new_hi)
end

# The sticky-range updates (`relayout!` keys) of a figure.
#
# An autoranging axis group (`matches` root and members) whose traces include
# a tight field, no loose field and nothing whose extent is not computed here
# gets the signature `autorangeoptions = {clipmin = lo, clipmax = hi,
# include = [lo, hi]}` on every member: [lo, hi] is the union of the field
# extents and of all other data on the group. plotly then autoranges to exactly
# [lo, hi] (render probe p3: linear, log in data units, reversed, matched).
#
# On an aspect-constrained group plotly.js re-derives the autorange
# from the padded data extremes while it enforces the constraint, ignoring
# the clip (probe p7: heatmap + one marker outside, clip [-0.05, 5.5] gave
# x = [-0.05, 2.725]). There the root is pinned instead: `autorange = false`
# and `range` = the clip (log10 on a log axis, descending when it was
# reversed), next to a signature without a clip, which marks the range as ours.
#
# A group that stops qualifying gets the signature removed and, if pinned, its
# autorange back. User ranges and user `autorangeoptions` are never touched.
function _fin_sticky_updates!(updates::Dict{Symbol, Any}, p::Plot, accs = _fin_collect_axes(p))
	layout = p.layout
	fields = layout.fields
	groups = Dict{Symbol, Vector{Symbol}}()
	# Groups of the axes the figure has: plotly.js drops a `matches` naming a
	# missing axis, and writing the group's clip to that "root" created the
	# axis (`xaxis_matches = "x5"` gave the layout an `xaxis5`, whose
	# autorange the next finalize wrote).
	referenced = _fin_trace_axis_keys(p.data)
	exists(key) = haskey(fields, key) || key in referenced || haskey(accs, key)
	for key in union(keys(accs), (k for k in keys(fields) if _fin_is_axis_key(k)))
		root = _fin_match_root(fields, key, exists)
		root === nothing && continue
		members = get!(Vector{Symbol}, groups, root)
		key in members || push!(members, key)
		root in members || push!(members, root)
	end
	aspect = _fin_aspect_axes(layout, accs)
	for (root, members) in groups
		root_axis = get(fields, root, nothing)
		any(m -> (axis = get(fields, m, nothing);
			_fin_field(axis, :autorangeoptions) !== nothing && _fin_sticky_clip(axis) === nothing),
			members) && continue
		islog = _fin_axis_type(layout, root) == "log"
		any(m -> (_fin_axis_type(layout, m) == "log") != islog, members) && continue
		records = _fin_axis_records(accs)
		acc = _FinAxisAcc()
		for member in members
			macc = get(records, member, nothing)
			macc === nothing && continue
			acc.tight |= macc.tight
			acc.loose |= macc.loose
			acc.glyphs |= macc.glyphs
			acc.unsupported |= macc.unsupported
			macc.image_x === nothing || (acc.image_x = macc.image_x)
		end
		clip = _fin_sticky_clip(root_axis)
		implicit_reversed = String(root)[1] == 'y' && acc.image_x !== nothing
		mode, reversed = _fin_axis_mode(root_axis, clip, islog, implicit_reversed)
		mode === :explicit && continue
		# Extents are scanned only for the groups that can be sticky (Z81).
		if (acc.tight || acc.glyphs) && !acc.loose && !acc.unsupported
			for member in members
				macc = get(accs, member, nothing)
				macc === nothing && continue
				acc.unsupported |= macc.unsupported
				acc.lo = min(acc.lo, macc.lo)
				acc.hi = max(acc.hi, macc.hi)
				acc.alo = min(acc.alo, macc.alo)
				acc.ahi = max(acc.ahi, macc.ahi)
				acc.flo = min(acc.flo, macc.flo)
				acc.fhi = max(acc.fhi, macc.fhi)
				acc.plo = min(acc.plo, macc.plo)
				acc.phi = max(acc.phi, macc.phi)
			end
			# Glyphs without a field: the view is what everything draws (D13).
			if !acc.tight
				acc.alo, acc.ahi = acc.lo, acc.hi
			end
		end
		sticky = (acc.tight || acc.glyphs) && !acc.loose && !acc.unsupported &&
			isfinite(acc.alo) && isfinite(acc.ahi) && acc.alo < acc.ahi &&
			(!islog || acc.alo > 0)
		if sticky
			lo, hi = _fin_padded_extent(acc, islog)
			pinned = any(in(aspect), members)
			for member in members
				axis = get(fields, member, nothing)
				_fin_sticky_clip(axis) == (lo, hi) && _fin_sticky_clips(axis) != pinned && continue
				updates[Symbol(member, :_autorangeoptions)] = _fin_sticky_signature(lo, hi, pinned)
			end
			if pinned
				l, h = islog ? (log10(lo), log10(hi)) : (lo, hi)
				want = reversed ? [h, l] : [l, h]
				_fin_field(root_axis, :autorange) === false ||
					(updates[Symbol(root, :_autorange)] = false)
				_fin_range_pair(_fin_field(root_axis, :range)) == (want[1], want[2]) ||
					(updates[Symbol(root, :_range)] = want)
			elseif mode === :pinned
				updates[Symbol(root, :_autorange)] = reversed ? "reversed" : true
				updates[Symbol(root, :_range)] = nothing
			end
		else
			for member in members
				_fin_sticky_clip(get(fields, member, nothing)) === nothing && continue
				updates[Symbol(member, :_autorangeoptions)] = nothing
			end
			if mode === :pinned
				updates[Symbol(root, :_autorange)] = reversed ? "reversed" : true
				updates[Symbol(root, :_range)] = nothing
			end
		end
	end
	return updates
end

# ---------------------------------------------------------------------------
# Writing (transaction-aware)
# ---------------------------------------------------------------------------

# Where `_finalize_figure!` writes. `readonly` holds the trace objects it must
# not write: on the append-only fast path the traces that existed before the
# mutation are the live ones. `clone_readonly` (export copies) replaces such a
# trace by a private clone instead.
struct _FinContext
	target::Any
	p::Plot
	sf::Union{Nothing, SubplotFigure}
	readonly::Union{Nothing, Base.IdSet{Any}}
	clone_readonly::Bool
	size::Union{Nothing, NTuple{2, Float64}}
	# The traces of the figure before the mutation, in order (`live`).
	before::Union{Nothing, Vector{Any}}
	insets::Vector{Any}                 # `_fin_insets`
	inset_hosts::Set{Symbol}            # x axes of the cells hosting an inset
	grid::Base.RefValue{Any}            # `_fin_grid_layout` cache
	# Trace bars this run placed without our mark (`release`): their mark
	# was dropped here, not by the mutation (`_room_vacated!`).
	released::Set{Int}
	# A write to a `readonly` trace this run needs raises
	# `_FinNeedsFullStaging` instead of being skipped (`_fin_live_skip!`).
	strict::Bool
	# The titles each axis showed in this run (`_fin_wrap_axis_titles!`).
	wrap_seen::Dict{Symbol, Set{String}}
	# Results of the run that no write of the run changes, keyed by what they
	# depend on (`_fin_legend_reserve`: the container legends' boxes).
	memo::Dict{Any, Any}
end

# Raised by a strict run (`_finalize_figure!(...; strict = true)`) on the
# append-only fast path when the figure needs a write to a trace it shares
# with the live figure (a colorbar to move, its ticks to thin): the caller
# stages the call in full instead, so the figure is settled after it.
struct _FinNeedsFullStaging <: Exception end

Base.showerror(io::IO, ::_FinNeedsFullStaging) = print(io,
	"_finalize_figure!: the figure needs a write to a trace shared with the live figure; stage the call in full.")

# A write to a trace shared with the live figure that this run cannot make:
# a strict run raises `_FinNeedsFullStaging`, any other leaves the trace (and
# the cell whose decoration it is) as it is.
function _fin_live_skip!(ctx)
	ctx.strict && throw(_FinNeedsFullStaging())
	return nothing
end

# The layout of the bare subplot grid (`_plotlysupply_subplot_layout`): the
# grid rectangle of every cell. Computed once per finalize.
function _fin_grid_layout(ctx::_FinContext)
	ctx.grid[] === nothing && (ctx.grid[] = _plotlysupply_subplot_layout(ctx.p.layout.subplots))
	return ctx.grid[]
end

_fin_trace_writable(ctx::_FinContext, index::Int) =
	ctx.readonly === nothing || ctx.clone_readonly || !(ctx.p.data[index] in ctx.readonly)

function _fin_restyle!(ctx::_FinContext, index::Int, updates::Dict{Symbol, Any})
	isempty(updates) && return nothing
	trace = ctx.p.data[index]
	if ctx.readonly !== nothing && trace in ctx.readonly
		# A strict run restages the call in full (`_fin_live_skip!`).
		ctx.clone_readonly || _fin_live_skip!(ctx)
		ctx.clone_readonly || throw(ArgumentError(
			"_finalize_figure!: trace $(index) is shared with the live figure and cannot be written here.",
		))
		ctx.p.data[index] = _clone_trace_for_mutation(trace, IdDict{Any, Any}())
	end
	target = ctx.target
	# perf-01 (restyle half): one Dict of plotly property paths
	# (`colorbar_x` -> `colorbar.x`, set nested; a raw `colorbar_x` key
	# would be stored literally), as `_fin_relayout!` does. Splatting the
	# updates as keywords compiled `restyle!` again for every new key set.
	paths = _fin_property_paths(updates)
	if target isa SyncPlot
		restyle!(target, index, paths)
	else
		restyle!(_plot_obj(target), index, paths)
	end
	return nothing
end

function _fin_relayout!(ctx::_FinContext, updates::Dict{Symbol, Any})
	isempty(updates) && return false
	_fin_forget_labels!(ctx, updates)
	# The run's writes keep the layout's `fields` dict: `relayout!` of a Plot
	# below a container (`coloraxis.colorbar.ypad`) commits a new dict, and a
	# SubplotFigure call, which stages its figure and maps the staged objects
	# back onto the live ones through that dict, then committed copies of
	# every layout object the user holds (S-api-export-2). A live window
	# commits through its own transaction.
	layout = ctx.target isa SyncPlot ? nothing : ctx.p.layout
	fields = layout isa Layout ? layout.fields : nothing
	relayout!(ctx.target, _fin_property_paths(updates))
	if fields !== nothing && layout.fields !== fields && typeof(layout.fields) === typeof(fields)
		# A staged run (`live` given: its layout containers are the staging
		# copies) keeps every container it replaces; a run on the figure
		# itself writes new ones below `fields`, so an object the caller
		# holds keeps its contents (sci_finalize Q26 reads a margin before).
		written = layout.fields
		if ctx.before === nothing
			empty!(fields)
			merge!(fields, written)
		else
			_fin_keep_container!(fields, written, IdDict{Any, Any}())
		end
		setfield!(layout, :fields, fields)
	end
	return true
end

# `old` brought to the contents of `new`, the container `relayout!` wrote in
# its place, and returned: a dict or attribute the write replaced keeps its
# identity, at every depth (`coloraxis` and the `meta` that aliases it, not
# only `fields`), so the user's aliases into the layout stay one object after
# the call commits (layout_merge_preservation: a kept `fields` holding a new
# `meta` committed the staged copies the new `meta` held). Anything else
# (an array, a value) is `new`; `done` maps each new container to its kept one.
function _fin_keep_container!(old, new, done::IdDict{Any, Any})
	(old === new || !(new isa _BuiltinMutationDict || new isa PlotlyBase.PlotlyAttribute)) && return new
	haskey(done, new) && return done[new]
	typeof(old) === typeof(new) || return new
	done[new] = old
	if new isa PlotlyBase.PlotlyAttribute
		kept = _fin_keep_container!(old.fields, new.fields, done)
		kept === old.fields || (old.fields = kept)
		return old
	end
	kept = [k => (haskey(old, k) ? _fin_keep_container!(old[k], v, done) : get(done, v, v)) for (k, v) in new]
	for k in collect(keys(old))
		haskey(new, k) || delete!(old, k)
	end
	for (k, v) in kept
		(haskey(old, k) && old[k] === v) || (old[k] = v)
	end
	return old
end

# perf-01: the `relayout!` keys of `updates` (`legend2_x`) as one Dict of
# plotly property paths (`legend2.x`, which `relayout!` sets nested, a
# `nothing` removing the key). Splatting the Dict as keywords made a new
# NamedTuple type per key set, and `relayout!` was compiled again for each
# (0.3 s per new cell of a grid). A path below a container the same update
# replaces is written into that container, so the order of the Dict does not
# matter.
function _fin_property_paths(updates::Dict{Symbol, Any})
	paths = Dict{Symbol, Any}()
	for (key, value) in updates
		paths[Symbol(replace(String(key), '_' => '.'))] = value
	end
	for key in collect(keys(paths))
		parts = split(String(key), '.')
		for n in 1:(length(parts) - 1)
			parent = Symbol(join(parts[1:n], '.'))
			container = get(paths, parent, nothing)
			container isa AbstractDict || continue
			inner = paths[parent] = copy(container)
			for part in parts[(n + 1):(end - 1)]
				child = get(inner, Symbol(part), nothing)
				child = child isa AbstractDict ? copy(child) : Dict{Symbol, Any}()
				inner[Symbol(part)] = child
				inner = child
			end
			value = paths[key]
			value === nothing ? delete!(inner, Symbol(parts[end])) : (inner[Symbol(parts[end])] = value)
			delete!(paths, key)
			break
		end
	end
	return paths
end

# ---------------------------------------------------------------------------
# Pixel estimates (M3/M4): margins, tick labels, colorbar widths
# ---------------------------------------------------------------------------

# plotly.js `layout.margin` defaults.
const _FIN_PLOTLY_MARGIN = (l = 80.0, r = 80.0, t = 100.0, b = 80.0)
# An automargin push of P px (labels, titles, colour bars reaching P px past the
# plot area) makes the margin P + `min(12, margin.l, margin.r, margin.t,
# margin.b)` px (plots.js `autoMargin`): P + 12 px in the default style, P + 4 px
# under the 4 px margins of the journal styles. Counted as 12 there, the plot was
# planned up to 8 px off the drawn one, and a caption at the left edge of the
# page began 7 px beyond it.
_fin_automargin_pad(base) = min(12.0, base.l, base.r, base.t, base.b)
_fin_automargin_pad(layout::Layout) = _fin_automargin_pad(_fin_margins_base(layout))
# Measured px of an axis title (font size f) added to the tick-label push:
# 15.5 + 0.7 f (probe p5: f = 10, 14, 20, 28 added 22, 25, 29, 35 px).
const _FIN_TITLE_BASE = 15.5
const _FIN_TITLE_PER_PX = 0.7
# Gap between the plot area of an equal-aspect cell and its colorbar, as a
# fraction of the plot-area width (the subplot cell value, spec F5).
const _FIN_CBAR_PAD = 0.01
# Gap between two colorbars placed side by side, in px.
const _FIN_CBAR_GAP = 6.0

function _fin_margins_base(layout::Layout)
	margin = get(layout.fields, :margin, nothing)
	get_side(side, default) = (v = _cmn_mapping_get(margin, side);
		_fin_isfinite_real(v) && v >= 0 ? Float64(v) : default)
	return (
		l = get_side(:l, _FIN_PLOTLY_MARGIN.l),
		r = get_side(:r, _FIN_PLOTLY_MARGIN.r),
		t = get_side(:t, _FIN_PLOTLY_MARGIN.t),
		b = get_side(:b, _FIN_PLOTLY_MARGIN.b),
	)
end

function _fin_font_size(layout::Layout)
	size = _cmn_mapping_get(get(layout.fields, :font, nothing), :size)
	return _fin_isfinite_real(size) && size > 0 ? Float64(size) : 12.0
end

function _fin_mapping_font_size(mapping, key::Symbol, default::Float64)
	size = _cmn_mapping_get(_cmn_mapping_get(mapping, key), :size)
	return _fin_isfinite_real(size) && size > 0 ? Float64(size) : default
end

# Visible characters of a tick or title text: the tags plotly.js styles
# (`_fin_markup_tag`), `$` delimiters and TeX braces/scripts dropped, a TeX
# command counted as one glyph, and an entity plotly.js decodes
# (`_FIN_ENTITY`, `_text_entity_char`) as the one character it stands for:
# the `&#36;` of an escaped dollar counted five.
function _fin_text_chars(text)
	s = text isa AbstractString ? String(text) : string(text)
	occursin('<', s) && (s = replace(s, r"<[^<>]*>" => _fin_markup_tag))
	occursin('&', s) && (s = replace(s, _FIN_ENTITY => _fin_entity_glyph))
	s = replace(s, r"\\[A-Za-z]+" => "x", r"[\$\{\}\^_]" => "")
	return length(s)
end

# A tick label given as text, in characters of 0.6 em (what plotly.js' own
# labels, whose text is not known, are counted at): from its width in the
# figure's font, measured at 100 px, where glyph rounding does not show.
_fin_label_chars(text) = _text_extent(text isa AbstractString ? text : string(text), 100.0)[1] / 60

# A `<…>` holding no other `<` or `>` (plotly.js svg_text_utils
# SPLIT_TAGS) is dropped when plotly styles it, its name (after `<` or `</`,
# up to a space or the `>`, in any case: ONE_TAG) one of
# `_MATHTEXT_HTML_TAGS`, as `_text_plain_run` reads it; any other is drawn as
# written: every `<…>` was dropped, and "p<0.05 (n>30)" counted 4 characters
# for its 13.
function _fin_markup_tag(tag::AbstractString)
	m = match(r"^</?([^ >]*)", tag)
	return m !== nothing && lowercase(m.captures[1]) in _MATHTEXT_HTML_TAGS ? "" : tag
end

# An HTML entity as plotly.js reads one in SVG text (svg_text_utils
# convertEntities); `_fin_entity_glyph` replaces one it decodes by a
# character that counts as one glyph and leaves any other as written.
const _FIN_ENTITY = r"&(?:#[0-9]+|#x[0-9A-Fa-f]+|[a-z]+);"
_fin_entity_glyph(entity::AbstractString) =
	_text_entity_char(SubString(entity, 2, lastindex(entity) - 1)) === nothing ? entity : "x"

# Characters of a tick label of value `v` printed with `decimals` decimals:
# plotly's default exponent format abbreviates 10^4 and up as k, M, G;
# `abbreviate = false` (exponentformat "none") writes every digit. A number
# written out gets the thousands separators of plotly.js numSeparate when it
# has more than four digits, or four and decimals ("50,000", "1,234.5").
function _fin_number_chars(v::Float64, decimals::Int; abbreviate::Bool = true)
	a = abs(v)
	sign = v < 0 ? 1 : 0
	# plotly writes "Infinity".
	isfinite(a) || return sign + 8
	if a >= 1e4 && abbreviate
		digits = floor(Int, log10(a)) + 1
		return sign + (digits - 1) % 3 + 2
	end
	whole = a < 1 ? 1 : floor(Int, log10(a)) + 1
	separators = whole > 4 || decimals > 0 ? div(whole - 1, 3) : 0
	return sign + whole + separators + (decimals > 0 ? decimals + 1 : 0)
end

# Characters of the decade 10^p written out ("0.001", "1000", "10,000",
# separators as `_fin_number_chars`), or, with `abbreviate`, abbreviated from
# 10^4 on as `_fin_number_chars` counts it ("10k"). Counted from p: 10^p
# overflows Float64 past p = 308 (a log axis over data up to 1e300 is padded
# to 10^317).
_fin_decade_chars(p::Int; abbreviate::Bool = false) =
	abbreviate && p >= 4 ? p % 3 + 2 : p < 0 ? 2 - p : p + 1 + (p > 3 ? div(p, 3) : 0)

# Decimals of plotly's label of an explicit tick value `v`: plotly.js
# formats array ticks on a step a hundred times finer than the automatic one
# (axes.js prepTicks) and numFormat drops trailing zeros, so each value
# shows the decimals it has ("0.125" next to "0.25"), at most 6 here.
_fin_value_decimals(v::Float64) =
	isinteger(v) ? 0 : something(findfirst(k -> isapprox(round(v; digits = k), v; rtol = 1e-9), 1:6), 6)

# Characters of plotly's power-format label of `v` on a linear axis whose
# largest |value| shown is `top` ("−0.25×10⁴": plotly.js axes.js
# autoTickRound factors 10^e out of every label once |e| > minexponent; the
# mantissa drops trailing zeros, the exponent is drawn at 70 % size), or
# `nothing` when plotly writes the plain number. D21 makes "power" the default
# of every PlotlySupply template.
function _fin_power_chars(v::Float64, top::Float64, minexponent::Float64)
	(isfinite(top) && top > 0) || return nothing
	e = floor(Int, log10(top) + 0.01)
	abs(e) > minexponent || return nothing
	v == 0 && return 1
	x = abs(v) / exp10(e)
	d = something(findfirst(k -> isapprox(round(x; digits = k), x; rtol = 1e-9), 0:6), 7) - 1
	return (v < 0) + ndigits(floor(Int, x)) + (d > 0 ? d + 1 : 0) + 3 +
		ceil(Int, 0.7 * (ndigits(abs(e)) + (e < 0)))
end

# plotly's automatic tick step: about one tick per 40 px on a vertical axis
# and per 80 px on a horizontal one (4 to 10 ticks, axes.js prepTicks), the
# rough step rounded up as plotly rounds it (`_fin_plotly_step`).
function _fin_nice_step(span::Float64, len_px::Float64, vertical::Bool)
	count = clamp(len_px / (vertical ? 40.0 : 80.0), 4.0, 9.0) + 1
	rough = span / count
	(rough > 0 && isfinite(rough)) || return 1.0
	return _fin_plotly_step(rough)
end

# plotly.js (axes.js autoTicks with Lib.roundUp) rounds a rough tick
# step to the first of 2, 5 and 10 times the power of ten at or below it
# that is STRICTLY greater, so a rough step of exactly 0.5 becomes 1 (render
# probes: a y axis over [0, 2.5] at 100 px, five ticks asked, is labelled
# 0/1/2; a colour bar over [0.25, 1.25] asked for two ticks showed "1"
# alone). The power of ten is computed as plotly computes it (log / LN10).
function _fin_plotly_step(rough::Float64)
	base = 10.0^floor(log(rough) / log(10.0))
	ratio = rough / base
	return (ratio < 2 ? 2.0 : ratio < 5 ? 5.0 : 10.0) * base
end

# Characters (at the tick font size) of plotly's label of the decade 10^p on
# a log axis (plotly.js axes.js formatLog with whole-decade ticks):
# "10<sup>−p</sup>" drawn at 1.25 font sizes, the exponent at 70 %, for
# exponentformat "power" (and "SI"/"B" past 10^14 / 10^-15); "1e−p" for
# "e"/"E" past 10^±2; a number of at most three digits with an SI suffix
# ("100µ", "10k") for "SI"/"B" past 10^±minexponent; else the number written
# out ("none": 10^-15 is "0.000000000000001", 10^5 is "100,000").
function _fin_log_label_chars(p::Int, format::AbstractString, minexponent::Float64)
	si = format == "SI" || format == "B"
	if format == "power" || (si && (p > 14 || p < -15))
		p == 0 && return 2
		p == 1 && return 3
		return ceil(Int, 1.25 * (2 + 0.7 * (ndigits(abs(p)) + (p < 0 ? 1 : 0))))
	elseif (format == "e" || format == "E") && abs(p) > 2
		return 3 + ndigits(abs(p))
	elseif si && abs(p) > minexponent
		return 4
	end
	return _fin_decade_chars(p)
end

# Widest tick label (characters) of an axis or colorbar mapping showing
# [lo, hi] (l-units: log10 on a log axis) over `len_px`.
function _fin_tick_chars(mapping, lo::Float64, hi::Float64, len_px::Float64, islog::Bool, vertical::Bool)
	_cmn_mapping_get(mapping, :showticklabels) === false && return 0
	text = _cmn_mapping_get(mapping, :ticktext)
	if (text isa AbstractVector || text isa Tuple) && !isempty(text)
		return maximum(_fin_label_chars, text)
	end
	extra = 0
	for key in (:tickprefix, :ticksuffix)
		affix = _cmn_mapping_get(mapping, key)
		affix isa AbstractString && (extra += _fin_text_chars(affix))
	end
	# Linear labels: "power" factors out an exponent; unset (the template's
	# choice, "power" in PlotlySupply's) counts the wider of power and "B".
	format = _fin_string(_cmn_mapping_get(mapping, :exponentformat))
	minexponent = _cmn_mapping_get(mapping, :minexponent)
	minexponent = _fin_isfinite_real(minexponent) ? Float64(minexponent) : 3.0
	label_chars(v, decimals, top) = begin
		plain = _fin_number_chars(v, decimals; abbreviate = format != "none")
		power = format in (nothing, "power") ? _fin_power_chars(v, top, minexponent) : nothing
		power === nothing ? plain : format === nothing ? max(power, plain) : power
	end
	# A d3 `tickformat` plotly.js can read writes every label
	# (`_fin_d3_chars`; plotly.js then ignores `exponentformat`): "0.01260"
	# for ".4r", where the labels were counted as plotly's own "0.0126".
	d3 = _fin_d3_spec(_cmn_mapping_get(mapping, :tickformat))
	values = _cmn_mapping_get(mapping, :tickvals)
	if (values isa AbstractVector || values isa Tuple) && !isempty(values)
		reals = [Float64(v) for v in values if _fin_isfinite_real(v)]
		isempty(reals) && return 4 + extra
		d3 === nothing || return maximum(v -> _fin_d3_chars(v, d3), reals) + extra
		top = maximum(abs, reals)
		return maximum(v -> label_chars(v, _fin_value_decimals(v), top), reals) + extra
	end
	# errors-inputs-10: limits whose span overflows (+-1e308) estimate no labels.
	(isfinite(lo) && isfinite(hi) && hi > lo && isfinite(hi - lo)) || return 4 + extra
	if islog
		decades = floor(Int, lo):ceil(Int, hi)
		# A d3 `tickformat` writes the decades (10^e as a number); so does an
		# "L<step>" dtick (linear steps in log space), as plain numbers.
		d3 === nothing || return maximum(e -> abs(e) <= 300 ? _fin_d3_chars(exp10(e), d3) :
			_fin_decade_chars(e; abbreviate = false), decades) + extra
		dtick = _cmn_mapping_get(mapping, :dtick)
		plain = dtick isa AbstractString && startswith(dtick, "L")
		plain && return maximum(e -> _fin_decade_chars(e; abbreviate = format != "none"), decades) + extra
		return maximum(e -> _fin_log_label_chars(e, something(format, "B"), minexponent), decades) + extra
	end
	dtick = _cmn_mapping_get(mapping, :dtick)
	step = _fin_isfinite_real(dtick) && dtick > 0 ? Float64(dtick) :
		_fin_nice_step(hi - lo, max(len_px, 1.0), vertical)
	(isfinite(step) && step > 0) || return 4 + extra
	decimals = max(0, -floor(Int, log10(step) + 1e-9))
	chars = 1
	first = ceil(lo / step - 1e-9)
	count = 0
	k = first
	top = max(abs(lo), abs(hi))
	while k * step <= hi + 1e-9 * step && count < 60
		chars = max(chars, d3 === nothing ? label_chars(k * step, decimals, top) : _fin_d3_chars(k * step, d3))
		k += 1
		count += 1
	end
	return chars + extra
end

# ---------------------------------------------------------------------------
# d3 tick formats (N11): characters of a label plotly.js writes with a
# `tickformat`. plotly.js adjusts the string first (lib
# adjustFormat) and hands it to d3-format 1.4; a format d3 refuses makes
# plotly.js write its own labels.
# ---------------------------------------------------------------------------

# [[fill]align][sign][symbol][0][width][,][.precision][~][type] (d3-format).
const _FIN_D3_FORMAT = r"^(?:(.)?([<>=^]))?([+\-( ])?([$#])?(0)?([0-9]+)?(,)?(?:\.([0-9]+))?(~)?([a-zA-Z%])?$"

# The format plotly.js hands to d3-format for `tickformat` `spec` (lib
# adjustFormat): a tilde goes after the sign of a format that holds `f`, `p`,
# `s` or `&` and does not go on with `~ , . 0 $ #`; before a width ("10.2f"
# becomes "~10.2f") d3 refuses it, and plotly.js writes its own labels.
function _fin_d3_adjusted(spec::AbstractString)
	(occursin(r"^\d[.]\df", spec) || occursin(r"[.]\d%", spec)) && return String(spec)
	spec == "0.f" && return "~f"
	occursin(r"^\d%", spec) && return "~%"
	occursin(r"^\ds", spec) && return "~s"
	sign = match(r"^[+\-( ]?", spec).match
	rest = SubString(spec, 1 + ncodeunits(sign))
	(!occursin(r"^[~,.0$#]", rest) && occursin(r"[&fps]", rest)) && return string(sign, "~", rest)
	return String(spec)
end

# The parts of a `tickformat` that set the characters of a label, or
# `nothing` when there is no format, d3 refuses it, or its type is not one
# counted here (b, o, x, X, c: plotly.js writes the label, estimated as
# without a format). The type defaults as in d3-format: none (and an
# unknown letter) is "g" with 12 digits and trailing zeros trimmed, "n" is
# "g" with thousands separators.
function _fin_d3_spec(spec)
	(spec isa AbstractString && !isempty(spec)) || return nothing
	m = match(_FIN_D3_FORMAT, _fin_d3_adjusted(spec))
	m === nothing && return nothing
	_, _, sign, symbol, _, width, comma, precision, trim, type = m.captures
	type = type === nothing ? "" : String(type)
	trimmed, grouped = trim !== nothing, comma !== nothing
	type in ("b", "o", "x", "X", "c") && return nothing
	if type == "n"
		grouped, type = true, "g"
	elseif !(type in ("e", "f", "g", "r", "s", "%", "p", "d"))
		precision === nothing && (precision = "12")
		trimmed, type = true, "g"
	end
	# A precision or width past Int is as clamped as d3 clamps it (a width
	# beyond any label's: `_FIN_D3_MAX_WIDTH`).
	p = precision === nothing ? 6 : something(tryparse(Int, precision), typemax(Int))
	p = type in ("g", "r", "s", "p") ? clamp(p, 1, 21) : clamp(p, 0, 20)
	w = width === nothing ? 0 : min(something(tryparse(Int, width), typemax(Int)), _FIN_D3_MAX_WIDTH)
	return (type = type, precision = p, trimmed = trimmed, grouped = grouped,
		sign = something(sign, "-"), currency = symbol == "\$", width = w)
end
const _FIN_D3_MAX_WIDTH = 10_000

# Integer digits of `x >= 0`, at least one.
_fin_int_digits(x::Float64) = x < 1 ? 1 : x < 1e15 ? ndigits(floor(Int, x)) : floor(Int, log10(x)) + 1

# Decimals left of `x >= 0`, written with `p`, once trailing zeros go.
function _fin_trimmed_decimals(x::Float64, p::Int)
	for k in 0:p
		isapprox(round(x; digits = k), x; rtol = 1e-12, atol = 0.5 * exp10(-p)) && return k
	end
	return p
end

# The exponent of the leading digit of `x > 0` rounded to `p` significant
# digits (0.999 at 2 digits is 1.0: exponent 0).
function _fin_sig_exponent(x::Float64, p::Int)
	x == 0 && return 0
	e = floor(Int, log10(x))
	round(x; sigdigits = p) >= exp10(e + 1) && (e += 1)
	return e
end

# The significant digits of `x` at `p` left once trailing zeros go.
function _fin_sig_trimmed(x::Float64, p::Int)
	x == 0 && return 1
	r = round(x; sigdigits = p)
	for k in 1:p
		isapprox(round(r; sigdigits = k), r; rtol = 1e-12) && return k
	end
	return p
end

# Characters of `v` written with the d3 format `spec` (`_fin_d3_spec`), as
# d3-format 1.4 writes it (checked against plotly.js renders of the
# types e, f, g, r, s, %, p, d and none with precision, `~`, `,`, `$`, signs
# and widths): f/% fixed decimals, e/g/r/s/p significant digits (g in
# exponent form below 1e-6 or from 10^precision), s with its SI prefix,
# % and p with "%", no sign on a number written as 0.
function _fin_d3_chars(v::Float64, spec)
	isfinite(v) || return 8
	x = abs(v)
	type, p, trimmed = spec.type, spec.precision, spec.trimmed
	type in ("%", "p") && (x *= 100)
	zero = x == 0
	intdig, suffix = 1, type in ("%", "p") ? 1 : 0
	# A percentage past floatmax is written "Infinity%" (JavaScript's toFixed).
	isfinite(x) || return max((v < 0) + 8 + suffix, spec.width)
	if type in ("f", "%")
		r = round(x; digits = p)
		# Rounding a huge number to many decimals overflows; it has none.
		isfinite(r) || (r = x)
		zero = r == 0
		d = trimmed ? _fin_trimmed_decimals(r, p) : p
		intdig = _fin_int_digits(r)
		body = intdig + (d > 0 ? d + 1 : 0)
	elseif type == "d"
		zero = round(x) == 0
		intdig = _fin_int_digits(round(x))
		body = intdig
	elseif type == "e"
		e = _fin_sig_exponent(x, p + 1)
		d = trimmed ? _fin_sig_trimmed(x, p + 1) - 1 : p
		body = 1 + (d > 0 ? d + 1 : 0) + 2 + ndigits(abs(e))
	elseif type == "g"
		e = _fin_sig_exponent(x, p)
		if !zero && (e < -6 || e >= p)
			d = trimmed ? _fin_sig_trimmed(x, p) - 1 : p - 1
			body = 1 + (d > 0 ? d + 1 : 0) + 2 + ndigits(abs(e))
		else
			d = zero ? (trimmed ? 0 : p - 1) : trimmed ? max(0, _fin_sig_trimmed(x, p) - 1 - e) : max(0, p - 1 - e)
			intdig = e < 0 ? 1 : e + 1
			body = intdig + (d > 0 ? d + 1 : 0)
		end
	else
		# r and p: decimal notation of `p` significant digits; s the same
		# after the SI prefix scaled the value
		e = zero ? 0 : _fin_sig_exponent(x, p)
		n = zero ? (trimmed ? 1 : p) : trimmed ? _fin_sig_trimmed(x, p) : p
		k = type == "s" ? clamp(fld(e, 3), -8, 8) : 0
		i = e - 3k + 1                         # integer digits
		body = if i == n
			n
		elseif i > n
			i                                  # zeros after the digits
		elseif i > 0
			n + 1                              # a point inside the digits
		else
			2 - i + (type == "s" ? max(0, p + i - 1) : n)   # "0.", zeros, digits
		end
		type == "s" && k != 0 && (suffix = 1)
		intdig = max(i, 1)
	end
	spec.grouped && (body += div(intdig - 1, 3))
	signs = v < 0 && !zero ? (spec.sign == "(" ? 2 : 1) : spec.sign in ("+", " ") ? 1 : 0
	return max(signs + spec.currency + body + suffix, spec.width)
end

_fin_title_text(mapping) = begin
	title = _cmn_mapping_get(mapping, :title)
	text = title isa AbstractString ? title : _cmn_mapping_get(title, :text)
	text isa AbstractString ? text : ""
end

function _fin_title_push(mapping, font::Float64)
	text = _fin_title_text(mapping)
	isempty(text) && return 0.0
	size = _fin_mapping_font_size(_cmn_mapping_get(mapping, :title), :font, _plotly_big_font(font))
	# Every further line of a multi-line title adds one line height, a math
	# title what it reaches beyond a plain line (`_axes_title_box_record!`).
	lines = 1 + count(_FIN_LINE_BREAK, text)
	return _fin_title_base(mapping) + _FIN_TITLE_PER_PX * size + (lines - 1) * _FIN_LINE_EM * size +
		sum(_text_math_overhang(text, size))
end

# D24: the measured base holds plotly_white's 15 px `title.standoff`; an
# axis's own standoff (the title gap of a sized style, or the user's) moves
# the title, and plotly's automargin push, by the difference (plotly.js
# axes.js: the push is `_depth + St(ax) + title.standoff`).
function _fin_title_base(mapping)
	standoff = _cmn_mapping_get(_cmn_mapping_get(mapping, :title), :standoff)
	return _fin_isfinite_real(standoff) && standoff >= 0 ?
		_FIN_TITLE_BASE + (Float64(standoff) - _FIN_TEMPLATE_TITLE_STANDOFF) : _FIN_TITLE_BASE
end
const _FIN_TEMPLATE_TITLE_STANDOFF = 15.0

# Line breaks plotly.js draws (svg_text_utils: `<br>`, `<br/>`, `<br />`) and
# the distance of the lines, in font sizes (svg_text_utils LINE_SPACING).
const _FIN_LINE_BREAK = r"<br\s*/?>"i
const _FIN_LINE_EM = 1.3

function _fin_tick_len(mapping)
	_fin_string(_cmn_mapping_get(mapping, :ticks)) == "outside" || return 0.0
	len = _cmn_mapping_get(mapping, :ticklen)
	return _fin_isfinite_real(len) && len >= 0 ? Float64(len) : 5.0
end

_fin_automargin(axis) = (v = _cmn_mapping_get(axis, :automargin);
	v === true || (v isa AbstractString && !isempty(v) && v != "false"))

# [lo, hi] in l-units shown by an axis: its fixed range, the sticky clip, or
# the data extent of its `matches` group, the ends of the traces plotly
# pads (`_fin_trace_padded_extent`) padded by `pad` of the extent, with the
# group's one-sided limits; `nothing` when unknown. plotly.js
# autoranges a line scatter along x without padding (x = 1:5 drawn as a
# line spans [1, 5]; every extent used to be padded). It autoranges a group
# over the data of all its members (axes.js `concatExtremes`), so a row of shared log axes
# on 1..10 under a row on 1e-6..1e6 is drawn over those 13 decades too, and
# puts the `autorangeoptions.minallowed`/`maxallowed` of a one-sided limit
# (D11) in place of the padded end (`applyAutorangeOptions`):
# `xrange!(fig, (1e-12, nothing))` starts the axis at 1e-12.
_fin_shown_range(layout::Layout, key::Symbol, accs; pad::Float64 = _FIN_AUTORANGE_PAD) =
	_fin_kept(() -> _fin_find_shown_range(layout, key, accs, pad), layout, accs, (:shown, key, pad))::Union{Nothing, NTuple{2, Float64}}

function _fin_find_shown_range(layout::Layout, key::Symbol, accs, pad::Float64)
	fields = layout.fields
	islog = _fin_axis_type(layout, key) == "log"
	root = something(_fin_match_root_of_run(layout, key, accs), key)
	# plotly.js drops `matches` from an axis whose type differs from the
	# root's: that axis ranges alone.
	(_fin_axis_type(layout, root) == "log") == islog || (root = key)
	axis = get(fields, root, nothing)
	auto = _fin_field(axis, :autorange)
	pair = _fin_range_pair(_fin_field(axis, :range))
	if pair !== nothing && (auto === false || auto === nothing)
		return minmax(pair[1], pair[2])
	end
	clip = _fin_sticky_clip(axis)
	# A clip that reaches <= 0 on a log axis is stale (written while the axis
	# was linear; `_fin_sticky_updates!` removes it): the data decide.
	if clip !== nothing && !(islog && clip[1] <= 0)
		return islog ? (log10(clip[1]), log10(clip[2])) : clip
	end
	members = _fin_match_members_of_run(layout, root, islog, accs)
	lo, hi = Inf, -Inf
	plo, phi = Inf, -Inf
	estimate = false
	for m in members
		acc = get(accs, m, nothing)
		acc === nothing && continue
		# Bars, boxes, histograms, error bars, ...: what they draw is estimated
		# (`_fin_tick_data`); the other traces alone gave a wrong range.
		estimate |= acc.unsupported
		lo = min(lo, acc.lo)
		hi = max(hi, acc.hi)
		plo = min(plo, acc.plo)
		phi = max(phi, acc.phi)
	end
	if estimate
		data = _fin_tick_data(layout, root, accs)
		(data.kind === :number && data.lo < data.hi) || return nothing
		lo, hi = data.lo, data.hi
	else
		lo < hi || return nothing
		islog && lo <= 0 && return nothing
		l(v) = islog ? log10(v) : v
		lo, hi = l(lo), l(hi)
		# plotly.js pads the extremes of padded traces (markers, text) by 5 % of
		# the axis length, which can add a longer tick label (marker data up to
		# 975 shows a "1000" tick); a padded extreme inside the others' extent
		# adds nothing.
		margin = pad * (hi - lo)
		if plo <= phi && !(islog && plo <= 0)
			lo = min(lo, l(plo) - margin)
			hi = max(hi, l(phi) + margin)
		end
	end
	lower, upper = _fin_group_limits(fields, root, members)
	lower === nothing || (lo = lower)
	upper === nothing || (hi = upper)
	return minmax(lo, hi)
end

const _FIN_AUTORANGE_PAD = 0.05

# `_fin_match_root(layout.fields, key)` and `_fin_match_members`, read once per
# run when `accs` is the run's axes (`_FinAxes`, valid while the `matches` and
# the axis types stay as they are, which the run does not change): a grid of
# shared axes asked both for every axis in every margin estimate, each a scan
# of the whole layout, and an 8 x 8 shared grid was built in 3 s (1.1 s in
# 2.0.1).
function _fin_match_root_of_run(layout::Layout, key::Symbol, accs)
	accs isa _FinAxes || return _fin_match_root(layout.fields, key)
	roots = get!(() -> Dict{Symbol, Union{Nothing, Symbol}}(), accs.memo, :match_roots)::Dict{Symbol, Union{Nothing, Symbol}}
	return get!(() -> _fin_match_root(layout.fields, key), roots, key)
end

function _fin_match_members_of_run(layout::Layout, root::Symbol, islog::Bool, accs)
	accs isa _FinAxes || return _fin_match_members(layout, root, islog)
	groups = get!(() -> Dict{Tuple{Symbol, Bool}, Vector{Symbol}}(), accs.memo, :match_members)::Dict{Tuple{Symbol, Bool}, Vector{Symbol}}
	return get!(() -> _fin_match_members(layout, root, islog), groups, (root, islog))
end

# The axes plotly.js autoranges together with `root`, the root of a `matches`
# group: the root and every axis whose chain of `matches` ends there and
# that is (`islog`) or is not logarithmic as the root. Only axes that state a
# `matches` are followed, so a figure without shared axes costs one lookup
# per layout entry.
function _fin_match_members(layout::Layout, root::Symbol, islog::Bool)
	fields = layout.fields
	members = Symbol[root]
	for (k, axis) in fields
		k === root && continue
		_fin_field(axis, :matches) === nothing && continue
		(k isa Symbol && _fin_is_axis_key(k)) || continue
		(_fin_axis_type(layout, k) == "log") == islog || continue
		_fin_match_root(fields, k) === root && push!(members, k)
	end
	return members
end

# The one-sided limits (D11, range units) plotly.js applies to the group of
# `root` with `members`: `autorangeoptions.minallowed`/`maxallowed` of its
# first axis in axis order, the one `doAutoRangeAndConstraints` autoranges
# before it gives the range to the others (the limits of the other members
# are not read: render probe of the axes owner, wave 4 p04). `nothing` for
# an open end; both `nothing` when the group's range is fixed (`autorange =
# false`, which plotly.js copies from the root to the group) or the two
# limits contradict each other, where plotly.js ignores them.
function _fin_group_limits(fields::AbstractDict, root::Symbol, members)
	_fin_field(get(fields, root, nothing), :autorange) === false && return (nothing, nothing)
	first = members[1]
	for m in members
		_fin_axis_number(m) < _fin_axis_number(first) && (first = m)
	end
	options = _fin_field(get(fields, first, nothing), :autorangeoptions)
	lower = _cmn_mapping_get(options, :minallowed)
	upper = _cmn_mapping_get(options, :maxallowed)
	lower = _fin_isfinite_real(lower) ? Float64(lower) : nothing
	upper = _fin_isfinite_real(upper) ? Float64(upper) : nothing
	(lower === nothing || upper === nothing || lower < upper) || return (nothing, nothing)
	return (lower, upper)
end

# The index of an axis key (1 for `xaxis`, 3 for `yaxis3`).
_fin_axis_number(key::Symbol) = (digits = String(key)[6:end]; isempty(digits) ? 1 : parse(Int, digits))

_fin_domain(layout::Layout, key::Symbol) =
	something(_layout_axis_domain(layout, key), (0.0, 1.0))

# Estimated px margins of a figure W x H: the layout margins grown by what
# plotly.js pushes them for: the tick labels and titles of the axes on every side,
# those of secondary axes too, and the colorbars at its right edge (`bars`: (x,
# xanchor, width_px) in paper fractions/px). `domains` overrides axis
# domains (fitted values not written yet).
#
# Solved as plotly.js solves them (plots.js `doAutoMargin`): a push asks for
# `px` beyond a paper fraction, and each pair of pushes on opposite sides gives
# the two margins at which both fit. A centred equal-aspect box under a 4 px
# journal margin whose x labels do not fit below it so grows the margin (vm-08).
#
# `reserve` (a function of the plot width returning `_fin_legend_reserve`):
# the strips legends referenced to the container keep at the figure edges,
# which plotly.js adds to the margins solved in the rest of the figure (a side's
# reserved px less what the margin holds beyond its largest push): an
# `:outside_bottom` legend of a single figure under :ieee drew the plot 43 px
# shorter than estimated (vm3-05: a y title wrapped for a plot it did not have
# ran off the page top).
function _fin_margins(layout::Layout, accs, W::Float64, H::Float64, domains, bars; reserve = nothing,
		base = _fin_margins_base(layout))
	pad = _fin_automargin_pad(base)
	domain_of(key) = begin
		haskey(domains, key) && return domains[key]
		over = _fin_axis_key(_fin_string(_cmn_mapping_get(get(layout.fields, key, nothing), :overlaying)))
		over === nothing ? _fin_domain(layout, key) : haskey(domains, over) ? domains[over] : _fin_domain(layout, over)
	end
	# key, side, and the paper fractions of its line and of the frame line opposite
	axes = Tuple{Symbol, Symbol, Float64, Float64}[]
	for (key, axis) in layout.fields
		_fin_is_axis_key(key) || continue
		(_cmn_mapping_get(axis, :visible) === false || !_fin_automargin(axis)) && continue
		isx = String(key)[1] == 'x'
		side = Symbol(something(_fin_string(_cmn_mapping_get(axis, :side)), isx ? "bottom" : "left"))
		side in _ROOM_SIDES || continue
		anchor = _fin_axis_key(_cmn_mapping_get(axis, :anchor, isx ? "y" : "x"))
		at, mirror = if anchor !== nothing
			dom = domain_of(anchor)
			side in (:left, :bottom) ? dom : reverse(dom)
		else
			position = _cmn_mapping_get(axis, :position)
			(_fin_isfinite_real(position) ? Float64(position) : 0.0), NaN
		end
		push!(axes, (key, side, at, mirror))
	end
	# side => (paper fraction, px with the pad) of every push
	pushes = Dict(side => Tuple{Float64, Float64}[] for side in _ROOM_SIDES)
	push_at(side, at, px) = (px > 0 && push!(pushes[side], (Float64(at), px + pad)); nothing)
	m = (l = base.l, r = base.r, t = base.t, b = base.b)
	# As plotly.js, which draws the axes again whenever their labels moved the margins:
	# the number of ticks, turned labels and the width a legend wraps at follow them.
	for _ in 1:_FIN_MARGIN_ROUNDS
		foreach(empty!, values(pushes))
		Wp, Hp = max(W - m.l - m.r, 1.0), max(H - m.t - m.b, 1.0)
		for (key, side, at, mirror) in axes
			axis = layout.fields[key]
			dom = domain_of(key)
			isx = String(key)[1] == 'x'
			len = (dom[2] - dom[1]) * (isx ? Wp : Hp)
			isx && (len = _fin_drawn_x_len(y -> _room_span(domain_of(y)) * Hp, layout, key, accs, len))
			push_at(side, at, isx ? _fin_x_labels_px(layout, key; accs, len) : _fin_y_labels_px(layout, accs, key, dom, Hp))
			isnan(mirror) || push_at(_ROOM_OPPOSITE[side], mirror, _fin_mirror_px(axis))
			low, high = _fin_end_labels_px(layout, key, accs, len)
			push_at(isx ? :left : :bottom, 0.0, low)
			push_at(isx ? :right : :top, 1.0, high)
		end
		for bar in bars
			push_at(:right, bar.x, bar.xanchor == "center" ? bar.width / 2 : bar.xanchor == "right" ? 0.0 : bar.width)
		end
		R = reserve === nothing ? (l = 0.0, r = 0.0, t = 0.0, b = 0.0) : reserve(Wp)
		l, r = _fin_solve_margins(base.l, base.r, pushes[:left], pushes[:right], W, R.l, R.r)
		b, t = _fin_solve_margins(base.b, base.t, pushes[:bottom], pushes[:top], H, R.b, R.t)
		settled = max(abs(l - m.l), abs(r - m.r), abs(t - m.t), abs(b - m.b)) < _FIN_MARGIN_SETTLE_PX
		m = (l = l, r = r, t = t, b = b)
		settled && break
	end
	return m
end
const _FIN_MARGIN_ROUNDS = 4
const _FIN_MARGIN_SETTLE_PX = 0.1

# Px of the frame line opposite axis `axis` (`mirror`), with its outside ticks.
function _fin_mirror_px(axis)
	mirror = _cmn_mapping_get(axis, :mirror)
	(mirror === nothing || mirror === false) && return 0.0
	width = _cmn_mapping_get(axis, :linewidth)
	return (_fin_isfinite_real(width) ? Float64(width) : 1.0) + (mirror === true ? 0.0 : _fin_tick_len(axis))
end

# The margins (px) at the low and high end of a page `L` px long: at least `lo` and
# `hi`, with room for the pushes `los` and `his` (paper fraction, px) and for the strips
# `Rlo` and `Rhi` (px) reserved at the page edges (plots.js `doAutoMargin`).
function _fin_solve_margins(lo::Float64, hi::Float64, los, his, L::Float64, Rlo::Float64, Rhi::Float64)
	kept(R, margin, pushes) = max(0.0, R - max(0.0, margin - maximum(last, pushes; init = 0.0)))
	Rlo, Rhi = kept(Rlo, lo, los), kept(Rhi, hi, his)
	L -= Rlo + Rhi
	low, high = lo, hi
	for (fl, pl) in Iterators.flatten((((0.0, lo),), los)), (fr, pr) in Iterators.flatten((((1.0, hi),), his))
		fr > fl || continue
		a = (pl * fr + (pr - L) * fl) / (fr - fl)
		b = (pr * (1 - fl) + (pl - L) * (1 - fr)) / (fr - fl)
		a + b > low + high && ((low, high) = (a, b))
	end
	return low + Rlo, high + Rhi
end

# The strips (px per side, `(l, r, t, b)`) that the legends of `ctx`'s figure
# referenced to the container (`xref` or `yref = "container"`: an
# `:outside_bottom` or `:outside_left` figure legend, `_legend_placement`)
# reserve at the figure edges, as plotly.js draws them (legend/draw.js
# `expandMargin`): the figure edge to the far side of the box, on the side
# (`y < 0.5` bottom, else top; `x < 0.5` left, else right) of the container
# axis, of the x axis for a box referenced to the container on both axes
# only when it is vertical. `Wp` is the plot width a horizontal legend wraps
# at. A legend that draws nothing (hidden, no entry, or the main legend with
# one entry while `showlegend` is unset) reserves nothing. Which legends are
# referenced to the container is read once per run (nothing in a run sets a
# legend's `xref`/`yref`); the strips once per figure and plot size and the
# positions of those legends (the caption rule moves a bottom one up).
_fin_reserve_of(ctx::_FinContext, W::Float64, H::Float64) = Wp -> _fin_reserve(ctx, W, H, Wp)

# These strips with the one of the figure title.
function _fin_reserve(ctx::_FinContext, W::Float64, H::Float64, Wp::Float64)
	legends = _fin_legend_reserve(ctx, W, H, Wp)
	title = _fin_title_reserve(ctx.p, H)
	return merge(legends, (t = max(legends.t, title.t), b = max(legends.b, title.b)))
end

# The strip (px, `(t, b)`) plotly.js keeps for a figure title with `automargin` placed
# in the container: the title with its pads, once the margin does not hold it
# (plot_api/subroutines.js `needsMarginPush`).
function _fin_title_reserve(p::Plot, H::Float64)
	none = (t = 0.0, b = 0.0)
	d = _text_title_dict(p)
	(d !== nothing && get(d, :automargin, false) === true && get(d, :yref, "container") == "container") || return none
	y = _legend_real(get(d, :y, nothing))
	y === nothing && return none
	pad = _symbol_dict(get(d, :pad, nothing))
	height = _text_extent(d[:text], _legend_title_font_size(p, d))[2]
	anchor = something(_fin_string(get(d, :yanchor, nothing)), "auto")
	top = y > 0.5
	beyond = anchor == "middle" ? height / 2 : anchor == (top ? "top" : "bottom") ? height : 0.0
	px = beyond + (top ? 1 - y : y) * H + something(_legend_real(get(pad, :t, nothing)), 0.0) +
		something(_legend_real(get(pad, :b, nothing)), 0.0)
	base = _fin_margins_base(p.layout)
	px > (top ? base.t : base.b) || return none
	return top ? (t = px, b = 0.0) : (t = 0.0, b = px)
end

function _fin_legend_reserve(ctx::_FinContext, W::Float64, H::Float64, Wp::Float64)
	layout = ctx.p.layout
	none = (l = 0.0, r = 0.0, t = 0.0, b = 0.0)
	get(layout.fields, :showlegend, nothing) === false && return none
	ids = get!(ctx.memo, :container_legends) do
		found = String[]
		for (key, value) in layout.fields
			key isa Symbol || continue
			name = String(key)
			(name == "legend" || occursin(r"^legend\d+$", name)) || continue
			value isa AbstractDict || value isa PlotlyBase.PlotlyAttribute || continue
			(_fin_string(_cmn_mapping_get(value, :xref)) == "container" ||
				_fin_string(_cmn_mapping_get(value, :yref)) == "container") && push!(found, name)
		end
		found
	end::Vector{String}
	isempty(ids) && return none
	places = Tuple{Any, Any}[(_cmn_mapping_get(get(layout.fields, Symbol(id), nothing), :x),
		_cmn_mapping_get(get(layout.fields, Symbol(id), nothing), :y)) for id in ids]
	return get!(ctx.memo, (:legend_reserve, W, H, round(Wp; digits = 1), places)) do
		out = Dict{Symbol, Float64}(:l => 0.0, :r => 0.0, :t => 0.0, :b => 0.0)
		for id in ids
			box = _symbol_dict(get(layout.fields, Symbol(id), nothing))
			x, y = get(box, :x, nothing), get(box, :y, nothing)
			(_fin_isfinite_real(x) && _fin_isfinite_real(y)) || continue
			x, y = Float64(x), Float64(y)
			id == "legend" && get(layout.fields, :showlegend, nothing) === nothing &&
				!_legend_lists_slices(ctx.p, id) && length(_legend_entry_indices(ctx.p, id)) <= 1 && continue
			size = _legend_box_size(ctx.p, id; wrap = Wp)
			size === nothing && continue
			width, height = Float64(size[1]), Float64(size[2])
			xcontainer = _fin_string(get(box, :xref, nothing)) == "container"
			ycontainer = _fin_string(get(box, :yref, nothing)) == "container"
			vertical = something(_fin_string(get(box, :orientation, nothing)), "v") == "v"
			# plotly's anchors: `auto` is right / bottom past two thirds, centre
			# / middle within the middle third.
			xa = something(_fin_string(get(box, :xanchor, nothing)), "auto")
			ya = something(_fin_string(get(box, :yanchor, nothing)), "auto")
			xa == "auto" && (xa = x >= 2 / 3 ? "right" : x > 1 / 3 ? "center" : "left")
			ya == "auto" && (ya = y <= 1 / 3 ? "bottom" : y < 2 / 3 ? "middle" : "top")
			if !xcontainer || (ycontainer && !vertical)
				ycontainer || continue
				top = (1 - y) * H - (ya == "bottom" ? height : ya == "middle" ? height / 2 : 0.0)
				side, px = y < 0.5 ? (:b, H - top) : (:t, top + height)
			else
				left = x * W - (xa == "right" ? width : xa == "center" ? width / 2 : 0.0)
				side, px = x < 0.5 ? (:l, left + width) : (:r, W - left)
			end
			out[side] = max(out[side], px)
		end
		(l = out[:l], r = out[:r], t = out[:t], b = out[:b])
	end
end

# ---------------------------------------------------------------------------
# Colorbars (M3 hugging, M4 side by side)
# ---------------------------------------------------------------------------

# One colorbar drawn on a plot area: a trace's own bar (`index`, `slot`) or a
# coloraxis bar (`coloraxis`).
struct _FinBar
	index::Int
	slot::Union{Nothing, _CbarSlot}
	coloraxis::Union{Nothing, String}
	bar::Dict{Symbol, Any}
	range::Union{Nothing, Tuple{Float64, Float64}}
	# The plot area the trace is drawn in (`_cbar_trace_region`); for a trace
	# in an inset the bar is listed under the inset's host cell instead.
	own::Any
	inset::Bool
	# The key of the bar's math title annotation (`_cbar_title_owner`): the
	# coloraxis id, or a trace bar's own (`_cbar_trace_title_key`); `nothing`
	# for a trace bar that has none.
	title::Union{Nothing, String}
	# The id of the `shared_colorbar!` whose bar this trace draws for all the
	# contours of the call (`_CBAR_SHARED_META`), else `nothing`.
	shared::Union{Nothing, String}
end
_FinBar(index, slot, coloraxis, bar, range, own, inset) =
	_FinBar(index, slot, coloraxis, bar, range, own, inset, coloraxis, nothing)

# The colour scale a bar shows for several plot areas: its coloraxis, or the id of
# the contours' shared scale; `nothing` for a trace's own bar.
_fin_bar_group(item::_FinBar) = something(item.coloraxis, item.shared, Some(nothing))

_fin_bar_vertical(bar::Dict{Symbol, Any}) = _cbar_string(bar, :orientation, "v") == "v"

# Placement keys `_finalize_figure!` owns on a bar it placed: it always
# writes `xref = "paper"` explicitly next to a left-anchored fractional
# vertical bar, and `yref = "paper"` next to a top-anchored fractional
# horizontal one (plotly's default refs, so the mark changes nothing drawn).
function _fin_bar_owned(bar::Dict{Symbol, Any})
	_cbar_string(bar, :lenmode, "") == "fraction" || return false
	_fin_bar_vertical(bar) && return _cbar_string(bar, :xref, "") == "paper" &&
		_cbar_string(bar, :xanchor, "") == "left" && _cbar_real(bar, :x, nothing) !== nothing
	return _cbar_string(bar, :yref, "") == "paper" && _cbar_string(bar, :yanchor, "") == "top" &&
		_cbar_real(bar, :y, nothing) !== nothing
end

_fin_bar_unplaced(bar::Dict{Symbol, Any}) =
	!haskey(bar, :x) && !haskey(bar, :y) && !haskey(bar, :len)

# Font size (px) of a plain colorbar title: its own, or 1.2 times that of the tick
# labels (colorbar/defaults.js). `font`: the size of the layout.
_fin_bar_title_size(bar, title, font::Float64) =
	_fin_mapping_font_size(title, :font, _plotly_big_font(_fin_mapping_font_size(bar, :tickfont, font)))

# Pixel width of a vertical colorbar box from its anchor: x padding, bar,
# ticks, tick labels and a title on its right side. `len_px` overrides the
# bar length the tick labels are estimated for.
function _fin_bar_width(layout::Layout, item::_FinBar, Hp::Float64; len_px = nothing, with_title = true)
	bar = item.bar
	font = _fin_font_size(layout)
	thickness = _cbar_string(bar, :thicknessmode, "pixels") == "pixels" ?
		_cbar_real(bar, :thickness, _CBAR_DEFAULT_THICKNESS) : _CBAR_DEFAULT_THICKNESS
	xpad = _cbar_real(bar, :xpad, _CBAR_DEFAULT_XPAD)
	len = len_px !== nothing ? Float64(len_px) :
		_cbar_string(bar, :lenmode, "fraction") == "fraction" ?
		_cbar_real(bar, :len, 1.0) * Hp : _cbar_real(bar, :len, Hp)
	ypad = _cbar_real(bar, :ypad, 10.0)
	lo, hi = item.range === nothing ? (NaN, NaN) : item.range
	chars = _fin_tick_chars(bar, lo, hi, max(len - 2ypad, 1.0), false, true)
	# An offset (`colorbar!(...; offset)`): the last label carries "×10^k".
	chars > 0 && _cbar_string(bar, :showexponent, "") == "last" &&
		_cbar_string(bar, :exponentformat, "") == "power" && (chars += _FIN_BAR_OFFSET_CHARS)
	tickfont = _fin_mapping_font_size(bar, :tickfont, font)
	labels = chars == 0 ? 0.0 : chars * 0.6 * tickfont + 5.5
	width = xpad + thickness + _fin_tick_len(bar) + labels
	with_title || return width
	title = _cmn_mapping_get(bar, :title)
	side = _fin_string(_cmn_mapping_get(title, :side))
	text = title isa AbstractString ? title : _cmn_mapping_get(title, :text)
	if side == "right" && text isa AbstractString && !isempty(text)
		width += (1.4 + _FIN_LINE_EM * count(_FIN_LINE_BREAK, text)) * _fin_bar_title_size(bar, title, font) + 4
	elseif text isa AbstractString && !isempty(text)
		# A title above or below the bar (plotly's default side is the top)
		# starts at the bar's left edge and may be wider than bar and labels
		# (cbar-03: it ran over the next cell's tick labels).
		width = max(width, xpad + _text_extent(text, _fin_bar_title_size(bar, title, font))[1] + 2)
	else
		key = item.title
		if key !== nothing
			# A math title drawn beside the bar as an annotation.
			annotation = _fin_right_title_annotation(layout, key)
			annotation === nothing || (width += _fin_math_title_depth(annotation, font))
			# One drawn above or below it, from the bar's left edge.
			for end_side in (:top, :bottom)
				above = _fin_title_annotation(layout, key, end_side)
				above === nothing && continue
				math = _cmn_mapping_get(above, :text)
				math isa AbstractString || continue
				size = _fin_mapping_font_size(above, :font, font)
				# Measured as MathJax draws it (D19): 0.6 em per glyph made a
				# 68 px title 108 px, and the margin written for it (vm3-01)
				# 40 px wider than the title needs.
				width = max(width, xpad + _text_extent(math, size)[1] + 2)
			end
		end
	end
	return width
end

# Whether the bar of `item` has a math title drawn above or below it as a
# paper annotation (`_cbar_title_annotation`): plotly pushes the margin for
# the bar and its tick labels, never for an annotation, so the room its
# width takes beyond them (`_fin_bar_width`) is the room engine's to write
# (`_room_margin_updates!`). Left to plotly's push, a title wider than the
# bar ran past the right page edge (vm3-01: "Fluence $\Phi$ (J/m$^2$)"
# above a log heatmap's bar, 27 px past a 700 px page).
function _fin_bar_end_math_title(layout::Layout, item::_FinBar)
	key = item.title
	key === nothing && return false
	return any(side -> _fin_title_annotation(layout, key, side) !== nothing, (:top, :bottom))
end

# Characters "×10^k" adds to a tick label: "×10" and a superscript exponent
# of up to two characters at about half width.
const _FIN_BAR_OFFSET_CHARS = 4

# Px a math colorbar title annotation takes across its lines (the width of a
# -90 deg title, the height of an upright one), its frame included.
function _fin_math_title_depth(annotation, font::Float64)
	size = _fin_mapping_font_size(annotation, :font, font)
	text = _cmn_mapping_get(annotation, :text)
	return _text_extent(text isa AbstractString ? text : "", size)[2] + _TEXT_ANNOTATION_FRAME
end

# The math title annotation on `side` of the bar keyed `key` (coloraxis id
# or plot-area key, see `_cbar_title_owner`), or `nothing`.
function _fin_title_annotation(layout::Layout, key::AbstractString, side::Symbol)
	annotations = get(layout.fields, :annotations, nothing)
	annotations isa AbstractVector || return nothing
	name = _cbar_title_owner(key) * ":" * String(side)
	for item in annotations
		_cmn_item_name(item) == name && return item
	end
	return nothing
end
_fin_right_title_annotation(layout::Layout, key::AbstractString) = _fin_title_annotation(layout, key, :right)

# The SubplotFigure's inset hosts also travel with its layout. Raw Plot
# mutations and export copies have the layout but no SubplotFigure wrapper.
const _FIN_INSET_HOST_KEY = Symbol("plotlysupply:inset_hosts")

function _fin_sync_inset_hosts!(layout::Layout, insets)
	hosts = isempty(insets) ? nothing :
		Dict{Symbol, Vector{Int}}(i.xkey => [i.row, i.col] for i in insets)
	isequal(_fin_meta_get(layout, _FIN_INSET_HOST_KEY), hosts) && return false
	return _fin_meta_set!(layout, _FIN_INSET_HOST_KEY, hosts)
end

# Insets come from the wrapper or from the host recorded on the layout.
# For older layouts an otherwise unassigned axis pair inside a grid cell
# can still be recognized by containment.
function _fin_insets(p::Plot, sf)
	if sf !== nothing
		return Any[(row = i.row, col = i.col, xkey = i.xkey, ykey = i.ykey, xref = i.xref, yref = i.yref,
			xdomain = i.xdomain, ydomain = i.ydomain) for i in getfield(sf, :insets)]
	end
	layout = p.layout
	grid_ref = layout.subplots.grid_ref
	used = Set{Symbol}()
	cells = Tuple{Int, Int, Symbol, Symbol}[]
	for r in axes(grid_ref, 1), c in axes(grid_ref, 2)
		(isassigned(grid_ref, r, c) && !isempty(grid_ref[r, c])) || continue
		for (i, entry) in enumerate(grid_ref[r, c])
			fields = entry.trace_kwargs.fields
			xkey = _fin_axis_key(_fin_string(get(fields, :xaxis, nothing)))
			ykey = _fin_axis_key(_fin_string(get(fields, :yaxis, nothing)))
			xkey === nothing || push!(used, xkey)
			ykey === nothing || push!(used, ykey)
			i == 1 && xkey !== nothing && ykey !== nothing && push!(cells, (r, c, xkey, ykey))
		end
	end
	found = Any[]
	isempty(cells) && return found
	hosts = _fin_meta_get(layout, _FIN_INSET_HOST_KEY)
	for (key, axis) in layout.fields
		(_fin_is_axis_key(key) && String(key)[1] == 'x' && !(key in used) && _fin_is_base_axis(layout, key)) ||
			continue
		ykey = _fin_axis_key(_cmn_mapping_get(axis, :anchor))
		(ykey === nothing || ykey in used) && continue
		xd = _layout_axis_domain(layout, key)
		yd = _layout_axis_domain(layout, ykey)
		(xd === nothing || yd === nothing) && continue
		host = _cmn_mapping_get(hosts, key)
		for (r, c, hx, hy) in cells
			hxd = _layout_axis_domain(layout, hx)
			hyd = _layout_axis_domain(layout, hy)
			(hxd === nothing || hyd === nothing) && continue
			if host isa AbstractVector && length(host) == 2
				isequal(host[1], r) && isequal(host[2], c) || continue
			else
				(xd[1] >= hxd[1] - 1e-9 && xd[2] <= hxd[2] + 1e-9 &&
					yd[1] >= hyd[1] - 1e-9 && yd[2] <= hyd[2] + 1e-9) || continue
			end
			push!(found, (row = r, col = c, xkey = key, ykey = ykey, xref = _fin_axis_ref(key),
				yref = _fin_axis_ref(ykey), xdomain = xd, ydomain = yd))
			break
		end
	end
	return found
end

# inset-01/02, axes-ticks-06: an inset keeps its place in its host's plot box
# when the host gives up room or is fitted for equal aspect. `layout.meta`
# records per inset (x axis key) `[fx0, fx1, fy0, fy1, x0, x1, y0, y1, hx, hy]`:
# its fractions of the host's plot box, the paper domains last written and the
# numbers of the host's axes (read by `_PLACE_INSETS_JS` as well). An
# inset still at those domains moves with the box; one seen for the first
# time, or moved since by the user, takes its fractions from where it is now,
# of the host's domain (the rectangle `inset!` measured it against). An inset
# fitted for its own equal aspect is fitted inside the rectangle its
# fractions give in the host's box (`_fin_inset_reference`), and keeps them
# in the record with the domains of its fit (it was fitted to the paper
# rectangle it was made in, which a host fitted at another figure size
# leaves). Queues the domain writes in `updates`; returns whether the record
# changed.
const _FIN_INSET_KEY = Symbol("plotlysupply:inset")

# The inset record of `layout` (see above): x axis key => the 10 numbers.
function _fin_inset_record(layout::Layout)
	raw = _fin_meta_get(layout, _FIN_INSET_KEY)
	record = Dict{String, Vector{Float64}}()
	if raw isa AbstractDict
		for (k, v) in raw
			(v isa AbstractVector && length(v) == 10 && all(_fin_isfinite_real, v)) || continue
			record[String(k)] = Float64.(v)
		end
	end
	return record
end

# The fractions `[fx0, fx1, fy0, fy1]` of its host's plot box that `inset`
# keeps: the recorded ones while it is at the domains recorded with them
# (`now`, x0 x1 y0 y1), else those of the paper rectangle `rect` (where it is
# now, or for an inset fitted for its own aspect the rectangle it was made
# in) in the host's domains `hx`, `hy`; `nothing` for an empty host domain.
function _fin_inset_fractions(record, inset, now, rect, hx, hy)
	rec = get(record, String(inset.xkey), nothing)
	rec !== nothing && all(isapprox.(rec[5:8], now; atol = 1e-9)) && return rec[1:4]
	(hx[2] > hx[1] && hy[2] > hy[1]) || return nothing
	return Float64[(rect[1] - hx[1]) / (hx[2] - hx[1]), (rect[2] - hx[1]) / (hx[2] - hx[1]),
		(rect[3] - hy[1]) / (hy[2] - hy[1]), (rect[4] - hy[1]) / (hy[2] - hy[1])]
end

# The paper rectangle `[x0, x1, y0, y1]` the fractions `frac` give in the
# box `((x0, x1), (y0, y1))`, within the paper.
_fin_inset_rect(frac, box) = Float64[clamp(box[1][1] + frac[1] * (box[1][2] - box[1][1]), 0.0, 1.0),
	clamp(box[1][1] + frac[2] * (box[1][2] - box[1][1]), 0.0, 1.0),
	clamp(box[2][1] + frac[3] * (box[2][2] - box[2][1]), 0.0, 1.0),
	clamp(box[2][1] + frac[4] * (box[2][2] - box[2][1]), 0.0, 1.0)]

# The reference rectangle `((x0, x1), (y0, y1))` (paper) an inset fitted for
# its own equal aspect is fitted into (`_fin_fit_cells`): its fractions of its
# host's plot box (`_fin_inset_fractions`, of the rectangle it was made in
# when none are recorded) in the box the host is drawn in: the box an
# equal-aspect host is fitted to in this pass (`placed`, which the fit fills
# with the hosts before their insets), else the host's domains.
function _fin_inset_reference(ctx::_FinContext, layout::Layout, inset, record, placed)
	made = (inset.xdomain, inset.ydomain)
	host = _fin_inset_host_region(ctx.p, inset)
	host === nothing && return made
	xd = _layout_axis_domain(layout, inset.xkey)
	yd = _layout_axis_domain(layout, inset.ykey)
	(xd === nothing || yd === nothing) && return made
	now = Float64[xd[1], xd[2], yd[1], yd[2]]
	rect = Float64[made[1][1], made[1][2], made[2][1], made[2][2]]
	frac = _fin_inset_fractions(record, inset, now, rect, host.xdomain, host.ydomain)
	frac === nothing && return made
	hkey = _fin_axis_key(host.key)
	box = (host.xdomain, host.ydomain)
	for ((xkey, _), fit) in placed
		xkey === hkey && (box = (fit.box, fit.ydomain); break)
	end
	r = _fin_inset_rect(frac, box)
	(r[1] < r[2] && r[3] < r[4]) || return made
	return ((r[1], r[2]), (r[3], r[4]))
end

function _fin_place_insets!(ctx::_FinContext, plan, fits, updates::Dict{Symbol, Any})
	layout = ctx.p.layout
	if isempty(ctx.insets)
		return ctx.sf !== nothing && _fin_meta_set!(layout, _FIN_INSET_KEY, nothing)
	end
	record = _fin_inset_record(layout)
	new = Dict{String, Vector{Float64}}()
	for inset in ctx.insets
		host = _fin_inset_host_region(ctx.p, inset)
		host === nothing && continue
		xd = _layout_axis_domain(layout, inset.xkey)
		yd = _layout_axis_domain(layout, inset.ykey)
		(xd === nothing || yd === nothing) && continue
		now = Float64[xd[1], xd[2], yd[1], yd[2]]
		fit = get(fits, (inset.xkey, inset.ykey), nothing)
		if fit !== nothing
			made = Float64[inset.xdomain[1], inset.xdomain[2], inset.ydomain[1], inset.ydomain[2]]
			frac = _fin_inset_fractions(record, inset, now, made, host.xdomain, host.ydomain)
			frac === nothing && continue
			new[String(inset.xkey)] = vcat(frac, Float64[fit.xdomain[1], fit.xdomain[2], fit.ydomain[1], fit.ydomain[2]], host.axes)
			continue
		end
		a = get(plan.areas, _fin_axis_key(host.key), nothing)
		a === nothing && continue
		(hx, hy) = a.current
		frac = _fin_inset_fractions(record, inset, now, now, hx, hy)
		frac === nothing && continue
		target = _fin_inset_rect(frac, a.final)
		(target[1] < target[2] && target[3] < target[4]) || continue
		for (key, dom) in ((inset.xkey, (target[1], target[2])), (inset.ykey, (target[3], target[4])))
			_fin_layout_value_changed(_layout_axis_domain(layout, key), dom) &&
				(updates[Symbol(key, :_domain)] = [dom[1], dom[2]])
		end
		new[String(inset.xkey)] = vcat(frac, target, host.axes)
	end
	same = length(new) == length(record) &&
		all(k -> haskey(record, k) && all(isapprox.(record[k], new[k]; atol = 1e-12)), keys(new))
	same && return false
	value = isempty(new) ? nothing : Dict{Any, Any}(Symbol(k) => v for (k, v) in new)
	return _fin_meta_set!(layout, _FIN_INSET_KEY, value)
end

# The host cell of an inset (`_cbar_trace_region`-like), `nothing` when its
# grid cell cannot be resolved.
function _fin_inset_host_region(p::Plot, inset)
	grid_ref = p.layout.subplots.grid_ref
	(checkbounds(Bool, grid_ref, inset.row, inset.col) &&
		isassigned(grid_ref, inset.row, inset.col) &&
		!isempty(grid_ref[inset.row, inset.col])) || return nothing
	fields = first(grid_ref[inset.row, inset.col]).trace_kwargs.fields
	xref = _fin_string(get(fields, :xaxis, nothing))
	yref = _fin_string(get(fields, :yaxis, nothing))
	xkey = _fin_axis_key(xref)
	ykey = _fin_axis_key(yref)
	(xkey === nothing || ykey === nothing) && return nothing
	return (
		key = xref,
		xdomain = _fin_domain(p.layout, xkey),
		ydomain = _cmn_y_axis_domain(p.layout, ykey),
		axes = Float64[_fin_axis_number(xkey), _fin_axis_number(ykey)],
	)
end

# The colorbars of a figure grouped by plot area (`_cbar_trace_region` key;
# the bar of a trace in an inset is listed under the inset's host cell), in
# trace order, with the area order and the area regions. Coloraxis bars are
# listed under the area of their first trace.
function _fin_collect_bars(p::Plot, insets)
	by_area = Dict{String, Vector{_FinBar}}()
	order = String[]
	regions = Dict{String, Any}()
	coloraxis_areas = Dict{String, Vector{String}}()
	coloraxis_ranges = Dict{String, Tuple{Float64, Float64}}()
	# The title keys of trace bars matter only to a figure with math titles.
	titled = _fin_has_cbar_titles(p)
	owners = titled ? _fin_title_bar_owners(p) : nothing
	for index in eachindex(p.data)
		trace = p.data[index]
		trace isa GenericTrace || continue
		_fin_visible(trace) || continue
		slot = _cbar_slot(trace, index)
		slot === nothing && continue
		own = _cbar_trace_region(p, trace)
		region = own
		in_inset = false
		if !isempty(insets) && _cbar_trace_kind(trace) == "xy"
			xref = string(get(trace.fields, :xaxis, "x"))
			yref = string(get(trace.fields, :yaxis, "y"))
			for inset in insets
				(inset.xref == xref && inset.yref == yref) || continue
				host = _fin_inset_host_region(p, inset)
				host === nothing && break
				region = host
				in_inset = true
				break
			end
		end
		regions[region.key] = region
		# A trace without a bar of its own needs no colour range.
		range = (slot.coloraxis !== nothing || slot.shows) ? _cbar_slot_range(trace, slot) : nothing
		if slot.coloraxis !== nothing
			areas = get!(Vector{String}, coloraxis_areas, slot.coloraxis)
			if isempty(areas)
				push!(get!(() -> (push!(order, region.key); _FinBar[]), by_area, region.key),
					_FinBar(index, nothing, slot.coloraxis, Dict{Symbol, Any}(), nothing, own, false))
			end
			region.key in areas || push!(areas, region.key)
			if range !== nothing
				old = get(coloraxis_ranges, slot.coloraxis, range)
				coloraxis_ranges[slot.coloraxis] = (min(old[1], range[1]), max(old[2], range[2]))
			end
			continue
		end
		slot.shows || continue
		bar = _symbol_dict(_cbar_slot_bar(trace, slot))
		title = titled ? _cbar_trace_title_key(p, index; owners = owners) : nothing
		push!(get!(() -> (push!(order, region.key); _FinBar[]), by_area, region.key),
			_FinBar(index, slot, nothing, bar, range, own, in_inset, title, _cbar_shared_holder(trace)))
	end
	# Resolve coloraxis bars: their settings live in the layout.
	for key in order
		items = by_area[key]
		for (i, item) in enumerate(items)
			item.coloraxis === nothing && continue
			axis = get(p.layout.fields, Symbol(item.coloraxis), nothing)
			if _cmn_mapping_get(axis, :showscale) === false
				items[i] = _FinBar(0, nothing, nothing, Dict{Symbol, Any}(), nothing, item.own, false)
				continue
			end
			lo = _cmn_mapping_get(axis, :cmin)
			hi = _cmn_mapping_get(axis, :cmax)
			range = (_fin_isfinite_real(lo) && _fin_isfinite_real(hi)) ? (Float64(lo), Float64(hi)) :
				get(coloraxis_ranges, item.coloraxis, nothing)
			items[i] = _FinBar(item.index, nothing, item.coloraxis,
				_symbol_dict(_cmn_mapping_get(axis, :colorbar)), range, item.own, false)
		end
		filter!(item -> item.slot !== nothing || item.coloraxis !== nothing, items)
	end
	return by_area, order, regions
end

# Write `placement` into bar `item` (only the keys that change).
function _fin_place_bar!(ctx::_FinContext, layout_updates::Dict{Symbol, Any}, item::_FinBar, placement::Dict{Symbol, Any})
	changes = Dict{Symbol, Any}()
	for (key, value) in placement
		current = get(item.bar, key, nothing)
		same = value isa Real && current isa Real ? isapprox(Float64(current), Float64(value); atol = 1e-9) :
			isequal(current, value)
		same || (changes[key] = value)
	end
	isempty(changes) && return false
	if item.coloraxis !== nothing
		for (key, value) in changes
			layout_updates[Symbol(item.coloraxis, "_colorbar_", key)] = value
		end
	else
		prefix = item.slot.container === :root ? "colorbar_" : "$(item.slot.container)_colorbar_"
		# `restyle!` spreads an array over the traces it addresses: a value that
		# is itself an array (`tickvals`) goes in one slot per trace.
		_fin_restyle!(ctx, item.index, Dict{Symbol, Any}(
			Symbol(prefix, key) => (value isa AbstractVector ? Any[value] : value) for (key, value) in changes))
		# restyle! stores `nothing` for a cleared key (the display resets it);
		# drop it from the trace.
		cleared = [key for (key, value) in changes if value === nothing]
		if !isempty(cleared)
			fields = ctx.p.data[item.index].fields
			holder = item.slot.container === :root ? fields : get(fields, item.slot.container, nothing)
			bar = holder isa AbstractDict ? get(holder, :colorbar, nothing) : nothing
			if bar isa AbstractDict
				for key in cleared
					haskey(bar, key) && bar[key] === nothing && delete!(bar, key)
				end
			end
		end
	end
	return true
end

_fin_item_writable(ctx::_FinContext, item::_FinBar) =
	item.coloraxis !== nothing || _fin_trace_writable(ctx, item.index)

# ---------------------------------------------------------------------------
# M3: equal-aspect cells
# ---------------------------------------------------------------------------

# Equal-aspect cells: (xkey, ykey, w_over_h) where w_over_h is the plot-box
# width/height per unit of (x range span / y range span) in l-units.
function _fin_aspect_cells(layout::Layout, accs)
	cells = Tuple{Symbol, Symbol, Float64}[]
	fields = layout.fields
	ratio_of(axis) = (s = _cmn_mapping_get(axis, :scaleratio); _fin_isfinite_real(s) && s > 0 ? Float64(s) : 1.0)
	for (key, axis) in fields
		_fin_is_axis_key(key) || continue
		target = _fin_axis_key(_fin_field(axis, :scaleanchor))
		target === nothing && continue
		letter = String(key)[1]
		String(target)[1] == letter && continue
		if letter == 'y'
			# y unit = s * x unit in px: w/h = (rx/ry) / s
			push!(cells, (target, key, 1 / ratio_of(axis)))
		else
			# x unit = s * y unit in px: w/h = s * rx/ry
			push!(cells, (key, target, ratio_of(axis)))
		end
	end
	for (key, acc) in _fin_axis_records(accs)
		acc.image_x === nothing && continue
		_fin_field(get(fields, key, nothing), :scaleanchor) === nothing || continue
		push!(cells, (acc.image_x, key, 1.0))
	end
	return unique(cells)
end

# The width over the height of the box plotly.js draws the equal-aspect cell
# (`xkey`, `ykey`, `w_per` of `_fin_aspect_cells`) in, and whether that is known
# exactly: from ranges that are fixed (the user's, or pinned to a field). The
# range of an axis that autoranges (curves on equal axes: a ROC panel, a mesh
# drawn as lines) is computed as plotly.js pads it, and the box it gives is a
# few px off at most; what stands against that box is moved to the drawn one
# in the page (`_PLACE_ON_BOX_JS`). `nothing` when a range is not known, and for
# autoranging axes plotly.js widens the range of instead of narrowing the
# domain (`constrain` other than "domain").
function _fin_cell_aspect(layout::Layout, xkey::Symbol, ykey::Symbol, w_per::Float64, accs)
	fixed = all((xkey, ykey)) do key
		axis = get(layout.fields, something(_fin_match_root_of_run(layout, key, accs), key), nothing)
		auto = _fin_field(axis, :autorange)
		auto === false || (auto === nothing && _fin_has_range(axis))
	end
	fixed || all(key -> _fin_string(_cmn_mapping_get(get(layout.fields, key, nothing), :constrain)) == "domain",
		(xkey, ykey)) || return nothing
	known = fixed ? Dict{Symbol, _FinAxisAcc}() : accs
	rx = _fin_shown_range(layout, xkey, known; pad = _FIN_EQUAL_PAD)
	ry = _fin_shown_range(layout, ykey, known; pad = _FIN_EQUAL_PAD)
	(rx === nothing || ry === nothing) && return nothing
	ratio = w_per * (rx[2] - rx[1]) / (ry[2] - ry[1])
	(isfinite(ratio) && ratio > 0) || return nothing
	return ratio, fixed
end

# plotly.js pads an extreme by 5 % of the axis length: with both ends padded
# by 1/18 of the data's extent.
const _FIN_EQUAL_PAD = 1 / 18

# The px x axis `key` is drawn long when its domain is `len` px long. plotly.js narrows the
# axis of an equal-aspect cell to the box of its height (`height(ykey)`, px), and the fit
# writes a domain longer than that (`_fin_bias`): measured over the domain, the tick labels
# of a 64 px field were taken for level where plotly.js turns them.
function _fin_drawn_x_len(height, layout::Layout, key::Symbol, accs, len::Float64)
	cells = _fin_kept(layout, accs, (:aspects,)) do
		found = Dict{Symbol, Tuple{Symbol, Float64}}()
		for (xkey, ykey, w_per) in _fin_aspect_cells(layout, accs)
			aspect = _fin_cell_aspect(layout, xkey, ykey, w_per, accs)
			aspect === nothing || (found[xkey] = (ykey, aspect[1]))
		end
		found
	end
	isempty(cells) && return len
	cell = get(cells, key, nothing)
	cell === nothing && (cell = get(cells, _fin_axis_key(_fin_string(_cmn_mapping_get(get(layout.fields, key, nothing), :overlaying))), nothing))
	return cell === nothing ? len : min(len, cell[2] * height(cell[1]))
end

_fin_is_base_axis(layout::Layout, key::Symbol) =
	(o = _fin_string(_cmn_mapping_get(get(layout.fields, key, nothing), :overlaying));
	o === nothing || o == "free")

# Reference area (paper fractions) an equal-aspect cell is fitted into: its
# subplot grid cell (recomputed from `layout.subplots`), its inset record, or
# the whole paper for the primary axes of a figure without other plot areas.
function _fin_reference(ctx::_FinContext, layout::Layout, xkey::Symbol, ykey::Symbol, grid_layout)
	sub = layout.subplots
	if sub.rows * sub.cols > 1
		ref_layout = grid_layout[]
		if ref_layout === nothing
			ref_layout = _plotlysupply_subplot_layout(sub)
			grid_layout[] = ref_layout
		end
		xd = _layout_axis_domain(ref_layout, xkey)
		yd = _layout_axis_domain(ref_layout, ykey)
		xd !== nothing && yd !== nothing && return (xd, yd)
	end
	for inset in ctx.insets
		inset.xkey === xkey && inset.ykey === ykey && return (inset.xdomain, inset.ydomain)
	end
	sub.rows * sub.cols > 1 && return nothing
	(xkey === :xaxis && ykey === :yaxis) || return nothing
	inset_keys = Set{Symbol}()
	for inset in ctx.insets
		push!(inset_keys, inset.xkey, inset.ykey)
	end
	for (key, axis) in layout.fields
		_fin_is_axis_key(key) || continue
		(key in (:xaxis, :yaxis) || key in inset_keys) && continue
		_fin_is_base_axis(layout, key) || continue
		# Another plot area with its own domain shares the paper.
		_layout_axis_domain(layout, key) === nothing || return nothing
	end
	return ((0.0, 1.0), (0.0, 1.0))
end

_fin_within(d::NTuple{2, Float64}, ref::NTuple{2, Float64}) =
	d[1] >= ref[1] - 1e-6 && d[2] <= ref[2] + 1e-6 && d[1] < d[2]

# Horizontal room (px) a colorbar may take beyond the right edge of a cell's
# reference area: part of the right margin at the paper edge, else up to the
# tick labels of the plot area to its right (`_fin_right_neighbour`, at the
# grid positions), or to the paper edge when there is none.
# `area_cache` keeps the plot areas per positions layout for one fit (Z82).
function _fin_right_allowance(layout::Layout, accs, ref, grid_layout, Wp::Float64, Hp::Float64;
		area_cache::IdDict{Any, Any} = IdDict{Any, Any}())
	if ref[1][2] >= 1 - 1e-6
		return max(0.0, _fin_unraised_margin(layout, :r) - _fin_automargin_pad(layout) - 4)
	end
	positions = something(grid_layout[], layout)
	areas = get!(() -> _fin_plot_area_boxes(positions), area_cache, positions)
	neighbour = _fin_right_neighbour(layout, accs, ref[1], ref[2], Hp; positions = positions, areas = areas)
	neighbour === nothing && return (1.0 - ref[1][2]) * Wp
	return max(0.0, (neighbour.x - ref[1][2]) * Wp - neighbour.push - 4)
end

# Figure px size used for the fit: the export size, the layout size, or the
# size an export without one gets (the active style's figure size, else the
# package default 700 x 500) for a side the layout leaves open; a 3-D figure
# shown in a live window, the size the window draws it at
# (`_s3_window_size`), which its scenes are framed for (threed-live-07: the
# gaps of a scene grid were sized for 700 px while the window drew 500, and a
# cell's colorbar labels ran into the next scene's titles).
function _fin_figure_size(ctx::_FinContext, layout::Layout)
	ctx.size === nothing || return ctx.size
	return _fin_layout_size(layout)
end

function _fin_layout_size(layout::Layout)
	w = get(layout.fields, :width, nothing)
	h = get(layout.fields, :height, nothing)
	W0, H0 = something(_s3_window_size(layout), _figure_default_size(layout))
	return (
		_fin_isfinite_real(w) && w > 0 ? Float64(w) : Float64(W0),
		_fin_isfinite_real(h) && h > 0 ? Float64(h) : Float64(H0),
	)
end

# Who chose the figure size, recorded in `layout.meta` under `_FIN_SIZE_KEY`:
# `"user"` (written by `figsize!`), or `[W0, H0, w, h, wfree, hfree]` when
# M3a/L11 sized the figure to `w` x `h` from the base size `W0` x `H0` with
# the free directions `wfree`/`hfree` (1/0), and a seventh entry when L11
# searched a grid's size again (`1 + n` after `n` searches) or gave up
# compressing it (1) (`_fin_free_size`).
const _FIN_SIZE_KEY = Symbol("plotlysupply:size")

# Searches of a grid's size from its base after its compressed size stopped
# holding, before L11 gives the compression up (`_fin_free_size`). One: a
# second one costs the finalize rounds the margins then need to settle
# (`_FIN_FIT_ROUNDS`).
const _FIN_SIZE_SEARCHES = 1

# The L11 state of the size record: 0, 1 (given up) or `1 + n` (searched
# again `n` times).
function _fin_size_flag(layout::Layout)
	rec = _fin_meta_get(layout, _FIN_SIZE_KEY)
	(rec isa AbstractVector && length(rec) == 7 && _fin_isfinite_real(rec[7])) || return 0
	flag = rec[7]
	return isinteger(flag) && 1 <= flag <= 1 + _FIN_SIZE_SEARCHES ? Int(flag) : 0
end

# `figsize!`: the size is the user's; M3a/L11 never change it.
_fin_mark_user_size!(layout::Layout) = (_fin_meta_set!(layout, _FIN_SIZE_KEY, "user"); nothing)

# `figsize!(fig, journal; columns)` without a height or aspect: the width is
# the journal's and the height `w` x `h` the style's proportion, free for
# L11 as a sized style's own size is (docs/src/subplots.md, L11; V2): a
# grid of equal-aspect cells drops its blank rows, a field fills the width.
_fin_mark_free_height!(layout::Layout, w::Real, h::Real) =
	(_fin_meta_set!(layout, _FIN_SIZE_KEY, Any[Float64(w), Float64(h), Float64(w), Float64(h), 0, 1]); nothing)

# Whether M3a/L11 may size the figure (Z67, figsize-01) and from what:
# `(W0, H0, wfree, hfree)` or `nothing`. Free: a figure without a size (its
# width only under a style without a journal width), a figure at exactly the
# size a sized (journal) style writes into every new figure
# (`_apply_style_layout!`, within half a px: the style's default, not a choice
# for this figure; its height only, so a journal width is never changed), and
# a figure still at the size M3a/L11 gave it (from the base size it recorded,
# so a field that changes is sized again from that base). A size `figsize!`
# set, or any other, is the user's.
function _fin_size_choice(layout::Layout)
	rec = _fin_meta_get(layout, _FIN_SIZE_KEY)
	rec == "user" && return nothing
	w = get(layout.fields, :width, nothing)
	h = get(layout.fields, :height, nothing)
	if rec isa AbstractVector && length(rec) in (6, 7) && all(_fin_isfinite_real, rec) &&
			_fin_isfinite_real(w) && _fin_isfinite_real(h) && abs(w - rec[3]) <= 0.5 && abs(h - rec[4]) <= 0.5
		return (Float64(rec[1]), Float64(rec[2]), rec[5] != 0, rec[6] != 0)
	end
	carried = something(_figure_recorded_style(layout), _STYLE_SCOPE[], Some(nothing))
	sized = carried !== nothing && carried.width > 0
	if w === nothing && h === nothing
		W0, H0 = _fin_layout_size(layout)
		return (W0, H0, !sized, true)
	end
	(sized && _fin_isfinite_real(w) && _fin_isfinite_real(h)) || return nothing
	W0, H0 = _style_default_figure_size(carried)
	(abs(w - W0) <= 0.5 && abs(h - H0) <= 0.5) || return nothing
	return (Float64(w), Float64(h), false, true)
end

# The size (px) M3a/L11 give a figure of base size `W0` x `H0` from the fits
# at that size, and the L11 state of the record (`_fin_size_flag`): a single
# figure drops the blank rows above and below its plot box (wide field) or
# the blank columns beside it (tall field); a grid drops the blank every
# equal-aspect cell of a row (column) leaves (`plan.memo[:band_slack]`),
# unless built with `compress = false` or the compression was given up
# (`flag == 1`). Only a free direction changes. The bounds are for the
# 700 x 500 default; a smaller (journal) size scales them. `now` is the size
# the figure has and the fits there: `(W, H, fits)`.
function _fin_free_size(ctx::_FinContext, plan, fits, W0::Float64, H0::Float64, wfree::Bool, hfree::Bool, accs, bars;
		now = nothing, flag::Int = 0)
	layout = ctx.p.layout
	lowH = min(H0, _FIN_MIN_FIGURE_HEIGHT * min(1.0, H0 / _DEFAULT_EXPORT_HEIGHT_PX))
	lowW = min(W0, _FIN_MIN_FIGURE_WIDTH * min(1.0, W0 / _DEFAULT_EXPORT_WIDTH_PX))
	newW, newH = W0, H0
	if layout.subplots.rows * layout.subplots.cols == 1
		# A 1 x 1 grid like a `Plot` (seams-15: its field kept the whole page
		# height that the same field as a `Plot` or in a 1 x 2 grid dropped),
		# unless built with `compress = false`.
		((ctx.sf === nothing || _fin_compress_grid(layout)) && haskey(fits, (:xaxis, :yaxis)) && length(fits) == 1) ||
			return (W0, H0, flag)
		fit = fits[(:xaxis, :yaxis)]
		# vm-08: the margins at a new size are not those at the base: tick
		# labels and titles push a margin only where the box reaches the paper
		# edge, as it does once the blank is dropped (a 4 px journal margin
		# grew by the x labels: an :ieee 2:1 field got a 101 px page and a
		# 96 px box). So the blank a fit leaves is not the px to drop (an
		# equal-aspect heatmap under :default left 2 px more blank per px of
		# height), and correcting the size by it alternated between two sizes
		# on every finalize. The size is the least whole px at which the box
		# fills its cell in the free direction, found by a search that keeps
		# a size known to fit and one known not to: one value, whatever the
		# state the fits read.
		# The search starts from the base fit only, never from the size the
		# figure has: whether a box fills its cell is not monotone in the
		# size (a colorbar's tick step, and so its width, jumps with its
		# length: a 40 x 20 field's bar 52.7 px wide at 389 px, 74.3 at
		# 387), so a search that tried the current size first ended where it
		# started from, and two sizes followed each other on every finalize
		# (sm2-02: 383 -> 387 -> 389 -> 383 px).
		# A size at which the cell is not fitted at all (its slot below
		# `_FIN_FIT_MIN_PX`, the plot region gone) is too small: it does not
		# hold, and the search goes on above it. Ending the search there
		# returned the base size, so the first guess decided between the
		# base and the fitted size, and the guess moved with the margins of
		# the size drawn (sm2-09: an :aps plot with a quiver, a polar trace,
		# a title and an outside panel label went 136 -> 244 -> 136 px).
		fitted(W, H) = get(_fin_plan_and_fit(ctx, accs, bars, W, H)[2], (:xaxis, :yaxis), nothing)
		if fit.slack_px > 1
			# A wide field: drop the rows above and below the box down to the
			# least height at which it still fills its width.
			hfree && (newH = _fin_least_size(lowH, H0, (H0 - fit.slack_px,)) do h
				g = fitted(W0, h)
				g === nothing ? (false, NaN) :
					g.free_px <= 1 ? (true, h - max(1.0, floor(g.slack_px / 2))) :
					(false, h + ceil(g.free_px / (1.025 * g.ratio)))
			end)
		elseif fit.free_px > 1
			# A tall field: drop the columns beside it down to the least width
			# at which it still fills its height.
			wfree && (newW = _fin_least_size(lowW, W0, (W0 - fit.free_px,)) do w
				g = fitted(w, H0)
				g === nothing ? (false, NaN) :
					g.slack_px <= 1 ? (true, w - max(1.0, floor(g.free_px / 2))) :
					(false, w + ceil(1.025 * g.slack_px * g.ratio))
			end)
		end
	else
		(_fin_compress_grid(layout) && flag != 1) || return (W0, H0, flag)
		compressed = now !== nothing && (now[1] != W0 || now[2] != H0)
		slack = get(plan.memo, :band_slack, nothing)
		# A size holds when every cell fitted at the base is fitted there
		# with a plot box as large (within `tol` px): only blank was dropped.
		# The box, not the blank the fit reports: the compressed bands leave a
		# cell no blank at any size (a 1 x 2 pair given a bottom bar kept the
		# size its right bars had led to, its boxes 181 px wide for 270 at the
		# base). The search takes the least size within 1 px; a size the
		# figure has is kept within 2, as the fits read the state they start
		# from and the size found lands tenths of a px either side of the
		# bound in the state it leads to (an :aps pair with a bottom bar,
		# searched to 154.8 px with 118.9 px boxes for 119.7 at the base, had
		# 118.5 px boxes at 155 px and was given up).
		holds(g, tol) = all(fits) do (cell, f)
			h = get(g, cell, nothing)
			h !== nothing && h.width_px >= f.width_px - tol && h.height_px >= f.height_px - tol
		end
		# The fits at another size read the domains, bars and wrapped titles
		# drawn now, and a grid's change with the size: the gaps between rows
		# are paper fractions, so the room their labels take grows as the
		# figure shrinks, a short row wraps its y title, and the bands give
		# up at most `_ROOM_MAX_SHARE`. So a size found from one state need
		# not hold in the state it leads to (a :nature 2 x 2 grid of labelled
		# fields with bars went 252 -> 246 -> 135 -> 110 px and back on
		# successive passes). A compressed size the figure has is therefore
		# kept while it holds (its own fits, no probe). One that no longer
		# holds (a later call changed the cells, or the grid at the base no
		# longer compresses) is searched again from the base, at most
		# `_FIN_SIZE_SEARCHES` times in a row (`flag` 1 + n); when the size
		# found then stops holding too, the compression is given up for the
		# base size (`flag` 1), and the figure is not compressed again until
		# its base size or its size record changes.
		if compressed
			slack !== nothing && holds(now[3], 2.0) && return (now[1], now[2], 0)
			flag == 1 + _FIN_SIZE_SEARCHES && return (W0, H0, 1)
			flag = flag == 0 ? 2 : flag + 1
		end
		# A grid the plan at the base size does not compress (its compressed
		# bands lost a cell, `_fin_plan_and_fit`) is drawn at the base size.
		slack === nothing && return (W0, H0, flag)
		dropH = hfree && slack.y !== nothing && sum(slack.y) > 1 ? H0 - clamp(round(H0 - sum(slack.y)), lowH, H0) : 0.0
		dropW = wfree && slack.x !== nothing && sum(slack.x) > 1 ? W0 - clamp(round(W0 - sum(slack.x)), lowW, W0) : 0.0
		D = max(dropH, dropW)
		D > 0 || return (W0, H0, flag)
		# From the base: the size keeps `u` px of the larger drop (`u = 0`:
		# all of it, `u = D`: the base), the least `u` that holds found by
		# `_fin_least_size`, the full drop (which holds unless the room grows
		# as above) tried first.
		at(u) = (W0 - round(dropW * (D - u) / D), H0 - round(dropH * (D - u) / D))
		probe(u) = (ok = holds(_fin_plan_and_fit(ctx, accs, bars, at(u)...)[2], 1.0);
			# Holding: one px less is the next trial; else the bracket is halved.
			(ok, ok ? u - 1 : NaN))
		newW, newH = at(_fin_least_size(probe, 0.0, D, (0.0,)))
	end
	# Only a side that was fitted is rounded to whole px: the other keeps its
	# size exactly (a journal column, 89 mm = 336.378 px, stays 89 mm).
	newW = newW == W0 ? W0 : Float64(round(Int, newW))
	newH = newH == H0 ? H0 : Float64(round(Int, newH))
	return newW, newH, flag
end

# The least whole size in [lo, hi) at which `probe` holds, or `hi` when none
# does (`hi` itself holds). Sizes below that boundary do not hold and those
# above it do. `probe(s)` answers `(holds, next)`, `next` its estimate of the
# boundary, or `nothing` (no fit at `s`), which ends the search at the least
# size known to hold. The search keeps the greatest size known not to hold
# and the least known to hold, and tries `guesses` (the first strictly
# between them) and then each estimate; it halves the bracket instead when
# an estimate falls outside it or the last trial did not halve it. Every
# trial narrows the bracket, so the search ends.
function _fin_least_size(probe, lo::Float64, hi::Float64, guesses)
	bad = ceil(lo) - 1.0
	ok = ceil(hi)
	trial = NaN
	for g in guesses
		s = round(g)
		if isfinite(s) && bad < s < ok
			trial = s
			break
		end
	end
	halve = false
	while ok - bad > 1
		width = ok - bad
		(halve || !(bad < trial < ok)) && (trial = floor((bad + ok) / 2))
		answer = probe(trial)
		answer === nothing && break
		holds, estimate = answer
		holds ? (ok = trial) : (bad = trial)
		halve = ok - bad > width / 2
		trial = round(estimate)
	end
	return ok == ceil(hi) ? hi : ok
end

# L11: px of blank each column (`axis = 1`) or row (`axis = 2`) band of the
# grid leaves in every cell it holds: the least the fitted equal-aspect
# cells there leave beside (above and below) their plot boxes; 0 for a band
# holding another cell or a cell spanning several bands. A cell that follows a
# fitted one on a shared axis (`_fin_share_fitted!`) leaves what that one leaves.
# `nothing` without bands.
function _fin_band_slack(plan, fits, axis::Int)
	bands = _room_bands(plan, axis)
	bands === nothing && return nothing
	lo, hi = bands
	n = length(lo)
	slack = fill(Inf, n)
	for key in plan.area_order
		a = plan.areas[key]
		(a.grid && a.ref !== nothing) || continue
		i = searchsortedfirst(lo, round(a.ref[axis][1]; digits = 9))
		j = searchsortedfirst(hi, round(a.ref[axis][2]; digits = 9))
		(i <= n && j <= n) || return nothing
		fit = a.aspect && a.ykey !== nothing ? get(fits, (a.key, a.ykey), nothing) : nothing
		fit === nothing && i == j && any(fits) do ((xkey, ykey), f)
			root = _fin_match_root(plan.layout.fields, axis == 1 ? xkey : ykey)
			root !== nothing && _fin_follows_fitted(plan, a, xkey, f, root, axis)
		end && continue
		# A band cut to a box smaller than the least slot the fit fits a cell
		# in (`_FIN_FIT_MIN_PX`) would make the compressed plan give that
		# cell up (fields 13 px tall in the rows of a :nature 2 x 2 grid with
		# bars): it keeps a px more than that.
		s = fit === nothing || i != j ? 0.0 : axis == 1 ?
			Float64(fit.free_px - max(0.0, _FIN_FIT_MIN_PX + 1 - fit.width_px)) :
			Float64(fit.slack_px - max(0.0, _FIN_FIT_MIN_PX + 1 - fit.height_px))
		for k in i:j
			slack[k] = min(slack[k], s)
		end
	end
	return [isfinite(s) ? max(s, 0.0) : 0.0 for s in slack]
end

# Single figures without a size (decision D10 M3a): the default width, the
# height derived from the field aspect; a tall field keeps the default height
# and derives the width. Bounds: height 200..default, width 300..default (px)
# at the 700 x 500 default, scaled down with a smaller default; whatever the
# bounds cut off is absorbed by the domain fit.
const _FIN_MIN_FIGURE_HEIGHT = 200.0
const _FIN_MIN_FIGURE_WIDTH = 300.0

# Bias (px) by which a fitted x domain exceeds the plot width it needs, so that
# plotly's exactness guard (`constrain = "domain"`) always shrinks x, toward
# its colorbar (`constraintoward = "right"`), and never y: the bar length then
# equals the plot height exactly even when the margin estimate is a few px off.
_fin_bias(w::Float64) = 0.025 * w + 4.0

# The fitted domains and bar placements of every equal-aspect cell. A grid
# cell is fitted, centred, inside the slot the room solve gave its column and
# row (`slots`, paper; D17), any other cell inside its reference area; `push` (px per
# paper edge) grows the margin estimates for the decorations beyond the
# paper (`_room_edge_needs`). The plot box and its colorbars of a single
# figure are centred in the figure, its y tick labels included.
function _fin_fit_cells(ctx::_FinContext, layout::Layout, accs, bars_by_area, W::Float64, H::Float64;
		slots = Dict{Symbol, _RoomBox}(), push = nothing)
	results = Dict{Tuple{Symbol, Symbol}, Any}()
	grid_layout = ctx.grid
	cells = _fin_aspect_cells(layout, accs)
	isempty(cells) && return results
	domains = Dict{Symbol, NTuple{2, Float64}}()
	placed = Dict{Tuple{Symbol, Symbol}, Any}()
	# The domains a former run fitted (`_fin_fit!`).
	fit_record = _room_drawn_record(ctx)
	record_kept = _room_record_kept(layout)
	bar_record = _room_cbar_record(layout)
	# An inset fitted for its own aspect is fitted inside its host's box: the
	# hosts are fitted first in every pass (the order is kept otherwise).
	insets = Dict((i.xkey, i.ykey) => i for i in ctx.insets)
	inset_record = isempty(insets) ? nothing : _fin_inset_record(layout)
	isempty(insets) || sort!(cells; by = c -> haskey(insets, (c[1], c[2])), alg = MergeSort)
	# Nothing is written during the fit, so the plot areas of a positions
	# layout hold for all cells and both passes.
	area_cache = IdDict{Any, Any}()
	# The margins depend on where the fitted cells and bars end up, and an
	# axis near the paper edge pushes by how far it is from it
	# (`_fin_margins`): passes until no domain moves by `_FIN_FIT_SETTLE_PX`,
	# so the fit does not depend on the domains it starts from (vm-08: a
	# free height chosen from a half-converged fit moved 1 px per finalize).
	previous = Dict{Symbol, NTuple{2, Float64}}()
	bar_len_px = Dict{Int, Float64}()
	history = NamedTuple{(:domains, :placed, :boxes_px)}[]
	# D17: the bars of a grid cell fitted in its solved slot sit in the room
	# the solve took beside it, inside the paper, so where they are drawn now
	# pushes no margin of this fit (a cell given up before has its bar beyond
	# the paper edge, and counting it there kept the margin, and so the cell,
	# too small to fit: an :aps 1 x 2 grid with bar titles never settled).
	slotted = Set{Int}(item.index for (xkey, ykey, _) in cells if haskey(slots, xkey)
		for item in _fin_hug_items(ctx, layout, bars_by_area, xkey, ykey))
	# The bars this fit places (those of the cells it fits). The first pass
	# has placed none yet; it measures the margins without them, as every
	# later pass does with them where the fit puts them (they take only the
	# room the fit leaves them inside the right margin, so they push no
	# margin there). Counted where they are drawn now, a bar hugging a box
	# of an earlier fit pushed the right margin of the first pass only (an
	# equal-aspect field with a colorbar, sm2-02 / apib2-01: 68 px for 50),
	# so the first pass fitted a smaller box than every later one, and a
	# figure already at its fit took that transient for a cycle through
	# the drawn domains (below) and went back and forth between two fits on
	# every finalize.
	hugged = Set{Int}(item.index for (xkey, ykey, _) in cells
		for item in _fin_hug_items(ctx, layout, bars_by_area, xkey, ykey))
	for pass in 1:_FIN_FIT_PASSES
		bar_boxes = Any[]
		moved = Set{Int}(item.index for (_, fit) in placed for item in fit.hug)
		# The bars not placed by this fit are measured at the plot height the
		# margins leave (bars move only the right margin), as the placed ones
		# are, not at the figure height (a fraction bar then got the tick
		# labels of a longer bar than plotly draws).
		unplaced_Hp = nothing
		for (key, items) in bars_by_area
			for item in items
				_fin_bar_vertical(item.bar) || continue
				item.slot !== nothing && (item.index in moved || item.index in slotted ||
					(pass == 1 && item.index in hugged)) && continue
				if unplaced_Hp === nothing
					m0 = _fin_margins(layout, accs, W, H, domains, Any[]; reserve = _fin_reserve_of(ctx, W, H))
					push === nothing || (m0 = _room_grow_margins(m0, push, layout, W, H; capped = !_fin_sizing(ctx)))
					unplaced_Hp = max(H - m0.t - m0.b, 1.0)
				end
				x = _cbar_real(item.bar, :x, 1.02)
				push!(bar_boxes, (x = x, xanchor = _cbar_string(item.bar, :xanchor, "left"),
					width = _fin_bar_width(layout, item, unplaced_Hp)))
			end
		end
		for (_, fit) in placed
			for (x, width) in fit.bar_boxes
				push!(bar_boxes, (x = x, xanchor = "left", width = width))
			end
		end
		margins = _fin_margins(layout, accs, W, H, domains, bar_boxes; reserve = _fin_reserve_of(ctx, W, H))
		push === nothing || (margins = _room_grow_margins(margins, push, layout, W, H; capped = !_fin_sizing(ctx)))
		Wp = W - margins.l - margins.r
		Hp = H - margins.t - margins.b
		(Wp > 20 && Hp > 20) || return results
		for (xkey, ykey, w_per) in cells
			(_fin_is_base_axis(layout, xkey) && _fin_is_base_axis(layout, ykey)) || continue
			aspect = _fin_cell_aspect(layout, xkey, ykey, w_per, accs)
			aspect === nothing && continue
			ratio, fixed = aspect
			inset = get(insets, (xkey, ykey), nothing)
			ref = inset === nothing ? _fin_reference(ctx, layout, xkey, ykey, grid_layout) :
				_fin_inset_reference(ctx, layout, inset, inset_record, placed)
			ref === nothing && continue
			slot = get(slots, xkey, nothing)
			# Ours to fit: the domain the fit recorded (`_fin_fit!` records
			# every fitted domain), or the cell's whole reference area. With the
			# record kept, any other domain was set by someone else and is the
			# user's, also one inside the cell (sm2-10: a `relayout!` of an
			# equal-aspect cell's y domain was fitted over on the next call).
			# Without a record (a `meta` of the user's that is not a mapping) a
			# domain inside its grid cell, or inside the slot the band solve
			# gave the cell (D17 moves a cell past its grid rectangle), is ours.
			dx, dy = _fin_domain(layout, xkey), _fin_domain(layout, ykey)
			rec = get(fit_record, String(xkey), nothing)
			at_ref = all(isapprox.((dx[1], dx[2], dy[1], dy[2]), (ref[1][1], ref[1][2], ref[2][1], ref[2][2]); atol = 1e-9))
			(at_ref || (rec !== nothing && all(isapprox.(rec, [dx[1], dx[2], dy[1], dy[2]]; atol = 1e-9))) ||
				(!record_kept && ((_fin_within(dx, ref[1]) && _fin_within(dy, ref[2])) ||
					(slot !== nothing && _fin_within(dx, slot[1]) && _fin_within(dy, slot[2]))))) || continue
			# The trace bars of this cell (by area key = x ref) that are ours to move.
			hug = _fin_hug_items(ctx, layout, bars_by_area, xkey, ykey)
			pad_px = _FIN_CBAR_PAD * Wp
			# The bars are measured at the length this fit gives them (that of
			# the pass before; the slot height in the first pass), not at the
			# length they are drawn with now: their tick step, and so their
			# width, changes with the length, and measured at the drawn length
			# the fit had one result per drawn state, the next finalize
			# another (sm2-02: a 40 x 20 field fitted the same 389 px figure
			# 0.3 or 10.9 px short of its height).
			slot_h = (something(slot, ref)[2][2] - something(slot, ref)[2][1]) * Hp
			widths = [_fin_bar_width(layout, item, Hp; len_px = get(bar_len_px, item.index, slot_h)) for item in hug]
			bars_px = isempty(hug) ? 0.0 : pad_px + sum(widths) + _FIN_CBAR_GAP * (length(hug) - 1)
			# A grid cell's bars sit in the room the solve took for them beyond
			# its slot (D17); at the paper edge they take what the margin cannot
			# hold, less what the solve left beyond the slot there
			# (`_room_solve!`).
			room = if slot === nothing || ref[1][2] >= 1 - 1e-6
				edge = max(0.0, bars_px - _fin_right_allowance(layout, accs, ref, grid_layout, Wp, Hp; area_cache = area_cache))
				slot === nothing ? edge : max(0.0, edge - max(0.0, ref[1][2] - slot[1][2]) * Wp)
			else
				0.0
			end
			fref = something(slot, ref)
			rw = (fref[1][2] - fref[1][1]) * Wp
			rh = (fref[2][2] - fref[2][1]) * Hp
			Wa = rw - room
			(Wa > _FIN_FIT_MIN_PX && rh > _FIN_FIT_MIN_PX) || continue
			if Wa - _fin_bias(rh * ratio) >= rh * ratio
				h = rh
				w = rh * ratio
			else
				w = Wa / 1.025 - 4.0 / 1.025
				h = w / ratio
			end
			bias = _fin_bias(w)
			free = max(0.0, rw - (w + bias + room))
			x0 = fref[1][1] * Wp + free / 2
			if slot !== nothing
				# D17: the plot box centred in its solved slot.
				x0 = fref[1][1] * Wp + clamp((rw - room - w) / 2 - bias, 0.0, free)
			elseif layout.subplots.rows * layout.subplots.cols == 1 && ref == ((0.0, 1.0), (0.0, 1.0))
				# Single figure: centre the visible group (y tick labels and
				# title, plot box, colorbars) in the figure [-l, Wp + r].
				labels = _fin_left_decoration(layout, accs, ykey, ((rh - h) / 2 / Hp, (rh + h) / 2 / Hp), Hp)
				group = labels + w + bars_px
				x0 = clamp((Wp + margins.r - margins.l) / 2 - group / 2 + labels - bias, 0.0, free)
			end
			y0 = fref[2][1] * Hp + (rh - h) / 2
			xd = (x0 / Wp, (x0 + w + bias) / Wp)
			yd = (y0 / Hp, (y0 + h) / Hp)
			# The domains drawn now when they are within `_FIN_SNAP_PX` of the
			# fit (the fit and the room solve read each other and approach
			# their fixed point geometrically; block_diagram moved 0.008 px
			# after the cap of rounds).
			cx = _fin_range_pair(_layout_axis_domain(layout, xkey))
			cy = _fin_range_pair(_layout_axis_domain(layout, ykey))
			if cx !== nothing && cy !== nothing && _fin_snap_close(xd, cx, Wp) && _fin_snap_close(yd, cy, Hp)
				x0 += (cx[1] - xd[1]) * Wp
				xd, yd = (Float64(cx[1]), Float64(cx[2])), (Float64(cy[1]), Float64(cy[2]))
			end
			domains[xkey] = xd
			domains[ykey] = yd
			# The cells of the column (row) sharing this x (y) axis are drawn over
			# the same domain (`_fin_share_fitted!`): their labels push the
			# margins from there.
			for (own, at, drawn) in ((xkey, ref[1], xd), (ykey, ref[2], yd))
				root = _fin_match_root(layout.fields, own)
				(root === nothing || grid_layout[] === nothing) && continue
				for (key, _) in layout.fields
					(key isa Symbol && key !== own && _fin_is_axis_key(key) && String(key)[1] == String(own)[1]) || continue
					_fin_match_root(layout.fields, key) === root || continue
					cell = _layout_axis_domain(grid_layout[], key)
					(cell !== nothing && all(isapprox.(cell, at; atol = 1e-9))) && (domains[key] = drawn)
				end
			end
			boxes = Tuple{Float64, Float64}[]
			placements = Dict{Symbol, Any}[]
			ours = Set{Int}()   # the bars whose `len` is the package's
			x = xd[2] + _FIN_CBAR_PAD
			for (item, width) in zip(hug, widths)
				floor = _room_min_bar_len(_fin_font_size(layout), item.bar, Hp; cap = yd[2] - yd[1])
				# Never longer than the fitted box, also when the box is as
				# tall as its cell (cbar-05: a user `len` of 0.5 on a cell of
				# 0.27 ran off the page and over the next row).
				drawn, wrote = _room_span(_fin_domain(layout, ykey)), get(bar_record, _room_bar_key(item), (nothing, nothing))[2]
				len = min(_room_bar_len(item.bar, drawn, yd[2] - yd[1];
					floor = floor, cell = _room_span(ref[2]), wrote = wrote), max(yd[2] - yd[1], floor))
				_room_bar_len_ours(item.bar, drawn; floor = floor, wrote = wrote) && push!(ours, item.index)
				push!(placements, Dict{Symbol, Any}(
					:x => x, :xanchor => "left", :xref => "paper",
					:y => (yd[1] + yd[2]) / 2, :yanchor => "middle",
					:len => len, :lenmode => "fraction", :ypad => 0,
				))
				push!(boxes, (x, width))
				x += (width + _FIN_CBAR_GAP) / Wp
				bar_len_px[item.index] = len * Hp
			end
			placed[(xkey, ykey)] = (xdomain = xd, ydomain = yd, ref = ref, box = ((x0 + bias) / Wp, xd[2]), hug = hug,
				placements = placements, ours = ours, bar_boxes = boxes, free_px = free, slack_px = rh - h, ratio = ratio,
				width_px = w + bias, height_px = h, fixed = fixed)
		end
		results = placed
		pass >= 2 && !isempty(previous) && _fin_same_domains(domains, previous, Wp, Hp) && break
		# The passes can cycle instead of settling: a y axis whose tick
		# labels widen past a box height (more ticks) narrows the box below
		# it, where they are narrow again (an :aps 30 x 30 heatmap with a
		# title, a math bar title and axis labels repeated every 5 passes and
		# never settled). Once the domains of a pass repeat, the pass of the
		# cycle with the smallest plot boxes is the fit: its margins hold the
		# widest labels, and it is the same pass whichever domains the fit
		# started from. Only passes count, not the domains drawn now: the
		# first pass starts from estimates (the bars' lengths, the margins
		# of the drawn domains) that a figure already at its fit need not
		# reproduce, and a return to the drawn domains after it, taken for a
		# cycle, chose that first pass on one finalize and the drawn domains
		# on the next (sm2-02, apib2-01).
		boxes_px = sum(f -> (f.box[2] - f.box[1]) * Wp * (f.ydomain[2] - f.ydomain[1]) * Hp, values(placed); init = 0.0)
		push!(history, (domains = copy(domains), placed = copy(placed), boxes_px = boxes_px))
		repeat_of = findfirst(h -> _fin_same_domains(domains, h.domains, Wp, Hp), @view history[1:(end - 1)])
		if repeat_of !== nothing
			cycle = history[(repeat_of + 1):end]
			rank(h) = (h.boxes_px, [v for k in sort!(collect(keys(h.domains))) for v in h.domains[k]])
			results = cycle[argmin(map(rank, cycle))].placed
			break
		end
		previous = copy(domains)
	end
	return results
end

# layout-fuzz-r2-10: the cells of a grid column whose x axes are matched
# (`shared_xaxes`) to the x axis of a fitted equal-aspect field take the
# field's fitted x domain. plotly.js draws a matched axis over its own
# domain, so a line cut whose domain the room solve sized for the column was
# drawn on another px scale than the field narrowed inside it (:nature, the
# field in the lower row: the tick at x = 4 9 px apart; a 3 x 1 grid with
# the field in the middle row under every style). With the same domain, each
# shrinks toward the same right end (`constraintoward`, `_fin_fit!`) to the
# same width. Only sides the solve may write move (a domain of the user's
# is kept), and the result is recorded like any domain of the solve.
#
# The cells of a grid row whose y axes are matched (`shared_yaxes`) take the
# field's fitted y domain in the same way: a profile beside a field was drawn
# over the whole row, on another px scale than the y labels they share.
function _fin_share_fitted!(plan, fits)
	for ((xkey, ykey), fit) in fits, along in 1:2
		root = _fin_match_root(plan.layout.fields, along == 1 ? xkey : ykey)
		root === nothing && continue
		for key in plan.area_order
			a = plan.areas[key]
			_fin_follows_fitted(plan, a, xkey, fit, root, along) || continue
			a.final = along == 1 ? ((fit.xdomain[1], fit.xdomain[2]), a.final[2]) :
				(a.final[1], (fit.ydomain[1], fit.ydomain[2]))
			# Within `_FIN_SNAP_PX` of what is drawn: kept, as the solve keeps
			# it (`_room_solve!`, which compared the column's domain).
			(_fin_snap_close(a.final[1], a.current[1], plan.Wp) && _fin_snap_close(a.final[2], a.current[2], plan.Hp)) &&
				(a.final = a.current)
		end
	end
	return plan
end

# Whether area `a` takes the x (`along = 1`) or y domain of the field fitted on `xkey`,
# whose axis there belongs to the `matches` group of `root`.
function _fin_follows_fitted(plan, a, xkey::Symbol, fit, root::Symbol, along::Int)
	(a.kind === :xy && a.key !== xkey && a.managed && !a.frozen && a.ref !== nothing) || return false
	_fin_match_root(plan.layout.fields, along == 1 ? a.key : a.ykey) === root || return false
	all(isapprox.(a.ref[along], fit.ref[along]; atol = 1e-9)) || return false
	return all(side -> a.writable[side], along == 1 ? (:left, :right) : (:bottom, :top))
end

# Whether the axis domains `a` and `b` (same axes) are within
# `_FIN_FIT_SETTLE_PX` of each other in a plot region `Wp` x `Hp` px.
_fin_same_domains(a, b, Wp::Float64, Hp::Float64) = keys(a) == keys(b) &&
	all(k -> all(abs.(a[k] .- b[k]) .* (String(k)[1] == 'x' ? Wp : Hp) .<= _FIN_FIT_SETTLE_PX), keys(a))

# Fit passes at most, and the px below which a domain counts as unchanged
# between passes (`_fin_fit_cells`); two or three passes in practice. A box
# away from the paper edge can need many more: plotly pushes the margin of
# its y labels only when they do not fit beside it, and the estimate of that
# margin follows the fitted domain a few px per pass (a 300 px :publication
# 11 x 40 field came down from 53 px to the 10 px margin by 2.4 px per pass,
# 24 passes, and with 6 passes per round took 6 finalize rounds, past the
# cap). A pass costs no plan: a sweep of 175 single equal-aspect figures (5
# styles) allocated 1.0 GiB with 32 passes against 1.09 GiB with 6, which
# needed more rounds, and one of 72 grids 2.3-2.5 GiB with either.
const _FIN_FIT_PASSES = 32
const _FIN_FIT_SETTLE_PX = 1e-3
# Px a cell's slot (less its bars' room) must exceed in both directions to
# be fitted (`_fin_fit_cells`); a smaller cell is left to the room solve.
const _FIN_FIT_MIN_PX = 20.0

# ---------------------------------------------------------------------------
# Driver
# ---------------------------------------------------------------------------

function _fin_layout_value_changed(current, value)
	if value isa Tuple || value isa AbstractVector
		pair = _fin_range_pair(current)
		pair === nothing && return true
		return !(isapprox(pair[1], value[1]; atol = 1e-9) && isapprox(pair[2], value[2]; atol = 1e-9))
	elseif value isa Real && current isa Real
		return !isapprox(Float64(current), Float64(value); atol = 1e-9)
	end
	return !isequal(current, value)
end

# M3, M4 and D12 updates: the room the decorations of every plot area need
# (`_room_build`), the equal-aspect cells fitted inside it, the size of a
# single equal-aspect figure, and the decorations placed in their room.
# Returns whether anything was written.
function _fin_fit!(ctx::_FinContext, accs = _fin_collect_axes(ctx.p))
	ctx.memo[_FIN_AXES_KEY] = accs
	wrote = false
	for pass in 1:_FIN_MARGIN_PASSES
		w, again = _fin_fit_pass!(ctx, accs, pass < _FIN_MARGIN_PASSES)
		wrote |= w
		again || break
	end
	return wrote
end

# Margin raises solved with the room in one `_fin_fit!` (B1/B2): a decoration
# at the paper edge that plotly does not push the margin for (a panel label
# above the top cell) raises `layout.margin`, which shrinks the plot area,
# which moves an equal-aspect box centred in its slot and so what the
# decoration needs (device_geometry: 4 -> 21 -> 23 -> 24 px, one finalize
# round each, with the domains following at a third of the step: more than
# `_FIN_FIT_ROUNDS` rounds). A pass that raises a margin writes all it
# solved (domains, records and margins stay consistent) and runs again at the
# new margins, at most this many passes per `_fin_fit!`.
const _FIN_MARGIN_PASSES = 4

# One fit and room pass (see `_fin_fit!`). Returns `(wrote, again)`: `again`
# when `restart` and the pass raised a margin or changed an axis title wrap.
function _fin_fit_pass!(ctx::_FinContext, accs, restart::Bool)
	p = ctx.p
	layout = p.layout
	bars = _fin_collect_bars(p, ctx.insets)
	W, H = _fin_figure_size(ctx, layout)
	wrote = _fin_wrap_bar_titles!(ctx, accs, bars[1], W, H)
	wrote && (bars = _fin_collect_bars(p, ctx.insets))
	# A wrap changed here moves the domains this pass solves, which the
	# wrap reads: the pass runs again (`again`), within this `_fin_fit!`.
	# Run once per finalize round, a y title wrapped one line more for each
	# line the x title of its row gained as the column narrowed, and the
	# rounds ran out before the titles settled (seams-25: an empty :aps 2 x 2
	# grid, a long x title in cell (1, 2) and a long y title in cell (1, 1)).
	wrapped = _fin_wrap_axis_titles!(ctx, accs, W, H)
	wrote |= wrapped
	plan, fits = _fin_plan_and_fit(ctx, accs, bars, W, H)
	# M3a / L11: a figure whose size is free (`_fin_size_choice`) is sized to
	# its equal-aspect cells, always from its base size, so the size follows
	# the fields and a second pass finds it unchanged.
	# A figure at a size of ours whose cells no longer fit there is sized
	# again from its base too.
	# Curves on equal axes leave the figure its size.
	choice = ctx.size === nothing &&
		(any(fit -> fit.fixed, values(fits)) || _fin_meta_get(layout, _FIN_SIZE_KEY) isa AbstractVector) ?
		_fin_size_choice(layout) : nothing
	if choice !== nothing
		W0, H0, wfree, hfree = choice
		at_base = W0 == W && H0 == H
		# The size is searched with the margins the room engine raised for the
		# size the figure has given back (`_fin_unraised_margins`): read as
		# they are, the search carried the needs of the last size into every
		# size it tried, and a hairline field with a bottom colorbar went 179 ->
		# 188 -> 188 -> 179 px on successive finalizes (its raise of the bottom
		# margin decided where the plot region ran out). The plans it tries
		# raise the margins for their own size, uncapped (`_fin_sizing`).
		unraised = _fin_unraised_margins(layout)
		if unraised === nothing
			now = (W, H, fits)
			at_base || ((plan, fits) = _fin_plan_and_fit(ctx, accs, bars, W0, H0))
			newW, newH, flag = _fin_sizing!(() -> _fin_free_size(ctx, plan, fits, W0, H0, wfree, hfree, accs, bars;
				now = now, flag = _fin_size_flag(layout)), ctx)
		else
			newW, newH, flag = _fin_with_margin(layout, unraised) do
				_fin_sizing!(ctx) do
					now = (W, H, _fin_plan_and_fit(ctx, accs, bars, W, H)[2])
					base_plan, base_fits = _fin_plan_and_fit(ctx, accs, bars, W0, H0)
					_fin_free_size(ctx, base_plan, base_fits, W0, H0, wfree, hfree, accs, bars;
						now = now, flag = _fin_size_flag(layout))
				end
			end
			at_base || ((plan, fits) = _fin_plan_and_fit(ctx, accs, bars, W0, H0))
		end
		recorded = _fin_meta_get(layout, _FIN_SIZE_KEY) isa AbstractVector
		# A chosen size within 1 px of the one the figure has is kept: the fit
		# at the base size reads the current domains, so a size that rounds
		# near a half px would alternate (an L11 pair with a shared bar went
		# 356 <-> 357 px on every finalize).
		if recorded
			(newW != W0 && abs(newW - W) <= 1) && (newW = W)
			(newH != H0 && abs(newH - H) <= 1) && (newH = H)
		end
		if newW != W || newH != H
			size_updates = Dict{Symbol, Any}(:width => _style_number(newW), :height => _style_number(newH))
			# A size found with the raised margins given back is drawn from
			# them too: the room solve at the new size then raises what that
			# size needs, as the search counted. Started from the margins
			# raised for the old size it could settle on another layout of
			# the new size (a field with two colorbars and a math bar title
			# above the second: the search counted the title in the blank
			# above the box, the solve in a raised top margin), from which the
			# search returned the old size, and the two sizes alternated on
			# every pass.
			# Only for a single figure, whose case this is: written back with
			# a grid's compressed size too, a grid settled one finalize late
			# (block_diagram after `figsize!(sf, :ieee; columns = 2)`).
			if unraised !== nothing && layout.subplots.rows * layout.subplots.cols == 1
				for (letter, base) in _room_owned_margins(layout)
					size_updates[Symbol(:margin_, letter)] = _style_number(base)
				end
			end
			wrote |= _fin_relayout!(ctx, size_updates)
			W, H = newW, newH
			wrote |= _fin_wrap_axis_titles!(ctx, accs, W, H)
			plan, fits = _fin_plan_and_fit(ctx, accs, bars, W, H)
		elseif !at_base
			plan, fits = _fin_plan_and_fit(ctx, accs, bars, W, H)
		end
		# A figure left at its base size without a record keeps no size of ours.
		if recorded || newW != W0 || newH != H0
			record = Any[W0, H0, newW, newH, wfree ? 1 : 0, hfree ? 1 : 0]
			flag == 0 || push!(record, flag)
			isequal(_fin_meta_get(layout, _FIN_SIZE_KEY), record) ||
				(wrote |= _fin_meta_set!(layout, _FIN_SIZE_KEY, record))
		end
	end
	layout_updates = plan.updates
	# M3b: fitted domains and hugging bars. Every fitted domain is recorded
	# with the room record, so the next run still knows it for ours, also
	# outside its grid cell (D17 bands, L11 compression), and tells a domain
	# the user set inside the cell from it (`_fin_fit_cells`).
	record = _room_record(layout)
	fit_record = copy(record)
	for ((xkey, ykey), fit) in fits
		if !all(item -> _fin_item_writable(ctx, item), fit.hug)
			moved = any(((key, dom),) -> _fin_layout_value_changed(_layout_axis_domain(layout, key), dom),
				((xkey, fit.xdomain), (ykey, fit.ydomain))) ||
				any(((item, placement),) -> !_room_same_place(item.bar, placement), zip(fit.hug, fit.placements))
			moved && _fin_live_skip!(ctx)
			continue
		end
		for (key, dom) in ((xkey, fit.xdomain), (ykey, fit.ydomain))
			current = _layout_axis_domain(layout, key)
			_fin_layout_value_changed(current, dom) && (layout_updates[Symbol(key, :_domain)] = [dom[1], dom[2]])
		end
		fit_record[String(xkey)] = Float64[fit.xdomain[1], fit.xdomain[2], fit.ydomain[1], fit.ydomain[2]]
		_fin_layout_value_changed(_cmn_mapping_get(get(layout.fields, xkey, nothing), :constraintoward), "right") &&
			(layout_updates[Symbol(xkey, :_constraintoward)] = "right")
		# plotly.js shrinks every x axis of a `matches` group (shared x
		# axes) to the fitted field's width, each toward its own
		# `constraintoward`: the other cells of the group are shrunk toward
		# the bar side too, so the same x value is drawn at the same px
		# (layout-fuzz-r2-10: a line cut under a field with `shared_xaxes`
		# was drawn 9.5-13.7 px left of it).
		root = _fin_match_root(layout.fields, xkey)
		if root !== nothing
			for (key, axis) in layout.fields
				(key isa Symbol && key !== xkey && _fin_is_axis_key(key) && String(key)[1] == 'x') || continue
				_fin_match_root(layout.fields, key) === root || continue
				_fin_layout_value_changed(_cmn_mapping_get(axis, :constraintoward), "right") &&
					(layout_updates[Symbol(key, :_constraintoward)] = "right")
			end
		end
		for (item, placement) in zip(fit.hug, fit.placements)
			plan.wrote |= _fin_place_bar!(ctx, layout_updates, item, placement)
			push!(plan.moved, (item, placement))
			_room_fit_bars(plan)[_room_bar_key(item)] = item.index in fit.ours ? Float64[1.0, Float64(placement[:len])] : nothing
		end
		area = get(plan.areas, xkey, nothing)
		area === nothing || (area.final = (fit.box, fit.ydomain))
	end
	# The entry of a cell no longer fitted goes with its domain (a cell the
	# user resized); those of the room solve's areas are its own. A cell too
	# small to fit now (`_FIN_FIT_MIN_PX`) is still at the recorded domain:
	# without its entry a larger figure took that domain for the user's.
	for (name, rec) in collect(fit_record)
		area = get(plan.areas, Symbol(name), nothing)
		area !== nothing && !area.aspect && continue
		any(k -> k[1] === Symbol(name), keys(fits)) && continue
		(area !== nothing && area.ykey !== nothing && all(isapprox.(rec,
			Float64[_fin_domain(layout, area.key)..., _fin_domain(layout, area.ykey)...]; atol = 1e-9))) && continue
		delete!(fit_record, name)
	end
	# Compared as `_room_recorded` reads it (to 1e-9): a domain the fit
	# computes again rounds differently in the last bit (1.0 against
	# 1.0000000000000002, B1/B2), which is no change and must not cost a
	# round.
	same_record = keys(fit_record) == keys(record) &&
		all(k -> all(isapprox.(fit_record[k], record[k]; atol = 1e-9)), keys(record))
	if !same_record
		value = isempty(fit_record) ? nothing : Dict{Any, Any}(Symbol(k) => v for (k, v) in fit_record)
		wrote |= _fin_meta_set!(layout, _ROOM_RECORD_KEY, value)
	end
	isempty(fits) || _fin_share_fitted!(plan, fits)
	# D12: plot areas give up the room their decorations need; every owner
	# places its decorations in it.
	isempty(fits) || _room_assign_slots!(plan)
	_room_write_domains!(plan)
	wrote |= _fin_place_insets!(ctx, plan, fits, layout_updates)
	for owner in _ROOM_OWNERS
		_room_place!(plan, Val(owner))
	end
	# A mutation that bound traces which existed before it to a coloraxis
	# after the coloraxis bar was placed for its other traces (a 3-D
	# `shared_coloraxis = true` call in a cell links the surfaces already in
	# the figure last): a bar still at that placement moves next to all of
	# the plot areas using the coloraxis, as `shared_colorbar!` places it.
	for (id, rebound) in _fin_rebound_coloraxes(ctx)
		axis = get(layout.fields, Symbol(id), nothing)
		_cmn_mapping_get(axis, :showscale) === false && continue
		bar = _symbol_dict(_cmn_mapping_get(axis, :colorbar))
		haskey(bar, :x) || continue
		side = _cbar_string(bar, :orientation, "v") == "h" ? :bottom : :right
		all_regions, _ = _cbar_coloraxis_regions(p, id, 1)
		others = Any[]
		for (index, trace) in enumerate(p.data)
			index in rebound && continue
			_cbar_scale_id(trace, _cbar_slot(trace, index)) == id || continue
			_cbar_push_region!(others, _cbar_trace_region(p, trace))
		end
		(isempty(others) || length(others) == length(all_regions)) && continue
		_cbar_placement_matches(bar, _cbar_region_placement(side, others)) || continue
		target = _cbar_region_placement(side, all_regions)
		item = _FinBar(0, nothing, id, bar, nothing, others[1], false)
		plan.wrote |= _fin_place_bar!(ctx, layout_updates, item, target)
		push!(plan.moved, (item, target))
	end
	wrote |= plan.wrote
	# Math titles drawn as annotations follow their bars; panel titles follow
	# the cells whose x domain changes here.
	annotations = _fin_title_annotations(p, plan.moved, plan.annotations)
	annotations = _fin_align_bar_titles(plan, annotations)
	annotations = _fin_follow_panel_titles(layout, layout_updates, annotations)
	# A math colorbar title is an annotation, which plotly does not count in
	# the margins: grow them to fit a title beside its bar
	# (`title_side = :right`), and every title of a bar the room engine does
	# not place (the user's `x`/`y`; plotly pushes the margins for the bar
	# alone).
	free = Set{String}()
	for items in values(plan.bars[1]), item in items
		item.title === nothing && continue
		(haskey(plan.bar_items, _room_bar_key(item)) ||
			(item.coloraxis === nothing && item.index in plan.skip_bars)) && continue
		push!(free, item.title)
	end
	needs = _fin_title_margins(layout, annotations === nothing ? get(layout.fields, :annotations, nothing) : annotations,
		plan, free)
	for (letter, needed) in needs
		_room_note_margin!(plan, letter, needed)
		key = Symbol(:margin_, letter)
		current = _cmn_mapping_get(get(layout.fields, :margin, nothing), letter)
		queued = get(layout_updates, key, nothing)
		have = max(_fin_isfinite_real(current) ? Float64(current) : getfield(_FIN_PLOTLY_MARGIN, letter),
			_fin_isfinite_real(queued) ? Float64(queued) : 0.0)
		needed > have && (layout_updates[key] = needed)
	end
	# (plotly.js holds the end labels of the axes itself, `automargin`.)
	for (letter, px) in _fin_bar_end_needs(plan)
		_room_note_margin!(plan, letter, px)
		key = Symbol(:margin_, letter)
		current = _cmn_mapping_get(get(layout.fields, :margin, nothing), letter)
		_fin_isfinite_real(current) || continue      # a side left to plotly holds a label
		queued = get(layout_updates, key, nothing)
		have = max(Float64(current), _fin_isfinite_real(queued) ? Float64(queued) : 0.0)
		px > have + 0.5 && (layout_updates[key] = _style_number(ceil(px)))
	end
	# A horizontal bar under a fitted field spans the fitted box, which the fit
	# computed for the plot height of the plan's margins; plotly draws the
	# height of its own pushes, a few px off (layout-fuzz-04: a bottom bar
	# 13.5 px short of a wide field whose plot came out 3.6 px taller). The
	# vertical margins are written as the plan estimated them, so plotly
	# (which takes the larger of a margin and its push) draws that height.
	# So, at the top, for a vertical bar hugging a fitted field: its length
	# is a share of the plot height plotly draws, while the field keeps the
	# fitted height (layout-fuzz-r2-04: under :ieee the push of a cell title
	# left the plot taller than the estimate, and the bar ran 9 px past the
	# field at both ends). The bottom margin stays plotly's: written as the
	# generous x label estimate, it left a blank band under the x title and a
	# field 7 px shorter (vm-08).
	bottom_bar = !isempty(fits) && any(r -> r.owner === :colorbar && r.side === :bottom &&
		any(k -> k[1] === r.area, keys(fits)), plan.requests)
	side_bar = !isempty(fits) && any(fit -> any(item -> _fin_bar_vertical(item.bar), fit.hug), values(fits))
	if bottom_bar || side_bar
		margins = _fin_unheld_margins(plan, fits)
		for letter in (bottom_bar ? (:t, :b) : (:t,))
			est = Float64(getfield(margins, letter))
			current = _cmn_mapping_get(get(layout.fields, :margin, nothing), letter)
			_fin_isfinite_real(current) || continue
			_room_note_margin!(plan, letter, est)
			queued = get(layout_updates, Symbol(:margin_, letter), nothing)
			have = max(Float64(current), _fin_isfinite_real(queued) ? Float64(queued) : 0.0)
			est > have + 0.5 && (layout_updates[Symbol(:margin_, letter)] = _style_number(ceil(est)))
		end
	end
	_room_margin_updates!(plan)
	for (letter, px) in _fin_pie_margin_needs(plan)
		_room_note_margin!(plan, letter, px)
		current = _cmn_mapping_get(get(layout.fields, :margin, nothing), letter)
		have = _fin_isfinite_real(current) ? Float64(current) : getfield(_FIN_PLOTLY_MARGIN, letter)
		px > max(have, something(get(layout_updates, Symbol(:margin_, letter), nothing), 0.0)) + 0.5 &&
			(layout_updates[Symbol(:margin_, letter)] = _style_number(ceil(px)))
	end
	# What polar and ternary subplots need outside their discs is kept too
	# (`_fin_domain_margin_needs`).
	for (letter, px) in _fin_domain_margin_needs(p, H, W)
		_room_note_margin!(plan, letter, px)
	end
	wrote |= _room_settle_margins!(plan)
	# A margin change resizes the plot area this pass solved for.
	margin_changed = any(k -> haskey(layout_updates, k), (:margin_l, :margin_r, :margin_t, :margin_b))
	if annotations !== nothing
		_fin_same_annotations(get(layout.fields, :annotations, nothing), annotations) ||
			(layout_updates[:annotations] = annotations)
	end
	wrote |= _fin_relayout!(ctx, layout_updates)
	wrote |= _fin_thin_bar_ticks!(ctx, plan.Wp, plan.Hp)
	wrote |= _fin_thin_disc_ticks!(ctx, plan.Wp, plan.Hp)
	wrote |= _fin_thin_axis_ticks!(ctx, accs, plan.Wp, plan.Hp)
	wrote |= _fin_turn_radial_labels!(ctx, plan.Wp, plan.Hp)
	wrote |= _fin_place_figure_annotations!(ctx, accs, W, H; margins = _fin_drawn_margins(plan))
	return wrote, restart && (margin_changed || wrapped)
end

# plotly.js (colorbar/draw.js) draws a colorbar `len` (a fraction) of
# the plot height (a vertical bar) or width less twice its pad, and takes
# from that length a title above or below a vertical bar (its height + 5 px)
# or right of a horizontal one (its width + half its font size); a bar left
# with no length has no colours. The px `(width, height)` of plot the bars of
# `bars_by_area` (`_fin_collect_bars`) need for that at their full length (the
# engine lengthens a bar of its own up to the plot, `_room_min_bar_len`), 0
# without a bar whose length follows the plot.
function _fin_bar_plot_needs(bars_by_area, layout::Layout)
	need_w = need_h = 0.0
	font = _fin_font_size(layout)
	for items in values(bars_by_area), item in items
		bar = item.bar
		_cbar_string(bar, :lenmode, "fraction") == "fraction" || continue
		_, along = _fin_bar_title_length(bar, font)
		if _fin_bar_vertical(bar)
			need_h = max(need_h, along + 2 * _cbar_real(bar, :ypad, 10.0) + 1)
		else
			need_w = max(need_w, along + 2 * _cbar_real(bar, :xpad, 10.0) + 1)
		end
	end
	return (need_w, need_h)
end

# The end of `bar` its title stands at (`:t`, `:b`, `:r`) and the px it takes
# from the length of the bar there; `(nothing, 0.0)` for a bar without a title
# or with one beside its length.
function _fin_bar_title_length(bar::Dict{Symbol, Any}, font::Float64)
	text = _cbar_title_text(bar)
	(text === nothing || isempty(text)) && return (nothing, 0.0)
	title = get(bar, :title, nothing)
	size = _fin_bar_title_size(bar, title, font)
	vertical = _fin_bar_vertical(bar)
	side = something(_fin_string(_cmn_mapping_get(title, :side)), vertical ? "top" : "right")
	vertical && side in ("top", "bottom") && return (Symbol(side[1]), _text_extent(text, size)[2] + 5)
	!vertical && side == "right" && return (:r, _text_extent(text, size)[1] + size / 2)
	return (nothing, 0.0)
end

# Margins (px, by side letter) that hold the end tick labels of the colorbars.
# A bar as long as its plot area (`ypad` 0) has the label of a tick at its end
# half outside. plotly.js pushes the margins for the bar alone, so under the
# 4 px margins of the journal styles that label left the page and was not drawn
# (the bar of a field on [0, 1] ended without its "1"). The bars are read with
# the placements this pass wrote (`plan.moved`).
function _fin_bar_end_needs(plan)
	needs = Dict{Symbol, Float64}()
	font = _fin_font_size(plan.layout)
	moved = Dict{String, Dict{Symbol, Any}}()
	for (item, placement) in plan.moved
		mergewith!(merge, moved, Dict(_room_bar_key(item) => placement))
	end
	for items in values(plan.bars[1]), item in items
		bar = merge(item.bar, get(() -> Dict{Symbol, Any}(), moved, _room_bar_key(item)))
		_cmn_mapping_get(bar, :showticklabels) === false && continue
		occursin("inside", _cbar_string(bar, :ticklabelposition, "outside")) && continue
		vertical = _fin_bar_vertical(bar)
		at, anchor, ref, pad = vertical ? (:y, :yanchor, :yref, :ypad) : (:x, :xanchor, :xref, :xpad)
		(_cbar_string(bar, :lenmode, "fraction") == "fraction" && _cbar_string(bar, ref, "paper") == "paper") || continue
		extent = vertical ? plan.Hp : plan.Wp
		first, last = _cbar_span(_cbar_real(bar, at, 0.5), _cbar_real(bar, :len, 1.0),
			_cbar_string(bar, anchor, vertical ? "middle" : "center"))
		inset = _cbar_real(bar, pad, 10.0)
		title_end, title_px = _fin_bar_title_length(bar, font)
		len = max((last - first) * extent - 2 * inset - title_px, 1.0)
		size = _fin_mapping_font_size(bar, :tickfont, font)
		# plotly.js draws the bar of filled contours over its bands, past the
		# colour limits: its ends are taken to have a tick.
		banded = item.slot !== nothing && _cbar_is_banded_contour(plan.p.data[item.index], item.slot)
		range = banded ? nothing : item.range
		for (high, letter, inside) in ((true, vertical ? :t : :r, 1 - last), (false, vertical ? :b : :l, first))
			distance, text, labels = 0.0, nothing, bar
			if range !== nothing && range[1] < range[2] && isfinite(range[2] - range[1])
				tick = _fin_end_tick(bar, range[1], range[2], len; vertical, high)
				tick === nothing && continue
				distance = abs((high ? range[2] : range[1]) - tick[1]) / (range[2] - range[1]) * len
				text = tick[2]
				text === nothing && (labels = merge(bar, Dict{Symbol, Any}(:tickvals => [tick[1]], :ticktext => nothing)))
			end
			reach = if vertical
				above, below = text === nothing ? (0.0, 0.0) : _text_math_overhang(text, size)
				high ? _FIN_LABEL_ABOVE_EM * size + above : _FIN_LABEL_BELOW_EM * size + below
			else
				chars = text === nothing ? _fin_tick_chars(labels, NaN, NaN, len, false, false) : _fin_label_chars(text)
				high && _cbar_string(bar, :showexponent, "") == "last" && (chars += _FIN_BAR_OFFSET_CHARS)
				0.3 * size * chars + _FIN_LABEL_SIDE_PX
			end
			px = reach - distance - inside * extent - inset - (letter === title_end ? title_px : 0.0)
			px > 0 && (needs[letter] = max(get(needs, letter, 0.0), px))
		end
	end
	return needs
end

# How far (em) the box of a tick label reaches above and below its tick on a
# vertical axis or bar: plotly.js puts the text baseline 0.35 em under it.
# (Measured above: 0.65 em in Verdana, 0.54-0.56 em in Times and Arial.) Over
# a digit that leaves about 3 px of paper; beside a label the same is added.
const _FIN_LABEL_SIDE_PX = 3.0
const _FIN_LABEL_ABOVE_EM = _TEXT_LINE_ABOVE_EM - 0.35
const _FIN_LABEL_BELOW_EM = _TEXT_LINE_BELOW_EM + 0.35

# The margins of a figure `width` x `height` px whose explicit margins leave
# the plot shorter (narrower) than its colorbars need (`_fin_bar_plot_needs`)
# are lowered in proportion until they leave that (a 300 x 120 px heatmap with
# a colorbar title under the default 60 + 50 px margins left a 10 px plot, and
# a bar without length).
# This is the one case where a margin of the user's or the style's is
# lowered, and it is written back once the plot holds the bars with it
# (`_FIN_BAR_MARGIN_KEY`); a side left to plotly is not written. A raise of
# the room engine is the engine's to give up (`_fin_cap_margin_sum!` keeps
# the bars' plot too): the rule reads the margin it was raised from, and
# lowers that only when it is too large itself (lowering the raise took it
# from the engine, which then kept a 2 px plot). Queues the margin writes in
# `updates`; returns whether the record changed.
function _fin_bar_margin_updates!(updates::Dict{Symbol, Any}, p::Plot, bars_by_area, width::Float64, height::Float64)
	layout = p.layout
	record = _fin_bar_margin_record(layout)
	need_w, need_h = _fin_bar_plot_needs(bars_by_area, layout)
	(need_w > 0 || need_h > 0 || !isempty(record)) || return false
	margin = get(layout.fields, :margin, nothing)
	base = _fin_margins_base(layout)
	raised = _room_owned_margins(layout)
	new = Dict{Symbol, NTuple{2, Float64}}()
	# A side as set: a write of this run, the margin a raise of the room
	# engine still held starts from, or the margin before a lowering of this
	# rule that it still holds.
	as_set(letter) = begin
		queued = get(updates, Symbol(:margin_, letter), nothing)
		_fin_isfinite_real(queued) && return Float64(queued)
		haskey(raised, letter) && return raised[letter]
		have = getfield(base, letter)
		rec = get(record, letter, nothing)
		rec !== nothing && abs(have - rec[2]) <= 0.5 ? rec[1] : have
	end
	for (a, b, extent, need) in ((:l, :r, width, need_w), (:t, :b, height, need_h))
		va, vb = as_set(a), as_set(b)
		room = max(extent - need, 0.0)
		lower = need > 0 && va + vb > room
		for (letter, v) in ((a, va), (b, vb))
			key = Symbol(:margin_, letter)
			(_fin_isfinite_real(_cmn_mapping_get(margin, letter)) || haskey(updates, key)) || continue
			(lower || !haskey(raised, letter) || haskey(updates, key)) || continue
			want = lower ? floor(v * room / (va + vb)) : v
			lower && (new[letter] = (v, want))
			queued = get(updates, key, nothing)
			have = _fin_isfinite_real(queued) ? Float64(queued) : getfield(base, letter)
			abs(want - have) > 0.5 && (updates[key] = _style_number(want))
		end
	end
	new == record && return false
	return _fin_meta_set!(layout, _FIN_BAR_MARGIN_KEY,
		isempty(new) ? nothing : Dict{Any, Any}(letter => Float64[v[1], v[2]] for (letter, v) in new))
end

# The record of `_fin_bar_margin_updates!` in `layout.meta`: side letter =>
# [the margin as set, the margin as lowered].
const _FIN_BAR_MARGIN_KEY = Symbol("plotlysupply:barmargin")

function _fin_bar_margin_record(layout::Layout)
	raw = _fin_meta_get(layout, _FIN_BAR_MARGIN_KEY)
	out = Dict{Symbol, NTuple{2, Float64}}()
	raw isa AbstractDict || return out
	for (k, v) in raw
		letter = Symbol(k)
		letter in (:l, :r, :t, :b) || continue
		(v isa AbstractVector && length(v) == 2 && all(_fin_isfinite_real, v)) || continue
		out[letter] = (Float64(v[1]), Float64(v[2]))
	end
	return out
end

# The plot size (px) explicit margins leave at least: plotly.js's own
# automargin keeps `layout.minreducedwidth`/`minreducedheight` (default
# 64 px) for the plot, but takes an explicit margin as given, and margins
# summing past the figure made it throw "Something went wrong with axis
# scaling" in the export (layout-fuzz-08: :nature 336 x 252 px, a long left
# title above and a wrapped long x title with a three-entry legend below,
# top 67 + bottom 193 px). At most half the figure on a smaller one.
const _FIN_MIN_PLOT_PX = 64.0

# Lowers the margins on opposite sides, if queued or owned by the engine, that
# leave the plot less than `_FIN_MIN_PLOT_PX` of the figure's `W` x `H` px, or
# less than the colorbars need (`need`, `(width, height)` px,
# `_fin_bar_plot_needs`): the queued ones, in proportion, to whole px (a side
# left to plotly, unset, counts with plotly's default). What they were raised
# for no longer fits beside the plot: it is drawn over it rather than the
# export failing. An owned side that is not queued counts with what it `wants`: the cap
# then has one result, also when a pass queues only one side (a flat field with a bar
# below took 1 px in turns from the top and the bottom).
function _fin_cap_margin_sum!(layout::Layout, updates::AbstractDict{Symbol}, W::Float64, H::Float64;
		owned = nothing, need = (0.0, 0.0), wants = Dict{Symbol, Float64}())
	margin = get(layout.fields, :margin, nothing)
	base = _fin_margins_base(layout)
	for (a, b, extent, floor_key) in ((:l, :r, W, :minreducedwidth), (:t, :b, H, :minreducedheight))
		ka, kb = Symbol(:margin_, a), Symbol(:margin_, b)
		adjust_a = haskey(updates, ka) || (owned !== nothing && haskey(owned, a))
		adjust_b = haskey(updates, kb) || (owned !== nothing && haskey(owned, b))
		(adjust_a || adjust_b) || continue
		value(key, letter) = begin
			queued = get(updates, key, nothing)
			_fin_isfinite_real(queued) && return Float64(queued)
			haskey(wants, letter) && return wants[letter]
			current = _cmn_mapping_get(margin, letter)
			return _fin_isfinite_real(current) ? Float64(current) : getfield(base, letter)
		end
		va, vb = value(ka, a), value(kb, b)
		least = get(layout.fields, floor_key, nothing)
		least = _fin_isfinite_real(least) && least > 0 ? Float64(least) : _FIN_MIN_PLOT_PX
		limit = extent - min(least, extent / 2)
		qa = adjust_a ? va : 0.0
		qb = adjust_b ? vb : 0.0
		if owned !== nothing
			ba = min(va, get(owned, a, getfield(base, a)))
			bb = min(vb, get(owned, b, getfield(base, b)))
			# Prefer the constructor's or user's margins when they leave a
			# drawable area. Distribute the reduction across our raises.
			if ba + bb <= extent - 2
				limit = max(limit, ba + bb)
				qa = adjust_a ? va - ba : 0.0
				qb = adjust_b ? vb - bb : 0.0
			end
		end
		least_px = a === :l ? need[1] : need[2]
		least_px > 0 && (limit = min(limit, extent - least_px))
		excess = va + vb - limit
		excess > 0 || continue
		qa + qb > 0 || continue
		share = min(excess / (qa + qb), 1.0)
		for (key, letter, v, q) in ((ka, a, va, qa), (kb, b, vb, qb))
			q > 0 || continue
			capped = max(v - q, floor(v - q * share))
			# Capped back to the margin the figure has: nothing to write (a
			# rewrite of the same value on every pass left a small figure
			# with a bottom colorbar never settled).
			current = _cmn_mapping_get(margin, letter)
			if _fin_isfinite_real(current) && abs(Float64(current) - capped) < 0.5
				delete!(updates, key)
			else
				updates[key] = _style_number(capped)
			end
		end
	end
	return updates
end

# ---------------------------------------------------------------------------
# W5: axis titles longer than the figure
# ---------------------------------------------------------------------------

# Line break `_fin_wrap_axis_titles!` writes: a bare `<br>`, as a user's line
# break (`_label` turns "\n" into one). Which breaks are ours is recorded in
# `layout.meta` (`_FIN_WRAP_RECORD_KEY`: axis key => [title as written,
# title as wrapped]); every pass starts from the title as written while the
# axis still shows our wrap, and a title the user changed is theirs (L7; the
# text carries no marker, so no U+200B reaches a PDF's text layer).
# It must be a bare `<br>`: plotly.js counts a title's extra lines with
# `/<br(\s+.*)?>/g`, whose greedy `.*` makes `<br />` ... `<br />` ONE match, so
# a title of three or more lines written with `<br />` was placed one line
# (two for four lines) too close to its tick labels and drew over them
# (optical_infra, V1: gap 0 px instead of the 11 px of `title.standoff`).
const _FIN_WRAP_BREAK = "<br>"
const _FIN_WRAP_RECORD_KEY = Symbol("plotlysupply:wrap")

# Wraps kept against a join (`_fin_wrap_axis_titles!`): `layout.meta`
# `_FIN_WRAP_HOLD_KEY`, axis key => [title as wrapped, room px]. While the
# axis shows that wrap, a title with fewer lines is written only at more
# than that room.
const _FIN_WRAP_HOLD_KEY = Symbol("plotlysupply:wraphold")

function _fin_wrap_holds(layout::Layout)
	raw = _fin_meta_get(layout, _FIN_WRAP_HOLD_KEY)
	out = Dict{String, Tuple{String, Float64}}()
	raw isa AbstractDict || return out
	for (k, v) in raw
		(v isa AbstractVector && length(v) == 2 && v[1] isa AbstractString && _fin_isfinite_real(v[2])) || continue
		out[String(k)] = (String(v[1]), Float64(v[2]))
	end
	return out
end

# Lines of a title: `<br>` breaks, and the rows of a wrapped math title.
_fin_wrap_lines(text::AbstractString) =
	1 + count(_FIN_LINE_BREAK, text) + (startswith(text, '$') ? count("\\\\", text) : 0)

# The wrap record of `layout`: axis key => (title as written, as wrapped,
# whether the title had a standoff the wrap did not write: the user's or
# the title gap's, D24). A standoff of `_FIN_WRAP_STANDOFF` px found later
# is then not the wrap's either (the wrap writes its standoff only on a
# title without one). Written as [as written, as wrapped], with `true` after
# them for such a standoff.
const _FinWrapRecord = Dict{String, Tuple{String, String, Bool}}

function _fin_wrap_record(layout::Layout)
	meta = get(layout.fields, :meta, nothing)
	raw = meta isa AbstractDict || meta isa PlotlyBase.PlotlyAttribute ?
		_cmn_mapping_get(meta, _FIN_WRAP_RECORD_KEY) : nothing
	out = _FinWrapRecord()
	raw isa AbstractDict || return out
	for (k, v) in raw
		(v isa AbstractVector && length(v) in (2, 3) && v[1] isa AbstractString && v[2] isa AbstractString) ||
			continue
		out[String(k)] = (String(v[1]), String(v[2]), length(v) == 3 && v[3] === true)
	end
	return out
end

# Writes the wrap record. Returns whether it changed.
function _fin_wrap_record_write!(layout::Layout, old::_FinWrapRecord, new::_FinWrapRecord)
	new == old && return false
	value = isempty(new) ? nothing : Dict{Any, Any}(Symbol(k) =>
		(v[3] ? Any[v[1], v[2], true] : Any[v[1], v[2]]) for (k, v) in new)
	return _fin_meta_set!(layout, _FIN_WRAP_RECORD_KEY, value)
end

# Bookkeeping of the finalizer in `layout.meta` (plotly.js ignores it, so it
# needs no redraw): `value` under our `key`, or the key removed for
# `nothing`; the user's own entries are never touched, and a `meta` that is
# not a mapping is the user's and gets nothing. Written in place: a staged
# call commits `meta` back into the live figure's own object, which the
# user's other references (aliases into the layout) keep pointing at
# (layout_merge_preservation); the append-only fast path, whose staged
# layout shares `meta` with the live figure, gives the run its own copy
# first (`_fin_own_meta!`). Returns whether it wrote.
function _fin_meta_set!(layout::Layout, key::Symbol, value)
	meta = get(layout.fields, :meta, nothing)
	holder = meta isa PlotlyBase.PlotlyAttribute ? meta.fields : meta
	(holder === nothing || holder isa AbstractDict) || return false
	if value === nothing
		holder === nothing && return false
		found = false
		for k in collect(keys(holder))
			string(k) == String(key) && (delete!(holder, k); found = true)
		end
		isempty(holder) && delete!(layout.fields, :meta)
		return found
	end
	holder === nothing && (holder = Dict{Any, Any}(); layout.fields[:meta] = holder)
	# A meta read from JSON has String keys.
	holder[keytype(holder) <: AbstractString ? String(key) : key] = value
	return true
end

# The append-only fast path stages a call on a layout that shares `meta`
# with the live figure (`_is_high_level_readonly_layout_payload`): the run
# gets a copy of the mapping, its own records (`plotlysupply:` keys, which
# some writers change in place, `_s3_write_pads!`) copied too, so nothing it
# writes reaches the live figure before the call commits. The user's
# entries stay the same objects.
function _fin_own_meta!(layout::Layout)
	meta = get(layout.fields, :meta, nothing)
	holder = meta isa PlotlyBase.PlotlyAttribute ? meta.fields : meta
	holder isa AbstractDict || return nothing
	owned = copy(holder)
	for (k, v) in owned
		startswith(string(k), "plotlysupply:") && (owned[k] = deepcopy(v))
	end
	layout.fields[:meta] = meta isa PlotlyBase.PlotlyAttribute ? typeof(meta)(owned) : owned
	return nothing
end

_fin_meta_get(layout::Layout, key::Symbol) = (meta = get(layout.fields, :meta, nothing);
	meta isa AbstractDict || meta isa PlotlyBase.PlotlyAttribute ? _cmn_mapping_get(meta, key) : nothing)

# L11: whether the grid compresses rows and columns of equal-aspect cells
# that leave blank space (`subplots(...; compress = false)` records false).
const _FIN_COMPRESS_KEY = Symbol("plotlysupply:compress")
_fin_set_compress!(layout::Layout, flag::Bool) = (_fin_meta_set!(layout, _FIN_COMPRESS_KEY, flag ? nothing : false); nothing)
_fin_compress_grid(layout::Layout) = _fin_meta_get(layout, _FIN_COMPRESS_KEY) !== false
# Px a wrapped title keeps from the figure edges, and the mean glyph width
# (font sizes) the wrap assumes: a little above DejaVu Sans' (render probe
# W5: 26 characters of the optical_infra y title at 13 px drew 155 px long,
# 0.46 em), so a wrapped line fits.
const _FIN_WRAP_PAD = 4.0
const _FIN_WRAP_CHAR_EM = 0.55
# Share of the text-extent estimate the widest measured face fills (Verdana and
# DejaVu Sans 0.96-0.98 of it, plotly.js).
const _FIN_WRAP_WIDTH_SHARE = 0.98
# The words of `line` a break may stand between: split at the spaces outside `<…>`
# (`<span style="color: red">` stays whole; plotly.js carries open tags over a break).
_fin_title_words(line::AbstractString) = [m.match for m in eachmatch(r"(?:<[^<>]*>|[^ ])+", line)]

# `line` broken between words into lines of at most `max_chars` characters,
# or of the longest word when that is longer: it keeps a line of its own,
# and lines broken narrower than it add lines and no width (in a crowded
# grid "frequency f (Hz)" took three, "frequency" / "f" / "(Hz)").
function _fin_wrap_line(line::AbstractString, max_chars::Int)
	_fin_text_chars(line) <= max_chars && return String(line)
	words = _fin_title_words(line)
	limit = max(max_chars, maximum(_fin_text_chars, words; init = 0))
	lines = String[]
	current = ""
	for word in words
		candidate = isempty(current) ? String(word) : current * " " * word
		if isempty(current) || _fin_text_chars(candidate) <= limit
			current = candidate
		else
			push!(lines, current)
			current = String(word)
		end
	end
	isempty(current) || push!(lines, current)
	return join(lines, _FIN_WRAP_BREAK)
end

# `text` with every line (between the user's breaks, which are kept as
# written) wrapped at `max_chars`.
function _fin_wrap_title(text::AbstractString, max_chars::Int)
	out = IOBuffer()
	start = 1
	for m in eachmatch(_FIN_LINE_BREAK, text)
		print(out, _fin_wrap_line(SubString(text, start, prevind(text, m.offset)), max_chars), m.match)
		start = m.offset + ncodeunits(m.match)
	end
	print(out, _fin_wrap_line(SubString(text, start), max_chars))
	return String(take!(out))
end

# The index of the `}` closing the TeX group opened at `open` (a `{`) in `s`,
# a backslash escaping the character after it; `nothing` when unbalanced.
function _fin_tex_group_end(s::String, open::Int)
	depth = 0
	i = open
	n = lastindex(s)
	while i <= n
		c = s[i]
		if c == '\\'
			i = nextind(s, i)
			i > n && return nothing
		elseif c == '{'
			depth += 1
		elseif c == '}'
			depth -= 1
			depth == 0 && return i
		end
		i = nextind(s, i)
	end
	return nothing
end

# A one-row `$…$` title as `mathtext` writes it (text in `\text{…}`, math
# between the text runs, optionally all in one size switch such as
# `\large{…}`) split into the words it may break between: `(prefix, words)`
# with `prefix` the size switch (`""` for none) and each word a list of
# pieces `(is_text, tex)`. A break lies at a space of a text run, so a math
# run is never broken. `nothing` for a title that is not one such row
# (`$$…$$`, rows already, an environment, a `$` inside, unbalanced braces).
function _fin_math_title_words(text::AbstractString)
	s = String(text)
	(ncodeunits(s) >= 3 && startswith(s, '$') && endswith(s, '$') && !startswith(s, "\$\$")) || return nothing
	body = s[nextind(s, 1):prevind(s, lastindex(s))]
	(occursin('$', body) || occursin("\\\\", body) || occursin("\\begin", body)) && return nothing
	prefix = ""
	m = match(r"^\\([A-Za-z]+)\{", body)
	if m !== nothing && m.captures[1] in _MATHTEXT_SIZES
		close = _fin_tex_group_end(body, ncodeunits(m.match))
		close === nothing && return nothing
		if close == lastindex(body)
			prefix = "\\" * m.captures[1]
			body = body[nextind(body, ncodeunits(m.match)):prevind(body, close)]
		end
	end
	items = Tuple{Bool, String}[]
	run = IOBuffer()
	flush_run!() = (r = String(take!(run)); isempty(r) || push!(items, (false, r)); nothing)
	i, n = firstindex(body), lastindex(body)
	while i <= n
		c = body[i]
		if c == '\\' && startswith(SubString(body, i), "\\text{")
			flush_run!()
			open = i + 5
			close = _fin_tex_group_end(body, open)
			close === nothing && return nothing
			push!(items, (true, body[nextind(body, open):prevind(body, close)]))
			i = nextind(body, close)
		elseif c == '{'
			close = _fin_tex_group_end(body, i)
			close === nothing && return nothing
			print(run, SubString(body, i, close))
			i = nextind(body, close)
		elseif c == '}'
			return nothing
		elseif c == '\\'
			# A command (its letters) or an escaped character.
			j = nextind(body, i)
			j > n && return nothing
			k = j
			if isletter(body[j])
				while k <= n && isletter(body[k])
					k = nextind(body, k)
				end
			else
				k = nextind(body, j)
			end
			print(run, SubString(body, i, prevind(body, k)))
			i = k
		else
			print(run, c)
			i = nextind(body, i)
		end
	end
	flush_run!()
	words = Vector{Vector{Tuple{Bool, String}}}()
	current = Tuple{Bool, String}[]
	for (is_text, piece) in items
		if !is_text
			push!(current, (false, piece))
			continue
		end
		for (k, part) in enumerate(_fin_tex_text_words(piece))
			k > 1 && !isempty(current) && (push!(words, current); current = Tuple{Bool, String}[])
			isempty(part) || push!(current, (true, part))
		end
	end
	isempty(current) || push!(words, current)
	return (prefix, words)
end

# The text of a `\text{…}` argument split at the spaces a line may break at:
# not one of a group (`\textit{two words}`), of math in the text (`\(…\)`) or
# written as `\ `.
function _fin_tex_text_words(piece::AbstractString)
	words = [IOBuffer()]
	depth = 0
	escaped = false
	for c in piece
		if escaped
			depth += c == '(' ? 1 : c == ')' ? -1 : 0
		elseif c == ' ' && depth == 0
			push!(words, IOBuffer())
			continue
		else
			depth += c == '{' ? 1 : c == '}' ? -1 : 0
		end
		print(words[end], c)
		escaped = c == '\\' && !escaped
	end
	return String.(take!.(words))
end

# The TeX of `words` set on one row, a space between words (in a text run;
# `\text{ }` between two math runs).
function _fin_math_row_tex(words)
	out = IOBuffer()
	text = IOBuffer()
	in_text = false
	for (w, word) in enumerate(words)
		w > 1 && (print(text, ' '); in_text = true)
		for (is_text, piece) in word
			if is_text
				print(text, piece)
				in_text = true
			else
				in_text && print(out, "\\text{", String(take!(text)), "}")
				in_text = false
				print(out, piece)
			end
		end
	end
	in_text && print(out, "\\text{", String(take!(text)), "}")
	return String(take!(out))
end

# vm-xtitleoverlap, vm3-05: a one-row math title (`_fin_math_title_words`)
# broken between its words into the fewest rows whose drawn width
# (`_text_extent`, share `_FIN_WRAP_WIDTH_SHARE`) is at most `room` px at
# font `size`, as the centred MathJax array `mathtext` writes for a label of
# several lines (rows braced). A word wider than `room` keeps a row of its
# own, and the other rows may be as wide as it (narrower rows add height and
# no width: a crowded :aps grid broke "frequency f (Hz)" into three rows
# that ran into the cell below); a title that cannot break is returned as
# it is.
function _fin_wrap_math_title(text::AbstractString, room::Float64, size::Real)
	parsed = _fin_math_title_words(text)
	parsed === nothing && return String(text)
	prefix, words = parsed
	length(words) <= 1 && return String(text)
	sized(tex) = isempty(prefix) ? tex : prefix * "{" * tex * "}"
	width(ws) = _text_extent("\$" * sized(_fin_math_row_tex(ws)) * "\$", size)[1] * _FIN_WRAP_WIDTH_SHARE
	limit = max(room, maximum(w -> width([w]), words))
	fits(ws) = width(ws) <= limit
	rows = Vector{Vector{Vector{Tuple{Bool, String}}}}()
	current = Vector{Vector{Tuple{Bool, String}}}()
	for word in words
		candidate = vcat(current, [word])
		if isempty(current) || fits(candidate)
			current = candidate
		else
			push!(rows, current)
			current = [word]
		end
	end
	push!(rows, current)
	length(rows) == 1 && return String(text)
	body = "\\begin{array}{c}" * join(("{" * _fin_math_row_tex(r) * "}" for r in rows), "\\\\") * "\\end{array}"
	return "\$" * sized(body) * "\$"
end

# The paper bounds (`lo`, `hi`, `nothing` for the figure edge) along its axis
# within which the title of axis `key` stays clear of the titles of the
# neighbouring cells: the middle of the gap to the nearest base axis of the
# same letter on each side whose plot area overlaps this one across the axis
# (the cells of its row for an x axis, of its column for a y axis). `index`
# is `_fin_wrap_bounds_index(layout)`, built once for all the titles of a
# pass.
const _FinWrapBounds = Vector{Tuple{Symbol, NTuple{2, Float64}, NTuple{2, Float64}}}

function _fin_wrap_cell_bounds(layout::Layout, key::Symbol, vertical::Bool,
		index = _fin_wrap_bounds_index(layout))
	_fin_is_base_axis(layout, key) || return (nothing, nothing)
	own, cross = _fin_wrap_along(layout, key, vertical), _fin_wrap_across(layout, key, vertical)
	cross === nothing && return (nothing, nothing)
	return _fin_wrap_bounds_scan(index[String(key)[1]], key, (Float64(own[1]), Float64(own[2])),
		(Float64(cross[1]), Float64(cross[2])))
end

# The bounds of `_fin_wrap_cell_bounds` from the concretely typed `entries`
# (a function barrier: the scan runs once per title over every axis of its
# letter).
function _fin_wrap_bounds_scan(entries::_FinWrapBounds, key::Symbol, own::NTuple{2, Float64},
		cross::NTuple{2, Float64})
	lo = hi = nothing
	for (other, c, d) in entries
		other === key && continue
		min(c[2], cross[2]) - max(c[1], cross[1]) <= 1e-9 && continue
		if d[2] <= own[1] + 1e-9
			mid = (d[2] + own[1]) / 2
			lo = lo === nothing ? mid : max(lo, mid)
		elseif d[1] >= own[2] - 1e-9
			mid = (own[2] + d[1]) / 2
			hi = hi === nothing ? mid : min(hi, mid)
		end
	end
	return (lo, hi)
end

# The domain of axis `k` along it, and that of its anchor across it
# (`nothing` for an anchor that is no axis): `vertical` for a y axis.
_fin_wrap_along(layout::Layout, k::Symbol, vertical::Bool) =
	vertical ? _cmn_y_axis_domain(layout, k) : _fin_domain(layout, k)

function _fin_wrap_across(layout::Layout, k::Symbol, vertical::Bool)
	anchor = _fin_axis_key(_cmn_mapping_get(get(layout.fields, k, nothing), :anchor, vertical ? "x" : "y"))
	return anchor === nothing ? nothing : vertical ? _fin_domain(layout, anchor) : _cmn_y_axis_domain(layout, anchor)
end

# Per axis letter, `(key, across, along)` domains of every visible base axis
# with an axis anchor: what `_fin_wrap_cell_bounds` compares a title's cell
# with. Read once per `_fin_wrap_axis_titles!` pass (nothing it reads changes
# before the pass writes): scanned per title, the layout was read once per
# axis for every title wider than its cell, which in a large grid is every
# title (14 x 14 cells: 64 % of the fit's time).
function _fin_wrap_bounds_index(layout::Layout)
	index = Dict{Char, _FinWrapBounds}('x' => _FinWrapBounds(), 'y' => _FinWrapBounds())
	for (other, axis) in layout.fields
		(other isa Symbol && _fin_is_axis_key(other) && _fin_is_base_axis(layout, other)) || continue
		_cmn_mapping_get(axis, :visible) === false && continue
		letter = String(other)[1]
		c = _fin_wrap_across(layout, other, letter == 'y')
		c === nothing && continue
		d = _fin_wrap_along(layout, other, letter == 'y')
		push!(index[letter], (other, (Float64(c[1]), Float64(c[2])), (Float64(d[1]), Float64(d[2]))))
	end
	return index
end

# W5: a plain axis title longer than the figure can show along its axis
# (centred on the axis, `_FIN_WRAP_PAD` from the figure edges, figure
# `W` x `H` px, and from the middle of the gap to the next cell of its row or
# column, `_fin_wrap_cell_bounds`: vm-xtitleoverlap, the titles of a 1 x 3
# row ran into each other and only the last one was wrapped at the figure
# edge) is broken into lines between words; a title that fits again
# (a larger export, a shorter text) is joined again. A one-row math title
# breaks between the words of its text runs into the rows of a MathJax array
# (`_fin_wrap_math_title`); other math is left as written.
function _fin_wrap_axis_titles!(ctx::_FinContext, accs, W::Float64, H::Float64)
	layout = ctx.p.layout
	font = _fin_font_size(layout)
	# The margins with the push of the axis labels (a `tight_layout!` margin
	# of 4 px puts the plot area where the labels end, not at 4 px:
	# optical_cividis wrapped a title that fits).
	# A legend referenced to the container takes its strip too (vm3-05), at
	# the fewest rows it can wrap to (the plot width of the base margins): a
	# y title wrapped to more lines widens the left margin, which wraps a
	# horizontal legend to more rows, which shortens the plot; counted at the
	# drawn width, an :aps title went 2 -> 4 lines and its legend to one
	# column cut by plotly's height cap.
	base = _fin_margins_base(layout)
	widest = max(W - base.l - base.r, 1.0)
	m = _fin_margins(layout, accs, W, H, Dict{Symbol, NTuple{2, Float64}}(), Any[];
		reserve = _ -> _fin_legend_reserve(ctx, W, H, widest))
	Wp, Hp = max(W - m.l - m.r, 1.0), max(H - m.t - m.b, 1.0)
	updates = Dict{Symbol, Any}()
	record = _fin_wrap_record(layout)
	new_record = _FinWrapRecord()
	holds = _fin_wrap_holds(layout)
	new_holds = Dict{String, Tuple{String, Float64}}()
	title_band = _text_title_band(ctx.p)
	legend_left = m.l + _fin_outside_legend_left(ctx.p, Wp, Hp, (-Inf, 0.0))
	bounds_index = nothing
	titles, rooms = NamedTuple[], Dict{Any, Float64}()
	for (key, axis) in layout.fields
		(key isa Symbol && _fin_is_axis_key(key)) || continue
		rec = get(record, String(key), nothing)
		if _cmn_mapping_get(axis, :visible) === false
			# Kept while hidden: the axis may be shown again.
			rec === nothing || (new_record[String(key)] = rec)
			continue
		end
		text = _fin_title_text(axis)
		isempty(text) && continue
		# The title as written while the axis shows our wrap; a title the user
		# changed since is theirs, line breaks included.
		plain = rec !== nothing && text == rec[2] ? rec[1] : text
		# A math title breaks between the words of its text runs
		# (`_fin_wrap_math_title`; one `mathtext` wrote as a single row),
		# other `$` text is left as written.
		math = occursin('$', plain)
		math && _fin_math_title_words(plain) === nothing && continue
		size = _fin_mapping_font_size(_cmn_mapping_get(axis, :title), :font, _plotly_big_font(font))
		vertical = String(key)[1] == 'y'
		d = vertical ? _cmn_y_axis_domain(layout, key) : _fin_domain(layout, key)
		centre = vertical ? m.b + (d[1] + d[2]) / 2 * Hp : m.l + (d[1] + d[2]) / 2 * Wp
		extent = vertical ? H : W
		drawn = _text_extent(plain, size)[1]
		width = drawn * _FIN_WRAP_WIDTH_SHARE
		offset, span = vertical ? (m.b, Hp) : (m.l, Wp)
		# The cell bounds lie beyond the axis' own span: a title within it
		# (most are) fits them, and they are not looked up (Q27).
		lo, hi = if width <= (d[2] - d[1]) * span - 2 * _FIN_WRAP_PAD
			(nothing, nothing)
		else
			bounds_index === nothing && (bounds_index = _fin_wrap_bounds_index(layout))
			_fin_wrap_cell_bounds(layout, key, vertical, bounds_index)
		end
		lo_px = lo === nothing ? 0.0 : offset + lo * span
		hi_px = hi === nothing ? extent : offset + hi * span
		# A y title stays below the figure title's band (layout-fuzz-r2-14:
		# an :elsevier y title 230 px long ran into the figure title, its
		# page-edge room counting that band). Without a figure title it may
		# reach into the top margin (W5: wrapped only off the figure).
		vertical && (hi_px = min(hi_px, extent - title_band))
		vertical || hi !== nothing || (hi_px = min(hi_px, legend_left))
		room = 2 * min(centre - lo_px, hi_px - centre) - 2 * _FIN_WRAP_PAD
		# Panels of one row (column) with the same title break it alike, where
		# the title of the outer panel had room beside the plot for one line
		# and the next one had not.
		across = _fin_wrap_across(layout, key, vertical)
		alike = across === nothing ? key : (vertical, round.(Float64.(across); digits = 6), plain, size)
		rooms[alike] = min(get(rooms, alike, Inf), room)
		push!(titles, (; key, axis, rec, text, plain, math, size, drawn, width, alike))
	end
	for (; key, axis, rec, text, plain, math, size, drawn, width, alike) in titles
		room = rooms[alike]
		# (A font of 1e308 px leaves no room at all: errors-inputs-r2-03.)
		# A title whose characters are wider on average than
		# `_FIN_WRAP_CHAR_EM` (a monospace family: Courier New's 0.6 em) is
		# broken at its own average, or its lines ran past the page.
		count = _fin_text_chars(plain)
		char_em = count > 0 && size > 0 ? max(_FIN_WRAP_CHAR_EM, drawn / (count * size)) : _FIN_WRAP_CHAR_EM
		chars = room / (char_em * size)
		max_chars = chars >= 1 ? floor(Int, min(chars, Float64(typemax(Int32)))) : 1
		# A title that fits is left on one line: the char count above errs on
		# the large side (0.55 em against 0.46-0.5 drawn), so the width comes
		# from the text-extent estimate (widest face measured, share 0.98).
		wrapped = width <= room ? plain :
			math ? _fin_wrap_math_title(plain, room, size) : _fin_wrap_title(plain, max_chars)
		# The room follows the plot areas, which follow the titles' lines: a
		# join that gives the box the height (width) to move it back under
		# its own title made the next pass wrap it again, and two titles
		# swapped lines on every pass for good (oscsweep: :ieee, an 11-word x
		# and y title on an equal-aspect image, x 1 <-> 2 lines, y 3 <-> 2).
		# A change back to a title this axis showed earlier in the run keeps
		# the one with more lines, and a wrap kept against a join holds
		# until the room grows past the one it was kept at (a larger export,
		# a shorter text joins again).
		seen = get!(() -> Set{String}(), ctx.wrap_seen, key)
		hold = get(holds, String(key), nothing)
		held = hold !== nothing && hold[1] == text
		if wrapped != text && text != plain && _fin_wrap_lines(wrapped) < _fin_wrap_lines(text)
			if held && room <= hold[2] + 0.5
				wrapped = text
				new_holds[String(key)] = hold
			elseif wrapped in seen
				new_holds[String(key)] = (text, held ? max(hold[2], room) : room)
				wrapped = text
			end
		elseif held && wrapped == text
			new_holds[String(key)] = hold
		end
		push!(seen, text)
		title = _cmn_mapping_get(axis, :title)
		standoff = title isa AbstractString ? nothing : _cmn_mapping_get(title, :standoff)
		# A standoff of `_FIN_WRAP_STANDOFF` on a title our wrap shows is the
		# one the wrap wrote, unless the record says it was there before
		# (the user's) or it is the title gap's (D24, src/sci/axes.jl). The
		# user's stays when the title is joined again (it was removed as the
		# wrap's).
		value = _fin_isfinite_real(standoff) && standoff == _FIN_WRAP_STANDOFF
		ours = rec !== nothing && !rec[3] && value &&
			get(_axes_title_gap_record(layout), String(key), (NaN, NaN))[1] != standoff
		if wrapped != plain
			new_record[String(key)] = (plain, wrapped, standoff !== nothing && !ours)
		end
		wrapped == text && continue
		if title isa AbstractString
			updates[Symbol(key, :_title)] = Dict{Symbol, Any}(:text => wrapped)
			wrapped == plain || (updates[Symbol(key, :_title_standoff)] = _FIN_WRAP_STANDOFF)
			continue
		end
		updates[Symbol(key, :_title_text)] = wrapped
		# plotly.js (axes.js drawTitle) moves a left or top title out
		# by its extra lines only when `title.standoff` is set; without it
		# they run into the tick labels. Ours goes with our breaks.
		if wrapped != plain
			standoff === nothing && (updates[Symbol(key, :_title_standoff)] = _FIN_WRAP_STANDOFF)
		elseif ours
			updates[Symbol(key, :_title_standoff)] = nothing
		end
	end
	wrote = _fin_relayout!(ctx, updates)
	wrote |= _fin_wrap_record_write!(layout, record, new_record)
	if new_holds != holds
		wrote |= _fin_meta_set!(layout, _FIN_WRAP_HOLD_KEY,
			isempty(new_holds) ? nothing : Dict{Any, Any}(Symbol(k) => Any[v[1], v[2]] for (k, v) in new_holds))
	end
	return wrote
end

# The titles written along vertical colorbars (`title_side = :right`), broken where they
# are longer than the page or reach past the middle of the gap to the cell above or below.
# `layout.meta` `_FIN_BAR_WRAP_KEY` lists `[title as written, as wrapped]`, so a title that
# fits again is joined again and one the user changed is theirs.
const _FIN_BAR_WRAP_KEY = Symbol("plotlysupply:bar_wrap")

# Those titles with their text as written (`plain`), the room (px) along the bar, and
# their font.
function _fin_side_titles(ctx::_FinContext, accs, by_area, W::Float64, H::Float64)
	layout = ctx.p.layout
	root = _fin_font_size(layout)
	found = NamedTuple[]
	for items in values(by_area), item in items
		(_fin_bar_vertical(item.bar) && !item.inset && _cbar_string(item.bar, :yref, "paper") == "paper") || continue
		title = get(item.bar, :title, nothing)
		text = title isa AbstractString ? nothing : _cmn_mapping_get(title, :text)
		beside = item.title === nothing ? nothing : _fin_right_title_annotation(layout, item.title)
		if text isa AbstractString && !isempty(text) && _fin_string(_cmn_mapping_get(title, :side)) == "right"
			push!(found, (; item, text = String(text), size = _fin_bar_title_size(item.bar, title, root),
				font = _cmn_mapping_get(title, :font), note = nothing))
		elseif beside !== nothing && _cmn_mapping_get(beside, :text) isa AbstractString
			push!(found, (; item, text = String(_cmn_mapping_get(beside, :text)),
				size = _fin_mapping_font_size(beside, :font, root), font = nothing, note = _cmn_item_name(beside)))
		end
	end
	isempty(found) && return found
	raw = _fin_meta_get(layout, _FIN_BAR_WRAP_KEY)
	written = Dict{String, String}()
	for pair in (raw isa AbstractVector ? raw : ())
		pair isa AbstractVector && length(pair) == 2 && all(x -> x isa AbstractString, pair) && (written[pair[2]] = pair[1])
	end
	m = _fin_margins(layout, accs, W, H, Dict{Symbol, NTuple{2, Float64}}(), Any[]; reserve = _fin_reserve_of(ctx, W, H))
	Hp = max(H - m.t - m.b, 1.0)
	rows = _fin_wrap_bounds_index(layout)['y']
	for (key, block) in layout.fields
		_cmn_mapping_get(block, :domain) === nothing && continue
		_fin_is_axis_key(key) && continue
		d = _layout_subplot_domain(layout, key)
		d === nothing || push!(rows, (key, d[1], d[2]))
	end
	return map(found) do t
		plain = get(written, t.text, t.text)
		x, y = if _fin_bar_group(t.item) === nothing
			t.item.own.xdomain, t.item.own.ydomain
		else
			_cbar_union(_cbar_coloraxis_regions(ctx.p, _fin_bar_group(t.item), 1)[1])
		end
		len = _cbar_string(t.item.bar, :lenmode, "fraction") == "fraction" ? _cbar_real(t.item.bar, :len, 1.0) :
			_cbar_real(t.item.bar, :len, Hp) / Hp
		at = _cbar_real(t.item.bar, :y, 0.5)
		anchor = _cbar_string(t.item.bar, :yanchor, "middle")
		centre = m.b + (anchor == "top" ? at - len / 2 : anchor == "bottom" ? at + len / 2 : at) * Hp
		lo, hi = _fin_wrap_bounds_scan(rows, :none, Float64.(y), Float64.(x))
		low = lo === nothing ? 0.0 : m.b + lo * Hp
		high = hi === nothing ? H - _text_title_band(ctx.p) : m.b + hi * Hp
		room = 2 * min(centre - low, high - centre) - 2 * _FIN_WRAP_PAD - (t.note === nothing ? 0 : _TEXT_ANNOTATION_FRAME)
		family = _cmn_mapping_get(t.font, :family)
		family isa AbstractString || (family = _cmn_mapping_get(get(layout.fields, :font, nothing), :family))
		return (; t..., plain, room, family = family isa AbstractString ? String(family) : _text_scope_family())
	end
end

function _fin_wrap_bar_titles!(ctx::_FinContext, accs, by_area, W::Float64, H::Float64)
	layout = ctx.p.layout
	updates = Dict{Symbol, Any}()
	annotations = nothing
	record = Any[]
	wrote = false
	for t in _fin_side_titles(ctx, accs, by_area, W, H)
		plain = t.plain
		wrapped = _lt_wrap_to(plain, t.room, t.size, t.family)
		if wrapped != t.text
			if t.note !== nothing
				annotations === nothing && (annotations = collect(Any, layout.fields[:annotations]))
				index = findfirst(a -> _cmn_item_name(a) == t.note, annotations)
				annotations[index] = attr(; merge(_symbol_dict(annotations[index]), Dict{Symbol, Any}(:text => wrapped))...)
			elseif _fin_item_writable(ctx, t.item)
				title = attr(; merge(_symbol_dict(t.item.bar[:title]), Dict{Symbol, Any}(:text => wrapped))...)
				wrote |= _fin_place_bar!(ctx, updates, t.item, Dict{Symbol, Any}(:title => title))
			else
				_fin_live_skip!(ctx)
				wrapped = t.text
			end
		end
		wrapped == plain || push!(record, Any[plain, wrapped])
	end
	annotations === nothing || (updates[:annotations] = annotations)
	wrote |= _fin_relayout!(ctx, updates)
	value = isempty(record) ? nothing : record
	isequal(_fin_meta_get(layout, _FIN_BAR_WRAP_KEY), value) || (wrote |= _fin_meta_set!(layout, _FIN_BAR_WRAP_KEY, value))
	return wrote
end

# Px from the left of the plot region where a legend right of the plots begins that
# stands between the heights `span` (px above the bottom of the region: below 0, beside
# the x axis title); `Inf` without one.
function _fin_outside_legend_left(p::Plot, Wp::Float64, Hp::Float64, span)
	get(p.layout.fields, :showlegend, nothing) === false && return Inf
	left = Inf
	for (key, value) in p.layout.fields
		occursin(r"^legend\d*$", String(key)) || continue
		box = _symbol_dict(value)
		x, y = _lt_real(get(box, :x, nothing)), _lt_real(get(box, :y, nothing))
		(x !== nothing && y !== nothing && x >= 1 && get(box, :xref, "paper") == "paper" && get(box, :yref, "paper") == "paper" &&
			get(box, :xanchor, "auto") in ("left", "auto") && get(box, :yanchor, "auto") in ("top", "auto")) || continue
		size = _legend_box_size(p, String(key); wrap = Wp)
		size !== nothing && y * Hp > span[1] && y * Hp - size[2] < span[2] && (left = min(left, x * Wp))
	end
	return left
end

# `title.standoff` (px between tick labels and title) written with wrapped
# lines: plotly's base gap (axes.js: 10 px plus half a font size).
const _FIN_WRAP_STANDOFF = 10.0

# ---------------------------------------------------------------------------
# Z11 (G76): automatic ticks of short colorbars
# ---------------------------------------------------------------------------

# Least distance (font sizes) between the tick labels of a vertical colorbar;
# the labels of a horizontal bar keep one font size between them.
const _FIN_BAR_TICK_SPACING_EM = 2.0

# Whether `bar` carries the two tick values `_fin_bar_two_ticks` writes for a
# bar whose thinned automatic ticks would leave one label (V2): explicit
# values (`tickmode = "array"`, two `tickvals`, no `ticktext`) next to the
# `nticks` of the thinning, which plotly.js ignores in that mode and which is
# the mark (a bar of the user's with explicit ticks has none).
function _fin_bar_two_ticks_written(bar::Dict{Symbol, Any})
	_cbar_string(bar, :tickmode, "") == "array" || return false
	_fin_isfinite_real(get(bar, :nticks, nothing)) || return false
	haskey(bar, :ticktext) && return false
	values = get(bar, :tickvals, nothing)
	return (values isa AbstractVector || values isa Tuple) && length(values) >= 2
end

# `bar` without the tick values and count `_fin_thin_bar_ticks!` wrote: the
# automatic ticks they stand in for.
_fin_bar_without_written_ticks(bar::Dict{Symbol, Any}) =
	filter(entry -> !(first(entry) in (:tickmode, :tickvals, :nticks)), bar)

# `(automatic, ours)`: whether the ticks of `bar` are plotly's automatic ones,
# and whether its `nticks` is ours (written with an explicit `tickmode =
# "auto"` by `_fin_thin_bar_ticks!`; an `nticks` set without it is the user's).
function _fin_bar_tick_state(bar::Dict{Symbol, Any})
	mode = _cbar_string(bar, :tickmode, "")
	nticks = get(bar, :nticks, nothing)
	mode == "auto" && _fin_isfinite_real(nticks) && return (true, true)
	_fin_bar_two_ticks_written(bar) && return (true, true)
	values = get(bar, :tickvals, nothing)
	explicit = (values isa AbstractVector || values isa Tuple) && !isempty(values)
	automatic = mode in ("", "auto") && (nticks === nothing || isequal(nticks, 0)) &&
		get(bar, :dtick, nothing) === nothing && !explicit
	return (automatic, false)
end

# Px of the axis of bar `bar`, between the pads at both ends (default 10 px) and, on a
# horizontal bar, beside the title.
function _fin_bar_axis_px(layout::Layout, bar::AbstractDict, Wp::Float64, Hp::Float64)
	vertical = _fin_bar_vertical(bar)
	span = vertical ? Hp : Wp
	len = _cbar_string(bar, :lenmode, "fraction") == "fraction" ? _cbar_real(bar, :len, 1.0) * span :
		_cbar_real(bar, :len, span)
	return len - 2 * _cbar_real(bar, vertical ? :ypad : :xpad, _CBAR_DEFAULT_XPAD) - (vertical ? 0.0 : _fin_hbar_title_beside_px(layout, bar))
end

# Px plotly.js takes from a horizontal bar for the title beside it (colorbar/draw.js:
# its width and half its font size).
function _fin_hbar_title_beside_px(layout::Layout, bar::AbstractDict)
	_cbar_title_beside(bar) || return 0.0
	title = get(bar, :title, nothing)
	size = _fin_bar_title_size(bar, title, _fin_font_size(layout))
	return _text_extent(_cbar_title_text(bar), size)[1] + size / 2
end

# `(pair, spacing, width, font)` px of the tick labels of a horizontal bar `axis_px`
# long that shows `range`, as `_fin_x_label_set` gives them for an axis, at the bar's
# own ticks or at `values`; `nothing` when they are not known or number fewer than two.
function _fin_hbar_labels(layout::Layout, bar::AbstractDict, range, axis_px::Float64; values = get(bar, :tickvals, nothing))
	range === nothing && return nothing
	lo, hi = range
	(isfinite(lo) && isfinite(hi) && hi > lo && isfinite(hi - lo) && axis_px > 0) || return nothing
	font = _fin_mapping_font_size(bar, :tickfont, _fin_font_size(layout))
	family = _fin_tick_family(layout, bar)
	faces = _text_family_candidates(something(family, _text_scope_family()))
	texts = get(bar, :ticktext, nothing)
	explicit = (values isa AbstractVector || values isa Tuple) && !isempty(values)
	slack = 1e-9 * (hi - lo)
	at = explicit ? sort!(unique(Float64(v) for v in values if _fin_isfinite_real(v) && lo - slack <= v <= hi + slack)) : Float64[]
	explicit && length(at) < 2 && return nothing
	nticks = get(bar, :nticks, nothing)
	step = explicit ? minimum(diff(at)) : _fin_isfinite_real(nticks) && nticks > 0 && get(bar, :dtick, nothing) === nothing ?
		_fin_plotly_step((hi - lo) / nticks) : _fin_tick_step(bar, lo, hi, axis_px, false)
	(isfinite(step) && step > 0) || return nothing
	if explicit && (texts isa AbstractVector || texts isa Tuple) && !isempty(texts)
		width = maximum(t -> _text_extent(string(t), font; family)[1], texts)
		return (pair = width, spacing = step / (hi - lo) * axis_px, width = width, font = font)
	end
	numbers = _fin_bar_without_written_ticks(bar)
	even = !explicit || all(d -> isapprox(d, step; rtol = 1e-6), diff(at))
	explicit && (numbers[:tick0] = at[1])
	labels = even ? _fin_number_labels(numbers, explicit ? at[1] : lo, explicit ? at[end] : hi, step, font, faces) : nothing
	labels === nothing || return (pair = labels.pair, spacing = step / (hi - lo) * axis_px, width = labels.widest, font = font)
	explicit && (numbers[:tickvals] = at)
	width = _fin_tick_chars(numbers, lo, hi, axis_px, false, false) * maximum(m -> _text_family_advance(m, '0', false), faces) * font
	return (pair = width, spacing = step / (hi - lo) * axis_px, width = width, font = font)
end

# Px the tick labels of a horizontal bar reach below a level line when it is `len` (paper)
# long, has the ticks of that length and plotly.js turns its labels, as
# `_fin_x_turned_labels_px` measures it for an axis.
function _fin_hbar_turned_px(layout::Layout, item::_FinBar, len::Float64, Wp::Float64, Hp::Float64)
	bar = merge(item.bar, Dict{Symbol, Any}(:len => len, :lenmode => "fraction",
		:xpad => _cbar_title_beside(item.bar) ? _CBAR_DEFAULT_XPAD : 0))
	given = get(bar, :tickangle, nothing)
	(given === nothing || given == "auto" || _fin_isfinite_real(given)) || return 0.0
	change = _fin_bar_tick_change(layout, _FinBar(item.index, item.slot, item.coloraxis, bar, item.range, item.own, item.inset), Wp, Hp)
	change === nothing || merge!(bar, change)
	labels = _fin_hbar_labels(layout, bar, item.range, _fin_bar_axis_px(layout, bar, Wp, Hp))
	labels === nothing && return 0.0
	angle = if _fin_isfinite_real(given)
		Float64(given)
	else
		labels.pair + _FIN_AUTO_ANGLE_GAP >= labels.spacing || return 0.0
		_fin_auto_angle(_FIN_AUTO_ANGLES, labels.spacing, labels.font)
	end
	return max(0.0, labels.width * abs(sind(angle)) - 0.7 * labels.font * (1 - abs(cosd(angle))))
end

# `nticks` that keeps the automatic tick labels of `item`'s bar apart at the
# length it is drawn with (plot area `Wp` x `Hp` px), or `nothing` when
# plotly's own count does. plotly.js (axes.js prepTicks) asks a
# colorbar for clamp(length / m, 4, 9) + 1 ticks, m = 40 px for a vertical
# bar (axis id "y…") and 80 px for a horizontal one: at least 5 ticks, which
# a short bar cannot hold. With `nticks = n` the tick step is at least the
# colour range / n, so the labels are at least length / n px apart.
function _fin_bar_nticks(layout::Layout, item::_FinBar, Wp::Float64, Hp::Float64)
	bar = item.bar
	vertical = _fin_bar_vertical(bar)
	axis_px = _fin_bar_axis_px(layout, bar, Wp, Hp)
	axis_px > 0 || return nothing
	font = _fin_mapping_font_size(bar, :tickfont, _fin_font_size(layout))
	spacing = if vertical
		_FIN_BAR_TICK_SPACING_EM * font
	else
		lo, hi = item.range === nothing ? (NaN, NaN) : item.range
		# The labels of the automatic ticks, also while the bar holds the two
		# values `_fin_bar_two_ticks` wrote: measured on those (fewer
		# decimals), a pass found plotly's own count fitting and handed the bar
		# back, and the next pass thinned it again (a write on every finalize).
		labels = _fin_bar_two_ticks_written(bar) ? _fin_bar_without_written_ticks(bar) : bar
		max(_fin_tick_chars(labels, lo, hi, axis_px, false, false), 1) * 0.6 * font + font
	end
	default = clamp(axis_px / (vertical ? 40.0 : 80.0), 4.0, 9.0) + 1
	# Two ticks at least: a bar shows where its colour range starts and how it grows.
	# A count at or past plotly's own needs nothing (and a bar or font of
	# 1e308 px gives a ratio no Int holds: errors-inputs-r2-03).
	ratio = axis_px / spacing
	(isfinite(ratio) && ratio < default) || return nothing
	wanted = max(2, floor(Int, ratio))
	wanted < default || return nothing
	# plotly rounds the step up (`_fin_auto_tick_step`), so more ticks may
	# still be `spacing` apart (chama_a5: a 84 px bar over 0.17 holds the
	# 0.05 steps plotly's own count gives; 3 ticks would round to 0.1 and
	# label only two): the largest count whose labels keep apart and number
	# two at least (fewer get values of their own, `_fin_bar_two_ticks`),
	# none when plotly's own count does.
	lo, hi = item.range === nothing ? (NaN, NaN) : item.range
	fits(n) = _fin_auto_tick_step(lo, hi, n) / (hi - lo) * axis_px >= spacing && _fin_auto_tick_count(lo, hi, n) >= 2
	(isfinite(lo) && isfinite(hi) && hi > lo) || return wanted
	fits(floor(Int, default)) && return nothing
	for n in (floor(Int, default) - 1):-1:(wanted + 1)
		fits(n) && return n
	end
	return wanted
end

# The tick step plotly.js (axes.js autoTicks, linear axis) takes for
# a range [lo, hi] (finite, lo < hi) asked for `n` ticks: the rough step
# (hi - lo) / n rounded up to the next of 2, 5 or 10 x 10^k
# (`_fin_plotly_step`).
_fin_auto_tick_step(lo::Float64, hi::Float64, n::Int) = _fin_plotly_step((hi - lo) / n)

# How many labels plotly.js (axes.js autoTicks, linear axis) draws on
# a colour range [lo, hi] with `nticks = n`: the step is the rough step
# (hi - lo) / n rounded up (`_fin_auto_tick_step`), and only its multiples
# inside the range are labelled, so a short bar can show one (range 0.1-0.9,
# n = 2: only 0.5) or none.
function _fin_auto_tick_count(lo::Float64, hi::Float64, n::Int)
	# An empty or unknown range has nothing to count (and nothing to fix).
	(isfinite(lo) && isfinite(hi) && hi > lo && n >= 1) || return typemax(Int)
	step = _fin_auto_tick_step(lo, hi, n)
	return floor(Int, hi / step + 1e-9) - ceil(Int, lo / step - 1e-9) + 1
end

# V2: tick values for a bar of at most `n` labels (n >= 2) whose range
# [lo, hi] the automatic placement would label less than twice: the
# multiples of the largest 1, 2 or 5 x 10^k that has at least two inside the
# range; with more than `n`, the first and last for n = 2, else the first
# `n`. For n = 2 a smaller multiple is taken, down to a tenth, when only its values stand
# far enough `apart` for their labels. `nothing` when the range is empty or not finite.
function _fin_bar_two_ticks(lo::Float64, hi::Float64, n::Int, apart = values -> true)
	(isfinite(lo) && isfinite(hi) && hi > lo) || return nothing
	top = floor(Int, log10(hi - lo))
	found, smallest = nothing, 0.0
	for exponent in top:-1:(top - 13), mult in (5.0, 2.0, 1.0)
		step = mult * exp10(exponent)
		first = ceil(Int, lo / step - 1e-9)
		last = floor(Int, hi / step + 1e-9)
		last - first + 1 >= 2 || continue
		found === nothing || step >= smallest || break
		ks = last - first + 1 <= n ? (first:last) : n == 2 ? [first, last] : (first:(first + n - 1))
		values = [round(k * step; digits = max(0, -exponent)) for k in ks]
		(n > 2 || apart(values)) && return values
		found === nothing && ((found, smallest) = (values, 0.099 * step))
	end
	return found
end

# Fewer automatic ticks on the radial axis of a small polar disc and on the axes of a
# small ternary triangle, whose labels ran into each other. `layout.meta`
# `_FIN_DISC_TICKS_KEY` holds `[count written, count before]` per subplot, so a larger
# export gets its own count back; ticks set by the user are left alone.
const _FIN_DISC_TICKS_KEY = Symbol("plotlysupply:disc_ticks")

function _fin_thin_disc_ticks!(ctx::_FinContext, Wp::Float64, Hp::Float64)
	layout = ctx.p.layout
	root = _fin_font_size(layout)
	record = _fin_meta_get(layout, _FIN_DISC_TICKS_KEY)
	kept = Dict{Symbol, Any}()
	updates = Dict{Symbol, Any}()
	for (key, subplot) in layout.fields
		m = match(r"^(polar|ternary)\d*$", String(key))
		m === nothing && continue
		polar = m.captures[1] == "polar"
		names = polar ? (:radialaxis,) : (:aaxis, :baxis, :caxis)
		domain = _cmn_mapping_get(subplot, :domain)
		x, y = something(_domain_tuple(_cmn_mapping_get(domain, :x)), (0.0, 1.0)),
			something(_domain_tuple(_cmn_mapping_get(domain, :y)), (0.0, 1.0))
		w, h = (x[2] - x[1]) * Wp, (y[2] - y[1]) * Hp
		# the radius of the disc, a side of the triangle
		len = polar ? min(w, h) / 2 : min(w, h * 2 / sqrt(3))
		axes = [_cmn_mapping_get(subplot, name) for name in names]
		counts = unique(_cmn_mapping_get(axis, :nticks) for axis in axes)
		length(counts) == 1 || continue
		mine = _cmn_mapping_get(record, key)
		ours = mine isa AbstractVector && length(mine) == 2 && isequal(mine[1], counts[1])
		before = ours ? mine[2] : counts[1]
		# Automatic: plotly's count (10 on a disc this small, 6 on a triangle) or the
		# one `plot_scatterpolar` writes.
		(before === nothing || (polar && isequal(before, _SCAT_POLAR_RADIAL_NTICKS))) || continue
		free(axis) = all(k -> _cmn_mapping_get(axis, k) === nothing, (:tickvals, :dtick)) &&
			_cmn_mapping_get(axis, :tickmode) in (nothing, "auto") && _cmn_mapping_get(axis, :showticklabels) !== false
		(all(free, axes) && len > 0) || continue
		span = polar ? _fin_radial_range(ctx.p, key, axes[1]) :
			(0.0, something(_lt_real(_cmn_mapping_get(subplot, :sum)), 1.0))
		(span !== nothing && all(isfinite, span) && span[2] > span[1]) || continue
		most = before === nothing ? (polar ? 10 : 6) : Int(before)
		fits(n) = begin
			step = _fin_auto_tick_step(span[1], span[2], n)
			values = [round(k * step; sigdigits = 12) for k in ceil(span[1] / step - 1e-9):floor(span[2] / step + 1e-9)]
			all(axes) do axis
				labels = merge(_symbol_dict(axis), Dict{Symbol, Any}(:tickvals => values))
				chars = _fin_tick_chars(labels, span[1], span[2], len, false, false)
				step / (span[2] - span[1]) * len >= (chars + 1) * 0.6 * _fin_mapping_font_size(axis, :tickfont, root)
			end
		end
		choices = filter(n -> _fin_auto_tick_count(span[1], span[2], n) >= 2, most:-1:2)
		isempty(choices) && continue
		pick = findfirst(fits, choices)
		n = pick === nothing ? last(choices) : choices[pick]
		n == most ? (n = before) : (kept[key] = Any[n, before])
		for name in names
			isequal(_cmn_mapping_get(_cmn_mapping_get(subplot, name), :nticks), n) ||
				(updates[Symbol(key, :_, name, :_nticks)] = n)
		end
	end
	wrote = _fin_relayout!(ctx, updates)
	value = isempty(kept) ? nothing : kept
	isequal(record, value) || (wrote |= _fin_meta_set!(layout, _FIN_DISC_TICKS_KEY, value))
	return wrote
end

# Turn the radial axis of a small polar disc away from the "0°" label. plotly.js writes the
# radial labels beside the axis, on the side of 0°: on a disc of 40 px the outermost one
# touched "0°" although the axis stands at `_SCAT_POLAR_RLABEL_ANGLE`. The labels themselves
# then come to stand there, with the axis on the 45° spoke at most. `layout.meta`
# `_FIN_DISC_ANGLE_KEY` holds the angle written per subplot; an angle of the user's stays.
const _FIN_DISC_ANGLE_KEY = Symbol("plotlysupply:disc_angle")
# Distance (font sizes) between the axis and the middle of its labels (measured: 10.7 px
# at 12 px, 9.5 px at 10.7 px), and the distance from the 0° line they need.
const _FIN_RADIAL_LABEL_EM = 0.9
const _FIN_RADIAL_LABEL_CLEAR_EM = 1.2

function _fin_turn_radial_labels!(ctx::_FinContext, Wp::Float64, Hp::Float64)
	layout = ctx.p.layout
	record = _fin_meta_get(layout, _FIN_DISC_ANGLE_KEY)
	kept = Dict{Symbol, Any}()
	updates = Dict{Symbol, Any}()
	for (key, subplot) in layout.fields
		occursin(r"^polar\d*$", String(key)) || continue
		axis = _cmn_mapping_get(subplot, :radialaxis)
		angle = _cmn_mapping_get(axis, :angle)
		_fin_isfinite_real(angle) && (angle == _SCAT_POLAR_RLABEL_ANGLE || isequal(angle, _cmn_mapping_get(record, key))) || continue
		domain = _cmn_mapping_get(subplot, :domain)
		x, y = something(_domain_tuple(_cmn_mapping_get(domain, :x)), (0.0, 1.0)),
			something(_domain_tuple(_cmn_mapping_get(domain, :y)), (0.0, 1.0))
		radius = min((x[2] - x[1]) * Wp, (y[2] - y[1]) * Hp) / 2
		font = _fin_mapping_font_size(axis, :tickfont, _fin_font_size(layout))
		beside = _FIN_RADIAL_LABEL_EM * font +
			(_cmn_mapping_get(axis, :ticks) == "outside" ? something(_lt_real(_cmn_mapping_get(axis, :ticklen)), 5.0) : 0.0)
		radius > 0 && _cmn_mapping_get(axis, :showticklabels) !== false || continue
		turn = asind(min(beside / radius, 1.0))
		clear = radius * sind(_SCAT_POLAR_RLABEL_ANGLE - turn) >= _FIN_RADIAL_LABEL_CLEAR_EM * font
		want = clear ? _SCAT_POLAR_RLABEL_ANGLE : min(round(_SCAT_POLAR_RLABEL_ANGLE + turn; digits = 1), 45.0)
		clear || (kept[key] = want)
		angle == want || (updates[Symbol(key, :_radialaxis_angle)] = want)
	end
	wrote = _fin_relayout!(ctx, updates)
	value = isempty(kept) ? nothing : kept
	isequal(record, value) || (wrote |= _fin_meta_set!(layout, _FIN_DISC_ANGLE_KEY, value))
	return wrote
end

# The range of the radial axis of polar subplot `key`: its own, else that of the radii
# drawn on it from 0; `nothing` when it is not linear or not known.
function _fin_radial_range(p::Plot, key::Symbol, axis)
	_cmn_mapping_get(axis, :type) in (nothing, "-", "linear") || return nothing
	range = _cmn_mapping_get(axis, :range)
	range isa Union{AbstractVector, Tuple} && length(range) == 2 && all(_fin_isfinite_real, range) &&
		return minmax(Float64(range[1]), Float64(range[2]))
	lo = hi = 0.0
	for trace in p.data
		(trace isa GenericTrace && startswith(something(_fin_string(get(trace.fields, :type, nothing)), ""), "scatterpolar") ||
			trace isa GenericTrace && get(trace.fields, :type, nothing) == "barpolar") || continue
		something(_fin_string(get(trace.fields, :subplot, nothing)), "polar") == String(key) || continue
		radii = get(trace.fields, :r, nothing)
		radii isa AbstractVector || continue
		extent = _fin_values_extent(radii, false)
		extent isa Tuple && ((lo, hi) = (min(lo, Float64(extent[1])), max(hi, Float64(extent[2]))))
	end
	return hi > lo ? (lo, hi) : nothing
end

# What the bar of `item` needs written for the ticks of its length, `nothing` when it has them.
function _fin_bar_tick_change(layout::Layout, item::_FinBar, Wp::Float64, Hp::Float64)
	automatic, ours = _fin_bar_tick_state(item.bar)
	automatic || return nothing
	n = _fin_bar_nticks(layout, item, Wp, Hp)
	# A bar always shows two labels at least (V2): when the thinned
	# automatic ticks would leave fewer, the two values are written.
	values = nothing
	if n !== nothing && item.range !== nothing && _fin_auto_tick_count(item.range[1], item.range[2], n) < 2
		px = _fin_bar_axis_px(layout, item.bar, Wp, Hp)
		values = _fin_bar_two_ticks(item.range[1], item.range[2], n, at -> begin
			labels = _fin_bar_vertical(item.bar) ? nothing : _fin_hbar_labels(layout, item.bar, item.range, px; values = at)
			labels === nothing || _fin_level(labels.pair, labels.spacing)
		end)
	end
	values === nothing || return Dict{Symbol, Any}(:tickmode => "array", :tickvals => values, :nticks => n)
	n === nothing && !ours && return nothing
	change = Dict{Symbol, Any}(:tickmode => n === nothing ? nothing : "auto", :nticks => n)
	_fin_bar_two_ticks_written(item.bar) && (change[:tickvals] = nothing)
	return change
end

# Thin the automatic ticks of every short colorbar (`_fin_bar_nticks`) and
# drop the `nticks` written earlier for a bar that is long enough again.
# Bars with ticks of their own (values, a step or a user `nticks`) are left
# alone.
function _fin_thin_bar_ticks!(ctx::_FinContext, Wp::Float64, Hp::Float64)
	by_area, order, _ = _fin_collect_bars(ctx.p, ctx.insets)
	updates = Dict{Symbol, Any}()
	wrote = false
	for key in order, item in by_area[key]
		change = _fin_bar_tick_change(ctx.p.layout, item, Wp, Hp)
		change === nothing && continue
		if !_fin_item_writable(ctx, item)
			_room_same_place(item.bar, change) || _fin_live_skip!(ctx)
			continue
		end
		wrote |= _fin_place_bar!(ctx, updates, item, change)
	end
	wrote |= _fin_relayout!(ctx, updates)
	return wrote
end

# Z47: whole-figure annotations (`annotate!(...; coords = :figure)`) are
# shifted by the margins (`_figure_annotations_place!`): re-place them for
# the margins this pass leaves, at the size the figure is finalized for.
# The margins (px) plotly draws a figure with after a pass of `plan` wrote:
# the plan's (the layout's grown by what its decorations push, which plotly's
# automargin adds) and never less than a margin written in the pass. The
# room engine places the figure annotations for the same margins
# (`_lt_place_figure_annotations!`); estimated without the pushes, the two
# placements disagreed by half a colorbar's push on every pass (sm-04).
function _fin_drawn_margins(plan)
	margin = get(plan.layout.fields, :margin, nothing)
	at(letter) = (have = _cmn_mapping_get(margin, letter);
		_fin_isfinite_real(have) ? max(Float64(getfield(plan.margins, letter)), Float64(have)) :
			Float64(getfield(plan.margins, letter)))
	return (l = at(:l), r = at(:r), t = at(:t), b = at(:b))
end

function _fin_place_figure_annotations!(ctx::_FinContext, accs, W::Float64, H::Float64; margins = nothing)
	layout = ctx.p.layout
	existing = get(layout.fields, :annotations, nothing)
	existing isa AbstractVector || return false
	any(item -> _figure_annotation_spec(item) !== nothing, existing) || return false
	annotations = collect(Any, existing)
	legends = Dict{Symbol, Float64}()
	new_b = _figure_annotations_place!(ctx.p, annotations; size = (W, H), accs = accs, legends = legends,
		margins = margins)
	updates = Dict{Symbol, Any}()
	for (key, y) in legends
		# The room engine writes a legend `y` to 6 digits, this placement to
		# 5: within 1e-5 (a hundredth of a px) the two agree (tm-caption).
		current = _cmn_mapping_get(get(layout.fields, key, nothing), :y)
		(_fin_isfinite_real(current) && abs(Float64(current) - y) <= 1e-5) || (updates[Symbol(key, "_y")] = y)
	end
	_fin_same_annotations(existing, annotations) || (updates[:annotations] = annotations)
	new_b === nothing || !_fin_layout_value_changed(_cmn_mapping_get(get(layout.fields, :margin, nothing), :b), new_b) ||
		(updates[:margin_b] = new_b)
	return _fin_relayout!(ctx, updates)
end

# Whether two annotation lists draw the same (tm-caption, docs-07): equal
# entries, a shift of 0 the same as none (the room providers drop a zero
# `xshift` that `_figure_annotations_place!` writes), shifts within half a px
# (the room providers place a figure annotation for the margins they queue,
# `_figure_annotations_place!` for the margins written: 0.08 px apart) and
# other numbers within 1e-6 (rounding of the same placement).
# Paper positions closer than this draw alike: 0.02 px on a 1000 px figure
# (`_FIN_SNAP_PX`; the room engine and the annotation placement round a
# position the fit approaches geometrically differently in the 6th digit).
const _FIN_SNAP_PAPER = 2e-5
# Pixel shifts closer than this draw alike.
const _FIN_SNAP_SHIFT_PX = 0.5

# Whether coordinate `key` (:x or :y) of both annotations is paper-referenced.
_fin_paper_ref(x::AbstractDict, y::AbstractDict, key::Symbol) =
	(ref = key === :x ? :xref : :yref; get(x, ref, nothing) == "paper" && get(y, ref, nothing) == "paper")

function _fin_same_annotations(a, b)
	(a isa AbstractVector && b isa AbstractVector && length(a) == length(b)) || return false
	for i in eachindex(a, b)
		x, y = _symbol_dict(a[i]), _symbol_dict(b[i])
		for key in union(keys(x), keys(y))
			u = get(x, key, nothing)
			v = get(y, key, nothing)
			if key in (:xshift, :yshift)
				u === nothing && (u = 0)
				v === nothing && (v = 0)
			end
			if u isa Real && v isa Real && !(u isa Bool) && !(v isa Bool)
				atol = key in (:xshift, :yshift) ? _FIN_SNAP_SHIFT_PX :
					key in (:x, :y) && _fin_paper_ref(x, y, key) ? _FIN_SNAP_PAPER : 1e-6
				isapprox(Float64(u), Float64(v); atol = atol) || return false
			else
				isequal(u, v) || return false
			end
		end
	end
	return true
end

# The labels taken for level while `_fin_plan_and_fit` tries that layout: x axis keys and
# the keys of bars (`_room_bar_key`), in `accs.memo`.
const _FIN_LEVEL_KEY = :level
_fin_held_level(accs, key) = accs isa _FinAxes && haskey(accs.memo, _FIN_LEVEL_KEY) && key in accs.memo[_FIN_LEVEL_KEY]

# The x axes of the fitted cells of `plan`, and the bars below them, whose labels plotly.js turns of
# itself.
function _fin_turned_labels(plan, fits)
	layout, accs = plan.layout, plan.accs
	turned = Set{Any}()
	for ((xkey, _), fit) in fits
		_fin_isfinite_real(_cmn_mapping_get(get(layout.fields, xkey, nothing), :tickangle)) ||
			_fin_x_label_angle(layout, xkey, accs, _room_span(fit.box) * plan.Wp)[1] == 0 || push!(turned, xkey)
		for (key, entry) in plan.bar_items
			(entry.side === :bottom && hasproperty(entry, :flat) && !entry.item.inset) || continue
			(_room_region_area(_cbar_trace_region(plan.p, plan.p.data[entry.item.index]).key) === xkey &&
				!_fin_isfinite_real(get(entry.item.bar, :tickangle, nothing))) || continue
			len = _room_bar_len(entry.item.bar, _room_span(plan.areas[xkey].current[1]), _room_span(fit.box);
				floor = _room_min_hbar_len(plan.font, entry.item.bar, plan.Wp), wrote = _room_cbar_wrote(plan, key))
			_fin_hbar_turned_px(layout, entry.item, len, plan.Wp, plan.Hp) == 0 || push!(turned, key)
		end
	end
	return turned
end

# The room plan and the equal-aspect fits of a figure W x H px.
#
# Turned labels below an equal-aspect cell take height, the cell gets smaller, and on the
# smaller cell the labels stay turned, where the same figure also has a layout of larger
# cells with level labels. The solve ends at the one nearest to the drawn domains, so
# the level one is tried, too, and taken when the labels are level at its size.
function _fin_plan_and_fit(ctx::_FinContext, accs, bars, W::Float64, H::Float64)
	plan, fits = _fin_solve_plan(ctx, accs, bars, W, H)
	(isempty(fits) || !(accs isa _FinAxes) || haskey(accs.memo, _FIN_LEVEL_KEY)) && return plan, fits
	level = _fin_turned_labels(plan, fits)
	while !isempty(level)
		accs.memo[_FIN_LEVEL_KEY] = level
		tried, its = try
			_fin_solve_plan(ctx, accs, bars, W, H)
		finally
			delete!(accs.memo, _FIN_LEVEL_KEY)
		end
		still = intersect(level, _fin_turned_labels(tried, its))
		isempty(still) && all(cell -> haskey(its, cell), keys(fits)) && return tried, its
		isempty(still) && break
		level = setdiff(level, still)
	end
	return plan, fits
end

# One solve of `_fin_plan_and_fit`. Equal-aspect
# cells are fitted inside the room their other decorations leave; a cell the
# fit cannot handle (unknown ranges, a domain outside its cell, overlaying
# axes) is laid out like any other plot area.
function _fin_solve_plan(ctx::_FinContext, accs, bars, W::Float64, H::Float64)
	layout = ctx.p.layout
	aspect = Dict{Symbol, Symbol}()
	for (xkey, ykey, _) in _fin_aspect_cells(layout, accs)
		# Base pairs only, as `_fin_fit_cells` fits them: a secondary y axis
		# anchored to the same x (`plot_matrix!(...; secondary_y = true)`)
		# took the base pair's entry, the plan then did not leave the base
		# cell's bar to the fit, and the fit and the room solve each placed
		# it, on every pass (errors-inputs-02).
		(_fin_is_base_axis(layout, xkey) && _fin_is_base_axis(layout, ykey)) || continue
		aspect[xkey] = ykey
	end
	plan = _room_build(ctx, accs, bars, W, H, aspect)
	fits = Dict{Tuple{Symbol, Symbol}, Any}()
	isempty(aspect) && return plan, fits
	fit(plan) = _fin_fit_converged(plan, push -> _fin_fit_cells(ctx, layout, accs, bars[1], W, H;
		slots = get(() -> Dict{Symbol, _RoomBox}(), plan.memo, :aspect_slots), push = push))
	fits = fit(plan)
	unfitted = [xkey for (xkey, ykey) in aspect if !haskey(fits, (xkey, ykey))]
	if !isempty(unfitted)
		for xkey in unfitted
			delete!(aspect, xkey)
		end
		plan = _room_build(ctx, accs, bars, W, H, aspect)
		# The fits of the other cells, in the slots of this plan.
		isempty(aspect) || (fits = fit(plan))
	end
	plan, fits = _fin_plan_settle(ctx, accs, bars, W, H, aspect, plan, fits, fit, nothing)
	# L11: the rows and columns whose equal-aspect cells all leave blank
	# space are drawn closer together, the grid centred in what they free.
	if !isempty(fits) && layout.subplots.rows * layout.subplots.cols > 1 && _fin_compress_grid(layout)
		slack = (x = _fin_band_slack(plan, fits, 1), y = _fin_band_slack(plan, fits, 2))
		if any(s -> s !== nothing && any(>(0.5), s), slack)
			cplan = _room_build(ctx, accs, bars, W, H, aspect; compress = slack, fits = fits,
				domains = _fin_plan_domains(plan, fits))
			cfits = fit(cplan)
			cplan, cfits = _fin_plan_settle(ctx, accs, bars, W, H, aspect, cplan, cfits, fit, slack)
			# The compressed bands hold every cell, or the grid is not
			# compressed (nor the figure, `_fin_free_size`): a cell the
			# compressed plan gives up is neither fitted nor a managed area,
			# so nothing would write it (an :ieee 1 x 2 grid of labelled
			# fields kept one cell fitted and one at its grid cell, and the
			# bar of that one past the paper edge). The fit's margins read
			# the domains drawn now, and those of a cell drawn at its whole
			# grid cell push a margin the compressed rows have no room for.
			if all(cell -> haskey(cfits, cell), keys(fits))
				# A block of equal-aspect cells whose row gaps closed
				# (`_room_collapse`): the compressed plan's own margins and
				# closed gaps can leave its cells blank again (device_geometry,
				# :ieee 2 x 1 at a fixed size: 12 and 16 px per row after one
				# pass); that blank is removed too, a few passes at most.
				if _room_collapse(cplan)
					for _ in 1:_FIN_COLLAPSE_PASSES
						# Rows only, as the gaps close (`_room_solve!`).
						more = _fin_band_slack(cplan, cfits, 2)
						(more !== nothing && slack.y !== nothing && length(more) == length(slack.y) &&
						 any(>(0.5), more)) || break
						grown = (x = slack.x, y = slack.y .+ more)
						nplan = _room_build(ctx, accs, bars, W, H, aspect; compress = grown, fits = cfits,
							domains = _fin_plan_domains(cplan, cfits))
						nfits = fit(nplan)
						nplan, nfits = _fin_plan_settle(ctx, accs, bars, W, H, aspect, nplan, nfits, fit, grown)
						all(cell -> haskey(nfits, cell), keys(fits)) || break
						cplan, cfits, slack = nplan, nfits, grown
					end
				end
				plan, fits = cplan, cfits
				plan.memo[:band_slack] = slack
			end
		end
	end
	return plan, fits
end

# B1/B2: the plan converts the room it solves from px to paper with the
# plot region of its margins, and those depend on where the plot areas end
# up (plotly's automargin pushes by how far an axis is from the paper edge).
# A plan whose margins are estimated from the drawn domains while it moves
# them makes the domains follow a fraction of the way per finalize round
# (optical_pixelmap: an equal-aspect row over a plain one drifted for more
# than `_FIN_FIT_ROUNDS` rounds). The plan is built again with the margins of
# the domains it solved (and the fit fitted) until those domains move by at
# most `_FIN_FIT_SETTLE_PX` (at most `_FIN_PLAN_PASSES` builds; a settled
# figure, whose drawn domains are the solved ones, needs none).
const _FIN_PLAN_PASSES = 8

# Passes that remove the blank a compressed block of equal-aspect cells
# still leaves (`_fin_plan_and_fit`).
const _FIN_COLLAPSE_PASSES = 3

function _fin_plan_settle(ctx::_FinContext, accs, bars, W::Float64, H::Float64, aspect, plan, fits, fit, compress)
	layout = ctx.p.layout
	used = nothing
	for _ in 1:_FIN_PLAN_PASSES
		domains = _fin_plan_domains(plan, fits)
		moved = any(domains) do (key, d)
			u = used === nothing ? _fin_domain(layout, key) : get(used, key, nothing)
			u === nothing && return true
			px = String(key)[1] == 'x' ? plan.Wp : plan.Hp
			return abs(u[1] - d[1]) * px > _FIN_FIT_SETTLE_PX || abs(u[2] - d[2]) * px > _FIN_FIT_SETTLE_PX
		end
		moved || break
		plan = _room_build(ctx, accs, bars, W, H, aspect; compress = compress, fits = fits, domains = domains)
		fits = isempty(aspect) ? fits : fit(plan)
		used = domains
	end
	return plan, fits
end

# The x and y axis domains `plan` solved (fitted ones from `fits`) for
# `_fin_margins`.
function _fin_plan_domains(plan, fits)
	# The margins are estimated for the domains drawn: those of the cells
	# that share a fitted field's x or y axis are the field's.
	_fin_share_fitted!(plan, fits)
	out = Dict{Symbol, NTuple{2, Float64}}()
	for key in plan.area_order
		a = plan.areas[key]
		a.kind === :xy || continue
		out[a.key] = a.final[1]
		out[a.ykey] = a.final[2]
	end
	for ((xkey, ykey), fit) in fits
		out[xkey] = fit.xdomain
		out[ykey] = fit.ydomain
	end
	return out
end

# The fitted areas of `plan` take their fitted boxes as `final` (what
# `_fin_fit!` gives them).
function _fin_fits_to_areas!(plan, fits)
	for ((xkey, _), fit) in fits
		area = get(plan.areas, xkey, nothing)
		area === nothing || (area.final = (fit.box, fit.ydomain))
	end
	return plan
end

# B1/B2: what the paper edges need beyond the plot region
# (`_room_edge_needs`) depends on where the fitted plot boxes sit (a panel
# label above a box at the top edge needs the margin the box leaves free),
# and the fit depends on that need (it shrinks the plot region). Solved
# here, per plan, until the need moves by at most `_FIN_FIT_SETTLE_PX`
# (device_geometry, optical_pixelmap: the domains followed the margin a
# third to two thirds of the way per finalize round, more rounds than
# `_FIN_FIT_ROUNDS`). The fitted areas keep their fitted boxes as `final`
# (what `_fin_fit!` gives them). `fit_with(push)` fits every cell.
const _FIN_PUSH_PASSES = 32

function _fin_fit_converged(plan, fit_with)
	push = _room_edge_needs(plan)
	fits = fit_with(push)
	_fin_fits_to_areas!(plan, fits)
	last = nothing
	for _ in 1:_FIN_PUSH_PASSES
		need = _room_edge_needs(plan)
		step = Dict(side => Float64(need[side] - push[side]) for side in _ROOM_SIDES)
		all(side -> abs(step[side]) <= _FIN_FIT_SETTLE_PX, _ROOM_SIDES) && break
		next = Dict(side => Float64(need[side]) for side in _ROOM_SIDES)
		# The need grows with the push by a nearly constant share, up to 0.97 px
		# per px for a bar beside a narrow page: plain passes then stop at the
		# cap still px away (10 s for one `shared_colorbar!`). The share of the
		# last two passes gives the push that equals its need at once (secant
		# rule), and the next pass checks it.
		if last !== nothing
			for side in _ROOM_SIDES
				moved = push[side] - last.push[side]
				moved == 0 && continue
				share = 1 + (step[side] - last.step[side]) / moved
				0 < share < 0.99 && (next[side] = max(0.0, push[side] + step[side] / (1 - share)))
			end
		end
		last = (push = push, step = step)
		push = next
		fits = fit_with(push)
		_fin_fits_to_areas!(plan, fits)
	end
	return fits
end

# Coloraxis id => indices of the traces this mutation bound to it that
# existed before it (same index in `ctx.before`) with another or no colour
# axis. Empty without the pre-mutation traces.
function _fin_rebound_coloraxes(ctx::_FinContext)
	out = Dict{String, Set{Int}}()
	ctx.before === nothing && return out
	data = ctx.p.data
	for (index, old) in enumerate(ctx.before)
		index <= length(data) || break
		new = data[index]
		(old isa GenericTrace && new isa GenericTrace) || continue
		id = _fin_string(get(new.fields, :coloraxis, nothing))
		id === nothing && continue
		_fin_string(get(old.fields, :coloraxis, nothing)) == id && continue
		push!(get!(Set{Int}, out, id), index)
	end
	return out
end

# Width (px) of what a y axis draws beside its plot area (tick labels, ticks
# and title; the automargin push of `_fin_margins`), 0 when hidden.
function _fin_y_labels_px(layout::Layout, accs, ykey::Symbol, dy, Hp::Float64)
	axis = get(layout.fields, ykey, nothing)
	_cmn_mapping_get(axis, :visible) === false && return 0.0
	return _fin_y_tick_width_px(layout, ykey, accs, (dy[2] - dy[1]) * Hp) + _fin_tick_len(axis) + 2 +
		_fin_title_push(axis, _fin_font_size(layout))
end

# Height (px) of what an x axis draws beside its plot area: its tick labels,
# ticks and title; 0 when hidden. The labels take their level lines
# (`_fin_x_level_labels_px`), or as much as they reach turned
# (`_fin_x_turned_labels_px`), which is known given the axis extents `accs`
# and the axis length `len` (px): counted as one line, the room below an
# axis whose labels `xticks!(...; angle)` or plotly turned put colorbars,
# captions and the next grid row over the labels and the axis title. A tall
# math label (a fraction) adds what it reaches beyond a line.
function _fin_x_labels_px(layout::Layout, xkey::Symbol; accs = nothing, len = nothing)
	axis = get(layout.fields, xkey, nothing)
	_cmn_mapping_get(axis, :visible) === false && return 0.0
	return _fin_x_tick_labels_px(layout, xkey; accs, len) + _fin_title_push(axis, _fin_font_size(layout))
end

# `_fin_x_labels_px` without the axis title.
function _fin_x_tick_labels_px(layout::Layout, xkey::Symbol; accs = nothing, len = nothing)
	axis = get(layout.fields, xkey, nothing)
	_cmn_mapping_get(axis, :visible) === false && return 0.0
	tickfont = _fin_mapping_font_size(axis, :tickfont, _fin_font_size(layout))
	labels = 0.0
	if _cmn_mapping_get(axis, :showticklabels) !== false
		turned = accs === nothing || len === nothing ? nothing : _fin_x_turned_labels_px(layout, xkey, accs, Float64(len))
		lines = accs === nothing || len === nothing ? 1 : _fin_tick_lines(layout, xkey, accs, Float64(len), false)
		labels = something(turned, _fin_x_level_labels_px(layout, xkey, tickfont, lines))
		texts = _cmn_mapping_get(axis, :ticktext)
		if texts isa AbstractVector || texts isa Tuple
			labels += maximum(t -> t isa AbstractString ? sum(_text_math_overhang(t, tickfont)) : 0.0, texts; init = 0.0)
		end
	end
	return labels + _fin_tick_len(axis)
end

# Px of `lines` level lines of tick labels below the ticks of x axis `key`: the
# first is taller for the power labels of a log axis.
_fin_x_level_labels_px(layout::Layout, key::Symbol, font::Float64, lines::Int) =
	((_fin_axis_type(layout, key) == "log" ? 1.8 : 1.4) + _FIN_LINE_EM * (lines - 1)) * font + 1

# plotly.js (axes.js drawLabels) turns the tick labels of an x axis
# whose `tickangle` is "auto" (the default; not a log axis) when two
# neighbouring labels overlap, each taken as wide as its text plus
# `_FIN_AUTO_ANGLE_GAP` px and centred on its tick (`Lib.bBoxIntersect`): to
# the first of `autotickangles` (default `_FIN_AUTO_ANGLES`) whose |cos| is
# at most s / hypot(s, `_FIN_AUTO_ANGLE_LINE_EM` f n), s the tick spacing, f
# the largest tick font size and n the most lines of a label (else to the
# one of least |cos|): to 30 deg when s >= √3 · 1.25 f n, below to 90 deg.
# A log axis is left level.
const _FIN_AUTO_ANGLES = (0.0, 30.0, 90.0)
const _FIN_AUTO_ANGLE_GAP = 2.0
const _FIN_AUTO_ANGLE_LINE_EM = 1.25

# Whether plotly.js leaves neighbouring numbers `pair` px wide (their mean width) level
# `spacing` px apart, on every system: Windows draws text with whole pixels per character,
# up to 5 % wider at the usual sizes than the font says (Verdana and Arial at 12 px).
_fin_level(pair::Real, spacing::Real) = 1.05 * pair + _FIN_AUTO_ANGLE_GAP < spacing

# The one of `angles` it takes for ticks `spacing` px apart and labels `height` (f n) high.
function _fin_auto_angle(angles, spacing::Float64, height::Float64)
	limit = spacing / hypot(spacing, _FIN_AUTO_ANGLE_LINE_EM * height)
	i = findfirst(a -> abs(cosd(a)) <= limit, angles)
	return i === nothing ? argmin(a -> abs(cosd(a)), angles) : angles[i]
end

# The labels plotly.js writes on a linear axis showing [`lo`, `hi`] with ticks `step`
# apart, measured in `faces`: `widest`, the widest adjoining pair (`pair`, mean width),
# and `first` and `last` (px each) with their distance from the ends of the axis as a
# share of its length (`low`, `high`); `power` when they carry an exponent. `nothing`
# for labels of another format and without ticks.
# PlotlySupply's power format takes the exponent threshold
# from the largest visible tick and normalises each mantissa separately.
# A count of 0.6 em per character overstates a Times label but misses a
# turn in Verdana. Use tabular digit widths, the face's operators and
# decimal point, and plotly's 70 % superscript, without formatting strings.
function _fin_number_labels(axis, lo, hi, step, font, faces)
	(isfinite(step) && step > 0) || return nothing
	_fin_string(_cmn_mapping_get(axis, :exponentformat)) in (nothing, "power") || return nothing
	_fin_string(_cmn_mapping_get(axis, :showexponent)) in (nothing, "all") || return nothing
	any(k -> _cmn_mapping_get(axis, k) !== nothing, (:tickvals, :tickformat, :tickprefix, :ticksuffix)) &&
		return nothing
	origin = _cmn_mapping_get(axis, :tick0)
	t0::Float64 = _fin_isfinite_real(origin) ? Float64(origin) : 0.0
	i0 = ceil((lo - t0) / step - 1e-9)
	i1 = floor((hi - t0) / step + 1e-9)
	0 <= i1 - i0 < 60 || return nothing
	top = max(abs(t0 + i0 * step), abs(t0 + i1 * step))
	isfinite(top) || return nothing
	minexp = _cmn_mapping_get(axis, :minexponent)
	limit::Float64 = _fin_isfinite_real(minexp) ? Float64(minexp) : 3.0
	power = top > 0 && abs(floor(Int, log10(top) + 0.01)) > limit
	widest = pair = first = last = 0.0
	for face in faces
		digit = _text_family_advance(face, '0', false)
		point = _text_family_advance(face, '.', false)
		product = _text_family_advance(face, '×', false)
		sign = _text_family_advance(face, '+', false) # U+2212 has the operator width
		previous = 0.0
		for i in 0:Int(i1 - i0)
			v = t0 + (i0 + i) * step
			w = digit
			if abs(v) > 1e-6 * step
				if power
					e = floor(Int, log10(abs(v)) + 1e-9)
					e < -308 && return nothing
					d = _fin_value_decimals(abs(v) / exp10(e))
					w = (3 + d) * digit + (d > 0 ? point : 0.0) + product +
						0.7 * (ndigits(abs(e)) * digit + (e < 0 ? sign : 0.0))
				else
					d = _fin_value_decimals(abs(v))
					whole = ndigits(floor(Int, abs(v) * (1 + 1e-9)))
					w = (whole + d) * digit + (d > 0 ? point : 0.0) +
						(whole > 4 || d > 0 ? div(whole - 1, 3) : 0) * point
				end
				v < 0 && (w += sign)
			end
			i == 0 && (first = max(first, w))
			i == i1 - i0 && (last = max(last, w))
			i > 0 && (pair = max(pair, (w + previous) / 2))
			widest = max(widest, w)
			previous = w
		end
	end
	return (widest = widest * font, pair = pair * font, first = first * font, last = last * font,
		low = (t0 + i0 * step - lo) / (hi - lo), high = (hi - t0 - i1 * step) / (hi - lo), power = power)
end

# The tick step of linear axis `axis` showing [`lo`, `hi`] over `len` px: its own, else plotly.js's.
function _fin_tick_step(axis, lo::Float64, hi::Float64, len::Float64, vertical::Bool)
	dtick, nticks = _cmn_mapping_get(axis, :dtick), _cmn_mapping_get(axis, :nticks)
	return _fin_isfinite_real(dtick) && dtick > 0 ? Float64(dtick) :
		_fin_isfinite_real(nticks) && nticks > 0 ? _fin_plotly_step((hi - lo) / nticks) :
		_fin_nice_step(hi - lo, max(len, 1.0), vertical)
end

# Fewer automatic numbers on a short x axis. plotly.js divides it into five steps at least and
# turns labels that do not fit side by side ("0, 200, ... 1000" below a panel of 100 px), where
# fewer would stand level. The axis gets the most numbers that are level, two at least; without
# such a count it is left to plotly.js. `layout.meta` `_FIN_AXIS_TICKS_KEY` holds the `nticks`
# written per axis, so that ticks or an angle the user sets stay.
const _FIN_AXIS_TICKS_KEY = Symbol("plotlysupply:axis_ticks")

function _fin_automatic_ticks(layout::Layout, key::Symbol)
	axis = get(layout.fields, key, nothing)
	nticks = _cmn_mapping_get(axis, :nticks)
	return (nticks === nothing || nticks == 0 || isequal(nticks, _cmn_mapping_get(_fin_meta_get(layout, _FIN_AXIS_TICKS_KEY), key))) &&
		_cmn_mapping_get(axis, :tickmode) in (nothing, "auto") && _cmn_mapping_get(axis, :tickangle) in (nothing, "auto") &&
		all(field -> _cmn_mapping_get(axis, field) === nothing, (:tickvals, :dtick, :ticklabelstep))
end

# `(step, nticks)` of the numbers on linear x axis `key` showing [`lo`, `hi`] over `len` px;
# `nticks` is `nothing` where the step is plotly.js's own or the user's.
function _fin_x_ticks(layout::Layout, key::Symbol, accs, lo::Float64, hi::Float64, len::Float64, font::Float64)
	_fin_automatic_ticks(layout, key) ||
		return (_fin_tick_step(get(layout.fields, key, nothing), lo, hi, len, false), nothing)
	function level(step)
		labels = _fin_axis_numbers(layout, key, accs, lo, hi, step, font)
		return labels === nothing || _fin_level(labels.pair, step / (hi - lo) * len)
	end
	own = _fin_nice_step(hi - lo, max(len, 1.0), false)
	level(own) && return (own, nothing)
	for n in 4:-1:2
		step = _fin_plotly_step((hi - lo) / n)
		step > own || continue
		_fin_auto_tick_count(lo, hi, n) >= 2 || break
		level(step) && return (step, n)
	end
	return (own, nothing)
end

function _fin_thin_axis_ticks!(ctx::_FinContext, accs, Wp::Float64, Hp::Float64)
	layout = ctx.p.layout
	record = _fin_meta_get(layout, _FIN_AXIS_TICKS_KEY)
	updates, kept = Dict{Symbol, Any}(), Dict{Symbol, Any}()
	automatic = Dict{Symbol, Symbol}()      # axis => root of its `matches` group
	fewest = Dict{Symbol, Int}()            # root => the fewest numbers one of the group has room for
	for (key, axis) in layout.fields
		(key isa Symbol && _fin_is_axis_key(key) && startswith(String(key), "x")) || continue
		if _fin_axis_type(layout, key) == "log" || !_fin_automatic_ticks(layout, key)
			nticks = _cmn_mapping_get(axis, :nticks)
			nticks !== nothing && isequal(nticks, _cmn_mapping_get(record, key)) && (updates[Symbol(key, :_nticks)] = nothing)
			continue
		end
		root = automatic[key] = something(_fin_match_root_of_run(layout, key, accs), key)
		(_cmn_mapping_get(axis, :visible) === false || _cmn_mapping_get(axis, :showticklabels) === false) && continue
		_fin_tick_data(layout, key, accs).kind === :number || continue
		shown = _fin_shown_range(layout, key, accs)
		(shown !== nothing && all(isfinite, shown) && shown[2] > shown[1] && isfinite(shown[2] - shown[1])) || continue
		len = _fin_drawn_x_len(y -> _room_span(_fin_domain(layout, y)) * Hp, layout, key, accs, _room_span(_fin_domain(layout, key)) * Wp)
		n = _fin_x_ticks(layout, key, accs, shown..., len, _fin_mapping_font_size(axis, :tickfont, _fin_font_size(layout)))[2]
		n === nothing || (fewest[root] = min(n, get(fewest, root, n)))
	end
	for (key, root) in automatic
		n = get(fewest, root, nothing)
		n === nothing || (kept[key] = n)
		isequal(_cmn_mapping_get(layout.fields[key], :nticks), n) || (updates[Symbol(key, :_nticks)] = n)
	end
	wrote = _fin_relayout!(ctx, updates)
	value = isempty(kept) ? nothing : kept
	isequal(record, value) || (wrote |= _fin_meta_set!(layout, _FIN_AXIS_TICKS_KEY, value))
	return wrote
end

# The outermost labels of log axis `axis` showing [`lo`, `hi`] (log10) over `len` px, as
# `_fin_number_labels` gives them: decades, or with the digits plotly.js writes between them
# on a short axis; `nothing` without a label.
function _fin_log_end_labels(axis, lo::Float64, hi::Float64, len::Float64, font::Float64, faces, isx::Bool)
	dtick = _cmn_mapping_get(axis, :dtick)
	step = dtick in ("D1", "D2") ? Symbol(dtick) : dtick === nothing ? _axes_plotly_log_dtick(hi - lo, len, isx ? 'x' : 'y') : 1
	if step === :linear
		# plotly.js axes.js autoTicks: about as many steps of equal size as decades would give
		a, b = exp10(lo), exp10(hi)
		(isfinite(a) && isfinite(b) && b > a) || return nothing
		count = 1.5 * (clamp(len / (isx ? 80.0 : 40.0), 4.0, 9.0) + 1.0)
		labels = _fin_number_labels(axis, a, b, _fin_plotly_step((b - a) / count), font, faces)
		labels === nothing && return nothing
		at(share) = (log10(a + share * (b - a)) - lo) / (hi - lo)
		return (first = labels.first, last = labels.last, low = at(labels.low), high = 1 - at(1 - labels.high), power = labels.power)
	end
	digits = step === :D1 ? (1:9) : step === :D2 ? (1, 2, 5) : (1,)
	shown = [(n + log10(m), n, m) for n in floor(Int, lo):ceil(Int, hi) for m in digits if lo - 1e-9 <= n + log10(m) <= hi + 1e-9]
	isempty(shown) && return nothing
	digit = font * maximum(m -> _text_family_advance(m, '0', false), faces)
	# a decade is "10<sup>n</sup>", drawn in 1.25 font sizes where no digits are labelled
	width((_, n, m)) = m > 1 ? digit : (step isa Symbol ? 1.0 : 1.25) * digit * (2 + 0.7 * (ndigits(abs(n)) + (n < 0)))
	return (first = width(first(shown)), last = width(last(shown)), low = (first(shown)[1] - lo) / (hi - lo),
		high = (hi - last(shown)[1]) / (hi - lo), power = any(t -> t[3] == 1, shown))
end

# Px the tick labels of axis `key`, `len` px long, reach beyond its ends `(low, high)`
# (left and right, or bottom and top): plotly.js pushes the margins at the page edges for
# them. 0 where the labels are not known (dates).
function _fin_end_labels_px(layout::Layout, key::Symbol, accs, len::Float64)
	axis = get(layout.fields, key, nothing)
	(_cmn_mapping_get(axis, :showticklabels) === false || len <= 0) && return (0.0, 0.0)
	occursin("inside", something(_fin_string(_cmn_mapping_get(axis, :ticklabelposition)), "")) && return (0.0, 0.0)
	isx = String(key)[1] == 'x'
	font = _fin_mapping_font_size(axis, :tickfont, _fin_font_size(layout))
	family = _fin_tick_family(layout, axis)
	data = _fin_tick_data(layout, key, accs)
	texts, values = _cmn_mapping_get(axis, :ticktext), _cmn_mapping_get(axis, :tickvals)
	# (share of the axis from its low end, width px) of the outermost labels
	ends, power = Tuple{Float64, Float64}[], false
	if data.kind === :category
		n = length(data.names)
		n > 0 && append!(ends, ((0.5 / n, _text_extent(data.names[1], font; family)[1]),
			(1 - 0.5 / n, _text_extent(data.names[n], font; family)[1])))
	elseif data.kind === :number
		shown = _fin_shown_range(layout, key, accs)
		(shown !== nothing && all(isfinite, shown) && shown[1] < shown[2]) || return (0.0, 0.0)
		lo, hi = shown
		islog = _fin_axis_type(layout, key) == "log"
		if (values isa AbstractVector || values isa Tuple)
			for (i, v) in enumerate(values)
				_fin_isfinite_real(v) && (!islog || v > 0) || continue
				x = islog ? log10(v) : Float64(v)
				lo - 1e-9 * (hi - lo) <= x <= hi + 1e-9 * (hi - lo) || continue
				label = (texts isa AbstractVector || texts isa Tuple) ? (i <= length(texts) ? texts[i] : "") : v
				push!(ends, ((x - lo) / (hi - lo), _text_extent(string(label), font; family)[1]))
			end
		else
			_cmn_mapping_get(axis, :tickformat) === nothing || !islog || return (0.0, 0.0)
			faces = _fin_tick_faces(layout, key, accs)
			# The room for these labels shortens the axis, and plotly.js may then step
			# differently and label nothing near the end: without the room the axis is
			# longer, steps as before and the label is cut. So the steps of the longer
			# axis count as well.
			room = 0.0
			for _ in 1:2
				found = islog ? _fin_log_end_labels(axis, lo, hi, len + room, font, faces, isx) :
					_fin_axis_numbers(layout, key, accs, lo, hi, isx ? _fin_x_ticks(layout, key, accs, lo, hi, len + room, font)[1] :
						_fin_tick_step(axis, lo, hi, len + room, true), font)
				found === nothing && break
				append!(ends, ((found.low, found.first), (1 - found.high, found.last)))
				power |= found.power
				room = isx ? (found.first + found.last) / 2 : font
			end
		end
	end
	isempty(ends) && return (0.0, 0.0)
	angle = isx ? _fin_x_label_angle(layout, key, accs, len)[1] : 0.0
	# px left (below) and right (above) of its tick a label `w` px wide reaches
	beside(w) = if !isx
		(_FIN_END_LABEL_EM[1] * font, _FIN_END_LABEL_EM[power ? 3 : 2] * font)
	elseif abs(sind(angle)) < 1e-9
		(w / 2, w / 2)
	else
		near = _FIN_END_LABEL_EM[1] * font * abs(sind(angle))
		far = abs(sind(angle)) > 1 - 1e-9 ? near : w * abs(cosd(angle)) + near
		angle > 0 ? (near, far) : (far, near)
	end
	low = maximum(((at, w),) -> beside(w)[1] - at * len, ends)
	high = maximum(((at, w),) -> beside(w)[2] - (1 - at) * len, ends)
	pair = _fin_range_pair(_cmn_mapping_get(axis, :range))
	flipped = _fin_string(_cmn_mapping_get(axis, :autorange)) == "reversed" || (pair !== nothing && pair[1] > pair[2])
	return flipped ? (max(high, 0.0), max(low, 0.0)) : (max(low, 0.0), max(high, 0.0))
end
# Px below and above a y tick, in font sizes, of the drawn box of its label; above it
# with an exponent (measured: 6.3, 5.8 and 7.3 px at 10.7 px).
const _FIN_END_LABEL_EM = (0.59, 0.54, 0.68)

# `(width, spacing, font, end, pair, lines)` of the tick labels of x axis
# `key`, `len` px long: the widest label (px), the px between neighbouring
# ticks (`nothing` when not known), the tick font size, the share of the axis
# length between the last tick and the axis end (half a category; 0 for
# numbers, whose last tick may sit at the end), the width used to check
# for overlap and the most lines of a label; `nothing` when the labels are not
# estimated (log axes unless `turned` (an explicit angle), an unknown range).
# Category labels, dates and `ticktext` are measured (`_text_extent`), so are the
# numbers `_fin_number_labels` knows; others use the count of `_fin_tick_chars`.
function _fin_x_label_set(layout::Layout, key::Symbol, accs, len::Float64, turned::Bool)
	axis = get(layout.fields, key, nothing)
	font = _fin_mapping_font_size(axis, :tickfont, _fin_font_size(layout))
	# Text is measured in the face it is drawn in (an :ieee label in Times
	# New Roman is 22 % narrower than in plotly's default face).
	family = _fin_tick_family(layout, axis)
	type = _fin_axis_type(layout, key)
	data = _fin_tick_data(layout, key, accs)
	shown = data.kind === :number ? _fin_shown_range(layout, key, accs) : nothing
	lines = _fin_tick_lines(layout, key, accs, len, false)
	texts = _cmn_mapping_get(axis, :ticktext)
	if (texts isa AbstractVector || texts isa Tuple) && !isempty(texts)
		width = maximum(t -> _text_extent(string(t), font; family)[1], texts)
		values = _cmn_mapping_get(axis, :tickvals)
		reals = (values isa AbstractVector || values isa Tuple) ?
			sort!([Float64(v) for v in values if _fin_isfinite_real(v)]) : Float64[]
		spacing = nothing
		if shown !== nothing && type != "log" && length(reals) >= 2 && shown[2] > shown[1]
			spacing = minimum(diff(reals)) / (shown[2] - shown[1]) * len
		end
		return (width, spacing, font, 0.0, width, lines)
	end
	if data.kind === :category
		n = length(data.names)
		n == 0 && return nothing
		# Measured once per run and face (the plan asks for every area).
		width = get!(accs.memo, Symbol(:x_category_width_, key, :_, font, :_, something(family, ""))) do
			maximum(c -> _text_extent(c, font; family)[1], data.names)
		end
		# plotly.js (axes.js prepTicks/autoTicks): about one category
		# label per `Lib.bigFont(f)` px, the step a whole number of categories.
		dtick = _cmn_mapping_get(axis, :dtick)
		step = _fin_isfinite_real(dtick) && dtick >= 1 ? floor(Float64(dtick)) :
			max(ceil(n * _plotly_big_font(font) / max(len, 1.0)), 1.0)
		return (width, step * len / n, font, 0.5 / n, width, lines)
	end
	if data.kind === :date
		lo, hi = _fin_date_range(layout, key, data)
		label = _fin_date_label(axis, lo, hi, len, false)
		label === nothing && return nothing
		step, text = label
		widths = [_text_extent(line, font; family)[1] for line in split(text, "<br>")]
		# The wide second line of a time ("Sep 28, 2028") stands under the first
		# tick of a day only: next to labels of one line unless a tick is half
		# a day or more.
		wide = maximum(widths)
		pair = step >= _FIN_DATE_DAY / 2 && step < _FIN_DATE_DAY ? wide : (wide + widths[1]) / 2
		return (wide, step / (hi - lo) * len, font, 0.0, pair, lines)
	end
	shown === nothing && return nothing
	lo, hi = shown
	(isfinite(lo) && isfinite(hi) && hi > lo && isfinite(hi - lo)) || return nothing
	if type == "log"
		turned || return nothing
		return (_fin_tick_chars(axis, lo, hi, len, true, false) * 0.6 * font, nothing, font, 0.0, 0.0, lines)
	end
	step = _fin_x_ticks(layout, key, accs, lo, hi, len, font)[1]
	faces = _fin_tick_faces(layout, key, accs)
	labels = _fin_axis_numbers(layout, key, accs, lo, hi, step, font)
	if labels === nothing
		chars = _fin_tick_chars(axis, lo, hi, len, false, false)
		pair = chars * maximum(m -> _text_family_advance(m, '0', false), faces) * font
		width = max(pair, chars * 0.6 * font)
	else
		width, pair = labels.widest, labels.pair
	end
	return (width, step / (hi - lo) * len, font, 0.0, pair, lines)
end

# `(angle, width, font)`: the angle (deg, plotly's clockwise `tickangle`) at
# which plotly.js draws the tick labels of x axis `key` (`len` px long), 0
# when level or not known, with the widest label (px) and the tick font
# size of `_fin_x_label_set`.
function _fin_x_label_angle(layout::Layout, key::Symbol, accs, len::Float64)
	axis = get(layout.fields, key, nothing)
	(_cmn_mapping_get(axis, :visible) === false || _cmn_mapping_get(axis, :showticklabels) === false) &&
		return (0.0, 0.0, 0.0)
	angle = _cmn_mapping_get(axis, :tickangle)
	explicit = _fin_isfinite_real(angle)
	explicit && abs(sind(Float64(angle))) < 1e-9 && return (0.0, 0.0, 0.0)
	(explicit || angle === nothing || _fin_string(angle) == "auto") || return (0.0, 0.0, 0.0)
	set = _fin_x_label_set(layout, key, accs, len, explicit)
	set === nothing && return (0.0, 0.0, 0.0)
	width, spacing, font, tail, pair, lines = set
	explicit && return (Float64(angle), width, font)
	_fin_held_level(accs, key) && return (0.0, width, font)
	(spacing !== nothing && pair + _FIN_AUTO_ANGLE_GAP >= spacing) || return (0.0, width, font)
	given = _cmn_mapping_get(axis, :autotickangles)
	angles = given isa AbstractVector && !isempty(given) && all(_fin_isfinite_real, given) ?
		Float64.(given) : collect(_FIN_AUTO_ANGLES)
	choose(s) = _fin_auto_angle(angles, s, font * lines)
	turn = choose(spacing)
	# plotly.js keeps a turn to 90 deg through its margin redraws (axes.js:
	# `_redrawFromAutoMarginCount` and a previous angle of 90): labels turned
	# less reach past the end of an axis at the paper edge (right for a
	# clockwise turn), plotly pushes that margin by the overhang and its pad
	# (plots.js `autoMargin`: `min(12, margins)`), and the narrower plot can
	# bring the tick spacing below the bound of that angle, so it turns to 90
	# deg and stays there (six 34-character categories at 400 px under
	# :default: 30 deg at the first draw, 90 deg drawn; 30 deg kept under
	# :ieee at 336 px). The push follows the plot it narrows (the last label
	# sits `tail` of the axis length inside its end): the narrower length is
	# its fixed point.
	edge = turn > 0 ? _fin_domain(layout, key)[2] >= 1 - 1e-6 : _fin_domain(layout, key)[1] <= 1e-6
	if abs(sind(turn)) < 1 - 1e-9 && edge && _fin_automargin(axis)
		base = _fin_margins_base(layout)
		pad = min(12.0, base.l, base.r, base.t, base.b)
		reach = width * abs(cosd(turn)) + 1.2 * font * abs(sind(turn))
		narrower = (len - reach - pad + (turn > 0 ? base.r : base.l)) / (1 - tail)
		narrower < len && abs(sind(choose(spacing * max(narrower, 0.0) / len))) > 1 - 1e-9 && (turn = 90.0)
	end
	return (turn, width, font)
end

# Px the tick labels of x axis `key` (`len` px long) reach beyond its ticks
# when plotly.js draws them turned (`_fin_x_label_angle`), `nothing` when it
# draws them level. plotly.js (axes.js makeLabelFns and drawLabels)
# sets the baseline of a label 0.2 f + 0.5 px beyond the ticks plus o font
# sizes f (o = 1 below a bottom axis and -0.2 above a top one; an explicit
# `tickangle` of 90 / -90 makes it 0.5 / 0.7 at the bottom, 0.35 / 0.5 on
# top) and turns the label by θ about the point f / 2 above its baseline: a
# label w px wide reaches 0.2 f + 1 + (o - 0.5) f + w |sin θ| + d |cos θ|
# below the ticks of a bottom axis (with 0.5 - o above a top one), d the part
# of the level line beyond that point (the level estimate, 1.4 f + 1 or 1.8 f
# + 1 on a log axis, less the rest at θ = 0). Against the export (the labels'
# drawn widths, 10 to 16 px fonts, explicit angles of ±30 to ±90 deg and
# plotly's own 30 and 90 deg, both sides) within 0.4 px; plotly's own 90 deg
# sits 0.5 f deeper than an explicit 90.
function _fin_x_turned_labels_px(layout::Layout, key::Symbol, accs, len::Float64)
	angle, width, font = _fin_x_label_angle(layout, key, accs, len)
	angle == 0 && return nothing
	axis = get(layout.fields, key, nothing)
	top = _fin_string(_cmn_mapping_get(axis, :side)) == "top"
	given = _cmn_mapping_get(axis, :tickangle)
	shift(k) = (top ? 0.5 - k : k - 0.5) * font
	o = top ? -0.2 : 1.0
	gap = 0.2 * font + 1
	beyond = _fin_x_level_labels_px(layout, key, font, _fin_tick_lines(layout, key, accs, len, false)) - gap - shift(o)
	if _fin_isfinite_real(given) && abs(Float64(given)) == 90
		o = top ? (given > 0 ? 0.35 : 0.5) : (given > 0 ? 0.5 : 0.7)
	end
	return gap + shift(o) + width * abs(sind(angle)) + beyond * abs(cosd(angle))
end

# Width (px) of what an axis draws left of its plot area: tick labels, ticks
# and title; 0 for an axis on the right side or hidden.
function _fin_left_decoration(layout::Layout, accs, ykey::Symbol, dy, Hp::Float64)
	axis = get(layout.fields, ykey, nothing)
	something(_fin_string(_cmn_mapping_get(axis, :side)), "left") == "left" || return 0.0
	return _fin_y_labels_px(layout, accs, ykey, dy, Hp)
end

const _FIN_DOMAIN_SUBPLOT = r"^(scene|polar|ternary|geo|map|smith)([2-9]|[1-9][0-9]+)?$"

# The plot areas of `positions` (`domains` overriding axis domains): per
# base x axis `(dx, dy, ykey)`, per domain subplot (scene, polar, ...)
# `(dx, dy, nothing)`.
function _fin_plot_area_boxes(positions::Layout, domains = Dict{Symbol, NTuple{2, Float64}}())
	domain_of(key) = haskey(domains, key) ? domains[key] : _layout_axis_domain(positions, key)
	boxes = Tuple{Any, Any, Union{Nothing, Symbol}}[]
	for (key, axis) in positions.fields
		key isa Symbol || continue
		if _fin_is_axis_key(key)
			(String(key)[1] == 'x' && _fin_is_base_axis(positions, key)) || continue
			dx = domain_of(key)
			ykey = _fin_axis_key(_cmn_mapping_get(axis, :anchor, "y"))
			(dx === nothing || ykey === nothing) && continue
			push!(boxes, (dx, something(domain_of(ykey), (0.0, 1.0)), ykey))
		elseif occursin(_FIN_DOMAIN_SUBPLOT, String(key))
			domain = _layout_subplot_domain(positions, key)
			domain === nothing && continue
			push!(boxes, (domain[1], domain[2], nothing))
		end
	end
	grid_ref = positions.subplots.grid_ref
	for row in axes(grid_ref, 1), col in axes(grid_ref, 2)
		domain = _domain_cell_domain(positions, row, col)
		domain === nothing || push!(boxes, (domain[1], domain[2], nothing))
	end
	return boxes
end

# Plot-area key of grid cell (`row`, `col`) of `layout`: the x axis of a
# Cartesian cell (:xaxis3), the subplot id of a scene, polar, ternary, map or
# smith cell (:scene2), "domain:<row>:<col>" for a cell of traces with a domain
# of their own; `nothing` for a blank cell.
function _cell_area_key(layout::Layout, row::Int, col::Int)
	grid_ref = layout.subplots.grid_ref
	(isassigned(grid_ref, row, col) && !isempty(grid_ref[row, col])) || return nothing
	entry = first(grid_ref[row, col])
	fields = entry.trace_kwargs.fields
	kind = String(entry.subplot_kind)
	kind == "xy" && return _fin_axis_key(_fin_string(get(fields, :xaxis, nothing)))
	kind == "domain" && return Symbol("domain:", row, ":", col)
	for name in (:scene, :geo, :subplot)
		id = _fin_string(get(fields, name, nothing))
		id === nothing || return occursin(_FIN_DOMAIN_SUBPLOT, id) ? Symbol(id) : nothing
	end
	return nothing
end

# Plot-area key of the one scene, map, polar, ternary or smith subplot the
# traces of `p` are drawn on; `nothing` for any other figure.
function _fin_only_subplot(p::Plot)
	found = nothing
	for trace in p.data
		trace isa GenericTrace || return nothing
		key = _room_region_area(_cbar_trace_region(p, trace).key)
		(key !== nothing && occursin(_FIN_DOMAIN_SUBPLOT, String(key))) || return nothing
		(found === nothing || found === key) || return nothing
		found = key
	end
	return found
end

# The nearest other plot area to the right of the area `xd` x `yd` among
# those overlapping it vertically (Cartesian cells and domain subplots such
# as scenes): `(x = paper x where it starts, push = px its y axis draws left
# of it)`, or `nothing` for the rightmost area. Domains and anchors are read
# from `positions` (with `domains` overriding axis domains), axis styles from
# `layout`. `areas` is `_fin_plot_area_boxes(positions, domains)`, passed in
# when several cells are checked against the same positions (Z82).
function _fin_right_neighbour(layout::Layout, accs, xd, yd, Hp::Float64;
		positions::Layout = layout, domains = Dict{Symbol, NTuple{2, Float64}}(),
		areas = _fin_plot_area_boxes(positions, domains))
	nearest = nothing
	push = 0.0
	for (dx, dy, ykey) in areas
		(dx[1] >= xd[2] - 1e-9 && dy[1] < yd[2] - 1e-9 && dy[2] > yd[1] + 1e-9) || continue
		this_push = ykey === nothing ? 0.0 : _fin_left_decoration(layout, accs, ykey, dy, Hp)
		if nearest === nothing || dx[1] < nearest - 1e-9
			nearest = dx[1]
			push = this_push
		elseif abs(dx[1] - nearest) <= 1e-9
			push = max(push, this_push)
		end
	end
	return nearest === nothing ? nothing : (x = nearest, push = push)
end

# ---------------------------------------------------------------------------
# D12: room reservation
#
# Every decoration PlotlySupply places next to a plot area (colorbars here;
# legends, panel titles and labels by their owners through the same calls)
# gets its own room: taken from the plot area's grid cell (its domain
# shrinks) when the gap to the neighbouring cell is too small, or from the
# figure margin at the paper edge, never from a neighbour.
#
# Contract for other owners (decision D12, CONTRACT.md):
# - measure: `_finalize_figure!` calls `_room_requests!(plan, Val(owner))` for
#   every owner in `_ROOM_OWNERS`; a provider calls `_request_room!` once per
#   decoration it has in `plan.p`.
# - place: after the solve it calls `_room_place!(plan, Val(owner))`; the
#   provider reads `_room_slot(plan, owner, key)` (and `_room_domain`) and
#   writes only through `_room_relayout!` / `_room_annotations!`.
# Both fall back to doing nothing, so an owner without a provider is a no-op.
# ---------------------------------------------------------------------------

const _ROOM_OWNERS = (:colorbar, :legend_titles, :grid_titles, :annotate, :offset, :end_labels)
const _ROOM_SIDES = (:top, :bottom, :left, :right)
const _ROOM_OPPOSITE = Dict(:top => :bottom, :bottom => :top, :left => :right, :right => :left)
# Gap (px) between the axis labels and the first decoration on a side, and
# between two decorations stacked on one side.
const _ROOM_GAP = 4.0
# Extra px between drawn axis labels and a decoration: the label estimates
# run a pixel or two short of what plotly draws (measured: x tick labels plus
# title 50.2 px against 48.1 estimated; a bar's tick labels within 1 px).
const _ROOM_LABEL_PAD = 4.0
# How far (font sizes) the glyphs of a plain title on top of a horizontal
# colorbar rise above the bar's `y` (measured: 4 px at 12 px).
const _FIN_HBAR_TITLE_RISE = 0.35
# A plot area gives up at most this share of its grid cell's width (left +
# right) or height (top + bottom); a decoration needing more overlaps. Two
# thirds: a 2 x 2 grid with two-line panel titles, panel labels, x and y
# titles, a cell legend, a colorbar and a figure legend at the IEEE
# single-column size (336 x 252 px) needs 62 % between its rows.
const _ROOM_MAX_SHARE = 2 / 3

"""
	_RoomRequest

One decoration's claim on a side of a plot area (see `_request_room!`).
"""
struct _RoomRequest
	area::Symbol
	side::Symbol
	px::Float64
	owner::Symbol
	key::String
	order::Int
	anchored::Bool
	margin_pushed::Bool
end

const _RoomBox = Tuple{NTuple{2, Float64}, NTuple{2, Float64}}

# A plot area: a Cartesian cell (`key` = its x axis key, `ykey` its y axis)
# or a domain subplot such as a scene (`key` = :scene2). `grid`: a subplot
# grid cell; `ref` its grid rectangle (paper; `nothing` outside a grid, set
# by `_room_set_refs!`); `current` its domains now, `final` after the solve.
# `managed`: its domains lie inside `ref` and may be shrunk; `aspect`: an
# equal-aspect cell fitted by `_fin_fit_cells`; `frozen`: a decoration of it
# cannot be moved in this pass (the append-only fast path shares its trace),
# so nothing of it changes. `own`: px its axes draw on each side.
mutable struct _RoomArea
	key::Symbol
	ykey::Union{Nothing, Symbol}
	kind::Symbol
	grid::Bool
	ref::Union{Nothing, _RoomBox}
	current::_RoomBox
	final::_RoomBox
	managed::Bool
	aspect::Bool
	frozen::Bool
	own::Dict{Symbol, Float64}
	room::Dict{Symbol, Float64}
	writable::Dict{Symbol, Bool}
end

"""
	_RoomPlan

The state of one room-reservation pass of `_finalize_figure!`. Providers read
`plan.p` (the figure; never write it), `plan.W`/`plan.H` (figure px),
`plan.Wp`/`plan.Hp` (estimated px of the paper's plot region) and
`plan.font` (layout font size), and use `_request_room!`, `_room_slot`,
`_room_domain`, `_room_relayout!` and `_room_annotations!`.
"""
mutable struct _RoomPlan
	ctx::_FinContext
	p::Plot
	layout::Layout
	accs::Any
	W::Float64
	H::Float64
	Wp::Float64
	Hp::Float64
	font::Float64
	margins::Any
	areas::Dict{Symbol, _RoomArea}
	area_order::Vector{Symbol}
	requests::Vector{_RoomRequest}
	slots::Dict{Tuple{Symbol, String}, Vector{Any}}
	updates::Dict{Symbol, Any}
	annotations::Union{Nothing, Vector{Any}}
	bars::Any
	aspect::Dict{Symbol, Symbol}
	skip_bars::Set{Int}
	bar_items::Dict{String, Any}
	vacated::Set{Tuple{Symbol, Symbol}}
	moved::Vector{Tuple{_FinBar, Dict{Symbol, Any}}}
	wrote::Bool
	# Per-plan results of scans that read the whole layout or every trace and
	# cannot change while the plan is built (`_room_overlays`,
	# `_room_legend_assignment`): nothing writes the figure between its
	# measure and place phases.
	memo::Dict{Symbol, Any}
end

_room_requests!(plan, ::Val) = nothing
_room_place!(plan, ::Val) = nothing

"""
	_request_room!(plan, area::Symbol, side::Symbol, px::Real; owner::Symbol,
		key::AbstractString, order::Integer = 20, anchored::Bool = false,
		margin_pushed::Bool = false)

Claim `px` (CSS px, >= 0: the decoration's depth perpendicular to `side`,
its padding included, the axis' own labels excluded) on `side` (`:top`,
`:bottom`, `:left`, `:right`) of plot area `area` (an x axis key such as
`:xaxis3`, a domain subplot key such as `:scene2`, or `:figure` for a
decoration outside the whole grid). `key` names the decoration (unique per
owner); `order` stacks decorations on one side, nearest the axes first
(colorbars use 10, legends 20; equal orders keep the request order);
`anchored` states that the decoration sits where the last placement put it
relative to the current domain (the evidence that a shrunk domain is
PlotlySupply's); `margin_pushed` that plotly grows the figure margin for it
by itself (colorbars, legends); otherwise the engine raises `layout.margin`
at the paper edge. A request for an area the figure does not have is
ignored.
"""
function _request_room!(plan, area::Symbol, side::Symbol, px::Real; owner::Symbol, key::AbstractString,
		order::Integer = 20, anchored::Bool = false, margin_pushed::Bool = false)
	side in _ROOM_SIDES || throw(ArgumentError(
		"_request_room!: `side` must be :top, :bottom, :left or :right; got $(repr(side)).",
	))
	(px isa Real && !(px isa Bool) && !isnan(px) && px >= 0) || throw(ArgumentError(
		"_request_room!: `px` must be a number >= 0; got $(repr(px)).",
	))
	(area === :figure || haskey(plan.areas, area)) || return nothing
	# A decoration measured from a size the user gave that overflows (a
	# `fontsize` of 1e308: errors-inputs-r2-03) needs more room than any
	# figure has: at most the largest figure plotly draws, so the solve stays
	# finite (the plot is then given up to the decoration, as for any room
	# past the figure).
	push!(plan.requests, _RoomRequest(area, side, min(Float64(px), _STYLE_MAX_FIGURE_PX), owner, String(key),
		Int(order), anchored, margin_pushed))
	return nothing
end

"""
	_room_slot(plan, owner::Symbol, key::AbstractString) -> slot | nothing

Where the decoration `key` of `owner` goes after the solve: a named tuple
`(area, side, px, edge, offset, domain_x, domain_y, release)`. `edge` is the
paper coordinate of the area's edge on `side` (final domains); `offset` the
px from it to where the decoration starts (the axis labels and the
decorations nearer the axes already counted, plus `_ROOM_GAP` each);
`release` whether the area's domain on that side is the user's (place the
decoration without an ownership mark). `nothing` for an unknown request. A
decoration requested on several areas has one slot per area
(`_room_slots`).
"""
function _room_slot(plan, owner::Symbol, key::AbstractString)
	slots = get(plan.slots, (owner, String(key)), nothing)
	(slots === nothing || isempty(slots)) && return nothing
	return first(slots)
end

_room_slots(plan, owner::Symbol, key::AbstractString) = get(plan.slots, (owner, String(key)), Any[])

"""
	_room_domain(plan, area::Symbol) -> ((x0, x1), (y0, y1)) | nothing

Final paper domains of plot area `area` after the solve.
"""
_room_domain(plan, area::Symbol) = (a = get(plan.areas, area, nothing); a === nothing ? nothing : a.final)

"""
	_room_relayout!(plan, key::Symbol, value)

Queue a layout write (`relayout!` key such as `:legend2_y`) for the one
relayout of this pass; a value equal to the current one is dropped.
"""
function _room_relayout!(plan, key::Symbol, value)
	current = _room_current(plan.layout, key)
	# A legend moved by less than `_FIN_SNAP_PAPER` stays.
	occursin(r"^legend\d*_[xy]$", String(key)) && _fin_isfinite_real(current) && _fin_isfinite_real(value) &&
		abs(Float64(current) - Float64(value)) <= _FIN_SNAP_PAPER && return nothing
	_fin_layout_value_changed(current, value) || return nothing
	plan.updates[key] = value
	return nothing
end

"""
	_room_annotations!(plan) -> Vector{Any}

The layout annotations as one mutable vector shared by all owners of this
pass (copied from the layout on first use); edit or replace your own named
items in it. It is written back only if it differs from the layout's.
"""
function _room_annotations!(plan)
	if plan.annotations === nothing
		existing = get(plan.layout.fields, :annotations, nothing)
		plan.annotations = existing isa AbstractVector ? collect(Any, existing) : Any[]
	end
	return plan.annotations
end

# Current layout value at a `relayout!` key path (`:legend2_y` -> legend2.y).
function _room_current(layout::Layout, key::Symbol)
	value = layout.fields
	for part in split(String(key), '_')
		value = _cmn_mapping_get(value, Symbol(part))
		value === nothing && return nothing
	end
	return value
end

_room_box(xd, yd) = (xd === nothing || yd === nothing) ? nothing :
	((Float64(xd[1]), Float64(xd[2])), (Float64(yd[1]), Float64(yd[2])))

_room_inside(cur, ref) = _fin_within(cur[1], ref[1]) && _fin_within(cur[2], ref[2])

function _room_edge(box, side::Symbol)
	side === :right && return box[1][2]
	side === :left && return box[1][1]
	side === :top && return box[2][2]
	return box[2][1]
end

_room_px(plan, side::Symbol) = side === :left || side === :right ? plan.Wp : plan.Hp

# Px a side's own axis labels take, with `_ROOM_LABEL_PAD` when there are any.
_room_label_px(own::Real) = own > 0 ? Float64(own) + _ROOM_LABEL_PAD : 0.0

# Plot-area key of a `_cbar_trace_region` key: "x3" -> :xaxis3, "scene2" ->
# :scene2, "domain:1:2" (a grid cell) as it is; `nothing` for the paper and a
# trace whose domain the user placed.
function _room_region_area(key::AbstractString)
	occursin(r"^x([2-9]|[1-9][0-9]+)?$", key) && return _fin_axis_key(key)
	return (occursin(_FIN_DOMAIN_SUBPLOT, key) || _domain_cell(key) !== nothing) ? Symbol(key) : nothing
end

# A y axis title is drawn beyond the push `_fin_title_push` estimates for it
# (plotly lets it reach into the automargin extra): its box ends
# 14.5 + 1.35 f px past the tick labels for a title font of f px (measured:
# f = 10, 14, 20, 28 gave 28.0, 33.4, 41.5, 52.3 px), and 14.5 + 0.92 f px
# right of the plot, where the foot of the text points outwards (23.5, 27.3,
# 32.5, 40.1 px).
# A side facing another cell, or a decoration beyond the title, needs that.
function _room_y_title_overhang(layout::Layout, ykey::Symbol)
	axis = get(layout.fields, ykey, nothing)
	(_cmn_mapping_get(axis, :visible) === false || isempty(_fin_title_text(axis))) && return 0.0
	font = _fin_font_size(layout)
	# D24: a title at its recorded title gap is moved to `gap` px beyond the
	# drawn tick labels (the title-gap seam of the plotly.js asset); its push
	# already covers that box (measured 4-5 px to spare under :ieee).
	standoff = _cmn_mapping_get(_cmn_mapping_get(axis, :title), :standoff)
	_fin_isfinite_real(standoff) &&
		get(_axes_title_gap_record(layout), String(ykey), (NaN, NaN))[1] == standoff && return 0.0
	size = _fin_mapping_font_size(_cmn_mapping_get(axis, :title), :font, _plotly_big_font(font))
	# The measured box is that of one line at plotly_white's 15 px standoff.
	# Further lines and another standoff move the box and the push alike
	# (D24: `_fin_title_push` counts both), so the overhang is the same: a
	# wrapped title at the wrap's 10 px standoff lost it and drew its box
	# 1 px beyond the figure edge (optical_infra, tight export).
	em = _fin_string(_cmn_mapping_get(axis, :side)) == "right" ? 0.92 : 1.35
	return max(0.0, 14.5 + em * size - (_FIN_TITLE_BASE + _FIN_TITLE_PER_PX * size))
end

# Px the axes of a Cartesian area draw on each side.
function _room_own_extents(plan::_RoomPlan, xkey::Symbol, ykey::Symbol, cur)
	layout = plan.layout
	own = Dict{Symbol, Float64}(side => 0.0 for side in _ROOM_SIDES)
	own[:left] = _fin_left_decoration(layout, plan.accs, ykey, cur[2], plan.Hp)
	own[:left] > 0 && (own[:left] += _room_y_title_overhang(layout, ykey))
	xaxis = get(layout.fields, xkey, nothing)
	len = _fin_drawn_x_len(_ -> _room_span(cur[2]) * plan.Hp, layout, xkey, plan.accs, _room_span(cur[1]) * plan.Wp)
	if something(_fin_string(_cmn_mapping_get(xaxis, :side)), "bottom") == "top"
		own[:top] = _fin_x_labels_px(layout, xkey; accs = plan.accs, len)
	else
		own[:bottom] = _fin_x_labels_px(layout, xkey; accs = plan.accs, len)
	end
	yaxis = get(layout.fields, ykey, nothing)
	something(_fin_string(_cmn_mapping_get(yaxis, :side)), "left") == "right" &&
		(own[:right] = _fin_y_labels_px(layout, plan.accs, ykey, cur[2], plan.Hp) +
			_room_y_title_overhang(layout, ykey))
	xref, yref = _fin_axis_ref(xkey), _fin_axis_ref(ykey)
	# Overlaying axes: a twin y axis on the right, a secondary x axis on top.
	for (key, letter, over, side) in _room_overlays(plan)
		if letter == 'y' && over == yref && side == "right"
			own[:right] = max(own[:right], _fin_y_labels_px(layout, plan.accs, key, cur[2], plan.Hp) +
				_room_y_title_overhang(layout, key))
		elseif letter == 'x' && over == xref && side == "top"
			own[:top] = max(own[:top], _fin_x_labels_px(layout, key; accs = plan.accs, len))
		end
	end
	return own
end

# `(key, 'x' | 'y', overlaid axis reference, side)` of the axes of the layout
# that overlay another, in layout order. One scan per plan: scanning every
# layout entry for every plot area made the plan quadratic in the cells.
function _room_overlays(plan::_RoomPlan)
	haskey(plan.memo, :overlays) && return plan.memo[:overlays]
	list = Tuple{Symbol, Char, String, String}[]
	for (key, axis) in plan.layout.fields
		_fin_is_axis_key(key) || continue
		over = _fin_string(_cmn_mapping_get(axis, :overlaying))
		over === nothing && continue
		letter = String(key)[1]
		side = something(_fin_string(_cmn_mapping_get(axis, :side)), letter == 'y' ? "left" : "bottom")
		push!(list, (key, letter, over, side))
	end
	plan.memo[:overlays] = list
	return list
end

# `_legend_subplot_assignment(plan.p)` (order, ids, domains, trace keys), or
# the `ArgumentError` it throws, computed once per plan: the measure and the
# place phase of the legend providers both ask for it.
function _room_legend_assignment(plan::_RoomPlan)
	haskey(plan.memo, :legend_assignment) || (plan.memo[:legend_assignment] = try
		_legend_subplot_assignment(plan.p)
	catch err
		err isa ArgumentError || rethrow()
		err
	end)
	answer = plan.memo[:legend_assignment]
	answer isa ArgumentError && throw(answer)
	return answer
end

function _room_new_area(key::Symbol, ykey, kind::Symbol, grid::Bool, cur)
	return _RoomArea(key, ykey, kind, grid, nothing, cur, cur, false, false, false,
		Dict{Symbol, Float64}(side => 0.0 for side in _ROOM_SIDES),
		Dict{Symbol, Float64}(side => 0.0 for side in _ROOM_SIDES),
		Dict{Symbol, Bool}(side => false for side in _ROOM_SIDES))
end

function _room_add_xy_area!(plan::_RoomPlan, xkey::Symbol, ykey::Symbol, grid::Bool)
	haskey(plan.areas, xkey) && return nothing
	layout = plan.layout
	cur = (_fin_domain(layout, xkey), _cmn_y_axis_domain(layout, ykey))
	area = _room_new_area(xkey, ykey, :xy, grid, cur)
	area.aspect = get(plan.aspect, xkey, nothing) === ykey
	area.own = _room_own_extents(plan, xkey, ykey, cur)
	if area.aspect
		# The colorbars the fit places against the plot box come first on
		# the right.
		hug = _fin_hug_items(plan.ctx, layout, plan.bars[1], xkey, ykey)
		if !isempty(hug)
			widths = [_fin_bar_width(layout, item, plan.Hp) for item in hug]
			area.own[:right] += _FIN_CBAR_PAD * plan.Wp + sum(widths) + _FIN_CBAR_GAP * (length(hug) - 1)
		end
	end
	plan.areas[xkey] = area
	push!(plan.area_order, xkey)
	return nothing
end

function _room_add_domain_area!(plan::_RoomPlan, key::Symbol, grid::Bool)
	haskey(plan.areas, key) && return nothing
	domain = _layout_subplot_domain(plan.layout, key)
	# Outside a grid a subplot without a domain fills the plot area
	# (plotly.js's default domain); a grid places every cell itself.
	domain === nothing && !grid && plan.layout.subplots.rows * plan.layout.subplots.cols == 1 &&
		(domain = ((0.0, 1.0), (0.0, 1.0)))
	domain === nothing && return nothing
	area = _room_new_area(key, nothing, :domain, grid, _room_box(domain[1], domain[2]))
	# A plain figure's margin holds them already (`_fin_domain_margin_updates!`);
	# a title above the only cell of a grid still has to clear them.
	occursin(r"^(polar|smith)\d*$", String(key)) && _room_polar_own!(plan, area)
	occursin(r"^ternary\d*$", String(key)) && _room_ternary_own!(plan, area)
	# ... and the figure margin what a trace draws beyond its domain
	# (`_fin_trace_margin_updates!`).
	grid && _domain_cell(key) !== nothing && _room_trace_own!(plan, area)
	plan.areas[key] = area
	push!(plan.area_order, key)
	return nothing
end

# The angular tick labels plotly.js draws outside a polar subplot's (or a Smith
# chart's) circle, which fills its domain: they need the gap to a neighbouring cell
# like a Cartesian cell's axis labels (layout-fuzz-06: the "0°" of one polar
# cell and the "180°" of the next one drew over each other). The widest
# default label ("180°") beside the circle, one line above and below it,
# each with the label pad; none when the angular axis or its labels are
# hidden.
function _room_polar_own!(plan::_RoomPlan, area)
	smith = startswith(String(area.key), "smith")
	axis = _cmn_mapping_get(get(plan.layout.fields, area.key, nothing), smith ? :imaginaryaxis : :angularaxis)
	(_cmn_mapping_get(axis, :visible) === false || _cmn_mapping_get(axis, :showticklabels) === false) && return area
	tick = _fin_mapping_font_size(axis, :tickfont, plan.font)
	beside = _text_extent(smith ? "−0.5" : "180°", tick)[1] + _ROOM_LABEL_PAD
	above = _CBAR_LINE_EM * tick + _ROOM_LABEL_PAD
	area.own[:left] = area.own[:right] = beside
	area.own[:top] = area.own[:bottom] = above
	return area
end

# The same for the tick labels and corner titles of a ternary subplot.
function _room_ternary_own!(plan::_RoomPlan, area)
	corner = _fin_ternary_corners(get(plan.layout.fields, area.key, nothing), plan.font)
	line = _fin_outside_label_room(key -> get(plan.layout.fields, key, nothing), (area.key,), plan.font).line
	area.own[:left], area.own[:right] = max(line, corner[:l]), max(line, corner[:r])
	area.own[:top], area.own[:bottom] = max(line, corner[:t]), max(line, corner[:b])
	return area
end

# Indices of the traces drawn in the domain cell `area` ("domain:1:2").
function _room_cell_traces(plan::_RoomPlan, area)
	xdom, ydom = area.current
	return findall(plan.p.data) do trace
		trace isa GenericTrace || return false
		domain = get(trace.fields, :domain, nothing)
		_domain_tuple(_cmn_mapping_get(domain, :x)) == xdom && _domain_tuple(_cmn_mapping_get(domain, :y)) == ydom
	end
end

# What the traces of a domain cell draw beyond the cell: the titles of parallel
# coordinates (`_fin_trace_overhang`), the labels of small pie slices
# (`_fin_pie_overhang`; here for a pie that fills its grid rectangle), ...
function _room_trace_own!(plan::_RoomPlan, area)
	box = something(_layout_subplot_domain(_fin_grid_layout(plan.ctx), area.key), area.current)
	for index in _room_cell_traces(plan, area)
		_room_raise_own!(area, _fin_trace_overhang(plan.p.data[index], plan.font))
	end
	_room_sized_labels!(plan, area, box)
	return area
end

# Raises what the area draws beyond its box to `overhang` (side => px), and
# tells whether a side grew by more than half a pixel.
function _room_raise_own!(area, overhang)
	grew = false
	for (side, px) in pairs(overhang)
		grew |= px > area.own[side] + 0.5
		area.own[side] = max(area.own[side], px)
	end
	return grew
end

# The room for the pie labels written outside their slices, and for what a gauge
# has above it, when the chart is drawn in `box`; whether they need more than before.
function _room_sized_labels!(plan::_RoomPlan, area, box = area.final)
	w = (box[1][2] - box[1][1]) * plan.Wp
	h = (box[2][2] - box[2][1]) * plan.Hp
	grew = false
	for index in _room_cell_traces(plan, area)
		grew |= _room_raise_own!(area, _fin_pie_overhang(plan.p.data[index], w, h, plan.font))
		grew |= _room_raise_own!(area, _fin_gauge_overhang(plan.p.data[index], w, h, plan.font))
	end
	return grew
end

# After a solve: a smaller pie has more labels outside its slices. Whether a
# cell needs more room for them, so that the plan is solved again.
_room_sized_labels!(plan::_RoomPlan) = count(plan.area_order) do key
	area = plan.areas[key]
	area.grid && _domain_cell(key) !== nothing && _room_sized_labels!(plan, area)
end > 0

# Whether `layout` is that of a figure without a grid. (A function of its own: where the
# type of the layout is not known, every read of `layout.subplots` copies the whole grid
# description.)
_fin_no_grid(layout::Layout) = layout.subplots.rows * layout.subplots.cols == 1

# Plot-area key of grid cell (`row`, `col`) of the plan's figure. PlotlyBase
# gives a figure that is no grid one Cartesian cell, whatever it draws: the
# legend of a scene or map stood in that cell and its colorbar in the subplot,
# one over the other.
function _room_cell_key(plan::_RoomPlan, row::Int, col::Int)
	own = _fin_no_grid(plan.layout) ? _fin_only_subplot(plan.p) : nothing
	return own === nothing ? _cell_area_key(plan.layout, row, col) : own
end

# The plot areas: the subplot grid's cells, then any other plot area
# carrying a colorbar.
function _room_collect_areas!(plan::_RoomPlan)
	layout = plan.layout
	sub = layout.subplots
	grid_ref = sub.grid_ref
	in_grid = sub.rows * sub.cols > 1
	for r in axes(grid_ref, 1), c in axes(grid_ref, 2)
		key = _room_cell_key(plan, r, c)
		key === nothing && continue
		if _fin_is_axis_key(key)
			ykey = _fin_axis_key(_fin_string(get(first(grid_ref[r, c]).trace_kwargs.fields, :yaxis, nothing)))
			ykey === nothing || _room_add_xy_area!(plan, key, ykey, in_grid)
		else
			_room_add_domain_area!(plan, key, in_grid)
		end
	end
	_, order, _ = plan.bars
	for region_key in order
		key = _room_region_area(region_key)
		(key === nothing || haskey(plan.areas, key)) && continue
		if _fin_is_axis_key(key)
			ykey = _fin_axis_key(_cmn_mapping_get(get(layout.fields, key, nothing), :anchor, "y"))
			ykey === nothing || _room_add_xy_area!(plan, key, ykey, false)
		else
			_room_add_domain_area!(plan, key, false)
		end
	end
	return plan
end

# Grid rectangles and the `managed` flag (an area inside its rectangle that
# hosts no inset and is not fitted for equal aspect).
function _room_set_refs!(plan::_RoomPlan)
	sub = plan.layout.subplots
	sub.rows * sub.cols > 1 || return plan
	grid = _fin_grid_layout(plan.ctx)
	for key in plan.area_order
		a = plan.areas[key]
		a.grid || continue
		if a.kind === :xy
			a.ref = _room_box(_layout_axis_domain(grid, a.key), _layout_axis_domain(grid, a.ykey))
		else
			d = _layout_subplot_domain(grid, a.key)
			a.ref = d === nothing ? nothing : _room_box(d[1], d[2])
		end
		# An inset host gives up room like any cell: its insets follow its
		# plot box (`_fin_place_insets!`). A domain the solve wrote (D17 moves
		# the inner columns of a grid, also past their grid rectangle) stays
		# ours while it equals its record.
		a.managed = a.ref !== nothing && !a.aspect && (_room_inside(a.current, a.ref) || _room_recorded(plan, a))
	end
	return plan
end

# Sides that lost a colorbar of ours in this mutation (`ctx.before`): their
# shrink was ours, so the area may widen again.
function _room_vacated!(plan::_RoomPlan)
	ctx = plan.ctx
	ctx.before === nothing && return plan
	data = plan.p.data
	for (index, old) in enumerate(ctx.before)
		(old isa GenericTrace && _fin_visible(old)) || continue
		index in ctx.released && continue
		slot = _cbar_slot(old, index)
		(slot === nothing || slot.coloraxis !== nothing || !slot.shows) && continue
		bar = _symbol_dict(_cbar_slot_bar(old, slot))
		_fin_bar_owned(bar) || continue
		vertical = _fin_bar_vertical(bar)
		new = index <= length(data) ? data[index] : nothing
		if new isa GenericTrace && _fin_visible(new)
			nslot = _cbar_slot(new, index)
			if nslot !== nothing && nslot.shows && nslot.coloraxis === nothing
				nbar = _symbol_dict(_cbar_slot_bar(new, nslot))
				(_fin_bar_vertical(nbar) == vertical && (_fin_bar_owned(nbar) || _fin_bar_unplaced(nbar))) && continue
			end
		end
		area = _room_region_area(_room_trace_region_key(plan, old))
		(area === nothing || !haskey(plan.areas, area)) && continue
		push!(plan.vacated, (area, vertical ? :right : :bottom))
	end
	return plan
end

# The region key a trace's colorbar is listed under (an inset's host cell for
# a trace in an inset), as `_fin_collect_bars` lists it.
function _room_trace_region_key(plan::_RoomPlan, trace::GenericTrace)
	if !isempty(plan.ctx.insets) && _cbar_trace_kind(trace) == "xy"
		xref = string(get(trace.fields, :xaxis, "x"))
		yref = string(get(trace.fields, :yaxis, "y"))
		for inset in plan.ctx.insets
			(inset.xref == xref && inset.yref == yref) || continue
			host = _fin_inset_host_region(plan.p, inset)
			host === nothing || return host.key
		end
	end
	return _cbar_trace_region(plan.p, trace).key
end

# The neighbouring grid areas across `side` of area `a` at the smallest
# distance: `(gap = paper fraction, keys = their keys)`, or `nothing` at the
# paper edge (or outside a grid).
function _room_neighbour(plan::_RoomPlan, a::_RoomArea, side::Symbol)
	a.ref === nothing && return nothing
	rx, ry = a.ref
	best = Inf
	found = Symbol[]
	for key in plan.area_order
		b = plan.areas[key]
		(b === a || b.ref === nothing) && continue
		bx, by = b.ref
		if side === :right || side === :left
			(by[1] < ry[2] - 1e-9 && by[2] > ry[1] + 1e-9) || continue
			d = side === :right ? bx[1] - rx[2] : rx[1] - bx[2]
		else
			(bx[1] < rx[2] - 1e-9 && bx[2] > rx[1] + 1e-9) || continue
			d = side === :top ? by[1] - ry[2] : ry[1] - by[2]
		end
		d >= -1e-9 || continue
		if d < best - 1e-12
			best = d
			empty!(found)
			push!(found, key)
		elseif abs(d - best) <= 1e-12
			push!(found, key)
		end
	end
	isfinite(best) || return nothing
	return (gap = max(best, 0.0), keys = found)
end

# Whether a shrunk `side` of a managed area is PlotlySupply's (D12 rule): an
# anchored request on it, or a colorbar of ours removed from it by this
# mutation (direct evidence), or another managed area of its alignment group
# (same grid edge) with direct evidence shrunk to the same edge. Domains the
# user narrowed (no decoration of ours sits against them) are kept.
function _room_evidence(plan::_RoomPlan, a::_RoomArea, side::Symbol)
	direct(b) = (b.key, side) in plan.vacated ||
		any(r -> r.area === b.key && r.side === side && r.anchored, plan.requests)
	direct(a) && return true
	ref_edge = _room_edge(a.ref, side)
	cur_edge = _room_edge(a.current, side)
	for key in plan.area_order
		b = plan.areas[key]
		(b !== a && b.managed && b.ref !== nothing) || continue
		abs(_room_edge(b.ref, side) - ref_edge) <= 1e-9 || continue
		abs(_room_edge(b.current, side) - cur_edge) <= 1e-9 || continue
		direct(b) && return true
	end
	return false
end

# A side shrunk for axis labels (Z71) carries no request; the evidence that
# the shrink is ours is that it is no deeper than what the labels on that
# side of its alignment group (same grid edge) take, padded, or than the room
# solved now (2 px tolerance): what an earlier pass wrote, also after the
# labels got smaller (a font change, a shorter title), when the side is
# given back. A deeper shrink is the user's.
function _room_label_evidence(plan::_RoomPlan, a::_RoomArea, side::Symbol)
	sign = side === :left || side === :bottom ? 1.0 : -1.0
	shrink = sign * (_room_edge(a.current, side) - _room_edge(a.ref, side)) * _room_px(plan, side)
	shrink > 0 || return false
	ref_edge = _room_edge(a.ref, side)
	limit = 0.0
	for b in values(plan.areas)
		(b.managed && b.ref !== nothing) || continue
		abs(_room_edge(b.ref, side) - ref_edge) <= 1e-9 || continue
		limit = max(limit, _room_label_px(b.own[side]))
	end
	# A side without labels in its group has no label shrink to recognise
	# (its requests have evidence of their own, `_room_evidence`).
	limit > 0 || return false
	a.own[side] > 0 && (limit = max(limit, a.room[side]))
	return shrink <= limit + 2.0
end

# The domains the room solve wrote, kept in `layout.meta` under
# `_ROOM_RECORD_KEY` as `area key => [x0, x1, y0, y1]`: a domain that still
# equals its record is PlotlySupply's and is given back when the room is no
# longer needed (a font change after labels shrank), also when no decoration
# or label estimate of today proves it; one the user changed is theirs.
const _ROOM_RECORD_KEY = Symbol("plotlysupply:room")

function _room_record(layout::Layout)
	meta = get(layout.fields, :meta, nothing)
	raw = meta isa AbstractDict || meta isa PlotlyBase.PlotlyAttribute ? _cmn_mapping_get(meta, _ROOM_RECORD_KEY) : nothing
	raw isa AbstractDict || return Dict{String, Vector{Float64}}()
	out = Dict{String, Vector{Float64}}()
	for (k, v) in raw
		(v isa AbstractVector && length(v) == 4 && all(_fin_isfinite_real, v)) || continue
		out[String(k)] = Float64.(v)
	end
	return out
end

_room_box_vector(box::_RoomBox) = Float64[box[1][1], box[1][2], box[2][1], box[2][2]]

# Whether the room record can be kept in `layout.meta` (no `meta`, or one
# that is a mapping: `_room_record_write!`).
_room_record_kept(layout::Layout) = (meta = get(layout.fields, :meta, nothing);
	meta === nothing || meta isa AbstractDict || meta isa PlotlyBase.PlotlyAttribute)

# Key (in `ctx.memo`) of the record of the domains in the layout while a pass has
# recorded others and not written them yet (`_lt_layout_without_legends`).
const _ROOM_DRAWN_RECORD = :room_drawn_record
_room_drawn_record(ctx::_FinContext) = @something(get(ctx.memo, _ROOM_DRAWN_RECORD, nothing), _room_record(ctx.p.layout))

function _room_recorded(plan::_RoomPlan, a::_RoomArea)
	# One parse of the record per plan (the solve asks for every area).
	record = get!(() -> _room_drawn_record(plan.ctx), plan.memo, :room_record)
	rec = get(record, String(a.key), nothing)
	rec === nothing && return false
	return all(isapprox.(rec, _room_box_vector(a.current); atol = 1e-9))
end

# Record the domains this pass wrote in `layout.meta` (only our key; the
# user's own `meta` is never touched). The record is bookkeeping, written
# straight into the layout (it needs no redraw: plotly.js ignores it). A
# `meta` that is not a mapping is the user's: nothing is recorded then, and
# the domains are only given back with the evidence of the labels and
# decorations. Returns whether the record changed.
function _room_record_write!(plan::_RoomPlan)
	layout = plan.layout
	meta = get(layout.fields, :meta, nothing)
	holder = meta isa PlotlyBase.PlotlyAttribute ? meta.fields : meta
	(holder === nothing || holder isa AbstractDict) || return false
	record = _room_record(layout)
	new = copy(record)
	same(u, v) = all(isapprox.(u, v; atol = 1e-9))
	for key in plan.area_order
		a = plan.areas[key]
		(a.managed && !a.frozen && a.ref !== nothing) || continue
		name = String(a.key)
		ref = _room_box_vector(a.ref)
		if a.final != a.current
			same(_room_box_vector(a.final), ref) ? delete!(new, name) : (new[name] = _room_box_vector(a.final))
		elseif haskey(new, name) && (same(new[name], ref) || !same(new[name], _room_box_vector(a.current)))
			delete!(new, name)
		end
	end
	new == record && return false
	# Written as an updated copy, never in place (`_fin_meta_set!`).
	return _fin_meta_set!(layout, _ROOM_RECORD_KEY,
		isempty(new) ? nothing : Dict{Any, Any}(Symbol(name) => box for (name, box) in new))
end

# Whether the axis labels of a grid cell reach into the gap the neighbour
# needs (Z71): a figure without requests is solved only then.
function _room_labels_overflow(plan::_RoomPlan)
	need = _room_needs(plan, _room_by_side(plan))
	for key in plan.area_order
		a = plan.areas[key]
		_room_flexible(a) || continue
		for side in _ROOM_SIDES
			a.own[side] > 0 || continue
			nb = _room_neighbour(plan, a, side)
			nb === nothing && continue
			facing = maximum(need[(k, _ROOM_OPPOSITE[side])] for k in nb.keys)
			need[(key, side)] > nb.gap * _room_px(plan, side) - facing - _ROOM_GAP && return true
		end
	end
	return false
end

# The requests per (area, side), nearest the axes first (`order`, then the
# request order).
function _room_by_side(plan::_RoomPlan)
	out = Dict{Tuple{Symbol, Symbol}, Vector{_RoomRequest}}()
	for request in plan.requests
		push!(get!(Vector{_RoomRequest}, out, (request.area, request.side)), request)
	end
	for list in values(out)
		sort!(list; by = r -> r.order, alg = MergeSort)
	end
	return out
end

# Px every side of every area needs: its axis labels plus its requests.
function _room_needs(plan::_RoomPlan, by_side)
	need = Dict{Tuple{Symbol, Symbol}, Float64}()
	for (key, a) in plan.areas, side in _ROOM_SIDES
		total = _room_label_px(a.own[side])
		for request in get(by_side, (key, side), ())
			total += _ROOM_GAP + request.px
		end
		need[(key, side)] = total
	end
	return need
end

# Whether the solve may take room from an area: a grid cell inside its
# rectangle (or fitted for equal aspect) whose decorations can all move.
_room_flexible(a::_RoomArea) = (a.managed || a.aspect) && !a.frozen && a.ref !== nothing

# Room per side of every grid area and the final domains. A side with
# requests, or with axis labels facing another cell, takes
# `need - allowance`: the allowance is the gap to the
# neighbouring cells minus what they need on the facing side; when they
# take room there too (that would leave less than half the gap), the two
# split what they need beyond the gap in proportion to their spans. Areas with
# the same grid edge get the same room (rows keep a common top and bottom,
# columns a common left and right). In a grid whose rectangles form column
# and row bands (D17, `_room_bands`), the room of every band edge is taken
# from all bands alike, in proportion to their spans: the plot areas stay
# equal and aligned, spanning cells span the solved bands, and the grid gives
# up at most `_ROOM_MAX_SHARE` of its spans. Otherwise an area gives up its
# own room, at most `_ROOM_MAX_SHARE` of its grid cell. An equal-aspect cell
# gets its solved slot (`plan.memo[:aspect_slots]`), which the fit centres
# its plot box in; a domain the user set keeps that side.
function _room_solve!(plan::_RoomPlan)
	by_side = _room_by_side(plan)
	need = _room_needs(plan, by_side)
	group = Dict{Tuple{Symbol, Float64}, Float64}()
	for key in plan.area_order
		a = plan.areas[key]
		_room_flexible(a) || continue
		for side in _ROOM_SIDES
			# A side with requests, or with axis labels that may not fit in
			# the gap to the neighbour (Z71: a y title between two cells).
			(haskey(by_side, (key, side)) || a.own[side] > 0) || continue
			nb = _room_neighbour(plan, a, side)
			if nb === nothing
				# D17: the bars of an equal-aspect grid cell at the right paper
				# edge sit beside its box, and what the margin cannot hold is
				# taken at the band edge, so every column gives it up alike
				# (`_fin_fit_cells` takes from the slot only what is left);
				# else the fit took it from the last column alone (an :ieee
				# 1 x 2 grid of labelled fields: a 17 px box, given up, and
				# laid out on alternate rounds by the fit and the solve).
				if side === :right && a.aspect && a.grid && a.own[:right] > 0
					room = a.own[:right] - _fin_right_allowance(plan.layout, plan.accs, a.ref, plan.ctx.grid, plan.Wp, plan.Hp)
					if room > 0
						g = (side, round(_room_edge(a.ref, side); digits = 9))
						group[g] = max(get(group, g, 0.0), room)
					end
				end
				continue
			end
			opposite = _ROOM_OPPOSITE[side]
			gap = nb.gap * _room_px(plan, side)
			facing = maximum(need[(k, opposite)] for k in nb.keys)
			movers = all(k -> _room_flexible(plan.areas[k]), nb.keys)
			if haskey(by_side, (key, side))
				shares = movers && all(k -> haskey(by_side, (k, opposite)), nb.keys)
				# `_ROOM_GAP` is kept between the last decoration and what the
				# neighbour draws on the facing side.
				allowance = shares ? max(gap - facing - _ROOM_GAP, gap / 2) : max(gap - facing - _ROOM_GAP, 0.0)
				room = need[(key, side)] - allowance
			else
				# Labels only. A neighbour taking room for requests on the
				# facing side already leaves these labels their px (its
				# allowance subtracts them); two label sides split the gap.
				# An equal-aspect cell counts from its grid slot like any
				# other (D17): the room rescales every column alike, and the
				# fit centres its box in the solved slot, so the solve does
				# not depend on where the fit drew it.
				allowance = if movers && all(k -> haskey(by_side, (k, opposite)), nb.keys)
					gap - _ROOM_GAP
				elseif movers
					max(gap - facing - _ROOM_GAP, (gap - _ROOM_GAP) / 2)
				else
					max(gap - facing - _ROOM_GAP, 0.0)
				end
				# Room only when the unpadded estimate overflows: labels a
				# pixel or two inside the pad leave their cell alone.
				a.own[side] - allowance > 0 || continue
				room = need[(key, side)] - allowance
			end
			room > 0 || continue
			g = (side, round(_room_edge(a.ref, side); digits = 9))
			group[g] = max(get(group, g, 0.0), room)
		end
	end
	_room_equalize_coloraxis!(plan, group)
	# D17: the room is taken per column gap and row gap of the grid, and the
	# plot spans of all columns (rows) give it up in proportion to their grid
	# spans, so the cells of a regular grid stay equal and aligned.
	compress = get(plan.memo, :compress, nothing)
	# L11 (V2): in a grid of equal-aspect cells only, the gaps between the
	# bands close to what their decorations need.
	collapse = _room_collapse(plan)
	xb = _room_bands(plan, 1)
	yb = _room_bands(plan, 2)
	# Rows only: closing the gaps between columns moved a 1 x 3 row of
	# height-limited maps (chama_a5) off centre past its shared bar.
	xbands = _room_band_solve(plan, xb, group, :left, :right, plan.Wp,
		compress === nothing ? nothing : compress.x)
	ybands = _room_band_solve(plan, yb, group, :bottom, :top, plan.Hp,
		compress === nothing ? nothing : compress.y;
		gapneed = collapse ? _room_gap_needs(plan, need, yb, :bottom, :top, 2) : nothing,
		outer = collapse ? _room_outer_needs(plan, need, yb, :bottom, :top, 2; by_side = by_side) : (0.0, 0.0))
	slots = Dict{Symbol, _RoomBox}()
	plan.memo[:aspect_slots] = slots
	for key in plan.area_order
		a = plan.areas[key]
		for side in _ROOM_SIDES
			a.room[side] = 0.0
			a.writable[side] = false
		end
		a.aspect || (a.final = a.current)
		_room_flexible(a) || continue
		for side in _ROOM_SIDES
			a.room[side] = get(group, (side, round(_room_edge(a.ref, side); digits = 9)), 0.0)
		end
		for (s1, s2, span) in ((:left, :right, (a.ref[1][2] - a.ref[1][1]) * plan.Wp),
				(:bottom, :top, (a.ref[2][2] - a.ref[2][1]) * plan.Hp))
			total = a.room[s1] + a.room[s2]
			limit = _ROOM_MAX_SHARE * span
			if total > limit
				a.room[s1] *= limit / total
				a.room[s2] *= limit / total
			end
		end
		solved = Dict{Symbol, Float64}()
		scene = occursin(r"^scene\d*$", String(key))
		for side in _ROOM_SIDES
			bands = side === :left || side === :right ? xbands : ybands
			edge = bands === nothing ? nothing : _room_band_edge(bands, a.ref, side;
				outer = scene && !_room_scene_owns(plan, by_side, key, side))
			sign = side === :left || side === :bottom ? 1.0 : -1.0
			solved[side] = edge === nothing ? _room_edge(a.ref, side) + sign * a.room[side] / _room_px(plan, side) : edge
		end
		if a.aspect
			# The slot the fit centres the plot box (and its bars) in.
			slots[key] = ((solved[:left], solved[:right]), (solved[:bottom], solved[:top]))
			continue
		end
		a.managed || continue
		edges = Dict{Symbol, Float64}()
		recorded = _room_recorded(plan, a)
		# Every domain the solve writes is recorded (`_room_record_write!`):
		# with a record kept, a shrunk side of a domain that is not the
		# recorded one was set by someone else, and a decoration of ours
		# against it is no evidence that the shrink is ours (sm2-10: a
		# `relayout!(sf; yaxis2_domain = [0.2, 0.8])` went back to [0, 1]
		# on the next `title!` of that cell). Without a record to read (a
		# `meta` of the user's that is not a mapping), the evidence decides.
		theirs = !recorded && _room_record_kept(plan.layout)
		for side in _ROOM_SIDES
			ref_edge = _room_edge(a.ref, side)
			cur_edge = _room_edge(a.current, side)
			a.writable[side] = abs(cur_edge - ref_edge) <= 1e-9 || recorded ||
				(!theirs && (_room_evidence(plan, a, side) || _room_label_evidence(plan, a, side)))
			edges[side] = a.writable[side] ? solved[side] : cur_edge
		end
		# A domain the user set never inverts.
		(edges[:left] < edges[:right] && edges[:bottom] < edges[:top]) || continue
		final = ((edges[:left], edges[:right]), (edges[:bottom], edges[:top]))
		# Within `_FIN_SNAP_PX` of what is drawn: kept (see `_fin_snap_close`).
		(_fin_snap_close(final[1], a.current[1], plan.Wp) && _fin_snap_close(final[2], a.current[2], plan.Hp)) &&
			(final = a.current)
		a.final = final
	end
	return plan
end

# Px below which a domain the fit or the room solve computes is taken as the
# one drawn: far below what a renderer resolves (0.3 device px at scale 3),
# and above the residue the coupled fit and solve leave after
# `_FIN_FIT_ROUNDS` passes. That residue grows with the figure: 0.008 px for
# block_diagram, 0.074 px for an equal-aspect field between two line cells
# of a 2400 px figure (layout-fuzz-10, seed 1218) after a margin of 67 px
# was given back.
const _FIN_SNAP_PX = 0.1

# Whether paper spans `a` and `b` differ by at most `_FIN_SNAP_PX` px at
# either end over a plot region of `px` px.
_fin_snap_close(a, b, px::Float64) =
	abs(a[1] - b[1]) * px <= _FIN_SNAP_PX && abs(a[2] - b[2]) * px <= _FIN_SNAP_PX

# D17: the column (`axis = 1`) or row (`axis = 2`) bands of the subplot grid:
# the distinct low and high edges of the grid rectangles (paper, rounded to
# 1e-9 like the room groups), interleaved `lo[1] < hi[1] <= lo[2] < hi[2] ...`.
# A spanning cell starts at one band and ends at another. `nothing` when the
# rectangles do not form bands (a spec with paddings) or the figure is no
# grid: each area then gives up its own room. O(cells log cells).
function _room_bands(plan::_RoomPlan, axis::Int)
	lo = Float64[]
	hi = Float64[]
	for key in plan.area_order
		a = plan.areas[key]
		(a.grid && a.ref !== nothing) || continue
		push!(lo, round(a.ref[axis][1]; digits = 9))
		push!(hi, round(a.ref[axis][2]; digits = 9))
	end
	isempty(lo) && return nothing
	lo = unique!(sort!(lo))
	hi = unique!(sort!(hi))
	length(lo) == length(hi) || return nothing
	for i in eachindex(lo)
		lo[i] < hi[i] || return nothing
		i < length(lo) && hi[i] > lo[i + 1] && return nothing
	end
	return (lo, hi)
end

# L11 (V2, device_geometry): whether the gaps between the bands of the grid
# close to what their decorations need. Only a grid all of whose cells are
# equal-aspect cells the fit sizes (a block of fixed-aspect boxes, as in
# matplotlib's `layout = "compressed"`), unless built with
# `compress = false`: the grid gap of a free cell is the user's spacing.
function _room_collapse(plan::_RoomPlan)
	_fin_compress_grid(plan.layout) || return false
	found = false
	for key in plan.area_order
		a = plan.areas[key]
		(a.grid && a.ref !== nothing) || continue
		a.aspect || return false
		found = true
	end
	return found
end

# Px the decorations across each gap between bands i and i + 1 of
# `bands` need (`need`, `_room_needs`: labels and requests of each side),
# plus `_ROOM_GAP` between them; `nothing` without bands.
function _room_gap_needs(plan::_RoomPlan, need, bands, lo_side::Symbol, hi_side::Symbol, axis::Int)
	bands === nothing && return nothing
	lo, hi = bands
	n = length(lo)
	toward_next = zeros(n)
	toward_previous = zeros(n)
	for key in plan.area_order
		a = plan.areas[key]
		(a.grid && a.ref !== nothing) || continue
		e = round(a.ref[axis][2]; digits = 9)
		i = searchsortedfirst(hi, e)
		i <= n && hi[i] == e && (toward_next[i] = max(toward_next[i], need[(key, hi_side)]))
		e = round(a.ref[axis][1]; digits = 9)
		j = searchsortedfirst(lo, e)
		j <= n && lo[j] == e && (toward_previous[j] = max(toward_previous[j], need[(key, lo_side)]))
	end
	return [toward_next[i] + toward_previous[i + 1] + _ROOM_GAP for i in 1:(n - 1)]
end

# Px the decorations of the outermost bands take inside the plot region at
# its two ends (`(lo end, hi end)`): what their sides need (`need`,
# `_room_needs`: labels and requests) less what the margin estimate holds
# beyond the base margin (plotly's automargin push, the room engine's edge
# needs). A compressed block is centred with them (`_room_band_solve`), so
# the blank left beyond the decorations is the same at both ends. A side
# whose outermost decoration is its axis labels (no request beyond them,
# `by_side`) counts them as drawn, without the `_ROOM_LABEL_PAD` kept
# between labels and a next decoration: that pad at the labelled end only
# put the block that much off centre (V2: 4 px once the D24 axis-title
# model matched the drawn title).
function _room_outer_needs(plan::_RoomPlan, need, bands, lo_side::Symbol, hi_side::Symbol, axis::Int;
		by_side = nothing)
	bands === nothing && return (0.0, 0.0)
	lo, hi = bands
	inside_lo = 0.0
	inside_hi = 0.0
	function drawn(key, side)
		px = need[(key, side)]
		labelled_last = plan.areas[key].own[side] > 0 &&
			(by_side === nothing || isempty(get(by_side, (key, side), ())))
		return labelled_last ? px - _ROOM_LABEL_PAD : px
	end
	for key in plan.area_order
		a = plan.areas[key]
		(a.grid && a.ref !== nothing) || continue
		round(a.ref[axis][1]; digits = 9) == lo[1] && (inside_lo = max(inside_lo, drawn(key, lo_side)))
		round(a.ref[axis][2]; digits = 9) == hi[end] && (inside_hi = max(inside_hi, drawn(key, hi_side)))
	end
	# The base margin is the one before the room engine raised it
	# (`_ROOM_MARGIN_KEY`): a decoration the raise holds is centred as one
	# inside the region, so the block stays where it was once the margin is
	# raised for it (B1/B2: a panel label's 4 -> 10 px raise moved the block,
	# which then gave the raise back, on every round).
	base = _fin_margins_base(plan.layout)
	record = _room_margin_record(plan.layout)
	function margin(side)
		letter = Symbol(String(side)[1])
		b = getfield(base, letter)
		rec = get(record, letter, nothing)
		rec !== nothing && abs(b - rec[2]) <= 0.5 && (b = rec[1])
		return getfield(plan.margins, letter) - b
	end
	return (max(0.0, inside_lo - max(0.0, margin(lo_side))), max(0.0, inside_hi - max(0.0, margin(hi_side))))
end

# The band edges after the solve: `(lo, hi, new_lo, new_hi)` with each band
# edge moved in by the room its group needs (`group[(side, edge)]`, px) and
# the band spans scaled alike for the total (column widths and row heights
# keep their ratios); the gaps between bands keep their grid width plus the
# room taken there. The total is capped at `_ROOM_MAX_SHARE` of the spans.
# `compress` (L11, px per band or `nothing`): blank space every cell of a
# band leaves, removed from that band's span; the bands are then centred in
# what that frees. `gapneed` (L11, px per gap between bands i and i + 1, or
# `nothing`): what the decorations facing each other across that gap need
# (`_room_gap_needs`); a gap wider than that closes to it and the bands
# take what it frees, in proportion to their spans (a grid of equal-aspect
# cells only, `_room_collapse`: the fit then grows the boxes or leaves the
# blank that `compress` removes).
function _room_band_solve(plan::_RoomPlan, bands, group, lo_side::Symbol, hi_side::Symbol, px::Float64,
		compress = nothing; gapneed = nothing, outer::Tuple{Float64, Float64} = (0.0, 0.0))
	bands === nothing && return nothing
	lo, hi = bands
	n = length(lo)
	take_lo = [get(group, (lo_side, lo[i]), 0.0) / px for i in 1:n]
	take_hi = [get(group, (hi_side, hi[i]), 0.0) / px for i in 1:n]
	total = sum(hi[i] - lo[i] for i in 1:n)
	taken = sum(take_lo) + sum(take_hi)
	limit = _ROOM_MAX_SHARE * total
	if taken > limit
		take_lo .*= limit / taken
		take_hi .*= limit / taken
		taken = limit
	end
	scale = (total - taken) / total
	spans = [(hi[i] - lo[i]) * scale for i in 1:n]
	# Paper distance between the plot spans of bands i and i + 1, where a
	# gap closed (`nothing`: the grid gap plus the room taken on each side).
	inner = Union{Nothing, Float64}[nothing for _ in 1:(n - 1)]
	if gapneed !== nothing && length(gapneed) == n - 1
		closed = 0.0
		for i in 1:(n - 1)
			have = take_hi[i] + (lo[i + 1] - hi[i]) + take_lo[i + 1]
			want = gapneed[i] / px
			if have > want
				closed += have - want
				inner[i] = want
			end
		end
		if closed > 0
			grow = (sum(spans) + closed) / sum(spans)
			spans .*= grow
		end
	end
	freed = 0.0
	if compress !== nothing && length(compress) == n
		for i in 1:n
			cut = clamp(compress[i] / px, 0.0, max(spans[i] - 1 / px, 0.0))
			spans[i] -= cut
			freed += cut
		end
	end
	new_lo = similar(lo)
	new_hi = similar(hi)
	out_lo = similar(lo)
	out_hi = similar(hi)
	# Centred in what the compression frees; a block whose gaps closed is
	# centred with the decorations its outer bands take inside the plot
	# region (`outer`, px), within what is freed.
	x = lo[1] + clamp(freed / 2 + (outer[1] - outer[2]) / (2 * px), 0.0, freed)
	for i in 1:n
		if i == 1 || inner[i - 1] === nothing
			out_lo[i] = x
			x += take_lo[i]
		end
		new_lo[i] = x
		x += spans[i]
		new_hi[i] = x
		if i < n && inner[i] !== nothing
			# A closed gap: each slot keeps the room taken on its side within
			# the distance to the next band.
			d = inner[i]
			share = take_hi[i] + take_lo[i + 1] > 0 ? take_hi[i] / (take_hi[i] + take_lo[i + 1]) : 0.5
			mine = min(take_hi[i], d * share)
			out_hi[i] = x + mine
			x += d
			out_lo[i + 1] = x - min(take_lo[i + 1], d - mine)
			continue
		end
		x += take_hi[i]
		out_hi[i] = x
		i < n && (x += lo[i + 1] - hi[i])
	end
	# No rounding drift at the far edge.
	if freed == 0
		new_hi[n] = hi[n] - take_hi[n]
		out_hi[n] = hi[n]
	end
	# `out_lo`/`out_hi`: the band's slot, the room taken at its edges included.
	return (lo, hi, new_lo, new_hi, out_lo, out_hi)
end

# The solved paper edge on `side` of a grid rectangle `ref`, or `nothing`
# when its edge is not a band edge; with `outer`, the edge of the band's slot
# (the room taken there included).
function _room_band_edge(bands, ref::_RoomBox, side::Symbol; outer::Bool = false)
	lo, hi, new_lo, new_hi, out_lo, out_hi = bands
	if side === :left || side === :bottom
		i = searchsortedfirst(lo, round(_room_edge(ref, side); digits = 9))
		return i <= length(lo) && lo[i] == round(_room_edge(ref, side); digits = 9) ? (outer ? out_lo : new_lo)[i] : nothing
	end
	i = searchsortedfirst(hi, round(_room_edge(ref, side); digits = 9))
	return i <= length(hi) && hi[i] == round(_room_edge(ref, side); digits = 9) ? (outer ? out_hi : new_hi)[i] : nothing
end

# L2: a 3-D scene draws its axes, ticks and titles inside its domain, so it
# takes the whole slot of its row and column; only on a side where it asks
# for room itself (its bar, a panel title, the bar of a colour axis it
# shares) does it end at the band edge like the plot areas there.
function _room_scene_owns(plan::_RoomPlan, by_side, key::Symbol, side::Symbol)
	haskey(by_side, (key, side)) && return true
	for entry in values(plan.bar_items)
		(hasproperty(entry, :edge_areas) && !entry.keep_default) || continue
		entry.side === side && key in entry.areas && return true
	end
	return false
end

# Q18: a colour axis shared by several plot areas has its bar beyond the
# union of them, and only the areas at that edge give up room for it; where
# that room is taken inside the grid (the bar sits in a gap before the next
# cell) the other areas of the axis give up the same, so cells showing one
# colour scale are drawn alike (two identical scene cells differed by the
# bar's width). A bar that goes to the margin takes nothing from any area.
function _room_equalize_coloraxis!(plan::_RoomPlan, group::Dict{Tuple{Symbol, Float64}, Float64})
	for entry in values(plan.bar_items)
		(hasproperty(entry, :edge_areas) && !entry.keep_default) || continue
		side = entry.side
		edge_key(k) = (side, round(_room_edge(plan.areas[k].ref, side); digits = 9))
		room = 0.0
		for k in entry.edge_areas
			plan.areas[k].ref === nothing && continue
			room = max(room, get(group, edge_key(k), 0.0))
		end
		room > 0 || continue
		for k in entry.areas
			k in entry.edge_areas && continue
			a = plan.areas[k]
			_room_flexible(a) || continue
			group[edge_key(k)] = max(get(group, edge_key(k), 0.0), room)
		end
	end
	return group
end

# The slot of every request: edge of the area's final domain, offset past
# its axis labels and the decorations nearer the axes; figure-level
# decorations go outside every area touching that paper edge.
function _room_assign_slots!(plan::_RoomPlan)
	by_side = _room_by_side(plan)
	empty!(plan.slots)
	for ((key, side), list) in by_side
		key === :figure && continue
		a = plan.areas[key]
		edge = _room_edge(a.final, side)
		release = a.managed && !a.writable[side] &&
			abs(_room_edge(a.current, side) - _room_edge(a.ref, side)) > 1e-9
		offset = _room_label_px(a.own[side]) + _ROOM_GAP
		for request in list
			push!(get!(Vector{Any}, plan.slots, (request.owner, request.key)), (area = key, side = side,
				px = request.px, edge = edge, offset = offset, domain_x = a.final[1], domain_y = a.final[2],
				release = release))
			offset += request.px + _ROOM_GAP
		end
	end
	need = _room_needs(plan, by_side)
	for side in _ROOM_SIDES
		list = get(by_side, (:figure, side), nothing)
		list === nothing && continue
		paper = side === :right || side === :top ? 1.0 : 0.0
		offset = 0.0
		for key in plan.area_order
			a = plan.areas[key]
			_room_neighbour(plan, a, side) === nothing || continue
			inside = abs(_room_edge(a.final, side) - paper) * _room_px(plan, side)
			offset = max(offset, need[(key, side)] - inside)
		end
		offset += _ROOM_GAP
		for request in list
			push!(get!(Vector{Any}, plan.slots, (request.owner, request.key)), (area = :figure, side = side,
				px = request.px, edge = paper, offset = offset, domain_x = (0.0, 1.0), domain_y = (0.0, 1.0),
				release = false))
			offset += request.px + _ROOM_GAP
		end
	end
	return plan
end

# Px of the titles and labels that end the stack `list` of one side: annotations, for
# which plotly.js pushes no margin.
function _room_note_tail(list)
	px = 0.0
	for request in Iterators.reverse(list)
		note = !request.margin_pushed && (request.owner === :colorbar ? endswith(request.key, _ROOM_VBAR_TITLE) :
			!occursin(r"^(?:figure_)?legend:", request.key))
		note || break
		px += request.px + _ROOM_GAP
	end
	return px
end

# Px each paper edge needs beyond the plot region for the decorations of
# the areas at that edge (what plotly's automargin, or
# `_room_margin_updates!`, gives them), without the pad `_room_grow_margins` adds
# as plotly.js does to its pushes: `_room_margin_updates!` gives a title or label at
# the end `_ROOM_GAP` instead, and counted with the pad, the plot was planned 8 px too
# low and a label under a flat one drawn past the page.
function _room_edge_needs(plan::_RoomPlan)
	by_side = _room_by_side(plan)
	need = _room_needs(plan, by_side)
	out = Dict{Symbol, Float64}(side => 0.0 for side in _ROOM_SIDES)
	pushed = copy(out)
	for key in plan.area_order, side in _ROOM_SIDES
		haskey(by_side, (key, side)) || continue
		a = plan.areas[key]
		_room_neighbour(plan, a, side) === nothing || continue
		paper = side === :right || side === :top ? 1.0 : 0.0
		inside = abs(_room_edge(a.final, side) - paper) * _room_px(plan, side)
		px = need[(key, side)] - inside
		out[side] = max(out[side], px)
		pushed[side] = max(pushed[side], px - _room_note_tail(by_side[(key, side)]))
	end
	for side in _ROOM_SIDES
		list = get(by_side, (:figure, side), nothing)
		list === nothing && continue
		px, tail = sum(r.px + _ROOM_GAP for r in list), _room_note_tail(list)
		tail < px && (pushed[side] = out[side] + px - tail)
		out[side] += px
	end
	pad = _fin_automargin_pad(plan.layout)
	for side in _ROOM_SIDES
		out[side] > 0 && (out[side] = max(out[side] - max(pad - _ROOM_GAP, 0.0), pushed[side], eps()))
	end
	# A push at an edge where a legend or title referenced to the container keeps
	# its strip is drawn inside that strip (`_fin_margins`), unless that legend or
	# title is one of the figure's requests there (stacked on the captions).
	reserve = _fin_reserve(plan.ctx, plan.W, plan.H, plan.Wp)
	for side in _ROOM_SIDES
		R = getfield(reserve, Symbol(String(side)[1]))
		(R > 0 && out[side] > 0) || continue
		list = get(by_side, (:figure, side), nothing)
		(list !== nothing && any(r -> startswith(r.key, "figure_legend:") || r.key == "figure_title", list)) && continue
		out[side] += R
	end
	return out
end

# Margins grown by the px `push` the paper edges need (`_fin_margins` rule),
# as far as the plot of the `W` x `H` px figure keeps its least size beside
# the margins of `layout`: the margins the room engine writes are capped so
# (`_fin_cap_margin_sum!`), and a plan that counted more planned for a plot
# shorter than the one drawn (a hairline equal-aspect field over a bottom
# colorbar was fitted at one margin and not at the margin that fit wrote,
# which then gave it back: the two states alternated within every finalize).
# Not `capped` while the size of a figure is searched (`_fin_free_size`): a
# size at which the decorations leave no plot does not hold.
function _room_grow_margins(margins, push, layout::Layout, W::Float64, H::Float64; capped::Bool = true)
	pad = _fin_automargin_pad(layout)
	grow(m, p) = p <= 0 ? m : max(m, p + pad)
	grown = Dict{Symbol, Float64}(:l => grow(margins.l, get(push, :left, 0.0)), :r => grow(margins.r, get(push, :right, 0.0)),
		:t => grow(margins.t, get(push, :top, 0.0)), :b => grow(margins.b, get(push, :bottom, 0.0)))
	capped || return (l = grown[:l], r = grown[:r], t = grown[:t], b = grown[:b])
	# `_fin_cap_margin_sum!`'s rule: what was grown past the margins of the
	# layout gives way in proportion, the layout's margins stay.
	base = _fin_margins_base(layout)
	for (a, b, extent, floor_key) in ((:l, :r, W, :minreducedwidth), (:t, :b, H, :minreducedheight))
		least = get(layout.fields, floor_key, nothing)
		least = _fin_isfinite_real(least) && least > 0 ? Float64(least) : _FIN_MIN_PLOT_PX
		limit = extent - min(least, extent / 2)
		ba, bb = min(grown[a], getfield(base, a)), min(grown[b], getfield(base, b))
		ba + bb <= extent - 2 && (limit = max(limit, ba + bb))
		excess = grown[a] + grown[b] - limit
		qa, qb = grown[a] - ba, grown[b] - bb
		(excess > 0 && qa + qb > 0) || continue
		share = min(excess / (qa + qb), 1.0)
		grown[a] -= qa * share
		grown[b] -= qb * share
	end
	return (l = grown[:l], r = grown[:r], t = grown[:t], b = grown[:b])
end

function _room_new_plan(ctx::_FinContext, accs, bars, W::Float64, H::Float64, margins, aspect, skip)
	layout = ctx.p.layout
	return _RoomPlan(ctx, ctx.p, layout, accs, W, H, max(W - margins.l - margins.r, 1.0),
		max(H - margins.t - margins.b, 1.0), _fin_font_size(layout), margins, Dict{Symbol, _RoomArea}(),
		Symbol[], _RoomRequest[], Dict{Tuple{Symbol, String}, Vector{Any}}(), Dict{Symbol, Any}(), nothing,
		bars, aspect, skip, Dict{String, Any}(), Set{Tuple{Symbol, Symbol}}(),
		Tuple{_FinBar, Dict{Symbol, Any}}[], false, Dict{Symbol, Any}())
end

# The plan of a figure W x H (`aspect`: x axis => y axis of the equal-aspect
# cells the fit handles): areas, the requests of every owner, solve. Built
# again with the margins grown by what the paper edges need, so px offsets
# convert to paper fractions with the plot size plotly will use. A figure
# without requests is not solved (nothing changes).
function _room_build(ctx::_FinContext, accs, bars, W::Float64, H::Float64, aspect::Dict{Symbol, Symbol};
		compress = nothing, fits = nothing, domains = nothing)
	layout = ctx.p.layout
	margins = _fin_margins(layout, accs, W, H,
		domains === nothing ? Dict{Symbol, NTuple{2, Float64}}() : domains, Any[]; reserve = _fin_reserve_of(ctx, W, H))
	skip = Set{Int}()
	for (xkey, ykey) in aspect, item in _fin_hug_items(ctx, layout, bars[1], xkey, ykey)
		push!(skip, item.index)
	end
	# The equal-aspect cells of a grid are fitted in their solved slots.
	grid_aspect = !isempty(aspect) && layout.subplots.rows * layout.subplots.cols > 1
	plan = nothing
	for pass in 1:2
		plan = _room_new_plan(ctx, accs, bars, W, H, margins, aspect, skip)
		compress === nothing || (plan.memo[:compress] = compress)
		domains === nothing || (plan.memo[_ROOM_SOLVED_DOMAINS] = domains)
		_room_collect_areas!(plan)
		_room_set_refs!(plan)
		_room_vacated!(plan)
		for owner in _ROOM_OWNERS
			_room_requests!(plan, Val(owner))
		end
		_room_share_vbar_titles!(plan)
		(!grid_aspect && isempty(plan.requests) && isempty(plan.vacated) && !_room_labels_overflow(plan) &&
			!any(a -> a.managed && _room_recorded(plan, a), values(plan.areas))) && return plan
		for _ in 1:6
			_room_solve!(plan)
			_room_assign_slots!(plan)
			frozen = _room_freeze!(plan)
			(_room_sized_labels!(plan) || frozen) || break
		end
		pass == 2 && break
		fits === nothing || _fin_fits_to_areas!(plan, fits)
		grown = _room_grow_margins(margins, _room_edge_needs(plan), layout, W, H; capped = !_fin_sizing(ctx))
		grown == margins && break
		margins = grown
	end
	return plan
end

"""
	_room_plan(fig; size = nothing) -> _RoomPlan

Measure and solve the room of `fig` without writing anything (introspection
for tests): `plan.requests`, `_room_slot(plan, owner, key)`,
`_room_domain(plan, area)`. `size` is the figure size (px) to plan for.
"""
function _room_plan(fig; size = nothing)
	ctx = _fin_context(fig, nothing, size, false)
	accs = _fin_collect_axes(ctx.p)
	bars = _fin_collect_bars(ctx.p, ctx.insets)
	W, H = _fin_figure_size(ctx, ctx.p.layout)
	plan, _ = _fin_plan_and_fit(ctx, accs, bars, W, H)
	return plan
end


# Queue the domain writes of the managed areas whose final domains differ.
function _room_write_domains!(plan::_RoomPlan)
	for key in plan.area_order
		a = plan.areas[key]
		(a.managed && !a.frozen) || continue
		a.final == a.current && continue
		if a.kind === :xy
			for (axis, fin) in ((a.key, a.final[1]), (a.ykey, a.final[2]))
				_fin_layout_value_changed(_layout_axis_domain(plan.layout, axis), fin) || continue
				plan.updates[Symbol(axis, :_domain)] = [fin[1], fin[2]]
			end
		elseif _domain_cell(a.key) !== nothing
			_room_write_cell_domain!(plan, a)
		else
			dom = _layout_subplot_domain(plan.layout, a.key)
			for (i, letter) in ((1, "x"), (2, "y"))
				fin = a.final[i]
				current = dom === nothing ? nothing : dom[i]
				_fin_layout_value_changed(current, fin) || continue
				plan.updates[Symbol(a.key, :_domain_, letter)] = [fin[1], fin[2]]
			end
		end
	end
	_room_record_write!(plan) && (plan.wrote = true)
	return plan
end

# Moves the domain cell `a` to `a.final`: the domain of its traces and the one
# the grid gives a trace added to it (`grid_ref`). A staged figure shares its
# grid object with the live one, so the grid is replaced, never changed.
function _room_write_cell_domain!(plan::_RoomPlan, a::_RoomArea)
	domain() = attr(x = collect(a.final[1]), y = collect(a.final[2]))
	for index in _room_cell_traces(plan, a)
		_fin_restyle!(plan.ctx, index, Dict{Symbol, Any}(:domain => domain()))
	end
	layout = plan.layout
	row, col = _domain_cell(a.key)
	grid_ref = copy(layout.subplots.grid_ref)
	grid_ref[row, col] = map(grid_ref[row, col]) do ref
		kwargs = copy(ref.trace_kwargs.fields)
		kwargs[:domain] = domain()
		PlotlyBase.SubplotRef(ref.subplot_kind, ref.layout_keys, PlotlyBase.PlotlyAttribute(kwargs))
	end
	layout.subplots = _rebuild_subplots(layout.subplots; grid_ref = grid_ref)
	plan.wrote = true
	return plan
end

# The margins the labels outside a pie need that is no grid cell (`_fin_pie_overhang`;
# a cell gives them room of its own), below the figure title at the top. A larger
# margin leaves a smaller pie with more labels outside, so the need is found from the
# margins without it, whatever an earlier pass raised: side letter => px.
function _fin_pie_margin_needs(plan::_RoomPlan)
	layout, p = plan.layout, plan.p
	needs = Dict{Symbol, Float64}()
	pies = [t for t in p.data if t isa GenericTrace && string(get(t.fields, :type, "")) == "pie"]
	(isempty(pies) || layout.subplots.rows * layout.subplots.cols > 1) && return needs
	owned, noted = _room_owned_margins(layout), get(plan.memo, :margin_need, Dict{Symbol, Float64}())
	margin = Dict(letter => max(get(owned, letter, Float64(getfield(plan.margins, letter))), get(noted, letter, 0.0))
		for letter in (:l, :r, :t, :b))
	lookup(key) = get(layout.fields, key, nothing)
	title = _tight_title_height(lookup(:title), lookup, _tight_root_font_size(lookup))
	for _ in 1:_FIN_FIT_ROUNDS
		w = max(plan.W - margin[:l] - margin[:r], 1.0)
		h = max(plan.H - margin[:t] - margin[:b], 1.0)
		grew = false
		for trace in pies
			box = something(_fin_trace_box(p, trace, nothing), ((0.0, 1.0), (0.0, 1.0)))
			over = _fin_pie_overhang(trace, w * (box[1][2] - box[1][1]), h * (box[2][2] - box[2][1]), plan.font)
			over.top > 0 && title > 0 && (over = merge(over, (top = over.top + ceil(title) + 4,)))
			inside = (left = box[1][1] * w, right = (1 - box[1][2]) * w, top = (1 - box[2][2]) * h, bottom = box[2][1] * h)
			for (side, px) in pairs(over)
				letter = Symbol(String(side)[1])
				need = min(px - getfield(inside, side), _TIGHT_MAX_MARGIN_FRACTION * (letter in (:l, :r) ? plan.W : plan.H))
				(px > 0 && need > get(needs, letter, 0.0)) || continue
				needs[letter] = need
				grew |= need > margin[letter] + 0.5
				margin[letter] = max(margin[letter], need)
			end
		end
		grew || break
	end
	return needs
end

# Raise `layout.margin` where a decoration plotly does not push the margin
# for (`margin_pushed = false`) reaches past the paper edge; a margin already
# large enough (the user's, or one this pass raises) is kept.
function _room_margin_updates!(plan::_RoomPlan)
	widths = get(plan.memo, :offset_width, ())
	(any(r -> !r.margin_pushed, plan.requests) || !isempty(widths)) || return plan
	base = _fin_margins_base(plan.layout)
	need = Dict{Symbol, Float64}()
	for (key, side, width) in widths
		area = plan.areas[key]
		_room_neighbour(plan, area, side) === nothing || continue
		inside = abs(_room_edge(area.final, side) - (side === :right ? 1.0 : 0.0)) * _room_px(plan, side)
		need[side] = max(get(need, side, 0.0), width - inside)
	end
	for request in plan.requests
		request.margin_pushed && continue
		for slot in _room_slots(plan, request.owner, request.key)
			(slot.area === request.area && slot.side === request.side) || continue
			if slot.area !== :figure
				_room_neighbour(plan, plan.areas[slot.area], slot.side) === nothing || continue
			end
			paper = slot.side in (:right, :top) ? 1.0 : 0.0
			inside = abs(slot.edge - paper) * _room_px(plan, slot.side)
			need[slot.side] = max(get(need, slot.side, 0.0), slot.offset + slot.px + _ROOM_GAP - inside)
		end
	end
	for (side, px) in need
		letter = Symbol(String(side)[1])
		key = Symbol(:margin_, letter)
		_room_note_margin!(plan, letter, px)
		current = _cmn_mapping_get(get(plan.layout.fields, :margin, nothing), letter)
		have = _fin_isfinite_real(current) ? Float64(current) : getfield(base, letter)
		queued = get(plan.updates, key, nothing)
		_fin_isfinite_real(queued) && (have = max(have, Float64(queued)))
		px > have + 0.5 && (plan.updates[key] = ceil(px))
	end
	return plan
end

# Margins the room engine raised are given back when what needed them goes
# (cbar-01: a grid cell's bar moved from the right to the bottom; margin-01:
# an outside legend moved inside), as a `Plot`'s automargin gives them back.
# `layout.meta` records them (`_ROOM_MARGIN_KEY`: side letter => [base,
# value]: the pass raised `margin.<letter>` from `base`, the user's or the
# style's, to `value`). While the margin still holds `value`, a pass that
# needs less lowers it, never below `base`; a margin someone else changed
# is theirs, and its entry goes.
const _ROOM_MARGIN_KEY = Symbol("plotlysupply:margin")

function _room_margin_record(layout::Layout)
	raw = _fin_meta_get(layout, _ROOM_MARGIN_KEY)
	out = Dict{Symbol, NTuple{2, Float64}}()
	raw isa AbstractDict || return out
	for (k, v) in raw
		letter = Symbol(k)
		letter in (:l, :r, :t, :b) || continue
		(v isa AbstractVector && length(v) == 2 && all(_fin_isfinite_real, v)) || continue
		out[letter] = (Float64(v[1]), Float64(v[2]))
	end
	return out
end

# The px of `margin.<letter>` before the room engine raised it: the recorded
# base while the margin still holds the recorded raise, else the margin as it
# is (the user's or the style's, or plotly's default when unset). The room a
# colorbar may take from the margin at the paper edge (`_fin_right_allowance`)
# counts from it: counted from a margin raised for that very bar, the bar kept
# the margin it had and gave back 2 px of it per pass while its cell shrank by
# as much (layout-fuzz-r2-02: an :ieee 2 x 1 grid with an equal-aspect field
# under a plain one, 69 -> 4 px over a dozen finalizes, each of which reported
# a write).
function _fin_unraised_margin(layout::Layout, letter::Symbol)
	current = _cmn_mapping_get(get(layout.fields, :margin, nothing), letter)
	have = _fin_isfinite_real(current) ? Float64(current) : getfield(_fin_margins_base(layout), letter)
	rec = get(_room_margin_record(layout), letter, nothing)
	return rec !== nothing && abs(have - rec[2]) <= 0.5 ? min(have, rec[1]) : getfield(_fin_margins_base(layout), letter)
end

# Note the px a decoration of this pass needs on a margin side (whether or
# not the margin already holds it): `_room_settle_margins!` keeps that much.
function _room_note_margin!(plan, letter::Symbol, px::Real)
	need = get!(() -> Dict{Symbol, Float64}(), plan.memo, :margin_need)
	need[letter] = max(get(need, letter, 0.0), Float64(px))
	return nothing
end

# `layout.margin` with every side the room engine raised that still holds
# the raise (`_room_owned_margins`) back at the base it was raised from, or
# `nothing` when no side holds a raise.
function _fin_unraised_margins(layout::Layout)
	owned = _room_owned_margins(layout)
	isempty(owned) && return nothing
	margin = _symbol_dict(get(layout.fields, :margin, nothing))
	for (letter, base) in owned
		margin[letter] = base
	end
	return margin
end

# Whether the size of `ctx`'s figure is being searched (`_fin_sizing!`).
_fin_sizing(ctx::_FinContext) = get(ctx.memo, :sizing, false) === true

# `f()` with the size search of `ctx`'s figure marked (`_fin_sizing`).
function _fin_sizing!(f, ctx::_FinContext)
	ctx.memo[:sizing] = true
	try
		return f()
	finally
		delete!(ctx.memo, :sizing)
	end
end

# `f()` with `layout.margin` set to `margin` (read only; the margin is put
# back after).
function _fin_with_margin(f, layout::Layout, margin)
	had = haskey(layout.fields, :margin)
	saved = get(layout.fields, :margin, nothing)
	layout.fields[:margin] = margin
	try
		return f()
	finally
		had ? (layout.fields[:margin] = saved) : delete!(layout.fields, :margin)
	end
end

# `f()` with every axis title we broke into lines on one line, as it was written (read
# only; the axes are put back after).
function _fin_with_plain_titles(f, layout::Layout)
	saved = Pair{Symbol, Any}[]
	for (name, (plain, wrapped, own_standoff)) in _fin_wrap_record(layout)
		axis = get(layout.fields, Symbol(name), nothing)
		_fin_title_text(axis) == wrapped || continue
		title = _cmn_mapping_get(axis, :title)
		title = title isa AbstractString ? Dict{Symbol, Any}() : copy(_symbol_dict(title))
		title[:text] = plain
		own_standoff || delete!(title, :standoff)
		push!(saved, Symbol(name) => axis)
		layout.fields[Symbol(name)] = merge(_symbol_dict(axis), Dict{Symbol, Any}(:title => title))
	end
	try
		return f()
	finally
		foreach(((key, axis),) -> layout.fields[key] = axis, saved)
	end
end

# The margins the room engine raised that still hold the raise (letter =>
# the base it raised them from, the user's or the style's): those
# `_fin_cap_margin_sum!` may lower.
function _room_owned_margins(layout::Layout)
	have = _fin_margins_base(layout)
	owned = Dict{Symbol, Float64}()
	for (letter, (base, previous)) in _room_margin_record(layout)
		abs(getfield(have, letter) - previous) <= 0.5 && (owned[letter] = base)
	end
	return owned
end

# The margins of `plan` (with the fits `fits`) as they are when nothing holds its top and
# bottom margins but what needs them now. `plan.margins` counts from the margins in the
# layout, a former raise of ours included: noted as needed, a raise made on a small page
# (a title in four lines) stayed for good after `figsize!`. A margin also sets the pad of
# plotly.js' pushes, so the estimate is repeated from its own result.
function _fin_unheld_margins(plan::_RoomPlan, fits)
	layout, ctx = plan.layout, plan.ctx
	bases = filter(((letter, _),) -> letter in (:t, :b), _room_owned_margins(layout))
	isempty(bases) && return plan.margins
	domains = _fin_plan_domains(plan, fits)
	reserve = _fin_reserve_of(ctx, plan.W, plan.H)
	noted = get(plan.memo, :margin_need, Dict{Symbol, Float64}())
	margin = merge(_symbol_dict(get(layout.fields, :margin, nothing)), bases)
	found = plan.margins
	for _ in 1:_FIN_MARGIN_ROUNDS
		found = _fin_with_margin(layout, margin) do
			_room_grow_margins(_fin_margins(layout, plan.accs, plan.W, plan.H, domains, Any[]; reserve = reserve),
				_room_edge_needs(plan), layout, plan.W, plan.H; capped = !_fin_sizing(ctx))
		end
		raised = Dict{Symbol, Any}(letter => max(base, ceil(getfield(found, letter) - 0.5), get(noted, letter, 0.0))
			for (letter, base) in bases)
		all(((letter, px),) -> abs(px - margin[letter]) <= 0.5, raised) && break
		margin = merge(margin, raised)
	end
	return found
end

# After every owner raised what it needs: record the raises queued in
# `plan.updates`, and lower the recorded margins nothing needs any more.
# Returns whether the record changed.
function _room_settle_margins!(plan::_RoomPlan)
	layout = plan.layout
	record = _room_margin_record(layout)
	need = get(plan.memo, :margin_need, Dict{Symbol, Float64}())
	have = _fin_margins_base(layout)
	owned, wants = Dict{Symbol, Float64}(), Dict{Symbol, Float64}()
	for (letter, (base, previous)) in record
		current = getfield(have, letter)
		abs(current - previous) <= 0.5 || continue
		owned[letter] = base
		key = Symbol(:margin_, letter)
		haskey(plan.updates, key) && continue
		want = wants[letter] = max(base, ceil(get(need, letter, 0.0)))
		want < current - 0.5 && (plan.updates[key] = _style_number(want))
	end
	# A resize can make two margins that were already raised consume the
	# whole page. Cap them together with this pass's changes before recording
	# what was actually written, so later passes can still give back the room.
	_fin_cap_margin_sum!(layout, plan.updates, plan.W, plan.H; owned, wants, need = _fin_bar_plot_needs(plan.bars[1], layout))
	new = Dict{Symbol, NTuple{2, Float64}}()
	for letter in (:l, :r, :t, :b)
		key = Symbol(:margin_, letter)
		current = getfield(have, letter)
		base = get(owned, letter, current)
		proposed = get(plan.updates, key, current)
		abs(proposed - base) > 0.5 && (new[letter] = (base, Float64(proposed)))
	end
	new == record && return false
	value = isempty(new) ? nothing : Dict{Any, Any}(letter => Float64[v[1], v[2]] for (letter, v) in new)
	return _fin_meta_set!(layout, _ROOM_MARGIN_KEY, value)
end

# ---------------------------------------------------------------------------
# Colorbars as a room owner
# ---------------------------------------------------------------------------

# The trace colorbars of an equal-aspect cell that are ours to move: drawn
# on its axes, vertical, unplaced, placed by us, or at the cell default.
function _fin_hug_items(ctx::_FinContext, layout::Layout, bars_by_area, xkey::Symbol, ykey::Symbol)
	hug = _FinBar[]
	for item in get(bars_by_area, _fin_axis_ref(xkey), _FinBar[])
		(item.slot === nothing || item.shared !== nothing) && continue
		trace = ctx.p.data[item.index]
		string(get(trace.fields, :yaxis, "y")) == _fin_axis_ref(ykey) || continue
		_fin_bar_vertical(item.bar) || continue
		cell_default = _cbar_placement(:right, _fin_domain(layout, xkey), _fin_domain(layout, ykey), _CBAR_CELL_PAD)
		(_fin_bar_unplaced(item.bar) || _fin_bar_owned(item.bar) ||
			_cbar_placement_matches(item.bar, cell_default; len = false)) || continue
		push!(hug, item)
	end
	return hug
end

_room_bar_key(item::_FinBar) = item.coloraxis !== nothing ? "coloraxis:$(item.coloraxis)" : "bar:$(item.index)"


# The math title annotation of a bar (`_cbar_find_title_annotation`), under
# the bar's own key (`_FinBar.title`): a bar of a plot area without one has
# none (vm3-06: room for the title was kept above each of three bars side by
# side, a blank band of 3 title heights).
function _fin_bar_title_annotation(p::Plot, item::_FinBar)
	item.title === nothing && return nothing
	return _cbar_find_title_annotation(p, item.title)
end

# Px a horizontal bar's title reaches above its `y` (`title_side = :top`): a
# math title annotation drawn above it, or the glyphs of a plain title (in
# plotly's colorbar box, which they overhang a little).
function _fin_hbar_above(plan, item::_FinBar)
	text = _cbar_title_text(item.bar)
	if text !== nothing
		isempty(text) && return 0.0
		title = get(item.bar, :title, nothing)
		something(_fin_string(_cmn_mapping_get(title, :side)), "top") == "top" || return 0.0
		return _FIN_HBAR_TITLE_RISE * _fin_bar_title_size(item.bar, title, plan.font)
	end
	found = _fin_bar_title_annotation(plan.p, item)
	(found === nothing || found.side !== :top) && return 0.0
	return _fin_hbar_math_title_px(plan, item, :top)
end

# Px a horizontal bar's math title annotation on `side` (:top or :bottom)
# takes across its rows, and the 4 px between it and the bar.
function _fin_hbar_math_title_px(plan, item::_FinBar, side::Symbol)
	annotation = _fin_title_annotation(plan.layout, item.title, side)
	return annotation === nothing ? 0.0 : _fin_math_title_depth(annotation, plan.font) + 4
end

# Px a vertical bar's math title (`title_side = :top`/`:bottom`: an annotation
# `yshift` px beyond the end of the bar, which spans its plot area) reaches
# past the `side` edge of the area beyond the axis' own labels there (`own`
# px; the title is beside them), 0 without one. tm-cbar-math-title-clip: no
# room was kept, and under a 4 px :ieee margin the title was drawn outside the
# figure.
function _room_vbar_title_px(plan, item::_FinBar, side::Symbol, own::Float64)
	key = item.title
	key === nothing && return 0.0
	annotation = _fin_title_annotation(plan.layout, key, side)
	annotation === nothing && return 0.0
	shift = _cmn_mapping_get(annotation, :yshift, 0)
	shift = _fin_isfinite_real(shift) ? abs(Float64(shift)) : 0.0
	return max(0.0, shift + _fin_math_title_depth(annotation, plan.font) - _room_label_px(own))
end

# Depth (px) of a horizontal colorbar `len` (paper) long: bar, outside ticks, the tick
# labels below it, and a title above or below it (plain, or a math title
# drawn as an annotation).
function _fin_hbar_depth(plan, item::_FinBar, len::Float64)
	bar = item.bar
	font = plan.font
	thickness = _cbar_string(bar, :thicknessmode, "pixels") == "pixels" ?
		_cbar_real(bar, :thickness, _CBAR_DEFAULT_THICKNESS) : _CBAR_DEFAULT_THICKNESS
	tickfont = _fin_mapping_font_size(bar, :tickfont, font)
	labels = _cmn_mapping_get(bar, :showticklabels) === false ? 0.0 : _CBAR_LINE_EM * tickfont + 2
	labels > 0 && !_fin_held_level(plan.accs, _room_bar_key(item)) &&
		(labels += _fin_hbar_turned_px(plan.layout, item, len, plan.Wp, plan.Hp))
	depth = thickness + _fin_tick_len(bar) + labels
	text = _cbar_title_text(bar)
	if text !== nothing && !isempty(text)
		side = something(_fin_string(_cmn_mapping_get(get(bar, :title, nothing), :side)), "top")
		side in ("top", "bottom") &&
			(depth += _CBAR_LINE_EM * _fin_mapping_font_size(get(bar, :title, nothing), :font, font) + 4)
		depth += _fin_hbar_above(plan, item)
	else
		found = _fin_bar_title_annotation(plan.p, item)
		found !== nothing && found.side in (:top, :bottom) && (depth += _fin_hbar_math_title_px(plan, item, found.side))
	end
	return depth
end

# Whether a trace bar is ours to place on `side` of its area: unplaced,
# carrying our ownership mark, or at the default placement next to its own
# plot area (`_place_cell_colorbars!`, `colorbar!` without a position).
function _room_bar_auto(item::_FinBar, side::Symbol)
	bar = item.bar
	(_fin_bar_unplaced(bar) || _fin_bar_owned(bar)) && return true
	item.own === nothing && return false
	return _cbar_placement_matches(bar, _cbar_placement(side, item.own.xdomain, item.own.ydomain, _CBAR_CELL_PAD);
		len = false)
end

# Length (paper) of a trace bar of ours next to a plot area whose extent
# along the bar goes from `current` to `final` (paper spans): a `len` other
# than the current extent is the user's (`colorbar!(...; len)`) and is kept,
# but never longer than an area that is drawn smaller than before (an
# equal-aspect cell fitted inside its grid cell, V3: the bar ran past the plot
# box and into the cell title); otherwise the bar follows the area. Never
# shorter than `floor` (`_room_min_bar_len`), which counts as ours too, as
# does the `len` a former pass wrote (`wrote`, `_room_cbar_wrote`): a bar of a
# fitted cell is as long as its box, not its domain, and the extent or floor
# it was written for changes with the size (layout-fuzz-09: a cell bar kept
# the length of the cell before `figsize!` and a figure title, 49 px past
# its plot area).
function _room_bar_len(bar::AbstractDict, current::Float64, final::Float64; floor::Float64 = 0.0,
		cell::Float64 = current, wrote::Union{Nothing, Float64} = nothing)
	_room_bar_len_ours(bar, current; floor = floor, wrote = wrote) && return max(final, floor)
	len = Float64(_cbar_real(bar, :len, nothing))
	final < cell - 1e-9 && (len = min(len, final))
	return max(len, floor)
end

# Whether the `len` of trace bar `bar` is ours (`_room_bar_len`): unset, not
# a fraction, the area's `current` extent, the `floor`, or what a former pass
# wrote (`wrote`); any other `len` is the user's.
function _room_bar_len_ours(bar::AbstractDict, current::Float64; floor::Float64 = 0.0,
		wrote::Union{Nothing, Float64} = nothing)
	len = _cbar_real(bar, :len, nothing)
	return len === nothing || !(len > 0) || _cbar_string(bar, :lenmode, "fraction") != "fraction" ||
		isapprox(len, current; atol = 1e-9) || isapprox(len, max(current, floor); atol = 1e-9) ||
		(wrote !== nothing && isapprox(len, wrote; atol = 1e-9))
end

# Tick label lines a vertical bar's body keeps at least. plotly.js
# gives an automatic colorbar axis at least five tick intervals
# (`constrain(_length / 40, 4, 9) + 1`), rounded to a 1-2-5 step: three labels
# on a typical range, drawn over each other on a body shorter than three
# label lines (G63 at 5.25 x 2 in).
const _ROOM_MIN_BAR_LINES = 3

# Shortest length (paper, of `extent_px` px) a vertical bar is drawn with: a
# title above or below it takes its height from the bar's length, and plotly
# fails on a bar left without length ("Something went wrong with axis
# scaling", G63). Room for the title and `_ROOM_MIN_BAR_LINES` tick label
# lines is kept, at most `cap` (paper, of the same `extent_px`): the height
# of the plot areas the bar sits beside (docs/src/subplots.md, "at most the
# plot height"). Capped at the whole extent only, the floor of a bar beside
# a 25 px tall bottom-row cell was 49 px, and the bar ran 21 px below the
# plot and into the tick labels of the bar above it (layout-fuzz-r2-05).
function _room_min_bar_len(font::Float64, bar::AbstractDict, extent_px::Float64; cap::Float64 = 1.0)
	line = _CBAR_LINE_EM * _fin_mapping_font_size(bar, :tickfont, font)
	title_px = 0.0
	text = _cbar_title_text(bar)
	if text !== nothing && !isempty(text)
		title = get(bar, :title, nothing)
		side = something(_fin_string(_cmn_mapping_get(title, :side)), "top")
		side in ("top", "bottom") && (title_px = _CBAR_LINE_EM * _fin_bar_title_size(bar, title, font) + 4)
	end
	extent = max(extent_px, 1.0)
	need = _ROOM_MIN_BAR_LINES * line + 2 + title_px
	# The cap never takes the bar below its title and one label line: plotly
	# draws nothing shorter (D12 acceptance grid under :ieee, a 20 px cell
	# with a titled bar: "Something went wrong with axis scaling").
	least = line + 2 + title_px
	return min(max(min(need, cap * extent), least) / extent, 1.0)
end

# Shortest length (paper, of `extent_px` px) a horizontal bar is drawn with:
# a title beside it (`title_side = :right`/`:left`) takes its width from the
# bar's length, which can leave none (layout-fuzz-14: "intensity (a.u.)"
# beside a 0.14 bar under a cell of a 1 x 5 grid, 700 px wide). Room for the
# title and the body of `_room_min_bar_len` is kept.
function _room_min_hbar_len(font::Float64, bar::AbstractDict, extent_px::Float64)
	need = _ROOM_MIN_BAR_LINES * _CBAR_LINE_EM * _fin_mapping_font_size(bar, :tickfont, font) + 2
	text = _cbar_title_text(bar)
	if text !== nothing && !isempty(text)
		title = get(bar, :title, nothing)
		side = something(_fin_string(_cmn_mapping_get(title, :side)), "top")
		side in ("right", "left") && (need += _text_extent(text, _fin_bar_title_size(bar, title, font))[1] + 4)
	end
	return min(need / max(extent_px, 1.0), 1.0)
end

_room_span(d) = Float64(d[2] - d[1])

# A coloraxis bar where `shared_colorbar!`/`_place_cell_colorbars!` put it
# next to `regions`: centred on them, at the shared or cell pad, as long as
# the regions or shorter.
function _room_shared_matches(bar::AbstractDict, regions, side::Symbol)
	xdomain, ydomain = _cbar_union(regions)
	for pad in (_CBAR_SHARED_PAD, _CBAR_CELL_PAD)
		placement = _cbar_placement(side, xdomain, ydomain, pad)
		_cbar_string(bar, :orientation, "v") == placement[:orientation] || return false
		ok = true
		for key in (:x, :y)
			value = _cbar_real(bar, key, nothing)
			(value !== nothing && isapprox(value, placement[key]; atol = 1e-9)) || (ok = false)
		end
		for key in (:xanchor, :yanchor)
			haskey(bar, key) && _cbar_string(bar, key, "") != placement[key] && (ok = false)
		end
		len = _cbar_real(bar, :len, nothing)
		ok && len !== nothing && len <= placement[:len] + 1e-9 && return true
	end
	return false
end

# Tolerance of `_room_bar_anchored`: px (the axis-label estimates of two
# runs differ by a pixel or so), and the share of the bar's px offset from
# the edge (the offset was converted to paper with the plot height of its
# run; other decorations growing the margins since change that height).
const _ROOM_ANCHOR_TOL = 2.0
const _ROOM_ANCHOR_SHARE = 0.5

# Px of the paper's plot region at the size the figure itself is finalized
# for (its layout size, else the default). An export copy (`ctx.size`) is
# planned for another size, but the placements it inherits were made for
# this one; the margins (px) are taken as equal at both sizes.
function _room_design_px(plan)
	plan.ctx.size === nothing && return plan.Wp, plan.Hp
	W0, H0 = _fin_layout_size(plan.layout)
	return max(plan.Wp + W0 - plan.W, 1.0), max(plan.Hp + H0 - plan.H, 1.0)
end

# Whether a bar of ours sits where the first decoration of `side` goes for
# the CURRENT domain (`edge`; `own` px of axis labels; `pad` the paper pad of
# a vertical bar): its px offset from the edge matches within
# `_ROOM_ANCHOR_TOL` px plus `_ROOM_ANCHOR_SHARE` of that offset. This is the
# evidence that a shrunk side is ours; a domain the user moved leaves the bar
# off that spot (a vertical bar right of an area without right-side labels,
# offset 0, must match exactly).
function _room_bar_anchored(plan, item::_FinBar, side::Symbol, edge::Float64, own::Float64, pad::Float64)
	_fin_bar_owned(item.bar) || return false
	Wd, Hd = _room_design_px(plan)
	if side === :right
		depth = _room_label_px(own)
		at = (_cbar_real(item.bar, :x, NaN) - edge - pad) * Wd
	else
		depth = _room_label_px(own) + _ROOM_GAP + _fin_hbar_above(plan, item)
		at = (edge - _cbar_real(item.bar, :y, NaN)) * Hd
	end
	return abs(at - depth) <= _ROOM_ANCHOR_TOL + _ROOM_ANCHOR_SHARE * depth
end

function _room_requests!(plan::_RoomPlan, ::Val{:colorbar})
	by_area, order, _ = plan.bars
	layout = plan.layout
	for region_key in order
		area_key = _room_region_area(region_key)
		area_key === nothing && continue
		a = get(plan.areas, area_key, nothing)
		a === nothing && continue
		items = by_area[region_key]
		# The math title above a bar the equal-aspect fit hugs to its field
		# (`skip_bars`): the fit places the bar, its title needs room above
		# the area like any other (vm-cbtitle: under a 4 px :ieee top margin
		# the title of a fitted heatmap was drawn above the page).
		for item in items
			(item.coloraxis === nothing && item.index in plan.skip_bars && _fin_bar_vertical(item.bar)) || continue
			_room_request_vbar_title!(plan, item, (area_key,), _room_bar_key(item), 0.0)
		end
		for side in (:right, :bottom)
			group = _FinBar[item for item in items if _fin_bar_group(item) === nothing &&
				!(item.index in plan.skip_bars) && _fin_bar_vertical(item.bar) == (side === :right) &&
				_room_bar_auto(item, side)]
			isempty(group) && continue
			# Host bars nearest the axes, then the bars of its insets.
			group = [filter(item -> !item.inset, group); filter(item -> item.inset, group)]
			# A lone bar left at plotly's default right of a plot area at the
			# paper edge stays there.
			keep_default = side === :right && length(group) == 1 && !group[1].inset &&
				_fin_bar_unplaced(group[1].bar) && a.current[1][2] >= 1 - 1e-9 && a.own[:right] == 0
			anchored = _room_bar_anchored(plan, group[1], side, _room_edge(a.current, side), a.own[side],
				_CBAR_CELL_PAD)
			width, span = map(_room_span, _room_solved_box(plan, a))
			lead = keep_default ? 0.02 * plan.Wp : _CBAR_CELL_PAD * plan.Wp
			for item in group
				key = _room_bar_key(item)
				plan.bar_items[key] = (item = item, side = side, keep_default = keep_default,
					flat = a.kind === :xy)
				wrote = _room_cbar_wrote(plan, key)
				floor = side === :right ? _room_min_bar_len(plan.font, item.bar, plan.Hp; cap = span) :
					_room_min_hbar_len(plan.font, item.bar, plan.Wp)
				len = _room_bar_len(item.bar, _room_span(a.current[side === :right ? 2 : 1]), side === :right ? span : width;
					floor, wrote)
				px = side === :right ?
					_fin_bar_width(layout, item, plan.Hp; len_px = len * plan.Hp) + max(0.0, lead - _ROOM_GAP) :
					_fin_hbar_depth(plan, item, len)
				_request_room!(plan, area_key, side, px; owner = :colorbar, key = key, order = 10,
					anchored = anchored, margin_pushed = !_fin_bar_end_math_title(layout, item))
				if side === :right
					_room_request_vbar_title!(plan, item, (area_key,), key, (span - len) / 2 * plan.Hp)
					_room_request_vbar_title_below!(plan, item, (area_key,), key, (span - len) / 2 * plan.Hp)
				end
			end
		end
	end
	for region_key in order, item in by_area[region_key]
		_fin_bar_group(item) === nothing && continue
		entry = _room_coloraxis_entry(plan, item)
		entry === nothing && continue
		key = _room_bar_key(item)
		plan.bar_items[key] = entry
		# Our bar goes beyond the union of its areas: an area of the axis that
		# is not at the union's edge (it was, before more areas joined the
		# axis) needs no room for it, so its shrink on that side was ours.
		if _fin_bar_owned(item.bar)
			for k in entry.areas
				k in entry.edge_areas || push!(plan.vacated, (k, entry.side))
			end
		end
		for k in entry.edge_areas
			_request_room!(plan, k, entry.side, entry.px; owner = :colorbar, key = key, order = 10,
				anchored = entry.anchored, margin_pushed = !_fin_bar_end_math_title(plan.layout, item))
		end
		if entry.side === :right
			ends(k) = _room_solved_box(plan, plan.areas[k])[2]
			top = maximum(k -> ends(k)[2], entry.areas)
			bottom = minimum(k -> ends(k)[1], entry.areas)
			extent = top - bottom
			len = max(entry.ratio * extent, _room_min_bar_len(plan.font, item.bar, plan.Hp; cap = extent))
			_room_request_vbar_title!(plan, item,
				[k for k in entry.areas if abs(ends(k)[2] - top) <= 1e-9], key,
				(extent - len) / 2 * plan.Hp)
			_room_request_vbar_title_below!(plan, item,
				[k for k in entry.areas if abs(ends(k)[1] - bottom) <= 1e-9], key,
				(extent - len) / 2 * plan.Hp)
		end
	end
	return nothing
end

# Px a vertical bar's math title drawn above it (`_cbar_title_annotation`,
# side :top) reaches above the bar's top end: the gap clearing the end tick
# label plus the height of the title. 0 without such a title.
function _fin_vbar_title_above(plan, item::_FinBar)
	found = _fin_bar_title_annotation(plan.p, item)
	(found === nothing || found.side !== :top) && return 0.0
	tick = _fin_mapping_font_size(item.bar, :tickfont, plan.font)
	clear = 2 + max(0.0, 0.5 * _CBAR_LINE_EM * tick - _cbar_real(item.bar, :ypad, 10.0))
	annotation = _fin_title_annotation(plan.layout, item.title, :top)
	return annotation === nothing ? 0.0 : clear + _fin_math_title_depth(annotation, plan.font)
end

# The same below the bar (`title_side = :bottom`), on the bottom areas `areas`
# (tm-cbar-math-title-clip): what the title reaches below their bottom edge
# beyond the axis' own labels there (`_room_vbar_title_px`), less the `below`
# px the centred bar ends above that edge, in whole px.
function _room_request_vbar_title_below!(plan::_RoomPlan, item::_FinBar, areas, key::AbstractString, below::Float64)
	for k in areas
		px = ceil(_room_vbar_title_px(plan, item, :bottom, plan.areas[k].own[:bottom]) - max(below, 0.0) - 1e-6)
		px > 0 && _request_room!(plan, k, :bottom, px; owner = :colorbar, key = key * _ROOM_VBAR_TITLE, order = 90)
	end
	return nothing
end

# Room above the top areas `areas` of a vertical bar for its math title
# (threed-f02, vm-02: nothing was reserved and the title was cut by the page
# top under the journal styles, or drawn over the figure title). The bar is
# centred along the areas: its top end is `below` px under their top edge (a
# bar shorter than the areas, `len = 0.7`), and only what the title reaches
# above that edge is requested, in whole px (an exact fixed point: the gap
# shrinks with the room it leaves). Stacked outermost, but the title sits
# right of the plot box, beside a cell title, not above it: the room the
# area's other top requests take counts towards it (`_room_share_vbar_titles!`).
function _room_request_vbar_title!(plan::_RoomPlan, item::_FinBar, areas, key::AbstractString, below::Float64)
	px = ceil(_fin_vbar_title_above(plan, item) - max(below, 0.0) - 1e-6)
	px > 0 || return nothing
	for k in areas
		_request_room!(plan, k, :top, px; owner = :colorbar, key = key * _ROOM_VBAR_TITLE, order = 90)
	end
	return nothing
end

# Key suffix of the request of `_room_request_vbar_title!`.
const _ROOM_VBAR_TITLE = ":title"

# The top room of an area is the sum of its stacked requests; a bar's math
# title (`_room_request_vbar_title!`) is drawn beside the area's other top
# decorations (cell title, panel label, top axis labels), so it takes only
# what it needs beyond them (mdd_slices: three scenes with two-line cell titles
# were lowered by the full title height of a bar 0.7 of their height).
# The titles of the bars beside one area sit side by side, one above (or
# below) each bar: the area takes the largest of them on each side, not
# their sum (a heatmap's and a contour's math titles under :ieee raised the
# top margin to 70 px, either title alone to 37; titles below the bars of
# the upper cell of a shared-x grid opened the gap between the rows from 43
# to 81 px). Requests reduced to nothing are dropped. O(requests).
function _room_share_vbar_titles!(plan::_RoomPlan)
	istitle(r) = (r.side === :top || r.side === :bottom) && r.owner === :colorbar && endswith(r.key, _ROOM_VBAR_TITLE)
	any(istitle, plan.requests) || return plan
	others = Dict{Symbol, Float64}()
	largest = Dict{Tuple{Symbol, Symbol}, Float64}()
	for r in plan.requests
		if istitle(r)
			largest[(r.area, r.side)] = max(get(largest, (r.area, r.side), 0.0), r.px)
		elseif r.side === :top
			others[r.area] = get(others, r.area, 0.0) + _ROOM_GAP + r.px
		end
	end
	kept = _RoomRequest[]
	titled = Set{Tuple{Symbol, Symbol}}()
	for r in plan.requests
		if istitle(r)
			# The first of the largest stands for the titles of the side.
			slot = (r.area, r.side)
			(slot in titled || r.px < largest[slot]) && continue
			push!(titled, slot)
			if r.side === :top
				a = plan.areas[r.area]
				px = r.px - get(others, r.area, 0.0) - _room_label_px(a.own[:top])
				px > 0 || continue
				r = _RoomRequest(r.area, r.side, px, r.owner, r.key, r.order, r.anchored, r.margin_pushed)
			end
		end
		push!(kept, r)
	end
	empty!(plan.requests)
	append!(plan.requests, kept)
	return plan
end

# A shared bar (`shared_colorbar!`, a shared axis placed per cell) that is
# ours to place: one bar next to the union of the areas using its scale,
# requesting room on the areas at that union's edge, those without the scale
# between them included (it was drawn over a line plot in the last column);
# `nothing` otherwise.
function _room_coloraxis_entry(plan::_RoomPlan, item::_FinBar)
	side = _fin_bar_vertical(item.bar) ? :right : :bottom
	regions, _ = _cbar_coloraxis_regions(plan.p, _fin_bar_group(item), 1)
	isempty(regions) && return nothing
	unplaced = _fin_bar_unplaced(item.bar)
	(_fin_bar_owned(item.bar) || unplaced || _room_shared_matches(item.bar, regions, side)) || return nothing
	areas = Symbol[]
	for region in regions
		k = _room_region_area(region.key)
		(k === nothing || !haskey(plan.areas, k)) && return nothing
		push!(areas, k)
	end
	xdomain, ydomain = _cbar_union(regions)
	edge = side === :right ? xdomain[2] : ydomain[1]
	# A horizontal shared bar takes room from the bottom row of the grid
	# cells using it. An equal-aspect fit can move a lower plot box above
	# its neighbour: choosing the request's owner from the latest fit then
	# puts the room back and moves the owner again (a field spanning four
	# rows alongside a field in row 3). Keep the request with the grid
	# edge while allowing explicitly changed domains to define their edge.
	grid_bottom = side === :bottom && length(areas) > 1 &&
		any(k -> plan.areas[k].grid && plan.areas[k].aspect, areas)
	function room_edge(key)
		a = plan.areas[key]
		at = _room_edge(a.current, side)
		if grid_bottom && a.grid && a.kind === :xy
			ref = _layout_axis_domain(_fin_grid_layout(plan.ctx), a.ykey)
			if ref !== nothing && (_room_recorded(plan, a) ||
					all(isapprox.(a.current[2], ref; atol = 1e-9)))
				return ref[1]
			end
		end
		return at
	end
	room_at = grid_bottom ? minimum(room_edge, areas) : edge
	edge_areas = Symbol[k for k in areas if abs(room_edge(k) - room_at) <= 1e-9]
	isempty(edge_areas) && return nothing
	along = side === :right ? 2 : 1
	from, to = side === :right ? ydomain : xdomain
	# (in the same grid column or row: a fitted field ends before its neighbours)
	band(k) = (ref = plan.areas[k].ref; ref === nothing ? room_edge(k) : _room_edge(ref, side))
	bands = map(band, edge_areas)
	for k in plan.area_order
		a = plan.areas[k]
		(a.grid && !(k in areas) && any(at -> abs(band(k) - at) <= 1e-9, bands)) || continue
		min(a.current[along][2], to) - max(a.current[along][1], from) > 1e-9 && push!(edge_areas, k)
	end
	own = maximum(plan.areas[k].own[side] for k in edge_areas)
	# A lone unplaced bar at the paper edge stays at plotly's default.
	keep_default = unplaced && side === :right && edge >= 1 - 1e-9 && own == 0
	extent = side === :right ? ydomain[2] - ydomain[1] : xdomain[2] - xdomain[1]
	extent > 0 || return nothing
	ratio = clamp(_cbar_real(item.bar, :len, extent) / extent, 0.05, 1.0)
	# The bar is laid along the plot boxes (an equal-aspect cell's box is
	# narrower than its domain): the share of them it was given is recorded,
	# so it is not taken of the domains again (sharedcb-02: the bar shrank
	# by the box/domain ratio every pass).
	rec = get(_room_cbar_record(plan), something(item.coloraxis, _room_bar_key(item)), nothing)
	len_now = _cbar_real(item.bar, :len, nothing)
	(rec !== nothing && len_now !== nothing && isapprox(len_now, rec[2]; atol = 1e-9)) && (ratio = rec[1])
	spans = [_room_solved_box(plan, plan.areas[k])[along] for k in areas]
	solved = maximum(last, spans) - minimum(first, spans)
	pad = length(regions) == 1 ? _CBAR_CELL_PAD : _CBAR_SHARED_PAD
	anchored = _room_bar_anchored(plan, item, side, edge, own, pad)
	if side === :right
		# The bar keeps the pad it was placed with: a per-cell placement uses
		# the cell pad, `shared_colorbar!` the shared one.
		other = pad == _CBAR_CELL_PAD ? _CBAR_SHARED_PAD : _CBAR_CELL_PAD
		x = _cbar_real(item.bar, :x, nothing)
		if !anchored && _room_bar_anchored(plan, item, side, edge, own, other)
			pad = other
			anchored = true
		elseif !anchored && !_fin_bar_owned(item.bar) && x !== nothing && !isapprox(x, edge + pad; atol = 1e-9) &&
				isapprox(x, edge + other; atol = 1e-9)
			pad = other
		end
		keep_default && (pad = 0.02)
		px = _fin_bar_width(plan.layout, item, plan.Hp; len_px = ratio * solved * plan.Hp) +
			max(0.0, pad * plan.Wp - _ROOM_GAP)
	else
		px = _fin_hbar_depth(plan, item, max(ratio * solved, _room_min_hbar_len(plan.font, item.bar, plan.Wp)))
	end
	return (item = item, side = side, areas = areas, edge_areas = edge_areas, pad = pad, ratio = ratio, px = px,
		anchored = anchored, keep_default = keep_default, grid_bottom = grid_bottom)
end

# The placement of colorbar `key` after the solve, `nothing` to leave it
# (no slot, a frozen area, plotly's default kept).
function _room_colorbar_placement(plan::_RoomPlan, key::String, entry)
	# layout-fuzz-05: a lone bar left at plotly's default position (x 1.02,
	# len 1) is drawn without plotly's 10 px `ypad`, which made it 20 px
	# shorter than the plot area. `ypad` alone keeps it unplaced
	# (`_fin_bar_unplaced`), so it stays at the default on later runs. The
	# bar of a 3-D scene (no plot area to match) is left untouched.
	if entry.keep_default
		(hasproperty(entry, :flat) && !entry.flat) && return nothing
		ypad = _cbar_real(entry.item.bar, :ypad, nothing)
		return ypad !== nothing && ypad == 0 ? nothing : Dict{Symbol, Any}(:ypad => 0)
	end
	slots = _room_slots(plan, :colorbar, key)
	isempty(slots) && return nothing
	any(slot -> slot.area !== :figure && plan.areas[slot.area].frozen, slots) && return nothing
	item = entry.item
	if _fin_bar_group(item) !== nothing
		finals = [plan.areas[k].final for k in entry.areas]
		x0 = minimum(f[1][1] for f in finals)
		x1 = maximum(f[1][2] for f in finals)
		y0 = minimum(f[2][1] for f in finals)
		y1 = maximum(f[2][2] for f in finals)
		release = any(slot -> slot.release, slots)
		if entry.side === :right
			x = maximum(slot.edge + (slot.offset - _ROOM_GAP) / plan.Wp for slot in slots) + entry.pad
			return Dict{Symbol, Any}(:x => x, :xanchor => "left", :xref => release ? nothing : "paper",
				:y => (y0 + y1) / 2, :yanchor => "middle",
				:len => max(entry.ratio * (y1 - y0), _room_min_bar_len(plan.font, item.bar, plan.Hp; cap = y1 - y0)),
				:lenmode => "fraction",
				:ypad => _room_bar_end_ypad(plan, item, entry.areas))
		end
		low = argmin(slot -> slot.edge - slot.offset / plan.Hp, slots)
		bottom = low.edge
		if entry.grid_bottom
			# The bar is still drawn below every member's actual box and
			# axis labels, even if a fitted box extends below the owner's.
			for k in entry.areas
				a = plan.areas[k]
				offset = _room_label_px(a.own[:bottom]) + _ROOM_GAP
				bottom = min(bottom, a.final[2][1] + (low.offset - offset) / plan.Hp)
			end
		end
		return _room_hbar_placement(plan, item, bottom, low.offset, (x0 + x1) / 2,
			max(entry.ratio * (x1 - x0), _room_min_hbar_len(plan.font, item.bar, plan.Wp)), release)
	end
	slot = first(slots)
	if slot.side === :right
		x = slot.edge + (slot.offset - _ROOM_GAP) / plan.Wp + _CBAR_CELL_PAD
		placement = Dict{Symbol, Any}(:x => x, :xanchor => "left", :xref => slot.release ? nothing : "paper",
			:lenmode => "fraction", :ypad => _room_bar_end_ypad(plan, item, (slot.area,)))
		if item.inset
			# Level with its inset.
			default = _cbar_placement(:right, item.own.xdomain, item.own.ydomain, _CBAR_CELL_PAD)
			placement[:y] = default[:y]
			placement[:yanchor] = default[:yanchor]
			placement[:len] = _room_bar_len(item.bar, default[:len], default[:len];
				floor = _room_min_bar_len(plan.font, item.bar, plan.Hp; cap = Float64(default[:len])))
		else
			yd = slot.domain_y
			placement[:y] = (yd[1] + yd[2]) / 2
			placement[:yanchor] = "middle"
			area = plan.areas[slot.area]
			floor = _room_min_bar_len(plan.font, item.bar, plan.Hp; cap = _room_span(yd))
			wrote = _room_cbar_wrote(plan, key)
			_room_bar_len_ours(item.bar, _room_span(area.current[2]); floor = floor, wrote = wrote) ||
				push!(_room_user_len_bars(plan), key)
			placement[:len] = _room_bar_len(item.bar, _room_span(area.current[2]), _room_span(yd);
				floor = floor, cell = area.ref === nothing ? _room_span(area.current[2]) : _room_span(area.ref[2]),
				wrote = wrote)
		end
		return placement
	end
	xd = slot.domain_x
	current = _room_span(plan.areas[slot.area].current[1])
	floor = _room_min_hbar_len(plan.font, item.bar, plan.Wp)
	wrote = _room_cbar_wrote(plan, key)
	_room_bar_len_ours(item.bar, current; floor = floor, wrote = wrote) || push!(_room_user_len_bars(plan), key)
	len = _room_bar_len(item.bar, current, _room_span(xd); floor = floor, wrote = wrote)
	return _room_hbar_placement(plan, item, slot.edge, slot.offset, (xd[1] + xd[2]) / 2, len, slot.release)
end

# threed (layout-fuzz-r2-16): beside a 3-D scene no axis tick labels line up
# with a vertical bar's end tick labels (centred on the bar's ends), so its
# `ypad` of half a label line keeps them inside the scene's extent; under the
# 4 px margins of the journal styles the end labels of a bar spanning a lone
# scene were drawn past the page edges. 0 beside other plot areas.
function _room_bar_end_ypad(plan::_RoomPlan, item::_FinBar, areas)
	any(k -> k isa Symbol && occursin(r"^scene\d*$", String(k)), areas) || return 0
	return ceil(0.5 * _CBAR_LINE_EM * _fin_mapping_font_size(item.bar, :tickfont, plan.font))
end

# A horizontal bar `offset` px below `edge` (paper), centred on `xc`: its
# box top, under a math title annotation drawn above it.
function _room_hbar_placement(plan::_RoomPlan, item::_FinBar, edge::Float64, offset::Float64, xc::Float64,
		len::Float64, release::Bool)
	return Dict{Symbol, Any}(
		:y => edge - (offset + _fin_hbar_above(plan, item)) / plan.Hp, :yanchor => "top",
		:yref => release ? nothing : "paper", :x => xc, :xanchor => "center", :len => len,
		:lenmode => "fraction", :xpad => _cbar_title_beside(item.bar) ? _CBAR_DEFAULT_XPAD : 0, :ypad => 0,
	)
end

# Whether plotly.js writes a title beside horizontal bar `bar`: without a pad at the
# bar's ends, the space it takes from the bar is framed as an empty box.
_cbar_title_beside(bar::AbstractDict) =
	(text = _cbar_title_text(bar); text !== nothing && !isempty(text)) &&
	_fin_string(_cmn_mapping_get(get(bar, :title, nothing), :side)) == "right"

# Same position as now: leave the bar untouched (our mark is compared only
# when the placement releases the bar).
function _room_same_place(bar::AbstractDict, placement::AbstractDict)
	for (key, value) in placement
		key in (:xref, :yref) && value !== nothing && continue
		current = get(bar, key, nothing)
		same = value isa Real && current isa Real ? isapprox(Float64(current), Float64(value); atol = 1e-9) :
			isequal(current, value)
		same || return false
	end
	return true
end

# Areas of colorbars, and cells of domain traces, that would move but cannot
# be written in this pass (traces shared with the live figure on the
# append-only fast path) are frozen. Returns whether any area was newly frozen.
function _room_freeze!(plan::_RoomPlan)
	changed = false
	for (key, entry) in plan.bar_items
		_fin_item_writable(plan.ctx, entry.item) && continue
		placement = _room_colorbar_placement(plan, key, entry)
		(placement === nothing || _room_same_place(entry.item.bar, placement)) && continue
		_fin_live_skip!(plan.ctx)
		for slot in _room_slots(plan, :colorbar, key)
			slot.area === :figure && continue
			a = plan.areas[slot.area]
			a.frozen && continue
			a.frozen = true
			changed = true
		end
	end
	for key in plan.area_order
		a = plan.areas[key]
		(_domain_cell(key) !== nothing && a.managed && !a.frozen && a.final != a.current) || continue
		all(index -> _fin_trace_writable(plan.ctx, index), _room_cell_traces(plan, a)) && continue
		_fin_live_skip!(plan.ctx)
		a.frozen = true
		changed = true
	end
	return changed
end

function _room_place!(plan::_RoomPlan, ::Val{:colorbar})
	record = _room_cbar_record(plan)
	new_record = Dict{String, Vector{Float64}}()
	# The len written on a trace bar no pass of this plan places (a bar the
	# plan leaves to the fit, or not writable now) is kept while the trace
	# still carries a bar: entries come and go only with their bars, not with
	# the passes that visit them (a heatmap and a contour sharing a plot area
	# dropped and re-added the heatmap's on alternate finalizes).
	for (id, value) in record
		startswith(id, "bar:") || continue
		index = tryparse(Int, SubString(id, 5))
		(index !== nothing && 1 <= index <= length(plan.p.data)) || continue
		trace = plan.p.data[index]
		(trace isa GenericTrace && _cbar_slot(trace, index) !== nothing) || continue
		new_record[id] = value
	end
	for (id, value) in _room_fit_bars(plan)
		startswith(id, "bar:") || continue
		value === nothing ? delete!(new_record, id) : (new_record[id] = value)
	end
	for (key, entry) in plan.bar_items
		item = entry.item
		writable = _fin_item_writable(plan.ctx, item)
		placement = _room_colorbar_placement(plan, key, entry)
		# A bar the append-only fast path shares with the live figure is
		# not written; one already at its placement is recorded all the
		# same (the record is ours, in `layout.meta`), or the next finalize
		# wrote the record the call left out (sm2-08: `plot_bar!` after an
		# equal-aspect `plot_heatmap`, whose bar the plan places once the
		# bars' autorange leaves the field unfitted). One that would move is
		# frozen (`_room_freeze!`) and keeps its entry.
		if !writable
			id = item.coloraxis === nothing ? key : item.coloraxis
			if placement === nothing || !_room_same_place(item.bar, placement)
				haskey(record, id) && (new_record[id] = record[id])
				continue
			end
		end
		if placement === nothing
			id = item.coloraxis === nothing ? key : item.coloraxis
			haskey(record, id) && (new_record[id] = record[id])
			continue
		end
		if _fin_bar_group(item) !== nothing && hasproperty(entry, :ratio) && haskey(placement, :len)
			new_record[something(item.coloraxis, key)] = Float64[entry.ratio, Float64(placement[:len])]
		elseif item.coloraxis === nothing && haskey(placement, :len)
			# A `len` the user gave (`colorbar!(...; len)`) is not ours:
			# recorded, the next pass would take it for ours and drop it.
			if key in _room_user_len_bars(plan)
				delete!(new_record, key)
			else
				new_record[key] = Float64[1.0, Float64(placement[:len])]
			end
		end
		writable || continue
		_room_same_place(item.bar, placement) && !_room_needs_mark(plan, key, item, placement) && continue
		plan.wrote |= _fin_place_bar!(plan.ctx, plan.updates, item, placement)
		push!(plan.moved, (item, placement))
		mark = entry.side === :right ? :xref : :yref
		item.coloraxis === nothing && get(placement, mark, nothing) === nothing && push!(plan.ctx.released, item.index)
	end
	same = length(new_record) == length(record) &&
		all(k -> haskey(record, k) && all(isapprox.(record[k], new_record[k]; atol = 1e-9)), keys(new_record))
	if !same
		_fin_meta_set!(plan.layout, _ROOM_CBAR_KEY,
			isempty(new_record) ? nothing : Dict{Any, Any}(Symbol(k) => v for (k, v) in new_record))
		plan.wrote = true
	end
	return nothing
end

# Share of the plot boxes along it each coloraxis bar of ours was given, and
# the `len` written for it: `layout.meta` `_ROOM_CBAR_KEY`, coloraxis id =>
# `[ratio, len]`; a trace bar of ours placed by the plan, by its
# `_room_bar_key` => `[1, len]` (read once per plan).
const _ROOM_CBAR_KEY = Symbol("plotlysupply:cbar")

# The keys of the trace bars whose `len` this plan found to be the user's
# (`_room_bar_len_ours`).
_room_user_len_bars(plan::_RoomPlan) = get!(() -> Set{String}(), plan.memo, :user_len_bars)::Set{String}

# The record entry of each bar the equal-aspect fit placed in this pass, by its
# `_room_bar_key`: `[1, len]`, `nothing` for a `len` of the user's.
_room_fit_bars(plan::_RoomPlan) =
	get!(() -> Dict{String, Union{Nothing, Vector{Float64}}}(), plan.memo, :fit_bars)::Dict{String, Union{Nothing, Vector{Float64}}}

# The `len` a former pass wrote on the trace bar keyed `key`, or `nothing`.
function _room_cbar_wrote(plan::_RoomPlan, key::AbstractString)
	rec = get(_room_cbar_record(plan), key, nothing)
	return rec === nothing ? nothing : rec[2]
end

_room_cbar_record(plan::_RoomPlan) = get!(() -> _room_cbar_record(plan.layout), plan.memo, :cbar_record)

function _room_cbar_record(layout::Layout)
	raw = _fin_meta_get(layout, _ROOM_CBAR_KEY)
	out = Dict{String, Vector{Float64}}()
	raw isa AbstractDict || return out
	for (k, v) in raw
		(v isa AbstractVector && length(v) == 2 && all(_fin_isfinite_real, v)) || continue
		out[String(k)] = Float64.(v)
	end
	return out
end

# A bar already where it goes, next to a side of a grid cell that is shrunk
# for it, gets our ownership mark: it is the evidence later passes need to
# keep (or undo) that shrink (`_room_evidence`). Bars of unshrunk cells are
# left without it.
function _room_needs_mark(plan::_RoomPlan, key::String, item::_FinBar, placement::AbstractDict)
	mark = haskey(placement, :yref) ? :yref : :xref
	get(placement, mark, nothing) == "paper" || return false
	_cbar_string(item.bar, mark, "") == "paper" && return false
	for slot in _room_slots(plan, :colorbar, key)
		slot.area === :figure && continue
		a = plan.areas[slot.area]
		a.ref === nothing && continue
		abs(_room_edge(a.final, slot.side) - _room_edge(a.ref, slot.side)) > 1e-9 && return true
	end
	return false
end

# ---------------------------------------------------------------------------
# Grid titles (Z20): `subplots(...; x_title, y_title)` draws them as paper
# annotations named `plotlysupply:x_title` (below the bottom row) and
# `plotlysupply:y_title` (left of the left column, rotated -90 deg); the names
# are subplots-verbs' (Z60).
# Each takes a `:figure` request on its side, nearest the axes: it is placed
# past the outermost axis labels on that paper edge, and the margin grows to
# hold it (annotations do not push plotly's automargin).
# ---------------------------------------------------------------------------

const _FIN_GRID_TITLE_NAMES = Dict("plotlysupply:x_title" => "x", "plotlysupply:y_title" => "y")

# "x" / "y" for a grid title annotation, else `nothing`.
function _fin_grid_title_letter(item)
	name = _cmn_mapping_get(item, :name)
	name isa AbstractString || return nothing
	return get(_FIN_GRID_TITLE_NAMES, String(name), nothing)
end

# O2: the "×10^k" label of a y axis with a scientific offset (`yticks!(...;
# offset)`, annotation `plotlysupply:offset:<y ref>`) sits above the top end
# of the axis, `yshift` px up from its domain (axes.jl places it there, and
# it follows the domain); annotations push no margin, so under the 4 px top
# margin of a sized style it was drawn above the page (top at -12.5 px). It
# takes a request on the top of its plot area like any decoration (stacked
# outermost); the provider places nothing. The label of a secondary y axis
# takes it on the plot area of the axis it overlays (its request was
# dropped: no area has a secondary y axis). The label is aligned with the
# axis line (`xanchor` "right" on the left, "left" on the right): wider than
# the tick labels beside it, it takes the rest on that side too (an :ieee
# label reached 3.5 px past the page's left edge).
function _room_requests!(plan, ::Val{:offset})
	for (item, name, area) in _fin_offset_labels(plan)
		# The label stands beside the title line, whose own room it may use
		# (a line it would run into is raised above it: `_lt_line_lift`): stacked
		# on that line's request, it left an empty row above every panel.
		taken = _room_label_px(plan.areas[area].own[:top])
		for r in plan.requests
			r.area === area && r.side === :top && r.px > 0 && (taken += r.px + _ROOM_GAP)
		end
		px = _fin_offset_shift(plan, area, item, name) + _fin_math_title_depth(item, plan.font) - taken
		px > 0 && _request_room!(plan, area, :top, px; owner = :offset, key = name, order = 90)
		x = _cmn_mapping_get(item, :x)
		xanchor = _fin_string(_cmn_mapping_get(item, :xanchor))
		side = x == 0 && xanchor == "right" ? :left : x == 1 && xanchor == "left" ? :right : nothing
		side === nothing && continue
		text = _cmn_mapping_get(item, :text)
		text isa AbstractString || continue
		width = _text_extent(text, _fin_mapping_font_size(item, :font, plan.font))[1] + _TEXT_ANNOTATION_FRAME
		px = width - _room_label_px(plan.areas[area].own[side]) - _ROOM_GAP
		if px > 0
			_request_room!(plan, area, side, px; owner = :offset, key = name * ":side", order = 90)
		else
			# The tick labels are estimated wide enough for it, but the margin
			# plotly.js makes for them has their drawn width: `_room_margin_updates!`.
			push!(get!(() -> Tuple{Symbol, Symbol, Float64}[], plan.memo, :offset_width), (area, side, width))
		end
	end
	return nothing
end

# (annotation, name, plot area key) of every shown "×10^k" above a y axis.
function _fin_offset_labels(plan)
	out = Tuple{Any, String, Symbol}[]
	annotations = plan.annotations === nothing ? get(plan.layout.fields, :annotations, nothing) : plan.annotations
	annotations isa AbstractVector || return out
	for item in annotations
		name = _cmn_mapping_get(item, :name)
		(name isa AbstractString && startswith(name, _AXES_OFFSET_NAME * ":")) || continue
		_cmn_mapping_get(item, :visible) === false && continue
		yref = _fin_string(_cmn_mapping_get(item, :yref))
		(yref !== nothing && occursin(r"^y\d* domain$", yref)) || continue
		_fin_string(_cmn_mapping_get(item, :yanchor)) == "bottom" || continue
		ykey = _fin_axis_key(first(split(yref)))
		ykey === nothing && continue
		over = _fin_axis_key(_fin_string(_cmn_mapping_get(get(plan.layout.fields, ykey, nothing), :overlaying)))
		index = findfirst(plan.area_order) do key
			a = plan.areas[key]
			a.kind === :xy && (a.ykey === ykey || (over !== nothing && a.ykey === over))
		end
		index === nothing || push!(out, (item, String(name), plan.area_order[index]))
	end
	return out
end

# The `yshift` `_room_place!` last gave each factor it raised: `layout.meta`
# `_FIN_OFFSET_SHIFT_KEY`, name => px.
const _FIN_OFFSET_SHIFT_KEY = Symbol("plotlysupply:offset_shift")

# Px between the plot area `area` and the factor `item` above its y axis: a
# line of tick labels on top of the area (`secondary_xaxis!`) is passed, as
# "×10⁻⁵" beside its first label "0" read "×10⁻⁵0". A shift that is neither
# `yticks!`'s nor the one recorded is the user's and stays.
function _fin_offset_shift(plan, area::Symbol, item, name::String)
	shift = _cmn_mapping_get(item, :yshift, 0)
	shift = _fin_isfinite_real(shift) ? Float64(shift) : 0.0
	placed = _cmn_mapping_get(_fin_meta_get(plan.layout, _FIN_OFFSET_SHIFT_KEY), Symbol(name))
	(shift == _AXES_OFFSET_GAP || (_fin_isfinite_real(placed) && abs(shift - placed) <= 0.005)) || return max(shift, 0.0)
	a = plan.areas[area]
	a.own[:top] > 0 || return _AXES_OFFSET_GAP
	layout = plan.layout
	len = _room_span(a.current[1]) * plan.Wp
	keys = Symbol[key for (key, letter, over, side) in _room_overlays(plan)
		if letter == 'x' && over == _fin_axis_ref(a.key) && side == "top"]
	_fin_string(_cmn_mapping_get(get(layout.fields, a.key, nothing), :side)) == "top" && push!(keys, a.key)
	labels = maximum(keys; init = 0.0) do key
		_cmn_mapping_get(get(layout.fields, key, nothing), :showticklabels) === false ? 0.0 :
			_fin_x_tick_labels_px(layout, key; accs = plan.accs, len)
	end
	return max(_AXES_OFFSET_GAP, round(labels; digits = 2))
end

function _room_place!(plan, ::Val{:offset})
	labels = _fin_offset_labels(plan)
	record = _fin_meta_get(plan.layout, _FIN_OFFSET_SHIFT_KEY)
	isempty(labels) && record === nothing && return nothing
	now = Dict{Any, Any}()
	for (item, name, area) in labels
		shift = _fin_offset_shift(plan, area, item, name)
		_lt_update_annotation!(plan, name, Dict{Symbol, Any}(:yshift => shift))
		shift == _AXES_OFFSET_GAP || (now[Symbol(name)] = shift)
	end
	was = record isa AbstractDict ? Dict{Any, Any}(Symbol(k) => v for (k, v) in record) : Dict{Any, Any}()
	now == was && return nothing
	_fin_meta_set!(plan.layout, _FIN_OFFSET_SHIFT_KEY, isempty(now) ? nothing : now)
	plan.wrote = true
	return nothing
end

# Half of the last tick label of an x axis reaches past the axis. Between grid cells it is
# in the way only where the y title of the next cell, or its tick labels when it has no
# title, pass the row of these labels: beside a cell that spans rows, or when the title is
# longer than its axis. The other decorations on that side leave more room than that.
# The provider places nothing.
function _room_requests!(plan, ::Val{:end_labels})
	cells = [(a, _room_solved_box(plan, a)) for a in (plan.areas[k] for k in plan.area_order) if a.kind === :xy && a.grid]
	layout = plan.layout
	for (a, box) in cells
		(a.own[:right] == 0 && !any(q -> q.area === a.key && q.side === :right, plan.requests)) || continue
		stop = minimum(((_, other),) -> other[1][1] >= box[1][2] - 1e-9 ? other[1][2] : Inf, cells)
		isfinite(stop) || continue
		after = [(b, other[2]) for (b, other) in cells if box[1][2] - 1e-9 <= other[1][1] < stop && b.own[:left] > 0]
		over = _fin_axis_ref(a.key)
		px = 0.0
		for key in [a.key; [entry[1] for entry in _room_overlays(plan) if entry[2] == 'x' && entry[3] == over]]
			axis = layout.fields[key]
			top = _fin_string(_cmn_mapping_get(axis, :side)) == "top"
			depth = (_fin_tick_len(axis) + 1.4 * _fin_mapping_font_size(axis, :tickfont, plan.font)) / plan.Hp
			row = top ? (box[2][2], box[2][2] + depth) : (box[2][1] - depth, box[2][1])
			any(((b, span),) -> _room_y_decoration_passes(plan, b, span, row), after) || continue
			len = _fin_drawn_x_len(_ -> _room_span(box[2]) * plan.Hp, layout, key, plan.accs, _room_span(box[1]) * plan.Wp)
			px = max(px, _fin_end_labels_px(layout, key, plan.accs, len)[2])
		end
		px > 0 && _request_room!(plan, a.key, :right, px; owner = :end_labels, key = String(a.key), order = 95)
	end
	return nothing
end

# The plot box of cell `a` in the last solve (`_fin_plan_settle`), else as drawn. A request that
# depends on the place or the size of the cells reads this: measured on the drawn domains, the
# layout differed between the call that moved the cells and the next one.
const _ROOM_SOLVED_DOMAINS = :solved_domains

function _room_solved_box(plan, a::_RoomArea)::_RoomBox
	domains = get(plan.memo, _ROOM_SOLVED_DOMAINS, nothing)::Union{Nothing, Dict{Symbol, NTuple{2, Float64}}}
	return domains !== nothing && haskey(domains, a.key) ? (domains[a.key], domains[a.ykey]) : a.current
end

# Whether the y title of cell `b` of height `span`, or its tick labels without one, reach into
# the paper heights `row`.
function _room_y_decoration_passes(plan, b::_RoomArea, span::NTuple{2, Float64}, row::NTuple{2, Float64})
	axis = get(plan.layout.fields, b.ykey, nothing)
	title = _fin_title_text(axis)
	low, high = span
	if !isempty(title)
		size = _fin_mapping_font_size(_cmn_mapping_get(axis, :title), :font, plan.font)
		half = _text_extent(title, size)[1] / 2 / plan.Hp
		low, high = (low + high) / 2 - half, (low + high) / 2 + half
	end
	return low < row[2] - 1e-9 && high > row[1] + 1e-9 && (!isempty(title) || low < row[1])
end

function _room_requests!(plan, ::Val{:grid_titles})
	annotations = get(plan.layout.fields, :annotations, nothing)
	annotations isa AbstractVector || return nothing
	for item in annotations
		letter = _fin_grid_title_letter(item)
		letter === nothing && continue
		_cmn_mapping_get(item, :visible) === false && continue
		text = _cmn_mapping_get(item, :text)
		(text isa AbstractString && !isempty(text)) || continue
		px = _text_extent(text, _fin_mapping_font_size(item, :font, plan.font))[2]
		_request_room!(plan, :figure, letter == "x" ? :bottom : :left, px;
			owner = :grid_titles, key = letter, order = 5)
	end
	return nothing
end

# Where `_room_place!` last put each grid title: `layout.meta`
# `_FIN_GRID_TITLE_KEY`, "x" => [y, yshift], "y" => [x, xshift] (paper, px).
# `subplots` documents the titles' names, so a user may move one (`relayout!`
# of its annotation): a title no longer where it was put is the user's and
# stays where they put it (a `yshift` of theirs was reset on every
# finalize); its entry is kept, so it stays theirs.
const _FIN_GRID_TITLE_KEY = Symbol("plotlysupply:grid_titles")

function _room_place!(plan, ::Val{:grid_titles})
	any(r -> r.owner === :grid_titles, plan.requests) || return nothing
	raw = _fin_meta_get(plan.layout, _FIN_GRID_TITLE_KEY)
	record = Dict{String, Vector{Float64}}()
	if raw isa AbstractDict
		for (k, v) in raw
			(v isa AbstractVector && length(v) == 2 && all(_fin_isfinite_real, v)) || continue
			record[String(k)] = Float64.(v)
		end
	end
	new_record = Dict{String, Vector{Float64}}()
	annotations = _room_annotations!(plan)
	for (i, item) in enumerate(annotations)
		letter = _fin_grid_title_letter(item)
		letter === nothing && continue
		rec = get(record, letter, nothing)
		rec === nothing || (new_record[letter] = rec)
		slot = _room_slot(plan, :grid_titles, letter)
		slot === nothing && continue
		at, ref, anchor, shift_key, side = letter == "x" ? (:y, :yref, :yanchor, :yshift, "top") :
			(:x, :xref, :xanchor, :xshift, "right")
		if rec !== nothing
			pos, moved = _cmn_mapping_get(item, at), _cmn_mapping_get(item, shift_key, 0)
			placed = _fin_isfinite_real(pos) && _fin_isfinite_real(moved) && abs(pos - rec[1]) <= 1e-9 &&
				abs(moved - rec[2]) <= 0.005 && _fin_string(_cmn_mapping_get(item, ref)) == "paper" &&
				_fin_string(_cmn_mapping_get(item, anchor)) == side
			placed || continue
		end
		fields = _symbol_dict(item)
		edge, shift = slot.edge, -round(slot.offset; digits = 2)
		# A change too small to be written (`_fin_same_annotations`) is none, or
		# the record would no longer say where the title is and the title would
		# count as moved by the user from then on.
		was = (get(fields, at, nothing), something(get(fields, shift_key, nothing), 0))
		if all(_fin_isfinite_real, was) && get(fields, ref, nothing) == "paper" && get(fields, anchor, nothing) == side &&
				abs(edge - was[1]) <= _FIN_SNAP_PAPER && abs(shift - was[2]) <= _FIN_SNAP_SHIFT_PX
			edge, shift = was
		end
		fields[at] = edge
		fields[ref] = "paper"
		fields[anchor] = side
		fields[shift_key] = shift
		new_record[letter] = Float64[edge, shift]
		isequal(_symbol_dict(item), fields) || (annotations[i] = _cbar_attr(fields))
	end
	if new_record != record
		_fin_meta_set!(plan.layout, _FIN_GRID_TITLE_KEY,
			isempty(new_record) ? nothing : Dict{Any, Any}(Symbol(k) => v for (k, v) in new_record))
		plan.wrote = true
	end
	return nothing
end

# The layout annotations (`base`, else the layout's) with the math title of
# every moved bar redrawn for its new placement; `base` (`nothing` included)
# when no title annotation changes.
function _fin_title_annotations(p::Plot, moved, base = nothing)
	isempty(moved) && return base
	existing = base === nothing ? get(p.layout.fields, :annotations, nothing) : base
	existing isa AbstractVector || return base
	result = collect(Any, existing)
	changed = false
	# Each bar's title annotation is its own (`_FinBar.title`): the trace
	# bars of one plot area, side by side, each label their own bar. (vm3-11:
	# the area's one annotation followed whichever bar moved last, the
	# outermost, and stayed far right, off the page, once that bar moved
	# back; L4: the area's second math title replaced the first.)
	for (item, placement) in moved
		key = item.title
		key === nothing && continue
		found = _cbar_find_title_annotation(p, key)
		found === nothing && continue
		bar = merge(item.bar, placement)
		geometry = _cbar_geometry(p, bar, item.range)
		geometry === nothing && continue
		name = _cbar_title_owner(key) * ":" * String(found.side)
		fresh = _cbar_title_annotation(name, found.text, found.side, geometry)
		for (i, old) in enumerate(result)
			_cmn_item_name(old) == name || continue
			if !isequal(_symbol_dict(old), _symbol_dict(fresh))
				# Keep settings the user added to the annotation (font, ...).
				merged = _symbol_dict(old)
				merge!(merged, _symbol_dict(fresh))
				result[i] = _cbar_attr(merged)
				changed = true
			end
			break
		end
	end
	return changed ? result : base
end

# A vertical bar's end title normally starts at the left of the colour
# strip. A long title above adjacent bars can run outside the page when
# plotly caps the margin or draws a wider plot than estimated. Centre it
# over its strip, fitting the row from the right edge in. At the bottom,
# use the strip and labels to move a short title away from x ticks
# that turn towards it. Work from the bar, never from the previous shift,
# so resizing or removing a neighbour restores the ordinary alignment.
function _fin_align_bar_titles(plan, base)
	existing = base === nothing ? get(plan.layout.fields, :annotations, nothing) : base
	(existing isa AbstractVector && !isempty(existing) && !isempty(plan.bar_items)) || return base
	positions = Dict{String, Int}()
	for (i, a) in enumerate(existing)
		name = _cmn_item_name(a)
		name isa AbstractString && startswith(name, _CBAR_TITLE_ANNOTATION_PREFIX) || continue
		positions[name] = i
	end
	isempty(positions) && return base
	result = nothing
	for (region, items) in plan.bars[1]
		area = get(plan.areas, _room_region_area(region), nothing)
		(area !== nothing && area.kind === :xy && !area.frozen) || continue
		vertical(item) = _fin_bar_vertical(item.bar) && haskey(plan.bar_items, _room_bar_key(item))
		multiple = count(vertical, items) > 1
		# At the minimum plot width the capped left margin can be much
		# smaller than the y labels that plotly will actually draw.
		left = max(plan.margins.l, area.own[:left] + _ROOM_GAP)
		right = plan.W - left
		for j in reverse(eachindex(items))
			item = items[j]
			(vertical(item) && !item.inset && item.title !== nothing) || continue
			owner = _cbar_title_owner(item.title)
			top = haskey(positions, owner * ":top")
			i = get(positions, owner * (top ? ":top" : ":bottom"), 0)
			i == 0 && continue
			a = existing[i]
			_fin_string(_cmn_mapping_get(a, :xanchor)) == "left" || continue
			x = _cmn_mapping_get(a, :x)
			text = _cmn_mapping_get(a, :text)
			(_fin_isfinite_real(x) && text isa AbstractString) || continue
			pad = _cbar_real(item.bar, :xpad, _CBAR_DEFAULT_XPAD)
			size = _fin_mapping_font_size(a, :font, plan.font)
			width = _text_extent(text, size)[1] + _TEXT_ANNOTATION_FRAME
			shift = pad
			if top
				strip = _cbar_real(item.bar, :thickness, _CBAR_DEFAULT_THICKNESS)
				# A native title on the left may use its whole slot.
				free = j == 1 || _cbar_title_text(items[j - 1].bar) === nothing
				if multiple && area.own[:top] == 0 && free
					# Cover a wider fallback face without changing the
					# plot size. At the left edge the title may also use
					# the space above the y labels.
					fallback = _text_extent_over((_TEXT_FAMILY_DEFAULT,), text, size, false)[1]
					width = max(width, fallback + _TEXT_ANNOTATION_FRAME)
					start = x * plan.Wp + pad
					edge = area.final[1][1] * plan.Wp
					edge == 0 && (edge -= max(0.0, area.own[:left] - _fin_automargin_pad(plan.layout)))
					available = max(0.0, start - edge - _ROOM_GAP)
					shift -= clamp(max((width - strip) / 2, start + width + _ROOM_GAP - right), 0.0, available)
				end
				right = x * plan.Wp + shift
			elseif area.own[:bottom] > 0
				len = _room_span(area.final[1]) * plan.Wp
				angle, label, font = _fin_x_label_angle(plan.layout, area.key, plan.accs, len)
				# A level label reaching the strip can turn towards the
				# bar in a wider fallback face. Keep its slot free too.
				if angle > 0 || (angle == 0 && label / 2 + _ROOM_GAP > pad)
					body = _fin_bar_width(plan.layout, item, plan.Hp; with_title = false) - pad
					# At a shallow turn a label on the end tick can reach
					# past the middle of the strip. Use as much of the slot
					# as it needs without moving into the next bar.
					reach = label * abs(cosd(angle)) + 1.2 * font * abs(sind(angle))
					edge = (x - area.final[1][2]) * plan.Wp + pad
					space = max(0.0, body - width)
					shift += clamp(reach + _ROOM_GAP - edge, space / 2, space)
				end
			end
			isequal(_cmn_mapping_get(a, :xshift), shift) && continue
			result === nothing && (result = collect(Any, existing))
			fresh = _symbol_dict(a)
			fresh[:xshift] = shift
			result[i] = _cbar_attr(fresh)
		end
	end
	return result === nothing ? base : result
end

# Per plot-area key (`_cbar_trace_region`), the index of the first trace
# whose own bar shows without a title of its own or a title tag (the bar
# whose math title annotation is named after the area, `_cbar_title_owner`;
# trace `untitled` counts as untitled). One scan of the traces.
function _fin_title_bar_owners(p::Plot; untitled::Int = 0)
	owners = Dict{String, Int}()
	for (index, trace) in enumerate(p.data)
		slot = _cbar_slot(trace, index)
		(slot === nothing || slot.coloraxis !== nothing || !slot.shows || !_fin_visible(trace)) && continue
		_cbar_title_tag(trace) === nothing || continue
		if index != untitled
			text = _cbar_title_text(_symbol_dict(_cbar_slot_bar(trace, slot)))
			(text === nothing || isempty(text)) || continue
		end
		key = _cbar_trace_region(p, trace).key
		haskey(owners, key) || (owners[key] = index)
	end
	return owners
end

# Whether the layout holds a math colorbar title annotation (one scan of the
# annotations).
function _fin_has_cbar_titles(p::Plot)
	existing = get(p.layout.fields, :annotations, nothing)
	existing isa AbstractVector || return false
	return any(existing) do item
		name = _cmn_item_name(item)
		name isa AbstractString && startswith(name, _CBAR_TITLE_ANNOTATION_PREFIX)
	end
end

# sm-01, sm-13: a math colorbar title is an annotation named after the
# plot area (or coloraxis) of its bar, or after the bar's own title tag
# (`_cbar_title_owner`). It belongs to a bar that shows and has no title of
# its own (the conversion removed it); once no such bar is left (the trace
# was deleted, `react!` replaced the data, `remove_inset!` took the inset, a
# new bar there carries a plain title) the annotation is dropped, so no title
# floats where no bar is drawn. Returns the annotations to write, or
# `nothing` when every title still has its bar. Costs one scan of the
# annotations, and of the traces only when a title annotation exists.
function _fin_orphan_cbar_titles(p::Plot)
	existing = get(p.layout.fields, :annotations, nothing)
	existing isa AbstractVector || return nothing
	prefix = _CBAR_TITLE_ANNOTATION_PREFIX
	_fin_has_cbar_titles(p) || return nothing
	# Title keys (`_cbar_trace_title_key`: areas, `<area>#<n>`) and coloraxes
	# whose bar shows without a title of its own.
	alive = Set{String}()
	used_axes = Set{String}()
	for (index, trace) in enumerate(p.data)
		slot = _cbar_slot(trace, index)
		slot === nothing && continue
		if slot.coloraxis !== nothing
			push!(used_axes, slot.coloraxis)
			continue
		end
		slot.shows || continue
		text = _cbar_title_text(_symbol_dict(_cbar_slot_bar(trace, slot)))
		(text === nothing || isempty(text)) || continue
		area = _cbar_trace_region(p, trace).key
		tag = _cbar_title_tag(trace)
		push!(alive, tag === nothing ? area : _cbar_tagged_title_key(area, tag))
	end
	for id in used_axes
		axis = get(p.layout.fields, Symbol(id), nothing)
		_cmn_mapping_get(axis, :showscale) === false && continue
		text = _cbar_title_text(_symbol_dict(_cmn_mapping_get(axis, :colorbar)))
		(text === nothing || isempty(text)) && push!(alive, id)
	end
	kept = Any[]
	for item in existing
		name = _cmn_item_name(item)
		if name isa AbstractString && startswith(name, prefix)
			rest = String(name)[(ncodeunits(prefix) + 1):end]
			cut = findlast(':', rest)
			area = cut === nothing ? rest : rest[1:prevind(rest, cut)]
			area in alive || continue
		end
		push!(kept, item)
	end
	return length(kept) == length(existing) ? nothing : kept
end

# A math colorbar title without a font size gets the one plotly.js gives a plain
# title: 1.2 times the layout font, rounded. The size written last is recorded
# in `layout.meta`, so that such titles follow a later change of the layout
# font; any other size is the user's or the style's. Returns the annotations
# to write (`base` when nothing changes).
const _FIN_CBAR_TITLE_SIZE_KEY = Symbol("plotlysupply:cbtitlesize")

function _fin_size_cbar_titles!(p::Plot, base)
	_fin_has_cbar_titles(p) || return base
	existing = base === nothing ? p.layout.fields[:annotations] : base
	auto = round(Int, 1.2 * _fin_font_size(p.layout), RoundNearestTiesUp)
	written = _fin_meta_get(p.layout, _FIN_CBAR_TITLE_SIZE_KEY)
	result = nothing
	for (i, item) in enumerate(existing)
		name = _cmn_item_name(item)
		(name isa AbstractString && startswith(name, _CBAR_TITLE_ANNOTATION_PREFIX)) || continue
		size = _cmn_mapping_get(_cmn_mapping_get(item, :font), :size)
		(size === nothing || (size == written && size != auto)) || continue
		result === nothing && (result = collect(Any, existing))
		result[i] = _style_update_path(item, (:font,), Dict{Symbol, Any}(:size => auto), "layout.annotations[$(i)]", "colorbar title")
	end
	result === nothing && return base
	_fin_meta_set!(p.layout, _FIN_CBAR_TITLE_SIZE_KEY, auto)
	return result
end

const _FIN_PANEL_TITLE_NAME = r"^plotlysupply:title!?:(\d+):(\d+)(:.*)?$"

# `annotations` (the layout's when `nothing`) with every panel title
# (`title!(fig, text; row, col)`) of a cell whose x domain `layout_updates`
# changes moved with the domain: a title at the old domain's left edge,
# centre or right edge (by its `xanchor`) goes to the new one; a title the
# user moved elsewhere stays. `annotations` unchanged (`nothing` included)
# when no title moves.
function _fin_follow_panel_titles(layout::Layout, layout_updates::Dict{Symbol, Any}, annotations)
	changes = Dict{Symbol, Tuple{NTuple{2, Float64}, NTuple{2, Float64}}}()
	for (key, value) in layout_updates
		m = match(r"^(xaxis\d*)_domain$", String(key))
		m === nothing && continue
		(value isa AbstractVector && length(value) == 2 && all(_fin_isfinite_real, value)) || continue
		xkey = Symbol(m.captures[1])
		old = something(_layout_axis_domain(layout, xkey), (0.0, 1.0))
		changes[xkey] = (old, (Float64(value[1]), Float64(value[2])))
	end
	isempty(changes) && return annotations
	items = annotations === nothing ? get(layout.fields, :annotations, nothing) : annotations
	(items isa AbstractVector && !isempty(items)) || return annotations
	grid_ref = layout.subplots.grid_ref
	result = collect(Any, items)
	changed = false
	for (i, item) in enumerate(result)
		name = _cmn_item_name(item)
		name isa AbstractString || continue
		m = match(_FIN_PANEL_TITLE_NAME, name)
		m === nothing && continue
		row = parse(Int, m.captures[1])
		col = parse(Int, m.captures[2])
		(checkbounds(Bool, grid_ref, row, col) && isassigned(grid_ref, row, col) &&
			!isempty(grid_ref[row, col])) || continue
		xkey = _fin_axis_key(_fin_string(get(first(grid_ref[row, col]).trace_kwargs.fields, :xaxis, nothing)))
		(xkey === nothing || !haskey(changes, xkey)) && continue
		old, new = changes[xkey]
		_fin_string(_cmn_mapping_get(item, :xref, "paper")) == "paper" || continue
		x = _cmn_mapping_get(item, :x)
		_fin_isfinite_real(x) || continue
		anchor = something(_fin_string(_cmn_mapping_get(item, :xanchor, "auto")), "auto")
		at(d) = anchor == "left" ? d[1] : anchor == "right" ? d[2] : (d[1] + d[2]) / 2
		isapprox(Float64(x), at(old); atol = 1e-9) || continue
		isapprox(at(new), at(old); atol = 1e-12) && continue
		moved = _symbol_dict(item)
		moved[:x] = at(new)
		result[i] = _cbar_attr(moved)
		changed = true
	end
	return changed ? result : annotations
end

# Margins (px) the math colorbar titles of `annotations` need, by side
# (`:l`, `:r`, `:t`, `:b`; a side no title reaches past is left out). A title
# is an annotation `xshift`/`yshift` px from its paper `x`/`y`
# (`_cbar_title_annotation`): one at -90 deg (beside a vertical bar) is
# `_fin_math_title_depth` px wide and as tall as its text is wide, an
# upright one the reverse, its text width plus the annotation frame. A title
# beside its bar (`:right`) needs room on the right: by its width when it is
# upright, at the end of a horizontal bar, which spans its cell (a :ieee
# contour's 124 px title was given the 24 px of its height and drawn off the
# page). A title whose key is in `free` (its bar is the user's to place)
# needs room on every side it reaches past: a :bottom title under a bottom
# bar at y = -0.3 was cut at the page bottom.
function _fin_title_margins(layout::Layout, annotations, plan, free)
	needs = Dict{Symbol, Float64}()
	(annotations isa AbstractVector && !isempty(annotations)) || return needs
	font = _fin_font_size(layout)
	need!(letter, px) = px > 0 && (needs[letter] = max(get(needs, letter, 0.0), ceil(px)))
	prefix = _CBAR_TITLE_ANNOTATION_PREFIX
	for item in annotations
		name = _cmn_item_name(item)
		(name isa AbstractString && startswith(name, prefix)) || continue
		rest = String(name)[(ncodeunits(prefix) + 1):end]
		cut = findlast(':', rest)
		cut === nothing && continue
		key = rest[1:prevind(rest, cut)]
		beside = rest[(cut + 1):end] == "right"
		(beside || key in free) || continue
		x, y = _cmn_mapping_get(item, :x), _cmn_mapping_get(item, :y)
		dx, dy = _cmn_mapping_get(item, :xshift, 0), _cmn_mapping_get(item, :yshift, 0)
		all(_fin_isfinite_real, (x, y, dx, dy)) || continue
		x, y, dx, dy = Float64(x), Float64(y), Float64(dx), Float64(dy)
		text = _cmn_mapping_get(item, :text)
		wide = text isa AbstractString ?
			_text_extent(text, _fin_mapping_font_size(item, :font, font))[1] + _TEXT_ANNOTATION_FRAME : 0.0
		depth = _fin_math_title_depth(item, font)
		angle = _cmn_mapping_get(item, :textangle)
		rotated = _fin_isfinite_real(angle) && abs(abs(Float64(angle)) - 90) < 1e-9
		w, h = rotated ? (depth, wide) : (wide, depth)
		# The box's reach right of `x` and above `y` from its anchors.
		xanchor = something(_fin_string(_cmn_mapping_get(item, :xanchor)), "center")
		yanchor = something(_fin_string(_cmn_mapping_get(item, :yanchor)), "middle")
		right = xanchor == "left" ? w : xanchor == "right" ? 0.0 : w / 2
		above = yanchor == "bottom" ? h : yanchor == "top" ? 0.0 : h / 2
		# Px past each edge of the plot region, and a 4 px gap.
		need!(:r, (x - 1) * plan.Wp + dx + right + 4)
		key in free || continue
		need!(:l, -x * plan.Wp - dx + (w - right) + 4)
		need!(:t, (y - 1) * plan.Hp + dy + above + 4)
		need!(:b, -y * plan.Hp - dy + (h - above) + 4)
	end
	return needs
end

"""
	_finalize_figure!(fig; live = nothing, size = nothing, strict = false) -> Bool

Normalise the figure after a PlotlySupply constructor or mutator changed it
(decision D10); returns whether anything was written.

- M1: a geo map with a stated `scope` shows that region whole
  (`_fin_geo_scope_updates!`).
- M2: axes that carry a field trace (`_fin_field_kind`) and autorange get the
  sticky clip (`_fin_sticky_clip`), or are pinned to it on an equal-aspect
  cell (`autorange = false`; a reversed axis gets a descending `range`); data
  of other traces beyond the field widens it by `_FIN_OVERLAY_PAD` of the
  span on that side; see `_fin_sticky_updates!`.
- M3: equal-aspect cells are fitted into their grid cell (inset, or paper),
  less the room their other decorations take (D12), their x axis shrinks
  toward its colorbar (`constraintoward = "right"`), and their colorbars are
  placed against the fitted plot area with the same height. A single figure
  without a width or height is sized to the field; the plot box, its y tick
  labels and its colorbars of a single figure are centred.
- M4/D12 (room reservation, `_room_build`): every decoration placed next to
  a plot area (colorbars here; legends, titles and labels through the
  `_room_requests!`/`_room_place!` providers of their owners) gets its own
  room: the plot area's grid cell gives up what the gap to its neighbour
  cannot hold (cells sharing that grid edge alike, at most half the cell),
  and at the paper edge the margin takes it. Colorbars of a plot area go
  side by side right of its tick labels (vertical) or below its x tick
  labels and title (horizontal); the bar of a trace in an inset goes right
  of the host cell, level with the inset; a coloraxis bar goes next to all
  of its plot areas. A shrunk side widens again when its decorations go.
  Only a domain inside its grid cell is changed, and a shrunk one only with
  evidence that the shrink is ours (D12). A coloraxis bar placed before the
  mutation bound existing traces to it moves next to all of its plot areas.
  The right margin grows to fit a math colorbar title drawn beside its bar.
  When a coloraxis bar sits between grid cells, every cell of the axis gives
  up the same room (cells showing one colour scale are drawn alike). A bar
  with a `len` of the user's is never longer than the plot area it is drawn
  next to once the area is fitted smaller than its grid cell. A short bar is
  thinned to `nticks` labels and always shows two labels at least: when
  plotly's rounding of the step would label the range once, the two values
  are written as `tickvals` (marked by the `nticks` next to them).
  The fit and the room solve run again after a pass that wrote (at most
  `_FIN_FIT_ROUNDS`), so a second call writes nothing.
- Titles: a plain axis title longer than the figure is broken between words
  with `_FIN_WRAP_BREAK` (a bare `<br>`; plotly.js counts the extra lines of
  a title with a regex that sees a run of `<br />` as one tag) and rejoined
  when it fits again; `layout.meta` records the title as written and as
  wrapped per axis, and a title the user changed since is theirs. On a polar or ternary
  figure an explicit margin smaller than one line of tick text (and, at the
  top, the title block) is grown to it.
- M5: the 3-D scenes PlotlySupply manages are framed for the final domains
  and margins, at `size` when given (`_s3_finalize_scenes!`: camera
  distance, tick counts and tick font sizes).

Explicit user settings (ranges, `autorangeoptions`, domains outside the cell,
placed colorbars) are never changed. `live` holds the traces of the live
figure: those are not written (the append-only fast path shares them), and a
cell whose colorbar would need such a write is left as it is; with
`strict = true` such a write raises `_FinNeedsFullStaging` instead (the
caller then stages the call in full). `size` is the export size (px) to fit
for.
"""
function _finalize_figure!(fig; live = nothing, size = nothing, strict::Bool = false)
	# A finalize inside a mutator on the append-only fast path (`figsize!`'s
	# own, the field mutators', `axis_equal!`'s) runs on the staged figure,
	# whose traces are the live figure's: it is strict, as the call's own
	# finalize is. Run as a plain finalize it moved a colorbar inside the
	# live trace before the call committed; when the call was then staged in
	# full (`_FinNeedsFullStaging`) it started from the moved bar, so the
	# bar's math title, which follows a bar the run moves, stayed at the old
	# place (after `figsize!`: beside the x tick labels, or over the other
	# bar of the plot area).
	if live === nothing && fig isa _HighLevelStagedPlotMutation
		live = fig.source.data
		strict = true
	end
	return _fin_run!(fig, live, size, false; strict = strict)
end

# Raw addtraces! inserts caller-owned traces into an already staged model.
# A colorbar write gets its own copy. These traces are new to this figure.
_finalize_with_incoming_traces!(fig, traces) =
	_fin_run!(fig, traces, nothing, true; before = nothing)

# Colour ranges are scanned once per run (Z83, `_cbar_with_extrema_memo`).
# The run reads the style the figure carries (K1): its sizes, margins and
# decade-tick rule never depend on the style active when it runs.
_fin_run!(fig, live, size, clone_readonly::Bool; strict::Bool = false, before = live) = _with_figure_style(fig) do
	_cbar_with_extrema_memo(() -> _fin_run_scoped!(fig, live, size, clone_readonly, strict; before))
end

function _fin_run_scoped!(fig, live, size, clone_readonly::Bool, strict::Bool = false; before = live)
	ctx = _fin_context(fig, live, size, clone_readonly; strict, before)
	p = ctx.p
	# `strict` is the append-only fast path (`_transactional_high_level_plot_mutation!`).
	strict && _fin_own_meta!(p.layout)
	keyed = _fin_symbol_keys!(p.layout)
	keyed |= _fin_upgrade_retired!(ctx)
	keyed |= _fin_bar_slots!(ctx)
	keyed |= _fin_bin_slots!(ctx)
	keyed |= _fin_drop_empty_titles!(ctx)
	records = _fin_owned_meta_snapshot(p.layout)
	hosts_written = ctx.sf !== nothing && _fin_sync_inset_hosts!(p.layout, ctx.insets)
	updates = _fin_geo_scope_updates!(Dict{Symbol, Any}(), p.layout)
	titles = _fin_size_cbar_titles!(p, _fin_orphan_cbar_titles(p))
	titles === nothing || (updates[:annotations] = titles)
	# One collection for the run (Z81): no write of the run changes an extent
	# (see `_FinAxes`).
	accs = ctx.memo[_FIN_AXES_KEY] = _fin_collect_axes(p)
	_fin_sticky_updates!(updates, p, accs)
	_fin_domain_margin_updates!(updates, p, reverse(_fin_figure_size(ctx, p.layout))...)
	_fin_trace_margin_updates!(updates, p, reverse(_fin_figure_size(ctx, p.layout))...;
		grid = p.layout.subplots.rows * p.layout.subplots.cols > 1 ? _fin_grid_layout(ctx) : nothing)
	bar_margins = _fin_bar_margin_updates!(updates, p, _fin_collect_bars(p, ctx.insets)[1], _fin_figure_size(ctx, p.layout)...)
	# Log-axis tick labels and long axis titles at this figure size
	# (W7/Z70/W5, src/sci/axes.jl).
	_axes_finalize_updates!(updates, p, _fin_figure_size(ctx, p.layout), accs)
	wrote = _fin_relayout!(ctx, updates) || bar_margins
	ctx.sf === nothing && ctx.size === nothing && (wrote |= _scat_legend_follow!(ctx.target))
	# sm2-07: the axis fits above were planned on the layout before this
	# pass's writes; the sticky clip of a field axis (M2) changes the range a
	# log axis spans (a streamline field on 1..4 under scatter data up to
	# 1e4), so the fits are planned again on the written layout.
	if wrote
		again = _axes_finalize_updates!(Dict{Symbol, Any}(), p, _fin_figure_size(ctx, p.layout), accs)
		_fin_relayout!(ctx, again)
	end
	# The fit and the room solve read what they write (a bar's length changes
	# its tick-label estimate, fitted domains the margins): a pass that wrote
	# runs again, so that the next `_finalize_figure!` writes nothing.
	# The axis fits (decade ticks, wrapped titles) read the domains the fit
	# and the room solve move, so a pass that wrote also re-runs them; a
	# second `_finalize_figure!` then writes nothing (subplots-verbs, W5B).
	rounds = 0
	for _ in 1:_FIN_FIT_ROUNDS
		rounds += 1
		rounds > 1 && _lt_forget_moved_reference!(ctx)
		fitted = _fin_fit!(ctx, accs)
		refit = false
		if fitted
			again = _axes_finalize_updates!(Dict{Symbol, Any}(), p, _fin_figure_size(ctx, p.layout), accs)
			# The room above a polar/ternary subplot counts the title block,
			# whose `pad.t` the fit may just have raised (a math or two-line
			# title; errors-inputs-01: `plot_scatterpolar(...; title = "\$t\$")`
			# gained 10 px of top margin on the first finalize after it).
			_fin_domain_margin_updates!(again, p, reverse(_fin_figure_size(ctx, p.layout))...)
			refit = !isempty(again) && _fin_relayout!(ctx, again)
		end
		# The room solve pins the figure title's pad (`_lt_title_pin`), which
		# the polar/ternary margin rule reads: grown again here, or the next
		# run raised margin.t by the pad's change (sm-06: 60 -> 70 px after
		# `title!` with a math title on a grid with a polar cell).
		grown = _fin_domain_margin_updates!(Dict{Symbol, Any}(), p, reverse(_fin_figure_size(ctx, p.layout))...)
		refit = (!isempty(grown) && _fin_relayout!(ctx, grown)) || refit
		(fitted || refit) || break
		wrote = true
	end
	wrote |= _fin_relayout!(ctx, _fin_overlay_domain_updates(p))
	_axes_title_box_record!(p.layout)
	_FIN_LAST_ROUNDS[] = rounds
	# M5: 3-D scenes are framed for the final domains and margins, at the
	# export size when there is one (scene3d.jl; layout writes only).
	_s3_arrow_heads!(ctx) && (wrote = true)
	_s3_finalize_scenes!(p, ctx.size) && (wrote = true)
	return wrote || hosts_written || keyed || !isequal(records, _fin_owned_meta_snapshot(p.layout))
end

# Attribute mappings of the caller's keyed by Strings (`relayout!(fig,
# Dict(:xaxis => Dict("range" => [0, 1])))`) are made Symbol-keyed before
# the run reads them: the finalizer reads and writes attributes under Symbol
# keys, so it ignored the caller's "range", fitted the axis and wrote its own
# :range (a Dict{Any,Any} then held both, and the JSON two "range" keys). A
# layout entry the finalizer fits (`_FIN_SYMBOL_KEY_ENTRY`: Cartesian axes,
# legends, colour axes, the margin, title and font) holding one is replaced
# by a Symbol-keyed copy, its nested mappings with it (arrays and other
# values are kept as they are; a Symbol key beside the same String one
# wins). Other entries can hold data mappings keyed by Strings (a map
# style object) and are left as they are. Returns whether it replaced
# anything.
const _FIN_SYMBOL_KEY_ENTRY = r"^(?:(?:xaxis|yaxis|legend|coloraxis)\d*|margin|title|font)$"

function _fin_symbol_keys!(layout::Layout)
	fields = layout.fields
	changed = false
	for key in collect(keys(fields))
		occursin(_FIN_SYMBOL_KEY_ENTRY, String(key)) || continue
		value = fields[key]
		_fin_has_string_keys(value) || continue
		fields[key] = _fin_with_symbol_keys(value)
		changed = true
	end
	return changed
end

# The text of an axis title emptied by `xlabel!(fig, "")` is removed: plotly.js draws
# nothing for "", but keeps the line it would take. (A template's text stays hidden by it.)
function _fin_drop_empty_titles!(ctx::_FinContext)
	updates = Dict{Symbol, Any}()
	for (key, axis) in ctx.p.layout.fields
		(_fin_is_axis_key(key) && _cmn_mapping_get(_cmn_mapping_get(axis, :title), :text) == "") || continue
		base = Symbol(rstrip(isdigit, String(key)))
		_legend_template_layout_value(ctx.p, (base, :title, :text)) === nothing &&
			(updates[Symbol(key, :_title_text)] = nothing)
	end
	return _fin_relayout!(ctx, updates)
end

_fin_has_string_keys(x) = false
_fin_has_string_keys(x::PlotlyBase.PlotlyAttribute) = _fin_has_string_keys(x.fields)
_fin_has_string_keys(x::AbstractDict) =
	any(k -> k isa AbstractString, keys(x)) || any(_fin_has_string_keys, values(x))

_fin_with_symbol_keys(x) = x
_fin_with_symbol_keys(x::PlotlyBase.PlotlyAttribute) =
	_fin_has_string_keys(x) ? PlotlyBase.attr(; _fin_with_symbol_keys(x.fields)...) : x
function _fin_with_symbol_keys(x::AbstractDict)
	_fin_has_string_keys(x) || return x
	out = Dict{Symbol, Any}()
	for (k, v) in x
		k isa AbstractString && (out[Symbol(k)] = _fin_with_symbol_keys(v))
	end
	for (k, v) in x
		k isa AbstractString && continue
		out[k isa Symbol ? k : Symbol(string(k))] = _fin_with_symbol_keys(v)
	end
	return out
end

# Rewrite retired plotly.js names (src/retired_attributes.jl). Returns whether
# the figure used any.
function _fin_upgrade_retired!(ctx::_FinContext)
	wrote = _fin_relayout!(ctx, _retired_layout_updates(ctx.p.layout.fields))
	for (index, trace) in enumerate(ctx.p.data)
		trace isa GenericTrace || continue
		updates = _retired_trace_updates(trace.fields)
		isempty(updates) && continue
		_fin_restyle!(ctx, index, updates)
		wrote = true
	end
	return wrote
end

# The slots of overlaid histograms. The series of one `plot_histogram!` call in
# a grid cell, or on a figure with other bars, share one `offsetgroup` under
# the bar mode "group" (`_stats_histogram!`). plotly.js counts the slots of all
# cells whose position axes match (two rows on one x axis drew their histograms
# at half width, beside the bins), puts a bar trace without a slot on top of
# the first one, and in the other bar modes draws slots side by side instead of
# over each other or stacked. So under "group" the bar traces of a cell with
# such a call get an `alignmentgroup` of their cell and a slot each, and in the
# other modes the slots are taken off. Groups the caller set stay.
function _fin_bar_slots!(ctx::_FinContext)
	data = ctx.p.data
	ours(trace, key, prefix = _STATS_SLOT_PREFIX) = (value = get(trace.fields, key, nothing);
		value isa AbstractString && startswith(value, prefix))
	any(trace -> _stats_is_barlike(trace) && ours(trace, :offsetgroup), data) || return false
	mode = something(get(ctx.p.layout.fields, :barmode, nothing), _legend_template_layout_value(ctx.p, (:barmode,)), "group")
	cells = Dict{Tuple{String, String, Bool}, Vector{Int}}()
	for (index, trace) in enumerate(data)
		_stats_is_barlike(trace) || continue
		cell = (string(get(trace.fields, :xaxis, "x")), string(get(trace.fields, :yaxis, "y")),
			_scat_legend_horizontal(trace.fields, string(trace.fields[:type])))
		push!(get!(Vector{Int}, cells, cell), index)
	end
	wrote = false
	for ((x, y, _), members) in cells
		slotted = string(mode) == "group" &&
			any(index -> ours(data[index], :offsetgroup, _STATS_HISTOGRAM_SLOT_PREFIX), members)
		for index in members
			trace = data[index]
			updates = Dict{Symbol, Any}()
			for (key, value) in (:alignmentgroup => _STATS_SLOT_PREFIX * x * y, :offsetgroup => string(_STATS_SLOT_PREFIX, "bar-", index))
				current = get(trace.fields, key, nothing)
				(current === nothing || ours(trace, key)) || continue
				slotted && key === :offsetgroup && ours(trace, key, _STATS_HISTOGRAM_SLOT_PREFIX) && continue
				wanted = slotted ? value : nothing
				current == wanted || (updates[key] = wanted)
			end
			isempty(updates) && continue
			_fin_trace_writable(ctx, index) || (_fin_live_skip!(ctx); continue)
			_fin_restyle!(ctx, index, updates)
			wrote = true
		end
	end
	return wrote
end

# Whether bins of the traces with the bin lists `lists` overlap without being the
# same bin.
function _fin_bins_cut(lists)
	bins = sort!(Tuple{Float64, Float64}[(bin[1], bin[2]) for list in lists for bin in list])
	return any(2:length(bins)) do k
		(low, high), (next_low, next_high) = bins[k - 1], bins[k]
		slack = 1e-6 * min(high - low, next_high - next_low)
		next_low < high - slack && !(abs(next_low - low) <= slack && abs(next_high - high) <= slack)
	end
end

# Histograms counted in Julia (`_stats_log_histogram_traces`) state the place of
# their bars, and plotly.js draws such bars over each other in every bar mode. Under
# "group" the calls of a cell share the width of each bin, one slot per call and
# series (the series of an overlaid call have one `offsetgroup`, so one slot). Calls
# whose bins cut each other cannot share them: their bars lie over each other and
# are translucent. In the other modes every bar has the whole bin. The bin edges are
# in `customdata`, the slot, their number and whether the finalizer set the opacity
# in the record.
function _fin_bin_slots!(ctx::_FinContext)
	data, layout = ctx.p.data, ctx.p.layout
	record(trace) = _cmn_mapping_get(get(trace.fields, :meta, nothing), _STATS_BINS_META)
	binned(trace) = record(trace) !== nothing && (edges = get(trace.fields, :customdata, nothing);
		edges isa AbstractVector && all(bin -> length(bin) >= 2, edges))
	cells = Dict{Tuple{String, String, Bool}, Vector{Int}}()
	for (index, trace) in enumerate(data)
		(trace isa GenericTrace && binned(trace) && get(trace.fields, :visible, true) !== false) || continue
		cell = (string(get(trace.fields, :xaxis, "x")), string(get(trace.fields, :yaxis, "y")),
			get(trace.fields, :orientation, "v") == "h")
		push!(get!(Vector{Int}, cells, cell), index)
	end
	isempty(cells) && return false
	mode = something(get(layout.fields, :barmode, nothing), _legend_template_layout_value(ctx.p, (:barmode,)), "group")
	wrote = false
	for ((x, y, horizontal), members) in cells
		owner(index) = something(get(data[index].fields, :offsetgroup, nothing), index)
		owners = string(mode) == "group" ? unique(map(owner, members)) : [nothing]
		cut = length(owners) > 1 && _fin_bins_cut(data[index].fields[:customdata] for index in members)
		islog = _axis_type(ctx.p, _fin_axis_key(horizontal ? y : x)) == "log"
		for index in members
			fields = data[index].fields
			old = record(data[index])
			slots = cut ? 1 : length(owners)
			slot = Any[slots == 1 ? 1 : findfirst(isequal(owner(index)), owners), slots,
				cut && (old[3] || get(fields, :opacity, nothing) === nothing)]
			old == slot && continue
			_fin_trace_writable(ctx, index) || (_fin_live_skip!(ctx); continue)
			edges = fields[:customdata]
			place, offset, width = _stats_bin_bars(Float64[bin[1] for bin in edges], Float64[bin[2] for bin in edges],
				slot[1], slot[2], islog)
			updates = Dict{Symbol, Any}((horizontal ? :y : :x) => [place], :offset => [offset],
				:width => [width], :meta => Dict{Symbol, Any}(_STATS_BINS_META => slot))
			slot[3] == old[3] || (updates[:opacity] = slot[3] ? _STATS_OVERLAY_OPACITY : nothing)
			_fin_restyle!(ctx, index, updates)
			wrote = true
		end
	end
	return wrote
end

# The finalizer's records in `layout.meta` (`plotlysupply:` keys), copied:
# several writers keep their bookkeeping there in place (`_fin_meta_set!`,
# the bar-label room and title-gap records), which `_fin_relayout!` does not
# see, so a run that changed only a record (the bar-label room dropping the
# entry of an `include` the user replaced) returned `false` while the
# figure's JSON had changed. The run compares them before and after.
function _fin_owned_meta_snapshot(layout::Layout)
	meta = get(layout.fields, :meta, nothing)
	holder = meta isa PlotlyBase.PlotlyAttribute ? meta.fields : meta
	holder isa AbstractDict || return nothing
	out = Dict{String, Any}()
	for (k, v) in holder
		name = string(k)
		startswith(name, "plotlysupply:") && (out[name] = deepcopy(v))
	end
	return out
end

# The subplots that draw tick labels outside their disc or triangle.
const _FIN_LABELS_OUTSIDE = r"^(polar|ternary|smith)\d*$"

# Font size (px) of the labels such a subplot draws outside its disc or triangle
# (angular / a, b, c / imaginary tick labels): the largest tick font of
# those axes among the layout keys `keys` (read through `lookup`), an axis
# without one at the root font `root` (a style's 12 px angular labels under
# a 14 px root font need the room of 12 px). One rule for the finalizer and
# the style margin (`_style_domain_subplot_margin`), so a constructed figure
# is settled (sm-02).
function _fin_domain_tick_font(lookup, keys, root::Float64)
	tick = 0.0
	for key in keys
		name = String(key)
		occursin(_FIN_LABELS_OUTSIDE, name) || continue
		axis = lookup(key)
		for sub in (startswith(name, "polar") ? (:angularaxis,) : startswith(name, "smith") ? (:imaginaryaxis,) :
				(:aaxis, :baxis, :caxis))
			tick = max(tick, _fin_mapping_font_size(_cmn_mapping_get(axis, sub), :tickfont, root))
		end
	end
	return tick
end

# Px the labels drawn outside those discs and triangles need: `line` above and below
# (a line of tick text with plotly's offset), `beside` at the left and right (the
# widest default label, "180°" or a Smith chart's "−0.5").
function _fin_outside_label_room(lookup, keys, root::Float64)
	tick = _fin_domain_tick_font(lookup, keys, root)
	line = ceil(1.2 * tick + 8)
	widest = maximum(keys; init = 0.0) do key
		name = String(key)
		occursin(_FIN_LABELS_OUTSIDE, name) || return 0.0
		label = startswith(name, "polar") ? "180°" : startswith(name, "smith") ? "−0.5" : ""
		isempty(label) ? 0.0 : _text_extent(label, tick)[1]
	end
	return (line = line, beside = max(line, ceil(widest + 8)))
end

# Px the corner titles of the ternary subplot `ternary` reach beyond the triangle: the a
# title above the top corner, the b and c titles below the bottom corners, centred beside
# them. Without a title text plotly.js draws "Component A/B/C" (ternary/layout_defaults.js).
function _fin_ternary_corners(ternary, root::Float64)
	corner = Dict(:l => 0.0, :r => 0.0, :b => 0.0, :t => 0.0)
	# How far plotly.js moves the titles away from the corners (ternary.js, `apad`, `bpad`).
	tick(name, share) = (axis = _cmn_mapping_get(ternary, name);
		_cmn_mapping_get(axis, :showticklabels) === false ? 0.0 : share * _fin_mapping_font_size(axis, :tickfont, root))
	ticks(name) = (axis = _cmn_mapping_get(ternary, name);
		_fin_string(_cmn_mapping_get(axis, :ticks)) == "outside" ? something(_lt_real(_cmn_mapping_get(axis, :ticklen)), 5.0) : 0.0)
	above = max(tick(:aaxis, 0.5), tick(:caxis, 0.75) + 0.87 * ticks(:caxis))
	out = 3.0 + tick(:baxis, 1.0) + ticks(:baxis)
	for (name, vertical, beside) in ((:aaxis, :t, nothing), (:baxis, :b, :l), (:caxis, :b, :r))
		title = _cmn_mapping_get(_cmn_mapping_get(ternary, name), :title)
		text = title isa AbstractString ? title : _cmn_mapping_get(title, :text)
		text === nothing && (text = "Component " * uppercase(String(name)[1:1]))
		(text isa AbstractString && !isempty(text)) || continue
		size = _fin_mapping_font_size(title, :font, _plotly_big_font(root))
		wide, high = _text_extent(text, size)
		# The baseline of the a title is a third of its font above `above`, that of the
		# others 0.83 of it below `out`; a line reaches 0.95 above and 0.45 below it.
		reach = vertical === :t ? above + (1 / 3 + 0.95) * size : out + (0.83 + 0.45) * size
		corner[vertical] = max(corner[vertical], ceil(reach + max(high - _FIN_LINE_EM * size, 0.0) + 2))
		beside === nothing || (corner[beside] = max(corner[beside], ceil(wide / 2 + out + 4)))
	end
	return corner
end

# Q26: these subplots draw their tick labels outside the disc or
# triangle, where plotly's automargin does not count them, so a margin of a
# few px (a journal style's) clips them and lets a title overlap them. The
# style gives the margin that room when it is applied
# (`_style_domain_subplot_margin`); a title or a larger font added later
# needs it again: every side of an explicit margin that is smaller than one
# line of tick text plus offset (at the top also the title block) is grown.
# Margins only grow, and a figure without a margin of its own keeps plotly's
# generous default.
function _fin_domain_margin_updates!(updates::Dict{Symbol, Any}, p::Plot, height::Float64,
		width::Float64 = _fin_layout_size(p.layout)[1])
	margin = get(p.layout.fields, :margin, nothing)
	for (side, want) in _fin_domain_margin_needs(p, height, width)
		have = _cmn_mapping_get(margin, side)
		_fin_isfinite_real(have) || continue
		want > have + 1e-9 && (updates[Symbol(:margin_, side)] = _style_number(want))
	end
	return updates
end

# The px each side of an explicit margin needs for the decorations polar,
# ternary and Smith subplots draw outside their discs and triangles (see above), at
# most `_TIGHT_MAX_MARGIN_FRACTION` of `height`: side letter => px, empty
# without such a subplot or without an explicit margin. The room engine
# keeps them when it gives back a margin it raised (`_fin_fit_pass!`): it
# lowered `margin.t` to what its own decorations need, and this rule raised
# it again, on every pass (sm2-09: 49 <-> 53 px under :aps). A side never
# needs more than leaves the plot of the `width` x `height` px figure the
# least size beside the margin opposite (`_fin_cap_margin_sum!` keeps that
# size, and lowered what this rule raised in the same sm2-09 figure, at
# 136 px tall).
function _fin_domain_margin_needs(p::Plot, height::Float64,
		width::Float64 = _fin_layout_size(p.layout)[1])
	out = Dict{Symbol, Float64}()
	fields = p.layout.fields
	any(key -> occursin(_FIN_LABELS_OUTSIDE, String(key)), keys(fields)) || return out
	margin = get(fields, :margin, nothing)
	margin === nothing && return out
	lookup(key) = get(fields, key, nothing)
	root = _tight_root_font_size(lookup)
	labels = _fin_outside_label_room(lookup, keys(fields), root)
	title_room = ceil(_tight_title_height(lookup(:title), lookup, root))
	corner = Dict(:l => 0.0, :r => 0.0, :b => 0.0, :t => 0.0)
	for (key, axis) in fields
		occursin(r"^ternary\d*$", String(key)) && mergewith!(max, corner, _fin_ternary_corners(axis, root))
	end
	cap = _TIGHT_MAX_MARGIN_FRACTION * height
	for (side, room) in ((:l, max(labels.beside, corner[:l])), (:r, max(labels.beside, corner[:r])),
			(:b, max(labels.line, corner[:b])),
			(:t, max(labels.line, corner[:t]) + (title_room > 0 ? title_room + 4 : 0)))
		out[side] = min(room, cap)
	end
	base = _fin_margins_base(p.layout)
	for (a, b, extent, floor_key) in ((:t, :b, height, :minreducedheight), (:b, :t, height, :minreducedheight),
			(:l, :r, width, :minreducedwidth), (:r, :l, width, :minreducedwidth))
		least = get(fields, floor_key, nothing)
		least = _fin_isfinite_real(least) && least > 0 ? Float64(least) : _FIN_MIN_PLOT_PX
		other = _cmn_mapping_get(margin, b)
		other = _fin_isfinite_real(other) ? Float64(other) : getfield(base, b)
		out[a] = max(min(out[a], floor(extent - min(least, extent / 2) - other)), 0.0)
	end
	return out
end

# Px plotly.js draws parcoords decorations beyond the axes
# (traces/parcoords/constants.js): the dimension titles' baseline above the
# top end, the range labels beyond either end.
const _FIN_PARCOORDS_TITLE_OFFSET = 28.0
const _FIN_PARCOORDS_EXTENT_OFFSET = 10.0
# Px between a parcats category and its label, and between the topmost
# category and the dimension label above it (traces/parcats/parcats.js).
const _FIN_PARCATS_LABEL_OFFSET = 5.0

# Px `trace` draws beyond its domain on each side: the dimension titles of
# parallel coordinates (above the axes, centred on the outer ones), their
# range labels beyond the axis ends and the first axis' tick labels left of
# it; the labels of the outer dimensions of parallel categories and the
# titles above them; the end tick labels beyond the arc of an angular gauge.
function _fin_trace_overhang(trace::GenericTrace, root::Float64)
	none = (left = 0.0, right = 0.0, top = 0.0, bottom = 0.0)
	fields = trace.fields
	kind = string(get(fields, :type, ""))
	width(text, size) = text isa AbstractString && !isempty(text) ? _text_extent(text, size)[1] : 0.0
	number(v) = _format_colorbar_number(Float64(v))
	if kind == "parcoords" || kind == "parcats"
		dims = get(fields, :dimensions, nothing)
		dims isa AbstractVector || return none
		dims = filter(dim -> _cmn_mapping_get(dim, :visible) !== false, dims)
		isempty(dims) && return none
		labelsize = _fin_mapping_font_size(fields, :labelfont, root)
		ticksize = _fin_mapping_font_size(fields, :tickfont, root)
		ends = (first(dims), last(dims))
		beside = [width(_cmn_mapping_get(dim, :label), labelsize) / 2 for dim in ends]
		if kind == "parcats"
			names = map(dim -> maximum(name -> width(name, ticksize), _fin_parcats_names(dim); init = 0.0), ends)
			titled = any(dim -> width(_cmn_mapping_get(dim, :label), labelsize) > 0, dims)
			return (left = ceil(max(beside[1], names[1] + _FIN_PARCATS_LABEL_OFFSET) + 4),
				right = ceil(max(beside[2], names[2] + _FIN_PARCATS_LABEL_OFFSET) + 4),
				top = titled ? ceil(_FIN_PARCATS_LABEL_OFFSET + labelsize + 4) : 0.0, bottom = 0.0)
		end
		rangesize = _fin_mapping_font_size(fields, :rangefont, ticksize)
		# The first axis' tick labels: as wide as its widest end or middle value.
		values = _cmn_mapping_get(ends[1], :values)
		extent = _cmn_mapping_get(ends[1], :range)
		lohi = extent isa AbstractVector && length(extent) == 2 && all(_fin_isfinite_real, extent) ?
			(Float64(extent[1]), Float64(extent[2])) :
			values isa AbstractVector ? _cbar_extrema(values) : nothing
		ticks = lohi === nothing ? 0.0 :
			maximum(width(number(v), ticksize) for v in (lohi[1], lohi[2], (lohi[1] + lohi[2]) / 2))
		names = _cmn_mapping_get(ends[1], :ticktext)
		at = _cmn_mapping_get(ends[1], :tickvals)
		if names isa AbstractVector && at isa AbstractVector
			ticks = maximum(width(string(name), ticksize) for (name, _) in zip(names, at); init = 0.0)
		end
		return (left = ceil(max(beside[1], ticks + 6) + 4), right = ceil(beside[2] + 4),
			top = ceil(_FIN_PARCOORDS_TITLE_OFFSET + labelsize + 4),
			bottom = ceil(_FIN_PARCOORDS_EXTENT_OFFSET + _FIN_LINE_EM * rangesize + 4))
	elseif kind == "indicator"
		occursin("gauge", string(get(fields, :mode, ""))) || return none
		gauge = get(fields, :gauge, nothing)
		axis = _cmn_mapping_get(gauge, :axis)
		if string(something(_cmn_mapping_get(gauge, :shape), "angular")) == "bullet"
			# Tick labels below the bar, the end ones centred on its ends. The last
			# quarter of the domain holds the number.
			_cmn_mapping_get(axis, :visible) === false && return none
			size = _fin_mapping_font_size(axis, :tickfont, root)
			extent = _cmn_mapping_get(axis, :range)
			ends = extent isa AbstractVector && length(extent) == 2 && all(_fin_isfinite_real, extent) ?
				[ceil(width(number(v), size) / 2 + 2) for v in extent] : [0.0, 0.0]
			occursin(r"number|delta", string(fields[:mode])) && (ends[2] = 0.0)
			return (left = ends[1], right = ends[2], top = 0.0, bottom = ceil(_FIN_GAUGE_LABEL_GAP + _FIN_LINE_EM * size + 2))
		end
		extent = _cmn_mapping_get(axis, :range)
		(extent isa AbstractVector && length(extent) == 2 && all(_fin_isfinite_real, extent)) || return none
		ticksize = _fin_mapping_font_size(axis, :tickfont, root)
		# Both sides alike: the gauge stays centred on its domain.
		beside = ceil(maximum(width(number(v), ticksize) for v in extent) + 12)
		return (left = beside, right = beside, top = 0.0, bottom = 0.0)
	end
	return none
end

# Px between a gauge and its tick labels: ticks of 5 px and the label pad.
const _FIN_GAUGE_LABEL_GAP = 8.0

# Px the decorations of a gauge drawn in `w` x `h` px reach beyond that box, as far
# as they depend on its size (indicator/plot.js). An angular gauge is a half ring of
# radius min(w / 2, h) in the middle of the box; its tick labels and its own title
# stand above the ring, the end labels beside its feet. A bullet gauge has its title
# at the left.
function _fin_gauge_overhang(trace::GenericTrace, w::Float64, h::Float64, root::Float64)
	none = (left = 0.0, right = 0.0, top = 0.0, bottom = 0.0)
	fields = trace.fields
	(string(get(fields, :type, "")) == "indicator" && occursin("gauge", string(get(fields, :mode, "")))) || return none
	gauge = get(fields, :gauge, nothing)
	axis = _cmn_mapping_get(gauge, :axis)
	title = get(fields, :title, nothing)
	text = _cmn_mapping_get(title, :text)
	titled = text isa AbstractString && !isempty(text)
	size = titled ? _fin_mapping_font_size(title, :font, root) : 0.0
	if string(something(_cmn_mapping_get(gauge, :shape), "angular")) == "bullet"
		return titled ? merge(none, (left = ceil(0.025 * w + _text_extent(text, size)[1] + 2),)) : none
	end
	line = _cmn_mapping_get(axis, :visible) === false ? 0.0 :
		_FIN_LINE_EM * _fin_mapping_font_size(axis, :tickfont, root)
	above = (titled ? _FIN_LINE_EM * size + 5 : 0.0) + (line > 0 ? _FIN_GAUGE_LABEL_GAP + line : 0.0)
	free = (h - min(w / 2, h)) / 2
	return merge(none, (top = max(0.0, ceil(above - free)), bottom = max(0.0, ceil(line / 2 + 2 - free))))
end

# Px the labels of a pie drawn in `w` x `h` px reach beyond that box: a label
# that does not fit its slice is written outside the circle, and the labels of
# neighbouring small slices are stacked (pie/plot.js: `setCoords`,
# `transformInsideText`, `transformOutsideText`, `scootLabels`).
function _fin_pie_overhang(trace::GenericTrace, w::Float64, h::Float64, root::Float64)
	none = (left = 0.0, right = 0.0, top = 0.0, bottom = 0.0)
	fields = trace.fields
	position = get(fields, :textposition, "auto")
	info = get(fields, :textinfo, get(fields, :text, nothing) isa AbstractVector ? "text+percent" : "percent")
	(string(get(fields, :type, "")) == "pie" && position isa AbstractString && position in ("auto", "outside") &&
		info isa AbstractString && info != "none" && get(fields, :texttemplate, nothing) === nothing) || return none
	texts = Dict{String, String}()
	slices = _pie_slices(trace, texts)
	total = sum(last, slices; init = 0.0)
	total > 0 || return none
	get(fields, :sort, true) === false || sort!(slices; by = last, rev = true, alg = MergeSort)
	inside = _fin_mapping_font_size(fields, :insidetextfont, _fin_mapping_font_size(fields, :textfont, root))
	outside = _fin_mapping_font_size(fields, :outsidetextfont, _fin_mapping_font_size(fields, :textfont, root))
	pull = get(fields, :pull, 0)
	pull = pull isa AbstractVector ? maximum(v -> _fin_isfinite_real(v) ? Float64(v) : 0.0, pull; init = 0.0) :
		_fin_isfinite_real(pull) ? Float64(pull) : 0.0
	r = min(w, h) / 2 / (1 + max(pull, 0.0))
	ring = 1 - something(_legend_real(get(fields, :hole, nothing)), 0.0)
	parts = split(info, '+')
	number(v, digits) = replace(string(round(v; sigdigits = digits)), r"\.0$" => "")
	angle = deg2rad(something(_legend_real(get(fields, :rotation, nothing)), 0.0))
	turn = 2pi / total
	if string(get(fields, :direction, "counterclockwise")) == "counterclockwise"
		angle += turn * slices[1].second
		turn = -turn
	end
	# The labels outside, by half (below the centre or not) and side (right or
	# not): where the slice meets the circle, centre and half size of the text.
	labels = Dict((below, right) => NTuple{5, Float64}[] for below in (false, true), right in (false, true))
	for (label, value) in slices
		middle = angle + turn * value / 2
		angle += turn * value
		text = join(filter!(!isempty, [part == "label" ? label : part == "value" ? number(value, 10) :
			part == "percent" ? number(100 * value / total, 3) * "%" :
			part == "text" ? get(texts, label, "") : "" for part in parts]), "<br>")
		if position == "auto"
			_fin_pie_label_fits(_text_extent(text, inside)..., r, ring, pi * min(value / total, 0.5)) && continue
		end
		tw, th = _text_extent(text, outside)
		x, y = r * sin(middle), -r * cos(middle)
		push!(labels[(y >= 0, x >= 0)], (y, x + copysign(tw / 2 + th / 4, x),
			y + copysign(th / 2 * y^2 / (x^2 + y^2), y), tw / 2, th / 2))
	end
	left = right = top = bottom = 0.0
	for side in (false, true)
		# From the horizontal through the centre outwards, each label clear of
		# the one before it; the first one below the centre clears the first above.
		upper = sort!(labels[(false, side)]; by = first, rev = true)
		lower = sort!(labels[(true, side)]; by = first)
		edge = Inf
		for (_, x, y, tw, th) in upper
			y = min(y, edge - th)
			edge = y - th
			top = max(top, th - y)
			side ? (right = max(right, x + tw)) : (left = max(left, tw - x))
		end
		edge = isempty(upper) ? -Inf : upper[1][3] + upper[1][5]
		for (_, x, y, tw, th) in lower
			y = max(y, edge + th)
			edge = y + th
			bottom = max(bottom, y + th)
			side ? (right = max(right, x + tw)) : (left = max(left, tw - x))
		end
	end
	return (left = max(left - w / 2, 0.0), right = max(right - w / 2, 0.0), top = max(top - h / 2, 0.0),
		bottom = max(bottom - h / 2, 0.0))
end

# Whether plotly.js writes a `tw` x `th` px label inside a slice of half angle
# `half` (rad) of a ring of width `ring` (a share of the radius `r` px): level,
# along the radius or across it. 3 px is its text padding (bar/constants.js).
function _fin_pie_label_fits(tw::Real, th::Real, r::Real, ring::Real, half::Real)
	(tw > 0 && th > 0) || return true
	half > 0 || return false
	2 * r * min(1 / (1 + 1 / sin(half)), ring / 2) >= hypot(tw, th) && return true
	free = max(r - 2 * 3, 0.0)
	size(a) = (q = a + 1 / (2 * tan(half)); 2 * free * min(1 / (sqrt(q^2 + 0.5) + q), ring / (sqrt(a^2 + ring / 2) + a)))
	return size(tw / th) >= th || size(th / tw) >= tw
end

# The names parallel categories write for the dimension `dim`: its
# `ticktext`, else its categories.
function _fin_parcats_names(dim)
	texts = _cmn_mapping_get(dim, :ticktext)
	texts isa AbstractVector && !isempty(texts) && return string.(texts)
	values = _cmn_mapping_get(dim, :values)
	values isa AbstractVector || return String[]
	return unique!([_scat_legend_category_name(value) for value in values if value !== nothing && value !== missing])
end

# The box (paper fractions) of a trace with a `domain`: its cell's rectangle in the
# bare grid `grid` (`nothing`: no grid), else the domain itself. `nothing` without one.
function _fin_trace_box(p::Plot, trace::GenericTrace, grid)
	domain = get(trace.fields, :domain, nothing)
	xdom, ydom = _domain_tuple(_cmn_mapping_get(domain, :x)), _domain_tuple(_cmn_mapping_get(domain, :y))
	(xdom === nothing || ydom === nothing) && return nothing
	cell = grid === nothing ? nothing : _domain_cell(_domain_area_key(p.layout, xdom, ydom))
	return cell === nothing ? (xdom, ydom) : _domain_cell_domain(grid, cell...)
end

# The paper edges the trace's plot area touches: all four outside a grid.
function _fin_trace_edges(p::Plot, trace::GenericTrace, grid)
	box = grid === nothing ? nothing : _fin_trace_box(p, trace, grid)
	box === nothing && return (left = true, right = true, top = true, bottom = true)
	return (left = box[1][1] <= 1e-9, right = box[1][2] >= 1 - 1e-9, top = box[2][2] >= 1 - 1e-9,
		bottom = box[2][1] <= 1e-9)
end

# What a gauge drawn in the `box` (paper fractions) of a `width` x `height` px figure
# with the margins `base` needs beside it (`_fin_gauge_overhang`), as if its height
# left no room: the answer then does not depend on the margins it changes.
function _fin_gauge_margin(trace::GenericTrace, box, width::Float64, height::Float64, base, root::Float64)
	w = max(width - base.l - base.r, 1.0) * (box[1][2] - box[1][1])
	need = _fin_gauge_overhang(trace, w, 0.0, root)
	h = max(height - max(base.t, need.top) - max(base.b, need.bottom), 1.0) * (box[2][2] - box[2][1])
	tight = _fin_gauge_overhang(trace, w, h, root)
	return merge(need, (top = tight.top > 0 ? need.top : 0.0, bottom = tight.bottom > 0 ? need.bottom : 0.0))
end

# vm-17, vm-18: plotly.js does not grow the margin for what a trace draws
# beyond its domain (`_fin_trace_overhang`), so a journal style's few-px margin
# drew it off the page. Every side of an explicit margin smaller than the
# traces at that edge need is grown (only grown, as for polar and ternary
# subplots above), the top and bottom ones to at most
# `_TIGHT_MAX_MARGIN_FRACTION` of the figure `height`, the left and right ones
# of its width `figure_width` (capped by the height, an 800 x 200 px figure
# cut the first dimension title, which needed 127 px of left margin, at 90 px).
# `grid` is the bare subplot grid (`_fin_grid_layout`), or `nothing`.
function _fin_trace_margin_updates!(updates::Dict{Symbol, Any}, p::Plot, height::Float64,
		figure_width::Float64 = _fin_layout_size(p.layout)[1]; grid = nothing)
	margin = get(p.layout.fields, :margin, nothing)
	margin === nothing && return updates
	need = Dict(:l => 0.0, :r => 0.0, :t => 0.0, :b => 0.0)
	root = _fin_font_size(p.layout)
	base = _fin_margins_base(p.layout)
	for trace in p.data
		trace isa GenericTrace || continue
		string(get(trace.fields, :type, "")) in ("parcoords", "parcats", "indicator") || continue
		edges = _fin_trace_edges(p, trace, grid)
		box = something(_fin_trace_box(p, trace, grid), ((0.0, 1.0), (0.0, 1.0)))
		overhangs = (_fin_trace_overhang(trace, root), _fin_gauge_margin(trace, box, figure_width, height, base, root))
		for overhang in overhangs, (side, px) in pairs(overhang)
			letter = Symbol(String(side)[1])
			getfield(edges, side) && (need[letter] = max(need[letter], px))
		end
	end
	# The figure title stands above what the top traces draw there.
	if need[:t] > 0
		lookup(key) = get(p.layout.fields, key, nothing)
		title = _tight_title_height(lookup(:title), lookup, root)
		title > 0 && (need[:t] += ceil(title) + 4)
	end
	for side in (:l, :r, :t, :b)
		need[side] > 0 || continue
		have = _cmn_mapping_get(margin, side)
		_fin_isfinite_real(have) || continue
		queued = get(updates, Symbol(:margin_, side), nothing)
		_fin_isfinite_real(queued) && (have = max(Float64(have), Float64(queued)))
		want = min(need[side], _TIGHT_MAX_MARGIN_FRACTION * (side in (:l, :r) ? figure_width : height))
		want > have + 1e-9 && (updates[Symbol(:margin_, side)] = _style_number(want))
	end
	return updates
end

# The tick nearest to one end of an axis or colorbar `mapping` that shows
# [lo, hi] (lo < hi) over `len` px, the upper end with `high`: `(value, text,
# decimals)`, `text` its `ticktext` or `nothing` for a number plotly.js writes
# with `decimals` decimals. `nothing` without a tick. The ticks are the
# explicit `tickvals`, the multiples of a numeric `dtick` from `tick0`, or
# those of plotly's automatic step (`nticks`, `_fin_nice_step`).
function _fin_end_tick(mapping, lo::Float64, hi::Float64, len::Float64; vertical::Bool, high::Bool)
	stop, slack = high ? hi : lo, 1e-9 * (hi - lo)
	values = _cmn_mapping_get(mapping, :tickvals)
	if (values isa AbstractVector || values isa Tuple) && !isempty(values)
		texts = _cmn_mapping_get(mapping, :ticktext)
		best = nothing
		for (i, v) in enumerate(values)
			(_fin_isfinite_real(v) && lo - slack <= v <= hi + slack) || continue
			(best === nothing || abs(stop - v) < abs(stop - best[2])) && (best = (i, Float64(v)))
		end
		best === nothing && return nothing
		text = (texts isa AbstractVector || texts isa Tuple) && best[1] <= length(texts) ? string(texts[best[1]]) : nothing
		return (best[2], text, _fin_value_decimals(best[2]))
	end
	dtick, nticks = _cmn_mapping_get(mapping, :dtick), _cmn_mapping_get(mapping, :nticks)
	step = _fin_isfinite_real(dtick) && dtick > 0 ? Float64(dtick) :
		_fin_isfinite_real(nticks) && nticks > 0 ? _fin_plotly_step((hi - lo) / nticks) :
		_fin_nice_step(hi - lo, max(len, 1.0), vertical)
	(isfinite(step) && step > 0) || return nothing
	origin = _cmn_mapping_get(mapping, :tick0)
	origin = _fin_isfinite_real(origin) ? Float64(origin) : 0.0
	value = origin + step * (high ? floor((hi - origin) / step + 1e-9) : ceil((lo - origin) / step - 1e-9))
	lo - slack <= value <= hi + slack || return nothing
	return (value, nothing, max(0, -floor(Int, log10(step) + 1e-9)))
end

# Passes of `_fin_fit!` per finalize run; a figure converges in two or three.
const _FIN_FIT_ROUNDS = 4
# Passes the last finalize run took (introspection for tests).
const _FIN_LAST_ROUNDS = Ref(0)

# The `_FinContext` of a finalize run (see `_fin_run!`).
function _fin_context(fig, live, size, clone_readonly::Bool; strict::Bool = false, before = live)
	p = fig isa SubplotFigure ? _plot_obj(getfield(fig, :fig)) : _plot_obj(fig)
	target = fig isa SubplotFigure ? getfield(fig, :fig) : fig
	readonly = live === nothing ? nothing : Base.IdSet{Any}(live)
	checked_size = if size === nothing
		nothing
	else
		(length(size) == 2 && all(v -> _fin_isfinite_real(v) && v > 0, size)) || throw(ArgumentError(
			"_finalize_figure!: `size` must be (width, height) in px; got $(repr(size)).",
		))
		(Float64(size[1]), Float64(size[2]))
	end
	sf = fig isa SubplotFigure ? fig : nothing
	insets = _fin_insets(p, sf)
	hosts = Set{Symbol}()
	for inset in insets
		host = _fin_inset_host_region(p, inset)
		host === nothing || push!(hosts, _fin_axis_key(host.key))
	end
	return _FinContext(target, p, sf, readonly, clone_readonly, checked_size,
		before === nothing ? nothing : collect(Any, before), insets, hosts, Ref{Any}(nothing), Set{Int}(),
		strict && readonly !== nothing && !clone_readonly, Dict{Symbol, Set{String}}(), Dict{Any, Any}())
end

"""
	_finalize_export_copy(p::Plot, options; pan = true) -> Plot

The figure `savefig` renders: `p` itself when `_finalize_figure!` has nothing
to change for the export size `options.width` x `options.height`, otherwise a
copy (private layout; traces shared except those it writes, which are cloned)
re-fitted for that size, its 3-D scene cameras and tick counts included
(`_s3_refit_scenes!`; `pan = false` puts every camera centre PlotlySupply moved back at the origin, for HTML/JSON
documents whose rotation pivot is the centre, Z43). `p` is never mutated.
"""
function _finalize_export_copy(p::Plot, options; pan::Bool = true)
	copy_plot = Plot(copy(p.data), deepcopy(p.layout), p.frames; config = p.config)
	size = (options.width, options.height)
	wrote = _with_figure_style(() -> _scat_legend_follow_export!(copy_plot, p, Float64.(size)), copy_plot)
	wrote |= _fin_run!(copy_plot, p.data, size, true)
	wrote |= _s3_refit_scenes!(copy_plot, p, size; pan = pan)
	pan && _fin_warn_crowded(copy_plot, size)
	return wrote ? copy_plot : p
end

# Warns about an image too small for what stands around its plots: legends,
# titles and labels then overlap or leave the page, and an image has no scroll
# bar to show the rest of a legend. The size it names is one at which they fit.
function _fin_warn_crowded(p::Plot, size)
	ctx = _fin_context(p, nothing, size, false)
	W, H = _fin_figure_size(ctx, p.layout)
	accs = _fin_collect_axes(p)
	bars = _fin_collect_bars(p, ctx.insets)
	w, h = W, H
	for _ in 1:_FIN_CROWDED_STEPS
		x, y = _fin_crowding(ctx, accs, bars, w, h)
		x > 0 || y > 0 || break
		w, h = w + ceil(max(x, 0.0)), h + ceil(max(y, 0.0))
	end
	missing_px = (("wider", w - W), ("higher", h - H))
	any(side -> side[2] > 1, missing_px) || return nothing
	@warn "The figure of $(round(Int, W)) x $(round(Int, H)) px is too small for the legends, titles and labels " *
		"around its plots, which overlap or are cut off. Make it at least " *
		join(("$(ceil(Int, px)) px $(way)" for (way, px) in missing_px if px > 1), " and ") *
		" (`figsize!`, or `width` and `height`), or give the legends fewer entries or shorter labels."
	return nothing
end
const _FIN_CROWDED_STEPS = 12

# Px a figure of `W` x `H` px lacks in each direction for what stands around its plots;
# 0 or less where that fits. The plots are counted with the least size plotly.js draws
# them (`_FIN_MIN_PLOT_PX`).
function _fin_crowding(ctx::_FinContext, accs, bars, W::Float64, H::Float64)
	p, layout = ctx.p, ctx.p.layout
	plan, fits = _fin_plan_and_fit(ctx, accs, bars, W, H)
	_fin_fits_to_areas!(plan, fits)
	margins = _fin_margins(layout, accs, W, H, Dict{Symbol, NTuple{2, Float64}}(), Any[]; reserve = _fin_reserve_of(ctx, W, H))
	margins = _room_grow_margins(margins, _room_edge_needs(plan), layout, W, H; capped = false)
	width = margins.l + margins.r + min(_FIN_MIN_PLOT_PX, W / 2)
	height = margins.t + margins.b + min(_FIN_MIN_PLOT_PX, H / 2)
	if get(layout.fields, :showlegend, nothing) !== false
		for id in _lt_listed_legends(plan)
			box = _legend_box_size(p, id; wrap = plan.Wp)
			box === nothing || ((width, height) = max.((width, height), box))
		end
	end
	between = _fin_between_plots_px(plan)
	small = _fin_small_plots_px(plan, fits)
	# titles along their bars and rows with a line longer than the room there
	long = maximum(t -> _text_drawn_extent(t.text, t.size; family = t.family)[1] - t.room - 2 * _FIN_WRAP_PAD,
		_fin_side_titles(ctx, accs, bars[1], W, H); init = get(_lt_plan_memo(plan), :long_row_titles, 0.0))
	return max(width - W, between[1], small[1]), max(height - H, between[2], small[2], long * layout.subplots.rows)
end

# Px a grid needs more in width and height so that no plot is smaller than
# `_FIN_SMALL_PLOT_LINES` lines of its tick labels, which overlap in less than two.
# The shorter side of a plot fitted to an equal aspect follows from its data (a long
# strip stays low on any page), so only its longer side counts.
const _FIN_SMALL_PLOT_LINES = 3
function _fin_small_plots_px(plan::_RoomPlan, fits)
	need = [0.0, 0.0]
	for key in plan.area_order
		a = plan.areas[key]
		(a.kind === :xy && a.grid) || continue
		font = max(_lt_y_tick_font(plan, a, :left), _lt_y_tick_font(plan, a, :right))
		sides = (_room_span(a.final[1]) * plan.Wp, _room_span(a.final[2]) * plan.Hp)
		fitted = haskey(fits, (a.key, a.ykey))
		for (i, drawn) in enumerate(sides)
			(drawn < 2 * font && (!fitted || drawn == maximum(sides))) || continue
			need[i] = max(need[i], _FIN_SMALL_PLOT_LINES * font * _FIN_LINE_EM - drawn)
		end
	end
	return need[1] * plan.layout.subplots.cols, need[2] * plan.layout.subplots.rows
end

# Px the gaps between the columns and between the rows of a grid lack for the labels,
# titles and legends drawn in them (at each gap the most of its cells). The room solve
# takes that from the plots, but at most `_ROOM_MAX_SHARE` of them.
function _fin_between_plots_px(plan::_RoomPlan)
	by_side = _room_by_side(plan)
	drawn(key, side) = plan.areas[key].own[side] + sum(r -> _ROOM_GAP + r.px, get(by_side, (key, side), ()); init = 0.0)
	return map((:right, :top)) do side
		lacks = Dict{Float64, Float64}()
		for key in plan.area_order
			a = plan.areas[key]
			a.grid || continue
			nb = _room_neighbour(plan, a, side)
			nb === nothing && continue
			for other in nb.keys
				b = plan.areas[other]
				b.grid || continue
				opposite = _ROOM_OPPOSITE[side]
				gap = (_room_edge(b.final, opposite) - _room_edge(a.final, side)) * _room_px(plan, side)
				lack = drawn(key, side) + drawn(other, opposite) - gap
				edge = round(_room_edge(a.ref, side); digits = 9)
				lack > _FIN_CROWDED_PX && (lacks[edge] = max(get(lacks, edge, 0.0), lack))
			end
		end
		sum(values(lacks); init = 0.0)
	end
end
const _FIN_CROWDED_PX = 3.0      # the estimates of labels and titles keep this much to spare

# plotly.js draws an axis only when a trace uses it, and an axis over one that is
# not drawn stands alone, over the whole figure: a cell whose only trace is on its
# secondary y axis covered the cells below it. Such an axis gets the domain of
# the axis it was to lie over; plotly.js ignores the domain of any other overlay.
function _fin_overlay_domain_updates(p::Plot)
	updates = Dict{Symbol, Any}()
	used = nothing
	for (key, axis) in p.layout.fields
		_fin_is_axis_key(key) || continue
		base = _fin_axis_key(_fin_string(_cmn_mapping_get(axis, :overlaying)))
		base === nothing && continue
		domain = _layout_axis_domain(p.layout, base)
		own = _layout_axis_domain(p.layout, key)
		if own === nothing
			domain === nothing && continue
			used === nothing && (used = _fin_drawn_axes(p.data))
			(key in used && !(base in used)) || continue
		end
		domain === nothing && (domain = (0.0, 1.0))
		_fin_layout_value_changed(own, domain) && (updates[Symbol(key, :_domain)] = [domain[1], domain[2]])
	end
	return updates
end

# The keys of the axes with a trace plotly.js draws or lists.
# The layout keys of the axes that hold a visible trace.
function _fin_drawn_axes(data)
	used = Set{Symbol}()
	for trace in data
		trace isa GenericTrace || continue
		get(trace.fields, :visible, true) === false && continue
		for (field, letter) in ((:xaxis, "x"), (:yaxis, "y"))
			key = _fin_axis_key(something(_fin_string(get(trace.fields, field, nothing)), letter))
			key === nothing || push!(used, key)
		end
	end
	return used
end

"""
	_fin_needs_full_staging(fig) -> Bool

Whether a mutation of `fig` is likely to need `_finalize_figure!` to write
traces that already exist, which the append-only fast path cannot stage. These
are figures with

- an equal-aspect cell (an axis with `scaleanchor`, or an image trace, which
  plotly.js anchors to its x axis): its colorbars move whenever its fit changes;
- a trace drawing its own colorbar: moved when the plot areas around it give
  up room;
- a grid cell of traces with their own `domain` (a pie, parallel coordinates):
  its domain is an attribute of the traces.

The SubplotFigure delegates ask first (`_subplot_delegate_needs_full_staging`)
and spare the attempt; any other call tries the fast path and is staged in full
on `_FinNeedsFullStaging`. The check reads no trace data.
"""
function _fin_needs_full_staging(fig)
	p = fig isa SubplotFigure ? _plot_obj(getfield(fig, :fig)) : _plot_obj(fig)
	for (key, axis) in p.layout.fields
		(key isa Symbol && _fin_is_axis_key(key)) || continue
		_fin_axis_key(_fin_field(axis, :scaleanchor)) === nothing || return true
	end
	grid = p.layout.subplots.rows * p.layout.subplots.cols > 1
	for (index, trace) in enumerate(p.data)
		trace isa GenericTrace || continue
		string(get(trace.fields, :type, "")) == "image" && return true
		grid && haskey(trace.fields, :domain) && return true
		# A trace drawing its own colorbar: the bar moves when the plot
		# areas around it give up room (fields-07: a legend placed beside a
		# bar the append-only path could not move drifted on the next run).
		slot = _cbar_slot(trace, index)
		slot !== nothing && slot.shows && return true
	end
	return false
end
