# What the tick labels of a Cartesian axis say, for the room they take.
#
# plotly.js writes the labels, so the layout engine has to know what an axis
# shows before it is drawn: numbers (over which range), dates (how far apart)
# or categories (which names). The finalizer reads the range of scatter and
# field traces itself (`_fin_scan_axis!`). This file reads the rest: bars, boxes,
# histograms, error bars, candlesticks, dates and categories. Before, all of
# those counted as labels of four characters and one line, and the title of
# the next cell was drawn over "3×10⁵", "Transmission" or the year below a date.

# What the traces put on an axis (or on its group of matched axes): `kind` is
# :number, :date or :category; `lo`, `hi` the extent plotly.js autoranges to
# (its padding included; log10 on a log axis, ms on a date axis; NaN when not
# known); `names` the categories in the order of the traces.
struct _FinTickData
	kind::Symbol
	lo::Float64
	hi::Float64
	names::Vector{String}
end

# plotly.js decides the type of an axis from about this many of the values
# (axis_autotype.js), and the ends of a date axis are read from as many.
const _FIN_TICK_SAMPLES = 1000

# The tick data of axis `key`, read once per run: the traces do not change
# within one.
function _fin_tick_data(layout::Layout, key::Symbol, accs)::_FinTickData
	accs isa _FinAxes || return _FinTickData(:number, NaN, NaN, String[])
	return _fin_kept(() -> _fin_find_tick_data(layout, key, accs), layout, accs, (:data, key))
end

function _fin_find_tick_data(layout::Layout, key::Symbol, accs::_FinAxes)
	islog = _fin_axis_type(layout, key) == "log"
	root = something(_fin_match_root_of_run(layout, key, accs), key)
	(_fin_axis_type(layout, root) == "log") == islog || (root = key)
	return get!(accs.memo, Symbol(:tick_data_, root)) do
		_fin_read_tick_data(layout, _fin_match_members_of_run(layout, root, islog, accs), islog, accs.p)
	end::_FinTickData
end

_fin_sampled(values) = @view values[unique([firstindex(values):cld(length(values), _FIN_TICK_SAMPLES):lastindex(values); lastindex(values)])]

function _fin_read_tick_data(layout::Layout, members, islog::Bool, p::Plot)
	letter = Symbol(String(first(members))[1])
	refs = Set(_fin_axis_ref(m) for m in members)
	traces = Int[]
	values = Any[]
	for (index, trace) in enumerate(p.data)
		trace isa GenericTrace && _fin_visible(trace) || continue
		something(_fin_string(get(trace.fields, letter === :x ? :xaxis : :yaxis, nothing)), String(letter)) in refs || continue
		push!(traces, index)
		v = _scat_legend_axis_values(trace.fields, _fin_trace_type(trace), letter)
		v isa AbstractVector && !isempty(v) && push!(values, v)
	end
	types = (_fin_axis_type(layout, m) for m in members)
	kind = any(in(("linear", "log")), types) ? :number : any(==("date"), types) ? :date :
		any(in(("category", "multicategory")), types) ? :category :
		isempty(values) ? :linear : _scat_legend_autotype(_fin_sampled(first(values)))
	if kind === :category
		names, seen = String[], Set{String}()
		for v in values
			_fin_add_categories!(names, seen, v)
		end
		return _FinTickData(:category, NaN, NaN, names)
	elseif kind === :date
		lo, hi = Inf, -Inf
		for v in values, value in _fin_sampled(v)
			ms = value isa Real ? Float64(value) : _scat_legend_date_ms(value)
			(ms === nothing || !isfinite(ms)) && continue
			lo, hi = min(lo, ms), max(hi, ms)
		end
		return lo <= hi ? _FinTickData(:date, lo, hi, String[]) : _FinTickData(:date, NaN, NaN, String[])
	end
	lo, hi = _fin_number_extent(p, traces, letter, islog)
	return _FinTickData(:number, lo, hi, String[])
end

