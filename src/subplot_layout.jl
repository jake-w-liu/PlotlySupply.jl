# Subplot grids. PlotlyBase's `Layout(::Subplots)` lays out the cells; blank
# cells, shared axes and titles are derived here from its routing table.

# The subplot kind ("xy", "scene", "map", "domain", ...) of a trace type, or
# `nothing` for a type plotly.js does not have.
function _subplot_kind_of_trace_type(trace_type::Symbol)
	type = Symbol(_current_trace_type(String(trace_type)))
	type in PlotlyBase._TRACE_TYPES || return nothing
	kind = PlotlyBase.get_subplotkind_from_trace_type(type)
	return kind isa AbstractString ? String(kind) : nothing
end

# The subplot kind a `Spec` names: a kind, or a trace type drawn in one.
_subplot_spec_kind(kind::AbstractString) =
	something(_subplot_kind_of_trace_type(Symbol(kind)), _current_subplot_id(kind))

# `cell` (a `Spec` or an `Inset`) with a retired kind replaced by its successor.
function _current_subplot_cell(cell::Union{Spec, Inset})
	kind = _current_subplot_id(_current_trace_type(cell.kind))
	kind == cell.kind && return cell
	fields = (name => getfield(cell, name) for name in fieldnames(typeof(cell)) if name !== :kind)
	return typeof(cell)(; fields..., kind = kind)
end
_current_subplot_cell(::Missing) = missing

# Reconstruct rather than mutate a caller's Subplots.  Passing all fields
# except grid_ref preserves explicit computed-field overrides accepted by
# Parameters.jl's keyword constructor (spacing, widths, heights, and so on).
function _rebuild_subplots(
	sp::Subplots;
	specs = sp.specs,
	insets = sp.insets,
	grid_ref = nothing,
	shared_xaxes = sp.shared_xaxes,
	shared_yaxes = sp.shared_yaxes,
	subplot_titles = sp.subplot_titles,
	column_titles = sp.column_titles,
	row_titles = sp.row_titles,
	x_title = sp.x_title,
	y_title = sp.y_title,
)
	overrides = (;
		specs,
		insets,
		shared_xaxes,
		shared_yaxes,
		subplot_titles,
		column_titles,
		row_titles,
		x_title,
		y_title,
	)
	values = (;
		(
			name => (
				hasproperty(overrides, name) ?
					getproperty(overrides, name) :
					getfield(sp, name)
			)
			for name in fieldnames(Subplots)
			if name !== :grid_ref
		)...,
	)
	if grid_ref === nothing
		return Subplots(; values...)
	end
	return Subplots(; values..., grid_ref = grid_ref)
end

function _clear_missing_subplot_refs!(
	layout::Layout,
	sp::Subplots,
)
	grid_ref = layout.subplots.grid_ref
	for row in 1:sp.rows, col in 1:sp.cols
		ismissing(sp.specs[row, col]) || continue
		# PlotlyBase preassigns an XY ref for every 1×1 Subplots value, even
		# when its sole Spec is missing. An assigned empty vector preserves the
		# GridRef element type while making PlotlySupply's routing guard reject
		# the documented blank cell.
		grid_ref[row, col] = PlotlyBase.SubplotRef[]
	end
	return layout
end

_shared_subplot_axes_requested(value) =
	!ismissing(value) && value !== false

function _subplot_titles_requested(sp::Subplots)
	return !ismissing(sp.subplot_titles) ||
		!ismissing(sp.column_titles) ||
		!ismissing(sp.row_titles) ||
		!ismissing(sp.x_title) ||
		!ismissing(sp.y_title)
end

function _has_missing_subplot_specs(sp::Subplots)
	for row in 1:sp.rows, col in 1:sp.cols
		ismissing(sp.specs[row, col]) && return true
	end
	return false
end

function _subplot_attribute_fields(value)
	value isa PlotlyBase.PlotlyAttribute && return value.fields
	value isa AbstractDict && return value
	return nothing
end

function _subplot_domain_component(value, key::Symbol)
	fields = _subplot_attribute_fields(value)
	fields === nothing && return nothing
	component = get(fields, key, nothing)
	(component isa Tuple || component isa AbstractVector) ||
		return nothing
	length(component) == 2 || return nothing
	return (Float64(component[1]), Float64(component[2]))
end

