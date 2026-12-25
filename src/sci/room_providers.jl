# PlotlySupply 2.0: the D12 room providers of panel titles, panel labels,
# legends and the figure title (room owner `:legend_titles`; the engine and
# its contract are in finalize.jl, `_request_room!`).
#
# What these providers place, nearest the axes first on each side of a plot
# area (`order` of the request in parentheses; colorbars use 10):
# - above: a top x axis (own or `secondary_xaxis!`, counted by the engine as
#   the area's own labels), a cell legend anchored above the axes (20), then
#   the title line: the panel title (`title!(…; row, col)`, `subplot_titles`)
#   with an outside top panel label on its line (30), then the column titles
#   (`subplots(…; column_titles)`) of a row that has panel titles (35; on the
#   title line itself when it has none);
# - below: the x axis, a cell legend below the axes (20), an outside bottom
#   panel label (30);
# - right / left: a cell legend outside the axes (20), after the colorbars;
# - above the whole grid: an `:outside_top` figure legend (20), then the
#   figure title (90, only for the margin: plotly draws it at the top of the
#   figure); right of the grid: an `:outside_right` figure legend (20);
# - below everything: the band of the captions at the bottom of the figure
#   (`annotate!(…; coords = :figure)` text reaching below the plot area, 40),
#   with an `:outside_bottom` figure legend (20) stacked on top of them.
# Annotations placed in figure fractions (`coords = :figure`) are re-placed
# for the final margins (their `xshift`/`yshift`), so they stay at their
# fraction of the figure whatever the margins become.
# A title line or cell legend above the axes that reaches past the plot
# area's x span (a label beside its title, a wide legend over a narrow cell)
# rises clear of the top y tick label there (`_lt_tick_clearance`).
# A figure with a single plot area places its legend like a cell legend of
# that area. Inside panel labels and inside legends take no room; they follow
# the corners of their plot area when its domain changes (an equal-aspect
# cell: its fitted plot box).
#
# Each decoration is placed at its slot after the solve, as a function of
# the final domains only: annotations get the paper `x`/`y` of the slot and
# keep their own `xshift`/`yshift` (the gap `title!`/`panel_labels!` give
# them and the user's `offset`), legends get the paper `x`/`y` of the slot.
# The engine takes the room from the cell (rows move apart: a lower row's
# title never meets the x axis of the row above) or from the figure margin
# at the paper edge, which it raises (`margin_pushed = false`) for every
# decoration placed here: plotly does not push the margin for annotations,
# and for a legend by up to 12 px more than it takes.
#
# Ownership: a title or label is ours when it carries our name and sits on
# its side of the plot area it names, anchored at the area's x edges or
# centre; a legend when it is anchored against the area's edge on the outer
# side, or at the corner `_legend_placement` gives it. Anything the user
# moved elsewhere is neither requested nor moved.

const _LT_OWNER = :legend_titles
const _LT_ORDER_LEGEND = 20
const _LT_ORDER_LINE = 30
const _LT_ORDER_COLUMNS = 35
# A panel label below its axes (`panel_labels!(; position = :bottomleft)`)
# sits right under them, nearer than a colorbar (10) or a legend below the
# cell: it labels the plot area, and a bar shared by a row of cells reserves
# room only under the cells of its colour axis, so a label placed beyond it
# was far from its cell, and the label of a cell without the bar was drawn
# over the bar (layout-fuzz-15).
const _LT_ORDER_BELOW_LABEL = 5
const _LT_ORDER_CAPTION = 40
const _LT_ORDER_TITLE = 90
# Paper tolerance for "at the domain edge" (positions written from domains):
# the snap within which a legend is left where it is (`_room_relayout!`,
# `_FIN_SNAP_PAPER`) plus the rounding of a written position. At 1e-6, an
# inside legend left 1.2e-5 from the corner of a cell its colorbar margin
# had narrowed was taken for the user's on the next pass, which then gave
# the margin back, and the figure went between the two (layout-fuzz-01).
const _LT_EDGE_TOL = _FIN_SNAP_PAPER + 1e-6
# Paper tolerance against the plot box of an equal-aspect cell, which is
# estimated from its domain (the fit pads the domain by `_fin_bias`), and
# against a legend's estimated position along an edge.
const _LT_BOX_TOL = 3e-3
# Anchoring evidence (`anchored`) for a decoration placed above or below the
# axes: its px offset from the current edge matches the slot it would get
# within this many px plus this share of that offset (as for colorbars:
# the plot height a placement was converted with moves with the margins).
const _LT_ANCHOR_TOL = 2.0
const _LT_ANCHOR_SHARE = 0.5

const _LT_TITLE_NAME = r"^plotlysupply:title:(\d+):(\d+)$"
const _LT_LABEL_NAME = r"^plotlysupply:panel_label:(\d+):(\d+)$"
# `:<k>`: the title of column k over a cell that spans columns.
const _LT_COLUMN_TITLE_NAME = r"^plotlysupply:title!:(\d+):(\d+):column(:\d+)?$"

_lt_real(value) = _fin_isfinite_real(value) ? Float64(value) : nothing
_lt_mid(span) = (span[1] + span[2]) / 2
_lt_within(v::Float64, span, tol::Float64) = span[1] - tol <= v <= span[2] + tol

# One decoration: its request (`side === :none` for one that takes no room)
# and what the place phase needs (`role`, `id`: annotation name or legend id,
# `data`: role-specific).
struct _LtDecor
	key::String
	area::Symbol
	side::Symbol
	px::Float64
	order::Int
	anchored::Bool
	margin_pushed::Bool
	role::Symbol
	id::String
	data::Any
end

# (row, col) => plot-area key of every occupied grid cell the plan has.
function _lt_cell_areas(plan)
	out = Dict{Tuple{Int, Int}, Symbol}()
	grid_ref = plan.layout.subplots.grid_ref
	for r in axes(grid_ref, 1), c in axes(grid_ref, 2)
		key = _room_cell_key(plan, r, c)
		(key !== nothing && haskey(plan.areas, key)) && (out[(r, c)] = key)
	end
	return out
end

# The plot box of an equal-aspect cell estimated from its current domain:
# `_fin_fit_cells` widens the box of width w by `_fin_bias(w)` on the left
# (a linear function of w).
function _lt_fitted_box(plan, a)
	(x0, x1), yd = a.current
	b = _fin_bias(0.0)
	slope = _fin_bias(1.0) - b
	w = ((x1 - x0) * plan.Wp - b) / (1 + slope)
	w > 0 || return a.current
	return ((max(x0, x1 - w / plan.Wp), x1), yd)
end

# Reference boxes (paper) a decoration of area `a` may have been placed
# against, with their tolerance: the current domain; for an equal-aspect
# cell also its plot box; for a single figure also the whole paper (its
# legend is placed in paper fractions).
function _lt_ref_boxes(plan, a, single::Bool)
	boxes = Tuple{_RoomBox, Float64}[(a.current, _LT_EDGE_TOL)]
	# The estimate is off by up to 4/1.025 px over the plot width the box was
	# fitted at (the design size, when this is the export copy).
	a.aspect && push!(boxes, (_lt_fitted_box(plan, a), _LT_BOX_TOL + 8 / plan.Wp))
	# The box the last pass placed it on, whatever the size of the figure was then. (Also
	# while the cell is too small to be fitted: a title not recognised in one pass would
	# count as the user's from then on.)
	for box in _lt_recorded_boxes(plan, a.key)
		push!(boxes, (box, _LT_EDGE_TOL))
	end
	single && push!(boxes, (((0.0, 1.0), (0.0, 1.0)), _LT_EDGE_TOL))
	# A title over a disc stands on the disc, below the top of its cell.
	rest = a.kind === :domain ? _cmn_mapping_get(_fin_meta_get(plan.layout, _LT_REST_KEY), a.key) : nothing
	_fin_isfinite_real(rest) && push!(boxes, ((a.current[1], (a.current[2][1], Float64(rest))), _LT_EDGE_TOL))
	return boxes
end

# The plot box a decoration of `a` is placed against after the solve.
_lt_final_box(a) = a.final

# Px left empty above the disc or triangle of a cell higher than wide, which plotly.js
# centres in it (`phase`: `:current` or `:final` box); 0 for any other plot area.
function _lt_blank_above(plan, a, phase::Symbol)
	a.kind === :domain || return 0.0
	(x, y) = phase === :final ? a.final : a.current
	w, h = (x[2] - x[1]) * plan.Wp, (y[2] - y[1]) * plan.Hp
	name = String(a.key)
	if occursin(r"^(?:polar|smith)\d*$", name)
		# (a sector of the disc has an aspect ratio of its own)
		_cmn_mapping_get(get(plan.layout.fields, a.key, nothing), :sector) === nothing || return 0.0
	elseif occursin(r"^ternary\d*$", name)
		w *= sqrt(3) / 2
	else
		traces = plan.p.data[_room_cell_traces(plan, a)]
		(!isempty(traces) && all(t -> get(t.fields, :type, nothing) in ("pie", "sunburst") &&
			!haskey(t.fields, :title), traces)) || return 0.0
	end
	return max((h - w) / 2, 0.0)
end

# Area key => paper y of the top of the disc or triangle its title line was last placed
# on (`_lt_blank_above`), which tells our title from one the user moved into the cell.
const _LT_REST_KEY = Symbol("plotlysupply:title_rest")

# The same for the title line of `a`: the least of the cells sharing its top edge, whose
# titles stand on one line.
_lt_line_blank(plan, a, phase::Symbol) = minimum(_lt_blank_above(plan, plan.areas[key], phase)
	for key in values(_lt_cell_areas(plan))
	if abs(plan.areas[key].current[2][2] - a.current[2][2]) <= _LT_EDGE_TOL; init = _lt_blank_above(plan, a, phase))

# Font size (px) of an annotation: its own, else the layout's.
_lt_font(plan, item) = _fin_mapping_font_size(item, :font, plan.font)

# Room (px) an annotation takes on its side of the plot area: its text
# (`_text_extent`: lines, MathJax rows) plus plotly's frame around it
# (borderpad + borderwidth on each side), plus the part of its own `yshift`
# beyond the `_TEXT_PANEL_GAP` gap that moves it farther out (a `title!`
# `offset`). `outward` is +1 above the plot area, -1 below it.
function _lt_annotation_px(plan, item, outward::Float64)
	_cmn_mapping_get(item, :visible) === false && return 0.0
	text = _cmn_mapping_get(item, :text)
	(text isa AbstractString && !isempty(strip(text))) || return 0.0
	shift = something(_lt_real(_cmn_mapping_get(item, :yshift, 0)), 0.0)
	return _text_extent(text, _lt_font(plan, item))[2] + _TEXT_ANNOTATION_FRAME +
		max(0.0, outward * shift - _TEXT_PANEL_GAP)
end

# The x of an annotation anchored at `anchor` ("left"/"right"/else centre) of
# `span`.
_lt_anchor_x(anchor, span) = anchor == "left" ? span[1] : anchor == "right" ? span[2] : _lt_mid(span)

# Role of a panel title / panel label annotation of area `a` (`nothing`: not
# ours). Titles: on the title line. Labels: `:line` (outside top), `:below`
# (outside bottom), `:inside_top`, `:inside_bottom`; `left` is the corner.
# `part`: a column title over a cell that spans columns stands anywhere
# above it.
function _lt_annotation_role(item, kind::Symbol, boxes; part::Bool = false)
	_fin_string(_cmn_mapping_get(item, :xref, "paper")) == "paper" || return nothing
	_fin_string(_cmn_mapping_get(item, :yref, "paper")) == "paper" || return nothing
	x = _lt_real(_cmn_mapping_get(item, :x))
	y = _lt_real(_cmn_mapping_get(item, :y))
	(x === nothing || y === nothing) && return nothing
	yanchor = something(_fin_string(_cmn_mapping_get(item, :yanchor)), "auto")
	if kind === :title
		yanchor == "bottom" || return nothing
		xanchor = something(_fin_string(_cmn_mapping_get(item, :xanchor)), "auto")
		for (box, tol) in boxes
			y >= box[2][2] - tol || continue
			(part ? _lt_within(x, box[1], tol) : abs(x - _lt_anchor_x(xanchor, box[1])) <= tol) &&
				return (role = :line, left = false)
		end
		return nothing
	end
	for (box, tol) in boxes
		(xd, yd) = box
		left = abs(x - xd[1]) <= tol
		(left || abs(x - xd[2]) <= tol) || continue
		if yanchor == "bottom" && y >= yd[2] - tol
			return (role = :line, left = left)
		elseif yanchor == "top" && y <= yd[1] + tol
			return (role = :below, left = left)
		elseif yanchor == "top" && abs(y - yd[2]) <= tol
			return (role = :inside_top, left = left)
		elseif yanchor == "bottom" && abs(y - yd[1]) <= tol
			return (role = :inside_bottom, left = left)
		end
	end
	return nothing
end

# A title above a plot area (`_lt_titles`): the area and its grid row, whether
# it is a column title, whether it stands on the line above the title line,
# and whether it heads one of several columns its cell spans (`part`).
struct _LtTitle
	area::Symbol
	row::Int
	column::Bool
	above::Bool
	part::Bool
end

# The titles above the plot areas of the plan's figure by annotation name,
# once per plan: panel titles (`title!(…; row, col)`, `subplot_titles`) and
# column titles (`subplots(…; column_titles)`). The column titles over a grid
# row stand on one line: the title line when no cell of the row has a panel
# title and each of them has a cell to itself, else a line above it.
function _lt_titles(plan)
	memo = _lt_plan_memo(plan)
	cached = get(memo, :titles, nothing)
	cached === nothing || return cached::Dict{String, _LtTitle}
	titles = Dict{String, _LtTitle}()
	memo[:titles] = titles
	items = _lt_items(plan)
	items isa AbstractVector || return titles
	cells = _lt_cell_areas(plan)
	found = Tuple{String, Symbol, Int, Bool, Bool}[]
	taken = Set{Int}()    # rows whose title line the column titles leave to others
	for item in items
		name = _cmn_item_name(item)
		name isa AbstractString || continue
		m = match(_LT_TITLE_NAME, name)
		column = m === nothing
		column && (m = match(_LT_COLUMN_TITLE_NAME, name))
		m === nothing && continue
		row = parse(Int, m.captures[1])
		key = get(cells, (row, parse(Int, m.captures[2])), nothing)
		(key === nothing || _lt_annotation_px(plan, item, 1.0) == 0) && continue
		part = column && m.captures[3] !== nothing
		(part || !column) && push!(taken, row)
		push!(found, (String(name), key, row, column, part))
	end
	for (name, key, row, column, part) in found
		titles[name] = _LtTitle(key, row, column, column && row in taken, part)
	end
	return titles
end

# The paper x of title `item` (`t` of `_lt_titles`) above the x span `span`
# of its plot area: its anchor there; the title of one of several columns
# keeps the middle of its column, where `subplots` put it.
_lt_title_x(item, t::_LtTitle, span) = t.part ? Float64(_cmn_mapping_get(item, :x)) :
	_lt_anchor_x(something(_fin_string(_cmn_mapping_get(item, :xanchor)), "auto"), span)

# Whether an annotation placed `offset` px (its own `yshift` excluded) from
# the current edge `edge` (paper) of an area sits at `y`, converted with the
# plot height of the figure's own size: the anchoring evidence of D12.
function _lt_anchored_at(plan, y::Float64, edge::Float64, offset::Float64, outward::Float64)
	_, Hp = _room_design_px(plan)
	return abs((y - edge) * outward * Hp - offset) <= _LT_ANCHOR_TOL + _LT_ANCHOR_SHARE * offset
end

# Whether `layout` (of `p`) holds anything `_lt_decorations` places: a legend
# box (`legend`, `legend2`, ...), annotations, or a figure title with text.
function _lt_has_decorations(layout, p)
	items = get(layout.fields, :annotations, nothing)
	(items isa AbstractVector && !isempty(items)) && return true
	for key in keys(layout.fields)
		key isa Symbol && startswith(String(key), "legend") && return true
	end
	return _text_title_dict(p) !== nothing
end

# Legend box `id` of `p` as a Dict, or `nothing` when it draws nothing:
# hidden, or listing no entry (plotly.js draws no legend then; the empty box
# of a lone heatmap's cell, taken for an inside legend, held the margins its
# colorbar pushed on one pass and not on the next, layout-fuzz-01).
function _lt_legend_box(plan, id::String)
	id in _lt_listed_legends(plan) || return nothing
	d = _symbol_dict(get(plan.layout.fields, Symbol(id), nothing))
	get(d, :visible, true) === false && return nothing
	return d
