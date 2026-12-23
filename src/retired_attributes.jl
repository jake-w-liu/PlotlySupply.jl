# Retired plotly.js names.
#
# plotly.js 3 and 4 removed trace types and attributes that PlotlyBase still
# exports or that callers still write: the Mapbox traces, `heatmapgl` and
# `pointcloud`; a title given as a string (`Layout(title = "T", xaxis =
# attr(title = "x"))`); and the flat title attributes (`titlefont`,
# `titleside`, ...). plotly.js 4 ignores all of them without a message, so
# every finalize first rewrites them to what replaced them
# (`_fin_upgrade_retired!`, src/sci/finalize.jl).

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

# Add to `updates` (attribute paths joined with underscores) what brings the
# title of `container`, the object at `path`, to its nested form.
function _retired_title_updates!(updates::Dict{Symbol, Any}, container, path::AbstractString)
	prefix = isempty(path) ? "" : string(path, "_")
	title = _cmn_mapping_get(container, :title)
	if title isa Union{AbstractString, Symbol} || (title isa Real && !(title isa Bool))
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
	updates = Dict{Symbol, Any}()
	_retired_title_updates!(updates, fields, "")
	for (key, value) in fields
		value === nothing && continue
		name = String(key)
		if startswith(name, "mapbox")
			_retired_mapbox_updates!(updates, fields, name, value)
			continue
		end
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
