using Base64

@inline function _hex_nibble(byte::UInt8)
	0x30 <= byte <= 0x39 && return byte - 0x30
	0x41 <= byte <= 0x46 && return byte - 0x41 + 0x0a
	0x61 <= byte <= 0x66 && return byte - 0x61 + 0x0a
	throw(ArgumentError("invalid hexadecimal digit in percent escape: $(Char(byte))"))
end

# Decode percent-escapes into raw bytes. Work directly on UTF-8 code units so
# non-ASCII SVG text is preserved without allocating one temporary String per
# character. The first pass validates escapes and computes the exact output
# length; the second fills one right-sized result buffer.
function _urldecode_bytes(s::AbstractString)
	bytes = codeunits(s)
	n = length(bytes)
	output_length = 0
	i = 1
	while i <= n
		if bytes[i] == 0x25 && i + 2 <= n # '%'
			_hex_nibble(bytes[i + 1])
			_hex_nibble(bytes[i + 2])
			i += 3
		else
			i += 1
		end
		output_length += 1
	end

	out = Vector{UInt8}(undef, output_length)
	i = 1
	j = 1
	while i <= n
		if bytes[i] == 0x25 && i + 2 <= n # '%'
			hi = _hex_nibble(bytes[i + 1])
			lo = _hex_nibble(bytes[i + 2])
			@inbounds out[j] = (hi << 4) | lo
			i += 3
		else
			@inbounds out[j] = bytes[i]
			i += 1
		end
		j += 1
	end
	return out
end

const _BASE64_DECODE_CHUNK_BYTES = 64 * 1024

@inline function _is_base64_byte(byte::UInt8)
	return 0x41 <= byte <= 0x5a ||
		   0x61 <= byte <= 0x7a ||
		   0x30 <= byte <= 0x39 ||
		   byte == 0x2b ||
		   byte == 0x2f
end

# Validate the complete payload before writing any decoded bytes. Besides
# producing clearer errors than Base64DecodePipe, this keeps the destination
# unchanged when a malformed character occurs late in a large payload.
function _validate_base64_payload(payload::Union{String, SubString{String}})
	bytes = codeunits(payload)
	n = length(bytes)
	n == 0 && return nothing
	n % 4 == 0 || throw(ArgumentError("malformed base64 payload"))

	padding = bytes[n] == 0x3d ? 1 : 0 # '='
	if padding == 1 && bytes[n - 1] == 0x3d
		padding = 2
	end

	@inbounds for i in 1:(n - padding)
		_is_base64_byte(bytes[i]) ||
			throw(ArgumentError("malformed base64 payload"))
	end
	return nothing
end

function _write_base64_payload!(
	io::IO,
	payload::Union{String, SubString{String}},
)
	_validate_base64_payload(payload)
	isempty(payload) && return nothing

	decoded = Base64DecodePipe(IOBuffer(payload))
	# Bound temporary memory independently of image size while retaining enough
	# data per write to avoid excessive small-I/O overhead.
	buffer = Vector{UInt8}(
		undef,
		min(_BASE64_DECODE_CHUNK_BYTES, ncodeunits(payload)),
	)
	while !eof(decoded)
		n = readbytes!(decoded, buffer, length(buffer))
		n == 0 && break
		write(io, buffer)
	end
	return nothing
end

"""
	make_subplots(; kwargs...)

PlotlyJS-style subplot constructor. `rows::Integer = 1` and `cols::Integer = 1`
give the grid; the other keywords are forwarded to `PlotlyBase.Subplots` and
validated as in [`subplots`](@ref): `specs`, `shared_xaxes`, `shared_yaxes`,
`start_cell`, `subplot_titles`, `column_titles`, `row_titles`, `x_title`,
`y_title`, `insets`, `horizontal_spacing`, `vertical_spacing`, `column_widths`
and `row_heights` (PlotlyBase order). Returns a `Plot` with the package default
template and Cartesian axis styling applied; shared axes keep autoranging like
those of `subplots`. An unknown keyword or an invalid value is an
`ArgumentError("make_subplots: ...")`. For the MATLAB-like helper that returns
a mutable canvas, see [`subplots`](@ref).

```julia
fig = make_subplots(rows = 1, cols = 2, shared_yaxes = true)
add_trace!(fig, scatter(x = 1:3, y = [1, 3, 2]); row = 1, col = 1)
add_trace!(fig, scatter(x = 1:3, y = [2, 1, 3]); row = 1, col = 2)
```
"""
function make_subplots(; rows = 1, cols = 1, kwargs...)
	for (name, value) in ((:rows, rows), (:cols, cols))
		(value isa Integer && !(value isa Bool) && value >= 1) || throw(ArgumentError(
			"make_subplots: `$(name)` must be a positive integer; got $(repr(value)).",
		))
		value > typemax(Int) && throw(ArgumentError(
			"make_subplots: `$(name)` = $(value) exceeds $(typemax(Int)).",
		))
	end
	_subplots_check_grid_keywords(kwargs, "make_subplots")
	rows_i, cols_i = Int(rows), Int(cols)
	grid_kwargs = _subplots_grid_kwargs(rows_i, cols_i, nothing, nothing, kwargs; who = "make_subplots")
	_subplots_checked_insets(get(grid_kwargs, :insets, missing), rows_i, cols_i; who = "make_subplots")
	grid = try
		Subplots(; rows = rows_i, cols = cols_i, grid_kwargs...)
	catch err
		err isa AssertionError || rethrow()
		throw(ArgumentError("make_subplots: invalid grid option ($(err.msg))"))
	end
	for (name, sizes) in (
		("horizontal_spacing", getfield(grid, :_widths)),
		("vertical_spacing", getfield(grid, :_heights)),
	)
		all(size -> size > 0, sizes) || throw(ArgumentError(
			"make_subplots: `$(name)` leaves no room for the cells; use a smaller value.",
		))
	end
	fig = plot(_plotlysupply_subplot_layout(grid))
	p = _plot_obj(fig)
	# Also applies the default Cartesian axis styling (see api.jl).
	_apply_default_template!(p)
	# Shared axes: every `matches` group autoranges (see finalize.jl), so the
	# figure is returned settled.
	_finalize_figure!(p)
	_refresh!(fig)
	return fig
end

"""
	mgrid(arrays...)

Build broadcasted coordinate grids from 1-D `arrays`, NumPy `mgrid`-style. For
inputs of lengths `(n₁, n₂, …)` returns a vector of arrays each of shape
`(n₁, n₂, …)`, where the `i`-th output varies along its `i`-th dimension. The
element type of each input is preserved. Every argument must be an
`AbstractVector` (a vector or range); anything else, or no argument at all, is
an `ArgumentError`.

```julia
X, Y = mgrid(1:3, 1:2)   # X[i,j] = i, Y[i,j] = j
```
"""
function mgrid(arrays...)
	isempty(arrays) && throw(ArgumentError("mgrid: give at least one 1-D array of coordinates."))
	for (k, a) in enumerate(arrays)
		a isa AbstractVector || throw(ArgumentError(
			"mgrid: argument $(k) must be a 1-D array (a vector or range) of coordinates; got " *
			(a isa AbstractArray ? "a $(ndims(a))-dimensional $(typeof(a))." : "a $(typeof(a))."),
		))
	end
	lengths = collect(length.(arrays))
	ones_vec = ones(Int, length(arrays))
	grids = map(eachindex(arrays)) do i
		repeats = copy(lengths)
		repeats[i] = 1

		shape = copy(ones_vec)
		shape[i] = lengths[i]
		# `repeat(...; outer)` preserves the element type (the old `.* ones(...)`
		# trick force-promoted integer inputs to Float64 and yielded Vector{Any}).
		repeat(reshape(collect(arrays[i]), shape...); outer = repeats)
	end
	return collect(grids)
end

# ── savefig: formats, options and validation ────────────────────────

const _SAVEFIG_FORMATS = ("png", "jpeg", "tiff", "svg", "pdf", "eps", "html", "json")
# Formats drawn by plotly.js in the hidden Electron export window.
const _RENDERER_FORMATS = ("png", "jpeg", "tiff", "svg", "pdf", "eps")
# Formats captured as one image from the export window (TIFF is encoded from
# the PNG capture).
const _IMAGE_FORMATS = ("png", "jpeg", "tiff", "svg")
const _RASTER_FORMATS = ("png", "jpeg", "tiff")
const _EXPORT_KW = (
	:width,
	:height,
	:scale,
	:units,
	:dpi,
	:deterministic,
	:background,
	:tight,
	:timeout,
	:fonts,
)
const _EXPORT_FONT_MODES = (:auto, :embed, :outline)
# JPEG quality passed to canvas.toDataURL: Chromium's default, which
# plotly.js's toImage used by passing none (the export window's toDataURL
# with no quality and with 0.92 gave identical bytes), now stated explicitly
# so the documented quality does not depend on the browser default.
const _JPEG_QUALITY = 0.92
# Resolution of a TIFF export that gives neither `dpi` nor `scale`: TIFF is the
# raster format journals ask for, and 300 dpi is their usual minimum for
# figures (a 96-dpi TIFF would be unusable for print).
const _DEFAULT_TIFF_DPI = 300.0
# plotly.js declares layout.width/height with `min: 10` and silently replaces
# smaller values by its 700 x 450 default, so smaller export sizes are rejected.
const _PLOTLY_MIN_LAYOUT_PX = 10.0
# Export size used when neither the keywords nor layout.width/height give one
# (the 1.x default).
const _DEFAULT_EXPORT_WIDTH_PX = 700.0
const _DEFAULT_EXPORT_HEIGHT_PX = 500.0
# Bound on each renderer step (drawing, printToPDF, Ghostscript). It is large
# enough for multi-million-point figures and exists so a figure that can never
# finish drawing (e.g. a map style that never loads) cannot hold the export
# window, and its lock, forever.
const _DEFAULT_EXPORT_TIMEOUT_S = 300.0
const _TRANSPARENT_BACKGROUND = "rgba(0,0,0,0)"
# JSON has no NaN/Infinity. plotly.js treats `null` in data arrays as a gap,
# exactly like a non-finite number, so non-finite values are written as null.
# Rationals are written as numbers (`_PLOTLY_JSON_STYLE`, src/api.jl).
const _JSON_NONFINITE_AS_NULL = (allownan = true, nan = "null", inf = "null", ninf = "null", _PLOTLY_JSON_STYLE...)

# A `Plot` of generic traces: what PlotlySupply and `Plot(...)` build.
const _GenericTracePlot = Plot{<:AbstractVector{<:GenericTrace}}

# `json` of a figure (JSON.jl's function, which PlotlyBase re-exports): the
# plotly figure JSON with non-finite numbers written as `null` (plotly.js draws
# them as gaps), as `savefig(...; format = "json")` writes it, where JSON.jl
# alone raises on NaN/Inf. `kwargs` are JSON.jl's; the non-finite keywords may
# be overridden. A window or grid serialises its plotly figure, not its fields.
const _JSON_WRITE_KEYWORDS = Tuple(unique((:pretty, fieldnames(JSON.WriteOptions)...)))
_check_json_keywords(kwargs) = _compat_reject_keywords("json", kwargs, _JSON_WRITE_KEYWORDS)
function JSON.json(p::_GenericTracePlot; kwargs...)
	_check_json_keywords(kwargs)
	return invoke(JSON.json, Tuple{Any}, p; _JSON_NONFINITE_AS_NULL..., kwargs...)
end
function JSON.json(io::IO, p::_GenericTracePlot; kwargs...)
	_check_json_keywords(kwargs)
	return invoke(JSON.json, Tuple{IO, Any}, io, p; _JSON_NONFINITE_AS_NULL..., kwargs...)
end
JSON.json(fig::Union{SyncPlot, SubplotFigure}; kwargs...) =
	JSON.json(_plot_obj(fig); kwargs...)
JSON.json(io::IO, fig::Union{SyncPlot, SubplotFigure}; kwargs...) =
	JSON.json(io, _plot_obj(fig); kwargs...)
function JSON.json(fig::Union{_GenericTracePlot, SyncPlot, SubplotFigure}, indent::Integer; kwargs...)
	(indent isa Bool || indent < 0) && throw(ArgumentError(
		"json: the indent must be a non-negative integer; got $(repr(indent)).",
	))
	haskey(kwargs, :pretty) && throw(ArgumentError(
		"json: pass the indent positionally or as `pretty`, not both.",
	))
	return JSON.json(fig; pretty = Int(indent), kwargs...)
end

# Plots built by PlotlySupply (and `Plot(...)` of generic traces) serialise
# non-finite numbers as `null` in every JSON route: `savejson`, `print` and
# `string` of a figure, and the plotly JSON MIME type. These methods are
# narrower than PlotlyBase's (a `Plot` of any trace vector), so they extend
# rather than replace them.
function PlotlyBase.savejson(p::_GenericTracePlot, filename::AbstractString; kwargs...)
	_compat_reject_keywords("savejson", kwargs)
	lowercase(splitext(filename)[2]) == ".json" || throw(ArgumentError(
		"savejson: the file name must end in .json; use savefig for other formats.",
	))
	# The destination is checked here so its errors name savejson.
	_resolve_savefig_target(filename; who = "savejson")
	savefig(filename, p; format = "json")
	return p
end
Base.print(io::IO, p::_GenericTracePlot) = (JSON.json(io, p; _JSON_NONFINITE_AS_NULL...); nothing)

# `p` for a stock plotly.js (Jupyter, VS Code, Documenter, readers of a JSON
# export), as a copy when something has to change: 3-D scenes are framed for its
# fixed label distances (`_s3_stock_copy`), axes state what the patched copy
# does by default (plotlyjs_compat_asset.jl: `secondary_ticks`,
# `overflow_labels`), a math title at the top edge gets the pad that puts it on
# the line of a plain one, and colorbar tick labels hold no math, which a stock
# plotly.js never finishes drawing (the page stays empty).
function _stock_copy(p::Plot; size = nothing, pan::Bool = true)
	stock = _s3_stock_copy(p; size, pan)
	layout_updates = Pair{Symbol, Any}[]
	for (key, value) in p.layout.fields
		_automatic_secondary_ticks(p.layout, key, value) && push!(layout_updates, Symbol(key, :_tickmode) => "auto")
		_keeps_overflow_labels(p.layout, key, value) && push!(layout_updates, Symbol(key, :_ticklabeloverflow) => "allow")
		startswith(String(key), "coloraxis") || continue
		labels = _stock_bar_labels(_cmn_mapping_get(value, :colorbar))
		labels === nothing || push!(layout_updates, Symbol(key, :_colorbar_ticktext) => labels)
	end
	pad = _stock_title_pad(p)
	pad === nothing || push!(layout_updates, :title_pad_t => pad)
	trace_updates = Tuple{Int, Symbol, Any}[]
	for (index, trace) in enumerate(p.data), path in ((:colorbar,), (:marker, :colorbar), (:line, :colorbar))
		labels = _stock_bar_labels(foldl(_cmn_mapping_get, path; init = trace.fields))
		labels === nothing || push!(trace_updates, (index, Symbol(join(path, "_"), :_ticktext), labels))
	end
	stock = _with_current_frames(stock)
	isempty(layout_updates) && isempty(trace_updates) && return stock
	stock.layout === p.layout && (stock = Plot(copy(p.data), deepcopy(p.layout), stock.frames; config = p.config))
	for (name, value) in layout_updates
		stock.layout[name] = value
	end
	for (index, name, labels) in trace_updates
		stock.data[index] === p.data[index] &&
			(stock.data[index] = _clone_trace_for_mutation(p.data[index], IdDict{Any, Any}()))
		stock.data[index][name] = labels
	end
	return stock
end

# `title.pad.t` (px) that gives a math title hung from the top edge the baseline
# of a plain one in a stock plotly.js; `nothing` for any other title. A plain
# title has its baseline 0.7 em below its anchor. The box of a formula is centred
# a quarter em above the anchor instead (svg_text_utils.js), which cut it off at
# the edge of the page.
function _stock_title_pad(p::Plot)
	title = _text_title_dict(p)
	(title !== nothing && startswith(title[:text], '$') && get(title, :yanchor, nothing) == "top") || return nothing
	size = _legend_title_font_size(p, title)
	family = something(_fin_string(_cmn_mapping_get(get(title, :font, nothing), :family)), _text_scope_family())
	(_, math, display) = first(_text_math_segments(title[:text]))
	box = _text_math_box(math, _text_drawn_family(family), _text_math_font(), _text_inherits_text_font(), display)
	pad = something(_legend_real(_cmn_mapping_get(get(title, :pad, nothing), :t)), 0.0)
	return round(pad + size * (0.95 - (box.h - box.d) / 2); digits = 2)
end

# The tick labels of a colorbar with their math in Unicode; `nothing` when
# they hold none.
function _stock_bar_labels(bar)
	labels = _cmn_mapping_get(bar, :ticktext)
	labels isa AbstractVector || return nothing
	has_math(label) = label isa AbstractString && occursin(_HTML_MATH_PATTERN, label)
	any(has_math, labels) || return nothing
	return map(labels) do label
		has_math(label) || return label
		try
			return _math_to_plain(String(label))
		catch err
			err isa ArgumentError || rethrow()
			return replace(label, '$' => "&#36;")      # TeX that cannot be read: its source
		end
	end
end

# Whether the margin grows to hold the tick labels of an axis (`automargin`),
# so that none has to be left out at the edge of the page. Labels inside the
# axes are left out past its ends, as plotly.js does by default.
function _keeps_overflow_labels(layout::Layout, key::Symbol, axis)
	occursin(r"^[xy]axis\d*$", String(key)) || return false
	template_axis = _axes_template_entry(layout, startswith(String(key), "x") ? :xaxis : :yaxis)
	value(name) = something(_cmn_mapping_get(axis, name), _cmn_mapping_get(template_axis, name), Some(nothing))
	return value(:automargin) === true && value(:ticklabeloverflow) === nothing &&
		!occursin("inside", string(value(:ticklabelposition)))
end

function _automatic_secondary_ticks(layout::Layout, key::Symbol, axis)
	over = _cmn_mapping_get(axis, :overlaying)
	over isa Union{AbstractString, Symbol} && occursin(r"^[xy]\d*$", String(over)) || return false
	template_axis = _axes_template_entry(layout, startswith(String(key), "x") ? :xaxis : :yaxis)
	return all((:tickmode, :tickvals, :dtick)) do name
		_cmn_mapping_get(axis, name) === nothing && _cmn_mapping_get(template_axis, name) === nothing
	end
end

# The figure a notebook shows: settled like an exported one (a `Plot` built by
# hand is not, and may hold spellings plotly.js 4 no longer reads), for a stock
# plotly.js.
function _notebook_copy(p::Plot)
	settled = _settled_commit_copy(p, p.data, p.layout)
	stock = _stock_copy(settled === nothing ? p : settled)
	_has_placed_boxes(stock.layout) || return stock
	size = Dict(zip((:width, :height), _fin_layout_size(stock.layout)))
	filter!(((name, _),) -> get(stock.layout.fields, name, nothing) === nothing, size)
	isempty(size) && return stock
	layout = _clone_layout_for_mutation(stock.layout, IdDict{Any, Any}())
	merge!(layout.fields, size)
	return Plot(stock.data, layout, stock.frames; config = stock.config)
end

# Whether texts, legends or insets stand at an equal-aspect plot. That plot has the
# computed place only at the computed figure size. A stock plotly.js, which cannot
# move them with it, therefore gets that size and does not fill the page.
function _has_placed_boxes(layout::Layout)
	record = _fin_meta_get(layout, _LT_BOXES_KEY)
	record isa AbstractDict && !isempty(record) && return true
	return _fin_meta_get(layout, _FIN_INSET_KEY) !== nothing &&
		any(((key, axis),) -> _fin_is_axis_key(key) && _fin_field(axis, :scaleanchor) !== nothing, layout.fields)
end

Base.show(io::IO, ::MIME"application/vnd.plotly.v1+json", p::_GenericTracePlot) =
	(JSON.json(io, _notebook_copy(p); _JSON_NONFINITE_AS_NULL...); nothing)

# The lowered (plain Dict/Array) form of a figure part, with every non-finite
# number replaced by `nothing` (JSON `null`, which plotly.js draws as a gap).
_nonfinite_as_nothing(x::AbstractFloat) = isfinite(x) ? x : nothing
_nonfinite_as_nothing(x::AbstractDict) = Dict{Any,Any}(k => _nonfinite_as_nothing(v) for (k, v) in pairs(x))
_nonfinite_as_nothing(x::AbstractArray{<:Union{Integer,AbstractString,Nothing,Missing}}) = x
_nonfinite_as_nothing(x::Union{AbstractArray,Tuple}) = map(_nonfinite_as_nothing, x)
_nonfinite_as_nothing(x) = x

# Notebooks, Documenter pages and VS Code show a figure through the text/html MIME
# type. The output is a fragment that loads the plotly.js version of this package
# from its CDN, once per page. It is the stock plotly.js (`_stock_copy`). Every
# show has its own div id, so a page can show one figure several times.
function Base.show(io::IO, ::MIME"text/html", p::_GenericTracePlot)
	figure = merge(_html_figure(_notebook_copy(p)), (divid = string(PlotlyBase.uuid4()),))
	figure.config[:showSendToCloud] = false
	print(io, """
$(_html_figure_div(figure))
<script type="text/javascript">
(function () {
  var page = window.__plotlysupplyPlotlyJS || (window.__plotlysupplyPlotlyJS = {});
  var url = $(_json_html(_PLOTLY_CDN_URL));
  var plotly = page[url] || (page[url] = new Promise(function (resolve, reject) {
    if (window.Plotly && window.Plotly.version === $(_json_html(_PLOTLYJS_VERSION))) { resolve(); return; }
    var script = document.createElement("script");
    script.src = url;
    script.charset = "utf-8";
    script.onload = resolve;
    script.onerror = function () { delete page[url]; reject(new Error("plotly.js could not be loaded from " + url)); };
    document.head.appendChild(script);
  }));
  plotly.then(function () {
$(_html_draw_script(figure))
  });
})();
</script>
""")
	return nothing
end

struct _ExportOptions
	width::Float64          # layout width in CSS px
	height::Float64         # layout height in CSS px
	scale::Float64          # user magnification (1 when absent)
	dpi::Union{Nothing,Float64}
	deterministic::Bool
	background::Union{Nothing,String}
	tight::Bool
	timeout::Float64        # seconds per renderer step
	units::Symbol           # unit the caller gave sizes in (:px, :in, :cm, :mm, :pt)
	scale_given::Bool       # `scale` was passed explicitly
	fonts::Symbol           # :auto, :embed or :outline (pdf/eps text)
	sized::Bool             # the figure's style carries a physical size (D18)
end
_ExportOptions(width, height, scale, dpi, deterministic, background, tight, timeout, units, scale_given, fonts) =
	_ExportOptions(width, height, scale, dpi, deterministic, background, tight, timeout, units, scale_given, fonts, false)

struct _PreparedRendererExport
	data_js::String
	layout_js::String
	config_js::String
	options::_ExportOptions
	# Some text may hold math (a `\$...\$` pair): the export window loads
	# MathJax before drawing it.
	math::Bool
	# Some trace names places, which plotly.js looks up.
	places::Bool
end

_PreparedRendererExport(data_js::String, layout_js::String, config_js::String, options::_ExportOptions) =
	_PreparedRendererExport(
		data_js, layout_js, config_js, options,
		occursin(_HTML_MATH_PATTERN, layout_js) || occursin(_HTML_MATH_PATTERN, data_js),
		occursin("\"locations\":", data_js),
	)

# The lines of a draw script that load MathJax (once per window) before a figure
# with math is drawn (`_MATHJAX_LOADER_JS`). What went wrong is recorded in the
# page for `_EXPORT_NOTES_JS`.
_export_mathjax_js(prepared::_PreparedRendererExport) = prepared.math ? """
    window.__plotlysupplyTexErrors.length = 0;
    if (!(await window.__plotlysupplyLoadMathJax($(_mathjax_local_settings_js())))) window.__plotlysupplyMathJaxFailed = true;
""" : ""

# What went wrong while the export just captured was drawn: whether MathJax was
# loaded for every draw, the TeX it could not parse (`[source, message]` pairs),
# and the places it drew nothing for as `[place, reason]` pairs (patches
# `unknown_country`, `unknown_state`, `missing_outline`, `missing_feature`). The
# record is cleared for the next export.
const _EXPORT_NOTES_JS = """
(function () {
  const loaded = window.__plotlysupplyMathJaxFailed !== true, places = window.__plotlysupplyUnknownPlaces;
  window.__plotlysupplyMathJaxFailed = false;
  delete window.__plotlysupplyUnknownPlaces;
  return {loaded: loaded, errors: window.__plotlysupplyTexErrors.splice(0), places: places ? Array.from(places) : []};
})()
"""

