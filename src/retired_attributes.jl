# Retired plotly.js names.
#
# plotly.js 3 and 4 removed trace types and attributes that PlotlyBase still
# exports or that callers still write: the Mapbox traces, `heatmapgl` and
# `pointcloud`; a title given as a string (`Layout(title = "T", xaxis =
# attr(title = "x"))`); the flat title attributes (`titlefont`, `titleside`,
# ...); and some spellings of country names. plotly.js 4 ignores all of them
# without a message, so every finalize first rewrites them to what replaced
# them (`_fin_upgrade_retired!`, src/sci/finalize.jl).

# The replacements take the same attributes.
const _RETIRED_TRACE_TYPES = Dict{String, String}(
	"scattermapbox" => "scattermap",
	"choroplethmapbox" => "choroplethmap",
	"densitymapbox" => "densitymap",
	"heatmapgl" => "heatmap",
	"pointcloud" => "scattergl",
)

_current_trace_type(type::AbstractString) = get(_RETIRED_TRACE_TYPES, type, String(type))

# The subplot ids `mapbox`, `mapbox2`, ... became `map`, `map2`, ...
_current_subplot_id(id::AbstractString) =
	startswith(id, "mapbox") ? string("map", SubString(id, ncodeunits("mapbox") + 1)) : String(id)

# Country names that plotly.js 2 matched and plotly.js 4 does not, and "Republic
# of the Congo", which it draws on the Democratic Republic, with names it knows.
# They are spellings of the World Bank, the United Nations, Natural Earth and
# the Johns Hopkins University; the keys are as `_country_key` writes them.
const _RETIRED_COUNTRY_NAMES = Dict{String, String}(
	"bosnia and herz" => "Bosnia and Herzegovina",
	"central african rep" => "Central African Republic",
	"china hong kong sar" => "Hong Kong",
	"china hong kong special administrative region" => "Hong Kong",
	"china macao sar" => "Macao",
	"china macao special administrative region" => "Macao",
	"china taiwan province of china" => "Taiwan",
	"congo dem rep" => "Democratic Republic of the Congo",
	"congo rep" => "Congo",
	"congo republic of the" => "Congo",
	"czech rep" => "Czechia",
	"dominican rep" => "Dominican Republic",
	"egypt arab rep" => "Egypt",
	"eq guinea" => "Equatorial Guinea",
	"falkland is" => "Falkland Islands",
	"holy see vatican city state" => "Holy See",
	"hong kong china" => "Hong Kong",
	"hong kong sar china" => "Hong Kong",
	"iran islamic rep" => "Iran",
	"korea dem peoples rep" => "North Korea",
	"korea dem rep" => "North Korea",
	"korea rep" => "South Korea",
	"lao pdr" => "Laos",
	"libyan arab jamahiriya" => "Libya",
	"macao sar china" => "Macao",
	"micronesia fed sts" => "Micronesia",
	"puerto rico us" => "Puerto Rico",
	"republic of the congo" => "Congo",
	"s sudan" => "South Sudan",
	"solomon is" => "Solomon Islands",
	"somalia fed rep" => "Somalia",
	"taiwan china" => "Taiwan",
	"taiwan*" => "Taiwan",
	"venezuela rb" => "Venezuela",
	"w sahara" => "Western Sahara",
	"yemen rep" => "Yemen",
)
_country_key(name::AbstractString) = join(split(replace(lowercase(name), r"['\u2019]" => "", r"[.,()]" => " ")), ' ')
_current_country_name(name) = name isa AbstractString ? get(_RETIRED_COUNTRY_NAMES, _country_key(name), name) : name

const _RETIRED_TITLE_ATTRIBUTES = (
	:titlefont => :font,
	:titleside => :side,
	:titleposition => :position,
	:titleoffset => :offset,
)

# Layout objects with a title: where it is, relative to the layout entry.
const _TITLED_LAYOUT_ENTRIES = (
	r"^[xy]axis\d*$" => ("",),
	r"^scene\d*$" => ("xaxis", "yaxis", "zaxis"),
	r"^polar\d*$" => ("radialaxis",),
	r"^ternary\d*$" => ("aaxis", "baxis", "caxis"),
	r"^coloraxis\d*$" => ("colorbar",),
)
# The same for a trace.
const _TITLED_TRACE_ENTRIES = (
	(), (:colorbar,), (:marker, :colorbar), (:line, :colorbar), (:aaxis,), (:baxis,),
)

