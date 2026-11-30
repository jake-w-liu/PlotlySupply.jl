using Test, PlotlySupply
import Dates

# Regression tests for the legend audit findings (numbers are the audit ids)
# and the 2.0 legend behaviour changes C11 (outside legends re-anchored) and
# C12 (unnamed traces hidden).

@testset "regression: legends" begin
	PS = PlotlySupply
	PB = PlotlySupply.PlotlyBase
	sd(x) = PS._symbol_dict(x)
	pl(f) = PS._plot_obj(f isa SubplotFigure ? f.fig : f)
	lg(f, key = :legend) = sd(get(pl(f).layout.fields, key, nothing))
	shown(t) = get(t.fields, :showlegend, nothing) !== false
	function throws_arg(f, needle::AbstractString)
		err = try
			f()
			nothing
		catch caught
			caught
		end
		return err isa ArgumentError && occursin(needle, err.msg)
	end
	x = collect(1.0:5.0)

	@testset "#3/#213 (C11): outside legends never cover tick labels or axis titles" begin
		fig = plot_scatter(x, [x, 2x]; legend = ["a", "b"], xlabel = "x", ylabel = "y")
		set_legend!(fig; position = :outside_bottom)
		d = lg(fig)
		@test d[:yref] == "container" && d[:y] == 0 && d[:yanchor] == "bottom"
		@test d[:x] == 0.5 && d[:xanchor] == "center" && d[:orientation] == "h"
		set_legend!(fig; position = :outside_left)
		d = lg(fig)
		@test d[:xref] == "container" && d[:x] == 0 && d[:xanchor] == "left"
		@test !haskey(d, :yref) && !haskey(d, :orientation)
		set_legend!(fig; position = :outside_top)
		d = lg(fig)
		@test d[:y] > 1 && d[:yanchor] == "bottom" && d[:orientation] == "h" && !haskey(d, :xref)
		set_legend!(fig; position = :outside_right)
		d = lg(fig)
		@test d[:x] > 1 && d[:xanchor] == "left" && !haskey(d, :orientation)
		set_legend!(fig; position = :outside_bottom, orientation = :v)
		@test lg(fig)[:orientation] == "v"

		original = get_default_legend_position()
		try
			set_default_legend_position!(:outside_bottom)
			f2 = plot_scatter(x, [x, 2x]; legend = ["a", "b"])
			@test lg(f2)[:yref] == "container" && lg(f2)[:yanchor] == "bottom"
		finally
			set_default_legend_position!(original)
		end
	end

	# The D12 room plan of `f` as `_finalize_figure!` left it, and the slot of
	# decoration `key` of the `:legend_titles` providers in it.
	plan_of(f) = PS._room_plan(f)
	slot_of(plan, key) = PS._room_slot(plan, PS._LT_OWNER, key)
	margin_t(f) = sd(pl(f).layout.fields[:margin])[:t]

	@testset "outside_top legend stays clear of the figure title (D12)" begin
		# constructor title, then a legend above the axes
		fig = plot_scatter(x, [x, 2x]; legend = ["a", "b"], title = "T")
		set_legend!(fig; position = :outside_top)
		p = pl(fig)
		plan = plan_of(fig)
		leg, band = slot_of(plan, "legend:legend"), slot_of(plan, "figure_title")
		d = lg(fig)
		# the legend at its slot above the axes, in paper coordinates
		@test d[:yanchor] == "bottom" && get(d, :yref, "paper") == "paper"
		@test d[:y] ≈ PS._lt_outside(plan, leg.edge, leg.offset, :top)
		# the title pinned to the top of the figure, its band beyond the legend
		t = sd(p.layout.fields[:title])
		@test t[:text] == "T" && t[:y] == 1 && t[:yanchor] == "top"
		@test sd(t[:pad])[:t] == PS._TEXT_TITLE_TOP_PAD
		@test band.offset ≈ leg.offset + leg.px + PS._ROOM_GAP
		# the top margin holds both
		@test margin_t(fig) >= band.offset + band.px + PS._ROOM_GAP
		# a larger margin of the user's is never reduced
		relayout!(fig; margin_t = 300)
		set_legend!(fig; position = :outside_top)
		@test margin_t(fig) == 300

		# title! after the legend, with math
		g = plot_scatter(x, [x, 2x]; legend = ["a", "b"])
		set_legend!(g; position = :outside_top, ncols = 2)
		title!(g, "Fit \$\\alpha\$")
		plan = plan_of(g)
		leg, band = slot_of(plan, "legend:legend"), slot_of(plan, "figure_title")
		@test band.offset ≈ leg.offset + leg.px + PS._ROOM_GAP
		@test margin_t(g) >= band.offset + band.px + PS._ROOM_GAP
		@test sd(pl(g).layout.fields[:title])[:yanchor] == "top"

		# no legend above the axes: title! leaves pad.b alone
		h = plot_scatter(x, [x, 2x]; legend = ["a", "b"])
		title!(h, "T")
		@test !haskey(sd(sd(pl(h).layout.fields[:title])[:pad]), :b)
		# a paper-referenced title is not moved
		k = plot_scatter(x, [x, 2x]; legend = ["a", "b"])
		relayout!(k; title = attr(text = "paper", yref = "paper"))
		set_legend!(k; position = :outside_top)
		@test !haskey(sd(pl(k).layout.fields[:title]), :pad)
		# hidden legend: nothing to clear
		m = plot_scatter(x, [x, 2x]; legend = ["a", "b"], title = "T")
		set_legend!(m; position = :outside_top, showlegend = false)
		# The constructor placed the title like `title!` (Z28); a hidden legend
		# adds no clearance (`pad.b`) to it.
		@test sd(pl(m).layout.fields[:title])[:text] == "T"
		@test !haskey(sd(sd(pl(m).layout.fields[:title])[:pad]), :b)

		# SubplotFigure figure legend above the grid, the title above it
		sf = subplots(1, 2; sync = false)
		plot_scatter!(sf, x, x; legend = "a", row = 1, col = 1)
		plot_scatter!(sf, x, 2x; legend = "b", row = 1, col = 2)
		title!(sf, "Grid")
		set_legend!(sf; position = :outside_top)
		plan = plan_of(sf)
		fl, band = slot_of(plan, "figure_legend:legend"), slot_of(plan, "figure_title")
		@test lg(sf)[:y] ≈ PS._lt_outside(plan, 1.0, fl.offset, :top)
		@test band.offset ≈ fl.offset + fl.px + PS._ROOM_GAP
		@test sd(pl(sf).layout.fields[:title])[:y] == 1
		@test margin_t(sf) >= band.offset + band.px + PS._ROOM_GAP
	end

	@testset "#4/#43/#63/#82/#212 (C12): blank-named traces get no legend entry" begin
		fig = plot_scatter(x, [x, 2x])
		@test all(t -> t.fields[:showlegend] === false, fig.data)
		@test get(fig.layout.fields, :showlegend, nothing) !== true
		named = plot_scatter(x, [x, 2x]; legend = ["a", ""])
		@test shown(named.data[1]) && named.data[2].fields[:showlegend] === false
		# hold-on: an unnamed series appended to a named figure
		plot_scatter!(named, x, 3x)
		@test named.data[end].fields[:showlegend] === false
		# nested series and other constructors
		@test all(t -> t.fields[:showlegend] === false, plot_bar([[1.0, 2.0], [2.0, 1.0]]).data)
		# raw traces without a `name`, explicit showlegend and pie slices are untouched
		raw = PB.Plot([PB.scatter(x = x, y = x), PB.scatter(x = x, y = x, name = "", showlegend = true), PB.pie(values = [1, 2], name = "")])
		PS._apply_default_legend!(raw)
		@test !haskey(raw.data[1].fields, :showlegend)
		@test raw.data[2].fields[:showlegend] === true
		@test !haskey(raw.data[3].fields, :showlegend)
		# set_legend! hides them too (full transaction path)
		raw2 = PB.Plot([PB.scatter(x = x, y = x, name = "a"), PB.scatter(x = x, y = x, name = " ")])
		set_legend!(raw2)
		@test raw2.data[2].fields[:showlegend] === false
	end

	@testset "#72/#103/#303: unnamed plot_stem has no stray legend entry" begin
		fig = plot_stem([3.0, 1.0, 2.0])
		@test !any(t -> PS._trace_will_showlegend(t), fig.data)
		fig2 = plot_scatter(x, x; legend = "named")
		plot_stem!(fig2, [3.0, 1.0, 2.0])
		@test count(t -> PS._trace_will_showlegend(t), fig2.data) == 1
	end

	@testset "#6/#17/#268/#300: set_legend!(sf; showlegend) and C6 keyword names" begin
		sf = subplots(1, 2; sync = false)
		plot_scatter!(sf, x, x; legend = "a", row = 1, col = 1)
		plot_scatter!(sf, x, 2x; legend = "b", row = 1, col = 2)
		@test set_legend!(sf; showlegend = false) === sf
		@test pl(sf).layout.fields[:showlegend] === false
		set_legend!(sf; showlegend = true)
		@test pl(sf).layout.fields[:showlegend] === true
		# subplot_legends! takes showlegend and set_legend!'s keyword names
		@test subplot_legends!(sf; position = :bottomleft, inset = (0.05, 0.05), bgcolor = "white", showlegend = true) === sf
		@test lg(sf)[:bgcolor] == "white" && lg(sf, :legend2)[:bgcolor] == "white"
		@test lg(sf)[:xanchor] == "left" && lg(sf)[:yanchor] == "bottom"
		# 1.x names are deprecated aliases; giving both is an error
		subplot_legends!(sf; legend_bgcolor = "black")
		@test lg(sf)[:bgcolor] == "black"
		@test throws_arg(() -> subplot_legends!(sf; bgcolor = "red", legend_bgcolor = "blue"), "deprecated alias")
		@test throws_arg(() -> subplot_legends!(sf; show = true), "subplot_legends!: `show` is not supported")
		@test throws_arg(() -> subplot_legends!(sf; legend_position = :top), "subplot_legends!: unsupported keyword argument(s) `legend_position`")
		# the Plot method has the same keywords
		raw = pl(sf)
		p2 = deepcopy(raw)
		@test subplot_legends!(p2; position = :topleft, ncols = 1, showlegend = false) === p2
		@test p2.layout.fields[:showlegend] === false
	end

	@testset "#1/#12/#23/#31/#264: secondary-y and later traces use their cell's legend" begin
		sf = subplots(1, 2; sync = false, specs = [PB.Spec() PB.Spec(secondary_y = true)])
		plot_scatter!(sf, x, x; legend = "left", row = 1, col = 1)
		plot_scatter!(sf, x, x; legend = "right-sec", row = 1, col = 2, secondary_y = true)
		plot_scatter!(sf, x, 2x; legend = "right", row = 1, col = 2)
		ids = Dict(t.fields[:name] => t.fields[:legend] for t in pl(sf).data)
		@test ids["right-sec"] == ids["right"] != ids["left"]
		# legend boxes exist for exactly two cells, inside each cell
		boxes = [k for k in keys(pl(sf).layout.fields) if k === :legend || occursin(PS._LEGEND_ID_PATTERN, String(k))]
		@test length(boxes) == 2
		right_box = lg(sf, Symbol(ids["right"]))
		@test right_box[:x] > 0.5

		# a figure-mode canvas switched to per-subplot legends keeps routing later traces
		sg = subplots(1, 2; sync = false, per_subplot_legends = false)
		plot_scatter!(sg, x, x; legend = "a", row = 1, col = 1)
		plot_scatter!(sg, x, 2x; legend = "b", row = 1, col = 2)
		subplot_legends!(sg)
		@test sg.per_subplot_legends
		plot_scatter!(sg, x, 3x; legend = "late", row = 1, col = 2)
		add_trace!(sg, PB.scatter(x = x, y = 4x, name = "added"); row = 1, col = 2)
		ids = Dict(t.fields[:name] => t.fields[:legend] for t in pl(sg).data)
		@test ids["late"] == ids["b"] == ids["added"] != ids["a"]
	end

	@testset "#16: relayout! customisations survive later appends" begin
		sf = subplots(1, 2; sync = false)
		plot_scatter!(sf, x, x; legend = "a", row = 1, col = 1)
		plot_scatter!(sf, x, 2x; legend = "b", row = 1, col = 2)
		relayout!(sf.fig; legend = attr(bgcolor = "red", x = 0.1, xanchor = "left"), legend2 = attr(bordercolor = "blue", y = 0.5))
		plot_scatter!(sf, x, 3x; legend = "c", row = 1, col = 2)
		add_trace!(sf, PB.scatter(x = x, y = 4x, name = "d"); row = 1, col = 1)
		@test lg(sf)[:bgcolor] == "red" && lg(sf)[:x] == 0.1 && lg(sf)[:xanchor] == "left"
		@test lg(sf, :legend2)[:bordercolor] == "blue" && lg(sf, :legend2)[:y] == 0.5
		# once the ids are renumbered (cell (1,1) emptied), the reused box is re-placed
		deletetraces!(sf.fig, 1, length(pl(sf).data))   # drop "a" and "d"
		plot_scatter!(sf, x, 5x; legend = "e", row = 1, col = 2)
		@test all(t -> t.fields[:legend] == "legend", pl(sf).data)
		@test lg(sf)[:x] > 0.5 && lg(sf)[:bgcolor] != "red"
	end

	@testset "#216/#266 (legend part): legend boxes follow dark templates" begin
		dark = PS._template_legend_colors(PB.templates[:plotly_dark])
		original = get_default_template()
		try
			set_default_template!(:plotly_dark)
			fig = plot_scatter(x, [x, 2x]; legend = ["a", "b"])
			@test lg(fig)[:bgcolor] == dark.bgcolor && lg(fig)[:bordercolor] == dark.bordercolor
			sf = subplots(1, 2; sync = false)
			plot_scatter!(sf, x, x; legend = "a", row = 1, col = 1)
			plot_scatter!(sf, x, 2x; legend = "b", row = 1, col = 2)
			@test lg(sf)[:bgcolor] == dark.bgcolor && lg(sf, :legend2)[:bgcolor] == dark.bgcolor
		finally
			set_default_template!(original)
		end
		@test dark.bgcolor != PS._DEFAULT_LEGEND_BGCOLOR[]
		# the figure's own template wins (Template object or "+"-compound name)
		fig = plot_scatter(x, [x, 2x]; legend = ["a", "b"])
		relayout!(fig; template = PB.templates[:plotly_dark])
		set_legend!(fig; frame = true)
		@test lg(fig)[:bgcolor] == dark.bgcolor
		fig.layout.fields[:template] = "plotly_dark+xgridoff"
		set_legend!(fig; frame = false)
		set_legend!(fig; frame = true)
		@test lg(fig)[:bgcolor] == dark.bgcolor
	end

	@testset "#2/#13/#26/#32: figure-mode legend uses the stored settings" begin
		sf = subplots(1, 2; sync = false, per_subplot_legends = false, legend_position = :outside_bottom, legend_bgcolor = "rgb(255,0,0)")
		plot_scatter!(sf, x, x .^ 2; legend = "only", row = 1, col = 2)
		# the figure-mode pass the subplot delegate runs after appending traces
		PS._refresh_subplot_legends!(sf, pl(sf); first_new = 1)
		d = lg(sf)
		@test d[:yref] == "container" && d[:bgcolor] == "#FF0000"
		@test pl(sf).layout.fields[:showlegend] === true
		# an explicit set_legend!(sf) applies them as well
		sg = subplots(1, 2; sync = false, per_subplot_legends = false, legend_position = :outside_left)
		plot_scatter!(sg, x, x; legend = "only", row = 1, col = 1)
		set_legend!(sg)
		@test lg(sg)[:xref] == "container" && pl(sg).layout.fields[:showlegend] === true
	end

	@testset "_normalize_legend_position rejects non-names" begin
		@test throws_arg(() -> PS._normalize_legend_position(1.5, "set_legend!"), "set_legend!: legend position must be a Symbol or a string")
		@test PS._normalize_legend_position(" Top-Left ", "set_legend!") === :topleft
		@test throws_arg(() -> PS._normalize_legend_position("sideways", "set_legend!"), "set_legend!: unknown legend position \"sideways\"")
	end

	@testset "r1 D22: an unknown legend position name is an ArgumentError before anything changes" begin
		snap(f) = PB.JSON.json(pl(f))
		# every valid name is listed in the message
		names_listed(msg) = all(n -> occursin(repr(n), msg), PS._VALID_LEGEND_POSITIONS)
		message(f) = try
			f()
			""
		catch err
			err isa ArgumentError ? err.msg : "not an ArgumentError: $(typeof(err))"
		end
		fig = plot_scatter(x, [x, 2x]; legend = ["a", "b"])
		before = snap(fig)
		m = message(() -> set_legend!(fig; position = :sideways))
		@test startswith(m, "set_legend!: unknown legend position :sideways") && names_listed(m)
		@test snap(fig) == before
		m = message(() -> set_legend!(fig; position = "upper middle", ncols = 2, title = "t"))
		@test startswith(m, "set_legend!: unknown legend position \"upper middle\"")
		@test snap(fig) == before
		@test !PS._finalize_figure!(fig)
		sf = subplots(1, 2; sync = false)
		plot_scatter!(sf, x, x; legend = "a", row = 1, col = 1)
		plot_scatter!(sf, x, 2x; legend = "b", row = 1, col = 2)
		before = snap(sf)
		settings = (sf.legend_position, sf.legend_inset, sf.per_subplot_legends)
		for call in (() -> set_legend!(sf; position = :nowhere),
			() -> set_legend!(sf; row = 1, col = 2, position = :nowhere),
			() -> set_legend!(sf; legend_target = :figure, position = :nowhere),
			() -> subplot_legends!(sf; position = :nowhere))
			m = message(call)
			@test occursin(r"^(set_legend!|subplot_legends!): unknown legend position :nowhere", m) && names_listed(m)
			@test snap(sf) == before
			@test (sf.legend_position, sf.legend_inset, sf.per_subplot_legends) == settings
		end
		@test startswith(message(() -> subplot_legends!(sf; position = :nowhere)), "subplot_legends!: ")
		m = message(() -> subplots(1, 2; sync = false, legend_position = :nowhere))
		@test startswith(m, "subplots: unknown legend position :nowhere") && names_listed(m)
		original = get_default_legend_position()
		m = message(() -> set_default_legend_position!("sideways"))
		@test startswith(m, "set_default_legend_position!: unknown legend position") && names_listed(m)
		@test get_default_legend_position() === original
		@test startswith(message(() -> set_default_legend_position!(3)), "set_default_legend_position!: legend position must be")
		# aliases still work, and nothing warns
		g = plot_scatter(x, [x, 2x]; legend = ["a", "b"])
		@test_logs set_legend!(g; position = "Upper-Left")
		@test lg(g)[:xanchor] == "left" && lg(g)[:yanchor] == "top"
		@test !PS._finalize_figure!(g)
	end

	ann(f, name) = only(filter(a -> get(a, :name, "") == name, [sd(a) for a in pl(f).layout.fields[:annotations]]))

	@testset "D12/G60: panel titles and labels stack above a cell legend above the axes" begin
		sf = subplots(1, 2; sync = false)
		plot_scatter!(sf, x, x; legend = "a", row = 1, col = 1)
		plot_scatter!(sf, x, [x, 2x]; legend = ["model", "measured"], row = 1, col = 2)
		title!(sf, "(b) Ellipse"; row = 1, col = 2, align = :left)
		panel_labels!(sf)
		decor(plan, key) = only(d for d in PS._lt_decorations(plan) if d.key == key)
		raise_of(plan, key, name) = only(e[3] for e in decor(plan, key).data if e[1] == name)
		# nothing below the title yet: at the top edge, with its own gap; the
		# label beside the left-aligned title sits over the y tick labels, so
		# the line rises clear of the top one
		plan = plan_of(sf)
		line = slot_of(plan, "line:xaxis2")
		raise = raise_of(plan, "line:xaxis2", "plotlysupply:title:1:2")
		@test line.offset + raise >= PS._LT_TICK_REACH * PS._lt_y_tick_font(plan, plan.areas[:xaxis2], :left) + 1 - 1e-9
		@test ann(sf, "plotlysupply:title:1:2")[:y] ≈ PS._lt_outside(plan, line.edge, line.offset - PS._ROOM_GAP + raise, :top)
		@test line.offset == PS._ROOM_GAP
		set_legend!(sf; row = 1, col = 2, position = (0.5, 1.0), yanchor = "bottom", orientation = :h)
		lh = PS._legend_box_height(pl(sf), "legend2")
		@test lh > 16
		# order above the axes: the legend, then the title line
		plan = plan_of(sf)
		leg, line = slot_of(plan, "legend:legend2"), slot_of(plan, "line:xaxis2")
		@test leg.px ≈ lh && line.offset ≈ leg.offset + leg.px + PS._ROOM_GAP
		@test lg(sf, :legend2)[:y] ≈ PS._lt_outside(plan, leg.edge, leg.offset, :top)
		title_y = ann(sf, "plotlysupply:title:1:2")[:y]
		@test title_y ≈ PS._lt_outside(plan, line.edge, line.offset - PS._ROOM_GAP, :top)
		# the label rides on the title's line; the label of the other cell
		# (no legend above it) keeps its slot and rises onto the same line
		# (topo_response, optical_bars)
		@test ann(sf, "plotlysupply:panel_label:1:2")[:y] == title_y
		other = slot_of(plan, "line:xaxis")
		@test other.offset == PS._ROOM_GAP
		@test ann(sf, "plotlysupply:panel_label:1:1")[:y] ≈ title_y
		@test !PS._text_restack!(sf)                                             # idempotent
		# a higher user offset is kept
		shift0 = get(ann(sf, "plotlysupply:title:1:2"), :yshift, 0)
		title!(sf, "(b) Ellipse"; row = 1, col = 2, align = :left, offset = (0, 80))
		@test get(ann(sf, "plotlysupply:title:1:2"), :yshift, 0) - shift0 == 80
		# entries added later grow the legend and the stack follows
		plot_scatter!(sf, x, 3x; legend = "a much longer third entry name", row = 1, col = 2)
		@test PS._legend_box_height(pl(sf), "legend2") >= lh
		plan = plan_of(sf)
		leg, line = slot_of(plan, "legend:legend2"), slot_of(plan, "line:xaxis2")
		# now wider than the cell, the legend rises clear of the top y tick label
		lift = decor(plan, "legend:legend2").data.lift
		@test lift > 0 && leg.offset + lift >= PS._LT_TICK_REACH * PS._lt_y_tick_font(plan, plan.areas[:xaxis2], :left) + 1 - 1e-9
		@test leg.px ≈ PS._legend_box_height(pl(sf), "legend2") + lift
		@test lg(sf, :legend2)[:y] ≈ PS._lt_outside(plan, leg.edge, leg.offset + lift, :top)
		@test line.offset ≈ leg.offset + leg.px + PS._ROOM_GAP
		@test ann(sf, "plotlysupply:panel_label:1:2")[:y] ≈ PS._lt_outside(plan, line.edge, line.offset - PS._ROOM_GAP, :top)

		# Z15: a top x axis (secondary_xaxis!) added after the title, then the
		# legend above it (order: axis, legend, title)
		ss = subplots(1, 2; sync = false)
		plot_scatter!(ss, x, [x, 2x]; legend = ["model", "data"], row = 1, col = 1)
		plot_scatter!(ss, x, x; legend = "z", row = 1, col = 2)
		title!(ss, "(a) top axis"; row = 1, col = 1, align = :left)
		before = ann(ss, "plotlysupply:title:1:1")[:y]
		secondary_xaxis!(ss, v -> 2v, v -> v / 2; title = "frequency (Hz)", row = 1, col = 1)
		plan = plan_of(ss)
		depth = plan.areas[:xaxis].own[:top]
		@test depth > 20
		line = slot_of(plan, "line:xaxis")
		@test line.offset ≈ PS._room_label_px(depth) + PS._ROOM_GAP
		@test ann(ss, "plotlysupply:title:1:1")[:y] > before
		@test ann(ss, "plotlysupply:title:1:1")[:y] ≈ PS._lt_outside(plan, line.edge, line.offset - PS._ROOM_GAP, :top)
		set_legend!(ss; row = 1, col = 1, position = (0.5, 1.0), xanchor = "center", yanchor = "bottom", orientation = :h)
		plan = plan_of(ss)
		leg, line = slot_of(plan, "legend:legend"), slot_of(plan, "line:xaxis")
		@test leg.offset ≈ PS._room_label_px(plan.areas[:xaxis].own[:top]) + PS._ROOM_GAP
		@test line.offset ≈ leg.offset + leg.px + PS._ROOM_GAP
		@test lg(ss)[:y] ≈ PS._lt_outside(plan, leg.edge, leg.offset, :top)
		@test ann(ss, "plotlysupply:title:1:1")[:y] ≈ PS._lt_outside(plan, line.edge, line.offset - PS._ROOM_GAP, :top)
		@test !PS._text_restack!(ss)
	end

	@testset "D12/G38: an :outside_top figure legend goes above the panel titles, under the figure title" begin
		sg = subplots(1, 2; sync = false, per_subplot_legends = false)
		figsize!(sg, 7.2, 4.0; units = :in)
		for c in 1:2
			plot_scatter!(sg, x, x .* c; legend = "run $(c)", row = 1, col = c)
		end
		set_legend!(sg; position = :outside_top)
		@test lg(sg)[:y] > 1 && !haskey(lg(sg), :yref)
		title!(sg, "(a) structured meshes"; row = 1, col = 1)
		plan = plan_of(sg)
		fl, line = slot_of(plan, "figure_legend:legend"), slot_of(plan, "line:xaxis")
		box = lg(sg)
		@test get(box, :yref, "paper") == "paper" && box[:yanchor] == "bottom" && box[:x] == 0.5
		# above the panel title line, which is above the axes
		@test fl.offset ≈ line.offset + line.px + PS._ROOM_GAP
		@test box[:y] ≈ PS._lt_outside(plan, 1.0, fl.offset, :top)
		@test margin_t(sg) >= fl.offset + fl.px + PS._ROOM_GAP
		# a figure title goes on top, beyond the legend
		title!(sg, "Convergence")
		plan = plan_of(sg)
		fl, band = slot_of(plan, "figure_legend:legend"), slot_of(plan, "figure_title")
		@test band.offset ≈ fl.offset + fl.px + PS._ROOM_GAP
		@test lg(sg)[:y] ≈ PS._lt_outside(plan, 1.0, fl.offset, :top)
		@test !haskey(sd(sd(pl(sg).layout.fields[:title])[:pad]), :b)
		@test margin_t(sg) >= band.offset + band.px + PS._ROOM_GAP
		@test !PS._text_restack!(sg)
		# tight_layout! keeps that room
		tight_layout!(sg)
		plan = plan_of(sg)
		band = slot_of(plan, "figure_title")
		@test margin_t(sg) >= band.offset + band.px + PS._ROOM_GAP
		@test !PS._text_restack!(sg)
		# a legend the user placed elsewhere is not moved
		set_legend!(sg; position = (0.2, 1.1))
		@test lg(sg)[:y] == 1.1 && get(lg(sg), :yref, "paper") == "paper"

		# single figure: an outside panel label goes on the line above the legend
		f = plot_scatter(x, [x, 2x]; legend = ["model", "data"])
		set_legend!(f; position = :outside_top)
		@test get(lg(f), :yref, "paper") == "paper"
		panel_labels!(f)
		plan = plan_of(f)
		leg, line = slot_of(plan, "legend:legend"), slot_of(plan, "line:xaxis")
		@test line.offset ≈ leg.offset + leg.px + PS._ROOM_GAP
		@test get(lg(f), :yref, "paper") == "paper" && lg(f)[:y] ≈ PS._lt_outside(plan, leg.edge, leg.offset, :top)
	end

	# Rendered geometry of the SVG `savefig` exports (K6: measured from that SVG,
	# laid out in the export window, not from whatever the window shows), in px
	# from the top-left corner of the figure. `legends`: the background box of
	# each legend; `ann`: the text box of each annotation; `xtitle`: every x
	# axis title; `ytitle`: every y axis title; `points`: every marker;
	# `plots`: every plot area; `ticks`: every tick label; `colorbars`: every
	# colorbar (bar, ticks and title); `gtitle`: the figure title (`nothing`
	# without one); `W`/`H`: the figure size.
	export_geometry_js = raw"""
	(function(svgText){
	var c=document.createElement('div');
	c.style.position='absolute';c.style.left='0px';c.style.top='0px';
	c.innerHTML=svgText;document.body.appendChild(c);
	try{
	var root=c.querySelector('svg');var R=root.getBoundingClientRect();
	var b=function(e){if(!e)return null;var r=e.getBoundingClientRect();
	 if(r.width===0&&r.height===0)return null;return [r.left-R.left,r.top-R.top,r.right-R.left,r.bottom-R.top];};
	var cls=function(e){return (e.getAttribute('class')||'').split(' ')[0];};
	var out={W:R.width,H:R.height,legends:[],ann:[],xtitle:[],ytitle:[],points:[],plots:[],ticks:[],colorbars:[],gtitle:null};
	c.querySelectorAll('g.infolayer > g').forEach(function(g){
	 var k=cls(g),bx;
	 if(/^legend[0-9]*$/.test(k)){bx=b(g.querySelector('rect.bg'))||b(g);if(bx)out.legends.push(bx);}
	 else if(/^g-x[0-9]*title$/.test(k)){bx=b(g);if(bx)out.xtitle.push(bx);}
	 else if(/^g-y[0-9]*title$/.test(k)){bx=b(g);if(bx)out.ytitle.push(bx);}
	 else if(k==='g-gtitle'){out.gtitle=b(g);}
	});
	c.querySelectorAll('g.annotation').forEach(function(a){var bx=b(a.querySelector('g.annotation-text-g'));if(bx)out.ann.push(bx);});
	c.querySelectorAll('path.point').forEach(function(e){var bx=b(e);if(bx)out.points.push(bx);});
	c.querySelectorAll('g.colorbar').forEach(function(g){var bx=b(g);if(bx)out.colorbars.push(bx);});
	['xaxislayer-above','yaxislayer-above'].forEach(function(layer){
	 c.querySelectorAll('g.'+layer+' text').forEach(function(t){var bx=b(t);if(bx)out.ticks.push(bx);});});
	c.querySelectorAll('g.overplot > g').forEach(function(pg){
	 var m=/translate\(([-0-9.e]+)[ ,]+([-0-9.e]+)\)/.exec(pg.getAttribute('transform')||'');
	 var id=/url\(['"]?#([^'")]+)['"]?\)/.exec(pg.getAttribute('clip-path')||'');
	 var r=id?c.querySelector('clipPath[id="'+id[1]+'"] rect'):null;
	 if(m&&r){var x=+m[1],y=+m[2];out.plots.push([x,y,x+(+r.getAttribute('width')),y+(+r.getAttribute('height'))]);}
	});
	return JSON.stringify(out);
	}finally{c.remove();}
	})
	"""
	function export_boxes(fig; kwargs...)
		svg = String(savefig(fig; format = "svg", kwargs...))
		raw = PS._with_export_window(PS._EXPORT_STATE) do ec, app, win, divid
			Base.invokelatest(() -> ec.run(win, export_geometry_js * "(" * PS._json_js(svg) * ")"))
		end
		return PB.JSON.parse(String(raw))
	end
	overlaps(a, b) = a !== nothing && b !== nothing &&
		min(a[3], b[3]) - max(a[1], b[1]) > 0.5 && min(a[4], b[4]) - max(a[2], b[2]) > 0.5

	@testset "G13/G38/G57/G60 export geometry: legends, titles and labels do not overlap" begin
		# G13: an :outside_bottom legend sits below the x title, with and without ncols
		for ncols in (0, 2)
			fig = plot_scatter(x, [x, 2x, 3x]; legend = ["model", "data", "fit"], xlabel = "time (s)")
			set_legend!(fig; position = :outside_bottom, ncols = ncols)
			b = export_boxes(fig)
			@test length(b["legends"]) == 1 && length(b["xtitle"]) == 1
			@test b["legends"][1][2] >= b["xtitle"][1][4]
		end

		# G38: figure legend above two panel titles, figure title on top
		sg = subplots(1, 2; sync = false, per_subplot_legends = false)
		for c in 1:2
			plot_scatter!(sg, x, x .* c; row = 1, col = c)
		end
		title!(sg, "(a) structured meshes"; row = 1, col = 1)
		title!(sg, "(b) perturbed meshes"; row = 1, col = 2)
		for lab in ("macroelement, unit square", "mixed enhanced strain, unit square",
			"macroelement, Cook's membrane", "mixed enhanced strain, Cook's membrane")
			legend_entry!(sg, lab; legend_target = :figure)
		end
		set_legend!(sg; position = :outside_top, ncols = 2, frame = false, legend_target = :figure)
		title!(sg, "Convergence of the mixed elements")
		b = export_boxes(sg)
		@test !isempty(b["legends"]) && length(b["ann"]) == 2 && b["gtitle"] !== nothing
		@test !any(overlaps(L, a) for L in b["legends"], a in b["ann"])
		@test !any(overlaps(L, b["gtitle"]) for L in b["legends"])
		@test all(a -> a[2] >= 0, b["ann"])

		# G57/G60: a two-column cell legend above (a), panel labels, a figure legend above
		sh = subplots(1, 3; sync = false)
		for c in 1:3
			plot_scatter!(sh, x, [x, 2x]; legend = ["model $(c)", "data $(c)"], row = 1, col = c)
		end
		# the cell is 173 px wide, but a legend above it may reach into the left
		# margin: the two columns (about 180 px) fit, without a warning
		@test_logs set_legend!(sh; row = 1, col = 1,
			position = (1.0, 1.0), xanchor = "right", yanchor = "bottom", ncols = 2)
		@test any(t -> get(t.fields, :legendgroup, "") == "plotlysupply:col:legend:c:2/2", pl(sh).data)
		# a cell legend inside its axes keeps the cell width: one column, with a warning
		sn = subplots(1, 3; sync = false)
		plot_scatter!(sn, x, [x, 2x]; legend = ["model 1", "data 1"], row = 1, col = 1)
		@test_logs (:warn, r"2 legend columns .* using 1\.") set_legend!(sn; row = 1, col = 1,
			position = :topleft, ncols = 2)
		legend_entry!(sh, "Newton"; legend_target = :figure, color = "red")
		set_legend!(sh; legend_target = :figure, position = :outside_top)
		panel_labels!(sh; bold = true)
		title!(sh, "(b) middle"; row = 1, col = 2, align = :left)
		b = export_boxes(sh)
		@test length(b["legends"]) == 4 && length(b["ann"]) == 4
		@test !any(overlaps(b["legends"][i], b["legends"][j]) for i in 1:4, j in 1:4 if i < j)
		@test !any(overlaps(L, a) for L in b["legends"], a in b["ann"])
		@test !any(overlaps(b["ann"][i], b["ann"][j]) for i in 1:4, j in 1:4 if i < j)
		@test all(a -> a[2] >= 0, b["ann"])
	end

	# The cell legend `key` of `f` sits where `_legend_placement` puts `position`
	# in its cell (the package default inset).
	function placed_at(f, key::Symbol, position::Symbol)
		p = pl(f)
		trace = first(t for t in p.data if get(t.fields, :legend, nothing) == String(key))
		_, (xd, yd) = PS._trace_subplot_key_domain(p, trace)
		want = PS._legend_placement(position, xd, yd, PS._DEFAULT_LEGEND_INSET[]; figure = false)
		have = lg(f, key)
		return all(k -> get(have, k, nothing) == get(want, k, nothing), PS._LEGEND_PLACEMENT_KEYS)
	end

	@testset "Y17: SubplotFigure cell legends go where they cover no data" begin
		# A rising curve takes the top right of its cell, a falling one the top left.
		sf = subplots(1, 2; sync = false)
		plot_scatter!(sf, 1:10, (1:10) .^ 2; row = 1, col = 1, legend = "rising", mode = "lines+markers")
		plot_scatter!(sf, 1:10, 10 .- (1:10); row = 1, col = 2, legend = "falling", mode = "lines+markers")
		@test placed_at(sf, :legend, :topleft)
		@test placed_at(sf, :legend2, :topright)
		b = export_boxes(sf)
		@test length(b["legends"]) == 2 && length(b["points"]) == 20
		@test !any(overlaps(L, q) for L in b["legends"], q in b["points"])

		# An automatic cell legend follows its cell's data on later appends ...
		sg = subplots(1, 2; sync = false)
		plot_scatter!(sg, 1:10, 10 .- (1:10); row = 1, col = 1, legend = "falling")
		@test placed_at(sg, :legend, :topright)
		plot_scatter!(sg, 1:10, 1:10; row = 1, col = 1, legend = "rising")
		@test placed_at(sg, :legend, :right)
		plot_scatter!(sg, 1:10, fill(5.5, 10); row = 1, col = 1, legend = "flat")
		@test placed_at(sg, :legend, :bottom)
		# ... appends to another cell leave it alone ...
		plot_scatter!(sg, 1:10, 1:10; row = 1, col = 2, legend = "other")
		@test placed_at(sg, :legend, :bottom) && placed_at(sg, :legend2, :topleft)
		# ... and a position the user chose stays.
		set_legend!(sg; row = 1, col = 1, position = :topright)
		plot_scatter!(sg, 1:10, (1:10) .^ 0.5; row = 1, col = 1, legend = "root")
		@test placed_at(sg, :legend, :topright)
		relayout!(sg, legend2 = attr(x = 0.7, y = 0.5))
		plot_scatter!(sg, 1:10, 10 .- (1:10); row = 1, col = 2, legend = "falling 2")
		@test (lg(sg, :legend2)[:x], lg(sg, :legend2)[:y]) == (0.7, 0.5)

		# A secondary y axis counts: the crossing lines leave only the right edge free.
		ss = subplots(1, 1; sync = false, specs = fill(Spec(secondary_y = true), 1, 1))
		plot_scatter!(ss, 1:10, 1:10; row = 1, col = 1, legend = "primary rising")
		@test placed_at(ss, :legend, :topleft)
		plot_scatter!(ss, 1:10, 100 .* (10 .- (1:10)); row = 1, col = 1, secondary_y = true, legend = "secondary falling")
		@test placed_at(ss, :legend, :right)

		# A `fill = "toself"` area (a band) counts as covered, in a Plot and in a cell.
		band = plot_band(1:3, 0, [1, 2, 3]; legend = "b")
		@test (lg(band)[:x], lg(band)[:xanchor]) == (0.02, "left")
		sb = subplots(1, 2; sync = false)
		plot_band!(sb, 1:3, 0, [1, 2, 3]; row = 1, col = 2, legend = "b")
		@test placed_at(sb, :legend, :topleft)

		# Bars are scored (v7 vm-05): the tallest bar, at the right, leaves the
		# top left free.
		sk = subplots(1, 2; sync = false)
		plot_bar!(sk, ["a", "b", "c"], [1, 2, 3]; row = 1, col = 1, legend = "bars")
		@test placed_at(sk, :legend, :topleft)
		# Traces the estimate does not model (a histogram plotly.js bins) keep
		# the default corner.
		sk = subplots(1, 2; sync = false)
		plot_histogram!(sk, [0.1, 0.5, 0.5, 0.9, 0.9, 0.9]; row = 1, col = 1, legend = "samples")
		@test placed_at(sk, :legend, :topright)
		# The rule is off while the default position is not :topright.
		set_default_legend_position!(:topleft)
		try
			sd2 = subplots(1, 1; sync = false)
			plot_scatter!(sd2, 1:10, 10 .- (1:10); row = 1, col = 1, legend = "falling")
			@test placed_at(sd2, :legend, :topleft)
		finally
			set_default_legend_position!(:topright)
		end
	end

	@testset "Y17: polar cell legends avoid data and tick labels" begin
		# Points at 50-70 degrees on the rim of a square polar cell take its top
		# right corner, and a wide legend in another corner covers an angular tick
		# label (135, 225 or 315 degrees): it goes to the bottom edge, over grid only.
		sp = subplots(1, 1; sync = false, specs = fill(Spec(kind = "polar"), 1, 1))
		relayout!(sp, width = 500, height = 500)
		plot_scatterpolar!(sp, [50, 60, 70], [1, 1, 1]; row = 1, col = 1, legend = "measured pattern (dB)", mode = "markers")
		@test placed_at(sp, :legend, :bottom)
		b = export_boxes(sp)
		@test length(b["legends"]) == 1 && length(b["points"]) == 3
		@test !any(overlaps(b["legends"][1], q) for q in b["points"])
		# A roomy polar cell keeps the top right corner (it covers nothing there).
		sq = subplots(1, 2; sync = false, specs = [Spec() Spec(kind = "polar")])
		plot_scatterpolar!(sq, 0:30:330, fill(1.0, 12); row = 1, col = 2, legend = "pattern", mode = "markers")
		@test placed_at(sq, :legend, :topright)
		# No free position (the legend is wider than the room beside the disk):
		# v7 vm-06, beside the cell (it was the corner covering the fewest
		# points, then the fewest tick labels: on a tick label).
		sr = subplots(2, 2; sync = false, specs = [Spec() Spec(kind = "polar"); Spec(secondary_y = true) Spec()])
		plot_scatter!(sr, 1:5, [1, 4, 9, 16, 25]; row = 1, col = 1, legend = "(1,1)", mode = "lines+markers")
		plot_scatterpolar!(sr, 0:30:330, fill(1.0, 12); row = 1, col = 2, legend = "polar", mode = "markers")
		@test placed_at(sr, :legend, :topleft)
		polar_x = sd(sd(pl(sr).layout.fields[:polar])[:domain])[:x]
		@test lg(sr, :legend2)[:xanchor] == "left" && lg(sr, :legend2)[:x] >= polar_x[2]
		# Holes are not modelled: the default corner.
		sh = subplots(1, 1; sync = false, specs = fill(Spec(kind = "polar"), 1, 1))
		relayout!(sh, width = 500, height = 500, polar = attr(hole = 0.3))
		plot_scatterpolar!(sh, [50, 60, 70], [1, 1, 1]; row = 1, col = 1, legend = "measured pattern (dB)", mode = "markers")
		@test placed_at(sh, :legend, :topright)
	end

	@testset "G5/Y10: inset traces join the host cell legend, which avoids the inset" begin
		xs = collect(range(0, 2pi; length = 60))
		sl = subplots(1, 2; sync = false)
		plot_scatter!(sl, xs, sin.(xs); legend = "host", row = 1, col = 1)
		plot_scatter!(sl, xs, cos.(xs); legend = "right cell", row = 1, col = 2)
		subplot_legends!(sl)
		k = inset!(sl, (0.55, 0.55, 0.4, 0.4); row = 1, col = 1)
		plot_scatter!(sl, xs, xs .^ 2; inset = k, legend = "zoom")
		@test [t.fields[:legend] for t in pl(sl).data] == ["legend", "legend2", "legend"]
		@test !haskey(pl(sl).layout.fields, :legend3)
		# Y10: the host legend leaves the inset (top right) and the sine's peak
		# (top left) free.
		@test placed_at(sl, :legend, :bottomleft)
	end

	@testset "Y27: identical entries of scene cells merge into one figure legend" begin
		zs = [exp(-(a^2 + b^2)) for a in -1:0.5:1, b in -1:0.5:1]
		sf = subplots(1, 3; sync = false, specs = fill(Spec(kind = "scene"), 1, 3))
		for c in 1:3
			plot_surface!(sf, -1:0.5:1, -1:0.5:1, c .* zs; row = 1, col = c)
			plot_scatter3d!(sf, [0, 3], [0, 0], [0, 0]; color = "red", linewidth = 8, legend = "+x", row = 1, col = c)
		end
		# per-cell legends: one "+x" in each cell
		@test [get(t.fields, :legend, nothing) for t in pl(sf).data if t.fields[:type] == "scatter3d"] ==
			["legend", "legend2", "legend3"]
		set_legend!(sf; position = :outside_right)
		p = pl(sf)
		@test !sf.per_subplot_legends
		@test !any(haskey(p.layout.fields, k) for k in (:legend2, :legend3))
		lines = [t for t in p.data if t.fields[:type] == "scatter3d"]
		@test count(shown, lines) == 1
		@test length(unique(t.fields[:legendgroup] for t in lines)) == 1
		@test startswith(lines[1].fields[:legendgroup], PS._LEGEND_DEDUPE_GROUP_PREFIX)
	end

	@testset "W3: the best legend position avoids reference shapes and annotations" begin
		f = plot_scatter([0.0, 1.0, 2.0, 3.0], [0.0, 0.2, 0.1, 0.3]; legend = "data")
		yrange!(f, (0, 3))
		@test PS._scat_best_legend_position(pl(f)) === :topright          # the data is at the bottom
		# a dashed reference circle through the top right corner
		relayout!(f; shapes = [attr(type = "circle", xref = "x", yref = "y", x0 = 1.8, x1 = 3.3,
			y0 = 1.8, y1 = 3.3, line = attr(dash = "dash"))])
		@test PS._scat_best_legend_position(pl(f)) === :topleft
		# and a note at the top left: a free position is still chosen
		relayout!(f; annotations = [attr(text = "a long note text here", x = 0.3, y = 2.8, xref = "x",
			yref = "y", showarrow = false)])
		p = pl(f)
		scores = PS._scat_legend_scores(p, eachindex(p.data), :xaxis, "x", PS._scat_legend_figure_px(p.layout)...)
		index(position) = findfirst(==(position), PS._SCAT_LEGEND_POSITIONS)
		@test scores[index(:topright)] > 0 && scores[index(:topleft)] > 0
		best = PS._scat_best_legend_position(p)
		@test scores[index(best)] == 0 && minimum(scores) == 0
	end

	@testset "Z80: best legend position at 1e5 points (allocations, one scoring per append)" begin
		xs = collect(range(0, 10; length = 100_000))
		f = plot_scatter(xs, sin.(xs); legend = "sine")
		PS._scat_best_legend_position(pl(f))
		@test @allocated(PlotlySupply._scat_best_legend_position(pl(f))) < 16_000_000
		g = plot_scatter(xs, [sin.(xs), cos.(xs)]; legend = ["s", "c"], mode = "lines+markers")
		restyle!(g; line_shape = "hv")
		PS._scat_best_legend_position(pl(g))
		@test @allocated(PlotlySupply._scat_best_legend_position(pl(g))) < 16_000_000
		# The append placed the legend and remembered where: reading the state
		# again does not score the 2e5 points.
		h = plot_scatter(xs, sin.(xs); legend = "a")
		plot_scatter!(h, xs, cos.(xs); legend = "b")
		@test get(PS._SCAT_LEGEND_AUTO, PS._scat_legend_memo_key(pl(h)), nothing) === :topright
		PS._scat_legend_state(h)
		@test PS._scat_legend_state(h) === :auto
		@test @allocated(PS._scat_legend_state(h)) < 100_000
		# an explicit position is the user's: forgotten, and kept on appends
		set_legend!(h; position = :topleft)
		@test !haskey(PS._SCAT_LEGEND_AUTO, PS._scat_legend_memo_key(pl(h)))
		@test PS._scat_legend_state(h) === :fixed
		plot_scatter!(h, xs, 2 .* cos.(xs); legend = "c")
		@test lg(h)[:xanchor] == "left"
	end

	@testset "Z78: a legend over a heatmap stays clear of its colorbar" begin
		z = [sin(0.3 * i) * cos(0.25 * j) for i in 1:30, j in 1:20]
		f = plot_heatmap(collect(range(-pi, pi; length = 30)), collect(range(0, 2; length = 20)), z;
			title = "field", xlabel = "x", ylabel = "y", colorbar_title = "|E|^2 (a.u.)")
		plot_scatter!(f, [-2.0, 2.0], [0.5, 1.5]; legend = "reference", color = "white")
		b = export_boxes(f; width = 700, height = 500)
		@test length(b["legends"]) == 1 && length(b["plots"]) == 1
		legend, plot = b["legends"][1], b["plots"][1]
		# inside the plot area (plotly draws it there only when nothing is left
		# to push the margin: measured 40 px into the colorbar before)
		@test legend[1] >= plot[1] - 0.5 && legend[3] <= plot[3] + 0.5
		@test legend[2] >= plot[2] - 0.5 && legend[4] <= plot[4] + 0.5
	end

	@testset "Z48: an :outside_bottom figure legend stacks above bottom captions" begin
		function captioned(; tight = false, legend_first = false, grid = true)
			f = if grid
				sf = subplots(1, 2; sync = false)
				plot_scatter!(sf, 1:5, [1, 3, 2, 4, 3]; row = 1, col = 1, legend = "alpha", xlabel = "time t", ylabel = "y")
				plot_scatter!(sf, 1:5, [2, 1, 3, 2, 4]; row = 1, col = 2, legend = "beta", xlabel = "time t")
				sf
			else
				plot_scatter(1:5, [[1, 3, 2, 4, 3], [2, 1, 3, 2, 4]]; legend = ["alpha", "beta"], xlabel = "time t")
			end
			legend_first && set_legend!(f; position = :outside_bottom)
			annotate!(f, 0.5, 0.01, "Figure 1. A caption below the figure."; coords = :figure,
				showarrow = false, yanchor = "bottom")
			legend_first || set_legend!(f; position = :outside_bottom)
			tight && tight_layout!(f)
			return f
		end
		for kw in ((;), (legend_first = true,), (tight = true,), (grid = false,), (grid = false, tight = true))
			f = captioned(; kw...)
			d = lg(f)
			# still container-referenced at the bottom, now on the caption band
			@test d[:yref] == "container" && d[:yanchor] == "bottom" && d[:x] == 0.5
			band = 0.01 * 500 + 1.4 * 12 + PS._FIGURE_ANNOTATION_GAP
			@test d[:y] ≈ round(band / 500; digits = 6)
			b = export_boxes(f; width = 700, height = 500)
			@test length(b["legends"]) == 1 && length(b["ann"]) == 1 && !isempty(b["xtitle"])
			caption = b["ann"][1]
			@test !overlaps(b["legends"][1], caption)
			@test !any(overlaps(t, caption) || overlaps(t, b["legends"][1]) for t in b["xtitle"])
			@test !any(overlaps(q, caption) for q in b["plots"])
			# the caption stays at its figure fraction (rendered within 2 px)
			@test isapprox(500 - caption[4], 0.01 * 500; atol = 2)
			@test caption[2] >= 0 && caption[4] <= 500
		end
		# without a caption the legend keeps the bottom edge of the figure
		g = plot_scatter(1:5, [[1, 3, 2, 4, 3], [2, 1, 3, 2, 4]]; legend = ["alpha", "beta"])
		set_legend!(g; position = :outside_bottom)
		@test lg(g)[:y] == 0
	end

	# Every pair of rendered decorations (`export_boxes`) that overlap, every
	# decoration over a plot area or a tick label, and every one clipped by
	# the figure edge, as readable strings (empty: a clean figure).
	function layout_defects(b)
		items = Tuple{String, Vector{Float64}}[]
		for (kind, key) in (("legend", "legends"), ("annotation", "ann"), ("x title", "xtitle"),
			("y title", "ytitle"), ("colorbar", "colorbars"))
			for (i, box) in enumerate(b[key])
				push!(items, ("$(kind) $(i)", Float64.(box)))
			end
		end
		b["gtitle"] === nothing || push!(items, ("figure title", Float64.(b["gtitle"])))
		defects = String[]
		for i in eachindex(items), j in eachindex(items)
			i < j && overlaps(items[i][2], items[j][2]) && push!(defects, "$(items[i][1]) / $(items[j][1])")
		end
		for (name, box) in items, (kind, key) in (("plot", "plots"), ("tick", "ticks")), other in b[key]
			overlaps(box, other) && push!(defects, "$(name) / $(kind) $(round.(Float64.(other); digits = 1))")
		end
		for (name, box) in items
			(box[1] >= -0.5 && box[2] >= -0.5 && box[3] <= b["W"] + 0.5 && box[4] <= b["H"] + 0.5) ||
				push!(defects, "$(name) clipped $(round.(box; digits = 1))")
		end
		return unique(defects)
	end

	@testset "D12 acceptance: a 2x2 grid with every kind of decoration, at 700x500 and IEEE size" begin
		function acceptance_grid()
			xs = collect(range(0, 1; length = 30))
			sf = subplots(2, 2; sync = false)
			plot_scatter!(sf, xs, sin.(4xs); legend = "sin", row = 1, col = 2)
			plot_scatter!(sf, xs, cos.(4xs); legend = "cos", row = 1, col = 2)
			plot_scatter!(sf, xs, xs .^ 2; row = 1, col = 1)
			plot_heatmap!(sf, xs, xs, [sin(6a) * cos(6b) for a in xs, b in xs]; row = 2, col = 2)
			plot_scatter!(sf, xs, exp.(xs); row = 2, col = 1)
			for r in 1:2, c in 1:2
				xlabel!(sf, "x title"; row = r, col = c)
				ylabel!(sf, "y title"; row = r, col = c)
			end
			title!(sf, "first line<br>second line"; row = 1, col = 1)
			title!(sf, "\$\\alpha_1 + \\beta^2\$ math"; row = 1, col = 2)
			title!(sf, "plain title"; row = 2, col = 1)
			title!(sf, "another"; row = 2, col = 2)
			panel_labels!(sf)
			set_legend!(sf; row = 1, col = 2, position = :outside_top)
			colorbar!(sf; row = 2, col = 2, title = "z")
			legend_entry!(sf, "model"; legend_target = :figure, color = "red")
			legend_entry!(sf, "data"; legend_target = :figure, color = "blue")
			set_legend!(sf; legend_target = :figure, position = :outside_top)
			return sf
		end
		sf = acceptance_grid()
		b = export_boxes(sf; width = 700, height = 500)
		@test length(b["plots"]) == 4 && length(b["legends"]) == 2 && length(b["ann"]) == 8
		@test length(b["xtitle"]) == 4 && length(b["ytitle"]) == 4 && length(b["colorbars"]) == 1
		@test layout_defects(b) == String[]
		# the export copy is re-placed at another size too
		b = export_boxes(sf; width = 900, height = 650)
		@test layout_defects(b) == String[]
		# The IEEE single-column size: the rows give up most of their cells
		# (`_ROOM_MAX_SHARE`) and nothing overlaps.
		w, h = with_style(() -> PS._style_default_figure_size(), :ieee)
		@test (w, h) == (336, 252)
		b = with_style(:ieee) do
			export_boxes(acceptance_grid(); width = round(Int, w), height = round(Int, h))
		end
		@test length(b["plots"]) == 4 && length(b["legends"]) == 2 && length(b["ann"]) == 8
		@test layout_defects(b) == String[]
		@test all(p -> p[4] - p[2] > 5, b["plots"])
	end

	@testset "Z65/Z97: panel labels are not clipped under journal margins (no tight_layout! needed)" begin
		for style in (:publication, :ieee, :nature)
			for outside in (true, false)
				b = with_style(style) do
					w, h = PS._style_default_figure_size()
					fig = plot_scatter(1:5, [1, 4, 2, 5, 3]; xlabel = "x", ylabel = "y", title = "A title")
					panel_labels!(fig; labels = ["a"], position = :topleft, outside = outside)
					export_boxes(fig; width = round(Int, w), height = round(Int, h))
				end
				@test length(b["ann"]) == 1
				defects = layout_defects(b)
				# an inside label sits over its plot area by design; it must not
				# be clipped (an outside one touches nothing at all)
				outside ? (@test defects == String[]) : (@test !any(d -> occursin("clipped", d), defects))
				label = b["ann"][1]
				@test label[1] >= -0.5 && label[2] >= -0.5 && label[3] <= b["W"] + 0.5 && label[4] <= b["H"] + 0.5
			end
		end
	end

	@testset "D12: what reaches past a narrow cell clears its top y tick label; labels clear wide titles" begin
		xs = collect(range(0, 1; length = 20))
		size = (520, 260)
		# the tick label font of the figures below (the default style's)
		reach_of(plan, key) = PS._LT_TICK_REACH * PS._lt_y_tick_font(plan, plan.areas[key], :left) + 1
		# a label beside a left-aligned title, over the y tick labels of cell 1;
		# a centred title wider than cell 2, its label beside the title's end
		sf = subplots(1, 2; sync = false)
		plot_scatter!(sf, xs, xs; row = 1, col = 1)
		plot_scatter!(sf, xs, 2 .* xs; row = 1, col = 2)
		relayout!(sf; yaxis_range = [0, 1], yaxis_dtick = 0.5, yaxis2_range = [0, 2], yaxis2_dtick = 1)
		title!(sf, "(left)"; row = 1, col = 1, align = :left)
		title!(sf, "a long centred panel title over a narrow cell"; row = 1, col = 2)
		panel_labels!(sf)
		plan = PS._room_plan(sf; size = size)
		lines = Dict(d.key => d for d in PS._lt_decorations(plan))
		for (key, area) in (("line:xaxis", :xaxis), ("line:xaxis2", :xaxis2))
			line = slot_of(plan, key)
			@test all(entry -> line.offset + entry[3] >= reach_of(plan, area) - 1e-9, lines[key].data)
		end
		b = export_boxes(sf; width = size[1], height = size[2])
		@test length(b["ann"]) == 4
		@test layout_defects(b) == String[]
		@test !PS._text_restack!(sf)
		# a legend wider than its cell, above the axes
		sl = subplots(1, 3; sync = false)
		for c in 1:3
			plot_scatter!(sl, xs, c .* xs; row = 1, col = c)
		end
		plot_scatter!(sl, xs, [xs, 2 .* xs]; legend = ["first series", "second series"], row = 1, col = 3)
		relayout!(sl; yaxis3_range = [0, 3], yaxis3_dtick = 1.5)
		set_legend!(sl; row = 1, col = 3, position = :outside_top, orientation = :h)
		plan = PS._room_plan(sl; size = size)
		legend = only(d for d in PS._lt_decorations(plan) if d.key == "legend:legend3")
		@test legend.role === :cell_legend
		@test legend.data.lift > 0
		@test slot_of(plan, legend.key).offset + legend.data.lift >= reach_of(plan, :xaxis3) - 1e-9
		b = export_boxes(sl; width = size[1], height = size[2])
		@test length(b["legends"]) == 1
		@test layout_defects(b) == String[]
	end

	@testset "D12: axis labels between cells get room; a user domain wider than that is kept" begin
		xs = collect(range(0, 1; length = 20))
		sf = subplots(1, 2; sync = false)
		plot_scatter!(sf, xs, xs; row = 1, col = 1)
		plot_scatter!(sf, xs, 1000 .* xs; row = 1, col = 2)
		title!(sf, "(a)"; row = 1, col = 1)          # a request: the room is solved
		dom() = PS._layout_axis_domain(pl(sf).layout, :xaxis2)
		ref = dom()[1]
		ylabel!(sf, "y title"; row = 1, col = 2)
		first = dom()[1]
		@test first > ref
		# the room grows with the title (a side shrunk before only grows)
		relayout!(sf; yaxis2_title_font_size = 40)
		PS._finalize_figure!(sf)
		@test dom()[1] > first
		@test PS._finalize_figure!(sf) === false
		plan = plan_of(sf)
		a = plan.areas[:xaxis2]
		@test (dom()[1] - plan.areas[:xaxis].current[1][2]) * plan.Wp >= PS._room_label_px(a.own[:left]) - 1e-6
		# a domain the user narrowed farther is kept
		relayout!(sf; xaxis2_domain = [0.8, 1.0])
		PS._finalize_figure!(sf)
		@test collect(dom()) == [0.8, 1.0]
		# a row gap between the x axis above (axis title) and a title line below:
		# both rows give up height for it
		sr = subplots(2, 1; sync = false)
		plot_scatter!(sr, xs, xs; row = 1, col = 1)
		plot_scatter!(sr, xs, xs; row = 2, col = 1)
		xlabel!(sr, "x title"; row = 1, col = 1)
		title!(sr, "lower panel"; row = 2, col = 1)
		plan = PS._room_plan(sr; size = (300, 200))
		top, bottom = plan.areas[:xaxis].room[:bottom], plan.areas[:xaxis2].room[:top]
		@test top > 0 && bottom > 0
	end
	@testset "v6 K3: the best-position scoring reads the data in place (no copies)" begin
		n = 1_000_000
		xs = collect(range(0, 100; length = n))
		f = plot_scatter(xs, sin.(xs); legend = "data")
		p = pl(f)
		PS._scat_best_legend_position(p)
		@test (@allocated PS._scat_best_legend_position(p)) < 4 * 2^20
		# a list of coordinate vectors has the window of the chained vector: finite values only
		layout = PB.Layout()
		a, b = [1.0, NaN, 3.0], [-2.0, Inf, 0.5]
		@test PS._scat_legend_window(layout, :xaxis, Vector{Float64}[a, b]; padded = false) ==
			PS._scat_legend_window(layout, :xaxis, vcat(a, b); padded = false) == (-2.0, 3.0)
		@test PS._scat_legend_window(layout, :xaxis, Vector{Float64}[Float64[], Float64[]]; padded = false) === nothing
	end

	@testset "v6 S2/Q17/Q28/Z72: the default legend is never over data while a place is free, else outside" begin
		# S2: three rising lines leave the top-left and bottom-right corners free
		f = plot_scatter(1:5, [[1, 2, 3, 4, 5], [2, 3, 4, 5, 6], [0, 1, 2, 3, 4]]; legend = ["a", "b", "c"])
		@test PS._scat_best_legend_position(pl(f)) in (:topleft, :bottomright)
		@test lg(f)[:x] < 0.5 || lg(f)[:yanchor] == "bottom"
		# data on every corner and edge: the legend goes beside the axes ...
		xs = collect(range(0, 1; length = 40))
		function full_figure(; kwargs...)
			fig = plot_scatter(xs, [0 .* xs, 0.25 .+ 0 .* xs, 0.5 .+ 0 .* xs, 0.75 .+ 0 .* xs, 1 .+ 0 .* xs];
				legend = ["a", "b", "c", "d", "e"], kwargs...)
			for k in 1:4
				plot_scatter!(fig, fill(k / 5, 40), xs; mode = "lines", legend = "v$k")
			end
			return fig
		end
		f = full_figure()
		@test PS._scat_best_legend_position(pl(f)) === :outside_right
		@test lg(f)[:x] > 1 && lg(f)[:xanchor] == "left" && !haskey(lg(f), :orientation)
		# ... and below them at a journal column width
		f = full_figure(width = 300, height = 250)
		@test PS._scat_best_legend_position(pl(f)) === :outside_bottom
		@test lg(f)[:yref] == "container" && lg(f)[:orientation] == "h"
		# the room is reserved: the right margin holds the legend after the finalizer ran
		f = full_figure()
		PS._finalize_figure!(f)
		@test sd(pl(f).layout.fields[:margin])[:r] > 50       # beyond the plotly.js margin of the 1.x figures
		@test PS._finalize_figure!(f) === false
		# an appended trace keeps a legend the rule placed following the data; a legend
		# the user placed stays
		f = full_figure()
		plot_scatter!(f, xs, xs; legend = "g")
		@test lg(f)[:x] > 1
		f = full_figure()
		set_legend!(f; position = :topright)
		plot_scatter!(f, xs, xs .^ 2; legend = "g")
		@test lg(f)[:x] < 1 && lg(f)[:xanchor] == "right" && lg(f)[:yanchor] == "top"
		# the centre is never chosen
		f = plot_scatter(xs, [xs, 1 .- xs, 0.5 .+ 0 .* xs, 0.2 .+ 0 .* xs, 0.8 .+ 0 .* xs, 0.35 .+ 0 .* xs, 0.65 .+ 0 .* xs];
			legend = ["a", "b", "c", "d", "e", "f", "g"])
		@test PS._scat_best_legend_position(pl(f)) !== :center
		# Q17: quiver glyphs fill the corners of the field, the legend is not left at the top right
		g = range(-2, 2; length = 9)
		X = [a for a in g, b in g]; Y = [b for a in g, b in g]
		q = plot_quiver(X, Y, -Y, X; sizeref = 1.0, legend = "F", colorby = :magnitude, style = :triangle)
		@test lg(q)[:x] > 1
		@test PS._finalize_figure!(q) === false      # settled after the call: the legend room converged
	end

	@testset "v6 Z72: a cell legend with no free position goes below its cell when its row fits" begin
		xs = collect(range(0, 1; length = 30))
		# a grid of markers over the whole cell, one trace per name
		gx, gy = repeat(xs, 30), repeat(xs, inner = 30)
		function frame_cell!(sf, col; names = ("a", "b"))
			for name in names
				plot_scatter!(sf, gx, gy; mode = "markers", legend = name, row = 1, col = col)
			end
		end
		sf = subplots(1, 2; sync = false)
		frame_cell!(sf, 1)
		plot_scatter!(sf, xs, xs; row = 1, col = 2, legend = "free")
		one, two = lg(sf, :legend), lg(sf, :legend2)
		@test one[:yanchor] == "top" && one[:orientation] == "h" && one[:y] < 0.5   # under the cell
		@test two[:yanchor] == "top" && !haskey(two, :orientation) && two[:y] > 0.5  # a free corner
		# its room is reserved: the cell gave up height, the legend is below its plot area
		PS._finalize_figure!(sf)
		@test PS._finalize_figure!(sf) === false
		bottom = PS._layout_axis_domain(pl(sf).layout, :yaxis)[1]
		@test lg(sf, :legend)[:y] < bottom
		# v7 L10: a legend whose row is wider than its cell goes right of the cell
		# as a column, with its room taken from the cell, when the column takes
		# at most half the cell's width (vm-12: else below it as a column)
		function long_cells(width)
			g = subplots(1, 3; sync = false, width = width)
			for c in 1:3
				frame_cell!(g, c; names = ("a rather long label", "another long one", "a third long label"))
			end
			return g
		end
		ids, xkeys = (:legend, :legend2, :legend3), (:xaxis, :xaxis2, :xaxis3)
		wide = long_cells(1500)          # cells of about 370 px, a 160 px column
		for id in ids
			box = lg(wide, id)
			@test box[:xanchor] == "left" && box[:yanchor] == "top" && get(box, :orientation, "v") == "v"
		end
		PS._finalize_figure!(wide)
		@test PS._finalize_figure!(wide) === false
		for (id, xkey) in zip(ids, xkeys)
			@test lg(wide, id)[:x] >= PS._layout_axis_domain(pl(wide).layout, xkey)[2]   # beside its cell
		end
		narrow = long_cells(700)         # cells of about 175 px
		for (id, xkey) in zip(ids, xkeys)
			box = lg(narrow, id)
			xdom = PS._layout_axis_domain(pl(narrow).layout, xkey)
			@test box[:xanchor] == "center" && box[:yanchor] == "top" && box[:orientation] == "v"
			@test abs(box[:x] - (xdom[1] + xdom[2]) / 2) <= 1e-6                     # below its cell
		end
		PS._finalize_figure!(narrow)
		@test PS._finalize_figure!(narrow) === false
		bottom = PS._layout_axis_domain(pl(narrow).layout, :yaxis)[1]
		@test all(id -> lg(narrow, id)[:y] < bottom, ids)
	end

	@testset "v7: a cell legend placed by the rule keeps following the data after a finalize pass" begin
		# The room providers store an inside legend's position rounded to 6
		# decimals; the rule must still recognise it as its own (chama_a6 (b)).
		xs = 10.0 .^ (0:6)
		sf = subplots(1, 2; sync = false, width_ratios = [1, 1.3], width = 690, height = 270)
		plot_scatter!(sf, [0.0, 1.0], [0.0, 1.0]; row = 1, col = 1)
		plot_scatter!(sf, xs, [1.0, 0.8, 0.6, 0.4, 0.2, 0.1, 0.0]; row = 1, col = 2, legend = "a", xscale = "log")
		plot_scatter!(sf, xs, [0.9, 0.7, 0.5, 0.3, 0.15, 0.05, 0.0]; row = 1, col = 2, legend = "b")
		box = lg(sf, :legend2)
		@test (box[:xanchor], box[:yanchor]) == ("right", "top")              # the free top-right corner
		# where the rule puts it for the final domains, within the room
		# engine's snap (it keeps a legend that would move less than
		# `_FIN_SNAP_PAPER`, so the x the rule wrote may stay unrounded)
		order2, _, domains2, _ = PS._legend_subplot_assignment(pl(sf))
		xdom2, ydom2 = domains2[order2[end]]
		@test PS._legend_placement_matches(box,
			PS._legend_placement(:topright, xdom2, ydom2, sf.legend_inset; figure = false), PS._LEGEND_PLACEMENT_KEYS)
		before = (box[:x], box[:y])
		# the third curve crosses the top-right corner: the legend moves (with
		# an exact comparison it stayed there, taken for a user placement)
		plot_scatter!(sf, xs, [0.0, 0.05, 0.2, 0.4, 0.6, 0.8, 1.0]; row = 1, col = 2, legend = "c")
		p = pl(sf)
		order, ids, domains, _ = PS._legend_subplot_assignment(p)
		xdom, ydom = domains[order[end]]
		best = PS._legend_best_cell_position(p, "legend2", xdom, ydom)
		@test best !== :topright
		want = PS._legend_placement(best, xdom, ydom, sf.legend_inset; figure = false)
		@test PS._legend_placement_matches(lg(sf, :legend2), want, (:xanchor, :yanchor))
		@test (lg(sf, :legend2)[:x], lg(sf, :legend2)[:y]) != before
		# the matcher: numbers within the room engine's snap plus the
		# rounding, everything else equal
		@test PS._legend_placement_matches(Dict(:x => 0.989826), Dict(:x => 0.9898260869565217), (:x,))
		@test PS._legend_placement_matches(Dict(:x => 0.993419), Dict(:x => 0.9934321305841924), (:x,))  # seams-01
		@test PS._LEGEND_PLACEMENT_TOL ≈ PS._FIN_SNAP_PAPER + 1e-6
		@test !PS._legend_placement_matches(Dict(:x => 0.9898), Dict(:x => 0.9898260869565217), (:x,))
		@test !PS._legend_placement_matches(Dict(:xanchor => "left"), Dict(:xanchor => "right"), (:xanchor,))
	end

	@testset "v7: a cell legend placed by the rule follows a range change; one the user placed stays" begin
		# gallery optical_reach (b): the legend was placed for the autorange
		# and stayed there, on the curves, after `xrange!` squeezed them left.
		anchors(sf, id) = (b = lg(sf, id); (b[:xanchor], b[:yanchor], get(b, :orientation, "v")))
		function build()
			sf = subplots(1, 2; sync = false, width = 700, height = 300)
			for (k, c) in enumerate((0.07, 0.10, 0.17))   # the last one reaches the top right
				r = collect(range(0.0, 0.2; length = 21))
				plot_scatter!(sf, r, clamp.(1 .- (r .- c) ./ 0.03, 0, 1); row = 1, col = 1, legend = "n$k")
			end
			plot_scatter!(sf, [0.0, 1.0], [0.0, 1.0]; row = 1, col = 2, legend = "other")
			return sf
		end
		# where the rule puts legend "legend" of the first cell now (its locals
		# are named apart from this testset's: a closure assigns those)
		function rule(fig)
			plot = pl(fig)
			cells, _, cell_domains, _ = PS._legend_subplot_assignment(plot)
			cx, cy = cell_domains[cells[1]]
			position = PS._legend_best_cell_position(plot, "legend", cx, cy)
			return position, PS._legend_placement(position, cx, cy, fig.legend_inset; figure = false)
		end
		sf = build()
		@test "legend" in PS._legend_cell_auto_ids(pl(sf))
		before = anchors(sf, :legend)
		@test before[1:2] != ("right", "top")                          # the autorange is full
		xrange!(sf, (0, 0.6); row = 1, col = 1)                  # the right of the cell is now free
		best, want = rule(sf)
		@test best in (:topright, :right, :bottomright)
		@test PS._legend_placement_matches(lg(sf, :legend), want, (:xanchor, :yanchor, :orientation))
		@test PS._finalize_figure!(sf) === false                       # settled
		# the curves fill the cell again: back where the rule puts it
		xrange!(sf, (0.05, 0.16); row = 1, col = 1)
		best2, want2 = rule(sf)
		@test best2 != best
		@test PS._legend_placement_matches(lg(sf, :legend), want2, (:xanchor, :yanchor, :orientation))
		@test PS._finalize_figure!(sf) === false
		# a position the user gave is kept whatever the range
		sf = build()
		set_legend!(sf; row = 1, col = 1, position = :bottomleft)
		@test !("legend" in something(PS._legend_cell_auto_ids(pl(sf)), Set{String}()))
		xrange!(sf, (0, 0.6); row = 1, col = 1)
		@test anchors(sf, :legend)[1:2] == ("left", "bottom")
		# options without a placement (a title) keep the rule
		sf = build()
		set_legend!(sf; row = 1, col = 1, title = "family")
		@test "legend" in PS._legend_cell_auto_ids(pl(sf))
	end

	@testset "v7: a marker's radius counts when scoring the legend corners" begin
		# A marker whose centre lies just outside the top-right box still covers it.
		fields = Dict{Symbol, Any}(:mode => "markers", :marker => Dict(:size => 10, :line => Dict(:width => 1)))
		@test PS._scat_legend_reach(fields, "markers") == 6.0
		@test PS._scat_legend_reach(Dict{Symbol, Any}(), "lines") == 1.0
		@test PS._scat_legend_reach(Dict{Symbol, Any}(:line => Dict(:width => 4)), "lines+markers") == 3.0
		@test PS._scat_legend_reach(Dict{Symbol, Any}(:marker => Dict(:size => [4, 12, missing])), "markers") == 6.0
	end

	@testset "v6: nothing to place returns at once; legend assignment and box sizes are computed once per plan" begin
		bare = plot_scatter(1:5, 1:5)
		@test isempty(PS._lt_decorations(PS._room_plan(bare; size = (300, 200))))
		sf = subplots(3, 3; sync = false)
		for r in 1:3, c in 1:3
			plot_scatter!(sf, 1:4, (1:4) .* r; row = r, col = c, legend = "s$r$c")
		end
		plan = PS._room_plan(sf; size = (600, 400))
		decorations = PS._lt_decorations(plan)
		@test count(d -> d.role in (:cell_legend, :inside_legend), decorations) == 9
		first_call = PS._lt_legend_assignment(plan)
		@test first_call !== nothing && length(first_call[1]) == 9
		# asked again it is the same answer and is not recomputed
		@test PS._lt_legend_assignment(plan) == first_call
		@test (@allocated PS._lt_legend_assignment(plan)) < 1000
		# the box size is memoized: asked again it is the same and costs nothing
		# (a plan without the memo allocates 13.8 kB for it)
		@test PS._lt_box_size(plan, "legend") == PS._lt_box_size(plan, "legend")
		@test (@allocated PS._lt_box_size(plan, "legend")) < 1000
		# the cell scan gives the assignment the per-trace lookup gave
		order, ids, domains, keys_ = PS._legend_subplot_assignment(pl(sf))
		@test order == ["xy:x|y", "xy:x2|y2", "xy:x3|y3", "xy:x4|y4", "xy:x5|y5", "xy:x6|y6", "xy:x7|y7", "xy:x8|y8", "xy:x9|y9"]
		@test [ids[k] for k in order] == collect(1:9)
		@test length(PS._legend_inset_cells(pl(sf))) == 9
	end

	@testset "v7 style-04: a legend title is drawn at the legend's size in a styled figure" begin
		xs = collect(1.0:5.0)
		size_of(f) = sd(sd(lg(f)[:font]))[:size]
		title_size(f) = sd(sd(sd(lg(f)[:title])[:font]))[:size]
		f = with_style(:nature) do
			g = plot_scatter(xs, [xs, 2 .* xs]; legend = ["alpha", "beta"])
			set_legend!(g; title = "Mode")
			g
		end
		@test title_size(f) == size_of(f)
		@test PS._legend_title_size(pl(f), lg(f)) == size_of(f)
		set_fonts!(f; legend = 6, units = :pt)
		@test size_of(f) ≈ 8 && title_size(f) ≈ 8
		# a size the user gives the title is kept
		relayout!(f; legend_title_font_size = 11)
		set_legend!(f; title = "Mode 2")
		@test title_size(f) == 11
		# :default keeps plotly.js's larger title
		d = plot_scatter(xs, [xs, 2 .* xs]; legend = ["alpha", "beta"])
		set_legend!(d; title = "Mode")
		@test !haskey(sd(sd(lg(d)[:title])), :font)
	end

	@testset "v7 perf-07: an append remembers where it put the legend of the user's figure" begin
		# Keyed by the Plot, the memo was written for the staged copy each
		# call works on: the user's Plot kept the constructor's :topright, and
		# every later call scored the whole figure again (146 KB here).
		x = collect(range(0.0, 10.0; length = 100))
		fig = plot_scatter(x, sin.(x); legend = "s0")
		for k in 1:50
			plot_scatter!(fig, x, sin.(x) .+ k; legend = "s$k")
		end
		placed = get(PS._SCAT_LEGEND_AUTO, PS._scat_legend_memo_key(pl(fig)), nothing)
		@test placed !== nothing && placed !== :topright
		@test PS._scat_legend_is(pl(fig), placed)
		@test PS._scat_legend_state(fig) === :auto
		@test @allocated(PS._scat_legend_state(fig)) < 20_000
		@test PS._scat_legend_memo_key(PS.Plot()) === nothing
	end

	@testset "v7 F1: the cell legend assignment allocates nothing per trace" begin
		# Measured before the fix: 84 KB per call at 200 traces (a boxed key
		# and an untyped tuple per trace), run several times per append; an
		# append with per-subplot legends cost 2.02x one with a figure legend.
		xs = collect(1.0:5.0)
		function grid(n, per)
			f = subplots(1, 2; sync = false, per_subplot_legends = per)
			for k in 1:n
				plot_scatter!(f, xs, xs .+ k; row = 1, col = 1)
			end
			plot_scatter!(f, xs, xs; row = 1, col = 1)
			return f
		end
		assign_bytes(f) = (PS._legend_subplot_assignment(pl(f)); @allocated PS._legend_subplot_assignment(pl(f)))
		small, large = assign_bytes(grid(50, true)), assign_bytes(grid(800, true))
		@test large < small + 16 * 750          # the per-trace key vector only (8 bytes a trace)
		append_bytes(f) = minimum(k -> @allocated(plot_scatter!(f, xs, xs .+ k; row = 1, col = 1)), 1:5)
		@test append_bytes(grid(200, true)) <= 1.5 * append_bytes(grid(200, false))
	end

	@testset "v7 Q27: a cell legend without entries is neither scored nor recorded; its first entry is placed by the rule" begin
		# Before: every append to a grid of unnamed traces scored the cell's
		# hidden legend and recorded it as the rule's (an append to a 6 x 6
		# grid cost 3.4 MB against 1.9 MB, and `layout.meta` kept the record).
		sf = subplots(2, 2; sync = false)
		for r in 1:2, c in 1:2
			plot_scatter!(sf, 1:10, 1:10; row = r, col = c, xlabel = "x", ylabel = "y")
		end
		@test isempty(something(PS._legend_cell_auto_ids(pl(sf)), Set{String}()))
		@test !haskey(pl(sf).layout.fields, :meta) ||
			PS._style_meta_get(PS._style_meta_get(pl(sf).layout.fields[:meta], PS._STYLE_META_KEY), :legend_rule) === nothing
		# The first named trace of a cell: its rising line covers the top
		# right, so the rule takes the box the unnamed traces left at the
		# default corner and records it.
		plot_scatter!(sf, 1:10, 1:10; row = 1, col = 1, legend = "rising")
		@test placed_at(sf, :legend, :topleft)
		@test "legend" in PS._legend_cell_auto_ids(pl(sf))
		@test PS._finalize_figure!(sf) === false
		# A box the user placed while it had no entries stays where it is.
		su = subplots(1, 2; sync = false)
		plot_scatter!(su, 1:10, 1:10; row = 1, col = 1)
		set_legend!(su; row = 1, col = 1, position = :bottomright)
		plot_scatter!(su, 1:10, 1:10; row = 1, col = 1, legend = "rising")
		@test placed_at(su, :legend, :bottomright)
		@test PS._finalize_figure!(su) === false
	end

	@testset "v7 vm-12: a cell legend that fits neither inside nor beside its cell goes below it as a column" begin
		# Twin-y cells of an :ieee 1 x 2 grid: before, the legends stayed
		# inside a plot area narrower than them (x = 0.21 right-anchored,
		# their samples over the left spine and tick labels); a column right
		# of the cell took the room the room engine caps.
		t = collect(0:0.1:10)
		sf = with_style(:ieee) do
			sf = subplots(1, 2; sync = false, specs = fill(Spec(secondary_y = true), 1, 2))
			for c in 1:2
				plot_scatter!(sf, t, sin.(c .* t); row = 1, col = c, legend = "voltage")
				plot_scatter!(sf, t, 1000 .* cos.(t); row = 1, col = c, secondary_y = true, legend = "current")
				ylabel!(sf, "voltage (V)"; row = 1, col = c)
				ylabel!(sf, "current (mA)"; row = 1, col = c, secondary_y = true)
			end
			sf
		end
		for (id, xkey) in ((:legend, :xaxis), (:legend2, :xaxis2))
			d = lg(sf, id)
			xdom = PS._layout_axis_domain(pl(sf).layout, xkey)
			anchor = String(sd(pl(sf).layout.fields[xkey])[:anchor])    # the primary y of the cell
			ydom = PS._layout_axis_domain(pl(sf).layout, Symbol("yaxis", anchor[2:end]))
			@test d[:yanchor] == "top" && d[:y] < ydom[1]                    # below the cell
			@test d[:xanchor] == "center" && xdom[1] < d[:x] < xdom[2]       # under its own plot area
			@test get(d, :orientation, "v") == "v"                           # a column: no row run under the neighbour
		end
		@test PS._finalize_figure!(sf) === false
	end

	@testset "v7: a path shape (ellipse!, polygon!) counts when scoring the legend corners" begin
		# gallery mdd_shell_field (b): the cell legend sat on a dotted ellipse!,
		# a path shape the rule did not read
		@test PS._scat_legend_path_pieces("M0,0 L1,0 L1,1 Z M2,2 H3 V4") ==
			[([0.0, 1.0, 1.0, 0.0], [0.0, 0.0, 1.0, 0.0], true), ([2.0, 3.0, 3.0], [2.0, 2.0, 4.0], false)]
		@test PS._scat_legend_path_pieces("M0,0 C1,1 2,2 3,-1.5e-1") == [([0.0, 3.0], [0.0, -0.15], false)]
		@test PS._scat_legend_path_pieces("m0,0 l1,1") === nothing          # relative: not read
		@test PS._scat_legend_path_pieces("M0,0 L1") === nothing
		@test PS._scat_legend_path_pieces(nothing) === nothing
		xs = collect(range(0, 1; length = 20))
		fig = plot_scatter(xs, 0.2 .* xs; legend = "low", yrange = [0, 1])   # the top right is free
		@test PS._scat_best_legend_position(pl(fig)) === :topright
		ellipse!(fig, 0.85, 0.85, 0.12, 0.12)
		@test PS._scat_best_legend_position(pl(fig)) !== :topright
	end

	@testset "v7 vm-06: a polar legend with no free corner goes beside the disk" begin
		th = collect(range(0, 2pi; length = 361))
		build() = plot_scatterpolar([th, th], [1 .+ cos.(th), 0.5 .+ 0.5 .* abs.(sin.(2 .* th))];
			thetaunit = "radians", legend = ["cardioid", "rose"])
		# theta in radians is scored (it was not: the legend kept the top right
		# corner, on the "1/4 π" tick label, under :ieee and :nature)
		p = pl(build())
		@test PS._legend_best_polar_position(p, eachindex(p.data), :polar, 300.0, 200.0, (110.0, 50.0)) !== nothing
		# the roomy default figure: its free top right corner
		box = lg(build())
		@test (box[:xanchor], box[:yanchor]) == ("right", "top") && box[:x] < 1
		for style in (:ieee, :nature)
			fig = with_style(build, style)
			box = lg(fig)
			@test box[:xanchor] == "left" && box[:x] > 1                  # beside the disk
			PS._finalize_figure!(fig)
			@test PS._finalize_figure!(fig) === false
		end
		# the same data in a polar cell of a journal grid
		sf = with_style(:ieee) do
			g = subplots(1, 2; sync = false, specs = [Spec() Spec(kind = "polar")])
			plot_scatter!(g, collect(0:0.1:1), collect(0:0.1:1); row = 1, col = 1, legend = "line")
			plot_scatterpolar!(g, [th, th], [1 .+ cos.(th), 0.5 .+ 0.5 .* abs.(sin.(2 .* th))];
				thetaunit = "radians", legend = ["cardioid", "pattern"], row = 1, col = 2)
			g
		end
		polar_x = sd(sd(pl(sf).layout.fields[:polar])[:domain])[:x]
		@test lg(sf, :legend2)[:xanchor] == "left" && lg(sf, :legend2)[:x] >= polar_x[2]
		@test PS._finalize_figure!(sf) === false
	end

	@testset "v7 vm-14: a reference line with a legend entry moves the rule's legend off it" begin
		t = collect(0.0:1:200)
		y = -10 .+ 2 .* sin.(t ./ 15)                      # the lower part of the y range
		build() = plot_scatter(t, y; legend = "signal", xlabel = "sample", ylabel = "level", yrange = (-14, 2))
		# the same line as a trace: the rule's answer
		ref = build()
		plot_scatter!(ref, [185.0, 185.0], [-14.0, 2.0]; legend = "event")
		@test !PS._scat_legend_is(pl(ref), :topright)
		for style in (:default, :ieee)
			fig = with_style(style) do
				f = build()
				vline!(f, 185; dash = "dot", legend = "event")
				f
			end
			# before: still top right, on the line (x = 0.98)
			@test !PS._scat_legend_is(pl(fig), :topright)
			@test PS._scat_legend_is(pl(fig), something(PS._scat_best_legend_position(pl(fig)), :topright))
		end
		# a legend the user placed stays where it is
		fig = build()
		set_legend!(fig; position = :topright)
		vline!(fig, 185; legend = "event")
		@test PS._scat_legend_is(pl(fig), :topright)
	end

	@testset "v7 vm-05/style-03: bars, boxes, violins, dates and categories are scored" begin
		# Unit pieces: plotly.js date and category coordinates.
		@test PS._scat_legend_date_ms("2024-01-01") == 1_704_067_200_000
		@test PS._scat_legend_date_ms(Dates.Date(2024, 1, 1)) == 1_704_067_200_000
		@test PS._scat_legend_date_ms("2024-01-01 12:30:15.5") == 1_704_067_200_000 + 1000 * (12 * 3600 + 30 * 60 + 15.5)
		@test PS._scat_legend_date_ms("2024-13-01") === nothing && PS._scat_legend_date_ms("dose 1") === nothing
		@test PS._scat_legend_autotype([1.0, 2.0]) === :linear
		@test PS._scat_legend_autotype(["1", "2.5"]) === :linear                # numeric strings are numbers
		@test PS._scat_legend_autotype(["control", "dose 1"]) === :category
		@test PS._scat_legend_autotype([Dates.Date(2024, 1, 1), Dates.Date(2024, 2, 1)]) === :date
		@test PS._scat_legend_autotype(Any["2024-01-01", "2024-01-02"]) === :date
		@test PS._scat_legend_category_name(2.0) == "2" && PS._scat_legend_category_name("a") == "a"
		lay(; fields...) = PB.Layout(; fields...)
		@test PS._scat_legend_categories(lay(), :xaxis, (["b", "a"], ["c", "a"])) == Dict("b" => 0, "a" => 1, "c" => 2)
		@test PS._scat_legend_categories(lay(xaxis = PB.attr(categoryorder = "category ascending")), :xaxis, (["b", "a"],)) ==
			Dict("a" => 0, "b" => 1)
		@test PS._scat_legend_categories(lay(xaxis = PB.attr(categoryorder = "array", categoryarray = ["z", "b"])), :xaxis,
			(["b", "a"],)) == Dict("z" => 0, "b" => 1, "a" => 2)
		@test PS._scat_legend_categories(lay(xaxis = PB.attr(categoryorder = "total ascending")), :xaxis, (["b"],)) === nothing

		# Figures of the findings: before, every one kept the top-right corner,
		# over the bars, the violin "c", the date curve's end and "dose 3".
		days = collect(Dates.Date(2024, 1, 1):Dates.Day(1):Dates.Date(2024, 6, 30))
		walk = collect(range(0, 18; length = length(days))) .+ sin.(1:length(days))
		build = Dict(
			"grouped bars" => () -> plot_bar(["Si", "Ge", "GaAs", "InP"],
				[[3.1, 4.0, 2.2, 5.1], [2.5, 3.6, 3.1, 4.4], [1.9, 2.8, 2.7, 3.9]]; legend = ["300 K", "200 K", "77 K"]),
			"style-03 bars" => () -> plot_bar(["A", "B", "C"], [[1.0, 2.0, 3.0], [1.5, 2.5, 3.5], [2.0, 3.0, 4.0]];
				legend = ["method 1", "method 2", "method 3"]),
			"stacked bars" => () -> plot_bar(["A", "B", "C", "D"], [[1.0, 2.0, 3.0, 4.0], [1.0, 1.0, 1.0, 1.0]];
				legend = ["base", "extra"], barmode = "stack"),
			"violins" => () -> plot_violin([[-3.0, -1.0, 0.0, 1.0, 3.3], [0.0, 0.5, 1.0, 1.5, 2.0], [-5.0, -1.0, 1.0, 2.5, 6.3]];
				legend = ["a", "b", "c"], points = false),
			"boxes" => () -> plot_box([[-2.0, 0.0, 0.5, 2.5], [-1.0, 1.0, 1.5, 3.5], [0.5, 2.5, 3.5, 5.5]]; legend = ["a", "b", "c"]),
			"date axis" => () -> plot_scatter(days, walk; legend = "station A"),
			"category axis" => () -> plot_scatter(["control", "dose 1", "dose 2", "dose 3"], [1.0, 1.6, 2.3, 3.0];
				mode = "markers", legend = "wild type"),
		)
		for (name, builder) in build, style in (:default, :ieee, :aip)
			fig = with_style(builder, style)
			p = pl(fig)
			# the first candidate, top right, covers data; an inside answer is
			# a free one (the rule goes outside when none is)
			pos = PS._scat_best_legend_position(p)
			@test pos !== nothing && pos !== :topright
			@test pos in PS._SCAT_LEGEND_POSITIONS || pos in PS._SCAT_LEGEND_OUTSIDE_POSITIONS
			@test PS._scat_legend_is(p, pos)
			@test PS._finalize_figure!(fig) === false
		end
		# The rectangles: a bar of the stack starts where the one below ends,
		# grouped bars share their slot, horizontal bars swap the axes.
		scored(fig) = begin
			p = pl(fig)
			series = PS._ScatLegendSeries[]
			ok, xpadded, xzero = PS._scat_legend_block_series!(series, Float64[], Dict{Symbol, Bool}(), Set{Symbol}(), p,
				[(t.fields, String(t.fields[:type]), :yaxis) for t in p.data], :xaxis,
				(key, letter) -> PS._scat_legend_axis(p, eachindex(p.data), key, letter))
			ok, series, xzero
		end
		ok, series, _ = scored(plot_bar(["A", "B"], [[1.0, 2.0], [3.0, 4.0]]; barmode = "stack"))
		@test ok && length(series) == 2
		@test series[2][3] == [1.0, 4.0, 2.0, 6.0]                    # from the first series' tops
		@test series[1][2] ≈ [-0.4, 0.4, 0.6, 1.4]                    # bargap 0.2 of a 1-wide slot
		ok, series, _ = scored(plot_bar(["A", "B"], [[1.0, 2.0], [3.0, 4.0]]))      # group
		@test ok && series[1][2] ≈ [-0.4, 0.0, 0.6, 1.0] && series[2][2] ≈ [0.0, 0.4, 1.0, 1.4]
		ok, series, xzero = scored(plot_bar([2.0, 5.0], ["a", "b"]; orientation = "h"))
		@test ok && xzero && series[1][2] == [0.0, 2.0, 0.0, 5.0] && series[1][3] ≈ [-0.4, 0.4, 0.6, 1.4]
		# not read: the legend keeps the corner the user or the default gave it
		@test PS._scat_legend_axis(pl(plot_scatter(1:3, 1:3)), 1:1, :xaxis, :x).kind === :linear
		h = plot_histogram(randn(200); legend = "samples")                      # binned by plotly.js
		@test PS._scat_best_legend_position(pl(h)) === nothing
		# a legend the user placed stays
		fig = plot_bar(["A", "B"], [1.0, 2.0]; legend = "v")
		set_legend!(fig; position = :topright)
		plot_bar!(fig, ["A", "B"], [3.0, 4.0]; legend = "w")
		@test PS._scat_legend_is(pl(fig), :topright)
	end

	@testset "v7 vm-01: a horizontal legend is given the rows plotly.js wraps it into" begin
		# The room above the axes was estimated for one row at the layout
		# margins' plot width (328 px) while plotly.js wraps at the plot width
		# after the axes' automargins (286 px): two rows (48 px), so plotly.js
		# pushed the top margin while drawing and, with MathJax entries, drew
		# the curves 19 px off their ticks in the export.
		xs = collect(range(0, 10; length = 100))
		fig = with_style(:ieee) do
			f = plot_scatter(xs, [sin.(xs), cos.(xs), sin.(xs) .* cos.(xs), 0.3 .* xs .- 1.5];
				legend = ["\$\\sin x\$", "\$\\cos x\$", "product", "linear trend"], xlabel = "x", ylabel = "y")
			set_legend!(f; position = :outside_top)
			f
		end
		p = pl(fig)
		plan = PS._room_plan(p)
		@test PS._lt_box_size(plan, "legend")[2] >= 48 - 1                 # two rows
		@test PS._legend_box_size(p, "legend"; wrap = 1000.0)[2] < 40         # one row when it fits
		# the room above the plot holds the legend: top margin >= its height
		# and its offset above the axes
		@test sd(p.layout.fields[:margin])[:t] >= 48
		# plotly.js' horizontal wrap (entries per row, rows): one row of own
		# widths when it fits, else the widest entry + gap per entry
		@test PS._legend_wrap([50.0, 60.0], 0.0, 200.0) == (2, 1)
		@test PS._legend_wrap([50.0, 60.0, 70.0, 80.0], 0.0, 200.0) == (2, 2)   # wrapped: widest + gap per entry
		@test PS._legend_wrap([50.0, 60.0, 70.0, 80.0], 0.0, 60.0) == (1, 4)
		@test PS._legend_wrap(Float64[], 0.0, 60.0) == (0, 0)
	end

	@testset "r1 vm-stackleg: numeric strings are scored as the numbers plotly.js draws" begin
		years = ["2019", "2020", "2021", "2022", "2023"]
		stacks = [[12.0, 15, 18, 22, 25], [5.0, 6, 8, 9, 12], [3.0, 3, 4, 6, 7], [1.0, 2, 2, 3, 4]]
		names = ["solar", "wind", "hydro", "geothermal"]
		for style in (:default, :ieee), mode in ("stack", "group")
			f, g = with_style(style) do
				plot_bar(years, stacks; barmode = mode, legend = names, ylabel = "GW"),
				plot_bar([2019, 2020, 2021, 2022, 2023], stacks; barmode = mode, legend = names, ylabel = "GW")
			end
			# the position of the same data given as numbers, not the covered top right
			best = with_style(() -> PS._scat_best_legend_position(pl(f)), style)
			@test best !== nothing && best === with_style(() -> PS._scat_best_legend_position(pl(g)), style)
			@test (lg(f)[:x], lg(f)[:y], lg(f)[:xanchor]) == (lg(g)[:x], lg(g)[:y], lg(g)[:xanchor])
			@test lg(f)[:xanchor] != "right"
			@test PS._finalize_figure!(f) === false
		end
		xs = collect(0.0:0.25:4.0)
		f = plot_scatter(string.(xs), [xs, fill(4.0, length(xs))]; legend = ["rising", "flat"], mode = "markers")
		g = plot_scatter(xs, [xs, fill(4.0, length(xs))]; legend = ["rising", "flat"], mode = "markers")
		@test PS._scat_best_legend_position(pl(g)) !== nothing
		@test PS._scat_best_legend_position(pl(f)) === PS._scat_best_legend_position(pl(g))
		# plotly.js `cleanNumber`: thousands separators and currency signs go,
		# text and non-finite values are no number (a gap)
		@test PS._scat_legend_numeric_string(" \$1,200 ") == 1200.0
		@test PS._scat_legend_numeric_string("2e3") == 2000.0
		@test PS._scat_legend_numeric_string("Inf") === nothing
		@test PS._scat_legend_numeric_string("n/a") === nothing
		@test PS._scat_legend_numeric_string("  ") === nothing
		@test isequal(PS._scat_legend_axis_coords(Any["1", "n/a", 3, missing], PS._ScatLegendAxis(:linear)), [1.0, NaN, 3.0, NaN])
		@test PS._scat_legend_axis_coords(["10", "100"], PS._ScatLegendAxis(:log)) == [1.0, 2.0]
		# strings only where the axis is known to be numeric
		@test PS._scat_legend_coords(["1", "2"], false) === nothing
		@test PS._scat_legend_coords(["1", "2"], false; strings = true) == [1.0, 2.0]
		# a Vector{Float64} is not copied
		v = rand(10)
		@test PS._scat_legend_coords(v, false; strings = true) === v
	end

	@testset "r1 numerics-09: the violin bandwidth replica is plotly.js'" begin
		function rendered_bandwidths(fig)
			sp = to_syncplot(PB.Plot(deepcopy(pl(fig).data), deepcopy(pl(fig).layout)); show = false)
			try
				backend = PS._syncplot_backend(sp)
				divid = PS._json_js(sp.divid)
				script = "(() => { const gd = document.getElementById($divid); " *
					"if (!gd || !gd.calcdata) return null; " *
					"return JSON.stringify(gd.calcdata.map(c => c[0].bandwidth)); })()"
				for _ in 1:1200
					raw = Base.invokelatest(() -> backend.run(sp.window, script))
					(raw === nothing || raw == "null") || return Float64.(PB.JSON.parse(String(raw)))
					sleep(0.05)
				end
				error("the violins did not render")
			finally
				close(sp)
			end
		end
		# a fixed pseudo-random stream (splitmix64): the same draws everywhere
		state = Ref(UInt64(0x5eed))
		draw() = begin
			state[] += 0x9e3779b97f4a7c15
			z = state[]
			z = (z ⊻ (z >> 30)) * 0xbf58476d1ce4e5b9
			z = (z ⊻ (z >> 27)) * 0x94d049bb133111eb
			z ⊻= z >> 31
			Float64(z >> 11) / Float64(UInt64(1) << 53)
		end
		# skewed samples (where the IQR, not the deviation, decides), odd and even n
		samples = [[draw()^3 * 10 for _ in 1:n] for n in (15, 40, 200, 7, 9, 8)]
		methods = ("linear", "exclusive", "inclusive", "linear", "exclusive", "inclusive")
		fig = PB.Plot([PB.violin(y = s, name = "v$(i)", quartilemethod = m)
			for (i, (s, m)) in enumerate(zip(samples, methods))])
		drawn = rendered_bandwidths(fig)
		@test length(drawn) == length(samples)
		for (i, trace) in enumerate(fig.data)
			replica = PS._scat_legend_violin_bandwidth(trace.fields, Float64.(samples[i]))
			@test isapprox(replica, drawn[i]; rtol = 1e-9)
		end
		# a one-value sample and an explicit bandwidth as plotly.js takes them
		@test PS._scat_legend_violin_bandwidth(Dict{Symbol, Any}(), [2.0, 2.0]) == 0.0
		@test PS._scat_legend_violin_bandwidth(Dict{Symbol, Any}(:bandwidth => 1e-9), [0.0, 1.0]) == 1e-4
	end

	@testset "r1 dependents-02: a cell legend is scored at the inset it is drawn at" begin
		h = [16.25, 10.833, 7.222, 5.417, 3.611, 2.708, 1.806]
		err = [5.44e-4 9.78e-4 2.45e-3 8.96e-3; 2.40e-4 4.32e-4 1.08e-3 3.92e-3; 1.05e-4 1.89e-4 4.72e-4 1.71e-3;
			5.79e-5 1.04e-4 2.60e-4 9.41e-4; 2.42e-5 4.35e-5 1.08e-4 3.93e-4; 1.24e-5 2.23e-5 5.55e-5 2.01e-4;
			3.96e-6 7.11e-6 1.77e-5 6.42e-5]
		lx = log10.(h)
		function convergence(inset)
			sf = subplots(1, 1; sync = false, legend_position = :topright, legend_inset = inset)
			for j in 1:4
				plot_scatter!(sf, lx, log10.(err[:, j]); mode = "lines+markers", legend = "series $j")
			end
			xrange!(sf, [0.2, 1.4])
			yrange!(sf, [-6.2, -1.8])
			return sf
		end
		for inset in ((0.02, 0.03), (0.02, 0.45), (0.3, 0.1))
			sf = convergence(inset)
			p = pl(sf)
			@test "legend" in something(PS._legend_cell_auto_ids(p), Set())     # placed by the rule
			@test PS._finalize_figure!(sf) === false
			# the drawn box covers no marker of the data
			b = export_boxes(sf; width = 1050, height = 567)
			@test length(b["legends"]) == 1
			@test !any(pt -> overlaps(b["legends"][1], pt), b["points"])
		end
		# the candidate boxes follow the inset (clamped as `_legend_anchor` clamps it)
		k = findfirst(==(:topleft), PS._SCAT_LEGEND_POSITIONS)
		@test all(PS._legend_candidate_boxes(0.2, 0.2, (0.02, 0.45))[k] .≈ (0.02, 0.22, 0.35, 0.55))
		@test PS._legend_candidate_boxes(0.2, 0.2, (0.02, 0.8))[k][4] ≈ 0.51
		@test PS._legend_candidate_boxes(0.2, 0.2) == PS._legend_candidate_boxes(0.2, 0.2, PS._DEFAULT_LEGEND_INSET[])
	end

	@testset "r1 dependents-01: the default figure legend of a grid goes outside the cells" begin
		function covered(style)
			with_style(style) do
				sf = subplots(1, 2; sync = false, per_subplot_legends = false)
				plot_scatter!(sf, [0.0, 1, 2, 3], [0.0, 0.5, 1.0, 0.2]; row = 1, col = 1, legend = "left data")
				xs = collect(range(0, 1; length = 200))
				plot_scatter!(sf, xs, xs; row = 1, col = 2, legend = "right diagonal")
				plot_scatter!(sf, xs, 0.9 .+ 0.05 .* sin.(20 .* xs); row = 1, col = 2, mode = "markers", legend = "right band")
				sf
			end
		end
		sf = covered(:default)
		@test lg(sf)[:xanchor] == "left" && lg(sf)[:x] > 1                # right of the grid
		@test PS._finalize_figure!(sf) === false
		b = export_boxes(sf; width = 700, height = 350)
		@test length(b["legends"]) == 1
		@test !any(plot -> overlaps(b["legends"][1], plot), b["plots"])
		@test all(L -> L[3] <= b["W"] + 0.5, b["legends"])
		# a journal column: below the grid
		sj = covered(:ieee)
		@test lg(sj)[:yanchor] == "bottom" && lg(sj)[:yref] == "container" && lg(sj)[:y] == 0
		@test PS._finalize_figure!(sj) === false
		bj = with_style(() -> export_boxes(sj), :ieee)
		@test length(bj["legends"]) == 1
		@test !any(plot -> overlaps(bj["legends"][1], plot), bj["plots"])
		@test all(L -> L[4] <= bj["H"] + 0.5, bj["legends"])
		# a position the user gives is kept, inside the grid included
		sk = subplots(1, 2; sync = false, per_subplot_legends = false)
		plot_scatter!(sk, [0.0, 1], [0.0, 1]; row = 1, col = 2, legend = "a")
		set_legend!(sk; position = :topright)
		@test lg(sk)[:x] < 1 && lg(sk)[:xanchor] == "right"
		sl = subplots(1, 2; sync = false, per_subplot_legends = false, legend_position = :bottomleft)
		plot_scatter!(sl, [0.0, 1], [0.0, 1]; row = 1, col = 1, legend = "a")
		@test lg(sl)[:xanchor] == "left" && lg(sl)[:x] < 0.5
		# set_legend! without a position keeps the default figure legend outside
		sm = subplots(1, 2; sync = false, per_subplot_legends = false)
		plot_scatter!(sm, [0.0, 1], [0.0, 1]; row = 1, col = 2, legend = "a")
		set_legend!(sm; frame = false)
		@test lg(sm)[:x] > 1 && lg(sm)[:xanchor] == "left"
		@test PS._finalize_figure!(sm) === false
		# another default position turns it off
		original = get_default_legend_position()
		try
			set_default_legend_position!(:bottomright)
			sn = subplots(1, 2; sync = false, per_subplot_legends = false, legend_position = :topright)
			plot_scatter!(sn, [0.0, 1], [0.0, 1]; row = 1, col = 2, legend = "a")
			@test lg(sn)[:x] < 1
		finally
			set_default_legend_position!(original)
		end
	end

	@testset "r1 seams-01: the legend of a right-edge heatmap cell follows the rule" begin
		hx = range(0, 1; length = 30); hy = range(0, 1; length = 20)
		Z(k) = [k * sin(3a) * cos(2b) for a in hx, b in hy]
		for ncol in (2, 3), style in (:ieee, :default)
			sf = with_style(style) do
				sf = subplots(1, ncol; sync = false)
				for c in 1:ncol
					plot_heatmap!(sf, hx, hy, Z(c); row = 1, col = c)
					plot_scatter!(sf, collect(hx), 0.5 .+ 0.4 .* sin.(8 .* hx); row = 1, col = c, legend = "model")
					plot_scatter!(sf, collect(hx), 0.5 .+ 0.4 .* cos.(8 .* hx); row = 1, col = c, legend = "measured")
				end
				sf
			end
			p = pl(sf)
			order, ids, domains, _ = PS._legend_subplot_assignment(p)
			auto = something(PS._legend_cell_auto_ids(p), Set())
			for key in order
				id = PS._legend_id(ids[key])
				xdom, ydom = domains[key]
				@test id in auto                                            # every cell: the rule's
				# where the rule scores one (a heatmap cell is not scored: the
				# legend keeps the default corner or the outside place its size
				# gave it)
				best = PS._legend_best_cell_position(p, id, xdom, ydom; inset = sf.legend_inset)
				best === nothing && continue
				want = PS._legend_rule_placement(p, id, best, xdom, ydom, sf.legend_inset)
				@test PS._legend_placement_matches(lg(sf, PS._legend_symbol(ids[key])), want, (:xanchor, :yanchor))
			end
			@test PS._finalize_figure!(sf) === false
		end
	end

	@testset "r1 vm-03: a panel label beside a math cell title is drawn on the page" begin
		xs = range(0, 1; length = 40)
		hx = range(0, 4; length = 81); hy = range(0, 2; length = 41)
		U = [abs(sin(2a) * cos(3b)) for a in hx, b in hy]
		sf = with_style(:ieee) do
			sf = subplots(2, 2; sync = false, subplot_titles = ["Mesh \$h = 0.1\$", "Mesh \$h = 0.05\$", "Error map", "Convergence"])
			plot_scatter!(sf, xs, sin.(4xs); row = 1, col = 1, legend = "\$u_h\$")
			plot_scatter!(sf, xs, sin.(4xs); row = 1, col = 2)
			plot_heatmap!(sf, hx, hy, U; row = 2, col = 1)
			plot_scatter!(sf, xs, xs .^ 2; row = 2, col = 2)
			panel_labels!(sf)
			sf
		end
		@test PS._finalize_figure!(sf) === false
		b = with_style(() -> export_boxes(sf), :ieee)
		@test length(b["ann"]) == 8
		# every title and label inside the figure, none over another or a tick label
		@test all(a -> a[1] >= -0.5 && a[3] <= b["W"] + 0.5 && a[2] >= -0.5, b["ann"])
		@test !any(overlaps(b["ann"][i], b["ann"][j]) for i in 1:8, j in 1:8 if i < j)
		@test !any(overlaps(a, t) for a in b["ann"], t in b["ticks"])
	end

	@testset "r1 V3: an annotation at an axes edge clears the inward ticks by half an em (rendered)" begin
		for style in (:ieee, :aps, :aip)
			f = with_style(() -> plot_scatter([0.0, 1.0], [0.0, 1.0]; xlabel = "x", ylabel = "y"), style)
			annotate!(f, 1, 0.5, "right note"; coords = :axes, showarrow = false, anchor = :right)
			annotate!(f, 0, 0.5, "left note"; coords = :axes, showarrow = false, anchor = :left)
			annotate!(f, 0.5, 1, "top note"; coords = :axes, showarrow = false, anchor = :top)
			annotate!(f, 0.5, 0, "bottom note"; coords = :axes, showarrow = false, anchor = :bottom)
			@test PS._finalize_figure!(f) === false
			L = pl(f).layout.fields
			len = Float64(sd(L[:yaxis])[:ticklen])
			@test len == Float64(sd(L[:xaxis])[:ticklen]) && len > 0
			@test sd(L[:yaxis])[:ticks] == "inside" && sd(L[:yaxis])[:mirror] in ("ticks", "all", "allticks")
			em = Float64(sd(L[:font])[:size])
			b = with_style(() -> export_boxes(f), style)
			@test length(b["plots"]) == 1 && length(b["ann"]) == 4
			frame = b["plots"][1]
			right, left, top, bottom = b["ann"]
			# the glyph boxes keep the tick plus half an em from the frame (1 px
			# for the frame line and the renderer's rounding)
			need = len + em / 2 - 1
			@test frame[3] - right[3] >= need
			@test left[1] - frame[1] >= need
			@test top[2] - frame[2] >= need
			@test frame[4] - bottom[4] >= need
			# and stay in the plot area
			@test all(a -> a[1] >= frame[1] && a[3] <= frame[3] && a[2] >= frame[2] && a[4] <= frame[4], b["ann"])
		end
	end

	@testset "r1 layout-fuzz-15: outside bottom panel labels sit by their cells, clear of a shared bottom bar" begin
		hx = collect(range(0.0, 3.0; length = 30)); hy = collect(range(0.0, 2.0; length = 20))
		Z = [sin(2a) * cos(3b) for a in hx, b in hy]
		lx = collect(range(0.0, 1.0; length = 30))
		for style in (:default, :ieee), line_cell in (false, true)
			sf = with_style(style) do
				sf = subplots(2, 2; sync = false)
				for r in 1:2, c in 1:2
					if line_cell && (r, c) == (2, 2)
						plot_scatter!(sf, lx, lx; row = r, col = c, xlabel = "x")
					else
						plot_heatmap!(sf, hx, hy, Z; row = r, col = c, xlabel = "x")
					end
				end
				shared_colorbar!(sf; side = :bottom)
				panel_labels!(sf; outside = true, position = :bottomleft)
				sf
			end
			@test PS._finalize_figure!(sf) === false
			b = with_style(() -> export_boxes(sf), style)
			@test length(b["ann"]) == 4 && length(b["colorbars"]) == 1 && length(b["plots"]) == 4
			bar = b["colorbars"][1]
			lower = sort(b["ann"]; by = a -> a[2])[3:4]          # (c) and (d)
			plot_bottom = maximum(p[4] for p in b["plots"])
			xtitles = filter(t -> t[2] > plot_bottom - 1, b["xtitle"])
			for label in lower
				@test !overlaps(label, bar)
				@test label[4] <= bar[2] + 0.5                     # between its axes and the bar
				@test label[2] >= plot_bottom                      # below its plot area
				@test !any(t -> overlaps(label, t), xtitles)
				@test label[4] <= b["H"] + 0.5
			end
			# both labels of the row on one line
			@test abs(lower[1][2] - lower[2][2]) <= 1
		end
	end

	@testset "r1 errors-inputs-03: a default legend wider than the room beside the axes keeps a plot area" begin
		for n in (60, 100, 200, 1000)
			name = repeat("abcdefghij", n ÷ 10)
			p = plot_scatter([1.0, 2, 3], [1.0, 4, 9]; legend = name)
			@test PS._finalize_figure!(p) === false
			e = PS._finalize_export_copy(p, (width = 700, height = 500))
			m = sd(e.layout.fields[:margin])
			@test 700 - m[:l] - m[:r] >= 300                                 # 1 px at 100 chars before
			@test 500 - m[:t] - m[:b] >= 150
			@test PS._finalize_figure!(p) === false
		end
		# 100 characters fit below the axes; 1000 do not and stay inside
		p = plot_scatter([1.0, 2, 3], [1.0, 4, 9]; legend = repeat("abcdefghij", 10))
		@test lg(p)[:yanchor] == "bottom" && lg(p)[:yref] == "container" && lg(p)[:y] == 0
		q = plot_scatter([1.0, 2, 3], [1.0, 4, 9]; legend = repeat("abcdefghij", 100))
		@test 0 <= lg(q)[:x] <= 1 && 0 <= lg(q)[:y] <= 1
		# the choice: right of the axes while the legend is at most half the
		# figure wide, below them while its widest entry fits, else inside
		@test PS._scat_outside_legend_fit(560.0, 700.0, (80.0, 60.0)) === :outside_right
		@test PS._scat_outside_legend_fit(560.0, 700.0, (400.0, 60.0)) === :outside_bottom
		@test PS._scat_outside_legend_fit(250.0, 336.0, (300.0, 60.0)) === :outside_bottom
		@test PS._scat_outside_legend_fit(560.0, 700.0, (800.0, 60.0)) === nothing
		@test PS._scat_outside_legend_fit(560.0, 700.0, nothing) === :outside_right
	end

	@testset "r1: ncols counts the plot area a moved outside legend gives back" begin
		# An outside legend raised the right margin; the call that places it
		# above the grid with two columns sizes them on the plot area the
		# figure has once the margin is given back (it got one column, at
		# 327 of 590 px, in the chama_a2 recreation).
		names = ["macroelement, unit square", "mixed enhanced strain, unit square",
			"macroelement, Cook's membrane", "mixed enhanced strain, Cook's membrane"]
		for first in (nothing, :outside_right)
			sf = subplots(1, 2; sync = false, per_subplot_legends = false)
			figsize!(sf, 7.2, 4.0; units = :in)
			for c in 1:2
				plot_scatter!(sf, [1.0, 2, 3], [1.0, 4, 9] .* c; row = 1, col = c)
			end
			for name in names
				legend_entry!(sf, name; color = "red", legend_target = :figure)
			end
			first === nothing || set_legend!(sf; position = first, legend_target = :figure)
			@test PS._finalize_figure!(sf) === false
			m = sd(pl(sf).layout.fields[:margin])
			@test m[:r] > 150                                               # the legend's room
			@test_logs min_level = Base.CoreLogging.Warn set_legend!(sf; position = (0.5, 1.09),
				xanchor = "center", yanchor = "bottom", ncols = 2, frame = false, legend_target = :figure)
			groups = [t.fields[:legendgroup] for t in pl(sf).data if haskey(t.fields, :legendgroup)]
			@test sort(unique(groups)) == ["plotlysupply:col:legend:c:1/2", "plotlysupply:col:legend:c:2/2"]
			@test PS._finalize_figure!(sf) === false
			@test sd(pl(sf).layout.fields[:margin])[:r] < 60                # given back
			# drawn: two rows of two entries, inside the figure
			b = export_boxes(sf)
			box = only(b["legends"])
			@test box[4] - box[2] < 3 * 18 && box[1] >= 0 && box[3] <= b["W"]
		end
	end

	@testset "r1 layout-fuzz-07: a panel title wider than its line is broken into lines (rendered)" begin
		xs = collect(range(0.0, 1.0; length = 40))
		long = "A rather long panel title for a cell"
		title_of(sf, r, c) = only(a for a in sd.(pl(sf).layout.fields[:annotations]) if get(a, :name, "") == "plotlysupply:title:$(r):$(c)")
		function grid(style, align)
			with_style(style) do
				sf = subplots(2, 2; sync = false)
				for r in 1:2, c in 1:2
					plot_scatter!(sf, xs, xs .^ (r + c); row = r, col = c, xlabel = "x", ylabel = "y")
				end
				title!(sf, long; row = 1, col = 1, align = align)
				title!(sf, "Second panel, also long-ish title"; row = 1, col = 2, align = align)
				panel_labels!(sf)
				style === :default && figsize!(sf, :ieee; columns = 1, aspect = 0.8)
				sf
			end
		end
		for style in (:default, :ieee), align in (:right, :center, :left)
			sf = grid(style, align)
			@test PS._finalize_figure!(sf) === false
			b = with_style(() -> export_boxes(sf), style)
			@test length(b["ann"]) == 6
			# every title and label inside the figure, none over another, a
			# tick label or a plot area
			@test all(a -> a[1] >= -0.5 && a[3] <= b["W"] + 0.5 && a[2] >= -0.5, b["ann"])
			@test !any(overlaps(b["ann"][i], b["ann"][j]) for i in 1:6, j in 1:6 if i < j)
			@test !any(overlaps(a, t) for a in b["ann"], t in b["ticks"])
			@test !any(overlaps(a, q) for a in b["ann"], q in b["plots"])
			# as written where it fits (centred under :ieee, "(a)" beside it),
			# else broken between words, the record holding it as written
			t = title_of(sf, 1, 1)
			record = PS._lt_wrap_record(pl(sf).layout)
			if t[:text] == long
				@test !haskey(record, "plotlysupply:title:1:1")
			else
				@test replace(t[:text], "<br>" => " ") == long
				@test record["plotlysupply:title:1:1"] == (long, t[:text])
			end
		end
		# the probe's figure: 1-column :ieee size at the default style, the
		# title over (a) and (b) and off the figure before
		sf = grid(:default, :right)
		lines = split(title_of(sf, 1, 1)[:text], "<br>")
		# balanced lines: none a lone short word
		@test length(lines) >= 2 && all(l -> length(split(l)) >= 2, lines)
		# a larger export joins the lines again; the figure keeps its wrap
		before = PB.JSON.json(pl(sf))
		e = PS._finalize_export_copy(pl(sf), (width = 1400, height = 1000))
		@test only(a for a in sd.(e.layout.fields[:annotations]) if get(a, :name, "") == "plotlysupply:title:1:1")[:text] == long
		@test PS._lt_wrap_record(e.layout) |> isempty
		@test PB.JSON.json(pl(sf)) == before
		# a title the user changes is theirs: written as given, wrapped anew
		title!(sf, "Short"; row = 1, col = 1)
		@test title_of(sf, 1, 1)[:text] == "Short"
		@test !haskey(PS._lt_wrap_record(pl(sf).layout), "plotlysupply:title:1:1")
		@test PS._finalize_figure!(sf) === false
		# bold titles keep their weight on every line; math titles stay whole
		sb = with_style(:ieee) do
			sb = subplots(1, 2; sync = false)
			for c in 1:2
				plot_scatter!(sb, xs, xs .^ c; row = 1, col = c)
			end
			title!(sb, "Electric field magnitude near the tip"; row = 1, col = 1, bold = true)
			title!(sb, "\$E_z\$ along the axis of the probe tip, normalised"; row = 1, col = 2)
			sb
		end
		t1, t2 = title_of(sb, 1, 1), title_of(sb, 1, 2)
		@test startswith(t1[:text], "<b>") && endswith(t1[:text], "</b>") && occursin("<br>", t1[:text])
		@test !occursin("<br>", t2[:text])
		svg = with_style(() -> String(savefig(sb; format = "svg")), :ieee)
		@test count("font-weight:bold", svg) == length(split(t1[:text], "<br>"))
		@test PS._finalize_figure!(sb) === false
		# the line breaking: balanced lines, the user's breaks kept, a word
		# wider than the room on a line of its own
		wrapped = PS._lt_wrap_title_text("aa bb cc dd", 10.0, PS._text_drawn_extent("aa bb", 10.0)[1] + 0.1, false)
		@test wrapped == "aa bb<br>cc dd"
		@test PS._lt_wrap_title_text("a<br>bb cc", 10.0, PS._text_drawn_extent("bb", 10.0)[1] + 0.1, false) == "a<br>bb<br>cc"
		@test PS._lt_wrap_title_text("averyveryverylongword", 10.0, 5.0, false) == "averyveryverylongword"
		# A title that fits as drawn stays whole. The recreation
		# recreate_markevery_limits: "(c)  Radiation trace loses amplitude"
		# in "STIX Two Text, STIXGeneral, serif" (no table: the widest
		# measured family, 243 px, for room) drawn 197 px wide in 241 px of
		# room at its tight 6.5 in export, was broken in two (measured at the
		# widest family and in the style's family, not the figure's).
		st = subplots(1, 2; sync = false, horizontal_spacing = 0.16)
		for c in 1:2
			plot_scatter!(st, xs, xs .^ c; row = 1, col = c, xlabel = "x", ylabel = "y")
		end
		title!(st, "(b)  Bulk remains bounded"; row = 1, col = 1, align = :left)
		title!(st, "(c)  Radiation trace loses amplitude"; row = 1, col = 2, align = :left)
		set_fonts!(st; family = "STIX Two Text, STIXGeneral, serif", size = 9, title = 10, label = 9.2, tick = 8, units = :pt)
		b = export_boxes(st; width = 6.5, height = 2.9, units = :in, tight = true)
		@test length(b["ann"]) == 2
		# one line each (10 pt: 17.3 px a line, 16 px drawn), inside the figure
		@test all(a -> a[4] - a[2] < 1.5 * 13.34, b["ann"])
		@test all(a -> a[1] >= -0.5 && a[3] <= b["W"] + 0.5, b["ann"])
		@test isempty(PS._lt_wrap_record(pl(st).layout))
		# A title running into an empty gap beside its cell stays whole while
		# the neighbour's title keeps its half (recreate_topo_phase: "(a)
		# Equal energy, different phase" over an equal-aspect cell, left
		# aligned, was broken at half way to the next cell though the gap
		# up to "(b) ..." was free).
		style = PlotStyle(; font_family = "DejaVu Sans, Arial, sans-serif", fontsize = 10 * 96 / 72, spines = :open)
		function phase_grid(title_a, title_b, align_b, ytop, ticks)
			with_style(style) do
				sp = subplots(1, 2; sync = false, horizontal_spacing = 0.16)
				circle!(sp, 0, 0, 1; row = 1, col = 1)
				xrange!(sp, (-1.25, 1.42); row = 1, col = 1)
				yrange!(sp, (-1.17, 1.12); row = 1, col = 1)
				axis_equal!(sp; row = 1, col = 1)
				xlabel!(sp, "Electric amplitude"; row = 1, col = 1)
				ylabel!(sp, "Magnetic amplitude"; row = 1, col = 1)
				plot_scatter!(sp, 0:8, 0.25 .* (0:8); row = 1, col = 2, xlabel = "Elapsed periods", ylabel = "Phase lag (rad)")
				# ytop = 2: a tick label at the top of the range, reaching above
				# the plot area
				yrange!(sp, (0, ytop); row = 1, col = 2)
				ticks === nothing || yticks!(sp, ticks; row = 1, col = 2)
				title!(sp, title_a; row = 1, col = 1, align = :left, bold = true)
				title!(sp, title_b; row = 1, col = 2, align = align_b, bold = true)
				sp
			end
		end
		# A neighbour title reaching past half way (right aligned, wider
		# than its cell) keeps the half as before: both are broken. The same
		# title over the column of the neighbour's y tick labels, one at the
		# top of its range ("1.5", "2"), stays clear of them.
		short_a = "(a) Equal energy, different phase"
		for (title_a, title_b, align_b, ytop, ticks, whole) in (
			(short_a, "(b) Phase lag accumulates", :left, 2.6, [0, 1, 2], true),
			(short_a, "A much longer neighbour title (b) that runs far into the gap", :right, 2.6, [0, 1, 2], false),
			(short_a, "(b) Phase lag", :left, 2, nothing, true))
			sp = phase_grid(title_a, title_b, align_b, ytop, ticks)
			b = with_style(() -> export_boxes(sp; width = 6.6, height = 2.7, units = :in, tight = true), style)
			@test length(b["ann"]) == 2
			ta, tb = sort(b["ann"]; by = first)
			# (a) one line where the gap is free, else broken to its half
			@test (ta[4] - ta[2] < 1.5 * 13.34) == whole
			@test !overlaps(ta, tb) && ta[3] <= tb[1]
			@test !any(overlaps(a, t) for a in b["ann"], t in b["ticks"])
			@test all(a -> a[1] >= -0.5 && a[3] <= b["W"] + 0.5, b["ann"])
		end
		# A title centred over an equal-aspect cell is measured where it is
		# drawn, on the fitted plot box, and may touch its neighbour's box
		# (each holds plotly's frame). The figure of recreate_topo_response,
		# where "(b) Material shapes the orbit" was taken 21 px left of where
		# it is drawn, 2 px short of the 4 px gap to the long title of the
		# 3-D cell (a), and broken.
		previous = get_default_mathtext()
		set_default_mathtext!(true; inherit_text_font = true)
		b = try
			sr = with_style(style) do
				sr = subplots(1, 2; sync = false, specs = [Spec(kind = "scene") Spec()], width_ratios = [1.25, 1],
					horizontal_spacing = 0.1)

				# ---- (a) response surface ---------------------------------------------------------------------
				Rfun(a, t) = (1 - 0.55 * (a - 1)) * (1 + 1.6 * t^2 * a) + 0.12 * (a - 0.8)^2   # analytic model
				α = range(0.8, 1.4; length = 31)
				τ = range(0, 0.125; length = 31)
				R = [Rfun(a, t) for a in α, t in τ]
				plot_surface!(sr, collect(α), collect(τ), R; row = 1, col = 1, color = "#55A7CA", opacity = 0.66,
					edges = true, edgecolor = "#D6E6EC", edgewidth = 1)
				# curves on the surface
				tline = collect(τ)
				plot_scatter3d!(sr, collect(α), zeros(length(α)), Rfun.(α, 0.0); row = 1, col = 1,
					color = "#333333", linewidth = 4, showlegend = false)
				plot_scatter3d!(sr, fill(1.0, length(τ)), tline, Rfun.(1.0, tline); row = 1, col = 1,
					color = "#333333", linewidth = 3, dash = "dash", showlegend = false)
				plot_scatter3d!(sr, fill(1.21, length(τ)), tline, Rfun.(1.21, tline); row = 1, col = 1,
					color = "#7B2F9A", linewidth = 4, showlegend = false)
				ag = range(0.88, 0.97; length = 6); tg = range(0.02, 0.11; length = 6)
				plot_scatter3d!(sr, collect(ag), collect(tg), Rfun.(ag, tg); row = 1, col = 1,
					mode = "lines+markers", marker_symbol = "diamond", marker_size = 5, color = "#00875A",
					linewidth = 4, showlegend = false)
				# full-system samples: white circles (plot_scatter3d has no marker edge colour, so the dark
				# outline of matplotlib's facecolor="white", edgecolor="#333333" is drawn as a slightly larger dark
				# marker underneath)
				as = [0.8, 0.85, 0.95, 1.0, 1.1, 1.21, 1.3, 1.4]; ts = [0.0, 0.03, 0.06, 0.09, 0.12]
				sa = [a for a in as for t in ts][1:3:end]; st = [t for a in as for t in ts][1:3:end]
				plot_scatter3d!(sr, sa, st, Rfun.(sa, st); row = 1, col = 1, mode = "markers",
					marker_size = 4, color = "#333333", showlegend = false)
				plot_scatter3d!(sr, sa, st, Rfun.(sa, st); row = 1, col = 1, mode = "markers",
					marker_size = 3, color = "white", showlegend = false)
				scene!(sr; row = 1, col = 1, aspectratio = (1.30, 1.0, 0.85), showbackground = false,
					xticks = [0.8, 1.0, 1.2, 1.4], yticks = [0, 0.0625, 0.125], yticklabels = ["0", "1/16", "1/8"],
					zticks = [0.8, 1.0, 1.1], xlabel = "Material scale \$\\alpha\$",
					ylabel = "Time step \$\\Delta t/T_h\$", zlabel = "Frequency ratio \$R\$")
				# zoom < 1 backs the camera off: the automatic distance frames the box itself tightly and the
				# WebGL axis titles outside it are clipped at the cell edge (see the notes)
				view!(sr; row = 1, col = 1, elev = 24, azim = -61)
				title!(sr, "(a) Material and time step set the frequency"; row = 1, col = 1, align = :left,
					bold = true)
				annotate!(sr, 0.0, 1.0, "Analytic surface; circles: full system"; row = 1, col = 1,
					coords = :axes, showarrow = false, xanchor = "left", yanchor = "top")
				annotate!(sr, 0.0, 0.92, "Green: \$R=1\$ from opposing errors"; row = 1, col = 1,
					coords = :axes, showarrow = false, xanchor = "left", yanchor = "top", color = "#00875A")

				# ---- (b) orbit ellipse --------------------------------------------------------------------------
				θ = range(0, 2π; length = 241)
				hline!(sr, 0; row = 1, col = 2, color = "#bbbbbb", linewidth = 0.7)
				vline!(sr, 0; row = 1, col = 2, color = "#bbbbbb", linewidth = 0.7)
				plot_scatter!(sr, cos.(θ), sin.(θ); row = 1, col = 2, color = "#333333", linewidth = 1.6,
					legend = "\$\\alpha=1\$")
				plot_scatter!(sr, cos.(θ) ./ sqrt(1.21), sin.(θ); row = 1, col = 2, color = "#7B2F9A",
					linewidth = 2.4, legend = "\$\\alpha=1.21\$")
				plot_scatter!(sr, [0, 1 / sqrt(1.21)], [1, 0]; row = 1, col = 2, mode = "markers",
					marker_size = 8, color = "#7B2F9A", showlegend = false)
				annotate!(sr, 0, 0.5, "\$\\alpha a^2+s^2=1\$"; row = 1, col = 2, showarrow = false)
				annotate!(sr, 0, 0.15, "Own energy: constant"; row = 1, col = 2, showarrow = false)
				annotate!(sr, 0, -0.45, "Original energy:\n21% variation"; row = 1, col = 2, showarrow = false,
					color = "#7B2F9A")
				xrange!(sr, (-1.2, 1.2); row = 1, col = 2); yrange!(sr, (-1.15, 1.15); row = 1, col = 2)
				xticks!(sr, [-1, 0, 1]; row = 1, col = 2); yticks!(sr, [-1, 0, 1]; row = 1, col = 2)
				axis_equal!(sr; row = 1, col = 2)                         # set_aspect("equal")
				xlabel!(sr, "Electric amplitude \$a\$"; row = 1, col = 2)
				ylabel!(sr, "Magnetic amplitude \$s\$"; row = 1, col = 2)
				# the panel title and a legend above the axes share the same spot (no automatic stacking):
				# lift the title by about one legend row
				title!(sr, "(b) Material shapes the orbit"; row = 1, col = 2, bold = true, offset = (0, 24))
				# legend(loc="upper center", bbox_to_anchor=(.5, 1.16), ncol=2): a horizontal legend above
				set_legend!(sr; row = 1, col = 2, position = (0.5, 1.0), xanchor = "center", yanchor = "bottom",
					orientation = :h)
				sr
			end
			with_style(() -> export_boxes(sr; width = 6.6, height = 3.1, units = :in, tight = true), style)
		finally
			set_default_mathtext!(previous.enabled; size = previous.size, font = previous.font,
				inherit_text_font = previous.inherit_text_font)
		end
		# the panel titles: (b) lifted to the top, (a) the widest annotation
		tb = argmin(a -> a[2], b["ann"])
		ta = argmax(a -> a[3] - a[1], b["ann"])
		@test ta !== tb
		@test all(a -> a[4] - a[2] < 1.5 * 13.34, (ta, tb))
		@test !overlaps(ta, tb) && ta[3] <= tb[1]
		@test all(a -> a[1] >= -0.5 && a[3] <= b["W"] + 0.5, (ta, tb))
		# the estimate: the first listed family with a table, else the
		# generic family of the list, else the widest
		@test PS._text_drawn_family("STIX Two Text, STIXGeneral, serif") === PS._TEXT_FAMILY_TIMES
		@test PS._text_drawn_family("\"Open Sans\", verdana, arial, sans-serif") === PS._TEXT_FAMILY_VERDANA
		@test PS._text_drawn_family("") === PS._TEXT_FAMILY_VERDANA
		@test PS._text_drawn_family("Arial, Helvetica") === PS._TEXT_FAMILY_ARIAL
		@test PS._text_drawn_family("Unknown Face") === PS._TEXT_FAMILY_DEFAULT
		@test PS._text_drawn_family("Unknown Face, sans-serif") === PS._TEXT_FAMILY_HELVETICA
		@test PS._text_drawn_extent("Radiation", 12.0; family = "Times")[1] == PS._text_extent("Radiation", 12.0; family = "Times")[1]
	end

	# ── round 2 (text-legend) ──────────────────────────────────────────────
	on_page(a, b) = a[1] >= -0.5 && a[3] <= b["W"] + 0.5 && a[2] >= -0.5 && a[4] <= b["H"] + 0.5

	@testset "r2 layout-fuzz-r2-03: row titles go beside the last column's colorbars (rendered)" begin
		xx = collect(range(0, 4; length = 20)); yy = collect(range(0, 1; length = 10))
		Z = [sin(3a) * cos(2b) for a in xx, b in yy]
		for (style, cols) in ((:default, 1), (:ieee, 2), (:aps, 1), (:publication, 2))
			sf = with_style(style) do
				sf = subplots(2, cols; sync = false, row_titles = ["row 1", "row 2"])
				for r in 1:2, c in 1:cols
					plot_heatmap!(sf, xx, yy, Z; row = r, col = c)
				end
				sf
			end
			@test with_style(() -> PS._finalize_figure!(sf), style) === false
			b = with_style(() -> export_boxes(sf), style)
			@test length(b["ann"]) == 2 && length(b["colorbars"]) == 2 * cols
			# each title on the page, clear of every colorbar (bar, tick labels)
			@test all(a -> on_page(a, b), b["ann"])
			@test !any(overlaps(a, c) for a in b["ann"], c in b["colorbars"])
			# and beside its row: right of the right-most colorbar
			right = maximum(c[3] for c in b["colorbars"])
			@test all(a -> a[1] >= right - 0.5, b["ann"])
		end
	end

	@testset "r2 layout-fuzz-r2-15: a figure title wider than the page is broken into lines (rendered)" begin
		long = "A rather long figure title for the whole multi-panel figure"
		gtext(f) = string(sd(pl(f).layout.fields[:title])[:text])
		f1 = plot_scatter(1:5, [1, 3, 2, 5, 4]; title = long)
		figsize!(f1, 3.5, 2.6; units = :in)
		f2 = subplots(1, 2; sync = false)
		plot_scatter!(f2, 1:5, [1, 3, 2, 5, 4]; row = 1, col = 1)
		plot_scatter!(f2, 1:5, [4, 2, 3, 1, 5]; row = 1, col = 2)
		title!(f2, long)
		figsize!(f2, 3.5, 2.6; units = :in)
		for f in (f1, f2)
			@test PS._finalize_figure!(f) === false
			@test occursin("<br>", gtext(f)) && replace(gtext(f), "<br>" => " ") == long
			@test PS._lt_wrap_record(pl(f).layout)[PS._LT_FIGURE_TITLE_WRAP_NAME] == (long, gtext(f))
			b = export_boxes(f)
			@test b["gtitle"] !== nothing && on_page(b["gtitle"], b)
			# the title band holds every line: no plot area under it
			@test all(q -> q[2] >= b["gtitle"][4] - 0.5, b["plots"])
			# a wider export joins it again; the figure keeps its wrap
			before = PB.JSON.json(pl(f))
			e = PS._finalize_export_copy(pl(f), (width = 1400, height = 1000))
			@test string(sd(e.layout.fields[:title])[:text]) == long
			@test !haskey(PS._lt_wrap_record(e.layout), PS._LT_FIGURE_TITLE_WRAP_NAME)
			@test PB.JSON.json(pl(f)) == before
		end
		# a title that fits is written as given; a new title is the user's
		title!(f1, "Short")
		@test gtext(f1) == "Short" && !haskey(PS._lt_wrap_record(pl(f1).layout), PS._LT_FIGURE_TITLE_WRAP_NAME)
		@test PS._finalize_figure!(f1) === false
		for style in (:ieee, :aps)
			g = with_style(() -> plot_scatter(1:5, [1, 3, 2, 5, 4]; title = long), style)
			@test gtext(g) == long
			b = with_style(() -> export_boxes(g), style)
			@test on_page(b["gtitle"], b)
		end
		# math titles stay whole
		m = plot_scatter(1:5, 1:5; title = "\$\\alpha\$ " * long)
		figsize!(m, 3.5, 2.6; units = :in)
		@test !occursin("<br>", gtext(m)) && PS._finalize_figure!(m) === false
	end

	@testset "r2 sm2-03: subplot_legends! with outside positions is idempotent for empty cells" begin
		Z = [sin(i / 3) * cos(j / 4) for i in 1:12, j in 1:10]
		function mks(specs)
			sf = subplots(2, 2; sync = false, specs = specs)
			plot_scatter!(sf, 1:5, (1:5) .^ 2; row = 1, col = 1, legend = "a")
			plot_heatmap!(sf, Z; row = 1, col = 2, colorbar_title = "\$u\$")
			specs[2, 1].kind == "scene" ? plot_surface!(sf, [0.0 1 2; 1 2 3; 2 3 4]; row = 2, col = 1) :
				plot_scatter!(sf, 1:4, 1:4; row = 2, col = 1, legend = "c")
			plot_scatter!(sf, 1:5, 1:5; row = 2, col = 2, legend = "b")
			sf
		end
		places(sf) = Dict(k => (sd(v)[:x], sd(v)[:y]) for (k, v) in pl(sf).layout.fields if occursin(r"^legend\d*$", String(k)))
		for style in (:default, :ieee), specs in ([Spec() Spec(); Spec(kind = "scene") Spec()], [Spec() Spec(); Spec() Spec()])
			for pos in (:outside_right, :outside_bottom)
				sf = with_style(() -> mks(specs), style)
				with_style(() -> subplot_legends!(sf; position = pos), style)
				first_call = places(sf)
				@test with_style(() -> PS._finalize_figure!(sf), style) === false
				with_style(() -> subplot_legends!(sf; position = pos), style)
				@test places(sf) == first_call
				with_style(() -> subplot_legends!(sf; position = pos), style)
				@test places(sf) == first_call
			end
		end
	end

	@testset "r2 dependents-r2-01: a rule legend the user moves inside its cell is the user's, drawn as a column" begin
		t = collect(range(-0.15, 0.15; length = 60))
		p = subplots(2, 1; sync = false, per_subplot_legends = true, legend_position = :topright, legend_inset = (0.02, 0.45))
		plot_scatter!(p, t, 0.42 .* sin.(2pi .* t ./ 0.3 .+ 0.3); row = 1, col = 1, mode = "lines+markers", legend = "cross, signed")
		plot_scatter!(p, t, 0.17 .+ 0.25 .* t; row = 1, col = 1, legend = "cross, |a_m|")
		plot_scatter!(p, t, 0.38 .- 12 .* t .^ 2; row = 1, col = 1, legend = "co, -g/10")
		plot_scatter!(p, t, -0.18 .+ 0 .* t; row = 1, col = 1, legend = "floor")
		plot_scatter!(p, t, 0.25 .* exp.(-(t ./ 0.03) .^ 2) .* cos.(60 .* t); row = 2, col = 1, legend = "signed weights (PO)")
		plot_scatter!(p, t, 0.2 .* exp.(-(t ./ 0.03) .^ 2); row = 2, col = 1, legend = "unsigned weights")
		@test get(lg(p), :orientation, "v") == "h"                 # the rule put it below its cell
		relayout!(p; legend = attr(x = 0.97, y = 0.70, xanchor = "right", yanchor = "top"))
		# the export draws the user's legend as a column at the user's place
		e = PS._finalize_export_copy(pl(p), (width = 900, height = 560))
		d = sd(e.layout.fields[:legend])
		@test d[:x] == 0.97 && d[:y] == 0.70 && get(d, :orientation, "v") == "v"
		b = export_boxes(p; width = 900, height = 560)
		@test b["legends"][1][4] - b["legends"][1][2] > 3 * 15      # four entries stacked
		# the next call of ours writes the same: the legend is the user's
		xrange!(p, [-0.2, 0.2]; row = 1, col = 1)
		d = lg(p)
		@test d[:x] == 0.97 && d[:y] == 0.70 && get(d, :orientation, "v") == "v"
		auto = PS._legend_cell_auto_ids(pl(p))
		@test auto === nothing || !("legend" in auto)
		@test PS._finalize_figure!(p) === false
	end

	@testset "r2 perf-errlegend/perf-blocklegend: legend scoring allocates O(1) per point" begin
		alloc(f) = (f(); minimum(_ -> @allocated(f()), 1:3))
		n = 1_000_000
		x = collect(1.0:n); y = sin.(x ./ 1000); e = fill(0.1, n)
		# 208 MB at df57553; 2.2 MB measured (0.7 MB without error bars)
		@test alloc(() -> plot_scatter(x, y; error_y = e, legend = "a")) < 8_000_000
		fig = plot_scatter(x, y; error_y = e, legend = "data")
		xs = collect(1.0:10.0)
		# a 10-point append: 208 MB at df57553; 1.7 MB measured
		@test alloc(() -> (plot_scatter!(fig, xs .* (n / 10), xs ./ 10; legend = "fit"); pop!(fig.data))) < 8_000_000
		v = randn(n); a = abs.(v)
		# 695 / 146 / 162 MB at df57553; 32.3 / 0.7 / 18.8 MB measured
		@test alloc(() -> plot_bar(x, a; legend = "a")) < 64_000_000
		@test alloc(() -> plot_box(v; legend = "a")) < 8_000_000
		@test alloc(() -> plot_violin(v; legend = "a")) < 48_000_000
		small = plot_scatter(1:50, sin.(1:50); error_y = fill(0.2, 50), legend = "a")
		@test PS._finalize_figure!(small) === false
	end

	@testset "r2 int-3: panel titles and labels at the page band's edge stay on the page (rendered)" begin
		for style in (:ieee, :aps, :nature)
			sf = with_style(style) do
				sf = subplots(1, 2; sync = false)
				plot_scatter!(sf, 1:5, [1, 3, 2, 5, 4]; row = 1, col = 1, ylabel = "a long y title here")
				plot_scatter!(sf, 1:5, [1, 3, 2, 5, 4]; row = 1, col = 2)
				title!(sf, "A rather long left aligned panel title over the cell"; row = 1, col = 1, align = :left)
				panel_labels!(sf)
				sf
			end
			@test with_style(() -> PS._finalize_figure!(sf), style) === false
			b = with_style(() -> export_boxes(sf), style)
			@test length(b["ann"]) == 3
			@test all(a -> on_page(a, b), b["ann"])
			@test !any(overlaps(b["ann"][i], b["ann"][j]) for i in 1:3, j in 1:3 if i < j)
		end
		# a centred title wider than its narrow cell, its label beside it at
		# the left edge of the page band: drawn 4.5 px (:ieee) inside the page
		for style in (:ieee, :nature)
			sf = with_style(style) do
				sf = subplots(1, 3; sync = false)
				for c in 1:3
					plot_scatter!(sf, 1:5, [1, 3, 2, 5, 4]; row = 1, col = c, ylabel = "a long y title here")
				end
				title!(sf, "A centred title wider than its narrow cell"; row = 1, col = 1)
				panel_labels!(sf)
				sf
			end
			@test with_style(() -> PS._finalize_figure!(sf), style) === false
			b = with_style(() -> export_boxes(sf), style)
			@test length(b["ann"]) == 4 && all(a -> a[1] >= 0 && on_page(a, b), b["ann"])
			@test !any(overlaps(b["ann"][i], b["ann"][j]) for i in 1:4, j in 1:4 if i < j)
		end
	end

	@testset "r2 O6: an :ieee surface with a top colorbar title keeps its scene (rendered)" begin
		g = range(0, 1; length = 15)
		f = with_style(:ieee) do
			f = plot_surface(g, g, [a * b for a in g, b in g]; xlabel = "Wavelength of the probe (nm)",
				ylabel = "Incidence angle (deg)", zlabel = "Power")
			colorbar!(f; title = "Normalised power density", title_side = :top)
			f
		end
		@test with_style(() -> PS._finalize_figure!(f), :ieee) === false
		eye = sd(sd(sd(pl(f).layout.fields[:scene])[:camera])[:eye])
		# 2.03/1.93/1.68 (norm 3.25); the regression drew it from 3.55/3.75/2.95 (norm 5.9)
		@test sqrt(eye[:x]^2 + eye[:y]^2 + eye[:z]^2) < 4.0
		# the scene's axis titles (annotations) on the page, none over another
		b = with_style(() -> export_boxes(f), :ieee)
		@test length(b["ann"]) == 3 && all(a -> on_page(a, b), b["ann"])
		@test !any(overlaps(b["ann"][i], b["ann"][j]) for i in 1:3, j in 1:3 if i < j)
	end

	@testset "r2 layout-fuzz-r2-08: a cell legend below its cell keeps clear of the cell below (rendered)" begin
		# A figure title and an :outside_bottom figure legend: plotly.js pushes
		# the margins for them; planned without those pushes the room between
		# the rows was drawn 24 % short and the legend lay on the next plot.
		x = collect(range(0, 1; length = 12))
		ys = [[sin(4t + i) + 0.3i * t + 3i for t in x] for i in 1:2]
		xx = collect(range(0, 4; length = 20)); yy = collect(range(0, 1; length = 10))
		Z = [sin(3a) * cos(2b) for a in xx, b in yy]
		for style in (:ieee, :aps, :nature, :elsevier)
			sf = with_style(style) do
				sf = subplots(2, 1; sync = false)
				plot_scatter!(sf, x, ys; row = 1, col = 1, mode = "lines+markers",
					legend = ["series 1", "series 2 a long legend entry name"], xlabel = "\$\\omega / \\omega_0\$", ylabel = "y")
				plot_heatmap!(sf, xx, yy, Z; row = 2, col = 1, colorbar_title = "intensity", xlabel = "time t (s)")
				legend_entry!(sf, "model"; legend_target = :figure, color = "red")
				set_legend!(sf; legend_target = :figure, position = :outside_bottom)
				title!(sf, "Figure title")
				sf
			end
			@test with_style(() -> PS._finalize_figure!(sf), style) === false
			@test get(lg(sf), :orientation, "v") == "v" && lg(sf)[:yanchor] == "top"     # a column below its cell
			b = with_style(() -> export_boxes(sf), style)
			top, bottom = sort(b["plots"]; by = q -> q[2])
			leg = first(l for l in b["legends"] if l[2] > top[4])                       # the cell legend
			@test leg[4] <= bottom[2] + 0.5                                             # above the cell below
			@test leg[2] >= maximum(t[4] for t in b["xtitle"] if t[2] < bottom[2]) - 0.5  # under its x title
			# the colorbar's box takes in its 10 px x padding, which the :elsevier
			# legend reaches 1 px into (the drawn bar starts 9 px right of it)
			@test filter(d -> !occursin("colorbar", d), layout_defects(b)) == String[]
			cb = only(b["colorbars"])
			@test leg[3] <= cb[1] + 1.5
		end
	end

	@testset "r2 layout-fuzz-r2-09 / r2-07: a cell legend wider than its cell stays on the paper, the plots keep their size (rendered)" begin
		# plotly.js pushes the margins for a legend box past the paper edge:
		# an :aps legend at the top right of the left cell, wider than the cell,
		# drew both plot areas 29 px wide (x titles over each other); a column
		# centred below the right cell pushed the right margin.
		x = collect(range(0, 1; length = 12))
		ys = [[sin(4t + i) + 0.3i * t + 3i for t in x] for i in 1:3]
		for style in (:aps, :ieee), place in (true, false)
			sf = with_style(style) do
				sf = subplots(1, 2; sync = false, shared_yaxes = true)
				plot_scatter!(sf, x, ys; row = 1, col = 1, mode = "lines+markers",
					legend = ["series 1", "series 2 measured", "series 3 a long legend entry name"])
				xlabel!(sf, "time t (s)"; row = 1, col = 1)
				place && set_legend!(sf; row = 1, col = 1, position = :topright, title = "Legend")
				plot_scatter!(sf, x, ys; row = 1, col = 2, mode = "lines+markers",
					legend = ["series 1 a long legend entry name", "series 2 measured", "series 3 a long legend entry name"])
				xlabel!(sf, "time t (s)"; row = 1, col = 2)
				sf
			end
			@test with_style(() -> PS._finalize_figure!(sf), style) === false
			b = with_style(() -> export_boxes(sf), style)
			W = b["W"]
			# the plot areas keep their size: each cell's domain is 0.45 of the
			# plot width, drawn at 0.39 to 0.42 of the figure width here (29 px of
			# 325 under :aps when the legend pushed the margins)
			@test length(b["plots"]) == 2 && all(q -> q[3] - q[1] >= 0.35W, b["plots"])
			@test all(l -> l[1] >= -0.5 && l[3] <= W + 0.5, b["legends"])
			@test !overlaps(b["xtitle"][1], b["xtitle"][2])
			if place
				# the user's legend overflows into the next cell, at the top right
				d = lg(sf)
				@test d[:xanchor] == "right" && d[:yanchor] == "top"
				@test PS._finalize_figure!(sf) === false
				# widened to two columns it fits its cell again and goes back to
				# the top right corner of the plot area (kept on the paper at
				# the old width, it is still taken for that position)
				with_style(() -> figsize!(sf, style; columns = 2), style)
				@test with_style(() -> PS._finalize_figure!(sf), style) === false
				b = with_style(() -> export_boxes(sf), style)
				left = first(sort(b["plots"]; by = first))
				leg = first(sort(b["legends"]; by = l -> l[2]))                        # the one at the top
				@test left[3] - 16 <= leg[3] <= left[3] + 0.5
				@test abs(leg[2] - left[2]) <= 16
			end
		end
	end

	@testset "r2 layout-fuzz-r2-07: cell legends below cells side by side never overlap (rendered)" begin
		# Three long entries per cell: every corner covers data, so each legend
		# goes below its cell as a column wider than the cell. Side by side the
		# two columns overlapped by 48 to 131 px under the journal styles
		# (df57553); the right one now goes a tier out, above its cell.
		x = collect(range(0, 1; length = 12))
		ys = [[sin(4t + i) + 0.3i * t + 3i for t in x] for i in 1:3]
		names1 = ["series 1", "series 2 measured", "series 3 a long legend entry name"]
		names2 = ["series 1 a long legend entry name", "series 2 measured", "series 3 a long legend entry name"]
		build(style) = with_style(style) do
			sf = subplots(1, 2; sync = false)
			plot_scatter!(sf, x, ys; row = 1, col = 1, mode = "lines+markers", legend = names1, xlabel = "time t (s)")
			plot_scatter!(sf, x, ys; row = 1, col = 2, mode = "lines+markers", legend = names2, xlabel = "time t (s)")
			sf
		end
		for style in (:aps, :ieee, :elsevier, :springer, :default)
			sf = build(style)
			@test with_style(() -> PS._finalize_figure!(sf), style) === false
			b = with_style(() -> export_boxes(sf), style)
			@test length(b["legends"]) == 2 && length(b["plots"]) == 2
			@test !overlaps(b["legends"][1], b["legends"][2])
			@test all(l -> on_page(l, b), b["legends"])
			@test !any(overlaps(l, q) for l in b["legends"], q in b["plots"])
			@test !any(overlaps(l, t) for l in b["legends"], t in b["xtitle"])
			if style !== :default
				# the rule still owns both: the left one below its cell, the
				# right one above its own
				@test PS._legend_cell_auto_ids(pl(sf)) == Set(["legend", "legend2"])
				@test lg(sf)[:yanchor] == "top" && lg(sf, :legend2)[:yanchor] == "bottom"
				top, bottom = sort(b["legends"]; by = l -> l[2])
				@test top[4] <= minimum(q[2] for q in b["plots"]) + 0.5
				@test bottom[2] >= maximum(t[4] for t in b["xtitle"]) - 0.5
			end
		end
		# appended to again, the tiered legend is still the rule's and the
		# figure settles; repeating the finalize writes nothing
		sf = build(:aps)
		with_style(() -> plot_scatter!(sf, x, ys[1] .+ 1; row = 1, col = 2, legend = "series 4"), :aps)
		@test "legend2" in PS._legend_cell_auto_ids(pl(sf))
		@test with_style(() -> PS._finalize_figure!(sf), :aps) === false
		b = with_style(() -> export_boxes(sf), :aps)
		@test !overlaps(b["legends"][1], b["legends"][2])
		# a wider figure has room inside the cells: the legend goes back
		with_style(() -> figsize!(sf, :aps; columns = 2), :aps)
		@test with_style(() -> PS._finalize_figure!(sf), :aps) === false
		@test lg(sf, :legend2)[:yanchor] == "top"
		b = with_style(() -> export_boxes(sf), :aps)
		@test !overlaps(b["legends"][1], b["legends"][2])
	end

	@testset "r2 layout-fuzz-r2-07: a cell legend is weighed against its own grid column (rendered)" begin
		# :elsevier 1 x 3, a long y title on the middle cell: its domain moved
		# into the third column's band, the rule weighed its legend against two
		# columns and put it beside the cell, and D17 narrowed every panel to
		# 26.5 px (df57553). The legend now goes below the cell, the panels keep
		# 57 px.
		xx = collect(range(0, 4; length = 20)); yy = collect(range(0, 1; length = 10))
		Z = [sin(3a) * cos(2b) for a in xx, b in yy]
		sf = with_style(:elsevier) do
			sf = subplots(1, 3; sync = false)
			plot_heatmap!(sf, xx, yy, Z; row = 1, col = 1, colorbar_title = "I (a.u.)")
			plot_scatter!(sf, 1:5, [1, 3, 2, 5, 4]; row = 1, col = 2, legend = "data 12")
			plot_scatter!(sf, 1:5, [1, 3, 2, 5, 4]; row = 1, col = 3, legend = "data 13")
			ylabel!(sf, "normalised transmitted power (a.u.)"; row = 1, col = 2)
			sf
		end
		@test with_style(() -> PS._finalize_figure!(sf), :elsevier) === false
		@test lg(sf, :legend2)[:xanchor] == "center"                 # not beside the cell
		@test PS._legend_cell_band_span(pl(sf).layout, (0.555, 0.744); xaxis = "x2") ≈
			PS._legend_cell_band_span(pl(sf).layout, (0.4, 0.6))     # one column, wherever the domain is
		b = with_style(() -> export_boxes(sf), :elsevier)
		@test length(b["plots"]) >= 3 && all(q -> q[3] - q[1] > 50, b["plots"])
		@test !overlaps(b["legends"][1], b["legends"][2])
		@test !any(overlaps(l, q) for l in b["legends"], q in b["plots"])
	end
end