# Set while exports cannot load MathJax: the warning is given once per such
# run of failures, and an export that typesets its math again ends the run.
const _EXPORT_MATHJAX_FAILING = Threads.Atomic{Bool}(false)

function _note_export(prepared::_PreparedRendererExport, result)
	if result["loaded"] === true
		prepared.math && (_EXPORT_MATHJAX_FAILING[] = false)
	elseif !Threads.atomic_xchg!(_EXPORT_MATHJAX_FAILING, true)
		@warn "savefig: MathJax $(_MATHJAX_VERSION) could not be loaded, so the math (`\$...\$`) of the " *
			"figure is drawn as TeX source. The next export with math tries again."
	end
	for (tex, message) in unique(Tuple(String.(pair)) for pair in result["errors"])
		@warn "savefig: MathJax could not typeset a label, so its TeX source is drawn: $message" label = "\$$tex\$"
	end
	places = [(String(place), String(reason)) for (place, reason) in result["places"]]
	# A map of one region holds the outlines of that region only, so a missing outline
	# says nothing there.
	occursin(r"\"scope\":\"(?!world)", prepared.layout_js) && filter!(entry -> entry[2] != "outline", places)
	for (reasons, what) in (
			(("country names", "USA-states"), "plotly.js does not know these locations, so nothing is drawn for them"),
			(("outline",), "the map has no outline of these locations, so nothing is drawn for them (a wrong code, " *
				"or a place too small for the map; `layout.geo.resolution = 50` has more places)"),
			(("geojson-id",), "the GeoJSON has no feature for these locations, so nothing is drawn for them"))
		names = [place for (place, reason) in places if reason in reasons]
		isempty(names) || @warn "savefig: $what: " * join(names, "; ")
	end
	return nothing
end

struct _PreparedDocumentExport
	plot::Plot
	options::_ExportOptions
end

struct _CapturedPDF
	tempdir::String
	path::String
	owner_state::Union{Nothing,_ExportState}
end

_CapturedPDF(tempdir::String, path::String) =
	_CapturedPDF(tempdir, path, nothing)

# Raised when a renderer step exceeds `timeout`; the export window is retired
# because the page may still be busy with the abandoned figure. A window whose
# printToPDF is still in flight must not be closed by request: Chromium then
# fails every later printToPDF of the application ("Printing failed"). Such a
# window closes itself once its print settles (`_wait_for_pdf_job`), and
# `window_closes_itself` tells `_export_outputs` only to forget it.
struct _ExportTimeoutError <: Exception
	message::String
	window_closes_itself::Bool
end

_ExportTimeoutError(message::String) = _ExportTimeoutError(message, false)

Base.showerror(io::IO, err::_ExportTimeoutError) = print(io, err.message)

# An unsupported format is invalid user input: `ArgumentError`.
function _validate_export_format(fmt)
	fmt isa Union{AbstractString,Symbol} || throw(ArgumentError(
		"savefig: `format` must be a string or a symbol; got $(repr(fmt)).",
	))
	name = lowercase(String(fmt))
	name == "jpg" && return "jpeg"
	name == "tif" && return "tiff"
	name in _SAVEFIG_FORMATS || throw(ArgumentError(
		"savefig: unsupported export format $(repr(name)). Supported: " *
		"png, jpeg (or jpg), tiff (or tif), svg, pdf, eps, html, json.",
	))
	return name
end

function _filename_export_format(
	filename::AbstractString,
	format,
)
	ext = lowercase(splitext(filename)[2])
	inferred = isempty(ext) ? "png" : String(lstrip(ext, '.'))
	return _validate_export_format(isnothing(format) ? inferred : format)
end

function _normalize_export_number(name::Symbol, value)
	value isa Real && !(value isa Bool) ||
		throw(ArgumentError("savefig: `$name` must be a positive, finite, non-Bool real number; got $(repr(value))."))
	number = try
		Float64(value)
	catch
		throw(ArgumentError("savefig: `$name` must be representable as a finite number."))
	end
	isfinite(number) && number > 0 ||
		throw(ArgumentError("savefig: `$name` must be a positive, finite, non-Bool real number; got $(repr(value))."))
	return number
end

function _export_flag(kwargs, name::Symbol, default::Bool)
	value = get(kwargs, name, default)
	value isa Bool ||
		throw(ArgumentError("savefig: `$name` must be true or false; got $(repr(value))."))
	return value
end

function _normalize_export_timeout(value)
	value === nothing && return _DEFAULT_EXPORT_TIMEOUT_S
	(value isa Real && !(value isa Bool)) ||
		throw(ArgumentError("savefig: `timeout` must be a positive number of seconds; got $(repr(value))."))
	seconds = Float64(value)
	# The renderer enforces the bound with a browser timer, whose delay is a
	# signed 32-bit millisecond count.
	isfinite(seconds) && 0 < seconds <= _SYNCPLOT_MAX_STARTUP_TIMEOUT_SECONDS ||
		throw(ArgumentError(
			"savefig: `timeout` must be positive, finite and at most " *
			"$(_SYNCPLOT_MAX_STARTUP_TIMEOUT_SECONDS) s; got $(value).",
		))
	return seconds
end

# The paper colour of an export: the colours the colour keywords take
# (`_parse_color`), written as plotly.js reads them (`_plotly_colour_text`). A
# check of its own took every Colors.jl name and wrote it as given, and
# plotly.js drew "navyblue", an X11 name it does not know, in its white
# default; "rgb(1.0, 0, 0)" reached plotly.js, which reads the channel 1.0 as
# 100 %, unchanged.
# A Colors.jl `Colorant` is taken as the colour keywords take it
# ("#RRGGBB" or "rgba(r,g,b,a)"); it was refused.
function _normalize_export_background(background)
	background === nothing && return nothing
	text = if background isa Symbol
		String(background)
	elseif background isa AbstractString
		String(strip(background))
	elseif background isa Colors.Colorant
		background
	else
		throw(ArgumentError(
			"savefig: `background` must be a colour string, a Symbol such as " *
			":white or :transparent, a Colors.jl Colorant, or nothing; got $(typeof(background)).",
		))
	end
	text isa AbstractString && lowercase(text) in ("transparent", "none") && return _TRANSPARENT_BACKGROUND
	parsed = try
		_parse_color(text, "savefig")
	catch err
		err isa ArgumentError || rethrow()
		throw(ArgumentError(
			"savefig: `background` $(repr(background)) is not a colour; use a colour " *
			"name (\"white\"), \"#rrggbb\", \"rgb(r,g,b)\"/\"rgba(r,g,b,a)\", a grey " *
			"level such as \"0.9\", a Colors.jl Colorant or :transparent.",
		))
	end
	return text isa Colors.Colorant ? _rgba_string(parsed) : _plotly_colour_text(text, parsed)
end

# layout.width/height when they hold a size plotly.js would honour, else `default`.
function _layout_export_px(p::Plot, key::Symbol, default::Float64)
	value = get(p.layout.fields, key, nothing)
	value isa Real && !(value isa Bool) || return default
	number = Float64(value)
	isfinite(number) && number >= _PLOTLY_MIN_LAYOUT_PX || return default
	return number
end

function _export_length(p::Plot, kwargs, key::Symbol, units::Symbol, default::Float64)
	value = get(kwargs, key, nothing)
	value === nothing && return _layout_export_px(p, key, default)
	number = _normalize_export_number(key, value)
	px = _physical_to_px(number, units)
	isfinite(px) || throw(ArgumentError("savefig: `$key` is too large."))
	px >= _PLOTLY_MIN_LAYOUT_PX || throw(ArgumentError(
		"savefig: `$key` = $(value) $(units) is $(px) px, below plotly.js's " *
		"$(Int(_PLOTLY_MIN_LAYOUT_PX)) px layout minimum.",
	))
	return px
end

# Size of a figure that carries no layout.width/height and gets no size
# keyword: the active style's default figure size (publication-style's
# `_style_default_figure_size`, CSS px), else the 1.x default 700 x 500 px.
# `p` is the figure being exported: the style it carries decides (K1); one
# that carries none is exported under the default look (sm-11).
_export_default_size(p::Plot) = _with_figure_style(_export_default_size, p)
function _export_default_size()
	isdefined(@__MODULE__, :_style_default_figure_size) ||
		return (_DEFAULT_EXPORT_WIDTH_PX, _DEFAULT_EXPORT_HEIGHT_PX)
	size = Base.invokelatest(_style_default_figure_size)
	valid(x) = x isa Real && !(x isa Bool) && isfinite(x) && x >= _PLOTLY_MIN_LAYOUT_PX
	size isa Tuple{Real,Real} && valid(size[1]) && valid(size[2]) || throw(ArgumentError(
		"savefig: the active style's default figure size $(repr(size)) is not a pair " *
		"of finite sizes of at least $(Int(_PLOTLY_MIN_LAYOUT_PX)) px.",
	))
	return (Float64(size[1]), Float64(size[2]))
end

function _normalize_export_fonts(value)
	value === nothing && return :auto
	value isa Symbol && value in _EXPORT_FONT_MODES && return value
	throw(ArgumentError(
		"savefig: `fonts` must be :auto, :embed or :outline; got $(repr(value)).",
	))
end

function _normalize_export_options(p::Plot, kwargs)
	for key in keys(kwargs)
		key in _EXPORT_KW || throw(ArgumentError(
			"savefig: unsupported keyword argument `$key`. Supported: format, " *
			"$(join(_EXPORT_KW, ", ")).",
		))
	end
	units = get(kwargs, :units, :px)
	units isa Symbol || throw(ArgumentError(
		"savefig: `units` must be :px, :in, :cm, :mm or :pt; got $(repr(units)).",
	))
	_export_units_per_inch(units, "savefig")
	default_width, default_height = _export_default_size(p)
	width = _export_length(p, kwargs, :width, units, default_width)
	height = _export_length(p, kwargs, :height, units, default_height)

	scale_value = get(kwargs, :scale, nothing)
	scale = scale_value === nothing ? 1.0 : _normalize_export_number(:scale, scale_value)
	dpi_value = get(kwargs, :dpi, nothing)
	dpi = dpi_value === nothing ? nothing : _validated_export_dpi(dpi_value, "savefig")
	dpi !== nothing && scale_value !== nothing && throw(ArgumentError(
		"savefig: pass either `dpi` or `scale`, not both (`dpi` sets the raster " *
		"scale to dpi / 96).",
	))
	sized = _export_style_is_sized(p)

	tight = _export_flag(kwargs, :tight, false)
	# `tight_layout!` comes from the sci style extension (sci/style.jl); a build
	# without it must fail here, before any file is touched.
	tight && !isdefined(@__MODULE__, :tight_layout!) && throw(ArgumentError(
		"savefig: `tight = true` requires `tight_layout!`, which this build does not define.",
	))

	return _ExportOptions(
		width,
		height,
		scale,
		dpi,
		_export_flag(kwargs, :deterministic, true),
		_normalize_export_background(get(kwargs, :background, nothing)),
		tight,
		_normalize_export_timeout(get(kwargs, :timeout, nothing)),
		units,
		scale_value !== nothing,
		_normalize_export_fonts(get(kwargs, :fonts, nothing)),
		sized,
	)
end

# Whether the style the figure carries (the default look when it carries none,
# sm-11) sets a physical figure width: every journal preset and any style registered
# with a width. Raster exports of such a figure default to 300 dpi (D18).
_export_style_is_sized(p::Plot) = _with_figure_style(p) do
	isdefined(@__MODULE__, :_active_style) || return false
	Base.invokelatest(_active_style).width > 0
end

# The resolution a raster export of `fmt` uses when the caller gave neither
# `dpi` nor `scale`: 300 dpi for TIFF always and for PNG/JPEG under a sized
# style; `nothing` otherwise (scale 1, 96 dpi).
function _default_raster_dpi(options::_ExportOptions, fmt::AbstractString)
	(options.dpi === nothing && !options.scale_given) || return nothing
	(fmt == "tiff" || (options.sized && fmt in _RASTER_FORMATS)) && return _DEFAULT_TIFF_DPI
	return nothing
end

# Magnification used for `fmt`: `dpi` sets the raster resolution (scale =
# dpi / 96) and leaves vector output at its physical size; a TIFF, and a PNG
# or JPEG of a sized journal style, without `dpi` or `scale` is drawn at 300 dpi.
function _format_scale(options::_ExportOptions, fmt::AbstractString)
	if options.dpi === nothing
		default = _default_raster_dpi(options, fmt)
		default === nothing || return default / _CSS_PX_PER_INCH
		return options.scale
	end
	return fmt in _RASTER_FORMATS ? options.dpi / _CSS_PX_PER_INCH : 1.0
end

# Resolution recorded in a raster file (PNG pHYs, JPEG JFIF density, TIFF
# X/YResolution): `dpi` when given, else 96 * scale whenever the size has a
# physical meaning (a TIFF, or `units` other than :px); `nothing` (no
# metadata, as in 1.x) for a pixel-sized PNG/JPEG.
function _format_dpi(options::_ExportOptions, fmt::AbstractString)
	fmt in _RASTER_FORMATS || return nothing
	options.dpi === nothing || return options.dpi
	(fmt == "tiff" || options.units !== :px || _default_raster_dpi(options, fmt) !== nothing) || return nothing
	return _CSS_PX_PER_INCH * _format_scale(options, fmt)
end

# Device pixels of a raster export of `fmt`: the layout size times the
# format's scale, rounded to the nearest pixel.
function _format_pixels(options::_ExportOptions, fmt::AbstractString)
	scale = _format_scale(options, fmt)
	w = _raster_pixels(options.width, scale)
	h = _raster_pixels(options.height, scale)
	# Chromium's CanvasRenderingContextHost::IsValidImageSize bounds the
	# canvas area independently of Skia's per-axis size limit.
	w <= _MAX_RASTER_AREA ÷ h || throw(ArgumentError(
		"savefig: the requested $(w) × $(h) px canvas exceeds the renderer's " *
		"pixel limit; reduce width, height, scale or dpi.",
	))
	return (w, h)
end

# ── savefig: the export copy ─────────────────────────────────────────
# The caller's figure is never mutated: `tight` runs on a deep copy, and
# backgrounds and deterministic trace uids are written into the freshly
# lowered JSON objects that are serialized for the renderer.

# `pan = false` for HTML/JSON documents: their scene cameras are not panned
# (centre at the box centre, the pivot of interactive rotation, Z43).
function _export_source(p::Plot, options::_ExportOptions; pan::Bool = true)
	options.tight || return _finalize_export_copy(p, options; pan = pan)
	options.tight || return p
	export_copy = _clone_plot_model(p)
	tight_layout!(export_copy)
	_finalize_figure!(export_copy; size = (options.width, options.height))
	_s3_refit_scenes!(export_copy, p, (options.width, options.height); pan = pan)
	pan && _fin_warn_crowded(export_copy, (options.width, options.height))
	return export_copy
end

function _lowered_get(object::AbstractDict, key::Symbol, default = nothing)
	haskey(object, key) && return object[key]
	haskey(object, String(key)) && return object[String(key)]
	return default
end

# Set `key`, removing a String spelling of the same key so the JSON output
# never carries it twice.
function _lowered_set!(object::AbstractDict, key::Symbol, value)
	haskey(object, String(key)) && delete!(object, String(key))
	object[key] = value
	return object
end

# Replace the nested object at `key` by a shallow copy (so objects the caller
# still owns are never written) and return the copy.
function _lowered_child!(object::AbstractDict, key::Symbol)
	child = _lowered_get(object, key)
	copied = child isa AbstractDict ? Dict{Any,Any}(child) : Dict{Any,Any}()
	_lowered_set!(object, key, copied)
	return copied
end

const _BACKGROUND_SUBPLOT_KEY = r"^(?:scene|polar|ternary|geo|smith)[0-9]*$"
# Trace type => (attribute naming its subplot, default subplot).
const _BACKGROUND_SUBPLOT_TRACES = Dict{String,Tuple{Symbol,String}}(
	"scatter3d" => (:scene, "scene"),
	"surface" => (:scene, "scene"),
	"mesh3d" => (:scene, "scene"),
	"cone" => (:scene, "scene"),
	"streamtube" => (:scene, "scene"),
	"volume" => (:scene, "scene"),
	"isosurface" => (:scene, "scene"),
	"scatterpolar" => (:subplot, "polar"),
	"scatterpolargl" => (:subplot, "polar"),
	"barpolar" => (:subplot, "polar"),
	"scatterternary" => (:subplot, "ternary"),
	"scattergeo" => (:geo, "geo"),
	"choropleth" => (:geo, "geo"),
	"scattersmith" => (:subplot, "smith"),
)

# `background` paints the figure (paper) background. `:transparent` also
# clears the plot area and every 3-D scene, polar, ternary, geo and smith
# background, so nothing opaque remains behind the data.
function _apply_export_background!(layout::AbstractDict, data::AbstractVector, background::String)
	transparent = background == _TRANSPARENT_BACKGROUND
	transparent && (background = _clear_page_colour(layout))
	_lowered_set!(layout, :paper_bgcolor, background)
	transparent || return layout
	_lowered_set!(layout, :plot_bgcolor, background)
	subplots = Set{String}()
	for key in keys(layout)
		name = string(key)
		occursin(_BACKGROUND_SUBPLOT_KEY, name) && push!(subplots, name)
	end
	for trace in data
		trace isa AbstractDict || continue
		spec = get(_BACKGROUND_SUBPLOT_TRACES, string(_lowered_get(trace, :type, "scatter")), nothing)
		spec === nothing && continue
		reference = _lowered_get(trace, spec[1], spec[2])
		reference isa AbstractString && occursin(_BACKGROUND_SUBPLOT_KEY, reference) &&
			push!(subplots, String(reference))
	end
	for name in subplots
		subplot = _lowered_child!(layout, Symbol(name))
		_lowered_set!(subplot, :bgcolor, background)
		# A 3-D scene also draws an opaque pane behind each axis (the
		# templates' `showbackground = true` with a white `backgroundcolor`):
		# under :transparent the panes are not drawn (exp-02).
		if startswith(name, "scene")
			for axis in (:xaxis, :yaxis, :zaxis)
				_lowered_set!(_lowered_child!(subplot, axis), :showbackground, false)
			end
		end
	end
	return layout
end

# The colour of the page (the figure's, its template's, white) with alpha 0. plotly.js
# picks ink by the page's colour also when nothing of it shows: on "rgba(0,0,0,0)" the
# links of a Sankey diagram were white.
function _clear_page_colour(layout::AbstractDict)
	# plotly.js draws a template given as a name as no template.
	template = _lowered_get(layout, :template)
	template = template isa AbstractDict ? something(_lowered_get(template, :layout), Dict()) : Dict()
	page = something(_lowered_get(layout, :paper_bgcolor), _lowered_get(template, :paper_bgcolor), "white")
	colour = try
		_parse_color(page, "savefig")
	catch err
		err isa ArgumentError || rethrow()
		return "rgba(255,255,255,0)"      # plotly.js draws a colour it cannot read as white
	end
	return _rgba_string((colour[1], colour[2], colour[3], 0.0))
end

# plotly.js derives SVG ids and colorbar classes from each trace's random
# `uid`. Fixed uids ("t0", "t1", …, skipping any uid the user set) make
# repeated exports byte-identical.
function _assign_export_uids!(data::AbstractVector)
	used = Set{String}()
	for trace in data
		trace isa AbstractDict || continue
		uid = _lowered_get(trace, :uid)
		uid === nothing || push!(used, string(uid))
	end
	counter = 0
	for trace in data
		trace isa AbstractDict || continue
		_lowered_get(trace, :uid) === nothing || continue
		candidate = "t$(counter)"
		while candidate in used
			counter += 1
			candidate = "t$(counter)"
		end
		counter += 1
		push!(used, candidate)
		_lowered_set!(trace, :uid, candidate)
	end
	return data
end

# ── typed arrays for the renderer ───────────────────────────────────
# A large dense numeric array (a 2000 x 2000 heatmap is 4 million numbers) costs
# far more as JSON text than as bytes: about 19 characters per number against
# 10.7 for base64 of a Float64, and the export window has to parse every digit.
# plotly.js (2.28 and later) reads a data array given
# as `{dtype, bdata, shape}`, so the arrays that carry the data of a trace are
# sent that way once they have `_EXPORT_TYPED_ARRAY_MIN` elements. Smaller
# arrays, other attributes and other element types (Int64, dates, strings, ...:
# plotly.js has no 64-bit integer dtype) stay JSON, as does everything on a
# big-endian host. The export window is the only consumer: html and json files
# keep plain JSON arrays.
const _EXPORT_TYPED_ARRAY_MIN = Ref(50_000)
const _EXPORT_TYPED_ARRAY_KEYS = (:x, :y, :z, :r, :theta, :lat, :lon, :customdata)

struct _TypedArrayPayload
	dtype::String
	bdata::String
	shape::Union{Nothing,String}
end

function JSON.lower(payload::_TypedArrayPayload)
	out = Dict{String,Any}("dtype" => payload.dtype, "bdata" => payload.bdata)
	payload.shape === nothing || (out["shape"] = payload.shape)
	return out
end

_typed_array_dtype(::Type{Float64}) = "f8"
_typed_array_dtype(::Type{Float32}) = "f4"
_typed_array_dtype(::Type{Int32}) = "i4"
_typed_array_dtype(::Type{Int16}) = "i2"
_typed_array_dtype(::Type{Int8}) = "i1"
_typed_array_dtype(::Type{UInt32}) = "u4"
_typed_array_dtype(::Type{UInt16}) = "u2"
_typed_array_dtype(::Type{UInt8}) = "u1"
_typed_array_dtype(::Type) = nothing

# The payload for `value`, or `nothing` when it stays JSON. JSON.jl writes a
# matrix as an array of its columns (`[[1,4],[2,5],[3,6]]` for `[1 2 3; 4 5 6]`),
# so the typed array has the same layout: the bytes are the matrix in memory
# order and `shape` is "columns, rows".
function _typed_array_payload(value)
	ENDIAN_BOM == 0x04030201 || return nothing
	value isa AbstractArray || return nothing
	ndims(value) in (1, 2) || return nothing
	length(value) >= _EXPORT_TYPED_ARRAY_MIN[] || return nothing
	dtype = _typed_array_dtype(eltype(value))
	dtype === nothing && return nothing
	dense = value isa DenseArray ? value : collect(value)
	flat = vec(dense)
	shape = ndims(value) == 2 ? "$(size(value, 2)), $(size(value, 1))" : nothing
	return _TypedArrayPayload(dtype, Base64.base64encode(flat), shape)
end

# `data` (lowered traces) with the large data arrays of each trace replaced by
# typed-array payloads. A trace that changes is copied; the figure is not touched.
function _export_typed_arrays(data::AbstractVector)
	out = Any[]
	sizehint!(out, length(data))
	for trace in data
		changed = nothing
		if trace isa AbstractDict
			for key in _EXPORT_TYPED_ARRAY_KEYS, name in (key, String(key))
				haskey(trace, name) || continue
				payload = _typed_array_payload(trace[name])
				payload === nothing && continue
				changed === nothing && (changed = copy(trace))
				changed[name] = payload
			end
		end
		push!(out, changed === nothing ? trace : changed)
	end
	return out
end

function _prepare_renderer_export(
	p::Plot,
	kwargs;
	options::Union{Nothing,_ExportOptions} = nothing,
	source::Union{Nothing,Plot} = nothing,
)
	resolved = options === nothing ? _normalize_export_options(p, kwargs) : options
	figure = source === nothing ? _export_source(p, resolved) : source
	data = Any[JSON.lower(trace) for trace in figure.data]
	layout = JSON.lower(figure.layout)
	resolved.background === nothing ||
		_apply_export_background!(layout, data, resolved.background)
	resolved.deterministic && _assign_export_uids!(data)
	_scat_export_line_simplify!(data)
	return _PreparedRendererExport(
		_json_js(_export_typed_arrays(data)),
		_json_js(layout),
		_json_js(figure.config),
		resolved,
	)
end