function _subplot_domain(value)
	fields = _subplot_attribute_fields(value)
	fields === nothing && return nothing
	x_domain = _subplot_domain_component(value, :x)
	y_domain = _subplot_domain_component(value, :y)
	(x_domain === nothing || y_domain === nothing) && return nothing
	return (x = x_domain, y = y_domain)
end

function _subplot_grid_cell_domain(
	layout::Layout,
	row::Int,
	col::Int,
)
	grid_ref = layout.subplots.grid_ref
	isassigned(grid_ref, row, col) || return nothing
	refs = grid_ref[row, col]
	isempty(refs) && return nothing
	ref = refs[1]

	if ref.subplot_kind == "xy"
		length(ref.layout_keys) >= 2 || return nothing
		x_axis = get(layout.fields, ref.layout_keys[1], nothing)
		y_axis = get(layout.fields, ref.layout_keys[2], nothing)
		x_domain = _subplot_domain_component(x_axis, :domain)
		y_domain = _subplot_domain_component(y_axis, :domain)
		(x_domain === nothing || y_domain === nothing) && return nothing
		return (x = x_domain, y = y_domain)
	elseif ref.subplot_kind == "domain"
		return _subplot_domain(
			get(ref.trace_kwargs.fields, :domain, nothing),
		)
	end

	isempty(ref.layout_keys) && return nothing
	entry = get(layout.fields, ref.layout_keys[1], nothing)
	entry_fields = _subplot_attribute_fields(entry)
	entry_fields === nothing && return nothing
	return _subplot_domain(get(entry_fields, :domain, nothing))
end

function _subplot_axis_candidate(
	layout::Layout,
	sp::Subplots,
	row::Int,
	col::Int,
	axis::Symbol,
)
	spec = sp.specs[row, col]
	ismissing(spec) && return nothing
	span = axis === :x ? spec.colspan : spec.rowspan
	span == 1 || return nothing

	grid_ref = layout.subplots.grid_ref
	isassigned(grid_ref, row, col) || return nothing
	refs = grid_ref[row, col]
	isempty(refs) && return nothing
	ref = refs[1]
	ref.subplot_kind == "xy" || return nothing

	key_index = axis === :x ? 1 : 2
	length(ref.layout_keys) >= key_index || return nothing
	axis_key = ref.layout_keys[key_index]
	haskey(layout.fields, axis_key) || throw(ErrorException(
		"PlotlyBase did not generate expected shared-axis key $(axis_key).",
	))
	axis_id = replace(String(axis_key), "axis" => "")
	return (key = axis_key, id = axis_id)
end

function _set_subplot_axis_match!(
	layout::Layout,
	axis_key::Symbol,
	target_id::String,
	hide_tick_labels::Bool,
)
	entry = get(layout.fields, axis_key, nothing)
	fields = _subplot_attribute_fields(entry)
	fields === nothing && throw(ErrorException(
		"layout.$axis_key is not an axis attribute object",
	))
	fields[:matches] = target_id
	hide_tick_labels && (fields[:showticklabels] = false)
	return nothing
end

function _share_subplot_axis_group!(
	layout::Layout,
	sp::Subplots,
	cells,
	axis::Symbol,
	hide_tick_labels,
)
	first_axis_id = nothing
	for cell in cells
		row, col, position = cell
		candidate = _subplot_axis_candidate(
			layout,
			sp,
			row,
			col,
			axis,
		)
		candidate === nothing && continue
		if first_axis_id === nothing
			first_axis_id = candidate.id
			continue
		end
		hide = hide_tick_labels isa Function ?
			hide_tick_labels(row, col, position) :
			hide_tick_labels
		_set_subplot_axis_match!(
			layout,
			candidate.key,
			first_axis_id,
			hide,
		)
	end
	return nothing
end