# Add the names of `values` not `seen` yet to `names`, in order. Each distinct
# one is read once: classified sample by sample, a box plot of 3e5 samples in
# four categories took 70 ms on every finalize. A function barrier: `values`
# comes out of a trace's `Dict{Symbol, Any}`.
function _fin_add_categories!(names::Vector{String}, seen::Set{String}, values)
	for v in values
		(v === nothing || v === missing || (v isa AbstractFloat && isnan(v))) && continue
		name = v isa String ? v : _scat_legend_category_name(v isa Symbol ? String(v) : v)
		name in seen && continue
		push!(seen, name)
		push!(names, name)
	end
	return names
end

# [lo, hi] plotly.js autoranges a number axis to for the traces `indices` of
# `p`, estimated from what each kind draws; (NaN, NaN) when nothing is known.
function _fin_number_extent(p::Plot, indices, letter::Symbol, islog::Bool)
	lo, hi = Inf, -Inf          # as drawn, in units of the axis
	plo, phi = Inf, -Inf        # the ends plotly.js pads
	l(v) = islog ? (v > 0 ? log10(v) : NaN) : Float64(v)
	function extend!(a, b, padded::Bool)
		a, b = l(a), l(b)
		(isfinite(a) && isfinite(b)) || return nothing
		lo, hi = min(lo, a, b), max(hi, a, b)
		padded && ((plo, phi) = (min(plo, a, b), max(phi, a, b)))
		return nothing
	end
	blocks = Dict{Symbol, Vector{Tuple{Any, String, Symbol}}}()
	counts = Dict{Bool, Vector{Tuple{Float64, Float64}}}()
	for index in indices
		trace = p.data[index]
		fields, type = trace.fields, _fin_trace_type(trace)
		if type in ("bar", "box", "violin")
			xkey = _axis_layout_key(string(get(fields, :xaxis, "x")), :x)
			push!(get!(Vector{Tuple{Any, String, Symbol}}, blocks, xkey),
				(fields, type, _axis_layout_key(string(get(fields, :yaxis, "y")), :y)))
		elseif type == "histogram"
			along = _fin_string(get(fields, :orientation, nothing)) == "h" || get(fields, :x, nothing) === nothing ? :y : :x
			if letter === along
				_fin_extend_values!(extend!, get(fields, letter, nothing), nothing, false)
			else
				top = _fin_histogram_top(fields, get(fields, along, nothing))
				top === nothing || extend!(islog ? min(1.0, top) : 0.0, top, false)
				top === nothing || (phi = max(phi, l(top)))
			end
		elseif type in ("candlestick", "ohlc") && letter === :y
			_fin_extend_values!(extend!, get(fields, :low, nothing), nothing, true)
			_fin_extend_values!(extend!, get(fields, :high, nothing), nothing, true)
		elseif type == "waterfall" && letter === (_scat_legend_horizontal(fields, type) ? :x : :y)
			levels = _fin_waterfall_levels(fields, letter)
			any(iszero, levels) && extend!(0.0, 0.0, false)
			extent = _fin_values_extent(filter!(!iszero, levels), islog)
			extent isa Tuple && extend!(extent[1], extent[2], true)
		else
			extent = _fin_trace_extent(trace, String(letter)[1], islog)
			if extent isa Tuple
				padded = _fin_trace_padded_extent(trace, String(letter)[1], islog, extent)
				extend!(extent[1], extent[2], false)
				padded === nothing || extend!(padded[1], padded[2], true)
			else
				_fin_extend_values!(extend!, get(fields, letter, nothing), get(fields, Symbol(:error_, letter), nothing), true)
			end
		end
	end
	for (xkey, list) in blocks
		_fin_extend_blocks!(extend!, p, list, xkey, letter, islog)
	end
	lo <= hi || return (NaN, NaN)
	pad = _FIN_AUTORANGE_PAD * (hi - lo)
	plo <= phi && ((lo, hi) = (min(lo, plo - pad), max(hi, phi + pad)))
	return (lo, hi)
end

# The numbers of `values`, with the reach of their error bars.
function _fin_extend_values!(extend!, values, error, padded::Bool)
	values isa AbstractVector || return nothing
	bars = _is_layout_mapping(error) ? _scat_legend_error_arrays(error) : nothing
	if bars === nothing
		extent = _fin_values_extent(values, false)
		extent isa Tuple && extend!(extent[1], extent[2], padded)
		return nothing
	end
	lo, hi = _fin_error_extent(values, bars[1], bars[2])
	lo <= hi && extend!(lo, hi, padded)
	return nothing