_is_title_text(value) = value isa Union{AbstractString, Symbol} || (value isa Real && !(value isa Bool))

# Add to `updates` (attribute paths joined with underscores) what brings the
# title of `container`, the object at `path`, to its nested form.
function _retired_title_updates!(updates::Dict{Symbol, Any}, container, path::AbstractString)
	prefix = isempty(path) ? "" : string(path, "_")
	title = _cmn_mapping_get(container, :title)
	if _is_title_text(title)
		updates[Symbol(prefix, "title")] = Dict{Symbol, Any}(:text => string(title))
	end
	for (old, new) in _RETIRED_TITLE_ATTRIBUTES
		value = _cmn_mapping_get(container, old)
		value === nothing && continue
		updates[Symbol(prefix, old)] = nothing
		_cmn_mapping_get(title, new) === nothing && (updates[Symbol(prefix, "title_", new)] = value)
	end
	return updates
end

function _retired_layout_updates(fields::AbstractDict)
	updates = _retired_layout_titles!(Dict{Symbol, Any}(), fields)
	for (key, value) in fields
		value === nothing && continue
		name = String(key)
		startswith(name, "mapbox") && _retired_mapbox_updates!(updates, fields, name, value)
	end
	for (key, current) in (:updatemenus => value -> _current_controls(value, :buttons),
			:sliders => value -> _current_controls(value, :steps), :template => _current_template)
		value = get(fields, key, nothing)
		new = current(value)
		new === value || (updates[key] = new)
	end
	return updates
end

function _retired_layout_titles!(updates::Dict{Symbol, Any}, fields)
	_retired_title_updates!(updates, fields, "")
	for (key, value) in fields
		value === nothing && continue
		name = String(key)
		for (pattern, places) in _TITLED_LAYOUT_ENTRIES
			occursin(pattern, name) || continue
			for place in places
				container = isempty(place) ? value : _cmn_mapping_get(value, Symbol(place))
				_retired_title_updates!(updates, container, isempty(place) ? name : string(name, "_", place))
			end
			break
		end
	end
	return updates
end

# Move `layout.mapbox*` to `layout.map*`. An entry beside an existing map was
# written later (`relayout!(fig; mapbox_zoom = 3)`), so its values win.
function _retired_mapbox_updates!(updates::Dict{Symbol, Any}, fields::AbstractDict, name::String, value)
	_is_layout_mapping(value) || return updates
	target = _current_subplot_id(name)
	updates[Symbol(name)] = nothing
	haskey(fields, Symbol(target)) || (updates[Symbol(target)] = Dict{Symbol, Any}())
	for (key, item) in _symbol_dict(value)
		key === :accesstoken && continue  # MapLibre styles need no token
		if key in (:center, :bounds) && _is_layout_mapping(item)
			for (inner, number) in _symbol_dict(item)
				updates[Symbol(target, "_", key, "_", inner)] = number
			end
		else
			updates[Symbol(target, "_", key)] = item
		end
	end
	return updates
end

# The same at once, before a call writes newer values to `layout.map*`: left to the
# next finalize, the older `mapbox` values would win over them. Nested mappings are
# copied, so a layout that shares them with another one leaves that one alone.
function _move_retired_maps!(layout::Layout)
	fields = layout.fields
	for name in Symbol[key for (key, value) in fields if startswith(String(key), "mapbox") && _is_layout_mapping(value)]
		target = Symbol(_current_subplot_id(String(name)))
		current = _symbol_dict(get(fields, target, nothing))
		for (key, item) in _symbol_dict(fields[name])
			key === :accesstoken && continue
			nested = key in (:center, :bounds) && _is_layout_mapping(item)
			current[key] = nested ? merge!(_symbol_dict(get(current, key, nothing)), _symbol_dict(item)) : item
		end
		fields[target] = current
		delete!(fields, name)
	end
	return layout
end