end

# The `:inside_legend` decoration (no room) of grid cell legend `id`, which
# lists no entry, when its box is visible and sits at an inside position of
# its cell (`_lt_legend_role`); an `:empty_outside_legend` one (no room
# either) when it sits where `_legend_placement` puts an `:outside_*` legend
# of the cell (`subplot_legends!(sf; position = :outside_bottom)` writes one
# for every cell): it follows the cell's final box as an inside one does, so
# the call repeated on the finalized figure writes the same place (sm2-03:
# left where the call put it, the next call moved it to the cell's domain
# after the room the other legends took). Else nothing (a box the user put
# elsewhere stays where it is and takes no room while it is empty).
function _lt_empty_cell_legend!(out, plan, id::String, area::Symbol, boxes)
	d = _symbol_dict(get(plan.layout.fields, Symbol(id), nothing))
	(isempty(d) || get(d, :visible, true) === false) && return out
	role = _lt_legend_role(plan, d, plan.areas[area], boxes(area), false; id = id)
	role === nothing && return out
	if role.side === :none
		push!(out, _LtDecor("legend:" * id, area, :none, 0.0, 0, false, false, :inside_legend, id, role.position))
	elseif !role.legacy && role.canonical
		push!(out, _LtDecor("legend:" * id, area, :none, 0.0, 0, false, false, :empty_outside_legend, id,
			Symbol(:outside_, role.side)))
	end
	return out
end

# The ids of the legends some trace of the plan's figure is listed in (as
# `_legend_entry_indices` counts entries), from one scan of the traces per
# plan: asked per legend, the emptiness check cost a 6 x 6 grid of heatmaps
# a fifth more per finalize (Q27).
function _lt_listed_legends(plan)
	memo = _lt_plan_memo(plan)
	ids = get(memo, :listed_legends, nothing)
	ids === nothing || return ids::Set{String}
	ids = Set{String}()
	for trace in plan.p.data
		trace isa GenericTrace || continue
		(_trace_will_showlegend(trace) && get(trace.fields, :visible, true) !== false) || continue
		push!(ids, _legend_trace_legend_id(trace))
	end
	memo[:listed_legends] = ids
	return ids
end

# The inset legends of this figure are placed with (`_legend_placement`).
function _lt_legend_inset(plan)
	sf = plan.ctx.sf
	return sf === nothing ? _DEFAULT_LEGEND_INSET[] : sf.legend_inset
end

# Plot-area key of a `_legend_subplot_assignment` key ("xy:x2|y2" -> :xaxis2,
# "scene:scene2" -> :scene2, "domain:1:2" as it is), or `nothing`.
function _lt_legend_area(key::AbstractString)
	if startswith(key, "xy:")
		return _fin_axis_key(first(split(key[4:end], '|')))
	end
	_domain_cell(key) === nothing || return Symbol(key)
	i = findfirst(':', key)
	i === nothing && return nothing
	name = key[(i + 1):end]
	return occursin(_FIN_DOMAIN_SUBPLOT, name) ? Symbol(name) : nothing
end

# Positions `_legend_placement` gives inside a plot area.
const _LT_INSIDE_POSITIONS = (:topright, :topleft, :bottomleft, :bottomright, :right, :left, :bottom, :top, :center)

# How legend box `d` sits relative to plot area `a`: `(side, …)` for a box
# anchored outside one of its edges (`:top`, `:bottom`, `:right`, `:left`),
# `(side = :none, position)` for one at an inside position, or `nothing`.
function _lt_legend_role(plan, d::AbstractDict, a, boxes, figure::Bool; id::Union{Nothing, String} = nothing)
	_fin_string(get(d, :xref, "paper")) == "paper" || return nothing
	x = _lt_real(get(d, :x, nothing))
	y = _lt_real(get(d, :y, nothing))
	(x === nothing || y === nothing) && return nothing
	xanchor = something(_fin_string(get(d, :xanchor, nothing)), "auto")
	yanchor = something(_fin_string(get(d, :yanchor, nothing)), "auto")
	yref = something(_fin_string(get(d, :yref, nothing)), "paper")
	inset = _lt_legend_inset(plan)
	# The legacy form of a single figure's `:outside_top` legend (moved to the
	# container under the title by the 2.0 wave-4 stacking pass).
	if yref == "container"
		(figure && yanchor == "top" && y > 0.5 && xanchor == "center" && abs(x - 0.5) <= _LT_EDGE_TOL) &&
			return (side = :top, box = last(boxes)[1], tol = _LT_EDGE_TOL, legacy = true, canonical = true)
		return nothing
	end
	fallback = nothing
	for (box, tol) in boxes
		(xd, yd) = box
		# `canonical`: where `_legend_placement` puts an `:outside_*` legend
		# (centred above/below, top-aligned beside); any other box outside an
		# edge is the user's (a tuple position): it is only moved outward.
		top_y = _legend_placement(:outside_right, xd, yd, inset; figure = false)[:y]
		beside = _lt_within(y, yd, tol + _LEGEND_BESIDE_RAISE)
		# Centred above or below the plot area, or kept on the paper there
		# (`_lt_on_paper_x`): moved towards the middle of the paper by at most
		# the box's width (twice what keeps it on at this plot width; a
		# resize changes it). A wider shift is a box the user centred
		# elsewhere (under the whole figure).
		centred = xanchor == "center" && (abs(x - _lt_mid(xd)) <= tol ||
			(id !== nothing && _lt_kept_on_paper(x, _lt_mid(xd), "center", tol) &&
				abs(x - _lt_mid(xd)) <= _lt_box_paper_width(plan, id) + tol))
		side, canonical = if yanchor == "bottom" && y >= yd[2] - tol && (_lt_within(x, xd, tol) || centred)
			:top, centred
		elseif yanchor == "top" && y <= yd[1] + tol && (_lt_within(x, xd, tol) || centred)
			:bottom, centred
		elseif xanchor == "left" && x >= xd[2] - tol && beside
			:right, yanchor == "top" && abs(y - top_y) <= tol
		elseif xanchor == "right" && x <= xd[1] + tol && beside
			:left, yanchor == "top" && abs(y - top_y) <= tol
		else
			continue
		end
		role = (; side, box, tol, legacy = false, canonical)
		# The box it is exactly placed on, else the first one it is outside of.
		canonical && return role
		fallback === nothing && (fallback = role)
	end
	fallback === nothing || return fallback
	for (box, tol) in boxes, position in _LT_INSIDE_POSITIONS
		want = _legend_placement(position, box[1], box[2], inset; figure = false)
		(want[:xanchor] == xanchor && want[:yanchor] == yanchor) || continue
		abs(want[:y] - y) <= tol || continue
		# As `_legend_placement` puts it, or kept on the paper
		# (`_lt_inside_placement`) for a box wider than the room it has there.
		(abs(want[:x] - x) <= tol ||
			(id !== nothing && _lt_kept_on_paper(x, Float64(want[:x]), want[:xanchor], tol))) || continue
		return (side = :none, position = position)
	end
	return nothing
end

# layout-fuzz-r2-09 / r2-07: the paper `x` of legend `id` anchored at
# `anchor` ("left", "center", "right") moved from `x` along its edge just as
# far as keeps its box within the paper, or the page (`page`, below). plotly.js
# pushes the figure margins for a legend box that reaches past them while it
# draws, which the plan does not know about: an :aps 1 x 2 grid with a 206 px
# legend at the top right of its left cell (anchored at the cell's right
# edge, wider than the cell) was drawn with plot areas of 29 px instead of
# the 136 px planned, the x titles over each other; a column legend centred
# below the right cell pushed the right margin by 58 px. Kept on the page,
# such a box overflows into the neighbouring cell instead (the docs: a
# legend wider than its cell overflows it). A box wider than the page is
# left at `x` (no place keeps it on). Grid cell legends only.
function _lt_on_paper_x(plan, id::String, x::Float64, anchor; page::Bool = false)
	# A single plot's legend wider than its plot area is the user's to fix.
	plan.layout.subplots.rows * plan.layout.subplots.cols == 1 && return x
	w = _lt_box_paper_width(plan, id)
	w > 0 || return x
	# plotly.js pushes a margin for the legend only when the box reaches
	# farther past the paper than that margin less its pad (plots.js
	# `autoMargin`: the push is the overhang plus `pad = min(12, margin.l,
	# margin.r, margin.t, margin.b)`). A box above or below the plot areas
	# (`page`) may use the margins the page is drawn with (`_lt_page_band`)
	# less that pad; one inside a cell is kept on the paper, clear of the y
	# tick labels and titles in the margins.
	page_lo, page_hi = 0.0, 1.0
	if page
		base = _fin_margins_base(plan.layout)
		pad = _fin_automargin_pad(base)
		left, right = _lt_page_band(plan)
		page_lo, page_hi = (left + pad) / plan.Wp, (right - pad) / plan.Wp
		# The page band already is plotly's limit (`autoMargin` pushes only for
		# a box past the page less `pad`): the box is the estimate without its
		# slack, or a box drawn up to that limit (a column below the right
		# cell of an :aps 2 x 3 grid, 4 px past the paper) was moved onto its
		# neighbour's (layout-fuzz-r2-07 reverify sweep).
		w -= _LEGEND_CELL_SLACK_PX[1] / plan.Wp
	end
	page_hi - page_lo > w || return x
	lo, hi = anchor == "right" ? (page_lo + w, page_hi) : anchor == "left" ? (page_lo, page_hi - w) :
		(page_lo + w / 2, page_hi - w / 2)
	return lo <= x <= hi ? x : round(clamp(x, lo, hi); digits = 6)
end

# Width of the box of legend `id` in paper fractions of the plot width (0
# when it is not known), with the estimate's slack
# (`_LEGEND_CELL_SLACK_PX`: the drawn box is within about 5 px of
# `_legend_box_size`), in the orientation it is drawn in: the one this pass
# writes when it changes it (`_lt_follow_rule!` turns a row below the cell
# into a column).
function _lt_box_paper_width(plan, id::String)
	key = Symbol(id, :_orientation)
	size = _lt_box_size(plan, id, haskey(plan.updates, key) ? plan.updates[key] : _room_current(plan.layout, key))
	size === nothing && return 0.0
	return (size[1] + _LEGEND_CELL_SLACK_PX[1]) / plan.Wp
end

# Whether paper `x` of a legend anchored at `anchor` is `want` (where
# `_legend_placement` puts it) moved along its edge towards the inside of
# the paper, as `_lt_on_paper_x` moves a box that reaches past the paper:
# right of `want` for a right-anchored box, left of it for a left-anchored
# one, between it and the middle of the paper for a centred one. The amount
# depends on the plot width the box was kept on, which a resize changes, so
# any such `x` is taken for the position (its `y` and anchors match exactly).
function _lt_kept_on_paper(x::Float64, want::Float64, anchor, tol::Float64)
	anchor == "right" && return want - tol <= x <= 1 + tol
	anchor == "left" && return -tol <= x <= want + tol
	return min(want, 0.5) - tol <= x <= max(want, 0.5) + tol
end

# `_legend_placement` of legend `id` at inside position `position` of plot
# box `box` (paper), kept on the paper (`_lt_on_paper_x`).
function _lt_inside_placement(plan, id::String, position::Symbol, box)
	want = _legend_placement(position, box[1], box[2], _lt_legend_inset(plan); figure = false)
	want[:x] = _lt_on_paper_x(plan, id, Float64(want[:x]), want[:xanchor])
	return want
end

# Depth (px) of a legend box perpendicular to `side`.
function _lt_legend_depth(plan, id::String, side::Symbol)
	size = _lt_box_size(plan, id)
	size === nothing && return 0.0
	return side in (:top, :bottom) ? Float64(size[2]) : Float64(size[1])
end

# Px the requests of this provider take on `side` of area `key` before
# `order` (nearest the axes first), with the gaps the engine puts between
# them: the offset a decoration of that order gets.
function _lt_expected_offset(plan, out::Vector{_LtDecor}, key::Symbol, side::Symbol, order::Int)
	a = plan.areas[key]
	offset = _room_label_px(a.own[side]) + _ROOM_GAP
	for d in out
		(d.area === key && d.side === side && d.order < order) || continue
		offset += d.px + _ROOM_GAP
	end
	return offset
end

"""
	_lt_decorations(plan) -> Vector{_LtDecor}

Every decoration of `plan.p` the `:legend_titles` providers place, with the
room it requests (pure; the same list in the measure and place phases).
"""
function _lt_decorations(plan)
	out = _LtDecor[]
	p = plan.p
	layout = plan.layout
	# Nothing to place: no legend box, no annotation (panel titles and
	# labels, captions) and no figure title.
	_lt_has_decorations(layout, p) || return out
	cells = _lt_cell_areas(plan)
	single = layout.subplots.rows * layout.subplots.cols == 1
	boxes_of = Dict{Symbol, Vector{Tuple{_RoomBox, Float64}}}()
	boxes(key) = get!(() -> _lt_ref_boxes(plan, plan.areas[key], single), boxes_of, key)

	# Legends first: they sit nearer the axes than the title line.
	_lt_legend_decorations!(out, plan, cells, single, boxes)

	# Panel titles, column titles and labels, a title wider than its line
	# broken into lines first (`_lt_wrap_panel_titles!`, in the plan's
	# annotations).
	_lt_wrap_panel_titles!(plan)
	items = _lt_items(plan)
	titles = _lt_titles(plan)
	line, columns = _LtLines(), _LtLines()
	if items isa AbstractVector
		for item in items
			name = _cmn_item_name(item)
			name isa AbstractString || continue
			t = get(titles, name, nothing)
			if t === nothing
				m = match(_LT_LABEL_NAME, name)
				m === nothing && continue
				key = get(cells, (parse(Int, m.captures[1]), parse(Int, m.captures[2])), nothing)
				key === nothing && continue
				role = _lt_annotation_role(item, :label, boxes(key))
			else
				key = t.area
				role = _lt_annotation_role(item, :title, boxes(key); part = t.part)
			end
			role === nothing && continue
			px = _lt_annotation_px(plan, item, role.role === :below ? -1.0 : 1.0)
			if role.role === :line
				text = _cmn_mapping_get(item, :text)
				depth = text isa AbstractString ? _text_baseline_depth(text, _lt_font(plan, item)) : nothing
				push!(get!(Vector{_LtLineEntry}, t !== nothing && t.above ? columns : line, key),
					(String(name), role.left, px, depth))
			elseif role.role === :below
				y = Float64(_cmn_mapping_get(item, :y))
				expected = _lt_expected_offset(plan, out, key, :bottom, _LT_ORDER_BELOW_LABEL)
				anchored = _lt_anchored_at(plan, y, plan.areas[key].current[2][1], expected - _ROOM_GAP, -1.0)
				push!(out, _LtDecor("label:" * name, key, :bottom, px, _LT_ORDER_BELOW_LABEL, anchored, false,
					:below_label, String(name), role.left))
			else
				push!(out, _LtDecor("label:" * name, key, :none, 0.0, 0, false, false,
					role.role, String(name), role.left))
			end
		end
	end
	_lt_line_decorations!(out, plan, items, line, "line:", _LT_ORDER_LINE)
	_lt_line_decorations!(out, plan, items, columns, "columns:", _LT_ORDER_COLUMNS)

	# Row titles (`subplots(...; row_titles)`) beside their rows, outermost.
	_lt_row_title_decorations!(out, plan, cells, items)
	# The captions at the bottom of the figure, under everything else.
	_lt_caption_decorations!(out, plan)
	# The figure title above everything placed at the top of the figure.
	_lt_title_decoration!(out, plan)
	# What plotly.js pushes the figure margins for by itself.
	return out
end

# The titles and labels on one line above each plot area: area => (name,
# at the left corner, px, baseline depth or `nothing`).
const _LtLineEntry = Tuple{String, Bool, Float64, Union{Nothing, Float64}}
const _LtLines = Dict{Symbol, Vector{_LtLineEntry}}