function _apply_subplot_shared_axis!(
	layout::Layout,
	sp::Subplots,
	axis::Symbol,
	shared,
)
	_shared_subplot_axes_requested(shared) || return nothing
	rows_iter = collect(1:sp.rows)
	sp.start_cell == "top-left" && reverse!(rows_iter)

	if shared == "columns" || (axis === :x && shared === true)
		for col in 1:sp.cols
			cells = (
				(row, col, position)
				for (position, row) in enumerate(rows_iter)
			)
			_share_subplot_axis_group!(
				layout,
				sp,
				cells,
				axis,
				axis === :x,
			)
		end
	elseif shared == "rows" || (axis === :y && shared === true)
		for row in rows_iter
			cells = (
				(row, col, col)
				for col in 1:sp.cols
			)
			_share_subplot_axis_group!(
				layout,
				sp,
				cells,
				axis,
				axis === :y,
			)
		end
	elseif shared == "all"
		# plotly.py `_configure_shared_axes`: rows are the outer loop (bottom
		# row first, `rows_iter` above), columns the inner loop, so the shared
		# reference is the left-most xy cell of the bottom-most row.
		cells = (
			(row, col, position)
			for (position, row) in enumerate(rows_iter)
			for col in 1:sp.cols
		)
		# The left-most cell of a row keeps the y tick labels, the lowest cell of a
		# column the x tick labels. (plotly.py asks for the first column and the bottom
		# row: beside an empty or a spanning cell no panel had labels.)
		members = [(row, col) for row in rows_iter for col in 1:sp.cols
			if _subplot_axis_candidate(layout, sp, row, col, axis) !== nothing]
		order = Dict(row => position for (position, row) in enumerate(rows_iter))
		hide_tick_labels = axis === :y ?
			((row, col, _) -> any(m -> m[1] == row && m[2] < col, members)) :
			((_, col, position) -> any(m -> m[2] == col && order[m[1]] < position, members))
		_share_subplot_axis_group!(
			layout,
			sp,
			cells,
			axis,
			hide_tick_labels,
		)
	end
	return nothing
end

function _apply_subplot_shared_axes!(
	layout::Layout,
	sp::Subplots,
)
	_apply_subplot_shared_axis!(
		layout,
		sp,
		:x,
		sp.shared_xaxes,
	)
	_apply_subplot_shared_axis!(
		layout,
		sp,
		:y,
		sp.shared_yaxes,
	)
	return layout
end

# Font size (px) of the titles of a grid where the style sets none (that of
# plotly.py's and PlotlyBase's `make_subplots`).
const _SUBPLOT_TITLE_SIZE = 16

function _subplot_title_text(value)
	(value === nothing || ismissing(value) || value === false) &&
		return nothing
	value isa AbstractString || return String(value)
	isempty(value) && return nothing
	return String(value)
end

function _append_subplot_title_annotation!(
	annotations::Vector,
	title,
	domain;
	edge::Symbol = :top,
	offset::Real = 0,
	name::Union{Nothing, AbstractString} = nothing,
)
	text = _subplot_title_text(title)
	(text === nothing || domain === nothing) && return nothing
	x_domain = domain.x
	y_domain = domain.y

	if edge === :top
		x = (x_domain[1] + x_domain[2]) / 2
		y = y_domain[2]
		xanchor = "center"
		yanchor = "bottom"
		textangle = 0
		xshift = 0
		yshift = offset
	elseif edge === :bottom
		x = (x_domain[1] + x_domain[2]) / 2
		y = y_domain[1]
		xanchor = "center"
		yanchor = "top"
		textangle = 0
		xshift = 0
		yshift = -offset
	elseif edge === :right
		x = x_domain[2]
		y = (y_domain[1] + y_domain[2]) / 2
		xanchor = "left"
		yanchor = "middle"
		textangle = 90
		xshift = offset
		yshift = 0
	elseif edge === :left
		x = x_domain[1]
		y = (y_domain[1] + y_domain[2]) / 2
		xanchor = "right"
		yanchor = "middle"
		textangle = -90
		xshift = -offset
		yshift = 0
	else
		throw(ArgumentError("unsupported subplot title edge $(repr(edge))"))
	end

	annotation = attr(
		font_size = _SUBPLOT_TITLE_SIZE,
		showarrow = false,
		text = text,
		x = x,
		xanchor = xanchor,
		xref = "paper",
		y = y,
		yanchor = yanchor,
		yref = "paper",
	)
	textangle == 0 || (annotation[:textangle] = textangle)
	xshift == 0 || (annotation[:xshift] = xshift)
	yshift == 0 || (annotation[:yshift] = yshift)
	# Named (Z60) so the style and `set_fonts!` give it the title role,
	# `title!(sf, ...; row, col)` replaces a cell title and the finalizer
	# moves it with its cell (see `_apply_subplot_title_annotations!`).
	name === nothing || (annotation[:name] = String(name))
	push!(annotations, annotation)
	return nothing
end