function _retired_trace_updates(fields::AbstractDict)
	updates = Dict{Symbol, Any}()
	type = get(fields, :type, nothing)
	if type isa Union{AbstractString, Symbol} && haskey(_RETIRED_TRACE_TYPES, String(type))
		updates[:type] = _current_trace_type(String(type))
		subplot = get(fields, :subplot, nothing)
		subplot isa Union{AbstractString, Symbol} && (updates[:subplot] = _current_subplot_id(String(subplot)))
		# A point cloud has markers only.
		String(type) == "pointcloud" && !haskey(fields, :mode) && (updates[:mode] = "markers")
	end
	if type isa Union{AbstractString, Symbol} && String(type) in ("choropleth", "scattergeo") &&
			string(get(fields, :locationmode, "")) == "country names"
		locations = get(fields, :locations, nothing)
		if locations isa AbstractVector
			current = map(_current_country_name, locations)
			# `restyle!` takes an array of one value per trace.
			isequal(current, locations) || (updates[:locations] = [current])
		end
	end
	return _retired_trace_titles!(updates, fields)
end

function _retired_trace_titles!(updates::Dict{Symbol, Any}, fields)
	for path in _TITLED_TRACE_ENTRIES
		container = fields
		for key in path
			container = _cmn_mapping_get(container, key)
			container === nothing && break
		end
		container === nothing || _retired_title_updates!(updates, container, join(path, "_"))
	end
	return updates
end

# ── Old names below the figure's own layout and traces ───────────────
#
# Animation frames, the calls of buttons and slider steps, and templates hold
# attributes too. `_current_names` returns `x` with its old names replaced at every
# depth, or `x` itself when it has none; it never changes `x`.

const _MappingLike = Union{AbstractDict, PlotlyBase.PlotlyAttribute, AbstractTrace, Layout, PlotlyBase.PlotlyFrame}
_mapping_fields(x::AbstractDict) = x
_mapping_fields(x) = x.fields

# The type of attribute a `Template` holds.
_as_attribute(fields::Dict{Symbol, Any}) = PlotlyBase.PlotlyAttribute(merge!(JSON.Object{Symbol, Any}(), fields))

# `map` that returns `items` itself when `f` changes none of them.
function _map_changed(f, items)
	out = map(f, items)
	return all(((old, new),) -> old === new, zip(items, out)) ? items : out
end

_current_names(x) = x
_current_names(x::AbstractArray{<:Union{Number, AbstractString, Missing, Nothing}}) = x
_current_names(x::Union{AbstractVector, Tuple}) = _map_changed(_current_names, x)

function _current_names(x::_MappingLike)
	fields = _mapping_fields(x)
	out = Dict{Symbol, Any}()
	changed = false
	for (key, value) in fields
		name = Symbol(key)
		# The user's own data may use any name.
		current = name in (:meta, :customdata) ? value : _current_names(value)
		target = occursin(r"^mapbox\d*$", String(name)) ? Symbol(_current_subplot_id(String(name))) : name
		name === :title && _is_title_text(value) && (current = Dict{Symbol, Any}(:text => string(value)))
		changed |= target !== name || current !== value
		target !== name && haskey(fields, target) && continue
		out[target] = current
	end
	for (old, new) in _RETIRED_TITLE_ATTRIBUTES
		haskey(out, old) || continue
		title = _symbol_dict(get(out, :title, nothing))
		get!(title, new, out[old])
		out[:title] = title
		delete!(out, old)
		changed = true
	end
	for (key, value) in _retired_trace_updates(out)
		key in (:type, :subplot, :mode, :locations) || continue
		out[key] = key === :locations ? only(value) : value
		changed = true
	end
	changed || return x
	x isa PlotlyBase.PlotlyFrame || return _as_attribute(out)
	new = frame(name = "")      # without a name the constructor warns
	merge!(empty!(new.fields), out)
	return new
end

# The figure with the old names of its frames replaced: what is written for plotly.js.
# (`_fin_upgrade_retired!` does the layout and the traces; frames stay as given.)
function _with_current_frames(p::Plot)
	frames = _current_names(p.frames)
	return frames === p.frames ? p : Plot(p.data, p.layout, frames; config = p.config)
end