# The options of an html/json document: the size keywords are validated but
# ignored (documented), so the document is fitted at the figure's own size,
# the size savefig uses when it gets no size keyword.
function _document_export_options(p::Plot, options::_ExportOptions)
	default_width, default_height = _export_default_size(p)
	width = _layout_export_px(p, :width, default_width)
	height = _layout_export_px(p, :height, default_height)
	width == options.width && height == options.height && return options
	return _ExportOptions(
		width, height, options.scale, options.dpi, options.deterministic,
		options.background, options.tight, options.timeout, options.units,
		options.scale_given, options.fonts, options.sized,
	)
end

function _prepare_document_export(
	p::Plot,
	kwargs;
	options::Union{Nothing,_ExportOptions} = nothing,
	source::Union{Nothing,Plot} = nothing,
)
	resolved = _document_export_options(p, options === nothing ? _normalize_export_options(p, kwargs) : options)
	figure = source === nothing ? _export_source(p, resolved; pan = false) : source
	# The export copy is a new Plot with a new random div id; the page keeps the
	# figure's own id so two exports of one figure are the same bytes.
	figure === p || (figure.divid = p.divid)
	return _PreparedDocumentExport(figure, resolved)
end

# Validate everything for `formats` (keywords, Ghostscript for EPS and for
# `fonts = :outline` PDF) and build the export copy once. Nothing is drawn and
# no destination is touched.
function _prepare_export(p::Plot, formats, kwargs)
	options = _normalize_export_options(p, kwargs)
	for fmt in formats
		fmt in _RENDERER_FORMATS || continue
		scale = _format_scale(options, fmt)
		for (name, size) in (("width", options.width), ("height", options.height))
			scaled = size * scale
			isfinite(scaled) || throw(ArgumentError(
				"savefig: $(name) * scale must be finite; got $(size) * $(scale).",
			))
			scaled >= 1 || throw(ArgumentError(
				"savefig: $(name) * scale must be at least 1 px; got $(scaled).",
			))
		end
		fmt in _RASTER_FORMATS || continue
		_format_pixels(options, fmt)
		dpi = _format_dpi(options, fmt)
		dpi === nothing && continue
		if fmt == "png"
			_png_density_ppm(dpi)
		elseif fmt == "tiff"
			_tiff_rational(dpi)
		else
			_validated_export_dpi(dpi, "savefig")
		end
	end
	"eps" in formats && _ghostscript_command()
	"pdf" in formats && options.fonts === :outline && _ghostscript_command(; purpose = :outline)
	wants_renderer = any(in(_RENDERER_FORMATS), formats)
	wants_document = any(in(("html", "json")), formats)
	source = wants_renderer ? _export_source(p, options; pan = true) : nothing
	# A document is fitted at the figure's own size and keeps its scene
	# centres, so it shares the renderer copy only when both agree.
	document_options = _document_export_options(p, options)
	document_source = !wants_document ? nothing :
		(wants_renderer && document_options === options &&
		 !any(key -> key isa Symbol && occursin(_S3_SCENE_KEY, String(key)), keys(p.layout.fields))) ?
		source : _export_source(p, document_options; pan = false)
	renderer = wants_renderer ?
		_prepare_renderer_export(p, kwargs; options = options, source = source) : nothing
	document = wants_document ?
		_prepare_document_export(p, kwargs; options = options, source = document_source) : nothing
	return (renderer = renderer, document = document)
end

function _prepare_savefig(p::Plot, fmt::String, kwargs)
	prepared = _prepare_export(p, (fmt,), kwargs)
	return fmt in _RENDERER_FORMATS ? prepared.renderer : prepared.document
end

# ── savefig: HTML and JSON ──────────────────────────────────────────

# JSON for inline <script> blocks of a standalone HTML page. Besides writing
# non-finite numbers as null, every "<", ">" and "&" becomes a \u escape:
# those characters can only occur inside JSON strings, where the escape
# decodes to the same character, and without them no user text can form
# "</script>", "<!--" or "<script" and change how the HTML parser ends the
# block. U+2028/U+2029 are escaped for pre-ES2019 JavaScript parsers.
function _json_html(x)
	json = JSON.json(x; _JSON_NONFINITE_AS_NULL...)
	return replace(
		json,
		"<" => "\\u003c",
		">" => "\\u003e",
		"&" => "\\u0026",
		" " => "\\u2028",
		" " => "\\u2029",
	)
end

function _html_attribute(text::AbstractString)
	return replace(
		String(text),
		"&" => "&amp;",
		"<" => "&lt;",
		">" => "&gt;",
		"\"" => "&quot;",
		"'" => "&#39;",
	)
end

# CSS size of the figure div: layout.width/height in px when they are valid
# plotly sizes, else `default` (the figure then fills the page).
function _html_css_length(value, default::String)
	value isa Real && !(value isa Bool) || return default
	number = Float64(value)
	isfinite(number) && number >= _PLOTLY_MIN_LAYOUT_PX || return default
	return string(number, "px")
end

# A `$...$` pair in some text: the figure has math (the HTML export loads MathJax for it).
const _HTML_MATH_PATTERN = r"\$[^$]*\$"

"""
	_savefig_html(io::IO, p::Plot; background = nothing)

Write `p` as a standalone HTML page. The page embeds the bundled plotly.js
$(_PLOTLYJS_VERSION) that desktop plots and image exports render with (so it
draws exactly like them and needs no network for plotly.js) and loads MathJax
$(_MATHJAX_VERSION) from its CDN when it is opened, only when the figure has math
(a `\$...\$` pair in some text). Geo maps also need network: plotly.js fetches
their topology (topojson) from `cdn.plot.ly`, and tile maps their tiles, so
offline such a map draws no coastlines. Non-finite numbers become `null` and
every embedded JSON blob is escaped so user text cannot end the inline script.
"""
function _savefig_html(io::IO, p::Plot; background::Union{Nothing,String} = nothing)
	figure = _html_figure(p; background = background)
	# The same patched Plotly.js that desktop plots and image exports use, so
	# the saved page draws mathematical legends and text exactly like them; the
	# page opts in to putting data a late margin push left off its axes back on
	# them (patch `realign_layers`), as the desktop window does.
	print(
		io,
		"""
<!DOCTYPE html>
<html>
<head>
  <meta charset="utf-8" />
  <style>html, body { margin: 0; padding: 0; height: 100%; }</style>
$(_compatible_plotlyjs_inline_script())
</head>
<body>
$(_html_figure_div(figure))
  <script type="text/javascript">
window.__plotlysupplyRealignLayers = true;
(function () {
$(_html_draw_script(figure))
})();
  </script>
</body>
</html>
""",
	)
	return nothing
end

# The parts of a figure that an HTML page draws.
function _html_figure(p::Plot; background::Union{Nothing,String} = nothing)
	lowered = JSON.lower(p)
	config = Dict{Symbol,Any}(pairs(lowered[:config]))
	get!(config, :responsive, true)
	background === nothing || _apply_export_background!(lowered[:layout], lowered[:data], background)
	return (divid = string(p.divid), data = lowered[:data], layout = lowered[:layout],
		frames = _current_names(lowered[:frames]), config = config)
end

function _html_figure_div(figure)
	width = _html_css_length(_lowered_get(figure.layout, :width), "100%")
	height = _html_css_length(_lowered_get(figure.layout, :height), "100%")
	return "  <div id=\"$(_html_attribute(figure.divid))\" class=\"plotly-graph-div\" " *
		"style=\"height:$height; width:$width;\"></div>"
end

# Longest time (ms) a page waits for MathJax before it draws a figure.
const _HTML_MATHJAX_BUDGET_MS = 10_000

# JavaScript statements that draw `figure` in its div once `Plotly` is defined. A
# figure with math first waits for MathJax from its CDN, for a limited time; when
# MathJax arrives later, the figure is drawn again. A MathJax 3 or 4 that the page
# (a notebook) already has is used as it is, and an older one is left alone.
function _html_draw_script(figure)
	data, layout, config = _json_html(figure.data), _json_html(figure.layout), _json_html(figure.config)
	frames = isempty(figure.frames) ? "" : _json_html(figure.frames)
	animate = isempty(frames) ? "" :
		".then(function () { return Plotly.addFrames(gd, $frames); })" *
		".then(function () { return Plotly.animate(gd, null); })"
	draw = """
  var gd = document.getElementById($(_json_html(figure.divid)));
  if (!gd) { return; }
  var draw = function () {
    return Plotly.newPlot(gd, $data, $layout, $config)$animate;
  };"""
	any(text -> occursin(_HTML_MATH_PATTERN, text), (data, layout, config, frames)) ||
		return draw * "\n  draw();"
	return draw * """

  if (window.MathJax && window.MathJax.version) { draw(); return; }
  if (!window.__plotlysupplyLoadMathJax) {$(_MATHJAX_LOADER_JS)  }
  var settings = $(_mathjax_settings_js(; cdn = true));
  window.__plotlysupplyLoadMathJax(settings, $(_HTML_MATHJAX_BUDGET_MS)).then(function (ready) {
    draw();
    if (ready) { return; }
    window.__plotlysupplyLoadMathJax(settings).then(function (late) { if (late) { Plotly.redraw(gd); } });
  });"""
end

function _savefig_json(io::IO, p::Plot; background::Union{Nothing,String} = nothing)
	if background === nothing
		JSON.json(io, p; _JSON_NONFINITE_AS_NULL...)
	else
		lowered = JSON.lower(p)
		_apply_export_background!(lowered[:layout], lowered[:data], background)
		JSON.json(io, lowered; _JSON_NONFINITE_AS_NULL...)
	end
	return nothing
end

function _document_bytes(fmt::String, prepared::_PreparedDocumentExport)
	buffer = IOBuffer()
	background = prepared.options.background
	if fmt == "html"
		_savefig_html(buffer, prepared.plot; background = background)
	else
		# A JSON document is drawn by whatever plotly.js reads it, most often a
		# stock one.
		options = prepared.options
		stock = _stock_copy(prepared.plot; size = (options.width, options.height), pan = false)
		_savefig_json(buffer, stock; background = background)
	end
	return take!(buffer)
end

# ── savefig: renderer scripts ───────────────────────────────────────

# Wrap the async renderer `body` (which may use `div`) so it always settles:
# with its result, with `{error: message}` when it throws, or with
# `{error, timeout: true}` once `timeout_s` elapses. A settled promise
# releases the Electron request (and with it the export lock) even when
# plotly.js never finishes drawing.
function _guarded_export_script(divid::String, timeout_s::Float64, body::String)
	timeout_ms = _json_js(round(Int64, timeout_s * 1000))
	timeout_text = _json_js("drawing the figure did not finish within $(timeout_s) s")
	return """
(async function() {
  const div = document.getElementById($(_json_js(divid)));
  if (!div) { return {error: 'the export plot div was not found'}; }
  let timer = null;
  const deadline = new Promise(function(resolve) {
    timer = setTimeout(function() { resolve({__plotlysupply_timeout: true}); }, $timeout_ms);
  });
  const work = (async function() {
$body
  })();
  work.catch(function() {});
  try {
    const result = await Promise.race([work, deadline]);
    if (result && result.__plotlysupply_timeout === true) {
      return {error: $timeout_text, timeout: true};
    }
    return result;
  } catch (err) {
    return {error: String((err && err.message) || err)};
  } finally {
    clearTimeout(timer);
  }
})();
"""
end

# Each export starts from a purged div and `Plotly.newPlot`, so no state
# (axis constraints, colorbar groups, transforms, animations) of an earlier,
# unrelated export can leak into this one. `Plotly.toImage` appends a
# temporary div (position:absolute; left:-5000px) to the page and removes it
# only when it succeeds: after a failed png/svg render the orphan would make
# every later printed PDF/EPS page longer (an extra blank page), so the
# leftovers are removed here. The TeX macros that a label of an earlier figure
# defined (`\newcommand`, `\def`) are forgotten.
const _EXPORT_RESET_DIV_JS = """
    if (window.MathJax && MathJax._ && MathJax._.input) {
      ['new-Command', 'new-Delimiter', 'new-Environment'].forEach(function(name) {
        var macros = MathJax._.input.tex.MapHandler.MapHandler.getMap(name);
        if (macros) macros.map.clear();
      });
    }
    Array.prototype.slice.call(document.body.children).forEach(function(el) {
      if (el === div || el.contains(div) || !el.style || el.style.left !== '-5000px') return;
      try { Plotly.purge(el); } catch (e) {}
      el.remove();
    });
    div.style.transform = '';
    div.style.transformOrigin = '';
    div.style.width = '';
    div.style.height = '';
    Plotly.purge(div);
"""

function _check_renderer_result(result, what::AbstractString)
	result isa AbstractDict || return result
	haskey(result, "error") || return result
	message = string(result["error"])
	if get(result, "timeout", false) === true
		throw(_ExportTimeoutError(
			"savefig: $(message) while $(what); pass a larger `timeout` " *
			"(seconds) to savefig if the figure is just slow to draw.",
		))
	end
	error("savefig: plotly.js failed while $(what): $(message)")
end

# Size, in UTF-16 code units, above which a rendered image is fetched from the
# export window in slices of this size. One ElectronCall reply takes time
# that grows faster than its length (measured: 2 Mi characters 0.05 s, 8 Mi
# 0.6 s, 32 Mi 7.7 s, 140 Mi 153 s) and a 170-Mi-character reply (the SVG of a
# 10^6-marker scatter) crashed the renderer with a V8 out-of-memory error;
# 2 Mi-character slices were the fastest measured (~40 MiB/s).
const _RENDERER_RESULT_CHUNK = 2^21

# The end of an image script: a `result` string up to one slice long is
# returned as it is; a longer one is kept in the page and its length returned,
# for `_fetch_renderer_result`.
const _RENDERER_RESULT_HANDOFF_JS = """
    if (typeof result !== 'string' || result.length <= $(_RENDERER_RESULT_CHUNK)) { return result; }
    window.__plotlysupplyExportResult = result;
    window.__plotlysupplyExportResultPos = 0;
    return {resultLength: result.length};
"""

# The next slice of the kept result as `[text, done]`; the last slice also
# releases it. A slice never ends between the two halves of a UTF-16
# surrogate pair (a lone half would not survive the JSON reply).
const _FETCH_RESULT_SLICE_JS = """
(function() {
  const s = window.__plotlysupplyExportResult;
  if (typeof s !== 'string') {
    return {error: 'the rendered image is no longer held by the export window'};
  }
  const start = window.__plotlysupplyExportResultPos || 0;
  let stop = Math.min(s.length, start + $(_RENDERER_RESULT_CHUNK));
  if (stop < s.length) {
    const unit = s.charCodeAt(stop - 1);
    if (unit >= 0xD800 && unit <= 0xDBFF) { stop -= 1; }
  }
  const done = stop >= s.length;
  if (done) {
    delete window.__plotlysupplyExportResult;
    delete window.__plotlysupplyExportResultPos;
  } else {
    window.__plotlysupplyExportResultPos = stop;
  }
  return [s.slice(start, stop), done];
})()
"""

# Fetch a rendered image of `total` UTF-16 code units that the image script
# kept in the export window, slice by slice.
function _fetch_renderer_result(ec, win, total, fmt::String)
	(total isa Real && !(total isa Bool) && isinteger(total) && total > _RENDERER_RESULT_CHUNK) || error(
		"savefig: the renderer reported an invalid $(fmt) image length $(repr(total)).",
	)
	# Every slice but the last holds at least _RENDERER_RESULT_CHUNK - 1 units.
	max_slices = cld(Int(total), _RENDERER_RESULT_CHUNK - 1) + 1
	io = IOBuffer()
	for _ in 1:max_slices
		reply = _check_renderer_result(
			_ec_run(ec, win, _FETCH_RESULT_SLICE_JS),
			"fetching the rendered $(fmt) image",
		)
		(reply isa AbstractVector && length(reply) == 2 && reply[1] isa AbstractString &&
		 reply[2] isa Bool) || error(
			"savefig: unexpected reply while fetching the rendered $(fmt) image: " *
			"$(summary(reply)).",
		)
		write(io, reply[1])
		reply[2] && return String(take!(io))
		isempty(reply[1]) &&
			error("savefig: the export window returned an empty slice of the $(fmt) image.")
	end
	error("savefig: the rendered $(fmt) image did not arrive in $(max_slices) slices.")
end

# Check the XML Plotly actually drew. Hover labels and custom data need not
# be in the SVG, but a text template may draw them. The Unicode regexp
# permits paired surrogates and reports any forbidden XML 1.0 code point.
const _SVG_XML_CHAR_CHECK_JS = raw"""
    const invalid = /[^\u0009\u000A\u000D\u0020-\uD7FF\uE000-\uFFFD\u{10000}-\u{10FFFF}]/u.exec(svg);
    if (invalid) {
      return {invalidXml: invalid[0].codePointAt(0).toString(16).toUpperCase().padStart(4, '0')};
    }
"""

# Cuts the long lines of an SVG into pieces before it is rasterized. The time a
# CPU canvas needs for one path grows with the square of its length (measured: a
# noisy line of 100 000 points 3.7 s, of 200 000 points 12 s, in pieces of 250
# points 0.2 s). Neighbouring pieces share one segment, so the join between them
# is drawn; a dash pattern is continued with `stroke-dashoffset`; the opacity
# moves to a group around the pieces, which blends them once, as one path.
# Shorter lines, splines and anything else keep their markup. The filled area
# under a noisy curve takes the same quadratic time but cannot be cut without
# seams: `hasLongFill` tells that the picture is to be drawn in strips, each with
# the few edges that cross it (50 000 points: 20.8 s, in strips 1.7 s).
const _CUT_LONG_LINES_JS = raw"""
    const hasLongFill = function(markup) {
      const mark = '<path class="js-fill" d="';
      for (let at = markup.indexOf(mark); at >= 0; at = markup.indexOf(mark, at + 1)) {
        if (markup.indexOf('"', at + mark.length) - at > 40000) return true;
      }
      return false;
    };
    const cutLongLines = function(markup) {
      const long = 5000, piece = 250;
      return markup.replace(/<path class="js-line" d="([^"]*)" style="([^"]*)"\/>/g, function(tag, d, style) {
        if (d.length < 2 * long || /[^MLHV\d.,e+-]/.test(d) || style.includes('stroke-dashoffset')) return tag;
        const lines = [];
        let count = 0, x, y;
        for (const step of d.matchAll(/([MLHV])([^MLHV]*)/g)) {
          const at = step[2].split(',').map(Number);
          if (at.length !== (step[1] === 'H' || step[1] === 'V' ? 1 : 2) || at.some(Number.isNaN)) return tag;
          if (step[1] === 'H') { x = at[0]; } else if (step[1] === 'V') { y = at[0]; } else { x = at[0]; y = at[1]; }
          if (step[1] === 'M') lines.push([]);
          if (!lines.length) return tag;
          lines[lines.length - 1].push([x, y]);
          count += 1;
        }
        if (count < long) return tag;
        let alpha = 1;
        const look = style.replace(/(^|;)\s*(?:stroke-)?opacity:\s*([\d.]+)/g, function(all, start, value) { alpha *= Number(value); return start; });
        const dashed = /stroke-dasharray:\s*[\d.]/.test(style);
        let pieces = '';
        for (const line of lines) {
          let length = 0;
          for (let i = 0; i === 0 || i < line.length - 1; i += piece) {
            pieces += '<path d="M' + line.slice(i, i + piece + 2).join('L') + '" style="' + look + (dashed ? ' stroke-dashoffset: ' + length + 'px;' : '') + '"/>';
            if (dashed) for (let k = i + 1; k <= i + piece && k < line.length; k++) length += Math.hypot(line[k][0] - line[k - 1][0], line[k][1] - line[k - 1][1]);
          }
        }
        return '<g class="js-line" style="opacity: ' + alpha + ';">' + pieces + '</g>';
      });
    };
"""

# Draw the figure once with `Plotly.toImage` on the plain figure object (it
# lays the figure out in its own hidden div; drawing into the export div
# first would draw everything twice). The patched toImage puts subplot data
# that a late margin push left off its axes back on them before it captures
# (`_PLOTLYJS_TO_IMAGE_SETTLE_REPLACEMENT`). svg is returned as the SVG markup, a
# raster as a data URL; a result longer than `_RENDERER_RESULT_CHUNK` is
# fetched in slices.
# Raster formats are rasterized here, not by toImage: toImage sizes its canvas
# as width*scale and the canvas truncates that to an integer (6.35 cm at
# 300 dpi, 749.9999999999999, would give 749 px). The SVG is drawn onto a canvas of exactly
# `_format_pixels` device pixels instead, so the pixel count is the nearest
# integer and the drawing fills it. JPEG has no alpha: transparent areas are
# composited onto white (a bare canvas would encode them black). A TIFF is
# captured as PNG and encoded in Julia.
function _capture_image_data_url(
	ec,
	win,
	divid::String,
	prepared::_PreparedRendererExport,
	fmt::String,
)
	options = prepared.options
	scale = _format_scale(options, fmt)
	width_js = _json_js(options.width)
	height_js = _json_js(options.height)
	raster = fmt != "svg"
	pixels_w, pixels_h = raster ? _format_pixels(options, fmt) : (0, 0)
	draw = """
$(_EXPORT_RESET_DIV_JS)
    // A result an earlier export left behind (its fetch failed) is dropped.
    delete window.__plotlysupplyExportResult;
    delete window.__plotlysupplyExportResultPos;
    const scale = $(_json_js(scale));
    const layout = Object.assign({}, $(prepared.layout_js), {width: $width_js, height: $height_js});
    const config = Object.assign({}, $(prepared.config_js));
    // WebGL canvases (3-D scenes, maps) are embedded as bitmaps; give them
    // proportionally more pixels at a raster scale above 1 (plotly.js accepts
    // plotGlPixelRatio in [1, 4] and defaults to 2). An SVG keeps its scene as
    // a bitmap, so it gets the largest ratio: 4 px per CSS px of the layout,
    // 384 ppi at scale 1 and 384 / scale ppi of a page enlarged by `scale`.
    // A raster above scale 4 (dpi > 384) draws the scene resampled.
    if (config.plotGlPixelRatio == null) {
      if ($(_json_js(raster))) { if (scale > 1) config.plotGlPixelRatio = Math.min(4, 2 * scale); }
      else config.plotGlPixelRatio = 4;
    }
$(_export_mathjax_js(prepared))    const figure = {data: $(prepared.data_js), layout: layout, config: config};
    // imageDataOnly returns markup instead of an encoded data URL.
    const svg = await Plotly.toImage(figure, {
      format: 'svg', width: $width_js, height: $height_js, scale: $(raster ? "1" : "scale"), imageDataOnly: true
    });
$(_SVG_XML_CHAR_CHECK_JS)
"""
	body = if !raster
		draw * """
    const result = svg;
$(_RENDERER_RESULT_HANDOFF_JS)
"""
	else
		draw * """
    const pixelsW = $(_json_js(pixels_w));
    const pixelsH = $(_json_js(pixels_h));
    // Give the SVG an intrinsic size of exactly pixelsW x pixelsH (its viewBox,
    // the layout in CSS px, is stretched to it by at most half a pixel), so it
    // is drawn 1:1. Drawn from its fractional layout size instead, Chromium
    // leaves the edge rows and columns of the canvas partly transparent.
    const root = /<svg\\b[^>]*>/.exec(svg);
    if (!root) { throw new Error('the exported SVG has no <svg> element'); }
    let tag = root[0]
      .replace(/(\\s)width="[^"]*"/, function(m, space) { return space + 'width="' + pixelsW + '"'; })
      .replace(/(\\s)height="[^"]*"/, function(m, space) { return space + 'height="' + pixelsH + '"'; });
    if (!/\\sviewBox="/.test(tag)) {
      tag = tag.slice(0, -1) + ' viewBox="0 0 ' + $width_js + ' ' + $height_js + '">';
    }
    tag = tag.slice(0, -1) + ' preserveAspectRatio="none">';
$(_CUT_LONG_LINES_JS)
    const sized = svg.slice(0, root.index) + tag + cutLongLines(svg.slice(root.index + root[0].length));
    const canvas = document.createElement('canvas');
    canvas.width = pixelsW;
    canvas.height = pixelsH;
    // A CPU-backed canvas (willReadFrequently): the GPU-rasterized default
    // drew the same SVG with 13-54 different edge pixels depending on what
    // the window drew before (platform-deps-r2-02); this one draws it
    // identically every time.
    const ctx = canvas.getContext('2d', {willReadFrequently: true});
    if (!ctx || canvas.width !== pixelsW || canvas.height !== pixelsH) {
      return 'data:,';
    }
    const url = URL.createObjectURL(new Blob([sized], {type: 'image/svg+xml;charset=utf-8'}));
    try {
      const img = new Image();
      await new Promise(function(resolve, reject) {
        img.onload = resolve;
        img.onerror = function() { reject(new Error('the exported SVG could not be decoded as an image')); };
        img.src = url;
      });
      if ($(_json_js(fmt == "jpeg"))) {
        ctx.fillStyle = '#ffffff';
        ctx.fillRect(0, 0, pixelsW, pixelsH);
      }
      if (hasLongFill(svg)) {
        const strip = 32;
        for (let left = 0; left < pixelsW; left += strip) {
          ctx.save();
          ctx.beginPath();
          ctx.rect(left, 0, strip, pixelsH);
          ctx.clip();
          ctx.drawImage(img, 0, 0, pixelsW, pixelsH);
          ctx.restore();
        }
      } else {
        ctx.drawImage(img, 0, 0, pixelsW, pixelsH);
      }
    } finally {
      URL.revokeObjectURL(url);
    }
    const result = $(fmt == "jpeg" ?
		"canvas.toDataURL('image/jpeg', $(_JPEG_QUALITY))" : "canvas.toDataURL('image/png')");
$(_RENDERER_RESULT_HANDOFF_JS)
"""
	end
	js = _guarded_export_script(divid, options.timeout, body)
	result = _ec_run_limited(ec, win, js, options.timeout)
	reply = _check_renderer_result(result, "rendering the $(fmt) image")
	if reply isa AbstractDict && haskey(reply, "invalidXml")
		throw(ArgumentError(
			"savefig: the rendered figure contains U+$(reply["invalidXml"]), a character " *
			"an SVG (and so an svg, png, jpeg or tiff export) cannot hold. Remove it from the figure's text.",
		))
	end
	data_url = reply isa AbstractDict && haskey(reply, "resultLength") ?
		_fetch_renderer_result(ec, win, reply["resultLength"], fmt) : reply
	data_url isa AbstractString ||
		error("Plotly.toImage returned a non-string value for format '$fmt'")
	if data_url == "data:,"
		error(
			"savefig: the renderer returned an empty $(fmt) image (\"data:,\"). " *
			"The requested canvas is $(pixels_w) x $(pixels_h) px (width*scale x " *
			"height*scale), which exceeds the renderer's canvas limit; reduce " *
			"width, height, scale or dpi.",
		)
	end
	# ElectronCall normally returns String. This conversion is zero-copy for
	# String and preserves compatibility with other AbstractString adapters.
	return String(data_url)