# The decorations (role `:line`) of the lines `lines` at `order`, named
# `prefix` and their area.
function _lt_line_decorations!(out, plan, items, lines::_LtLines, prefix::String, order::Int)
	# One baseline for the title lines of the areas sharing a top edge (a row
	# of the grid): each title or label is raised by its baseline depth's
	# shortfall to the deepest one there (`_text_baseline_depth`; plotly.js
	# aligns the bottoms of the boxes). Its room grows by as much.
	deepest = Dict{Float64, Float64}()
	for (key, list) in lines, entry in list
		entry[4] === nothing && continue
		edge = round(plan.areas[key].current[2][2]; digits = 6)
		deepest[edge] = max(get(deepest, edge, 0.0), entry[4])
	end
	# (name, left, raise px) per area
	raised = Dict{Symbol, Vector{Tuple{String, Bool, Float64}}}()
	for (key, list) in lines
		edge = round(plan.areas[key].current[2][2]; digits = 6)
		raised[key] = [(name, left, depth === nothing ? 0.0 : deepest[edge] - depth) for (name, left, _, depth) in list]
	end
	# A title or label reaching past the cell's x span (a label beside its
	# title) sits over the tick labels of the y axis there: the row's lines
	# rise clear of the top tick label (all of them, to keep the baseline).
	lift = Dict{Float64, Float64}()
	for (key, entries) in raised
		edge = round(plan.areas[key].current[2][2]; digits = 6)
		expected = _lt_expected_offset(plan, out, key, :top, order)
		lift[edge] = max(get(lift, edge, 0.0), _lt_line_lift(plan, items, key, entries, expected))
	end
	# The lines of a row share one height too (topo_response, optical_bars:
	# a cell with a legend above its plot area had its title and label
	# higher than its neighbour's): each line rises to the highest offset of
	# its row and its room grows by as much (within the row's room, unless
	# the raised line is the taller one).
	placed = Dict{Symbol, Tuple{Vector{Tuple{String, Bool, Float64}}, Float64, Float64}}()
	highest = Dict{Float64, Float64}()   # top edge => highest line offset there
	for (key, list) in lines
		edge = round(plan.areas[key].current[2][2]; digits = 6)
		entries = [(name, left, raise + lift[edge]) for (name, left, raise) in raised[key]]
		px = maximum(entry[3] + raise for (entry, (_, _, raise)) in zip(list, entries))
		px > 0 || continue
		expected = _lt_expected_offset(plan, out, key, :top, order)
		placed[key] = (entries, px, expected)
		highest[edge] = max(get(highest, edge, -Inf), expected)
	end
	for key in keys(lines)
		haskey(placed, key) || continue
		entries, px, expected = placed[key]
		rise = highest[round(plan.areas[key].current[2][2]; digits = 6)] - expected
		if rise > 1e-9
			entries = [(name, left, raise + rise) for (name, left, raise) in entries]
			px += rise
		end
		top = plan.areas[key].current[2][2]
		blank = _lt_line_blank(plan, plan.areas[key], :current)
		anchored = any(entries) do (name, _, raise)
			item = _lt_find_annotation(items, name)
			item !== nothing && _lt_anchored_at(plan, Float64(_cmn_mapping_get(item, :y)), top,
				expected - _ROOM_GAP + raise - blank, 1.0)
		end
		push!(out, _LtDecor(prefix * String(key), key, :top, px, order, anchored, false,
			:line, String(key), entries))
	end
	return out
end

# ── Row titles (layout-fuzz-r2-03) ──────────────────────────────────────────
#
# `subplots(...; row_titles)` writes each row title as an annotation named
# "plotlysupply:title!:<row>:<col>:row" (":row:<k>" for row k of a cell
# spanning rows) at the right edge of the right-most cell of the row, rotated
# 90 degrees, `xshift` = `_TEXT_PANEL_GAP` px. Placed there it was drawn over
# whatever the engine puts right of that cell (its colorbar, the colorbar's
# tick labels and title, an outside legend, a right y axis). It takes the
# outermost room on the right of its cell (`_LT_ORDER_TITLE`; at the figure
# edge the right margin grows) and is placed at its slot; a title of a whole
# cell stays centred on the cell's final height.
const _LT_ROW_TITLE_NAME = r"^plotlysupply:title!:(\d+):(\d+):row(:\d+)?$"
const _LT_ORDER_ROW_TITLE = _LT_ORDER_TITLE

# Whether a row title is where `subplots` puts it: paper x, anchored on its left,
# rotated a quarter turn.
function _lt_row_title_ours(item)
	angle = _lt_real(_cmn_mapping_get(item, :textangle, 0))
	return _fin_string(_cmn_mapping_get(item, :xref, "paper")) == "paper" &&
		_fin_string(_cmn_mapping_get(item, :xanchor, "auto")) == "left" &&
		angle !== nothing && abs(abs(angle) - 90) <= 1e-9
end

function _lt_row_title_decorations!(out, plan, cells, items)
	items isa AbstractVector || return out
	found = Dict{Symbol, Vector{String}}()
	widest = Dict{Symbol, Float64}()
	clear = Dict{Symbol, Float64}()
	for item in items
		name = _cmn_item_name(item)
		name isa AbstractString || continue
		m = match(_LT_ROW_TITLE_NAME, name)
		m === nothing && continue
		_cmn_mapping_get(item, :visible) === false && continue
		text = _cmn_mapping_get(item, :text)
		(text isa AbstractString && !isempty(strip(text))) || continue
		_lt_row_title_ours(item) || continue
		key = get(cells, (parse(Int, m.captures[1]), parse(Int, m.captures[2])), nothing)
		key === nothing && continue
		# Rotated: its width on the page is the height of its lines, plus
		# plotly's frame, plus an `xshift` beyond the gap.
		shift = something(_lt_real(_cmn_mapping_get(item, :xshift, 0)), 0.0)
		length_px, px = _text_extent(text, _lt_font(plan, item))
		px += _TEXT_ANNOTATION_FRAME + max(shift - _TEXT_PANEL_GAP, 0.0)
		area = plan.areas[key]
		# Longer than the axes are high, it reaches down beside the last x tick label,
		# which is centred on the corner of the axes.
		if area.kind === :xy && length_px + _TEXT_ANNOTATION_FRAME > _room_span(_room_solved_box(plan, area)[2]) * plan.Hp
			clear[key] = _fin_mapping_font_size(get(plan.layout.fields, key, nothing), :tickfont, plan.font)
		end
		push!(get!(Vector{String}, found, key), String(name))
		widest[key] = max(get(widest, key, 0.0), px)
	end
	for (key, names) in found
		beside = get(clear, key, 0.0)
		push!(out, _LtDecor("row_title:" * String(key), key, :right, widest[key] + beside, _LT_ORDER_ROW_TITLE, false, false,
			:row_title, String(key), (names = sort!(names), clear = beside)))
	end
	return out
end

# Places the row titles of decoration `d` at its slot: `x` past what is
# nearer the axes (their own `xshift` keeps the gap). `y` stays where
# `subplots` put it (the middle of the row's grid band, or of the cell).
function _lt_place_row_titles!(plan, d::_LtDecor)
	slot = _room_slot(plan, _LT_OWNER, d.key)
	slot === nothing && return nothing
	# Unrounded (`_lt_outside` rounds to 6 decimals): with nothing nearer the
	# axes the title stays exactly at the cell's edge where `subplots` put it.
	x = slot.edge + (slot.offset - _ROOM_GAP + d.data.clear) / plan.Wp
	for name in d.data.names
		_lt_update_annotation!(plan, name, Dict{Symbol, Any}(:x => x))
	end
	return nothing
end

# (bottom, top) px from the bottom of the figure of an annotation placed in
# figure fractions (`spec` from `_figure_annotation_spec`, with a `fy`): the
# height `annotate!` reserves for it (`_figure_annotation_text_height`).
function _lt_caption_span(plan, item, spec)
	height = _figure_annotation_text_height(item, plan.layout)
	anchor = something(_fin_string(_cmn_mapping_get(item, :yanchor)), "auto")
	anchor == "auto" && (anchor = _annotation_auto_yanchor(spec.fy))
	below = anchor == "top" ? height : anchor == "middle" ? height / 2 : 0.0
	bottom = spec.fy * plan.H + spec.dy - below
	return (bottom, bottom + height)
end

# The id of an `:outside_bottom` figure legend: centred, at the bottom edge
# of the figure container (`_legend_placement` with `figure = true`), else
# `nothing`.
function _lt_bottom_figure_legend(plan)
	ids = ["legend"]
	any(_trace_is_figure_legend_entry, plan.p.data) && push!(ids, _FIGURE_LEGEND_ID)
	for id in ids
		d = _lt_legend_box(plan, id)
		(d === nothing || isempty(d)) && continue
		_fin_string(get(d, :xref, "paper")) == "paper" || continue
		something(_fin_string(get(d, :yref, nothing)), "paper") == "container" || continue
		something(_fin_string(get(d, :yanchor, nothing)), "auto") == "bottom" || continue
		something(_fin_string(get(d, :xanchor, nothing)), "auto") == "center" || continue
		x, y = _lt_real(get(d, :x, nothing)), _lt_real(get(d, :y, nothing))
		(x === nothing || y === nothing) && continue
		(abs(x - 0.5) <= _LT_EDGE_TOL && 0 <= y < 0.5) || continue
		return id
	end
	return nothing
end

# The band of the captions at the bottom of the figure: the annotations
# placed in figure fractions without an arrow whose box reaches below the
# plot area (the captions `annotate!` reserves the bottom margin for). The
# band (their top plus `_FIGURE_ANNOTATION_GAP`, at most half the figure)
# is requested at the bottom of the figure, beyond the x axes and what is
# stacked under them, so the margin holds the captions whatever else
# changes it (`tight_layout!`, a new legend). An `:outside_bottom` figure
# legend (container-referenced) is stacked on the band instead of on the
# bottom edge of the figure, where the captions are.
function _lt_caption_decorations!(out, plan)
	items = get(plan.layout.fields, :annotations, nothing)
	# (plotly.js keeps a legend clear of the labels of x axes, but not of those around
	# a disc or triangle.)
	items isa AbstractVector || any(key -> occursin(_FIN_LABELS_OUTSIDE, String(key)), plan.area_order) || return out
	top = -Inf
	for item in something(items, ())
		spec = _figure_annotation_spec(item)
		(spec === nothing || spec.fy === nothing) && continue
		_cmn_mapping_get(item, :showarrow) === false || continue
		_cmn_mapping_get(item, :visible) === false && continue
		bottom, item_top = _lt_caption_span(plan, item, spec)
		bottom < plan.margins.b || continue
		top = max(top, item_top)
	end
	band = min(max(top, 0.0) + _FIGURE_ANNOTATION_GAP, plan.H / 2)
	legend = _lt_bottom_figure_legend(plan)
	if legend !== nothing && get(plan.layout.fields, :showlegend, nothing) !== false
		px = _lt_legend_depth(plan, legend, :bottom)
		# Without captions it stays at its height, and the margin holds it below the
		# common x title and the panel labels: plotly.js reserves its room under the
		# axes only.
		at = isfinite(top) ? band : Float64(_lt_legend_box(plan, legend)[:y]) * plan.H
		px > 0 && push!(out, _LtDecor("figure_legend:" * legend, :figure, :bottom, isfinite(top) ? px : px + at,
			_LT_ORDER_LEGEND, false, false, :bottom_figure_legend, legend, at))
	end
	isfinite(top) || return out
	push!(out, _LtDecor("figure_captions", :figure, :bottom, band, _LT_ORDER_CAPTION, false, false,
		:figure_captions, "", band))
	return out
end

function _lt_find_annotation(items, name::AbstractString)
	items isa AbstractVector || return nothing
	for item in items
		_cmn_item_name(item) == name && return item
	end
	return nothing
end

# Per-plan memo of what the providers ask about the figure again in the
# measure and the place phase (`_room_build` makes one plan per pass; the
# traces and legend boxes of the figure do not change while a plan is solved,
# the providers only collect updates): the cell legend assignment and the
# size of each legend box. Weak keys: an entry goes with its plan.
const _LT_PLAN_MEMO = WeakKeyDict{Any, Dict{Any, Any}}()
_lt_plan_memo(plan) = get!(() -> Dict{Any, Any}(), _LT_PLAN_MEMO, plan)

# The cell legend assignment of the figure of `plan` (`(order, ids)`, or
# `nothing` when it needs more legends than there are legend ids).
function _lt_legend_assignment(plan)
	# One memo for the figure's assignment: the plan's own (`_room_legend_assignment`).
	order, ids, _, _ = try
		_room_legend_assignment(plan)
	catch err
		err isa ArgumentError || rethrow()
		return nothing
	end
	return (order, ids)
end

# `_legend_box_size` of legend `id` of the plan's figure, once per plan; a
# horizontal legend wraps at the plan's plot width, which counts the axes'
# automargins (vm-01: estimated at the layout margins, a two-row legend was
# given one row of room and plotly.js pushed the margin while drawing).
_lt_box_size(plan, id::AbstractString) =
	_lt_box_size(plan, id, _room_current(plan.layout, Symbol(id, :_orientation)))
function _lt_box_size(plan, id::AbstractString, orientation)
	o = orientation isa AbstractString ? String(orientation) : "v"
	# Kept for the run (`_fin_forget_labels!`): only the plot width changes between plans.
	sizes = get!(() -> Dict{Any, Any}(), plan.ctx.memo, _FIN_LEGEND_SIZES_KEY)::Dict{Any, Any}
	return get!(() -> _legend_box_size(plan.p, id; wrap = plan.Wp, orientation = o), sizes, (String(id), o, o == "h" ? plan.Wp : 0.0))
end

# Cell legends (per-subplot legends; a single figure's legend counts as the
# legend of its plot area) and the figure legends of a grid. Hidden legends
# (`showlegend = false`) take no room; those of the cells follow their cells,
# so that they are in place when they are shown again.
function _lt_legend_decorations!(out, plan, cells, single::Bool, boxes)
	p = plan.p
	hidden = get(plan.layout.fields, :showlegend, nothing) === false
	hidden && single && return out
	cell_mode = any(t -> t isa GenericTrace && haskey(t.fields, :legend) && !_trace_is_figure_legend_entry(t), p.data)
	cell_ids = Tuple{String, Symbol}[]
	if cell_mode
		assignment = _lt_legend_assignment(plan)
		assignment === nothing && return out    # more cell legends than legend ids: nothing is placed
		order, ids = assignment
		for key in order
			area = _lt_legend_area(key)
			(area !== nothing && haskey(plan.areas, area)) || continue
			push!(cell_ids, (_legend_id(ids[key]), area))
		end
	elseif single && haskey(cells, (1, 1))
		push!(cell_ids, ("legend", cells[(1, 1)]))
	end
	bare = get(plan.ctx.memo, _LT_NO_RULE_LEGENDS, false) === true ? something(_legend_cell_auto_ids(p), ()) : ()
	for (id, area) in cell_ids
		id in bare && continue
		d = hidden ? nothing : _lt_legend_box(plan, id)
		if d === nothing
			# A cell legend of a grid that lists no entry yet (a heatmap's
			# cell) draws nothing and takes no room, but while it sits at a
			# corner inside its cell it keeps following that corner as the
			# cell moves (its colorbar's room): its first entries are given to
			# the best-position rule only while the box is where the default
			# placement puts it for the cell's domain (`_apply_subplot_legends!`,
			# seams-01). No room and no other role: a grid holds its pushed
			# margins whatever its legends list (layout-fuzz-01, Q27).
			single || _lt_empty_cell_legend!(out, plan, id, area, boxes)
			continue
		end
		role = _lt_legend_role(plan, d, plan.areas[area], boxes(area), single; id = id)
		if role === nothing
			# At none of the positions the package gives a cell legend: the
			# user's (`_lt_release_user_placed!`).
			single || push!(get!(Set{String}, _lt_plan_memo(plan), :user_placed), id)
			continue
		end
		if role.side === :none
			push!(out, _LtDecor("legend:" * id, area, :none, 0.0, 0, false, false, :inside_legend, id, role.position))
			continue
		end
		px = _lt_legend_depth(plan, id, role.side)
		px > 0 || continue
		edge = _room_edge(plan.areas[area].current, role.side)
		expected = _lt_expected_offset(plan, out, area, role.side, _LT_ORDER_LEGEND)
		# Above the axes and wider than the plot area, it rises clear of the
		# top tick labels it reaches over.
		# Beside the axes and higher than they are, it stands clear of the last x tick
		# label, which is centred on their corner.
		lift = if role.side === :top
			max(0.0, _lt_legend_tick_clearance(plan, plan.areas[area], id, d) - expected)
		elseif role.side === :right && plan.areas[area].kind === :xy &&
				_lt_legend_depth(plan, id, :top) > _room_span(_room_solved_box(plan, plan.areas[area])[2]) * plan.Hp
			_fin_mapping_font_size(get(plan.layout.fields, area, nothing), :tickfont, plan.font)
		else
			0.0
		end
		px += lift
		coordinate = role.side in (:top, :bottom) ? Float64(d[:y]) : Float64(d[:x])
		outward = role.side in (:top, :right) ? 1.0 : -1.0
		anchored = !role.legacy && _lt_anchored_legend(plan, coordinate, edge, expected + lift, outward, role.side)
		# Attached to the edge (its outward coordinate is the slot's): placed
		# by `set_legend!` at an `:outside_*` position or at the edge itself
		# (a tuple position on the edge, matplotlib's `bbox_to_anchor`), or
		# already at its slot. A box the user put farther out is only moved
		# outward.
		attached = role.legacy || role.canonical || anchored ||
			abs(coordinate - _room_edge(role.box, role.side)) <= role.tol
		push!(out, _LtDecor("legend:" * id, area, role.side, px, _LT_ORDER_LEGEND, anchored, false,
			:cell_legend, id, merge(role, (attached = attached, lift = lift))))
	end
	(single || hidden) && return out
	_lt_tier_cell_legends!(out, plan)
	# Figure legends of a grid: "legend" without cell legends, and the
	# reserved figure legend of `legend_entry!(…; legend_target = :figure)`.
	figure_ids = String[]
	cell_mode || push!(figure_ids, "legend")
	any(_trace_is_figure_legend_entry, p.data) && push!(figure_ids, _FIGURE_LEGEND_ID)
	for id in figure_ids
		d = _lt_legend_box(plan, id)
		d === nothing && continue
		side = _lt_figure_legend_side(d)
		side === nothing && continue
		px = _lt_legend_depth(plan, id, side)
		px > 0 || continue
		push!(out, _LtDecor("figure_legend:" * id, :figure, side, px, _LT_ORDER_LEGEND, false, false,
			:figure_legend, id, side))
	end
	return out