end

# The lowest and highest end of the error bars; a function of its own, so that the
# loop runs on concrete types.
function _fin_error_extent(values::AbstractVector, minus::AbstractVector, plus::AbstractVector)
	lo, hi = Inf, -Inf
	for (index, v) in enumerate(values)
		_fin_isfinite_real(v) || continue
		lo = min(lo, Float64(v) - _scat_legend_error_value(minus, index))
		hi = max(hi, Float64(v) + _scat_legend_error_value(plus, index))
	end
	return lo, hi
end

# A single ordinary bar series needs only two extrema on each linear axis.
# Scan the pairs directly instead of allocating position and rectangle arrays
# for both tick estimates. Use the full geometry for unsorted positions, gaps
# in the data, stacks and per-bar geometry.
function _fin_simple_bar_extent(positions, values, along::Bool, gap::Float64)
	(positions isa AbstractVector{<:Real} && values isa AbstractVector{<:Real} &&
		!isempty(positions) && length(positions) == length(values)) || return nothing
	lo = hi = 0.0
	left = previous = Float64(first(positions))
	slot = Inf
	for (position, value) in zip(positions, values)
		x, y = Float64(position), Float64(value)
		(position isa Bool || value isa Bool || !isfinite(x) || !isfinite(y) || x < previous) && return nothing
		if along
			lo, hi = min(lo, y), max(hi, y)
		else
			x > previous && (slot = min(slot, x - previous))
		end
		previous = x
	end
	along && return (lo, hi)
	# As in _scat_legend_slot, one distinct position has a unit slot.
	half = (isfinite(slot) ? slot : 1.0) * (1 - clamp(gap, 0.0, 1.0)) / 2
	return (left - half, previous + half)
end

# What the bars, boxes and violins `list` on x axis `xkey` cover along
# `letter`, stacked and side by side as the legend placement reads them. The
# end at 0 of a bar is not padded.
function _fin_extend_blocks!(extend!, p::Plot, list, xkey::Symbol, letter::Symbol, islog::Bool)
	axes = Dict{Symbol, Union{Nothing, _ScatLegendAxis}}()
	axis_of(key::Symbol, side::Symbol) = get!(() -> _scat_legend_axis(p, eachindex(p.data), key, side), axes, key)
	linear(axis) = axis !== nothing && axis.kind === :linear
	if length(list) == 1 && !islog
		fields, type, ykey = only(list)
		if type == "bar" && !(string(get(p.layout.fields, :barmode, "")) in ("stack", "relative")) &&
				all(k -> get(fields, k, nothing) === nothing, (:base, :offset, :width, :error_x, :error_y)) &&
				linear(axis_of(xkey, :x)) && linear(axis_of(ykey, :y))
			pos, val = _scat_legend_horizontal(fields, type) ? (:y, :x) : (:x, :y)
			gap_key, default = _SCAT_LEGEND_BLOCK_LAYOUT[type]
			gap = something(_scat_legend_number(get(p.layout.fields, gap_key, nothing)), default)
			extent = _fin_simple_bar_extent(get(fields, pos, nothing), get(fields, val, nothing), letter === val, gap)
			if extent !== nothing
				a, b = extent
				extend!(a, b, false)
				letter === val && a != 0 && extend!(a, a, true)
				letter === val && b != 0 && extend!(b, b, true)
				return nothing
			end
		end
	end
	series = _ScatLegendSeries[]
	ok, _, _ = _scat_legend_block_series!(series, Float64[], Dict{Symbol, Bool}(), Set{Symbol}(), p, list, xkey, axis_of)
	along_values = [letter === (_scat_legend_horizontal(fields, type) ? :x : :y) for (fields, type, _) in list]
	if ok
		back(v) = islog ? exp10(v) : v
		padded = all(along_values)
		for (_, us, vs, _, _) in series
			extent = _fin_values_extent(letter === :x ? us : vs, false)
			extent isa Tuple || continue
			a, b = back(extent[1]), back(extent[2])
			extend!(a, b, false)
			padded && a != 0 && extend!(a, a, true)
			padded && b != 0 && extend!(b, b, true)
		end
		return nothing
	end
	for ((fields, type, _), along) in zip(list, along_values)
		along && type == "bar" && !islog && extend!(0.0, 0.0, false)
		_fin_extend_values!(extend!, get(fields, letter, nothing), get(fields, Symbol(:error_, letter), nothing), along)
	end
	return nothing