end

function _write_image_data_url!(io::IO, data_url::String, fmt::String)
	if fmt == "svg"
		prefix = "data:image/svg+xml,"
		if startswith(data_url, "<svg")
			# The markup itself (`imageDataOnly`), as the capture script returns it.
			write(io, data_url)
		elseif startswith(data_url, prefix)
			payload = SubString(data_url, ncodeunits(prefix) + 1)
			write(io, _urldecode_bytes(payload))
		else
			prefix_b64 = "data:image/svg+xml;base64,"
			if startswith(data_url, prefix_b64)
				payload = SubString(data_url, ncodeunits(prefix_b64) + 1)
				_write_base64_payload!(io, payload)
			else
				error("Unexpected data URL format from Plotly.toImage for format 'svg'")
			end
		end
	else
		prefix = "data:image/$fmt;base64,"
		startswith(data_url, prefix) ||
			error("Unexpected data URL format from Plotly.toImage for format '$fmt'")
		payload = SubString(data_url, ncodeunits(prefix) + 1)
		_write_base64_payload!(io, payload)
	end
	return nothing
end

# Decode a captured data URL and apply the per-format post-processing: the
# resolution (`_format_dpi`) in the PNG pHYs chunk / JPEG JFIF density / TIFF
# tags, TIFF encoding of the PNG capture, stable SVG ids for `deterministic`,
# and an SVG width/height in the caller's physical `units`.
function _finalize_image(data_url::String, fmt::String, options::_ExportOptions)
	buffer = IOBuffer()
	_write_image_data_url!(buffer, data_url, fmt == "tiff" ? "png" : fmt)
	bytes = take!(buffer)
	dpi = _format_dpi(options, fmt)
	if fmt == "png"
		# The capture script already refuses a canvas of any other size.
		dpi === nothing || (bytes = _png_set_phys(bytes, dpi))
	elseif fmt == "tiff"
		width, height, channels, pixels = _png_decode(bytes)
		expected = _format_pixels(options, fmt)
		(width, height) == expected || error(
			"savefig: the renderer drew a $(width) x $(height) px image; expected " *
			"$(expected[1]) x $(expected[2]) px.",
		)
		bytes = _tiff_encode(width, height, channels, pixels, dpi)
	elseif fmt == "jpeg"
		dpi === nothing || (bytes = _jpeg_set_density(bytes, dpi))
	elseif fmt == "svg" && (options.deterministic || options.units !== :px)
		svg = String(bytes)
		options.deterministic &&
			(svg = _svg_canonical_elements(_svg_canonical_root(_svg_stable_ids(svg))))
		if options.units !== :px
			scale = _format_scale(options, fmt)
			svg = _svg_set_physical_size(svg, options.width * scale, options.height * scale, options.units)
		end
		bytes = collect(codeunits(svg))
	end
	return bytes
end

function _pdf_status_field(status, name::Symbol)
	if status isa AbstractDict
		haskey(status, String(name)) && return status[String(name)]
		haskey(status, name) && return status[name]
	elseif status isa NamedTuple && hasproperty(status, name)
		return getproperty(status, name)
	end
	return nothing
end

function _wait_for_pdf_job(ec, app, job_id::String; timeout_s::Real)
	timeout = _export_timeout_seconds(timeout_s, "printToPDF")
	job_id_js = _json_js(job_id)
	status_js = """
(function() {
  const jobs = global.__plotlysupply_pdf_jobs;
  const job = jobs && jobs.get($job_id_js);
  return job === undefined ? null : {done: job.done, error: job.error};
})()
"""
	start_ns = time_ns()
	while (time_ns() - start_ns) / 1.0e9 < timeout
		status = _ec_run(ec, app, status_js)
		status === nothing &&
			error("savefig: the printToPDF job '$job_id' disappeared before completion")
		if _pdf_status_field(status, :done) === true
			err = _pdf_status_field(status, :error)
			if err !== nothing && err !== false && err != ""
				error("savefig: printToPDF failed: $err")
			end
			return nothing
		end
		elapsed = (time_ns() - start_ns) / 1.0e9
		remaining = timeout - elapsed
		remaining > 0 && sleep(min(0.05, remaining))
	end
	# Abandon the job. If its print is still in flight, the window is asked to
	# close itself when the print settles (see `_ExportTimeoutError`); the
	# check and the request run in one main-process turn, so no settle is lost.
	abandon_js = """
(function() {
  const jobs = global.__plotlysupply_pdf_jobs;
  const job = jobs && jobs.get($job_id_js);
  if (job === undefined) return 'gone';
  jobs.delete($job_id_js);
  if (job.settled) return 'settled';
  job.retire = true;
  return 'retiring';
})()
"""
	window_closes_itself = _ec_run(ec, app, abandon_js) == "retiring"
	# Like the svg/png/eps renderer timeouts: `_export_outputs` retires (or
	# forgets) the window, and the caller gets an ErrorException naming savefig.
	throw(_ExportTimeoutError(
		"savefig: printToPDF timed out after $(timeout) s; pass a larger `timeout` " *
		"(seconds) to savefig if the figure is just slow to print.",
		window_closes_itself,
	))
end

function _delete_pdf_job(ec, app, job_id::String)
	job_id_js = _json_js(job_id)
	js = """
(function() {
  const jobs = global.__plotlysupply_pdf_jobs;
  return jobs ? jobs.delete($job_id_js) : false;
})()
"""
	_ec_run(ec, app, js)
	return nothing
end

# plotly.js draws an unsmoothed heatmap (zsmooth = false) and an image trace
# as one small bitmap, one pixel per cell, styled `image-rendering:
# pixelated`. printToPDF embeds that bitmap without `/Interpolate false`, so
# macOS Quartz (Preview) smooths the cells into a blur that the PNG and SVG do
# not show. Each such bitmap is enlarged here by whole factors, nearest
# neighbour, to at least 4 pixels per CSS pixel of the page (384 ppi), so
# every viewer shows flat cells whatever its interpolation. Bitmaps that are
# already that fine, and enlargements past 16 Mpx, are left alone. `scale` is
# the page scale of the PDF script.
const _SHARPEN_PIXELATED_IMAGES_JS = """
    {
      const XLINK = 'http://www.w3.org/1999/xlink';
      const MAX_PIXELS = 16e6;
      const images = Array.prototype.slice.call(div.querySelectorAll('image'));
      for (const im of images) {
        if (!/pixelated|crisp-edges|optimizeSpeed/.test(im.getAttribute('style') || '')) continue;
        const href = im.getAttributeNS(XLINK, 'href') || im.getAttribute('href');
        if (!href || href.indexOf('data:') !== 0) continue;
        const drawnW = parseFloat(im.getAttribute('width')) * scale;
        const drawnH = parseFloat(im.getAttribute('height')) * scale;
        if (!(drawnW > 0) || !(drawnH > 0)) continue;
        const bitmap = new Image();
        await new Promise(function(resolve, reject) {
          bitmap.onload = resolve;
          bitmap.onerror = function() { reject(new Error('a heatmap bitmap could not be decoded')); };
          bitmap.src = href;
        });
        const w = bitmap.naturalWidth, h = bitmap.naturalHeight;
        if (!(w > 0) || !(h > 0)) continue;
        let kx = Math.ceil(4 * drawnW / w), ky = Math.ceil(4 * drawnH / h);
        while (kx * ky > 1 && w * kx * h * ky > MAX_PIXELS) {
          if (kx >= ky) kx -= 1; else ky -= 1;
        }
        if (kx <= 1 && ky <= 1) continue;
        const canvas = document.createElement('canvas');
        canvas.width = w * kx;
        canvas.height = h * ky;
        const ctx = canvas.getContext('2d');
        ctx.imageSmoothingEnabled = false;
        ctx.drawImage(bitmap, 0, 0, canvas.width, canvas.height);
        im.setAttributeNS(XLINK, 'xlink:href', canvas.toDataURL('image/png'));
      }
    }
"""

# Chromium printToPDF encodes SVG linearGradient fills as PDF shading
# patterns, which some viewers render as a flat end color. Expand every
# colorbar gradient fill into flat rectangles after the final layout. Keep
# every stop boundary, including duplicate offsets defining a hard edge.
# Each band extends into its successor, so no viewer shows a seam between
# them. A translucent band drawn over that overlap would composite twice
# there (a dark line at every band edge), so a colour scale of one opacity is
# drawn as opaque bands in a group of that opacity, and one whose opacity
# varies as one bitmap of the gradient, 4 px per CSS px of the page along it.
# EPS blends translucent colours over their background after the final layout
# and uses vector bands for both kinds of scale.
const _FLATTEN_COLORBAR_GRADIENTS_JS = """
    (function flattenColorbarGradients() {
      var NS = 'http://www.w3.org/2000/svg';
      function parseCol(c) {
        c = (c || '').trim();
        if (c.charAt(0) === '#') {
          var h = c.slice(1);
          if (h.length === 3) h = h.charAt(0) + h.charAt(0) + h.charAt(1) + h.charAt(1) + h.charAt(2) + h.charAt(2);
          var v = parseInt(h.slice(0, 6), 16);
          return [(v >> 16) & 255, (v >> 8) & 255, v & 255];
        }
        var i0 = c.indexOf('('), i1 = c.indexOf(')');
        if (i0 > -1 && i1 > i0) {
          var p = c.slice(i0 + 1, i1).split(',');
          return [+p[0], +p[1], +p[2]];
        }
        return [0, 0, 0];
      }
      div.querySelectorAll('.cbfills *').forEach(function(el) {
        var fv = (el.style && el.style.fill) || el.getAttribute('fill') || '';
        var ui = fv.indexOf('url('), hi = fv.indexOf('#', ui), ei = fv.indexOf(')', hi);
        if (ui === -1 || hi === -1 || ei === -1) return;
        var id = fv.slice(hi + 1, ei).split('"').join('').split("'").join('');
        var lg = document.getElementById(id);
        if (!lg || lg.tagName.toLowerCase() !== 'lineargradient') return;
        var stops = [];
        lg.querySelectorAll('stop').forEach(function(s) {
          var off = s.getAttribute('offset') || '0';
          off = off.indexOf('%') > -1 ? parseFloat(off) / 100 : parseFloat(off);
          var col = s.getAttribute('stop-color') || s.style.stopColor ||
                    (getComputedStyle(s).stopColor);
          var op = s.getAttribute('stop-opacity');
          if (op === null && s.style && s.style.stopOpacity) op = s.style.stopOpacity;
          stops.push([Math.max(0, Math.min(1, off)), parseCol(col), op === null ? 1 : parseFloat(op)]);
        });
        if (stops.length < 2) return;
        stops.sort(function(a, b) { return a[0] - b[0]; });
        // SVG extends the first and last stop colours to the gradient ends.
        var first = stops[0], last = stops[stops.length - 1];
        if (first[0] > 0) stops.unshift([0, first[1], first[2]]);
        if (last[0] < 1) stops.push([1, last[1], last[2]]);
        var bb = el.getBBox();
        var units = lg.getAttribute('gradientUnits') || 'objectBoundingBox';
        var x1 = parseFloat(lg.getAttribute('x1') || '0'),
            y1 = parseFloat(lg.getAttribute('y1') || '0'),
            x2 = parseFloat(lg.getAttribute('x2') || '0'),
            y2 = parseFloat(lg.getAttribute('y2') || '0');
        if (units !== 'userSpaceOnUse') {
          x1 = bb.x + x1 * bb.width; x2 = bb.x + x2 * bb.width;
          y1 = bb.y + y1 * bb.height; y2 = bb.y + y2 * bb.height;
        }
        var vert = Math.abs(y2 - y1) >= Math.abs(x2 - x1);
        var alpha = stops[0][2];
        var uniform = stops.every(function(stop) { return stop[2] === alpha; });
        if (!uniform && !epsPage) {
          // The opacity varies: one bitmap of the gradient (see above).
          var x0 = vert ? bb.x : Math.min(x1, x2), y0 = vert ? Math.min(y1, y2) : bb.y;
          var w = vert ? bb.width : Math.abs(x2 - x1), h = vert ? Math.abs(y2 - y1) : bb.height;
          var M = Math.min(16384, Math.max(2, Math.ceil(4 * scale * (vert ? h : w))));
          var canvas = document.createElement('canvas');
          canvas.width = vert ? 1 : M;
          canvas.height = vert ? M : 1;
          var ctx = canvas.getContext('2d');
          var k = M / (vert ? h : w);
          var grad = vert ? ctx.createLinearGradient(0, (y1 - y0) * k, 0, (y2 - y0) * k) :
                            ctx.createLinearGradient((x1 - x0) * k, 0, (x2 - x0) * k, 0);
          stops.forEach(function(s) {
            var c = s[1];
            grad.addColorStop(s[0],
              'rgba(' + c[0] + ',' + c[1] + ',' + c[2] + ',' + s[2] + ')');
          });
          ctx.fillStyle = grad;
          ctx.fillRect(0, 0, canvas.width, canvas.height);
          var im = document.createElementNS(NS, 'image');
          im.setAttribute('x', x0); im.setAttribute('y', y0);
          im.setAttribute('width', w); im.setAttribute('height', h);
          im.setAttribute('preserveAspectRatio', 'none');
          im.setAttribute('href', canvas.toDataURL('image/png'));
          el.replaceWith(im);
          return;
        }
        var g = document.createElementNS(NS, 'g');
        if (uniform && alpha < 1) g.setAttribute('opacity', alpha);
        var origin = vert ? y1 : x1, extent = vert ? y2 - y1 : x2 - x1;
        var length = Math.abs(extent);
        for (var seg = 1; seg < stops.length; seg++) {
          var a = stops[seg - 1], b = stops[seg], span = b[0] - a[0];
          if (span <= 0) continue;
          var A = a[1], B = b[1];
          var dr = B[0] - A[0], dg = B[1] - A[1], db = B[2] - A[2], da = b[2] - a[2];
          // A flat interval needs one rect. For a ramp, bound the change
          // in composited 8-bit colour and sample at most four times per
          // output pixel. A narrow solid interval always keeps its width.
          var change = Math.max(Math.abs(dr), Math.abs(dg), Math.abs(db)) + 255 * Math.abs(da);
          var count = Math.max(1, Math.min(Math.ceil(change / 2), Math.ceil(4 * scale * span * length)));
          for (var j = 0; j < count; j++) {
            var lo = a[0] + span * j / count;
            var hi = j + 1 === count ? b[0] : a[0] + span * (j + 1) / count;
            var start = origin + lo * extent;
            var end = origin + hi * extent + Math.sign(extent) * Math.min(0.3, (1 - hi) * length);
            var r = document.createElementNS(NS, 'rect');
            r.setAttribute(vert ? 'x' : 'y', vert ? bb.x : bb.y);
            r.setAttribute(vert ? 'width' : 'height', vert ? bb.width : bb.height);
            r.setAttribute(vert ? 'y' : 'x', Math.min(start, end));
            r.setAttribute(vert ? 'height' : 'width', Math.abs(end - start));
            var u = (j + 0.5) / count, opacity = a[2] + u * da;
            r.setAttribute('fill', 'rgb(' + Math.round(A[0] + u * dr) + ',' +
              Math.round(A[1] + u * dg) + ',' + Math.round(A[2] + u * db) + ')');
            if (!uniform && opacity < 1) r.setAttribute('fill-opacity', opacity);
            g.appendChild(r);
          }
        }
        el.replaceWith(g);
      });
    })();
"""

# On a static page plotly.js draws the 3-D scenes on one canvas outside the page and shows
# them only as images, which `Plotly.toImage` asks for (`toSVG` of its gl3d module). The
# printed page needs the same images; without them it was empty where a scene is. Tile maps
# become images in the same way, so that they look as in a PNG file and EPS files hold
# them without an alpha mask.
const _SCENES_TO_IMAGES_JS = """
    {
      const full = div._fullLayout;
      const kinds = ['gl3d', 'map', 'mapbox'];
      const modules = ((full && full._basePlotModules) || []).filter(function(m) { return kinds.indexOf(m.name) >= 0; });
      if (modules.length > 0) {
        modules.forEach(function(m) {
          m.toSVG(div);
          if (m.name === 'gl3d') return;
          full._subplots[m.name].forEach(function(id) { full[id]._subplot.div.style.display = 'none'; });
        });
        await Promise.all(Array.from(div.querySelectorAll('.glimages image'), function(im) { return im.decode(); }));
      }
    }
"""

const _PREPARE_PRINT_IMAGES_JS = _SCENES_TO_IMAGES_JS * _SHARPEN_PIXELATED_IMAGES_JS * _FLATTEN_COLORBAR_GRADIENTS_JS