end

# layout-fuzz-r2-07: the cell legends centred below their cells (the
# best-position rule's `:outside_bottom`, or `set_legend!`/`subplot_legends!`
# there) of cells side by side whose boxes reach into each other (each wider
# than its cell: a column of long entries, kept on the page) were drawn over
# each other: an :aps 1 x 2 grid with three long entries per cell had the two
# 206 px columns overlap by 105 px. The boxes of one grid row (one bottom
# edge) are taken from left to right, each on the first tier clear of the
# boxes before it that it would overlap (compared where they are drawn:
# centred on the cell and kept on the page, `_lt_on_paper_x`); a box that
# meets none, or whose cell has a grid row above or below it, stays where it
# is (tier 0, below its cell). A legend
# the rule placed (`_legend_cell_auto_ids`) alternates: tier 1 goes centred
# above its cell (the legend's place in the stack above the axes), tier 2 a
# level farther below, tier 3 a level farther above, and so on. A legend the
# user placed below stays below, a level farther out per tier. Alternating
# keeps a box within what plotly.js can place: a paper `y` of a legend is
# limited to [-2, 3] plot heights, and two levels of 67 px columns below a
# 3.4 in cell asked for 2.8 (plotly.js then drew the legend at the top of
# its plot). A level farther out is `lift` px from the slot's edge
# (`_lt_place_cell_legend!`) and the cell's room on that side grows by it;
# the row's band holds every level (D17 gives a grid row the deepest need of
# its cells). A legend moved above its cell this way is still at the rule's
# `:outside_bottom` (`_lt_follow_rule!`, `_apply_subplot_legends!`).
function _lt_tier_cell_legends!(out, plan)
	auto = _legend_cell_auto_ids(plan.p)
	picks = Int[]
	for (k, d) in enumerate(out)
		(d.role === :cell_legend && d.data.canonical && !d.data.legacy && d.data.attached) || continue
		(d.side === :bottom || (d.side === :top && auto !== nothing && d.id in auto)) || continue
		push!(picks, k)
	end
	isempty(picks) && return out
	# Only the boxes of a cell with no grid row above it and none below it
	# (a one-row grid, or a cell spanning every row) are tiered: there a tier
	# takes the room of the figure's top or bottom margin. Between two rows a
	# tier shares the gap with the other row's legends, x tick labels and
	# titles, and every row pays for it (D17): the room it asked for squeezed
	# the rows of :ieee/:aps/:elsevier 2 x 3 and 3 x 3 grids to 6-10 px with
	# legends drawn over the next row's plots and tick labels (layout-fuzz-r2-07
	# reverify sweep: 871 rendered defects on 7 styles x 15 grids before the
	# tiers, 1611 with them in every row, 2834 with them in the outer rows
	# only). Such a box stays below its cell, as it was drawn before.
	tops = [plan.areas[key].current[2][2] for key in values(_lt_cell_areas(plan)) if haskey(plan.areas, key)]
	bottoms = [plan.areas[key].current[2][1] for key in values(_lt_cell_areas(plan)) if haskey(plan.areas, key)]
	outer = Set(filter(picks) do k
		box = plan.areas[out[k].area].current[2]
		!isempty(tops) && box[2] >= maximum(tops) - _LT_EDGE_TOL && box[1] <= minimum(bottoms) + _LT_EDGE_TOL
	end)
	# Without a tier only a box above its cell changes: it goes below.
	isempty(outer) && filter!(k -> out[k].side === :top, picks)
	isempty(picks) && return out
	# (row: the cell's bottom edge, left, right) in paper fractions, and the
	# depth (px) of the box itself
	spans = Dict{Int, NTuple{3, Float64}}()
	depth = Dict{Int, Float64}()
	for k in picks
		d = out[k]
		a = plan.areas[d.area]
		x = _lt_on_paper_x(plan, d.id, round(_lt_mid(a.current[1]); digits = 6), "center"; page = true)
		# the drawn box: the estimate without its slack
		w = _lt_box_paper_width(plan, d.id) - _LEGEND_CELL_SLACK_PX[1] / plan.Wp
		spans[k] = (_room_edge(a.current, :bottom), x - w / 2, x + w / 2)
		depth[k] = _lt_legend_depth(plan, d.id, :bottom)
	end
	sort!(picks; by = k -> (spans[k][2], k))
	# Boxes meet when they overlap by more than the estimate's error (a box
	# is drawn within `_LEGEND_CELL_SLACK_PX` of `_legend_box_size`, and
	# where the page clamp puts it moves with the margins between passes):
	# boxes side by side with a gap, or just touching, are left where they
	# are (layout-fuzz-r2-07 reverify: tiering boxes 1-12 px apart halved the
	# plot height of grids that were drawn clean).
	overlap = _LEGEND_CELL_SLACK_PX[1] / plan.Wp
	tiers = Dict{Int, Int}()
	lifts = Dict{Int, Float64}()
	for (i, k) in enumerate(picks)
		edge, lo, hi = spans[k]
		meets = Int[]
		for j in view(picks, 1:(i - 1))
			edge_j, lo_j, hi_j = spans[j]
			(abs(edge_j - edge) <= _LT_EDGE_TOL && min(hi, hi_j) - max(lo, lo_j) > overlap) && push!(meets, j)
		end
		alternate = auto !== nothing && out[k].id in auto
		tier = 0
		while k in outer && any(j -> tiers[j] == tier, meets)
			tier += alternate ? 1 : 2
		end
		tiers[k] = tier
		# the levels of this side nearer the axes that it reaches into
		lift = 0.0
		for j in meets
			(tiers[j] < tier && iseven(tiers[j]) == iseven(tier)) || continue
			lift = max(lift, lifts[j] + depth[j] + _ROOM_GAP)
		end
		lifts[k] = lift
	end
	for k in picks
		d = out[k]
		side = isodd(tiers[k]) ? :top : :bottom
		(side === d.side && lifts[k] == 0) && continue
		a = plan.areas[d.area]
		lift = lifts[k]
		if side === :top
			# Rising clear of the top tick labels it reaches over, as a box
			# placed above the axes (`_lt_legend_decorations!`).
			box = _lt_legend_box(plan, d.id)
			expected = _lt_expected_offset(plan, out, d.area, :top, _LT_ORDER_LEGEND)
			box === nothing || (lift += max(0.0, _lt_legend_tick_clearance(plan, a, d.id, box) - expected - lift))
		end
		out[k] = _LtDecor(d.key, d.area, side, depth[k] + lift, d.order, d.anchored, d.margin_pushed, d.role, d.id,
			merge(d.data, (side = side, lift = lift)))
	end
	return out
end

# Anchoring evidence of a legend placed `offset` px outside `edge`.
function _lt_anchored_legend(plan, coordinate::Float64, edge::Float64, offset::Float64, outward::Float64, side::Symbol)
	Wp, Hp = _room_design_px(plan)
	px = (coordinate - edge) * outward * (side in (:top, :bottom) ? Hp : Wp)
	return abs(px - offset) <= _LT_ANCHOR_TOL + _LT_ANCHOR_SHARE * offset
end

# Side of the grid a figure legend is placed on by these providers: `:top`
# for an `:outside_top` legend (centred, anchored at its bottom above the
# plot area; or the legacy container form under the title), `:right` for an
# `:outside_right` one; `nothing` for any other placement.
function _lt_figure_legend_side(d::AbstractDict)
	_fin_string(get(d, :xref, "paper")) == "paper" || return nothing
	x = _lt_real(get(d, :x, nothing))
	y = _lt_real(get(d, :y, nothing))
	(x === nothing || y === nothing) && return nothing
	xanchor = something(_fin_string(get(d, :xanchor, nothing)), "auto")
	yanchor = something(_fin_string(get(d, :yanchor, nothing)), "auto")
	yref = something(_fin_string(get(d, :yref, nothing)), "paper")
	if xanchor == "center" && abs(x - 0.5) <= _LT_EDGE_TOL
		yref == "paper" && yanchor == "bottom" && y >= 1 - _LT_EDGE_TOL && return :top
		yref == "container" && yanchor == "top" && y > 0.5 && return :top
		return nothing
	end
	(yref == "paper" && xanchor == "left" && x >= 1 - _LT_EDGE_TOL &&
		_lt_within(y, (0.0, 1.0), _LT_EDGE_TOL + _LEGEND_BESIDE_RAISE)) && return :right
	return nothing
end

# The band (px) a container-referenced figure title takes at the top of the
# figure (`_text_title_band` plus a `pad.b` of its own); the margin must hold
# it on top of what is stacked above the top row, which plotly does not add
# up for annotations. Requested when something of ours sits at the top edge
# of the figure, and for a pinned title of several lines or with math.
function _lt_title_decoration!(out, plan)
	p = plan.p
	d = _lt_title_dict(plan)
	d === nothing && return out
	get(d, :yref, "container") == "container" || return out
	tops = [a.current[2][2] for a in values(plan.areas)]
	isempty(tops) && return out
	highest = maximum(tops)
	at_top = any(out) do decor
		decor.side === :top || return false
		decor.area === :figure && return true
		plan.areas[decor.area].current[2][2] >= highest - _LT_EDGE_TOL
	end
	# A top x axis (own or `secondary_xaxis!`) at the top edge counts too: its
	# tick labels and title are drawn up to the margin edge.
	at_top = at_top || any(a -> a.own[:top] > 0 && a.current[2][2] >= highest - _LT_EDGE_TOL,
		values(plan.areas))
	# So does the math title of a colorbar (threed-f02; requested earlier).
	at_top = at_top || any(r -> r.side === :top && r.area !== :figure &&
		plan.areas[r.area].current[2][2] >= highest - _LT_EDGE_TOL, plan.requests)
	# A pinned title of several lines is always given its band
	# (tm-title-top-clip): plotly.js must not push the margin for it, the
	# first line is placed for that (`_lt_title_pin`). So is a math title:
	# plotly.js measures the title for its push before MathJax has typeset
	# it, when it has no height.
	pin = _lt_title_pin(plan, d)
	at_top || occursin('$', d[:text]) || (pin !== nothing && (pin.shift > 0 || pin.recorded)) || return out
	pad = _symbol_dict(get(d, :pad, nothing))
	pad_b = something(_legend_real(get(pad, :b, nothing)), 0.0)
	band = if pin === nothing
		_text_title_band(p) + pad_b
	elseif !at_top
		# Alone above the plot: the margin plotly.js gives a title of one
		# plain line, the title with its pads and its automargin pad (the
		# engine adds a gap on either side of the band), and no less than
		# plotly.js pushes for: it measures a title of several plain lines
		# from the pinned pad, and math with 0.3 em to spare.
		base = _fin_margins_base(plan.layout)
		need = _lt_title_need(plan, d, pin.pad - pin.shift)
		spare = _fin_automargin_pad(base)
		if occursin('$', d[:text])
			spare = max(spare, 0.3 * _legend_title_font_size(p, d) + 1)
		else
			spare = max(spare, pin.shift)
		end
		max(_fin_unraised_margin(plan.layout, :t), need + spare) - 2 * _ROOM_GAP
	else
		# The text starts about where a one-line title's does (`pin.pad` less
		# the shift); plotly.js measures the band from `pin.pad`, so the
		# margin (the band, `_ROOM_GAP` and `_fin_automargin_pad`,
		# `_room_grow_margins`) must hold the shift too, or plotly.js pushes
		# it while drawing.
		slack = _ROOM_GAP + _fin_automargin_pad(plan.layout)
		pin.pad - pin.shift + _text_extent(d[:text], _legend_title_font_size(p, d))[2] + _TEXT_PANEL_GAP + pad_b +
			max(pin.shift - slack, 0.0)
	end
	band > 0 || return out
	push!(out, _LtDecor("figure_title", :figure, :top, band, _LT_ORDER_TITLE, false, false, :figure_title, "title", nothing))
	return out
end

function _room_requests!(plan, ::Val{:legend_titles})
	for d in _lt_decorations(plan)
		d.side === :none && continue
		_request_room!(plan, d.area, d.side, d.px; owner = _LT_OWNER, key = d.key, order = d.order,
			anchored = d.anchored, margin_pushed = d.margin_pushed)
	end
	return nothing
end

# Paper coordinate `px` px outside `edge` on `side` (positive outward).
function _lt_outside(plan, edge::Float64, px::Float64, side::Symbol)
	scale = side in (:top, :bottom) ? plan.Hp : plan.Wp
	sign = side in (:top, :right) ? 1.0 : -1.0
	return round(edge + sign * px / scale; digits = 6)
end

# `value` mapped from span `from` to span `to` (same fraction).
function _lt_map(value::Float64, from, to)
	span = from[2] - from[1]
	span > 0 || return value
	return round(to[1] + (value - from[1]) / span * (to[2] - to[1]); digits = 6)
end

# The x (or y) of a legend along the edge it sits on, in the final box: the
# same fraction of the domain for an exact reference box; the centre or an
# edge when it sat there on an estimated (equal-aspect) box; else unchanged.
function _lt_along(value::Float64, from, to, exact::Bool)
	exact && return _lt_map(value, from, to)
	for (a, b) in ((from[1], to[1]), (_lt_mid(from), _lt_mid(to)), (from[2], to[2]))
		abs(value - a) <= _LT_BOX_TOL && return round(b; digits = 6)
	end
	return value
end

# Replace the named annotation `name` of the shared annotation vector by a
# copy with `updates` applied, when a value changes (numbers compare within
# 1e-9; an `xshift` of 0 and a missing one are the same).
function _lt_update_annotation!(plan, name::AbstractString, updates::AbstractDict{Symbol})
	existing = plan.annotations === nothing ? get(plan.layout.fields, :annotations, nothing) : plan.annotations
	existing isa AbstractVector || return nothing
	index = findfirst(item -> _cmn_item_name(item) == name, existing)
	index === nothing && return nothing
	return _lt_update_annotation_at!(plan, index, updates)
end

# `_lt_update_annotation!` for the annotation at `index`.
function _lt_update_annotation_at!(plan, index::Integer, updates::AbstractDict{Symbol})
	existing = plan.annotations === nothing ? get(plan.layout.fields, :annotations, nothing) : plan.annotations
	entry = _symbol_dict(existing[index])
	changed = false
	for (key, value) in updates
		current = get(entry, key, nothing)
		if value isa Real
			have = _lt_real(current)
			if key === :xshift && value == 0
				# No shift is written as none (as `title!`/`panel_labels!` do).
				current === nothing && continue
				delete!(entry, :xshift)
				changed = true
				continue
			end
			(have !== nothing && isapprox(have, value; atol = 1e-9)) && continue
		else
			isequal(current, value) && continue
		end
		entry[key] = value
		changed = true
	end
	changed || return nothing
	anns = _room_annotations!(plan)
	anns[index] = attr(; entry...)
	return nothing