# The anchor `(row, col)` of the cell of the grid that covers cell `(row,
# col)`: the cell itself, or one whose `rowspan`/`colspan` reaches over it;
# `nothing` for a blank cell.
function _subplot_covering_anchor(layout::Layout, sp::Subplots, row::Int, col::Int)
	for r in 1:row, c in 1:col
		spec = sp.specs[r, c]
		ismissing(spec) && continue
		(r + spec.rowspan - 1 >= row && c + spec.colspan - 1 >= col) || continue
		_subplot_grid_cell_domain(layout, r, c) === nothing && continue
		return (r, c)
	end
	return nothing
end

# Paper band of grid row `row` (`letter = :y`) or column `col` (`:x`) as
# PlotlyBase's `Layout(::Subplots)` lays the grid out (its `grid` of cell
# origins from `_widths`/`_heights` and the spacings, and the height
# `_heights[end - row + 1]` it gives a row).
function _subplot_grid_band(sp::Subplots, letter::Symbol, index::Int)
	if letter === :x
		start = sum(sp._widths[1:(index - 1)]; init = 0.0) + (index - 1) * sp.horizontal_spacing
		return (start, start + sp._widths[index])
	end
	k = sp.start_cell == "top-left" ? sp.rows - index : index - 1     # PlotlyBase's `row_seq` value
	start = sum(sp._heights[1:k]; init = 0.0) + k * sp.vertical_spacing
	return (start, start + sp._heights[end - index + 1])
end

# The domain a row title (`letter = :y`, beside the rightmost cell covering
# row `index`) or column title (`:x`, above the first cell covering column
# `index` from the top) is placed against, and the name it gets
# (layout-fuzz-16): the covering cell's domain when that cell lies in this
# row/column only; a cell spanning several rows/columns gives the outer edge
# and the row's/column's own band, so no title is dropped and each sits by
# its row/column. `(nothing, nothing)` when no cell covers it.
function _subplot_row_column_title_target(layout::Layout, sp::Subplots, letter::Symbol, index::Int)
	anchor = nothing
	if letter === :y
		for col in sp.cols:-1:1
			anchor = _subplot_covering_anchor(layout, sp, index, col)
			anchor === nothing || break
		end
	else
		for row in (sp.start_cell == "top-left" ? (1:sp.rows) : (sp.rows:-1:1))
			anchor = _subplot_covering_anchor(layout, sp, row, index)
			anchor === nothing || break
		end
	end
	anchor === nothing && return (nothing, nothing)
	r, c = anchor
	domain = _subplot_grid_cell_domain(layout, r, c)
	spec = sp.specs[r, c]
	suffix = letter === :y ? "row" : "column"
	if letter === :y && spec.rowspan > 1
		domain = (x = domain.x, y = _subplot_grid_band(sp, :y, index))
		r == index || (suffix *= ":$(index)")
	elseif letter === :x && spec.colspan > 1
		# numbered for every column: the finalizer tells the titles of the
		# columns under the cell from the title of a whole cell by it
		domain = (x = _subplot_grid_band(sp, :x, index), y = domain.y)
		suffix *= ":$(index)"
	end
	return (domain, "plotlysupply:title!:$(r):$(c):$(suffix)")
end