# EPS has no transparency, and Ghostscript's eps2write either renders a page
# with transparency to one bitmap or (-dNOTRANSPARENCY, which savefig uses)
# paints every translucent colour at full strength. Before the EPS page is
# printed, every translucent fill, stroke and text colour is therefore
# replaced by its blend over the background it is drawn on: the subplot's
# plot background inside a cartesian plot area, else the paper background
# (a translucent background is itself blended over white paper). Element and
# group `opacity` is folded into those colours. Images (heatmaps) are
# composited onto that background at their opacity, which also makes
# transparent pixels (NaN cells) the background colour. What is NOT
# reproduced: translucent marks over other marks (they cover them instead of
# letting them show through) and translucent gradient stops other than
# colorbars. What WebGL draws in a 2-D figure is a bitmap, as in every format. Elements in <defs>/<clipPath>/<mask>/<pattern>/<marker>/<symbol>
# are never touched (MathJax glyph paths in <defs> take the colour of the
# <use> that draws them).
const _FLATTEN_TRANSLUCENCY_JS = """
    await (async function flattenTranslucency() {
      var XLINK = 'http://www.w3.org/1999/xlink';

      var probe = document.createElement('canvas').getContext('2d');
      function parse(value) {
        if (!value || value === 'none' || value.indexOf('url(') !== -1) return null;
        var m = /^rgba?\\(([^)]*)\\)\$/.exec(value.trim());
        if (!m) {
          probe.fillStyle = '#000000';
          probe.fillStyle = value;
          var norm = String(probe.fillStyle);
          if (norm.charAt(0) === '#') {
            var v = parseInt(norm.slice(1, 7), 16);
            return [(v >> 16) & 255, (v >> 8) & 255, v & 255, 1];
          }
          m = /^rgba?\\(([^)]*)\\)\$/.exec(norm);
          if (!m) return null;
        }
        var p = m[1].split(/[\\s,\\/]+/).filter(function(s) { return s.length > 0; });
        if (p.length < 3) return null;
        var a = 1;
        if (p.length > 3) {
          a = parseFloat(p[3]);
          if (p[3].indexOf('%') !== -1) a = a / 100;
          if (!isFinite(a)) a = 1;
        }
        return [parseFloat(p[0]), parseFloat(p[1]), parseFloat(p[2]), Math.max(0, Math.min(1, a))];
      }
      function over(top, alpha, base) {
        return [0, 1, 2].map(function(i) { return Math.round(top[i] * alpha + base[i] * (1 - alpha)); });
      }
      function css(rgb) { return 'rgb(' + rgb[0] + ', ' + rgb[1] + ', ' + rgb[2] + ')'; }
      var full = div._fullLayout || {};
      var paperColour = parse(full.paper_bgcolor || '#ffffff') || [255, 255, 255, 1];
      var paper = over(paperColour, paperColour[3], [255, 255, 255]);
      // A WebGL scene with a translucent background is printed as a bitmap with
      // an alpha mask, which Ghostscript's -dNOTRANSPARENCY drops (the scene
      // turns black in the EPS): give each scene the opaque colour it shows.
      var sceneUpdate = {};
      Object.keys(full).forEach(function(key) {
        if (!/^scene[0-9]*\$/.test(key) || !full[key]) return;
        var bg = parse(full[key].bgcolor || 'rgba(0,0,0,0)');
        if (bg && bg[3] < 1) sceneUpdate[key + '.bgcolor'] = css(over(bg, bg[3], paper));
      });
      // The paper background is a CSS colour of the page, which the element
      // rewrite below never reaches: Ghostscript would paint its alpha at full
      // strength. A translucent (not fully transparent) paper gets the opaque
      // colour it shows over white.
      if (paperColour[3] > 0 && paperColour[3] < 1) sceneUpdate['paper_bgcolor'] = css(paper);
      if (Object.keys(sceneUpdate).length > 0) {
        await Plotly.relayout(div, sceneUpdate);
        // The figure was laid out again: its data is checked against its axes again.
        await ($(_SETTLE_SUBPLOT_LAYERS_JS))(div, Plotly);
      }
      // A relayout rebuilds the colorbars and heatmap images. Prepare the
      // nodes that will actually be printed before blending their colours.
$(_PREPARE_PRINT_IMAGES_JS)
      var areas = [];
      var areaBelow = new Map();
      function areaAt(el, count) {
        var b = el.getBoundingClientRect();
        var x = b.left + b.width / 2, y = b.top + b.height / 2;
        for (var i = count - 1; i >= 0; i--) {
          var r = areas[i].box;
          if (x >= r.left && x <= r.right && y >= r.top && y <= r.bottom) return areas[i].colour;
        }
        return paper;
      }
      div.querySelectorAll('.bglayer rect.bg').forEach(function(rect) {
        var style = getComputedStyle(rect);
        var colour = parse(style.fill);
        if (!colour) return;
        var alpha = colour[3] * parseFloat(style.fillOpacity || '1');
        // A plot background is blended once, over what lies below it (the
        // paper, or the plot area of the host cell for an inset).
        var below = areaAt(rect, areas.length);
        areaBelow.set(rect, below);
        areas.push({box: rect.getBoundingClientRect(), colour: over(colour, alpha, below)});
      });
      function backgroundAt(el) {
        if (areaBelow.has(el)) return areaBelow.get(el);
        return areaAt(el, areas.length);
      }
      var memo = new Map();
      var translucentNodes = [];
      function chainOpacity(node) {
        if (!node || node === div || node.nodeType !== 1) return 1;
        if (memo.has(node)) return memo.get(node);
        var own = parseFloat(getComputedStyle(node).opacity);
        if (!isFinite(own)) own = 1;
        if (own < 1) translucentNodes.push(node);
        var value = own * chainOpacity(node.parentNode);
        memo.set(node, value);
        return value;
      }
      var hidden = 'defs, clipPath, mask, pattern, marker, symbol';
      var changes = [];
      div.querySelectorAll('path, rect, circle, ellipse, line, polyline, polygon, text, tspan, textPath, use').forEach(function(el) {
        if (el.closest(hidden)) return;
        var style = getComputedStyle(el);
        if (style.display === 'none' || style.visibility === 'hidden') return;
        var group = chainOpacity(el);
        var base = null;
        var change = {el: el};
        [['fill', 'fillOpacity'], ['stroke', 'strokeOpacity']].forEach(function(pair) {
          var colour = parse(style[pair[0]]);
          if (!colour) return;
          var opacity = parseFloat(style[pair[1]]);
          var alpha = colour[3] * (isFinite(opacity) ? opacity : 1) * group;
          if (alpha >= 1) return;
          if (alpha <= 0) { change[pair[0]] = 'none'; return; }
          if (base === null) base = backgroundAt(el);
          change[pair[0]] = css(over(colour, alpha, base));
        });
        if (change.fill !== undefined || change.stroke !== undefined) changes.push(change);
      });
      var images = [];
      div.querySelectorAll('image').forEach(function(el) {
        if (el.closest(hidden)) return;
        var style = getComputedStyle(el);
        if (style.display === 'none' || style.visibility === 'hidden') return;
        images.push({el: el, alpha: chainOpacity(el), base: backgroundAt(el)});
      });
      changes.forEach(function(change) {
        if (change.fill !== undefined) { change.el.style.fill = change.fill; change.el.style.fillOpacity = '1'; }
        if (change.stroke !== undefined) { change.el.style.stroke = change.stroke; change.el.style.strokeOpacity = '1'; }
      });
      // A translucent area fill (a band, a fill between curves) is blended with
      // the plot background above, so it is opaque now: drawn after the curves
      // of earlier traces it would hide them. Move such a trace below the other
      // traces of its layer, keeping the order of the moved ones (the curves
      // then show at full strength where the page would tint them through the
      // fill).
      var fillAnchors = new Map();
      changes.forEach(function(change) {
        if (change.fill === undefined || !change.el.classList.contains('js-fill')) return;
        var trace = change.el.closest('g.trace');
        var layer = trace && trace.parentNode;
        if (!layer || trace.parentNode !== layer) return;
        if (!fillAnchors.has(layer)) fillAnchors.set(layer, layer.firstElementChild);
        var anchor = fillAnchors.get(layer);
        if (anchor === trace) fillAnchors.set(layer, trace.nextElementSibling);
        else if (anchor) layer.insertBefore(trace, anchor);
      });
      for (var k = 0; k < images.length; k++) {
        var item = images[k];
        var href = item.el.getAttribute('href') || item.el.getAttributeNS(XLINK, 'href');
        if (!href) continue;
        try {
          var img = new Image();
          await new Promise(function(resolve, reject) {
            img.onload = resolve;
            img.onerror = function() { reject(new Error('image')); };
            img.src = href;
          });
          if (!img.naturalWidth || !img.naturalHeight) continue;
          var canvas = document.createElement('canvas');
          canvas.width = img.naturalWidth;
          canvas.height = img.naturalHeight;
          var ctx = canvas.getContext('2d');
          ctx.fillStyle = css(item.base);
          ctx.fillRect(0, 0, canvas.width, canvas.height);
          ctx.globalAlpha = Math.max(0, Math.min(1, item.alpha));
          ctx.imageSmoothingEnabled = false;
          ctx.drawImage(img, 0, 0);
          var flattened = canvas.toDataURL('image/png');
          await new Promise(function(resolve) {
            item.el.addEventListener('load', resolve, {once: true});
            item.el.addEventListener('error', resolve, {once: true});
            item.el.setAttribute('href', flattened);
            if (item.el.hasAttributeNS(XLINK, 'href')) item.el.setAttributeNS(XLINK, 'xlink:href', flattened);
          });
        } catch (err) {
          // A cross-origin image cannot be read back; it keeps its own pixels.
        }
      }
      translucentNodes.forEach(function(node) { node.style.opacity = '1'; });
      // The WebGL canvases of 2-D traces (parallel coordinates, scattergl, splom)
      // cover the whole page, transparent where nothing is drawn: Ghostscript
      // paints that black. The part they draw on becomes one opaque image, on top
      // of a picture of the layer below them; the rest of the page stays vector.
      var container = div.querySelector('.gl-container');
      var layers = !container ? [] : Array.from(container.querySelectorAll('canvas')).filter(function(c) {
        return c.classList.contains('gl-canvas') && !c.classList.contains('gl-canvas-pick') && c.width > 0 && c.height > 0;
      });
      if (layers.length === 0) return;
      function sheet(w, h) {
        var canvas = document.createElement('canvas');
        canvas.width = w;
        canvas.height = h;
        return canvas.getContext('2d', {willReadFrequently: true});
      }
      async function picture(src) {
        var img = new Image();
        img.src = src;
        await img.decode();
        return img;
      }
      var W = layers[0].width, H = layers[0].height;
      var drawn = sheet(W, H);
      layers.forEach(function(c) { drawn.drawImage(c, 0, 0, W, H); });
      var alpha = drawn.getImageData(0, 0, W, H).data;
      var x0 = W, y0 = H, x1 = -1, y1 = -1;
      for (var y = 0, at = 3; y < H; y++) {
        for (var x = 0; x < W; x++, at += 4) {
          if (alpha[at] === 0) continue;
          if (x < x0) x0 = x;
          if (x > x1) x1 = x;
          if (y < y0) y0 = y;
          y1 = y;
        }
      }
      if (x1 >= 0) {
        var w = x1 - x0 + 1, h = y1 - y0 + 1;
        var below = full._paper.node().cloneNode(true);
        below.setAttribute('xmlns', 'http://www.w3.org/2000/svg');
        below.setAttribute('width', W);
        below.setAttribute('height', H);
        below.setAttribute('viewBox', '0 0 ' + full.width + ' ' + full.height);
        var page = sheet(w, h);
        page.fillStyle = css(paper);
        page.fillRect(0, 0, w, h);
        page.drawImage(await picture('data:image/svg+xml;charset=utf-8,' +
          encodeURIComponent(new XMLSerializer().serializeToString(below))), -x0, -y0);
        page.drawImage(drawn.canvas, -x0, -y0);
        var image = await picture(page.canvas.toDataURL('image/png'));
        image.style.cssText = 'position: absolute; left: ' + x0 * full.width / W + 'px; top: ' + y0 * full.height / H +
          'px; width: ' + w * full.width / W + 'px; height: ' + h * full.height / H + 'px;';
        container.appendChild(image);
      }
      layers.forEach(function(c) { c.style.display = 'none'; });
    })();
"""

# Draw the figure for printing: laid out at width x height and magnified by
# `scale` with a CSS transform, so a PDF `scale` enlarges the page and its
# content uniformly, exactly like the png/jpeg/svg `scale`. Subplot data that
# a late margin push left off its axes is redrawn on them first
# (`_SETTLE_SUBPLOT_LAYERS_JS`); a figure that still draws it off its axes is
# not printed. With `flatten_translucency` (the EPS page) translucent colours
# are blended over their background first (`_FLATTEN_TRANSLUCENCY_JS`).
function _pdf_render_script(
	divid::String,
	prepared::_PreparedRendererExport;
	flatten_translucency::Bool = false,
)
	options = prepared.options
	scale_js = _json_js(_format_scale(options, "pdf"))
	body = """
$(_EXPORT_RESET_DIV_JS)
    const scale = $scale_js;
    const width = $(_json_js(options.width));
    const height = $(_json_js(options.height));
    // The div is exactly the figure size: it clips its overflow, and the
    // print viewport (the page, width*scale x height*scale) would otherwise
    // size it, cutting off the figure whenever scale < 1.
    div.style.width = width + 'px';
    div.style.height = height + 'px';
    const layout = Object.assign({}, $(prepared.layout_js), {width: width, height: height});
    // A printed figure is static, like the one `Plotly.toImage` draws: a long
    // legend shows every entry, and there is no toolbar, whose half-white
    // background Ghostscript paints opaque over the corner of an EPS file.
    const config = Object.assign({}, $(prepared.config_js), {staticPlot: true});
    const epsPage = $flatten_translucency;
    // WebGL canvases (3-D scenes, maps) are bitmaps that the transform below
    // enlarges, so draw them with proportionally more pixels; plotly.js
    // accepts plotGlPixelRatio in [1, 4] and defaults to 2. A PDF scene is
    // embedded at the largest ratio, 4 px per CSS px of the layout: 384 ppi of
    // the page at scale 1 (above the 300 dpi journals ask for), and 384 / scale
    // ppi when `scale` enlarges the page (192 ppi at scale 2).
    if (config.plotGlPixelRatio == null) config.plotGlPixelRatio = 4;
$(_export_mathjax_js(prepared))    await Plotly.newPlot(div, $(prepared.data_js), layout, config);
    // Data that a late margin push left off its axes is redrawn on them.
    await ($(_SETTLE_SUBPLOT_LAYERS_JS))(div, Plotly);
$(flatten_translucency ? _FLATTEN_TRANSLUCENCY_JS : _PREPARE_PRINT_IMAGES_JS)
    if (scale !== 1) {
      div.style.transformOrigin = '0 0';
      div.style.transform = 'scale(' + scale + ')';
    }
    if (!document.getElementById('__ps_print_css')) {
      var style = document.createElement('style');
      style.id = '__ps_print_css';
      style.textContent = '@page { margin: 0 !important; } @media print { html, body { margin: 0 !important; padding: 0 !important; } }';
      document.head.appendChild(style);
    }
    return 'ok';
"""
	return _guarded_export_script(divid, options.timeout, body)
end

function _remove_failed_pdf_tempdir(tempdir::String, owner_state)
	try
		rm(tempdir; recursive = true, force = true)
		if owner_state !== nothing
			lock(owner_state.lock) do
				delete!(owner_state.owned_pdf_tempdirs, tempdir)
			end
		end
	catch cleanup_error
		@warn "Failed to remove a printToPDF temp directory." tempdir exception = (
			cleanup_error,
			catch_backtrace(),
		)
	end
	return nothing
end

function _capture_pdf_file(
	ec,
	app,
	win,
	divid::String,
	prepared::_PreparedRendererExport,
	job_id::String;
	timeout_s::Real = prepared.options.timeout,
	owner_state::Union{Nothing,_ExportState} = nothing,
	flatten_translucency::Bool = false,
)
	options = prepared.options
	script = _pdf_render_script(divid, prepared; flatten_translucency = flatten_translucency)
	result = _ec_run_limited(ec, win, script, prepared.options.timeout)
	result = _check_renderer_result(result, "drawing the PDF page")
	result == "ok" ||
		error("savefig: unexpected result from the PDF render step: $(repr(result))")

	win_id = Base.invokelatest(() -> getfield(win, :id))
	tempdir = mktempdir(; prefix = "plotlysupply-pdf-")
	if owner_state !== nothing
		lock(owner_state.lock) do
			push!(owner_state.owned_pdf_tempdirs, tempdir)
		end
	end
	tmpfile = joinpath(tempdir, "output.pdf")
	tmpfile_js = _json_js(tmpfile)
	job_id_js = _json_js(job_id)

	# Electron's printToPDF pageSize is in inches; Chromium prints 96 CSS px
	# to the inch. The figure is the magnified layout; the printed page is a
	# little larger (whole points, `_pdf_request_points`) and `_finalize_pdf`
	# crops it to the figure exactly.
	scale = _format_scale(options, "pdf")
	points_per_px = 72 / _CSS_PX_PER_INCH
	page_w_in = _json_js(_pdf_request_points(options.width * scale * points_per_px) / 72)
	page_h_in = _json_js(_pdf_request_points(options.height * scale * points_per_px) / 72)

	js_pdf = """
(function() {
  if (!global.__plotlysupply_pdf_jobs) {
    global.__plotlysupply_pdf_jobs = new Map();
  }
  const jobs = global.__plotlysupply_pdf_jobs;
  const key = $job_id_js;
  if (jobs.has(key)) return 'duplicate';
  const job = {done: false, error: null, settled: false, retire: false};
  jobs.set(key, job);
  function fail(err) {
    const current = jobs.get(key);
    if (current === job) {
      current.error = String(err);
      current.done = true;
    }
  }
  // A job abandoned on timeout (job.retire) closes its window only now that
  // the print has settled; closing it mid-print breaks later prints.
  function settle() {
    job.settled = true;
    if (!job.retire) return;
    const w = require('electron').BrowserWindow.fromId($win_id);
    if (w && !w.isDestroyed()) w.destroy();
  }
  try {
    const browserWindow = require('electron').BrowserWindow.fromId($win_id);
    if (!browserWindow) throw new Error('export BrowserWindow no longer exists');
    browserWindow.webContents.printToPDF({
      printBackground: true,
      preferCSSPageSize: true,
      margins: { marginType: 'custom', top: 0, bottom: 0, left: 0, right: 0 },
      pageSize: { width: $page_w_in, height: $page_h_in }
    }).then(function(buf) {
      const current = jobs.get(key);
      if (current !== job) return;
      try {
        require('fs').writeFileSync($tmpfile_js, buf);
        current.done = true;
      } catch (err) {
        fail(err);
      }
    }).catch(fail).finally(settle);
  } catch (err) {
    fail(err);
    job.settled = true;
  }
  return 'started';
})()
"""

	try
		result = _ec_run(ec, app, js_pdf)
		result == "started" ||
			error("savefig: the printToPDF job '$job_id' failed to start (result: $result)")
		_wait_for_pdf_job(ec, app, job_id; timeout_s = timeout_s)
		isfile(tmpfile) ||
			error("savefig: printToPDF completed without writing its private output file")
	catch
		try
			_delete_pdf_job(ec, app, job_id)
		catch cleanup_error
			@warn "Failed to remove a failed printToPDF job state." job_id exception = (
				cleanup_error,
				catch_backtrace(),
			)
		end
		_remove_failed_pdf_tempdir(tempdir, owner_state)
		rethrow()
	end

	try
		_delete_pdf_job(ec, app, job_id)
	catch
		_remove_failed_pdf_tempdir(tempdir, owner_state)
		rethrow()
	end
	return _CapturedPDF(tempdir, tmpfile, owner_state)
end

function _remove_captured_pdf_tempdir!(
	captured::_CapturedPDF,
	tempdir_remover,
)
	if tempdir_remover === nothing
		rm(captured.tempdir; recursive = true, force = true)
	else
		Base.invokelatest(tempdir_remover, captured.tempdir)
	end
	if captured.owner_state !== nothing
		lock(captured.owner_state.lock) do
			delete!(
				captured.owner_state.owned_pdf_tempdirs,
				captured.tempdir,
			)
		end
	end
	return nothing
end

# Run `f(captured)` and then remove the captured PDF's private directory. If
# `f` fails, removal is still attempted (a removal failure is only logged so
# the original error surfaces); an unremoved directory stays registered with
# its export state and is reclaimed at exit.
function _consume_captured_pdf(f, captured::_CapturedPDF; tempdir_remover = nothing)
	result = try
		f(captured)
	catch
		try
			_remove_captured_pdf_tempdir!(captured, tempdir_remover)
		catch cleanup_error
			@warn "Failed to remove a captured PDF after its post-processing failed." tempdir = captured.tempdir exception = (
				cleanup_error,
				catch_backtrace(),
			)
		end
		rethrow()
	end
	_remove_captured_pdf_tempdir!(captured, tempdir_remover)
	return result
end

# Page size of the pdf/eps output in points (1 CSS px = 72/96 pt).
function _pdf_page_points(options::_ExportOptions)
	factor = _format_scale(options, "pdf") * 72 / _CSS_PX_PER_INCH
	return (options.width * factor, options.height * factor)
end

function _ghostscript_available()
	try
		_ghostscript_command()
		return true
	catch err
		err isa ArgumentError || rethrow()
		return false
	end
end

# Final PDF bytes: the exact page box; text converted to outlines for
# `fonts = :outline`, and for `fonts = :auto` when Chromium wrote Type 3 fonts
# (it does for every non-TrueType font, e.g. CFF/OpenType fonts such as STIX);
# blanked creation/modification dates when deterministic. Ghostscript runs in
# `workdir` (the capture's private directory).
function _finalize_pdf(
	bytes::Vector{UInt8},
	options::_ExportOptions;
	workdir::Union{Nothing,AbstractString} = nothing,
)
	width_pt, height_pt = _pdf_page_points(options)
	bytes = _pdf_set_page_box(bytes, width_pt, height_pt)
	outline = options.fonts === :outline
	if options.fonts === :auto
		type3 = _pdf_type3_fonts(bytes)
		if !isempty(type3)
			if _ghostscript_available()
				outline = true
			else
				@warn "savefig(pdf): the PDF holds Type 3 fonts ($(join(type3, ", "))), " *
					  "which some journal checks reject, and Ghostscript (`gs`), which " *
					  "fonts = :auto uses to convert them to outlines, is not on PATH. " *
					  "Install Ghostscript, or use a TrueType font (e.g. Arial, Times New " *
					  "Roman, Liberation, DejaVu), or pass fonts = :embed to silence this." maxlog = 1
			end
		end
	end
	if outline
		workdir === nothing &&
			throw(ArgumentError("savefig(pdf): outlining text needs a work directory."))
		source = joinpath(workdir, "page-text.pdf")
		target = joinpath(workdir, "page-outlined.pdf")
		write(source, bytes)
		_pdf_outline_text(source, target; timeout_s = options.timeout)
		bytes = _pdf_set_page_box(read(target), width_pt, height_pt)
	end
	options.deterministic && (bytes = _pdf_blank_dates(bytes))
	return bytes
end

# EPS from its own capture (drawn with translucent colours blended over their
# background): exact page box, Ghostscript eps2write (text as outlines unless
# `fonts = :embed`), the bounding box set to the whole page, blank dates.
function _finalize_eps(captured::_CapturedPDF, options::_ExportOptions)
	width_pt, height_pt = _pdf_page_points(options)
	pdf_path = joinpath(captured.tempdir, "page.pdf")
	write(pdf_path, _pdf_set_page_box(read(captured.path), width_pt, height_pt))
	eps_path = joinpath(captured.tempdir, "output.eps")
	_pdf_to_eps(pdf_path, eps_path; timeout_s = options.timeout, outline = options.fonts !== :embed)
	bytes = _eps_set_bounding_box(read(eps_path), width_pt, height_pt)
	options.deterministic && (bytes = _eps_blank_dates(bytes))
	return bytes
end

# ── savefig: rendering ──────────────────────────────────────────────

# Draw every renderer format of one call in the export window while holding
# its lock. Images are captured first so a failure leaves no PDF behind. pdf
# and eps are printed separately (the EPS page has its translucent colours
# blended, `_FLATTEN_TRANSLUCENCY_JS`); if a later print fails, the earlier
# capture's directory is removed before the error propagates.
function _capture_renderer_outputs(
	state::_ExportState,
	ec,
	app,
	win,
	divid::String,
	prepared::_PreparedRendererExport,
	image_formats::Vector{String},
	pdf_formats::Vector{String},
	pdf_timeout_s::Real,
)
	urls = Dict{String,String}()
	for fmt in image_formats
		urls[fmt] = _capture_image_data_url(ec, win, divid, prepared, fmt)
	end
	captures = Pair{String,_CapturedPDF}[]
	# What went wrong (`_EXPORT_NOTES_JS`; `nothing`: nothing can have).
	notes = nothing
	try
		for fmt in pdf_formats
			job_id = _next_pdf_job_id_locked!(state)
			captured = _capture_pdf_file(
				ec,
				app,
				win,
				divid,
				prepared,
				job_id;
				timeout_s = pdf_timeout_s,
				owner_state = state,
				flatten_translucency = fmt == "eps",
			)
			push!(captures, fmt => captured)
		end
		(prepared.math || prepared.places) && (notes = _ec_run(ec, win, _EXPORT_NOTES_JS))
	catch
		_discard_captured_pdfs(captures)
		rethrow()
	end
	return (urls, captures, notes)
end

# Remove the private directories of captures that will not be consumed.
function _discard_captured_pdfs(captures)
	for (_, captured) in captures
		try
			_remove_captured_pdf_tempdir!(captured, nothing)
		catch cleanup_error
			@warn "Failed to remove an unused printToPDF capture." tempdir = captured.tempdir exception = (
				cleanup_error,
				catch_backtrace(),
			)
		end
	end
	return nothing
end

# Produce the bytes of every format in `formats` (each drawn once). Decoding,
# post-processing and Ghostscript run after the export lock is released.
function _export_outputs(
	formats,
	renderer::Union{Nothing,_PreparedRendererExport},
	document::Union{Nothing,_PreparedDocumentExport};
	state::_ExportState = _EXPORT_STATE,
	ec = nothing,
	pdf_timeout_s::Union{Nothing,Real} = nothing,
)
	outputs = Dict{String,Vector{UInt8}}()
	for fmt in formats
		fmt in ("html", "json") || continue
		document isa _PreparedDocumentExport ||
			throw(ArgumentError("document export was not prepared"))
		outputs[fmt] = _document_bytes(fmt, document)
	end
	image_formats = String[fmt for fmt in _IMAGE_FORMATS if fmt in formats]
	pdf_formats = String[fmt for fmt in ("pdf", "eps") if fmt in formats]
	isempty(image_formats) && isempty(pdf_formats) && return outputs
	renderer isa _PreparedRendererExport ||
		throw(ArgumentError("renderer export was not prepared"))
	options = renderer.options
	pdf_timeout = pdf_timeout_s === nothing ? options.timeout : pdf_timeout_s
	urls, captures, notes = _with_export_window(
		state;
		ec = ec,
		timeout_s = options.timeout,
	) do backend, app, win, divid
		try
			_capture_renderer_outputs(
				state,
				backend,
				app,
				win,
				divid,
				renderer,
				image_formats,
				pdf_formats,
				pdf_timeout,
			)
		catch err
			if err isa _ExportTimeoutError
				# The page may still be drawing the abandoned figure. A window
				# still printing closes itself when its print settles.
				_retire_export_window_locked!(
					state;
					throw_errors = false,
					close_window = !err.window_closes_itself,
				)
				# A renderer timeout is a renderer failure like the others
				# (documented as ErrorException), not an internal type.
				throw(ErrorException(err.message))
			end
			# A request abandoned by an interrupt leaves the page drawing its
			# figure: the next export uses a fresh window, retired once the
			# connection has caught up (electron_channel.jl).
			if _ec_owed(app) > 0
				state.ready = false
			elseif !(err isa InterruptException)
				# A renderer failure (plotly.js threw while drawing) can leave
				# the page broken for later figures: after an all-NaN surface
				# failed in WebGL, every later surface export failed with
				# "Cannot set properties of null" (threed-live-r2-03). The next
				# export draws in a fresh window.
				_retire_export_window_locked!(state; throw_errors = false)
				state.ready = false
			end
			rethrow()
		end
	end
	notes === nothing || _note_export(renderer, notes)

	for (index, (fmt, captured)) in enumerate(captures)
		try
			_consume_captured_pdf(captured) do pdf
				outputs[fmt] = fmt == "pdf" ?
					_finalize_pdf(read(pdf.path), options; workdir = pdf.tempdir) :
					_finalize_eps(pdf, options)
			end
		catch
			_discard_captured_pdfs(captures[(index + 1):end])
			rethrow()
		end
	end
	for fmt in image_formats
		outputs[fmt] = _finalize_image(urls[fmt], fmt, options)
	end
	return outputs
end

function _savefig_prepared(
	io::Union{IO,Nothing},
	p::Plot,
	fmt::String,
	prepared;
	state::_ExportState = _EXPORT_STATE,
	ec = nothing,
	pdf_timeout_s::Union{Nothing,Real} = nothing,
)
	renderer = prepared isa _PreparedRendererExport ? prepared : nothing
	document = if prepared isa _PreparedDocumentExport
		prepared
	elseif prepared === nothing && fmt in ("html", "json")
		_prepare_document_export(p, NamedTuple())
	else
		nothing
	end
	outputs = _export_outputs(
		(fmt,),
		renderer,
		document;
		state = state,
		ec = ec,
		pdf_timeout_s = pdf_timeout_s,
	)
	bytes = outputs[fmt]
	# Publish or return existing bytes without copying them into another buffer.
	io === nothing && return bytes
	# User-controlled I/O happens after the renderer lock is released.
	write(io, bytes)
	return nothing
end

# ── savefig: files ──────────────────────────────────────────────────