# The object of a `relayout`, `restyle` or `update` call: its keys are attribute
# paths ("xaxis.title"), and a value may be a vector with one entry per trace.
function _current_call_names(x::_MappingLike)
	out = Dict{Symbol, Any}()
	for (key, value) in _mapping_fields(x)
		(path, current) = _current_call_pair(String(key), value)
		out[Symbol(path)] = current
	end
	same = _mapping_fields(x)
	length(out) == length(same) && all(((key, value),) -> get(out, Symbol(key), nothing) === value, pairs(same)) && return x
	return _as_attribute(out)
end
_current_call_names(x) = x

function _current_call_pair(path::String, value)
	parts = split(path, '.')
	occursin(r"^mapbox\d*$", parts[1]) && (parts[1] = _current_subplot_id(parts[1]))
	for (old, new) in _RETIRED_TITLE_ATTRIBUTES
		replace!(part -> part == String(old) ? "title.$new" : part, parts)
	end
	each(f, value) = value isa AbstractVector ? _map_changed(f, value) : f(value)
	if last(parts) == "title" && (_is_title_text(value) ||
			(value isa AbstractVector && !isempty(value) && all(_is_title_text, value)))
		push!(parts, "text")
	elseif path == "type"
		value = each(v -> v isa AbstractString && haskey(_RETIRED_TRACE_TYPES, v) ? _RETIRED_TRACE_TYPES[v] : v, value)
	elseif path == "subplot"
		value = each(v -> v isa AbstractString && startswith(v, "mapbox") ? _current_subplot_id(v) : v, value)
	elseif parts[1] != "meta" && parts[1] != "customdata"
		value = _current_names(value)
	end
	return (join(parts, '.'), value)
end

# `args` of a button or slider step.
function _current_call_args(method::String, args)
	(args isa Union{AbstractVector, Tuple} && !isempty(args)) || return args
	# A frame can be given in place of its name.
	method == "animate" && return _map_changed(_current_names, args)
	method in ("relayout", "restyle", "update") || return args
	first(args) isa Union{AbstractString, Symbol} || return _map_changed(_current_call_names, args)
	length(args) >= 2 || return args
	path = String(first(args))
	(current, value) = _current_call_pair(path, args[2])
	(current == path && value === args[2]) && return args
	return Any[current, value, args[3:end]...]
end

# `layout.updatemenus` (`list` = `:buttons`) or `layout.sliders` (`:steps`).
function _current_controls(controls, list::Symbol)
	controls isa Union{AbstractVector, Tuple} || return controls
	return _map_changed(controls) do control
		items = _cmn_mapping_get(control, list)
		items isa Union{AbstractVector, Tuple} || return control
		current = _map_changed(items) do item
			item isa _MappingLike || return item
			method = string(something(_cmn_mapping_get(item, :method), "restyle"))
			for name in (:args, :args2)
				args = _cmn_mapping_get(item, name)
				new = _current_call_args(method, args)
				new === args || (item = _with_field(item, name, new))
			end
			return item
		end
		return current === items ? control : _with_field(control, list, current)
	end
end

function _with_field(x::_MappingLike, name::Symbol, value)
	out = _symbol_dict(x)
	out[name] = value
	return _as_attribute(out)
end

# A template with old title attributes, given their nested form. Only the places of
# titles are looked at first: a template has hundreds of entries.
function _current_template(template)
	template isa Union{PlotlyBase.Template, _MappingLike} || return template
	part(name) = template isa PlotlyBase.Template ? getfield(template, name) : _cmn_mapping_get(template, name)
	layout, data = part(:layout), part(:data)
	updates = Dict{Symbol, Any}()
	layout isa _MappingLike && _retired_layout_titles!(updates, _mapping_fields(layout))
	if data isa _MappingLike
		for traces in values(_mapping_fields(data))
			traces isa Union{AbstractVector, Tuple} || continue
			foreach(trace -> trace isa _MappingLike && _retired_trace_titles!(updates, trace), traces)
		end
	end
	isempty(updates) && return template
	template isa PlotlyBase.Template || return _current_names(template)
	return PlotlyBase.Template(
		data = Dict{Symbol, Vector{PlotlyBase._ATTR}}(key => PlotlyBase._ATTR[_current_names(trace) for trace in traces]
			for (key, traces) in data),
		layout = _current_names(layout),
	)
end