end

# The running totals of a waterfall trace.
function _fin_waterfall_levels(fields, letter::Symbol)
	values, measures = get(fields, letter, nothing), get(fields, :measure, nothing)
	level = Float64(something(_scat_legend_number(get(fields, :base, nothing)), 0.0))
	return values isa AbstractVector ? _fin_waterfall_levels(level, values, measures) : [level]
end
# (A method of its own, so that the loop runs on concrete types.)
function _fin_waterfall_levels(level::Float64, values::AbstractVector, measures)
	levels = [level]
	sizehint!(levels, length(values) + 1)
	for (index, v) in enumerate(values)
		measure = measures isa AbstractVector && index <= length(measures) ? string(measures[index]) : "relative"
		step = _fin_isfinite_real(v) ? Float64(v) : 0.0
		measure in ("absolute", "a") ? (level = step) : measure in ("total", "t") || (level += step)
		push!(levels, level)
	end
	return levels
end

# The highest bar of a histogram trace, `nothing` when its bins are not known.
function _fin_histogram_top(fields, samples)
	bins = _fin_histogram_bins(fields, samples)
	return bins === nothing ? nothing : maximum(bins[3])
end

# `(start, size, heights)` of the bars of a histogram trace, as plotly.js bins it
# (axes.js `autoBin`: bins of 2 σ / n^0.4, rounded up to 1, 2 or 5 times a power of
# ten; its shift of the bin edges is not followed). `nothing` for a trace that
# adds up other values than counts, or without numbers.
function _fin_histogram_bins(fields, samples)
	(samples isa AbstractVector{<:Real} && something(_fin_string(get(fields, :histfunc, nothing)), "count") == "count") || return nothing
	extent = _fin_values_extent(samples, false)
	extent isa Tuple || return nothing
	lo, hi = Float64(extent[1]), Float64(extent[2])
	bins = something(get(fields, :xbins, nothing), get(fields, :ybins, nothing), Some(nothing))
	size, first = _cmn_mapping_get(bins, :size), _cmn_mapping_get(bins, :start)
	n = count(isfinite, samples)
	if !(_fin_isfinite_real(size) && size > 0)
		given = something(get(fields, :nbinsx, nothing), get(fields, :nbinsy, nothing), Some(nothing))
		rough = _fin_isfinite_real(given) && given > 0 ? (hi - lo) / given :
			2 * _fin_deviation(samples) / n^0.4
		size = isfinite(rough) && rough > 0 ? _fin_plotly_step(Float64(rough)) : 1.0
	end
	size = Float64(size)
	start = _fin_isfinite_real(first) ? Float64(first) : size * floor(lo / size)
	number = (hi - start) / size
	number < 1e6 || return nothing
	filled = zeros(Int, max(floor(Int, number), 0) + 1)
	total = _fin_fill_bins!(filled, samples, start, size)
	total == 0 && return nothing
	_cmn_mapping_get(get(fields, :cumulative, nothing), :enabled) === true && cumsum!(filled, filled)
	norm = something(_fin_string(get(fields, :histnorm, nothing)), "")
	scale = norm == "percent" ? 100 / total : norm == "probability" ? 1 / total :
		norm == "density" ? 1 / size : norm == "probability density" ? 1 / total / size : 1.0
	return start, size, filled .* scale
end

# Count `samples` into bins of `size` from `start`; the number counted. A function
# of its own, so that the loop runs on concrete types.
function _fin_fill_bins!(filled::Vector{Int}, samples, start::Float64, size::Float64)
	total = 0
	for v in samples
		(isfinite(v) && v >= start) || continue
		filled[floor(Int, (v - start) / size) + 1] += 1
		total += 1
	end
	return total