end

# Width (px) of an annotation's text box (`_text_extent` plus the frame).
function _lt_annotation_width(plan, item)
	text = _cmn_mapping_get(item, :text)
	(text isa AbstractString && !isempty(strip(text))) || return 0.0
	return _text_extent(text, _lt_font(plan, item))[1] + _TEXT_ANNOTATION_FRAME
end

# `xanchor` / `xshift` of an outside top panel label at the `left` (else
# right) corner of `span` on the title line: at the corner, inside the
# cell's x span; beside the corner, outside the span and clear of the panel
# title (`_text_panel_label_xplacement`), when the title is aligned to that
# corner or, at the final size, would reach the label (a centred title in
# a narrow cell) and the title line has room beside the corner for it: up to
# `band` (px from the left of the plot width: the figure edges by default,
# else `_lt_title_band`, half way to the neighbouring cell on that line).
# Beside a centred title wider than the span, the label clears the title's
# end.
function _lt_label_xplacement(plan, label, title, left::Bool, span;
		band::Tuple{Float64, Float64} = _lt_page_band(plan))
	corner = (left ? "left" : "right", 0.0)
	title === nothing && return corner
	beside = (left ? "right" : "left", left ? -Float64(_TEXT_PANEL_GAP) : Float64(_TEXT_PANEL_GAP))
	xanchor = something(_fin_string(_cmn_mapping_get(title, :xanchor)), "auto")
	xanchor == (left ? "left" : "right") && return beside
	Wp = plan.Wp
	lo, hi = span[1] * Wp, span[2] * Wp
	tw = _lt_annotation_width(plan, title)
	lw = _lt_annotation_width(plan, label)
	dx = something(_lt_real(_cmn_mapping_get(title, :xshift, 0)), 0.0)
	anchor = _lt_anchor_x(xanchor, (lo, hi)) + dx
	t_lo, t_hi = xanchor == "left" ? (anchor, anchor + tw) :
		xanchor == "right" ? (anchor - tw, anchor) : (anchor - tw / 2, anchor + tw / 2)
	reach = left ? t_lo < lo + lw + _TEXT_PANEL_GAP : t_hi > hi - lw - _TEXT_PANEL_GAP
	reach || return corner
	over = left ? max(lo - t_lo, 0.0) : max(t_hi - hi, 0.0)
	room = left ? lo - band[1] : band[2] - hi
	room >= lw + _TEXT_PANEL_GAP + over || return corner
	return (beside[1], left ? beside[2] - over : beside[2] + over)
end

# ── Panel titles wider than their room (layout-fuzz-07) ─────────────────────
#
# A panel title (`title!(…; row, col)`, `subplot_titles`) is drawn on its
# cell's title line, between the cell's neighbours on that line and the
# figure edges, clear of the outside panel labels at the cell's top corners.
# One wider than that is broken between words when the figure is finalized
# (as an axis title longer than the figure, `_fin_wrap_axis_titles!`); the
# line's room grows with its lines. Which breaks are ours is recorded in
# `layout.meta` (`_LT_WRAP_RECORD_KEY`: annotation name => [title as
# written, title as wrapped]): every plan starts from the title as written
# while the annotation still shows our wrap, so a title that fits again (a
# larger export) is joined again, and a title the user changed is theirs.
# A math title is broken between the words of its text runs, into the rows of a
# MathJax array (`_fin_wrap_math_title`).
const _LT_WRAP_RECORD_KEY = Symbol("plotlysupply:title_wrap")

# The wrap record of `layout`: annotation name => (as written, as wrapped).
function _lt_wrap_record(layout::Layout)
	raw = _fin_meta_get(layout, _LT_WRAP_RECORD_KEY)
	out = Dict{String, Tuple{String, String}}()
	(raw isa AbstractDict || raw isa PlotlyBase.PlotlyAttribute) || return out
	for (k, v) in (raw isa PlotlyBase.PlotlyAttribute ? raw.fields : raw)
		(v isa AbstractVector && length(v) == 2 && all(x -> x isa AbstractString, v)) || continue
		out[String(k)] = (String(v[1]), String(v[2]))
	end
	return out
end

# The annotations the providers read: the plan's (with the updates of this
# pass: wrapped titles) once it has its own, else the layout's.
_lt_items(plan) = plan.annotations === nothing ? get(plan.layout.fields, :annotations, nothing) : plan.annotations

# The grid row of each cell of `cells` (`_lt_cell_areas`; a cell spanning
# rows: its top row): the cells of a row share a title line, an
# equal-aspect cell fitted lower than its row too (its title is drawn lower,
# reaching the line of its neighbours' titles).
function _lt_cell_rows(cells)
	rows = Dict{Symbol, Int}()
	for ((r, _), key) in cells
		rows[key] = min(get(rows, key, r), r)
	end
	return rows
end

# Px span (from the left of the plot width `plan.Wp`) of the page.
_lt_page_band(plan) = (-Float64(plan.margins.l), plan.Wp + Float64(plan.margins.r))

# Px span (from the left of the plot width `plan.Wp`) the title line of area
# `key` may use: from half way to the nearest grid cell on its left on the
# same title line (`_lt_cell_rows`; the figure's left edge when there is
# none) to half way to the nearest one on its right (the figure's right
# edge). `cells` as `_lt_cell_areas`.
function _lt_title_band(plan, key::Symbol, cells = _lt_cell_areas(plan))
	(lo, hi), _ = plan.areas[key].current
	rows = _lt_cell_rows(cells)
	row = get(rows, key, 0)
	left, right = _lt_page_band(plan)
	for other in values(cells)
		other === key && continue
		(olo, ohi), _ = plan.areas[other].current
		rows[other] == row || continue
		ohi <= lo + _LT_EDGE_TOL && (left = max(left, (ohi + lo) / 2 * plan.Wp))
		olo >= hi - _LT_EDGE_TOL && (right = min(right, (olo + hi) / 2 * plan.Wp))
	end
	return (left, right)
end

# Width (px) of the widest box a panel title anchored at `xanchor` (+
# `xshift` px) on the span `span` (paper) may have on its line: within
# `band` (`_lt_title_wrap_band`), and clear of the outside top labels at the
# corners (`labels`: (left, width px) each) wherever they go
# (`_lt_label_xplacement`, within `label_band`, `_lt_title_band`): beside the
# corner when that band has room for them there, else at the corner. A
# title aligned to a corner pushes the label of that corner beside it, so
# that side does not limit it.
function _lt_title_room(plan, xanchor::AbstractString, xshift::Float64, span, band, labels; label_band = band)
	lo, hi = span[1] * plan.Wp, span[2] * plan.Wp
	low, high = band
	for (left, lw) in labels
		if left && xanchor != "left"
			low = lo - label_band[1] >= lw + _TEXT_PANEL_GAP ? label_band[1] + lw + _TEXT_PANEL_GAP : lo + lw + _TEXT_PANEL_GAP
		elseif !left && xanchor != "right"
			high = label_band[2] - hi >= lw + _TEXT_PANEL_GAP ? label_band[2] - lw - _TEXT_PANEL_GAP : hi - lw - _TEXT_PANEL_GAP
		end
	end
	anchor = _lt_anchor_x(xanchor, (lo, hi)) + xshift
	xanchor == "left" && return high - anchor
	xanchor == "right" && return anchor - low
	return 2 * min(anchor - low, high - anchor)
end

# `words` filled greedily into lines at most `width` px wide (`measure`); a
# longer word keeps a line of its own.
function _lt_fill_lines(words, measure, width::Float64)
	lines = String[]
	current = ""
	for word in words
		candidate = isempty(current) ? String(word) : current * " " * word
		if isempty(current) || measure(candidate) <= width
			current = candidate
		else
			push!(lines, current)
			current = String(word)
		end
	end
	isempty(current) || push!(lines, current)
	return lines
end

# `text` (no math) with every line (the
# user's breaks kept as written) broken between words into lines whose
# width at `font` px in `family` (`_text_drawn_extent`; `bold`: as bold, the
# wider) is at most `width` px; a longer word keeps a line of its own. The lines are balanced: as few as
# filling them greedily gives, each as short as that count allows (the
# narrowest fill width with that count, to `_LT_WRAP_BALANCE_PX`), so a
# title does not end in one short word ("A rather long panel" / "title for
# a cell", not "A rather long panel title for a" / "cell").
const _LT_WRAP_BALANCE_PX = 0.5
function _lt_wrap_title_text(text::AbstractString, font::Float64, width::Float64, bold::Bool;
	family::Union{Nothing, AbstractString} = nothing)
	measure(line) = _text_drawn_extent(line, font; family = family, bold = bold)[1]
	out = IOBuffer()
	start = 1
	wrap(line) = begin
		measure(line) <= width && return String(line)
		words = _fin_title_words(line)
		lines = _lt_fill_lines(words, measure, width)
		length(lines) <= 1 && return join(lines, _FIN_WRAP_BREAK)
		# The widest word fills a line at any width; below it the count
		# cannot drop. Bisect the narrowest width keeping the greedy count.
		lo = maximum(measure, words)
		hi = width
		count = length(lines)
		while hi - lo > _LT_WRAP_BALANCE_PX
			mid = (lo + hi) / 2
			trial = _lt_fill_lines(words, measure, mid)
			length(trial) <= count ? (hi = mid; lines = trial) : (lo = mid)
		end
		return join(lines, _FIN_WRAP_BREAK)
	end
	for m in eachmatch(_FIN_LINE_BREAK, text)
		print(out, wrap(SubString(text, start, prevind(text, m.offset))), m.match)
		start = m.offset + ncodeunits(m.match)
	end
	print(out, wrap(SubString(text, start)))
	return String(take!(out))
end

# The x span (paper) a panel title of area `a` is placed on: its plot box
# (an equal-aspect cell's as fitted, `_lt_fitted_box`).
_lt_title_span(plan, a) = a.aspect ? _lt_fitted_box(plan, a)[1] : a.current[1]

# The CSS family list annotation `item` is drawn in: its own, else the
# figure's (`layout.font.family`), else the style's in scope.
function _lt_item_family(plan, item)
	for font in (_cmn_mapping_get(item, :font), get(plan.layout.fields, :font, nothing))
		family = font === nothing ? nothing : _cmn_mapping_get(font, :family)
		(family isa AbstractString && !isempty(strip(family))) && return String(family)
	end
	return _text_scope_family()
end

# Breaks every panel and column title of the plan wider than its room on its
# line (`_lt_title_room`; the title measured in the family it is drawn in as far
# as the tables tell, `_text_drawn_extent`: a conservative width would break
# titles that fit) into lines, or joins one we broke that fits again, in
# the plan's annotations (measured by the requests and placed by the place
# phase of this plan). Once per plan; returns the wrap record as read and as
# it is now (written to `layout.meta` by the place phase).
function _lt_wrap_panel_titles!(plan)
	memo = _lt_plan_memo(plan)
	cached = get(memo, :title_wrap, nothing)
	cached === nothing || return cached
	record = _lt_wrap_record(plan.layout)
	result = (record, Dict{String, Tuple{String, String}}())
	memo[:title_wrap] = result
	items = _lt_items(plan)
	items isa AbstractVector || return result
	cells = _lt_cell_areas(plan)
	single = plan.layout.subplots.rows * plan.layout.subplots.cols == 1
	found = _lt_titles(plan)
	titles = Tuple{String, Any, _LtTitle}[]
	labels = Dict{Symbol, Vector{Tuple{Bool, Float64}}}()
	for item in items
		name = _cmn_item_name(item)
		name isa AbstractString || continue
		if haskey(found, name)
			push!(titles, (String(name), item, found[name]))
			continue
		end
		m = match(_LT_LABEL_NAME, name)
		m === nothing && continue
		key = get(cells, (parse(Int, m.captures[1]), parse(Int, m.captures[2])), nothing)
		key === nothing && continue
		role = _lt_annotation_role(item, :label, _lt_ref_boxes(plan, plan.areas[key], single))
		(role !== nothing && role.role === :line) || continue
		push!(get!(Vector{Tuple{Bool, Float64}}, labels, key), (role.left, _lt_annotation_width(plan, item)))
	end
	# The titles as written (`plain`; `text`: as the annotation shows it),
	# measured in the family they are drawn in: `box` (left, right) px and
	# width `w` of the box as written; `breakable`: plain text on its line,
	# ours to break; `span` (paper) the x span it is placed on.
	written = NamedTuple[]
	for (name, item, title) in titles
		key = title.area
		text = _cmn_mapping_get(item, :text)
		text isa AbstractString || continue
		rec = get(record, name, nothing)
		plain = rec !== nothing && text == rec[2] ? rec[1] : String(text)
		role = _lt_annotation_role(item, :title, _lt_ref_boxes(plan, plan.areas[key], single); part = title.part)
		breakable = role !== nothing && (!occursin('$', plain) || _fin_math_title_words(plain) !== nothing)
		font = _lt_font(plan, item)
		family = _lt_item_family(plan, item)
		xanchor = something(_fin_string(_cmn_mapping_get(item, :xanchor)), "auto")
		xshift = something(_lt_real(_cmn_mapping_get(item, :xshift, 0)), 0.0)
		bold = occursin(r"<b>"i, plain)
		span = _lt_title_span(plan, plan.areas[key])
		title.part && role !== nothing && (span = (_lt_title_x(item, title, span), _lt_title_x(item, title, span)))
		anchor = _lt_anchor_x(xanchor, span .* plan.Wp) + xshift
		w = _text_drawn_extent(plain, font; family = family, bold = bold)[1] + _TEXT_ANNOTATION_FRAME
		box = xanchor == "left" ? (anchor, anchor + w) : xanchor == "right" ? (anchor - w, anchor) : (anchor - w / 2, anchor + w / 2)
		push!(written, (; name, key, text, plain, breakable, font, family, xanchor, xshift, bold, span, box, w,
			above = title.above, part = title.part))
	end
	# The titles on each of the two lines: area => (left, right) px of its
	# title (of all of them over a cell that spans columns).
	boxes = (Dict{Symbol, NTuple{2, Float64}}(), Dict{Symbol, NTuple{2, Float64}}())
	for t in written
		line = boxes[1 + t.above]
		(lo, hi) = get(line, t.key, t.box)
		line[t.key] = (min(lo, t.box[1]), max(hi, t.box[2]))
	end
	for t in written
		wrapped = t.plain
		if t.breakable
			beside = t.above ? empty(labels) : labels    # the labels on its line
			band = _lt_title_wrap_band(plan, t.key, cells, boxes[1 + t.above], beside)
			if t.part
				# half way to the titles of the columns next to it over the cell
				for other in written
					(other.part && other.key === t.key && other.name != t.name) || continue
					half = (t.span[1] + other.span[1]) / 2 * plan.Wp
					band = other.span[1] < t.span[1] ? (max(band[1], half), band[2]) : (band[1], min(band[2], half))
				end
			end
			room = _lt_title_room(plan, t.xanchor, t.xshift, t.span, band, get(beside, t.key, ());
				label_band = _lt_title_band(plan, t.key, cells))
			if t.w > room + 1e-9
				wide = room - _TEXT_ANNOTATION_FRAME
				wrapped = occursin('$', t.plain) ? _fin_wrap_math_title(t.plain, wide, t.font) :
					_lt_wrap_title_text(t.plain, t.font, wide, t.bold; family = t.family)
			end
		end
		wrapped == t.plain || (result[2][t.name] = (t.plain, wrapped))
		wrapped == t.text || _lt_update_annotation!(plan, t.name, Dict{Symbol, Any}(:text => wrapped))
	end
	_lt_wrap_row_titles!(plan, items, cells, record, result[2])
	return result
end