# Resolve the file a savefig destination really names: symbolic links are
# followed (so the link survives and its target is written), and the
# destination must be a regular file or not exist, inside an existing directory.
# `who` is the function the user called (`savefig`, `savejson`).
function _resolve_savefig_target(filename::AbstractString; who::AbstractString = "savefig")
	isempty(filename) && throw(ArgumentError("$(who): the file name is empty."))
	target = String(filename)
	hops = 0
	while true
		parent, name = splitdir(target)
		isempty(parent) && (parent = ".")
		isdir(parent) || throw(ArgumentError(
			ispath(parent) ?
				"$(who): the destination's parent is not a directory: $(repr(parent))" :
				"$(who): destination directory does not exist: $(repr(parent))",
		))
		# Relative links are interpreted in the actual directory containing
		# the link. This also gives aliased parents one batch destination.
		parent = realpath(parent)
		target = joinpath(parent, name)
		islink(target) || break
		# Same bound as the kernel's MAXSYMLINKS on Linux.
		hops += 1
		hops > 40 && throw(ArgumentError(
			"$(who): too many levels of symbolic links: $(repr(filename))",
		))
		link = readlink(target)
		target = isabspath(link) ? link : joinpath(parent, link)
	end
	isdir(target) &&
		throw(ArgumentError("$(who): destination is a directory: $(repr(filename))"))
	isfile(target) && return realpath(target)
	ispath(target) && throw(ArgumentError(
		"$(who): destination exists and is not a regular file: $(repr(filename))",
	))
	return target
end

# Create a new, uniquely named file in `parent` with O_EXCL and mode 0o666, so
# the operating system applies the umask exactly as for an ordinary new file.
function _create_exclusive_temp(parent::AbstractString)
	flags = Base.Filesystem.JL_O_WRONLY | Base.Filesystem.JL_O_CREAT | Base.Filesystem.JL_O_EXCL
	for _ in 1:100
		path = tempname(parent; cleanup = false)
		file = try
			Base.Filesystem.open(path, flags, 0o666)
		catch err
			err isa Base.IOError && err.code == Base.UV_EEXIST && continue
			rethrow()
		end
		return (path, file)
	end
	error("savefig: could not create a unique temporary file in $(repr(parent))")
end

# Run a check on a temporary file created with the same flags publication uses.
# The requested destination is untouched.
function _with_savefig_directory_probe(check, parent::AbstractString)
	path, file = try
		_create_exclusive_temp(parent)
	catch err
		(err isa Base.IOError || err isa SystemError) || rethrow()
		throw(ArgumentError(
			"savefig: cannot write to the destination directory $(repr(parent)): " *
			sprint(showerror, err),
		))
	end
	try
		close(file)
		return check(path)
	finally
		rm(path; force = true)
	end
end

function _check_savefig_writable(target::String)
	_with_savefig_directory_probe(_ -> nothing, dirname(target))
	return target
end

function _check_unique_savefig_targets(targets::Vector{String}, names)
	length(targets) <= 1 && return nothing
	duplicate() = throw(ArgumentError(
		"savefig: the same destination appears more than once in $(repr(names)).",
	))
	allunique(targets) || duplicate()
	folded = Set{Tuple{String,String}}()
	case_sensitive = Set{String}()
	for target in targets
		parent, name = splitdir(target)
		parent in case_sensitive && continue
		key = (parent, lowercase(name))
		if key in folded
			# The final files may not exist yet. Test the directory using our
			# own temporary file (tempname's basename starts with "jl_").
			aliases = _with_savefig_directory_probe(parent) do path
				Base.Filesystem.samefile(path, joinpath(parent, uppercase(basename(path))))
			end
			aliases && duplicate()
			push!(case_sensitive, parent)
		else
			push!(folded, key)
		end
	end
	return nothing
end

# Publish `bytes` at `target` with one rename from a temp file in the same
# directory. An existing file keeps its permission bits; a new file gets the
# umask-derived mode of an ordinary new file.
function _publish_atomically(
	target::String,
	bytes::AbstractVector{UInt8};
	renamer = Base.Filesystem.rename,
)
	existing_mode = isfile(target) ? (filemode(target) & 0o7777) : nothing
	temp_path, file = _create_exclusive_temp(dirname(target))
	try
		try
			write(file, bytes)
		finally
			close(file)
		end
		existing_mode === nothing || chmod(temp_path, existing_mode)
		# Avoid `mv(...; force=true)`: its fallback can remove the old target
		# before a later copy/rename error.
		Base.invokelatest(renamer, temp_path, target)
	catch
		try
			rm(temp_path; force = true)
		catch cleanup_error
			@warn "Failed to remove an unpublished savefig temp file." temp_path exception = (
				cleanup_error,
				catch_backtrace(),
			)
		end
		rethrow()
	end
	return nothing
end

function _savefig_atomic(
	filename::AbstractString,
	target::String,
	p::Plot,
	fmt::String,
	prepared;
	state::_ExportState = _EXPORT_STATE,
	ec = nothing,
	pdf_timeout_s::Union{Nothing,Real} = nothing,
	renamer = Base.Filesystem.rename,
)
	bytes = _savefig_prepared(
		nothing,
		p,
		fmt,
		prepared;
		state = state,
		ec = ec,
		pdf_timeout_s = pdf_timeout_s,
	)
	_publish_atomically(target, bytes; renamer = renamer)
	return filename
end

_export_plot(p::Plot) = p
_export_plot(sp::SyncPlot) = sp.plot

function _savefig_filename(
	filename::AbstractString,
	p::Union{Plot,SyncPlot},
	format,
	kwargs;
	state::_ExportState = _EXPORT_STATE,
	ec = nothing,
)
	fmt = _filename_export_format(filename, format)
	plot = _export_plot(p)
	target = _resolve_savefig_target(filename)
	prepared = _prepare_savefig(plot, fmt, kwargs)
	_check_savefig_writable(target)
	return _savefig_atomic(
		filename,
		target,
		plot,
		fmt,
		prepared;
		state = state,
		ec = ec,
	)
end

function _savefig_many(
	filenames::AbstractVector,
	p::Union{Plot,SyncPlot},
	kwargs;
	state::_ExportState = _EXPORT_STATE,
	ec = nothing,
)
	haskey(kwargs, :format) && throw(ArgumentError(
		"savefig: `format` cannot be combined with a vector of file names; " *
		"each format is taken from its file extension.",
	))
	isempty(filenames) && throw(ArgumentError("savefig: no file names given."))
	for filename in filenames
		filename isa AbstractString || throw(ArgumentError(
			"savefig: file names must be strings; got $(typeof(filename)).",
		))
	end
	names = String[String(filename) for filename in filenames]
	formats = String[_filename_export_format(name, nothing) for name in names]
	targets = String[_resolve_savefig_target(name) for name in names]
	_check_unique_savefig_targets(targets, names)
	plot = _export_plot(p)
	distinct = unique(formats)
	prepared = _prepare_export(plot, distinct, kwargs)
	foreach(_check_savefig_writable, unique(targets))
	outputs = _export_outputs(
		distinct,
		prepared.renderer,
		prepared.document;
		state = state,
		ec = ec,
	)
	for (target, fmt) in zip(targets, formats)
		_publish_atomically(target, outputs[fmt])
	end
	return names
end

"""
	savefig(fig, filename::AbstractString; kwargs...) -> filename
	savefig(filename::AbstractString, fig; format = nothing, kwargs...) -> filename
	savefig(fig, filenames::AbstractVector{<:AbstractString}; kwargs...) -> Vector{String}
	savefig(io::IO, fig; format = nothing, kwargs...)
	savefig(fig; format = "png", kwargs...) -> Vector{UInt8}

Export a `Plot`, `SyncPlot` or `SubplotFigure` to a file, several files, a
stream, or a byte vector. The caller's figure is never modified.

# Formats
`"png"`, `"jpeg"` (`".jpg"` is accepted), `"tiff"` (`".tif"` is accepted),
`"svg"`, `"pdf"`, `"eps"`, `"html"`, `"json"`. With a file name the format
comes from the extension (no extension means png) unless `format` is given;
for a stream or bytes it defaults to `"png"`. png/jpeg/tiff/svg/pdf are drawn
by plotly.js in a hidden Electron window (no Kaleido or Python needed); eps is
converted from a PDF print by Ghostscript (`gs` must be on `PATH`); html and
json are written in-process. JSON and HTML write non-finite numbers (`NaN`,
`±Inf`) as `null`, which plotly.js draws as a gap. An html file embeds the
bundled plotly.js renderer (about 4.8 MB) and loads MathJax from its CDN when
mathematical text is present.

What each file contains:
- png: 8-bit RGBA of exactly `round(width * scale)` x `round(height * scale)`
  pixels.
- jpeg: Chromium's baseline JPEG (quality 0.92, lossy); transparent areas are
  white.
- tiff: baseline TIFF 6.0 with lossless LZW compression, 8-bit RGB (RGBA with
  unassociated alpha when a pixel is translucent, e.g. `background =
  :transparent`) and XResolution/YResolution in dots per inch. It is drawn at
  300 dpi unless `dpi` or `scale` says otherwise.
- svg: plotly.js's SVG. Text is `<text>` in the figure's font, which is not
  embedded (the viewer needs the font); LaTeX labels are glyph paths. With
  physical `units` the root `width`/`height` carry the unit (`"88mm"`), else
  CSS px; the `viewBox` is the layout in CSS px.
- pdf: Chromium's vector PDF on a page of exactly `width x height` (times
  `scale`) points. Paths stay vector, transparency is kept, images (heatmaps,
  3-D/WebGL scenes) are embedded losslessly, and LaTeX labels are glyph
  paths. Text: see `fonts`.
- eps: Ghostscript `eps2write` (PostScript level 2) of a PDF print, vector,
  with `%%BoundingBox` = the whole page. EPS has no transparency: every
  translucent colour is replaced by its blend over the background it is drawn
  on (the plot area, else the paper; a translucent background is blended over
  white) and translucent images are composited onto it, so a 30 % band prints
  light, as in the PDF. A translucent mark drawn over another mark covers it
  instead of letting it show through; export pdf to keep true transparency.

# Keyword arguments
- `format::Union{Nothing,AbstractString,Symbol} = nothing`: output format, overriding
  the extension. Not allowed with a vector of file names.
- `width`, `height::Real`: figure size in `units`. Default: the figure's
  `layout.width`/`layout.height` when set, else the default size of the style
  the figure carries (journal styles set one), else 700 x 500 px. A figure that
  carries no style (built under `:default` and never changed inside
  `with_style`) is exported at 700 x 500 px, also inside `with_style(:ieee)`:
  the export follows the figure, not the active style's default size. The
  size must be at least 10 px (plotly.js's layout minimum).
- `units::Symbol = :px`: unit of `width`/`height`: `:px` (CSS pixel, 1/96 in),
  `:in`, `:cm`, `:mm` or `:pt` (1/72 in). The pdf/eps page is exact in points
  for supported sizes. A raster gets the nearest whole number of pixels,
  within Chromium's limits on each canvas dimension and on the total area.
- `scale::Real`: uniform magnification. png/jpeg/tiff get `scale` times
  more pixels; svg/pdf/eps get a `scale` times larger page with the same
  layout (text, markers and lines grow with it). Default: 1, except for
  rasters drawn at 300 dpi by default (see `dpi`). A 3-D scene is a WebGL
  bitmap of at most 4 pixels per CSS px of the layout (plotly.js's limit):
  384 ppi of a pdf or svg page at scale 1 (eps is converted from the pdf) and
  384 / `scale` ppi of a larger page (192 ppi at scale 2); a raster above
  384 dpi (scale 4) draws the scene resampled from that bitmap.
- `dpi::Real`: raster resolution in dots per inch, an alternative to `scale`
  (passing both is an error). png/jpeg/tiff are drawn at `scale = dpi/96` and
  record the resolution (PNG `pHYs` chunk, JPEG JFIF density, TIFF
  resolution tags), so `width = 3.5, units = :in, dpi = 300` gives a
  1050-px-wide image that prints 3.5 in wide. With neither `dpi` nor
  `scale`, tiff is drawn at 300 dpi, and so are png and jpeg when the style
  the figure carries (the default look for a figure that carries none) has a
  physical width: every journal preset (`:ieee`, `:aps`, ...) and any style
  registered with a width. A 3.5 in `:ieee` figure is then 1050 px wide and
  records 300 dpi; under `:default` and `:publication` png/jpeg keep scale 1.
  Otherwise png/jpeg record `96 * scale` dpi when `units` is physical (none
  for `:px`, as in 1.x), and tiff always records its resolution. `dpi` and
  `scale` always win. Vector formats keep their physical size and ignore
  `dpi`.
- `fonts::Symbol = :auto`: text in pdf and eps. pdf: `:auto` keeps text as
  text in subset-embedded TrueType (CID) fonts when the figure's fonts are
  TrueType (Arial, Times New Roman, Verdana, Liberation, DejaVu, …); Chromium
  can embed other fonts (CFF/OpenType-PS such as STIX or Latin Modern) only
  as Type 3 fonts, which many journal checks reject, so then the whole page's
  text is converted to outlines with Ghostscript (without Ghostscript the Type
  3 fonts are kept and a warning names them). Any Type 3 font on the page
  triggers this, not only the figure's own: one label with a glyph that the
  figure's font lacks (a dingbat such as ✓, some arrows, emoji) falls back to
  a system font that Chromium embeds as Type 3, and the whole page is then
  outlined without a warning. `:embed` keeps Chromium's fonts
  as they are; `:outline` always draws text as outlines (needs Ghostscript).
  eps: text is always outlines (no font in the file) unless `:embed`, which
  lets Ghostscript embed Type 3/Type 42 fonts. Outlined text prints the same
  but cannot be selected or searched.
- `deterministic::Bool = true`: blank the PDF creation/modification dates and
  the EPS creation date, and give SVG/PDF elements fixed ids (`uid`s are set
  on the export copy only). Repeated exports of the same 2-D figure are then
  byte-identical in every format. A 3-D scene embeds a WebGL bitmap in an
  image export. Anti-aliased edge pixels in that bitmap can vary between
  exports, so files containing it may differ.
- `background = nothing`: figure background. `nothing` keeps the figure's own
  colours; a colour (`"white"`, `:black`, `"#ffeedd"`, `"rgba(0,0,0,0.5)"`, or
  any other colour a `color` keyword takes, a Colors.jl `Colorant` included)
  sets the paper background;
  `:transparent` clears the paper, plot-area and
  3-D scene/polar/ternary/geo backgrounds, and leaves out the 3-D axis panes
  (`showbackground`), so nothing opaque remains behind the data (useful for
  png and svg).
- `tight::Bool = false`: apply [`tight_layout!`](@ref) to the export copy, which
  trims the margins to the labels.
- `timeout::Real = $(Int(_DEFAULT_EXPORT_TIMEOUT_S))`: timeout in seconds for
  Electron startup, Plotly.js readiness polling, drawing, PDF printing, and
  Ghostscript. Readiness polling checks elapsed time after each renderer
  reply.

`html` and `json` validate every keyword but ignore the size, resolution and
renderer options; `background` and `tight` apply to all formats. The 3-D scene cameras of an
html or json file are not panned: a camera centre PlotlySupply had moved to frame
the data (or one the live window kept after a pan) is written back at the centre of
the scene box (camera `center = (0, 0, 0)`), the pivot of interactive rotation, so the
interactive page orbits the middle of the scene.

A file is written atomically: the output goes to a temporary file in the same
directory, which then replaces the destination in one rename. A symbolic link
is followed and its target replaced, an existing file keeps its permission
bits, and a new file gets the usual mode for new files (umask applied).
With several file names the options and destinations are validated first.
Each distinct format is rendered once and the files are published one by one
after all the outputs are ready.

LaTeX labels are typeset by MathJax $(_MATHJAX_VERSION) in the font chosen with
[`set_default_mathtext!`](@ref)`(; font = ...)`, one of `"Latin-Modern"` (the
default), `"TeX"`, `"STIX-Web"` and `"Asana-Math"`. When no font is set that way,
the environment variable `PLOTLYSUPPLY_MATHJAX_SVG_FONT` (same names) is used.
The font applies to html and image export and to live windows. TeX that MathJax
cannot read is drawn as its source, with a warning.

# Errors
`ArgumentError` for unknown keywords, invalid values, an unsupported format, a
missing or unwritable destination directory, or EPS (or `fonts = :outline`
pdf) without Ghostscript, before anything is drawn or any output file is written.
SVG and raster captures also raise `ArgumentError` if drawn text contains a
character XML cannot hold. Renderer failures raise `ErrorException`.

```julia
fig = plot_scatter(1:10, rand(10); xlabel = "x", ylabel = "y")
savefig(fig, "figure.pdf"; width = 88, height = 66, units = :mm)
savefig(fig, "figure.tif"; width = 88, height = 66, units = :mm, dpi = 600)
savefig(fig, "figure.png"; width = 3.5, height = 2.5, units = :in, dpi = 300)
savefig(fig, ["figure.svg", "figure.eps"]; background = :transparent)
savefig(fig, "figure-outlined.pdf"; fonts = :outline)
bytes = savefig(fig; format = "svg")
```
"""
function savefig(
	io::IO,
	p::Plot;
	format = nothing,
	kwargs...,
)
	return _savefig_single(io, p, format, kwargs)
end

savefig(io::IO, sp::SyncPlot; kwargs...) = savefig(io, sp.plot; kwargs...)

function savefig(p::Union{Plot,SyncPlot}; format = nothing, kwargs...)
	return _savefig_single(nothing, _export_plot(p), format, kwargs)
end

function _savefig_single(io::Union{IO,Nothing}, p::Plot, format, kwargs)
	fmt = _validate_export_format(format === nothing ? "png" : format)
	prepared = _prepare_savefig(p, fmt, kwargs)
	return _savefig_prepared(io, p, fmt, prepared)
end

function savefig(
	filename::AbstractString,
	p::Union{Plot,SyncPlot};
	format = nothing,
	kwargs...,
)
	return _savefig_filename(filename, p, format, kwargs)
end

savefig(p::Union{Plot,SyncPlot}, filename::AbstractString; kwargs...) =
	savefig(filename, p; kwargs...)

savefig(p::Union{Plot,SyncPlot}, filenames::AbstractVector; kwargs...) =
	_savefig_many(filenames, p, kwargs)

"""
	savejson(sp::SyncPlot, filename::AbstractString)

Write the JSON figure specification of `sp`'s plot to `filename` (which must
end in `.json`), atomically and with non-finite numbers written as `null`.
Returns `sp.plot`.
"""
function PlotlyBase.savejson(sp::SyncPlot, filename::AbstractString; kwargs...)
	_compat_reject_keywords("savejson", kwargs)
	lowercase(splitext(filename)[2]) == ".json" || throw(ArgumentError(
		"savejson: the file name must end in .json; use savefig for other formats.",
	))
	# The destination is checked here so its errors name savejson.
	_resolve_savefig_target(filename; who = "savejson")
	savefig(filename, sp.plot; format = "json")
	return sp.plot
end
PlotlyBase.trace_map(sp::SyncPlot, axis) = PlotlyBase.trace_map(sp.plot, axis)
PlotlyBase._is3d(sp::SyncPlot) = PlotlyBase._is3d(sp.plot)

Base.size(sp::SyncPlot) = size(sp.plot)

# The subplot kind a trace type is drawn in ("xy", "polar", "scene", "geo",
# "domain", ...), from plotly's schema; `nothing` for a type it does not know.
function _add_trace_subplot_kind(trace::GenericTrace)
	type = get(trace.fields, :type, "scatter")
	(type isa AbstractString || type isa Symbol) || return nothing
	return _subplot_kind_of_trace_type(Symbol(type))
end

# add_trace!(p, trace; row, col) into a cell of another kind (a Cartesian
# trace into a polar cell) is drawn outside the cell by plotly.js: an
# ArgumentError before the figure changes (invariant 4). A plain figure (one
# Cartesian cell, no grid made by make_subplots) takes any trace, as plotly
# places it itself.
function _check_add_trace_cell(p::Plot, trace::GenericTrace, row, col)
	subplots = p.layout.subplots
	grid = subplots === nothing ? nothing : subplots.grid_ref
	(grid isa AbstractMatrix && !isempty(grid)) || return nothing
	plain = size(grid) == (1, 1) && isassigned(grid, 1, 1) && !isempty(grid[1, 1]) &&
		grid[1, 1][1].subplot_kind == "xy"
	plain && return nothing
	(row isa Integer && col isa Integer) || return nothing
	checkbounds(Bool, grid, row, col) && isassigned(grid, row, col) && !isempty(grid[row, col]) ||
		return nothing   # PlotlyBase reports a cell outside the grid
	cell = _current_subplot_id(grid[row, col][1].subplot_kind)
	kind = _add_trace_subplot_kind(trace)
	(kind === nothing || kind == cell) && return nothing
	throw(ArgumentError(
		"add_trace!: a $(get(trace.fields, :type, "scatter")) trace is drawn in a $(repr(kind)) " *
		"subplot, but cell ($(row), $(col)) is $(repr(cell)); create the grid with a matching " *
		"`specs` entry (e.g. `Spec(kind = $(repr(kind)))`) or add the trace to a $(repr(kind)) cell.",
	))
end

# PlotlyBase's `row`/`col`/`secondary_y` of `add_trace!` on a Plot, checked
# before anything changes (PlotlyBase raised a BoundsError for an index below
# 1, only logged an unknown string and added the trace anyway, and raised its
# own ErrorException for `secondary_y` on a cell without a secondary axis).
# Returns `(row, col)` in the types PlotlyBase takes: "all" (also for `:`), an
# `Int` or a `Vector{Int}`.
function _check_add_trace_target(p::Plot, row, col, secondary_y)
	secondary_y isa Bool || throw(ArgumentError(
		"add_trace!: `secondary_y` must be true or false; got $(repr(secondary_y)).",
	))
	subplots = p.layout.subplots
	grid = subplots === nothing ? nothing : subplots.grid_ref
	(grid isa AbstractMatrix && !isempty(grid)) || throw(ArgumentError(
		"add_trace!: the figure has no subplot grid to place the trace in; use " *
		"`addtraces!(p, trace)` or `push!(p.data, trace)`.",
	))
	rows = _verb_plot_indices(row, size(grid, 1), "row", "add_trace!")
	cols = _verb_plot_indices(col, size(grid, 2), "col", "add_trace!")
	for c in cols, r in rows
		(isassigned(grid, r, c) && !isempty(grid[r, c])) || throw(ArgumentError(
			"add_trace!: subplot cell ($(r), $(c)) is empty (a `nothing` spec or a cell " *
			"covered by a spanning one); select a cell that has axes.",
		))
		secondary_y && length(grid[r, c]) < 2 && throw(ArgumentError(
			"add_trace!: `secondary_y = true` needs a secondary y axis in cell ($(r), $(c)); " *
			"create the grid with `make_subplots(...; specs = ...)` and " *
			"`Spec(secondary_y = true)` for that cell.",
		))
	end
	normal(value, indices) = (value isa Colon || value isa AbstractString) ? "all" :
		value isa Integer ? Int(value) : indices
	return normal(row, rows), normal(col, cols)
end

function _invoke_plot_add_trace!(
	p::Plot,
	trace::GenericTrace;
	kw...,
)
	_compat_reject_keywords("add_trace!", kw, (:row, :col, :secondary_y))
	row, col = _check_add_trace_target(p, get(kw, :row, 1), get(kw, :col, 1), get(kw, :secondary_y, false))
	_check_add_trace_cell(p, trace, row, col)
	try
		return invoke(
			PlotlyBase.add_trace!,
			Tuple{Plot,GenericTrace},
			p,
			trace;
			row = row,
			col = col,
			secondary_y = get(kw, :secondary_y, false),
		)
	catch err
		# PlotlyBase reports a cell outside the grid as a plain ErrorException.
		err isa ErrorException && occursin("too large for layout", err.msg) &&
			throw(ArgumentError("add_trace!: $(err.msg); `row` and `col` must address a cell of the figure's grid."))
		rethrow()
	end
end

function PlotlyBase.add_trace!(
	p::_RefreshablePlot,
	trace::GenericTrace;
	kw...,
)
	return _transactional_full_plot_mutation!(
		p;
		mutation_scope = _APPEND_TRACE_MUTATION_SCOPE,
	) do current
		_invoke_plot_add_trace!(current, trace; kw...)
	end
end