end

# The standard deviation of the finite numbers of `samples` (Welford's update).
function _fin_deviation(samples)
	n, mean, sum = 0, 0.0, 0.0
	for v in samples
		isfinite(v) || continue
		n += 1
		step = v - mean
		mean += step / n
		sum += step * (v - mean)
	end
	return n > 1 ? sqrt(sum / (n - 1)) : 0.0
end

# Date labels. plotly.js (axes.js `autoTicks`, `autoTickRound`, `formatDate`)
# picks a step of years, months, days, hours, ... from the span of the axis and
# writes what changes from tick to tick on the first line ("Sep 28", "18:00")
# and the rest below it, on the first tick and where it changes ("2024",
# "Sep 28, 2024"); years and months take one line.
const _FIN_DATE_DAY = 8.64e7
const _FIN_DATE_MONTH = 30.4375 * _FIN_DATE_DAY
const _FIN_DATE_YEAR = 365.25 * _FIN_DATE_DAY
const _FIN_DATE_STEPS = Float64[
	1e3 .* [1, 2, 5, 10, 15, 30]; 6e4 .* [1, 2, 5, 10, 15, 30]; 3.6e6 .* [1, 2, 3, 6, 12];
	_FIN_DATE_DAY .* [1, 2, 3, 7, 14]; _FIN_DATE_MONTH .* [1, 2, 3, 6]]

# Characters a d3 time format writes for a specifier, as text of that width.
const _FIN_DATE_SPECIFIERS = Dict('Y' => "2028", 'G' => "2028", 'y' => "28", 'B' => "September", 'b' => "Sep", 'h' => "Sep",
	'A' => "Wednesday", 'a' => "Wed", 'j' => "268", 'f' => "000000", 'L' => "000", 'p' => "AM", 'n' => "<br>", '%' => "%",
	'c' => "9/28/2028, 08:08:08 AM", 'x' => "9/28/2028", 'X' => "08:08:08 AM", 's' => "1700000000", 'Q' => "1700000000000", 'q' => "3",
	'u' => "3", 'w' => "3")

# `(step, label)`: the ms between the ticks of a date axis showing [lo, hi]
# over `len` px and its widest label, lines parted by `<br>`; `nothing` when
# the range is not known.
function _fin_date_label(axis, lo::Float64, hi::Float64, len::Float64, vertical::Bool)
	(isfinite(lo) && isfinite(hi) && hi > lo) || return nothing
	rough = (hi - lo) / (clamp(len / (vertical ? 40.0 : 80.0), 4.0, 9.0) + 1)
	dtick = _cmn_mapping_get(axis, :dtick)
	months = dtick isa AbstractString && startswith(dtick, "M") ? tryparse(Float64, SubString(dtick, 2)) : nothing
	step = if months !== nothing && months > 0
		months * _FIN_DATE_MONTH
	elseif _fin_isfinite_real(dtick) && dtick > 0
		Float64(dtick)
	elseif 2 * rough > _FIN_DATE_YEAR
		_fin_plotly_step(rough / _FIN_DATE_YEAR) * _FIN_DATE_YEAR
	else
		index = findfirst(>(rough), _FIN_DATE_STEPS)
		index === nothing ? _FIN_DATE_YEAR : _FIN_DATE_STEPS[index]
	end
	format = _fin_string(_cmn_mapping_get(axis, :tickformat))
	if format !== nothing && !isempty(format)
		label = replace(format, '\n' => "<br>",
			r"%[-_0]?([0-9]?[A-Za-z%])" => m -> get(_FIN_DATE_SPECIFIERS, last(m), "28"))
		return (step, label)
	end
	years = step / _FIN_DATE_YEAR
	years >= 1 - 1e-9 && abs(years - round(years)) < 1e-9 && return (step, "2028")
	step >= _FIN_DATE_MONTH - 1e-3 && return (step, "Sep 2028")
	step >= _FIN_DATE_DAY && return (step, "Sep 28<br>2028")
	step >= 6e4 && return (step, "00:00<br>Sep 28, 2028")
	return (step, "00:00:00<br>Sep 28, 2028")
end