# Row titles (`subplots(...; row_titles)`), written along the right side of their rows:
# each is broken like a panel title where it is longer than the page or reaches past the
# middle of the gap to the next row's.
function _lt_wrap_row_titles!(plan, items, cells, record, wraps)
	found = NamedTuple[]
	for item in items
		name = _cmn_item_name(item)
		name isa AbstractString || continue
		m = match(_LT_ROW_TITLE_NAME, name)
		m === nothing && continue
		key = get(cells, (parse(Int, m.captures[1]), parse(Int, m.captures[2])), nothing)
		(key === nothing || !_lt_row_title_ours(item)) && continue
		text = _cmn_mapping_get(item, :text)
		y = _lt_real(_cmn_mapping_get(item, :y))
		(text isa AbstractString && !isempty(strip(text)) && y !== nothing) || continue
		push!(found, (; name = String(name), item, text = String(text), y, box = plan.areas[key].current[2]))
	end
	for t in found
		rec = get(record, t.name, nothing)
		plain = rec !== nothing && t.text == rec[2] ? rec[1] : t.text
		low, high = -Float64(plan.margins.b), plan.Hp + Float64(plan.margins.t) - _text_title_band(plan.p)
		for other in found
			other.name == t.name && continue
			# half way between two rows, or between two titles of one tall cell
			if other.y < t.y
				at = other.box == t.box ? (other.y + t.y) / 2 : (other.box[2] + t.box[1]) / 2
				low = max(low, at * plan.Hp)
			elseif other.y > t.y
				at = other.box == t.box ? (other.y + t.y) / 2 : (other.box[1] + t.box[2]) / 2
				high = min(high, at * plan.Hp)
			end
		end
		room = 2 * min(t.y * plan.Hp - low, high - t.y * plan.Hp) - _TEXT_ANNOTATION_FRAME
		wrapped = _lt_wrap_to(plain, room, _lt_font(plan, t.item), _lt_item_family(plan, t.item))
		wrapped == plain || (wraps[t.name] = (plain, wrapped))
		wrapped == t.text || _lt_update_annotation!(plan, t.name, Dict{Symbol, Any}(:text => wrapped))
		over = _text_drawn_extent(wrapped, _lt_font(plan, t.item); family = _lt_item_family(plan, t.item))[1] - room
		memo = _lt_plan_memo(plan)
		memo[:long_row_titles] = max(get(memo, :long_row_titles, 0.0), over - _TEXT_ANNOTATION_FRAME)
	end
	return nothing
end

# `text` broken between words into lines of at most `room` px at `font` px, or as it is
# when it fits (or is math that cannot break).
function _lt_wrap_to(text::AbstractString, room::Float64, font::Float64, family)
	if occursin('$', text)
		return _text_extent(text, font)[1] * _FIN_WRAP_WIDTH_SHARE > room ? _fin_wrap_math_title(text, room, font) : String(text)
	end
	bold = occursin(r"<b>"i, text)
	return _text_drawn_extent(text, font; family = family, bold = bold)[1] > room ?
		_lt_wrap_title_text(text, font, room, bold; family = family) : String(text)
end

# The px span (as `_lt_title_band`) a panel title of area `key` may be
# broken to fit: `_lt_title_band`, widened on a side with a neighbouring cell
# on the title line whose own title and outside top label stay in their half
# of the gap between the two cells: up to that title's box as written
# (`boxes`: area => (left, right) px, `_lt_wrap_panel_titles!`), that label
# (`labels`, as `_lt_wrap_panel_titles!`; taken beside its corner, as
# `_lt_label_xplacement` places it) and the neighbour's plot span less
# `_TEXT_PANEL_GAP` (the boxes may touch: each holds plotly's frame around
# its text, `_TEXT_ANNOTATION_FRAME`). A title as wide as its cell
# reaching into an empty gap stays whole (recreate_topo_phase; the room the
# solve gives the title line keeps it clear of the neighbour's top y tick
# label); a neighbour reaching past half way is broken to its half itself,
# which bounds it.
function _lt_title_wrap_band(plan, key::Symbol, cells, boxes, labels)
	left, right = _lt_title_band(plan, key, cells)
	(lo, hi), _ = plan.areas[key].current
	rows = _lt_cell_rows(cells)
	row = get(rows, key, 0)
	for other in values(cells)
		other === key && continue
		(olo, ohi), _ = plan.areas[other].current
		rows[other] == row || continue
		box = get(boxes, other, nothing)
		ospan = _lt_title_span(plan, plan.areas[other])
		if olo >= hi - _LT_EDGE_TOL
			# on the right: up to its leftmost drawn box, at most its plot
			# span less the gap
			half = (olo + hi) / 2 * plan.Wp
			limit = ospan[1] * plan.Wp - _TEXT_PANEL_GAP
			box === nothing || (limit = min(limit, box[1]))
			for (l, lw) in get(labels, other, ())
				l && (limit = min(limit, ospan[1] * plan.Wp - _TEXT_PANEL_GAP - lw))
			end
			limit > half && right == half && (right = limit)
		elseif ohi <= lo + _LT_EDGE_TOL
			half = (ohi + lo) / 2 * plan.Wp
			limit = ospan[2] * plan.Wp + _TEXT_PANEL_GAP
			box === nothing || (limit = max(limit, box[2]))
			for (l, lw) in get(labels, other, ())
				l || (limit = max(limit, ospan[2] * plan.Wp + _TEXT_PANEL_GAP + lw))
			end
			limit < half && left == half && (left = limit)
		end
	end
	# before a figure legend beside the grid that reaches the title's line
	line = plan.areas[key].current[2][2] * plan.Hp
	legend = _fin_outside_legend_left(plan.p, plan.Wp, plan.Hp, (line, line + 2 * plan.font * _FIN_LINE_EM))
	return (left, legend > hi * plan.Wp ? min(right, legend - _TEXT_PANEL_GAP) : right)
end

# ── The figure title wider than the page (layout-fuzz-r2-15) ─────────────────
#
# A figure title (`title!(fig, text)`, a constructor `title`) at our place
# (plotly's automatic height, or pinned to the top, `_lt_title_pin`) wider
# than the page around its anchor was cut at both page edges. It is broken
# between words like a panel title (`_lt_wrap_title_text`, measured in the
# family it is drawn in) to the room the page leaves around its anchor, less
# `_TEXT_PANEL_GAP` at each page edge, and the break is recorded under
# `_LT_FIGURE_TITLE_WRAP_NAME` in the wrap record (`_LT_WRAP_RECORD_KEY`), so
# a title that fits again (a wider export) is joined again and a title the
# user changed is theirs. A math title is broken into a MathJax array of
# rows.
const _LT_FIGURE_TITLE_WRAP_NAME = "plotlysupply:figure_title"

# The figure title of the plan (`_text_title_dict`) with its text as the
# figure draws it: broken to the page when it is wider; `nothing` without a
# title. Memoized per plan; records `(as written, as wrapped)` in the memo.
function _lt_title_dict(plan)
	memo = _lt_plan_memo(plan)
	haskey(memo, :figure_title) && return memo[:figure_title]
	d = _text_title_dict(plan.p)
	memo[:figure_title] = d
	d === nothing && return d
	text = String(d[:text])
	rec = get(_lt_wrap_record(plan.layout), _LT_FIGURE_TITLE_WRAP_NAME, nothing)
	plain = rec !== nothing && text == rec[2] ? rec[1] : text
	wrapped = plain
	room = _lt_figure_title_room(plan, d)
	if room !== nothing && occursin(r"\$[^$]*\$", plain)
		# A math title (mathtext writes a title with `$...$` as one MathJax
		# expression) is broken between its words into the centred MathJax
		# array the axis titles use (`_fin_wrap_math_title`): a title with
		# inline math was cut at both page edges (layout-fuzz-r2-15 reverify:
		# drawn over [-34, 281] px on a 240 px :ieee page).
		font = _legend_title_font_size(plan.p, d)
		_text_extent(plain, font)[1] * _FIN_WRAP_WIDTH_SHARE > room + 1e-9 &&
			(wrapped = _fin_wrap_math_title(plain, room, font))
	elseif room !== nothing && !occursin('$', plain)
		font = _legend_title_font_size(plan.p, d)
		family = _lt_item_family(plan, d)
		bold = occursin(r"<b>"i, plain)
		_text_drawn_extent(plain, font; family = family, bold = bold)[1] > room + 1e-9 &&
			(wrapped = _lt_wrap_title_text(plain, font, room, bold; family = family))
	end
	memo[:figure_title_wrap] = (plain, wrapped)
	wrapped == text && return d
	out = copy(d)
	out[:text] = wrapped
	memo[:figure_title] = out
	return out
end

# Px of page width figure title `d` may take around its anchor; `nothing`
# for a title the user placed (`_lt_title_pin`: another height, anchor or
# reference) or at an anchor this does not read.
function _lt_figure_title_room(plan, d)
	y = get(d, :y, "auto")
	if !(y === nothing || y == "auto")
		(_legend_real(y) == 1 && get(d, :yanchor, nothing) == "top" &&
			get(d, :yref, "container") == "container") || return nothing
	end
	x = _lt_real(get(d, :x, 0.5))
	x === nothing && return nothing
	xref = something(_fin_string(get(d, :xref, nothing)), "container")
	xref in ("paper", "container") || return nothing
	W = plan.W
	ml = _fin_isfinite_real(plan.margins.l) ? Float64(plan.margins.l) : 0.0
	anchor = xref == "paper" ? ml + x * plan.Wp : x * W
	xanchor = something(_fin_string(get(d, :xanchor, nothing)), "auto")
	xanchor == "auto" && (xanchor = x < 1 / 3 ? "left" : x > 2 / 3 ? "right" : "center")
	pad = _symbol_dict(get(d, :pad, nothing))
	gap = Float64(_TEXT_PANEL_GAP)
	room = if xanchor == "left"
		W - (anchor + something(_legend_real(get(pad, :l, nothing)), 0.0)) - gap
	elseif xanchor == "right"
		anchor - something(_legend_real(get(pad, :r, nothing)), 0.0) - gap
	elseif xanchor == "center"
		2 * (min(anchor, W - anchor) - gap)
	else
		return nothing
	end
	return room > 0 ? room : nothing
end

# Writes the figure title's text as `_lt_title_dict` breaks (or joins) it.
function _lt_place_figure_title_text!(plan)
	d = _lt_title_dict(plan)
	d === nothing && return nothing
	title = get(plan.layout.fields, :title, nothing)
	current = title isa AbstractString ? String(title) : _cmn_mapping_get(title, :text)
	current == d[:text] && return nothing
	if title isa AbstractString
		_room_relayout!(plan, :title, d[:text])
	else
		_room_relayout!(plan, :title_text, d[:text])
	end
	return nothing
end

# Writes the wrap record of `_lt_wrap_panel_titles!` to `layout.meta` when it
# changed (place phase). Returns whether it wrote.
function _lt_write_wrap_record!(plan)
	record, panels = _lt_wrap_panel_titles!(plan)
	now = panels
	figure = get(_lt_plan_memo(plan), :figure_title_wrap, nothing)
	if figure !== nothing && figure[1] != figure[2]
		now = copy(panels)
		now[_LT_FIGURE_TITLE_WRAP_NAME] = figure
	end
	now == record && return false
	value = isempty(now) ? nothing : Dict{Any, Any}(Symbol(k) => Any[v[1], v[2]] for (k, v) in now)
	return _fin_meta_set!(plan.layout, _LT_WRAP_RECORD_KEY, value)
end

# Px a decoration spanning `lo`..`hi` (px from the left of the plot width
# `plan.Wp`) right above area `a` keeps between its bottom and the plot
# area's top, so that it clears the top tick label of a y axis on a side it
# reaches past (at the current domain); 0 when it stays over the plot area
# or that side has no tick labels.
function _lt_tick_clearance(plan, a, lo::Float64, hi::Float64)
	span = (a.current[1][1] * plan.Wp, a.current[1][2] * plan.Wp)
	need = 0.0
	for (side, past) in ((:left, lo < span[1] - 0.5), (:right, hi > span[2] + 0.5))
		(past && a.own[side] > 0) || continue
		font = _lt_y_tick_font(plan, a, side)
		font > 0 && (need = max(need, _FIN_LABEL_ABOVE_EM * font + 1))
		text = _lt_offset_text(plan, a, side)
		text === nothing && continue
		near = side === :left ? span[1] - lo : hi - span[2]
		far = side === :left ? span[1] - hi : lo - span[2]
		near > 0 && far < text.width && (need = max(need, text.top + 1))
	end
	return need
end

# The "×10^k" above the y axis on `side` of area `a` (`yticks!(…; offset)`): its
# width and the height of its top above the plot area (px); `nothing` without one.
function _lt_offset_text(plan, a, side::Symbol)
	items = _lt_items(plan)
	items isa AbstractVector || return nothing
	for item in items
		name = _cmn_item_name(item)
		(name isa AbstractString && startswith(name, _AXES_OFFSET_NAME * ":y")) || continue
		(_cmn_mapping_get(item, :visible) !== false && _fin_string(_cmn_mapping_get(item, :yanchor)) == "bottom") || continue
		_fin_string(_cmn_mapping_get(item, :xanchor)) == (side === :left ? "right" : "left") || continue
		ykey = _fin_axis_key(name[(length(_AXES_OFFSET_NAME) + 2):end])
		ykey === nothing && continue
		over = _fin_axis_key(_fin_string(_cmn_mapping_get(get(plan.layout.fields, ykey, nothing), :overlaying)))
		(a.ykey === ykey || (over !== nothing && a.ykey === over)) || continue
		shift = something(_lt_real(_cmn_mapping_get(item, :yshift, 0)), 0.0)
		return (width = _lt_annotation_width(plan, item), top = shift + _fin_math_title_depth(item, plan.font))
	end
	return nothing
end

# `_lt_tick_clearance` of the legend `id` (layout entry `d`) above area `a`,
# from its estimated width and `x`/`xanchor` (`"auto"`: plotly.js anchors
# left up to x = 1/3, right from 2/3, centred between).
function _lt_legend_tick_clearance(plan, a, id::String, d::AbstractDict)
	size = _lt_box_size(plan, id)
	x = _lt_real(get(d, :x, nothing))
	(size === nothing || x === nothing) && return 0.0
	w = Float64(size[1])
	px = get(d, :xref, "paper") == "container" ? x * plan.W - plan.margins.l : x * plan.Wp
	xanchor = string(get(d, :xanchor, "auto"))
	xanchor == "auto" && (xanchor = x <= 1 / 3 ? "left" : x >= 2 / 3 ? "right" : "center")
	lo = xanchor == "left" ? px : xanchor == "right" ? px - w : px - w / 2
	return _lt_tick_clearance(plan, a, lo, lo + w)
end

# Px the title line of area `key` rises (added to the `raise` of every
# entry) so that a title or label reaching past the plot area's x span (a
# label beside its title, a centred title wider than the cell) clears the
# top tick label there (`_lt_tick_clearance`). `entries` are
# (name, left, raise) and `expected` is the line's slot offset.
function _lt_line_lift(plan, items, key::Symbol, entries, expected::Float64)
	a = plan.areas[key]
	span = a.current[1]
	lo, hi = span[1] * plan.Wp, span[2] * plan.Wp
	titles = _lt_titles(plan)
	title = _lt_line_title(titles, items, entries)
	lift = 0.0
	for (name, left, raise) in entries
		item = _lt_find_annotation(items, name)
		item === nothing && continue
		w = _lt_annotation_width(plan, item)
		if haskey(titles, name)
			xanchor = something(_fin_string(_cmn_mapping_get(item, :xanchor)), "auto")
			x = _lt_title_x(item, titles[name], span) * plan.Wp + something(_lt_real(_cmn_mapping_get(item, :xshift, 0)), 0.0)
		else
			xanchor, xshift = _lt_label_xplacement(plan, item, title, left, span; band = _lt_title_band(plan, key))
			x = (left ? lo : hi) + xshift
		end
		extent = xanchor == "left" ? (x, x + w) : xanchor == "right" ? (x - w, x) : (x - w / 2, x + w / 2)
		lift = max(lift, _lt_tick_clearance(plan, a, extent[1], extent[2]) - (expected + raise))
	end
	return lift
end

# The title on a line (`entries`: its name first in each) that the labels at
# the corners of the line keep clear of; `nothing` when it has none.
function _lt_line_title(titles, items, entries)
	index = findfirst(entry -> haskey(titles, entry[1]), entries)
	return index === nothing ? nothing : _lt_find_annotation(items, entries[index][1])
end