function PlotlyBase.add_trace!(sp::SyncPlot, trace::GenericTrace; kw...)
	return _mutate_and_refresh_syncplot!(
		sp;
		mutation_scope = _APPEND_TRACE_MUTATION_SCOPE,
	) do current
		_invoke_plot_add_trace!(current, trace; kw...)
	end
end

function PlotlyBase.redraw!(sp::SyncPlot; kwargs...)
	_compat_reject_keywords("redraw!", kwargs)
	# Rebuild the window from the committed model (`_prepare_redraw_transaction`).
	_syncplot_transaction!(sp, _prepare_redraw_transaction)
	return sp
end

function PlotlyBase.purge!(sp::SyncPlot; kwargs...)
	_compat_reject_keywords("purge!", kwargs)
	prepare = (target, current) ->
		_prepare_purge_transaction(target, current)
	_syncplot_transaction!(sp, prepare)
	return sp
end

function _syncplot_to_image_script(sp::SyncPlot, kwargs)
	divid_js = _json_js(getfield(sp, :divid))
	options_js = _json_js(kwargs)
	return """
(async function() {
  if (typeof Plotly === "undefined" || typeof Plotly.toImage !== "function") {
    throw new Error("Plotly.toImage is unavailable in the SyncPlot window");
  }
  const div = document.getElementById($divid_js);
  if (!div) throw new Error("SyncPlot plot div was not found");
  return await Plotly.toImage(div, $options_js);
})()
"""
end

function _syncplot_download_image_script(sp::SyncPlot, kwargs)
	divid_js = _json_js(getfield(sp, :divid))
	options_js = _json_js(kwargs)
	return """
(async function() {
  if (typeof Plotly === "undefined" || typeof Plotly.downloadImage !== "function") {
    throw new Error("Plotly.downloadImage is unavailable in the SyncPlot window");
  }
  const div = document.getElementById($divid_js);
  if (!div) throw new Error("SyncPlot plot div was not found");
  await Plotly.downloadImage(div, $options_js);
  return null;
})()
"""
end

function PlotlyBase.to_image(sp::SyncPlot; kwargs...)
	_require_open_syncplot_window(sp)
	js = _syncplot_to_image_script(sp, kwargs)
	# The capture reads the live page directly: bring it up to date first (a
	# page built with an older `set_default_mathtext!(; font,
	# inherit_text_font)` is reloaded, a desynchronized renderer is rebuilt
	# from the committed model). The model itself is not changed.
	_syncplot_refresh_page!(sp)
	ec = _syncplot_backend(sp)
	result = _ec_run(ec, getfield(sp, :window), js)
	result isa AbstractString || error(
		"Plotly.toImage returned a non-string result of type $(typeof(result))",
	)
	return String(result)
end

function PlotlyBase.download_image(sp::SyncPlot; kwargs...)
	_require_open_syncplot_window(sp)
	js = _syncplot_download_image_script(sp, kwargs)
	# As in `to_image`: capture an up-to-date page, never a stale one.
	_syncplot_refresh_page!(sp)
	ec = _syncplot_backend(sp)
	_ec_run(ec, getfield(sp, :window), js)
	return nothing
end

const _SYNCPLOT_MISSING_CREATION_SPEC_ERROR =
	"Cannot clone this SyncPlot because its original window options are unavailable. " *
	"Copy `sp.plot`, then call `to_syncplot(plot; width=..., height=..., " *
	"title=..., show=..., autoplay=..., timeout_s=...)` with explicit window options."

struct _SyncPlotModelDeepcopyContext end
const _SYNCPLOT_MODEL_DEEPCOPY_CONTEXT = _SyncPlotModelDeepcopyContext()
const _SYNCPLOT_MODEL_REFERENCE_ERROR =
	"Cannot clone a SyncPlot whose plot model contains a SyncPlot reference."
const _SYNCPLOT_NESTED_DEEPCOPY_ERROR =
	"Cannot deepcopy a SyncPlot as part of another object because native " *
	"window creation cannot be rolled back if a later deepcopy operation fails. " *
	"Deepcopy the SyncPlot directly instead."

function _syncplot_creation_spec(sp::SyncPlot)
	spec = getfield(sp, :_resources).creation_spec
	spec === nothing &&
		throw(ArgumentError(_SYNCPLOT_MISSING_CREATION_SPEC_ERROR))
	return spec
end

function _create_syncplot_clone(
	sp::SyncPlot,
	plot_clone::Plot,
	spec::_SyncPlotCreationSpec,
)
	return _create_syncplot_window(
		_syncplot_backend(sp),
		plot_clone;
		app = sp.app,
		width = spec.width,
		height = spec.height,
		title = spec.title,
		show = spec.show,
		autoplay = spec.autoplay,
		timeout_s = spec.timeout_s,
	)
end

function _clone_syncplot(sp::SyncPlot)
	spec = _syncplot_creation_spec(sp)
	stackdict = IdDict()
	stackdict[_SYNCPLOT_MODEL_DEEPCOPY_CONTEXT] = sp
	plot_clone = try
		_clone_plot_model(sp.plot, stackdict)
	finally
		delete!(stackdict, _SYNCPLOT_MODEL_DEEPCOPY_CONTEXT)
	end
	return _create_syncplot_clone(sp, plot_clone, spec)
end

Base.copy(sp::SyncPlot) = _clone_syncplot(sp)
PlotlyBase.fork(sp::SyncPlot) = _clone_syncplot(sp)
Base.deepcopy(sp::SyncPlot) = _clone_syncplot(sp)

function Base.deepcopy_internal(sp::SyncPlot, stackdict::IdDict)
	haskey(stackdict, _SYNCPLOT_MODEL_DEEPCOPY_CONTEXT) &&
		throw(ArgumentError(_SYNCPLOT_MODEL_REFERENCE_ERROR))
	throw(ArgumentError(_SYNCPLOT_NESTED_DEEPCOPY_ERROR))
end

function _mutate_syncplot_clone!(
	mutator::Function,
	sp::SyncPlot,
	args...;
	kwargs...,
)
	out = _clone_syncplot(sp)
	try
		mutator(out, args...; kwargs...)
		return out
	catch
		try
			close(out)
		catch cleanup_error
			@warn "Failed to close a SyncPlot clone after mutation failed." exception = (
				cleanup_error,
				catch_backtrace(),
			)
		end
		rethrow()
	end
end

for f in (
	:restyle,
	:relayout,
	:update,
	:addtraces,
	:deletetraces,
	:movetraces,
	:extendtraces,
	:prependtraces,
	:redraw,
	:purge,
	:react,
)
	f_bang = Symbol(f, "!")
	@eval function PlotlyBase.$f(sp::SyncPlot, args...; kwargs...)
		return _mutate_syncplot_clone!(
			PlotlyBase.$f_bang,
			sp,
			args...;
			kwargs...,
		)
	end
end

const _SYNCPLOT_DEFINED_LAYOUT_UPDATERS = Set((
	:update_xaxes!,
	:update_yaxes!,
	:update_polars!,
	:update_mapboxes!,
))

for (f, _) in vcat(PlotlyBase._layout_obj_updaters, PlotlyBase._layout_vector_updaters)
	f in _SYNCPLOT_DEFINED_LAYOUT_UPDATERS && continue
	preserve_layout_vector =
		f === :update_annotations! ? :annotations :
		f === :update_shapes! ? :shapes :
		f === :update_images! ? :images :
		nothing
	@eval function PlotlyBase.$f(
		sp::SyncPlot,
		with::PlotlyBase.PlotlyAttribute = attr();
		kwargs...,
	)
		# `row`/`col`/`secondary_y`/`inset`/`show` would become layout
		# attributes (Y31).
		_verb_reject_cell_keywords($(String(f)), kwargs)
		return _mutate_and_refresh_syncplot!(
			sp;
			mutation_scope = _LAYOUT_ONLY_MUTATION_SCOPE,
			preserve_layout_vector = $(
				QuoteNode(preserve_layout_vector)
			),
		) do current
			_apply_layout_updater!(PlotlyBase.$f, current.layout, with; kwargs...)
		end
	end
end

# PlotlyBase's shape/image verbs on a Plot or SyncPlot. `row`/`col` keep
# PlotlyBase's grid selection ("all", an index or a vector of indices) but are
# validated first: PlotlyBase only logs a bad string, raises a bare error for
# an index past the grid and places items on non-Cartesian cells with
# nonsense axis references. `show`, `secondary_y`, `inset`, `xref`/`yref`
# (set from the cell) and bad coordinates are ArgumentErrors; PlotlyBase wrote
# them into the shape (G26). Everything is validated before the figure
# changes.
for f in (:add_hrect!, :add_hline!, :add_vrect!, :add_vline!, :add_shape!, :add_layout_image!)
	who = String(f)
	@eval function PlotlyBase.$f(sp::SyncPlot, args...; row = "all", col = "all", kwargs...)
		_verb_reject_cell_keywords($who, kwargs)
		key, direction, items = _verb_layout_items($(QuoteNode(f)), $who, args, kwargs)
		_verb_plot_cell_refs(sp.plot, row, col, $who)
		return _mutate_and_refresh_syncplot!(
			sp;
			mutation_scope = _LAYOUT_ONLY_MUTATION_SCOPE,
		) do current
			targets = _verb_plot_cell_refs(current, row, col, $who)
			_verb_append_layout_items!(current.layout, key, direction, items, targets)
		end
	end

	@eval function PlotlyBase.$f(
		p::_RefreshablePlot,
		args...;
		row = "all",
		col = "all",
		kwargs...,
	)
		_verb_reject_cell_keywords($who, kwargs)
		key, direction, items = _verb_layout_items($(QuoteNode(f)), $who, args, kwargs)
		_verb_plot_cell_refs(p, row, col, $who)
		return _transactional_full_plot_mutation!(
			p;
			mutation_scope = _LAYOUT_ONLY_MUTATION_SCOPE,
		) do current
			targets = _verb_plot_cell_refs(current, row, col, $who)
			_verb_append_layout_items!(current.layout, key, direction, items, targets)
		end
	end
end

# What the recession table and the target axes decide for every band.
const _RECESSION_BAND_GEOMETRY = (:type, :path, :x0, :x1, :y0, :y1, :xref, :yref)

# ── Layout shape and image attributes: names and values ──────────────
# The schema of the bundled plotly.js (`Plotly.PlotSchema.get().layout.
# layoutAttributes.shapes.items.shape` and `.images.items.image`, without the
# `editType`/`role` bookkeeping entries; the names are compared with it by
# test/export.jl): each attribute maps to the kind of
# value it takes, a tuple of its enumerated values, or the schema of a nested
# object. plotly.js silently ignores an unknown name and drops an invalid
# value (or draws its default), so a typo would do nothing (D5): every
# attribute a shape/image verb writes is checked here first.
const _PLOTLY_FONT_SCHEMA = Dict{Symbol, Any}(
	:color => :color,
	:family => :string,
	:lineposition => :lineposition,
	:shadow => :string,
	:size => :positive,
	:style => ("normal", "italic"),
	:textcase => ("normal", "word caps", "upper", "lower"),
	:variant => ("normal", "small-caps", "all-small-caps", "all-petite-caps", "petite-caps", "unicase"),
	:weight => :fontweight,
)
const _PLOTLY_SHAPE_SCHEMA = Dict{Symbol, Any}(
	:editable => :bool,
	:fillcolor => :color,
	:fillrule => ("evenodd", "nonzero"),
	:label => Dict{Symbol, Any}(
		:font => _PLOTLY_FONT_SCHEMA,
		:padding => :nonnegative,
		:text => :string,
		:textangle => :angle,
		:textposition => ("top left", "top center", "top right", "middle left", "middle center",
			"middle right", "bottom left", "bottom center", "bottom right", "start", "middle", "end"),
		:texttemplate => :string,
		:xanchor => ("auto", "left", "center", "right"),
		:yanchor => ("top", "middle", "bottom"),
	),
	:layer => ("below", "above", "between"),
	:legend => :legend,
	:legendgroup => :string,
	:legendgrouptitle => Dict{Symbol, Any}(:font => _PLOTLY_FONT_SCHEMA, :text => :string),
	:legendrank => :real,
	:legendwidth => :nonnegative,
	:line => Dict{Symbol, Any}(:color => :color, :dash => :dash, :width => :nonnegative),
	:name => :string,
	:opacity => :fraction,
	:path => :string,
	:showlegend => :bool,
	:templateitemname => :string,
	:type => ("circle", "rect", "path", "line"),
	:visible => :visible,
	:x0 => :coordinate, :x1 => :coordinate, :xanchor => :coordinate,
	:x0shift => :shift, :x1shift => :shift,
	:xref => :string, :xsizemode => ("scaled", "pixel"),
	:y0 => :coordinate, :y1 => :coordinate, :yanchor => :coordinate,
	:y0shift => :shift, :y1shift => :shift,
	:yref => :string, :ysizemode => ("scaled", "pixel"),
)
const _PLOTLY_IMAGE_SCHEMA = Dict{Symbol, Any}(
	:layer => ("below", "above"),
	:name => :string,
	:opacity => :fraction,
	:sizex => :positive,
	:sizey => :positive,
	:sizing => ("fill", "contain", "stretch"),
	:source => :string,
	:templateitemname => :string,
	:visible => :bool,
	:x => :coordinate,
	:xanchor => ("left", "center", "right"),
	:xref => :string,
	:y => :coordinate,
	:yanchor => ("top", "middle", "bottom"),
	:yref => :string,
)
const _PLOTLY_DASH_NAMES = ("solid", "dot", "dash", "longdash", "dashdot", "longdashdot")
# plotly.js also accepts an explicit dash-length list ("5px,10px,2px", "5%,2%").
const _PLOTLY_DASH_LENGTHS = r"^\s*\d+(\.\d+)?(px|%)?\s*(,\s*\d+(\.\d+)?(px|%)?\s*)*$"

_plotly_attr_number(v) = v isa Real && !(v isa Bool) && isfinite(v)

# A coordinate of a shape or image: a finite number, a date or a category
# (string or Symbol). `nothing`, `missing`, Bool, NaN/Inf, vectors and other
# objects would draw nothing or be written as garbage.
_plotly_attr_coordinate(v) =
	_plotly_attr_number(v) || v isa AbstractString || v isa Symbol || v isa Dates.Date || v isa Dates.DateTime

_plotly_attr_bad(who::AbstractString, path::AbstractString, wants::AbstractString, value) =
	ArgumentError("$(who): `$(path)` must be $(wants); got $(repr(value)).")

_plotly_attr_text(value) = value isa Symbol ? String(value) : value

# The value of the attribute `path` (of kind `kind`) as it is written:
# colours as `_color_option` writes them (a matplotlib grey level becomes
# "#RRGGBB"), Symbols of enumerated values as Strings, the rest unchanged.
function _plotly_attr_value(kind, value, who::AbstractString, path::AbstractString)
	if kind isa Tuple
		text = _plotly_attr_text(value)
		(text isa AbstractString && text in kind) ||
			throw(_plotly_attr_bad(who, path, "one of $(join(repr.(kind), ", "))", value))
		return String(text)
	elseif kind === :color
		(value isa AbstractString || value isa Symbol || value isa Colors.Colorant) ||
			throw(_plotly_attr_bad(who, path, "a colour (a CSS colour string, Symbol or Colorant)", value))
		return _color_option_scalar(value, who, path)
	elseif kind === :string
		value isa AbstractString || throw(_plotly_attr_bad(who, path, "a string", value))
	elseif kind === :bool
		value isa Bool || throw(_plotly_attr_bad(who, path, "true or false", value))
	elseif kind === :visible
		(value isa Bool || _plotly_attr_text(value) == "legendonly") ||
			throw(_plotly_attr_bad(who, path, "true, false or \"legendonly\"", value))
		return value isa Bool ? value : "legendonly"
	elseif kind === :coordinate
		_plotly_attr_coordinate(value) ||
			throw(_plotly_attr_bad(who, path, "a finite number, a date or a category value", value))
	elseif kind === :real
		_plotly_attr_number(value) || throw(_plotly_attr_bad(who, path, "a finite number", value))
	elseif kind === :fraction
		(_plotly_attr_number(value) && 0 <= value <= 1) ||
			throw(_plotly_attr_bad(who, path, "a number in [0, 1]", value))
	elseif kind === :shift
		(_plotly_attr_number(value) && -1 <= value <= 1) ||
			throw(_plotly_attr_bad(who, path, "a number in [-1, 1]", value))
	elseif kind === :nonnegative
		(_plotly_attr_number(value) && value >= 0) ||
			throw(_plotly_attr_bad(who, path, "a finite number >= 0", value))
	elseif kind === :positive
		(_plotly_attr_number(value) && value > 0) ||
			throw(_plotly_attr_bad(who, path, "a finite number > 0", value))
	elseif kind === :angle
		(_plotly_attr_number(value) || _plotly_attr_text(value) == "auto") ||
			throw(_plotly_attr_bad(who, path, "an angle in degrees or \"auto\"", value))
		return _plotly_attr_text(value)
	elseif kind === :dash
		text = _plotly_attr_text(value)
		(text isa AbstractString && (text in _PLOTLY_DASH_NAMES || occursin(_PLOTLY_DASH_LENGTHS, text))) ||
			throw(_plotly_attr_bad(who, path, "one of $(join(repr.(_PLOTLY_DASH_NAMES), ", ")) " *
				"or a dash-length list such as \"5px,10px\"", value))
		return String(text)
	elseif kind === :legend
		text = _plotly_attr_text(value)
		(text isa AbstractString && occursin(r"^legend([2-9]|[1-9][0-9]+)?$", text)) ||
			throw(_plotly_attr_bad(who, path, "a legend id (\"legend\", \"legend2\", ...)", value))
		return String(text)
	elseif kind === :fontweight
		text = _plotly_attr_text(value)
		(text == "normal" || text == "bold" || (_plotly_attr_number(value) && 1 <= value <= 1000)) ||
			throw(_plotly_attr_bad(who, path, "\"normal\", \"bold\" or a number in [1, 1000]", value))
		return text
	elseif kind === :lineposition
		text = _plotly_attr_text(value)
		ok = text isa AbstractString && (text == "none" ||
			(!isempty(text) && all(in(("under", "over", "through")), split(text, '+'))))
		ok || throw(_plotly_attr_bad(who, path,
			"\"none\" or a '+'-joined list of \"under\", \"over\" and \"through\"", value))
		return String(text)
	else
		throw(ArgumentError("$(who): internal error: unknown attribute kind $(repr(kind))."))
	end
	return value
end

# The names of a plotly attribute key: PlotlyBase spells a nested attribute
# with underscores (`line_color`), plotly with dots ("line.color").
_plotly_attr_parts(key) = Symbol[Symbol(part) for part in split(String(key), ('_', '.'))]

# Write the attribute `parts` (= `value`) into the nested Dict `out`,
# validated against `schema`; `prefix` is the path of `out` for messages.
function _plotly_attr_put!(
	out::Dict{Symbol, Any},
	schema::AbstractDict,
	parts::Vector{Symbol},
	value,
	who::AbstractString,
	what::AbstractString,
	prefix::AbstractString,
)
	name = parts[1]
	path = isempty(prefix) ? String(name) : string(prefix, "_", name)
	kind = get(schema, name, nothing)
	kind === nothing && throw(ArgumentError(
		"$(who): `$(path)` is not $(what) attribute; the valid names " *
		"$(isempty(prefix) ? "" : "under `$(prefix)` ")are " *
		"$(join(sort!(String.(collect(keys(schema)))), ", ")).",
	))
	if kind isa AbstractDict
		child = get(out, name, nothing)
		child isa Dict{Symbol, Any} || (child = out[name] = Dict{Symbol, Any}())
		if length(parts) > 1
			_plotly_attr_put!(child, kind, parts[2:end], value, who, what, path)
		else
			fields = value isa PlotlyBase.AbstractPlotlyAttribute ? value.fields : value
			fields isa AbstractDict || throw(_plotly_attr_bad(who, path,
				"an `attr(...)` or Dict of its sub-attributes " *
				"($(join(sort!(String.(collect(keys(kind)))), ", ")))", value))
			for (key, inner) in fields
				(key isa Symbol || key isa AbstractString) || throw(_plotly_attr_bad(who, path,
					"keyed by attribute names", key))
				_plotly_attr_put!(child, kind, _plotly_attr_parts(key), inner, who, what, path)
			end
		end
		return out
	end
	length(parts) == 1 || throw(ArgumentError(
		"$(who): `$(path)` takes a value, not sub-attributes " *
		"(got `$(prefix)$(isempty(prefix) ? "" : "_")$(join(String.(parts), "_"))`).",
	))
	out[name] = _plotly_attr_value(kind, value, who, path)
	return out
end

"""
	_checked_plotly_attributes(pairs, schema, who, what; geometry = (), geometry_reason) -> Dict{Symbol,Any}

Validate the attributes `pairs` (keyword arguments or the fields of a shape or
image: `key => value`, a nested name spelt `line_color`, "line.color" or as a
nested `attr(...)`/Dict) against the plotly.js `schema` and return them as the
nested `Dict` that is written. An unknown name, a sub-attribute of a plain
attribute, a value of the wrong kind or out of range, and a name listed in
`geometry` (set by the verb itself) are `ArgumentError`s naming `who`.
"""
function _checked_plotly_attributes(
	pairs,
	schema::AbstractDict,
	who::AbstractString,
	what::AbstractString;
	geometry = (),
	geometry_reason::AbstractString = "set by the verb",
)
	out = Dict{Symbol, Any}()
	for (key, value) in pairs
		(key isa Symbol || key isa AbstractString) || throw(ArgumentError(
			"$(who): attribute names must be Symbols or strings; got $(repr(key)).",
		))
		parts = _plotly_attr_parts(key)
		parts[1] in geometry && throw(ArgumentError("$(who): `$(key)` is $(geometry_reason)."))
		_plotly_attr_put!(out, schema, parts, value, who, what, "")
	end
	return out
end

# A style override of `add_recession_bands!` is a shape attribute (alone or
# nested: `line_width`, `label_text`) with a valid value, and leaves the band
# geometry alone; anything else is an ArgumentError before any change.
# Returns the overrides as they are written (a nested Dict).
_check_recession_band_overrides(overrides, who::AbstractString) = _checked_plotly_attributes(
	pairs(overrides), _PLOTLY_SHAPE_SCHEMA, who, "a shape";
	geometry = _RECESSION_BAND_GEOMETRY,
	geometry_reason = "set by the recession table and the target axes; the keywords style the bands",
)

# Write the nested attribute Dict `attrs` into `fields`, merging nested
# objects (the item keeps its other sub-attributes).
function _merge_plotly_attributes!(fields::AbstractDict, attrs::AbstractDict)
	for (key, value) in attrs
		if value isa AbstractDict
			current = get(fields, key, nothing)
			target = if current isa AbstractDict
				current
			elseif current isa PlotlyBase.AbstractPlotlyAttribute
				current.fields
			else
				fields[key] = Dict{Symbol, Any}()
			end
			_merge_plotly_attributes!(target, value)
		else
			fields[key] = value
		end
	end
	return fields
end

# PlotlyBase's recession bands of `p` with the caller's style overrides.
# PlotlyBase splices the overrides into `attr` as positional pairs, a
# MethodError for every override, so the bands are built with its defaults
# (`fillcolor = "#E6E6E6"`, `opacity = 0.4`, `line_width = 0`,
# `layer = "below"`) and each override is written onto every band here.
# `nothing` when no trace has date x values.
function _recession_band_shapes_styled(p::Plot, overrides, who::AbstractString)
	attrs = _check_recession_band_overrides(overrides, who)
	bands = PlotlyBase._recession_band_shapes(p)
	bands === nothing && return nothing
	items = bands isa AbstractVector ? bands : [bands]
	for item in items
		_merge_plotly_attributes!(item.fields, deepcopy(attrs))
	end
	return bands
end

function PlotlyBase.add_recession_bands!(sp::SyncPlot; kwargs...)
	_verb_reject_cell_keywords("add_recession_bands!", kwargs)
	_check_recession_band_overrides(kwargs, "add_recession_bands!")
	new_shapes = Ref{Any}(nothing)
	_mutate_and_refresh_syncplot!(
		sp;
		mutation_scope = _LAYOUT_ONLY_MUTATION_SCOPE,
	) do current
		bands = _recession_band_shapes_styled(current, kwargs, "add_recession_bands!")
		bands === nothing && return nothing
		old_shapes = current.layout[:shapes]
		new_shapes[] =
			isempty(old_shapes) ? bands : vcat(old_shapes, bands)
		PlotlyBase.relayout!(
			current.layout;
			shapes = new_shapes[],
		)
	end
	return new_shapes[]