function _apply_subplot_title_annotations!(
	layout::Layout,
	sp::Subplots,
)
	annotations = Any[]

	if !ismissing(sp.subplot_titles)
		titles = sp.subplot_titles
		if size(titles) == (sp.rows, sp.cols)
			# Grid form: titles[row, col] labels cell (row, col); titles of
			# blank (missing-spec) cells are ignored.
			for row in 1:sp.rows, col in 1:sp.cols
				_append_subplot_title_annotation!(
					annotations,
					titles[row, col],
					_subplot_grid_cell_domain(
						layout,
						row,
						col,
					);
					offset = _TEXT_PANEL_GAP,
					name = "plotlysupply:title:$(row):$(col)",
				)
			end
		elseif size(titles, 1) == 1
			# PlotlyBase/plotly.py list form (`["a" "b" "c"]`, a 1×N row):
			# titles are assigned in row-major order to the occupied cells
			# only, skipping blank cells and the cells a row/col span covers.
			domains = Any[]
			cells = Tuple{Int, Int}[]
			for row in 1:sp.rows, col in 1:sp.cols
				ismissing(sp.specs[row, col]) && continue
				push!(domains, _subplot_grid_cell_domain(layout, row, col))
				push!(cells, (row, col))
			end
			length(titles) <= length(domains) || throw(ArgumentError(
				"subplots: `subplot_titles` has $(length(titles)) entries but " *
				"the grid has only $(length(domains)) occupied cell(s); " *
				"titles for insets are not supported.",
			))
			for (title, domain, (row, col)) in zip(titles, domains, cells)
				_append_subplot_title_annotation!(
					annotations,
					title,
					domain;
					offset = _TEXT_PANEL_GAP,
					name = "plotlysupply:title:$(row):$(col)",
				)
			end
		else
			throw(ArgumentError(
				"subplots: `subplot_titles` must be a ($(sp.rows), $(sp.cols)) " *
				"matrix (one title per cell) or a 1×N row listing the " *
				"occupied cells in row-major order; got size " *
				"$(size(titles)).",
			))
		end
	end

	if !ismissing(sp.column_titles)
		for col in 1:sp.cols
			domain, name = _subplot_row_column_title_target(layout, sp, :x, col)
			_append_subplot_title_annotation!(
				annotations,
				sp.column_titles[col],
				domain;
				# the panel titles' gap: a math title's box ends at its
				# baseline, so without it the formula sat on the frame (docs-06)
				offset = _TEXT_PANEL_GAP,
				name = name,
			)
		end
	end

	if !ismissing(sp.row_titles)
		for row in 1:sp.rows
			domain, name = _subplot_row_column_title_target(layout, sp, :y, row)
			_append_subplot_title_annotation!(
				annotations,
				sp.row_titles[row],
				domain;
				edge = :right,
				offset = _TEXT_PANEL_GAP,
				name = name,
			)
		end
	end

	# The grid titles are named so that `_finalize_figure!` places them past
	# the axis labels and grows the margin for them (Z20).
	if !ismissing(sp.x_title)
		_append_subplot_title_annotation!(
			annotations,
			sp.x_title,
			(x = (0.0, sp.max_width), y = (0.0, 1.0));
			edge = :bottom,
			offset = 30,
			name = "plotlysupply:x_title",
		)
	end
	if !ismissing(sp.y_title)
		_append_subplot_title_annotation!(
			annotations,
			sp.y_title,
			(x = (0.0, 1.0), y = (0.0, 1.0));
			edge = :left,
			offset = 40,
			name = "plotlysupply:y_title",
		)
	end

	layout.fields[:annotations] = annotations
	return layout
end

"""
	_plotlysupply_subplot_layout(sp::Subplots) -> Layout

The layout of the grid `sp`. PlotlyBase builds the cells and their domains;
shared axes and titles are added here, because PlotlyBase's own versions do not
skip blank cells.
"""
function _plotlysupply_subplot_layout(sp::Subplots)
	# Every helper below indexes `sp.specs[row, col]` over the declared grid.
	# PlotlyBase does not check the shape, so a smaller matrix would raise a
	# raw BoundsError and a larger one would silently drop the extra cells.
	size(sp.specs) == (sp.rows, sp.cols) || throw(ArgumentError(
		"subplots: `specs` must have size (rows, cols) = " *
		"($(sp.rows), $(sp.cols)); got $(size(sp.specs)).",
	))
	specs = Matrix{Union{Missing, Spec}}(_current_subplot_cell.(sp.specs))
	insets = sp.insets isa AbstractVector ? Inset[_current_subplot_cell(inset) for inset in sp.insets] : sp.insets
	grid = _rebuild_subplots(sp; specs = specs, insets = insets)
	needs_local_postprocessing =
		_has_missing_subplot_specs(grid) ||
		grid.shared_xaxes !== false ||
		grid.shared_yaxes !== false ||
		_subplot_titles_requested(grid)
	needs_local_postprocessing || return Layout(grid)

	layout = Layout(_rebuild_subplots(
		grid;
		shared_xaxes = false,
		shared_yaxes = false,
		subplot_titles = missing,
		column_titles = missing,
		row_titles = missing,
		x_title = missing,
		y_title = missing,
	))
	layout.subplots = _rebuild_subplots(grid; grid_ref = layout.subplots.grid_ref)
	_clear_missing_subplot_refs!(layout, grid)
	_apply_subplot_shared_axes!(layout, grid)
	_apply_subplot_title_annotations!(layout, grid)
	return layout
end