# Largest tick font (px) of the y axes of area `a` showing tick labels on
# `side` (its own and those overlaying it); 0 when none do.
function _lt_y_tick_font(plan, a, side::Symbol)
	a.ykey === nothing && return 0.0
	yref = _fin_axis_ref(a.ykey)
	size = 0.0
	for (key, axis) in plan.layout.fields
		(_fin_is_axis_key(key) && String(key)[1] == 'y') || continue
		(key === a.ykey || _fin_string(_cmn_mapping_get(axis, :overlaying)) == yref) || continue
		_cmn_mapping_get(axis, :visible) === false && continue
		_cmn_mapping_get(axis, :showticklabels) === false && continue
		something(_fin_string(_cmn_mapping_get(axis, :side)), "left") == String(side) || continue
		size = max(size, _fin_mapping_font_size(axis, :tickfont, plan.font))
	end
	return size
end

# The baseline of annotation `item` above the bottom of its box, in paper
# fractions of the plot height.
_lt_paper_depth(plan, item) = _text_baseline_depth(_cmn_mapping_get(item, :text), _lt_font(plan, item)) / plan.Hp

# The baseline (paper y) the column titles over each grid row share: the
# highest one their slots give (an equal-aspect cell is fitted lower than its
# neighbours, and its column title stays in line with theirs).
function _lt_column_baselines(plan, decorations, items, titles)
	out = Dict{Int, Float64}()
	for d in decorations
		d.role === :line || continue
		slot = _room_slot(plan, _LT_OWNER, d.key)
		slot === nothing && continue
		for (name, _, raise) in d.data
			t = get(titles, name, nothing)
			(t !== nothing && t.column) || continue
			y = _lt_outside(plan, slot.edge, slot.offset - _ROOM_GAP - _lt_line_blank(plan, plan.areas[d.area], :final) + raise, :top) +
				_lt_paper_depth(plan, _lt_find_annotation(items, name))
			out[t.row] = max(get(out, t.row, -Inf), y)
		end
	end
	return out
end

function _room_place!(plan, ::Val{:legend_titles})
	single = plan.layout.subplots.rows * plan.layout.subplots.cols == 1
	decorations = _lt_decorations(plan)
	items = _lt_items(plan)
	_lt_place_figure_title_text!(plan)
	_lt_write_wrap_record!(plan) && (plan.wrote = true)
	_lt_release_user_placed!(plan) && (plan.wrote = true)
	# A title the user removed (`""`, also with `relayout!`) leaves no pin
	# record behind; the top margin raised for its band is given back by
	# `_room_settle_margins!` (sm2-05).
	_text_title_dict(plan.p) === nothing && _text_drop_title_shift!(plan.p) && (plan.wrote = true)
	cells = _lt_cell_areas(plan)
	titles = _lt_titles(plan)
	baselines = _lt_column_baselines(plan, decorations, items, titles)
	for d in decorations
		if d.role === :line
			slot = _room_slot(plan, _LT_OWNER, d.key)
			slot === nothing && continue
			fx = slot.domain_x
			offset = slot.offset - _ROOM_GAP - _lt_line_blank(plan, plan.areas[d.area], :final)
			# Annotations keep their own `yshift` (the `_TEXT_PANEL_GAP` gap and
			# any user offset): the slot offset beyond that gap, and the raise
			# that puts them on the row's baseline, go into `y`.
			title = _lt_line_title(titles, items, d.data)
			for (name, left, raise) in d.data
				item = _lt_find_annotation(items, name)
				item === nothing && continue
				y = _lt_outside(plan, slot.edge, offset + raise, :top)
				if haskey(titles, name)
					t = titles[name]
					t.column && (y = round(baselines[t.row] - _lt_paper_depth(plan, item); digits = 6))
					_lt_update_annotation!(plan, name,
						Dict{Symbol, Any}(:x => round(_lt_title_x(item, t, fx); digits = 9), :y => y))
				else
					xanchor, xshift = _lt_label_xplacement(plan, item, title, left, fx;
						band = _lt_title_band(plan, d.area, cells))
					_lt_update_annotation!(plan, name, Dict{Symbol, Any}(:x => round(left ? fx[1] : fx[2]; digits = 9),
						:y => y, :xanchor => xanchor, :xshift => xshift))
				end
			end
		elseif d.role === :below_label
			slot = _room_slot(plan, _LT_OWNER, d.key)
			slot === nothing && continue
			y = _lt_outside(plan, slot.edge, slot.offset - _ROOM_GAP, :bottom)
			x = d.data ? slot.domain_x[1] : slot.domain_x[2]
			_lt_update_annotation!(plan, d.id, Dict{Symbol, Any}(:x => round(x; digits = 9), :y => y))
		elseif d.role === :inside_top || d.role === :inside_bottom
			box = _lt_final_box(plan.areas[d.area])
			x = d.data ? box[1][1] : box[1][2]
			y = d.role === :inside_top ? box[2][2] : box[2][1]
			_lt_update_annotation!(plan, d.id, Dict{Symbol, Any}(:x => round(x; digits = 9), :y => round(y; digits = 9)))
		elseif d.role === :cell_legend
			slot = _room_slot(plan, _LT_OWNER, d.key)
			slot === nothing && continue
			_lt_follow_rule!(plan, d) && continue
			_lt_place_cell_legend!(plan, d, slot)
		elseif d.role === :inside_legend
			_lt_follow_rule!(plan, d) && continue
			a = plan.areas[d.area]
			box = _lt_final_box(a)
			want = _lt_inside_placement(plan, d.id, d.data, box)
			place = (round(Float64(want[:x]); digits = 6), round(Float64(want[:y]); digits = 6))
			owned = single ? _scat_legend_recorded(plan.p) : nothing
			_room_relayout!(plan, Symbol(d.id, :_x), place[1])
			_room_relayout!(plan, Symbol(d.id, :_y), place[2])
			# The rule's record of a single figure's legend goes with it.
			queued(k) = (key = Symbol(d.id, :_, k); get(() -> _room_current(plan.layout, key), plan.updates, key))
			owned === nothing || (plan.wrote |= _lt_set_record!(plan, _LEGEND_AXES_PLACEMENT_KEY,
				Any[map(queued, _LEGEND_AXES_PLACEMENT_FIELDS)..., String(owned)]))
		elseif d.role === :empty_outside_legend
			box = _lt_final_box(plan.areas[d.area])
			# Unrounded: the value `subplot_legends!` computes for the
			# finalized domain, so repeating the call writes the same.
			want = _legend_placement(d.data, box[1], box[2], _lt_legend_inset(plan); figure = false)
			_room_relayout!(plan, Symbol(d.id, :_x), Float64(want[:x]))
			_room_relayout!(plan, Symbol(d.id, :_y), Float64(want[:y]))
		elseif d.role === :row_title
			_lt_place_row_titles!(plan, d)
		elseif d.role === :figure_title
			_lt_pin_title!(plan) && (plan.wrote = true)
		elseif d.role === :bottom_figure_legend
			# Container-referenced: its bottom on the caption band, whatever
			# the margins (plotly.js reserves the legend's height plus
			# `y` x the figure height under the x axes' automargin push; the
			# margin raised for the band holds that).
			_room_relayout!(plan, Symbol(d.id, :_y), round(d.data / plan.H; digits = 6))
		elseif d.role === :figure_legend
			slot = _room_slot(plan, _LT_OWNER, d.key)
			slot === nothing && continue
			box = _lt_legend_box(plan, d.id)
			if d.data === :top
				_lt_place_top_figure_legend!(plan, d, slot, box)
			else
				_room_relayout!(plan, Symbol(d.id, :_x), _lt_outside(plan, 1.0, slot.offset, :right))
			end
		end
	end
	_lt_place_figure_annotations!(plan)
	_lt_record_boxes!(plan, decorations, titles) && (plan.wrote = true)
	rests = Dict{Symbol, Any}()
	for d in decorations
		d.role === :line || continue
		a = plan.areas[d.area]
		blank = _lt_line_blank(plan, a, :final)
		blank > 0 && (rests[d.area] = _lt_outside(plan, a.final[2][2], -blank, :top))
	end
	_lt_set_record!(plan, _LT_REST_KEY, isempty(rests) ? nothing : rests) && (plan.wrote = true)
	return nothing
end

# What stands against the plot box of an equal-aspect cell: annotation name or
# legend id => `[x axis, y axis, x0, x1, y0, y1, along]`, the numbers of the
# cell's axes, the box (paper) it was placed on and whether it keeps its height
# (a column title shares the line of its row). plotly.js settles that box only
# while drawing, from the real margins; the page moves the decoration with it
# (`_PLACE_ON_BOX_JS`).
const _LT_BOXES_KEY = Symbol("plotlysupply:boxes")

function _lt_record_boxes!(plan, decorations, titles)
	equal = Dict(x => y for (x, y, _) in _fin_aspect_cells(plan.layout, plan.accs)
		if _fin_is_base_axis(plan.layout, x) && _fin_is_base_axis(plan.layout, y))
	record = Dict{Symbol, Any}()
	number(key) = something(tryparse(Int, String(key)[6:end]), 1)
	for d in decorations
		(haskey(equal, d.area) && haskey(plan.areas, d.area)) || continue
		names = d.role === :line ? [entry[1] for entry in d.data] :
			d.role in (:below_label, :inside_top, :inside_bottom, :cell_legend, :inside_legend, :empty_outside_legend) ? [d.id] :
			continue
		(x, y) = _lt_final_box(plan.areas[d.area])
		for name in names
			title = get(titles, name, nothing)
			record[Symbol(name)] = Any[number(d.area), number(equal[d.area]),
				round(x[1]; digits = 9), round(x[2]; digits = 9), round(y[1]; digits = 9), round(y[2]; digits = 9),
				title !== nothing && title.column ? 1 : 0]
		end
	end
	return _lt_set_record!(plan, _LT_BOXES_KEY, isempty(record) ? nothing : record)
end

# The box in the record of decoration `name`, or `nothing`.
_lt_recorded_box(layout::Layout, name::AbstractString) =
	_lt_record_box(_cmn_mapping_get(_fin_meta_get(layout, _LT_BOXES_KEY), Symbol(name)))
_lt_record_box(entry) = entry isa AbstractVector && length(entry) == 7 && all(_fin_isfinite_real, entry) ?
	((Float64(entry[3]), Float64(entry[4])), (Float64(entry[5]), Float64(entry[6]))) : nothing

# The recorded boxes of the decorations of the cell with x axis `key`.
function _lt_recorded_boxes(plan, key::Symbol)
	found = get!(_lt_plan_memo(plan), :recorded_boxes) do
		out = Dict{Symbol, Vector{_RoomBox}}()
		record = _fin_meta_get(plan.layout, _LT_BOXES_KEY)
		record isa AbstractDict || return out
		for entry in values(record)
			box = _lt_record_box(entry)
			box === nothing && continue
			boxes = get!(Vector{_RoomBox}, out, _fin_axis_key(entry[1] == 1 ? "x" : "x$(Int(entry[1]))"))
			box in boxes || push!(boxes, box)
		end
		out
	end
	return get(() -> _RoomBox[], found, key)
end

# Writes the package record `key` of `layout.meta`; returns whether it changed.
_lt_set_record!(plan, key::Symbol, value) =
	!isequal(_fin_meta_get(plan.layout, key), value) && _fin_meta_set!(plan.layout, key, value)

# An `:outside_top` figure legend at its slot above the plot area: its
# bottom `slot.offset` px above the paper (paper `y`, `yanchor = "bottom"`).
# plotly.js takes a paper `y` of a legend only within [-2, 3]
# (legend defaults: `min: -2, max: 3`) and draws one beyond at its default
# (`y = -0.1`, under the plot area): an :elsevier 1 x 3 grid with a long
# panel title wrapped in a narrow cell asked for y = 3.35, and the legend was
# drawn over the middle cell's y tick labels and title (layout-fuzz-r2-12).
# A slot beyond that, or one that the top margin does not hold (the room
# was capped: the box would leave the page), is written in container
# fractions instead: the top of the box `max(0, t - offset - depth)` px under
# the top of the figure (`yanchor = "top"`, the form `_lt_figure_legend_side`
# reads as `:top`), on the page whatever plotly.js does with the margins.
function _lt_place_top_figure_legend!(plan, d::_LtDecor, slot, box)
	y = _lt_outside(plan, 1.0, slot.offset, :top)
	# the top margin this pass writes (it holds the slot unless capped)
	_room_margin_updates!(plan)
	queued = get(plan.updates, :margin_t, nothing)
	t = Float64(plan.margins.t)
	_fin_isfinite_real(queued) && (t = max(t, Float64(queued)))
	depth = _lt_legend_depth(plan, d.id, :top)
	if y <= _LT_LEGEND_PAPER_Y_MAX && slot.offset + depth <= t + _LT_ANCHOR_TOL
		_room_relayout!(plan, Symbol(d.id, :_y), y)
		_room_relayout!(plan, Symbol(d.id, :_yanchor), "bottom")
		get(box, :yref, "paper") == "paper" || _room_relayout!(plan, Symbol(d.id, :_yref), "paper")
		return nothing
	end
	top = max(0.0, t - slot.offset - depth)
	_room_relayout!(plan, Symbol(d.id, :_y), round(1 - top / plan.H; digits = 6))
	_room_relayout!(plan, Symbol(d.id, :_yanchor), "top")
	get(box, :yref, "paper") == "container" || _room_relayout!(plan, Symbol(d.id, :_yref), "container")
	return nothing
end

# The largest paper `y` plotly.js takes for a legend (legend
# defaults coerce `y` with `min: -2, max: 3` when `yref = "paper"`).
const _LT_LEGEND_PAPER_Y_MAX = 3.0

# dependents-r2-01: a cell legend of a grid that the best-position rule
# placed (`_legend_cell_auto_ids`) and that the user has moved since with
# `relayout!` (its box is at none of the positions the package gives a cell
# legend, `_lt_legend_role`; noted by `_lt_legend_decorations!`) is the
# user's from then on, as `_apply_subplot_legends!` finds on the next append:
# the rule's record of it goes, and so does the `orientation = "h"` the rule
# writes for its row below the cell (the record says the rule wrote it; the
# user's box is drawn as plotly's default column, as in 1.x). Returns
# whether it changed the figure; a later pass finds nothing to release.
function _lt_release_user_placed!(plan)
	moved = get(_lt_plan_memo(plan), :user_placed, nothing)
	moved === nothing && return false
	auto = _legend_cell_auto_ids(plan.p)
	auto === nothing && return false
	released = false
	for id in sort!(collect(moved))
		id in auto || continue
		_legend_cell_auto!(plan.p, id, false)
		released = true
		_room_current(plan.layout, Symbol(id, :_orientation)) == "h" &&
			_room_relayout!(plan, Symbol(id, :_orientation), nothing)
	end
	return released
end

# Every annotation placed in figure fractions (`coords = :figure`, named
# `plotlysupply:figure:…`) re-placed for the margins plotly will draw with:
# the paper `x`/`y` stay, the shifts become `f * (l + r) - l + dx` and
# `f * (t + b) - b + dy` (`_figure_annotations_place!`'s rule) with the plan's
# margins raised by the margin updates of this pass, as far as the plot keeps
# its least size (`_fin_cap_margin_sum!`, which caps them before they are
# written: placed for the uncapped margin, a caption under labels deeper than
# the figure moved between two places within every finalize). A figure whose
# margins change later is re-placed by the next pass.
function _lt_place_figure_annotations!(plan)
	existing = plan.annotations === nothing ? get(plan.layout.fields, :annotations, nothing) : plan.annotations
	existing isa AbstractVector || return nothing
	any(item -> _figure_annotation_spec(item) !== nothing, existing) || return nothing
	_room_margin_updates!(plan)
	margins = Dict{Symbol, Any}(k => v for (k, v) in plan.updates if k in (:margin_l, :margin_r, :margin_t, :margin_b))
	_fin_cap_margin_sum!(plan.layout, margins, plan.W, plan.H; owned = _room_owned_margins(plan.layout),
		need = _fin_bar_plot_needs(plan.bars[1], plan.layout))
	final(letter) = begin
		queued = get(margins, Symbol(:margin_, letter), nothing)
		have = Float64(getfield(plan.margins, letter))
		_fin_isfinite_real(queued) ? max(have, Float64(queued)) : have
	end
	l, r, t, b = final(:l), final(:r), final(:t), final(:b)
	for index in eachindex(existing)
		spec = _figure_annotation_spec(existing[index])
		spec === nothing && continue
		updates = Dict{Symbol, Any}()
		spec.fx === nothing || (updates[:xshift] = round(spec.fx * (l + r) - l + spec.dx; digits = 2))
		spec.fy === nothing || (updates[:yshift] = round(spec.fy * (t + b) - b + spec.dy; digits = 2))
		_lt_update_annotation_at!(plan, index, updates)
	end
	return nothing