end

function PlotlyBase.add_recession_bands!(
	p::_RefreshablePlot;
	kwargs...,
)
	_verb_reject_cell_keywords("add_recession_bands!", kwargs)
	_check_recession_band_overrides(kwargs, "add_recession_bands!")
	new_shapes = Ref{Any}(nothing)
	_transactional_full_plot_mutation!(
		p;
		mutation_scope = _LAYOUT_ONLY_MUTATION_SCOPE,
	) do current
		bands = _recession_band_shapes_styled(current, kwargs, "add_recession_bands!")
		bands === nothing && return nothing
		old_shapes = current.layout[:shapes]
		new_shapes[] =
			isempty(old_shapes) ? bands : vcat(old_shapes, bands)
		PlotlyBase.relayout!(
			current.layout;
			shapes = new_shapes[],
		)
	end
	return new_shapes[]
end

function _syncplot_app(sps::Tuple{Vararg{SyncPlot}})
	for sp in sps
		sp.app === nothing || return sp.app
	end
	return nothing
end

# Window options for a SyncPlot built from `sps`: it is shown (and autoplays)
# when any input with known options was, and waits for startup as long as the
# most patient input. Inputs without recorded options (e.g. a SyncPlot wrapped
# by hand) do not constrain it; with none known, `to_syncplot`'s defaults apply.
function _syncplot_concat_window_options(sps::Tuple{Vararg{SyncPlot}})
	specs = _SyncPlotCreationSpec[]
	for sp in sps
		spec = getfield(sp, :_resources).creation_spec
		spec === nothing || push!(specs, spec)
	end
	isempty(specs) && return NamedTuple()
	return (
		show = any(spec -> spec.show, specs),
		autoplay = any(spec -> spec.autoplay, specs),
		timeout_s = maximum(spec -> spec.timeout_s, specs),
	)
end

function Base.hcat(sps::SyncPlot...)
	plots = Plot[sp.plot for sp in sps]
	return to_syncplot(
		hcat(plots...);
		app = _syncplot_app(sps),
		_syncplot_concat_window_options(sps)...,
	)
end

function Base.vcat(sps::SyncPlot...)
	plots = Plot[sp.plot for sp in sps]
	return to_syncplot(
		vcat(plots...);
		app = _syncplot_app(sps),
		_syncplot_concat_window_options(sps)...,
	)
end

function Base.hvcat(rows::Tuple{Vararg{Int}}, sps::SyncPlot...)
	plots = Plot[sp.plot for sp in sps]
	return to_syncplot(
		hvcat(rows, plots...);
		app = _syncplot_app(sps),
		_syncplot_concat_window_options(sps)...,
	)
end

#region Re-exported PlotlyBase API docstrings
# Attach docstrings to names re-exported from PlotlyBase (and MeshGrid) for
# PlotlyJS compatibility, so `?name` and the generated API reference cover the
# full exported surface.

for (fn, desc) in (
	(:bar, "bar chart"),
	(:barpolar, "polar bar (wind-rose)"),
	(:box, "box-and-whisker"),
	(:candlestick, "candlestick financial"),
	(:carpet, "carpet coordinate-system"),
	(:choropleth, "geographic choropleth"),
	(:cone, "3D cone vector-field"),
	(:contour, "2D contour"),
	(:contourcarpet, "contour over a `carpet` coordinate system"),
	(:funnel, "funnel"),
	(:funnelarea, "funnel-area"),
	(:heatmap, "heatmap"),
	(:heatmapgl, "WebGL heatmap"),
	(:histogram, "histogram"),
	(:histogram2d, "2D histogram"),
	(:histogram2dcontour, "2D histogram contour"),
	(:icicle, "icicle (hierarchical partition)"),
	(:image, "image"),
	(:indicator, "indicator/gauge card"),
	(:isosurface, "3D isosurface"),
	(:mesh3d, "3D mesh"),
	(:ohlc, "OHLC financial"),
	(:parcats, "parallel-categories"),
	(:parcoords, "parallel-coordinates"),
	(:pie, "pie"),
	(:pointcloud, "WebGL point-cloud"),
	(:sankey, "Sankey diagram"),
	(:scatter, "scatter/line"),
	(:scatter3d, "3D scatter/line"),
	(:scattercarpet, "scatter over a `carpet` coordinate system"),
	(:scattergeo, "geographic scatter"),
	(:scattergl, "WebGL scatter"),
	(:scatterpolar, "polar scatter"),
	(:scatterpolargl, "WebGL polar scatter"),
	(:scatterternary, "ternary scatter"),
	(:splom, "scatter-plot matrix"),
	(:streamtube, "3D streamtube"),
	(:sunburst, "sunburst (hierarchical partition)"),
	(:surface, "3D surface"),
	(:table, "table"),
	(:treemap, "treemap (hierarchical partition)"),
	(:violin, "violin"),
	(:volume, "3D volume"),
	(:waterfall, "waterfall"),
)
	doc = """
		$(fn)(; kwargs...)
		$(fn)(fields::AbstractDict; kwargs...)

	Construct a $(desc) trace — equivalent to `GenericTrace("$(fn)"; kwargs...)`.
	Keyword arguments or `fields` become trace attributes; see the
	[plotly.js `$(fn)` reference](https://plotly.com/julia/reference/$(fn)/).
	"""
	@eval @doc $doc $fn
end

# ── Attribute containers and core types ─────────────────────────────

"""
	attr(; kwargs...)
	attr(fields::AbstractDict; kwargs...)
	attr(nt::NamedTuple)

Build a nested `PlotlyAttribute` object — e.g.
`Layout(xaxis = attr(title = "x", range = [0, 1]))`. Fields are accessible
dynamically (`a.title`).
"""
attr

"""
	GenericTrace(kind::AbstractString; kwargs...)
	GenericTrace(kind::AbstractString, fields::AbstractDict; kwargs...)

Generic trace of arbitrary plotly.js `kind`. The trace constructors
(`scatter`, `bar`, `heatmap`, …) build these; fields are accessible
dynamically (`tr.x` reads/writes the `x` attribute).
"""
GenericTrace

"""
	Layout(; kwargs...)
	Layout(fields::AbstractDict; kwargs...)

Figure layout object (axes, title, margins, legend, shapes, …). Nested
attributes are built with [`attr`](@ref), e.g.
`Layout(title = "Hi", xaxis = attr(range = [0, 1]))`.
"""
Layout

"""
	AbstractTrace

Abstract supertype of all trace objects; concrete traces are
[`GenericTrace`](@ref) instances.
"""
AbstractTrace

"""
	AbstractLayout

Abstract supertype of layout-level objects such as [`Layout`](@ref) and
[`Shape`](@ref).
"""
AbstractLayout

"""
	PlotlyFrame

Animation frame: a `Dict`-backed container of frame attributes (`data`,
`layout`, `name`, …) passed to `plot(...; frames = [...])`. Build frames with
[`frame`](@ref).
"""
PlotlyFrame

"""
	Shape(kind::AbstractString; kwargs...)
	Shape(kind::AbstractString, fields::AbstractDict; kwargs...)

Layout shape of `kind` — `"line"`, `"rect"`, `"circle"`, or `"path"`. Add one
with [`add_shape!`](@ref) or the [`add_hline!`](@ref), [`add_vline!`](@ref),
[`add_hrect!`](@ref), and [`add_vrect!`](@ref) helpers.
"""
Shape

"""
	Template(; data = Dict(), layout = attr())
	Template(data, layout::Layout)

Plotly template holding default `data` attributes per trace type and a default
`layout`. Built-ins are accessible through [`templates`](@ref), e.g.
`templates[:plotly_dark]`; apply one with `set_template!`.
"""
Template

"""
	Cycler(values::AbstractVector)
	Cycler(x)

Container that cycles through `values` on indexing (`c[i]` wraps around) —
used internally for per-trace attribute cycling.
"""
Cycler

# ── Figure update verbs (PlotlyJS API) ──────────────────────────────

"""
	fork(p::Plot)

Return a copy of `p` (deep-copied `data`, copied `layout`). The non-mutating
update verbs (`restyle`, `relayout`, `update`, `addtraces`, `deletetraces`,
`movetraces`, `extendtraces`, `prependtraces`, `redraw`, `react`) are `fork`
plus their `!` counterpart applied to the copy.
"""
fork

"""
	frame(fields = Dict{Symbol,Any}(); kwargs...)

Build a [`PlotlyFrame`](@ref) animation frame from `fields` and keyword
attributes.
"""
frame

"""
	restyle(p::Plot, args...; kwargs...)

Non-mutating [`restyle!`](@ref): apply the trace update to a [`fork`](@ref)ed
copy of `p` and return it.
"""
restyle

"""
	relayout(p::Plot, args...; kwargs...)

Non-mutating [`relayout!`](@ref): apply the layout update to a [`fork`](@ref)ed
copy of `p` and return it.
"""
relayout

"""
	update(p::Plot, update = Dict(); layout::Layout = p.layout, kwargs...)
	update(p::Plot, ind, update = Dict(); layout::Layout = p.layout, kwargs...)

Non-mutating [`update!`](@ref): apply `restyle!` and `relayout!` to a
[`fork`](@ref)ed copy of `p` and return it.
"""
update

"""
	addtraces(p::Plot, traces::AbstractTrace...)

Non-mutating [`addtraces!`](@ref): append `traces` to a [`fork`](@ref)ed copy
of `p` and return it.
"""
addtraces

"""
	deletetraces(p::Plot, inds::Int...)

Non-mutating [`deletetraces!`](@ref): delete the traces at `inds` from a
[`fork`](@ref)ed copy of `p` and return it.
"""
deletetraces

"""
	movetraces(p::Plot, to_end::Int...)
	movetraces(p::Plot, src::AbstractVector{Int}, dest::AbstractVector{Int})

Non-mutating [`movetraces!`](@ref): reorder the traces of a [`fork`](@ref)ed
copy of `p` and return it.
"""
movetraces

"""
	extendtraces(p::Plot, update::AbstractDict, indices::AbstractVector{Int} = [1], maxpoints = -1)

Non-mutating [`extendtraces!`](@ref): extend existing trace attributes on a
[`fork`](@ref)ed copy of `p` and return it.
"""
extendtraces

"""
	prependtraces(p::Plot, update::AbstractDict, indices::AbstractVector{Int} = [1], maxpoints = -1)

Non-mutating [`prependtraces!`](@ref): prepend data to existing trace
attributes on a [`fork`](@ref)ed copy of `p` and return it.
"""
prependtraces

"""
	redraw(p::Plot)

Non-mutating [`redraw!`](@ref): returns a [`fork`](@ref)ed copy of `p`.
"""
redraw

"""
	react(p::Plot, data::AbstractVector{<:AbstractTrace}, layout::Layout)

Non-mutating [`react!`](@ref): replace `data` and `layout` on a [`fork`](@ref)ed
copy of `p` and return it.
"""
react

"""
	purge!(p)

Empty `p`: remove all traces and reset the layout to a blank `Layout`. On a
[`SyncPlot`](@ref) the open window is cleared as well.
"""
purge!

"""
	react!(p, data::AbstractVector{<:AbstractTrace}, layout::Layout)
	react!(p::SyncPlot, p2::Plot)

Replace the `data` and `layout` of `p` in place (plotly.js `Plotly.react`
semantics). On a [`SyncPlot`](@ref) the open window is redrawn from the Julia
figure. On a [`SubplotFigure`](@ref) the cell keywords `row`, `col`,
`secondary_y`, `inset` and `show` are rejected with an `ArgumentError`.
"""
react!

"""
	redraw!(p)

Re-render `p`'s window from the Julia-side model, in place, and return `p`.

- On a [`SyncPlot`](@ref), or a `Plot` currently shown in one, the window is
  rebuilt from the model's data, layout, config and frames (`Plotly.purge`
  then `Plotly.newPlot`; frames are re-added without starting playback). Edits
  made directly to the model, which bypass the mutating verbs — e.g.
  `sp.plot.data[1][:y] = [9, 9, 9]` or `sp.plot.layout[:title] = "new"` —
  therefore appear in the window. Interactive zoom/pan in the window is reset
  to the model's axis ranges. The model itself is not changed.
- On a `Plot` that is not shown in a window it is a no-op.
- On a [`SubplotFigure`](@ref) it acts on the figure it wraps (window or
  plain `Plot`, as above) and returns the `SubplotFigure`.

A closed window throws an `InvalidStateException`. When plotly.js fails, the
error is thrown and the usual renderer recovery applies: the window is rebuilt
from the model at once or, if that fails too, marked desynchronized and rebuilt
by the next update.

# Example
```julia
sp = to_syncplot(Plot(scatter(y = [1, 2, 3])))
sp.plot.data[1][:y] = [3, 2, 1]   # direct model edit, not yet visible
redraw!(sp)                       # the window now shows [3, 2, 1]
```
"""
redraw!

"""
	savejson(p::Plot, filename::AbstractString)

Write `p`'s JSON figure specification to `filename`.
"""
savejson

"""
	to_image(sp::SyncPlot; kwargs...)

Render `sp` in its Electron window via `Plotly.toImage` and return the image
as a `String` (a data URL unless `imageDataOnly = true`). Keyword arguments
are passed to `Plotly.toImage` unchanged (`format`, `width`, `height`,
`scale`, `imageDataOnly`, `setBackground`).

Before capturing, the page is brought up to date without changing the Julia
model: a page built before a [`set_default_mathtext!`](@ref) `font` or
`inherit_text_font` change is reloaded with the new MathJax configuration, and
a renderer left desynchronized by a failed update is rebuilt from `sp.plot`.
If that reload or rebuild fails, its error is thrown and nothing is captured.
Throws an `InvalidStateException` when the window is closed, and an
`ErrorException` when plotly.js returns something other than a string.

For files, prefer [`savefig`](@ref), which does not need an open window.
"""
to_image

"""
	download_image(sp::SyncPlot; kwargs...)

Trigger a browser-style download of `sp`'s rendered image via
`Plotly.downloadImage` in its Electron window. Keyword arguments are passed to
`Plotly.downloadImage` unchanged (`format`, `width`, `height`, `scale`,
`filename`). The page is brought up to date first, exactly as in
[`to_image`](@ref). Returns `nothing`; throws an `InvalidStateException` when
the window is closed.
"""
download_image

# ── Trace and subplot helpers ───────────────────────────────────────

"""
	add_trace!(p::Union{Plot,SyncPlot}, trace::GenericTrace; row = 1, col = 1, secondary_y = false)
	add_trace!(sf::SubplotFigure, trace::GenericTrace; row = nothing, col = nothing, secondary_y = false)

Add `trace` to `p`, routed to the subplot cell at `row`/`col`; with
`secondary_y = true` it goes to that cell's secondary y-axis (the subplot grid
must have been created with a secondary-y spec). Returns `p`.

On a `Plot` or [`SyncPlot`](@ref), `row`/`col` default to the first cell. On a
[`SubplotFigure`](@ref) they default to the active cell (see
[`subplot!`](@ref)), must be given together, and the trace type must match the
cell kind (e.g. a `scatter3d` needs a 3-D scene cell); the cell then becomes the
active cell. A `SubplotFigure` call returns `sf`.
"""
add_trace!

const _VERB_PLOT_CELLS_DOC = """
On a `Plot` or [`SyncPlot`](@ref), `row`/`col` select cells of its subplot
grid: `"all"` (the default), an index or a vector of indices; the item is
added once per selected Cartesian (x/y) cell, on that cell's axes (blank and
non-Cartesian cells are skipped). An index outside the grid, a single
non-Cartesian cell, `show`, `secondary_y`, `inset`, `xref`/`yref` (set from
the cell), invalid coordinates (`nothing`, `missing`, `NaN`/`Inf`, values that
are not numbers, dates or categories) and invalid shape/image attributes
(checked against plotly.js's schema: an unknown or misspelt name such as
`line_colour`, or a value of the wrong kind such as `opacity = 2`) are
`ArgumentError`s, and the figure is left unchanged. On a [`SubplotFigure`](@ref) the call targets the active cell (or
`row`/`col`, `secondary_y`, `inset`); see that method's documentation.
"""

"""
	add_shape!(p, shape; row = "all", col = "all")

Add a layout [`Shape`](@ref) (or `attr(...)`, or a vector of them) to `p` in
data coordinates of the selected cells' axes; an `xref`/`yref` of `"paper"`
or `"… domain"` on the shape becomes a fraction of each cell. Returns `p`.

$(_VERB_PLOT_CELLS_DOC)
"""
add_shape!

"""
	add_hline!(p, y; row = "all", col = "all", kwargs...)

Add a horizontal line [`Shape`](@ref) at data value `y` (a vector adds one
line per entry) across the full width of each selected cell; `kwargs` are
shape attributes (`line_color`, `line_dash`, ...). Returns `p`.

$(_VERB_PLOT_CELLS_DOC)
"""
add_hline!

"""
	add_vline!(p, x; row = "all", col = "all", kwargs...)

Add a vertical line [`Shape`](@ref) at data value `x` (a vector adds one line
per entry) across the full height of each selected cell; `kwargs` are shape
attributes. Returns `p`.

$(_VERB_PLOT_CELLS_DOC)
"""
add_vline!

"""
	add_hrect!(p, y0, y1; row = "all", col = "all", kwargs...)

Add a horizontal band [`Shape`](@ref) between data values `y0` and `y1`
across the full width of each selected cell; `kwargs` are shape attributes
(`fillcolor`, `opacity`, `line_width`, ...). Returns `p`.

$(_VERB_PLOT_CELLS_DOC)
"""
add_hrect!

"""
	add_vrect!(p, x0, x1; row = "all", col = "all", kwargs...)

Add a vertical band [`Shape`](@ref) between data values `x0` and `x1` across
the full height of each selected cell; `kwargs` are shape attributes.
Returns `p`.

$(_VERB_PLOT_CELLS_DOC)
"""
add_vrect!

"""
	add_layout_image!(p, image; row = "all", col = "all")

Add a layout image (e.g. `attr(source = "...", x = 0, y = 1, sizex = 0.3,
sizey = 0.3, xanchor = "left", yanchor = "top")`) to `p`, with `x`, `y`,
`sizex`, `sizey` as fractions of each selected cell's plot area. Returns `p`.

$(_VERB_PLOT_CELLS_DOC)
"""
add_layout_image!

"""
	add_recession_bands!(p; kwargs...)
	add_recession_bands!(sf::SubplotFigure; row = nothing, col = nothing, secondary_y = false, inset = nothing, kwargs...)

Shade US recession bands (vertical spans) on a time-series `Plot` or
[`SyncPlot`](@ref); `kwargs` style the bands: plotly shape attributes such as
`fillcolor`, `opacity`, `layer` or `line_color` (defaults `fillcolor = "#E6E6E6"`,
`opacity = 0.4`, `line_width = 0`, `layer = "below"`). A name that is no shape
attribute (nested names included: `line_bogus`), a value of the wrong kind
(`fillcolor = "nocolor"`, `opacity = 2`), or one of the band geometry (`x0`,
`x1`, `y0`, `y1`, `xref`, `yref`, `type`, `path`), is an `ArgumentError`.
`show`, `row`, `col`, `secondary_y` and `inset` are `ArgumentError`s on a
`Plot`/`SyncPlot` (it has no cells to select).

Returns the layout's complete shape vector after the update (existing shapes
followed by the new bands), or `nothing`, leaving the figure unchanged, when no
trace has date `x` values. The [`SubplotFigure`](@ref) method marks the
selected cells and returns `sf`; see its own documentation.
"""
add_recession_bands!

# ── Layout object updaters ──────────────────────────────────────────

# The layout objects of one family are `name`, `name2`, `name3`, … (plotly's
# subplot ids); the generated text spells them as separate code spans so the
# number is part of the name (`scene2`), not glued after a closing backtick.
for (fn, name, desc) in (
	(:update_xaxes!, "xaxis", "x-axis"),
	(:update_yaxes!, "yaxis", "y-axis"),
	(:update_polars!, "polar", "polar"),
	(:update_scenes!, "scene", "3D scene"),
	(:update_ternaries!, "ternary", "ternary"),
	(:update_geos!, "geo", "geographic"),
)
	subplot_note = if fn === :update_geos!
		"On a [`SubplotFigure`](@ref) `sf` the update applies to the `$(name)` " *
		"object of ONE cell: the cell given by `row`/`col` (pass both) or, " *
		"without them, the active cell, which then becomes the active cell; " *
		"call it on `sf.fig` to update every `$(name)` object of the grid. " *
		"Returns `sf`."
	else
		secondary = fn === :update_yaxes! ?
			" (`secondary_y = true`: its secondary y axis)" : ""
		"On a [`SubplotFigure`](@ref) `sf`, without `row`/`col` every " *
		"`$(name)` object of the figure is updated (the active cell is " *
		"unchanged); with `row` and `col` (pass both) only that cell's " *
		"`$(name)` object$(secondary) is updated and the cell becomes the " *
		"active cell. Returns `sf`."
	end
	doc = """
		$(fn)(p, with::PlotlyAttribute = attr(); kwargs...)
		$(fn)(sf::SubplotFigure, with::PlotlyAttribute = attr(); row = nothing, col = nothing, kwargs...)

	Merge the attribute update `with` and `kwargs` (Plotly attributes of the
	object, nested ones with underscores: `title_text = "t"`) into every
	$(desc) layout object (`$(name)`, `$(name)2`, `$(name)3`, …) of `p`, which
	may be a `Plot`, a `Layout` or a [`SyncPlot`](@ref) (a `SyncPlot` is redrawn
	in one renderer transaction). Returns `p`. `row`/`col` select a cell only
	on a `SubplotFigure`.

	$(subplot_note) A cell of another kind is an `ArgumentError`, and the
	figure is left unchanged. See the `SubplotFigure` method's own
	documentation for the details.
	"""
	@eval @doc $doc $fn
end

for (fn, name) in (
	(:update_annotations!, "annotations"),
	(:update_images!, "images"),
	(:update_shapes!, "shapes"),
)
	doc = """
		$(fn)(p::Union{Plot,SyncPlot}, with::PlotlyAttribute = attr(); kwargs...)
		$(fn)(layout::Layout, with::PlotlyAttribute; kwargs...)
		$(fn)(sf::SubplotFigure, with::PlotlyAttribute = attr(); row = nothing, col = nothing, kwargs...)

	Merge the attribute update `with` and `kwargs` into every entry of the
	`$(name)` layout array of `p` (a [`SyncPlot`](@ref) is redrawn in one
	renderer transaction) and return `p`. On a bare `Layout` the `with`
	argument is required and the call returns `nothing`. `row`/`col` select a
	cell only on a `SubplotFigure`.

	On a [`SubplotFigure`](@ref) `sf`, without `row`/`col` every entry is
	updated; with `row` and `col` (pass both) only the entries placed on that
	Cartesian cell's axes (`xref` and `yref` both name one of them) are updated
	and the cell becomes the active cell; a non-Cartesian cell is an
	`ArgumentError`. Returns `sf`. See the `SubplotFigure` method's own
	documentation for the details.
	"""
	@eval @doc $doc $fn
end

# ── Colors, templates, grids ────────────────────────────────────────

"""
	colors

Registry of built-in color scales. Access a scale by name — `colors.inferno`
or `colors[:inferno]` — or list families via `colors.sequential`,
`colors.diverging`, `colors.cyclical`, `colors.discrete`, and `colors.all`.
"""
colors

"""
	templates

Registry of built-in `Template`s. `templates.available` lists template names,
`templates[:plotly_dark]` returns the `Template`, and `templates.default`
gets/sets the default template name.
"""
templates

"""
	meshgrid(x, y)
	meshgrid(x, y, z)

Build 2D or 3D coordinate grids from coordinate vectors `x`, `y` (and `z`),
re-exported from MeshGrid.jl.
"""
meshgrid

"""
	json(args...; pretty = false, kwargs...)

Serialize to JSON — re-exported from `JSON.jl` via PlotlyBase; e.g.
`json(p, 2)` or `json(p; pretty = true)` pretty-prints a figure's JSON
specification (`pretty` and the other keywords are those of `JSON.json`).

# Example
```julia
fig = plot_scatter(1:3, [1.0, NaN, 3.0])
s = json(fig)                              # NaN is written as null
occursin("null", s)                        # true
```
"""
json

"""
	L"..."

LaTeX string literal macro (re-exported from LaTeXStrings.jl) —
`L"\\sin(x)"` produces a string rendered as math in labels, titles, and
annotations.
"""
var"@L_str"

#endregion