# The range (ms) a date axis shows: its fixed range, else the extent of its data.
function _fin_date_range(layout::Layout, key::Symbol, data::_FinTickData)
	axis = get(layout.fields, key, nothing)
	range = _fin_field(axis, :range)
	if (range isa AbstractVector || range isa Tuple) && length(range) == 2 && _fin_field(axis, :autorange) in (nothing, false)
		ends = map(v -> v isa Real ? Float64(v) : _scat_legend_date_ms(v), range)
		all(!isnothing, ends) && return minmax(ends[1], ends[2])
	end
	return (data.lo, data.hi)
end

# The CSS family the tick labels of `axis` are drawn in, `nothing` for plotly's.
_fin_tick_family(layout::Layout, axis) = something(_fin_string(_cmn_mapping_get(_cmn_mapping_get(axis, :tickfont), :family)),
	_fin_string(_cmn_mapping_get(get(layout.fields, :font, nothing), :family)), Some(nothing))

# The metrics of the faces the tick labels of axis `key` may be drawn in.
_fin_tick_faces(layout::Layout, key::Symbol, accs) = _fin_kept(layout, accs, (:faces, key)) do
	_text_family_candidates(something(_fin_tick_family(layout, get(layout.fields, key, nothing)), _text_scope_family()))
end

# The labels of axis `key` at the ticks `step` apart (`_fin_number_labels`).
_fin_axis_numbers(layout::Layout, key::Symbol, accs, lo, hi, step, font) =
	_fin_kept(layout, accs, (:numbers, key, lo, hi, step, font)) do
		_fin_number_labels(get(layout.fields, key, nothing), lo, hi, step, font, _fin_tick_faces(layout, key, accs))
	end

# Most lines of a tick label of axis `key`, `len` px long.
function _fin_tick_lines(layout::Layout, key::Symbol, accs, len::Float64, vertical::Bool)
	axis = get(layout.fields, key, nothing)
	texts = _cmn_mapping_get(axis, :ticktext)
	(texts isa AbstractVector || texts isa Tuple) && !isempty(texts) &&
		return maximum(t -> t isa AbstractString && !startswith(t, '$') ? _fin_wrap_lines(t) : 1, texts)
	data = _fin_tick_data(layout, key, accs)
	data.kind === :category && return maximum(_fin_wrap_lines, data.names; init = 1)
	data.kind === :date || return 1
	label = _fin_date_label(axis, _fin_date_range(layout, key, data)..., len, vertical)
	return label === nothing ? 1 : _fin_wrap_lines(label[2])
end

# Width (px) of the widest tick label of y axis `key`, `len` px long.
function _fin_y_tick_width_px(layout::Layout, key::Symbol, accs, len::Float64)
	axis = get(layout.fields, key, nothing)
	_cmn_mapping_get(axis, :showticklabels) === false && return 0.0
	font = _fin_mapping_font_size(axis, :tickfont, _fin_font_size(layout))
	texts = _cmn_mapping_get(axis, :ticktext)
	data = _fin_tick_data(layout, key, accs)
	if data.kind !== :number && !((texts isa AbstractVector || texts isa Tuple) && !isempty(texts))
		family = _fin_tick_family(layout, axis)
		names = data.names
		if data.kind === :date
			label = _fin_date_label(axis, _fin_date_range(layout, key, data)..., len, true)
			names = label === nothing ? String[] : [label[2]]
		end
		isempty(names) || return get!(accs.memo, Symbol(:y_tick_width_, key, :_, font, :_, something(family, ""), :_, length(names), first(names))) do
			maximum(name -> _text_extent(name, font; family)[1], names)
		end
	end
	shown = _fin_shown_range(layout, key, accs)
	lo, hi = shown === nothing ? (NaN, NaN) : shown
	islog = _fin_axis_type(layout, key) == "log"
	if !islog && isfinite(hi - lo) && hi > lo
		labels = _fin_axis_numbers(layout, key, accs, lo, hi, _fin_tick_step(axis, lo, hi, len, true), font)
		labels === nothing || return labels.widest
	end
	return _fin_tick_chars(axis, lo, hi, len, islog, true) * 0.6 * font
end