end

# A figure title at plotly's automatic height (the vertical centre of the top
# margin, `y = "auto"`) would sit in the middle of what is stacked above the
# top row: it is pinned to the top of the figure as `title!` places it
# (`y = 1`, `yanchor = "top"`, `pad.t = _TEXT_TITLE_TOP_PAD` unless it has a
# `pad.t`), so the band `_lt_title_decoration!` requests is where it is drawn.
# The `pad.t` of a pinned title includes `_lt_title_shift`.
#
# The `[pad.t, shift]` record goes into `layout.meta` in place (a new
# mapping), like the room engine's own records: queued as a `meta` update it
# replaced the whole mapping after `_room_settle_margins!` had recorded the
# top margin raised for the title band, so the margin was never given back
# when the title went (sm2-05). Returns whether it wrote the record.
function _lt_pin_title!(plan)
	d = _lt_title_dict(plan)
	d === nothing && return false
	pin = _lt_title_pin(plan, d)
	pin === nothing && return false
	_room_relayout!(plan, :title_y, 1)
	_room_relayout!(plan, :title_yanchor, "top")
	_room_relayout!(plan, :title_pad_t, pin.pad)
	(pin.shift > 0 || pin.recorded) || return false
	own = _style_meta_get(get(plan.layout.fields, :meta, nothing), _STYLE_META_KEY)
	isequal(_style_meta_get(own, _LT_TITLE_SHIFT_META_KEY), [pin.pad, pin.shift]) && return false
	meta = _lt_meta_with_title_shift(plan.layout, [pin.pad, pin.shift])
	meta === nothing && return false
	plan.layout.fields[:meta] = meta
	return true
end

# A copy of `layout.meta` with `plotlysupply.titleshift = value`; `nothing`
# when the meta is not a mapping the record can live in.
function _lt_meta_with_title_shift(layout, value)
	meta = get(layout.fields, :meta, nothing)
	(meta === nothing || meta isa AbstractDict || meta isa PlotlyBase.PlotlyAttribute) || return nothing
	fields = _symbol_dict(meta)
	own = _symbol_dict(_style_meta_get(fields, _STYLE_META_KEY))
	own[_LT_TITLE_SHIFT_META_KEY] = value
	fields[_STYLE_META_KEY] = own
	return fields
end

# tm-title-top-clip: plotly.js draws a container-anchored title with
# `yanchor = "top"` and its `pad.t` below the top of the figure, but the
# first line of a title of several lines (`<br>`) with its baseline on that
# anchor (a one-line title sits 0.7 em, plotly's CAP_SHIFT, lower), and a
# MathJax title centred about 1/4 em above it; when its `automargin` pushes
# the top margin it moves every line of a multi-line title up by a further
# (1.3 n + 0.35) em (n line breaks). Measured: the first line of
# "Two-line\nfigure title" 7 px above the figure (17 px font), 17 px under
# :ieee; a fraction 5 px above it. A pinned title of several lines or with
# math therefore gets its band from the room providers (the margin holds it,
# plotly.js does not push) and `pad.t` grows by this shift (px), which puts
# its first line where a one-line plain title's is: 0.7 em below the pad
# `base`, or 1 em (plotly.js `getMainTitleDyAdj`) when its push makes the room.
function _lt_title_shift(plan, d, base::Float64)
	text = string(get(d, :text, ""))
	size = _legend_title_font_size(plan.p, d)
	if occursin('$', text)
		pushed = _lt_title_need(plan, d, base) > _fin_unraised_margin(plan.layout, :t)
		return _text_math_overhang(text, size)[1] + (pushed ? 0.3 * size : 0.0)
	end
	occursin(r"<br\s*/?>"i, text) && return 0.7 * size
	return 0.0
end

# Px from the top of the figure to the bottom of the title `d` with its pads,
# `base` px above it: what plotly.js compares with the top margin.
function _lt_title_need(plan, d, base::Float64)
	below = _legend_real(get(_symbol_dict(get(d, :pad, nothing)), :b, nothing))
	return base + _text_extent(d[:text], _legend_title_font_size(plan.p, d))[2] + something(below, 0.0)
end

# Key (in `layout.meta.plotlysupply`; one word: it is a `relayout!` path
# part) of the `[pad.t, shift]` the last pin wrote.
const _LT_TITLE_SHIFT_META_KEY = :titleshift

# The pin of figure title `d`: `pad` (px, its `pad.t`: the user's pad, else
# `_TEXT_TITLE_TOP_PAD`, plus `shift`, `_lt_title_shift`) and whether a shift
# was recorded; `nothing` for a title the user placed (another `y` than "auto"
# or 1, another anchor or reference). The user's pad is the `pad.t` less the
# recorded shift while `pad.t` is still the value the pin wrote.
function _lt_title_pin(plan, d)
	y = get(d, :y, "auto")
	auto = y === nothing || y == "auto"
	if !auto
		(_legend_real(y) == 1 && get(d, :yanchor, nothing) == "top" &&
			get(d, :yref, "container") == "container") || return nothing
	end
	pad = _legend_real(get(_symbol_dict(get(d, :pad, nothing)), :t, nothing))
	base = something(pad, Float64(_TEXT_TITLE_TOP_PAD))
	own = _style_meta_get(get(plan.layout.fields, :meta, nothing), _STYLE_META_KEY)
	record = _style_meta_get(own, _LT_TITLE_SHIFT_META_KEY)
	recorded = record isa AbstractVector && length(record) == 2 && all(v -> v isa Real, record)
	recorded && pad !== nothing && abs(pad - record[1]) <= 1e-6 && (base = pad - Float64(record[2]))
	shift = round(_lt_title_shift(plan, d, base); digits = 3)
	return (pad = round(base + shift; digits = 3), shift = shift, recorded = recorded)
end

# A cell legend of a grid that the best-position rule placed (and the user
# did not place since, `_legend_cell_auto_ids`) and that sits at a position of
# the rule follows its cell's data: when a call changed the data without an
# append (`xrange!`, a style, the figure size) and the rule now gives another
# position, the legend is written there (anchors, orientation and its corner
# of the plot box) and `true` is returned; the next pass of the fit gives it
# its room. `false`: placed as it is.
#
# The rule scores the plot area the solve gives the cell without the
# legend's own room (a legend outside took that room from its cell; scored on
# the narrower area every inside position would stay covered once the data
# made room): the same area whether the legend is inside or outside (a
# neighbour's room on the same edge stays), so the answer does not flip
# between passes and a second finalize writes nothing.
function _lt_follow_rule!(plan, d::_LtDecor)
	auto = _legend_cell_auto_ids(plan.p)
	(auto === nothing || !(d.id in auto)) && return false
	current = if d.role === :inside_legend
		d.data
	else
		role = d.data
		(role.legacy || !role.canonical) && return false
		# Above its cell: a tier of the rule's `:outside_bottom`
		# (`_lt_tier_cell_legends!`; a legend the rule owns is above its
		# cell only there).
		role.side in (:bottom, :top) ? :outside_bottom : role.side === :right ? :outside_right : return false
	end
	box = _lt_final_box(plan.areas[d.area])
	# Scored on the plot area and plot px the figure has without the room of
	# any legend the rule places (each its own and the others'): where one
	# goes then does not depend on where it or another one is now
	# (docs-truth-16: the margin a legend raised beside the right column
	# narrowed the cell it was scored on, and it went below the cell and
	# back; vm-gridleg: three cell legends moved each other's cells). Every
	# candidate is scored at the inset it is drawn at.
	boxes, px = get!(plan.ctx.memo, (:cell_legend_reference, plan.W, plan.H)) do
		plan.ctx.memo[_LT_REFERENCE_DRAWN] = _lt_drawn_boxes(plan.p)
		_lt_layout_without_legends(plan)
	end
	xdom, ydom = boxes[d.area]
	# (Data the rule cannot score: its default, as for a new legend.)
	scored = map(v -> round(v; digits = 5), (xdom..., ydom..., px...))
	best = get!(plan.ctx.memo, (:cell_legend_best, d.id, scored)) do
		something(_legend_best_cell_position(plan.p, d.id, xdom, ydom; plot_px = px, inset = _lt_legend_inset(plan)),
			:topright)
	end
	# Placed on the final box; a column below the cell when the row is wider
	# than the plot area the rule scored.
	want = _legend_placement(best, box[1], box[2], _lt_legend_inset(plan); figure = false)
	best === :outside_bottom &&
		(want[:orientation] = get(_legend_rule_placement(plan.p, d.id, best, xdom, ydom, (0.0, 0.0); plot_px = px),
			:orientation, "h"))
	if best === current
		# Below the cell already: only its orientation may follow. It is
		# still placed at its slot by the caller (layout-fuzz-11: placed on
		# no pass where it turned into a column while its cell narrowed, it
		# stayed centred under the old domain, which no longer took it for
		# ours, and `figsize!` left it in the cell below).
		best === :outside_bottom || return false
		now = something(_room_current(plan.layout, Symbol(d.id, :_orientation)), "v")
		now == want[:orientation] || _room_relayout!(plan, Symbol(d.id, :_orientation), want[:orientation])
		return false
	end
	# Kept on the paper inside the cell, on the page centred below it; beside
	# the cell it is at the edge of the room reserved for it.
	x = round(Float64(want[:x]); digits = 6)
	best === :outside_right || (x = _lt_on_paper_x(plan, d.id, x, want[:xanchor]; page = best === :outside_bottom))
	_room_relayout!(plan, Symbol(d.id, :_x), x)
	_room_relayout!(plan, Symbol(d.id, :_y), round(Float64(want[:y]); digits = 6))
	_room_relayout!(plan, Symbol(d.id, :_xanchor), want[:xanchor])
	_room_relayout!(plan, Symbol(d.id, :_yanchor), want[:yanchor])
	# An inside box is vertical (the rule scores it so): "v" is written over
	# an outside row's "h" (`_legend_placement_matches` takes it as left out).
	orientation = get(want, :orientation, nothing)
	if orientation !== nothing
		_room_relayout!(plan, Symbol(d.id, :_orientation), orientation)
	elseif _room_current(plan.layout, Symbol(d.id, :_orientation)) == "h"
		_room_relayout!(plan, Symbol(d.id, :_orientation), "v")
	end
	return true
end

# The plot boxes (area key => paper box) and the plot px of the figure without the
# legends the rule places. The size of a cell follows the room of the whole grid
# (compressed rows and columns, the margins its labels push), so that layout is
# solved in full, once per run, and with the axis titles as they were written: read
# from the current layout, a legend went right, below and right again on successive
# calls (its place decides the height of a row, and that where a y title breaks).
function _lt_layout_without_legends(plan)
	ctx = plan.ctx
	aspect = Dict{Symbol, Symbol}()
	# (Without a cell to fit, the plan is solved from the domains drawn now.)
	solve() = ((bare, fits) = _fin_plan_and_fit(ctx, plan.accs, plan.bars, plan.W, plan.H);
		isempty(plan.aspect) ? _fin_plan_settle(ctx, plan.accs, plan.bars, plan.W, plan.H, aspect, bare, fits, nothing, nothing) :
			(bare, fits))
	ctx.memo[_LT_NO_RULE_LEGENDS] = true
	# The pass has recorded the domains it is about to write. Those in the layout are
	# known as ours by the record it started with: without it the solve took them for
	# the user's, and the layout "without legends" was the one drawn with them.
	ctx.memo[_ROOM_DRAWN_RECORD] = get!(() -> _room_record(plan.layout), plan.memo, :room_record)
	try
		unraised = _fin_unraised_margins(plan.layout)
		bare, fits = _fin_with_plain_titles(plan.layout) do
			unraised === nothing ? solve() : _fin_with_margin(solve, plan.layout, unraised)
		end
		_fin_fits_to_areas!(bare, fits)
		return Dict(key => _lt_final_box(a) for (key, a) in bare.areas), (bare.Wp, bare.Hp)
	finally
		delete!(ctx.memo, _LT_NO_RULE_LEGENDS)
		delete!(ctx.memo, _ROOM_DRAWN_RECORD)
	end
end
const _LT_NO_RULE_LEGENDS = :no_rule_legends

# The solve above starts from the domains drawn. Those a round has moved give it a slightly
# different layout, and near a limit of the rule a legend another place: the next run (an
# export, too) moved it. A round after one that moved them solves it again.
const _LT_REFERENCE_DRAWN = :cell_legend_drawn

function _lt_forget_moved_reference!(ctx)
	drawn = get(ctx.memo, _LT_REFERENCE_DRAWN, nothing)
	(drawn === nothing || drawn == _lt_drawn_boxes(ctx.p)) && return nothing
	filter!(((key, _),) -> !(key isa Tuple && first(key) === :cell_legend_reference), ctx.memo)
	delete!(ctx.memo, _LT_REFERENCE_DRAWN)
	return nothing
end

# The margins and the domains of the axes, subplots and traces of `p`.
function _lt_drawn_boxes(p::Plot)
	domain(item) = _is_layout_mapping(item) ? _lt_plain_domain(_cmn_mapping_get(item, :domain)) : nothing
	return (margin = [_cmn_mapping_get(get(p.layout.fields, :margin, nothing), side) for side in (:l, :r, :t, :b)],
		layout = Dict(key => d for (key, item) in p.layout.fields for d in (domain(item),) if d !== nothing),
		traces = [d for t in p.data for d in (_lt_plain_domain(get(t.fields, :domain, nothing)),) if d !== nothing])
end
_lt_plain_domain(d) = _is_layout_mapping(d) ? [_cmn_mapping_get(d, :x), _cmn_mapping_get(d, :y)] :
	d isa Union{AbstractVector, Tuple} ? collect(Any, d) : nothing

# A cell legend (or the legend of a single figure) outside one edge of its
# plot area: the outward coordinate at the slot, the other one carried along
# the edge into the final domain.
function _lt_place_cell_legend!(plan, d::_LtDecor, slot)
	box = _lt_legend_box(plan, d.id)
	box === nothing && return nothing
	role = d.data
	vertical = role.side in (:top, :bottom)
	outward_key, along_key = vertical ? (:y, :x) : (:x, :y)
	target = _lt_outside(plan, slot.edge, slot.offset + role.lift, role.side)
	if role.legacy
		_room_relayout!(plan, Symbol(d.id, :_yref), "paper")
		_room_relayout!(plan, Symbol(d.id, :_yanchor), "bottom")
		_room_relayout!(plan, Symbol(d.id, :_y), target)
		return nothing
	end
	current = Float64(box[outward_key])
	if !role.attached
		# A box the user placed farther out is only moved outward, clear of
		# what the slot holds nearer the axes.
		outward = role.side in (:top, :right) ? 1.0 : -1.0
		(target - current) * outward > 0 && _room_relayout!(plan, Symbol(d.id, :_, outward_key), target)
		return nothing
	end
	_room_relayout!(plan, Symbol(d.id, :_, outward_key), target)
	# Along the edge: the same place in the final domain (the same fraction
	# of an exact reference box; on an estimated equal-aspect box, its
	# centre or ends).
	from = role.box
	to = (slot.domain_x, slot.domain_y)
	index = vertical ? 1 : 2
	if vertical && role.canonical
		# Its edge facing the axes on the slot (a tier of
		# `_lt_tier_cell_legends!` may have moved it to the other side).
		_room_relayout!(plan, Symbol(d.id, :_yanchor), role.side === :top ? "bottom" : "top")
		# Centred on the final plot area, kept on the paper.
		_room_relayout!(plan, Symbol(d.id, :_x), _lt_on_paper_x(plan, d.id, round(_lt_mid(to[1]); digits = 6), "center"; page = true))
		return nothing
	end
	if role.canonical
		# Level with the top of the final plot area.
		want = _legend_placement(Symbol(:outside_, role.side), to[1], to[2], _lt_legend_inset(plan); figure = false)
		_room_relayout!(plan, Symbol(d.id, :_y), round(Float64(want[:y]); digits = 6))
		return nothing
	end
	exact = !vertical || (from == plan.areas[d.area].current && !plan.areas[d.area].aspect)
	_room_relayout!(plan, Symbol(d.id, :_, along_key), _lt_along(Float64(box[along_key]), from[index], to[index], exact))
	return nothing
end
