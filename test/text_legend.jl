# Labels (mathtext, titles, panel labels, annotations) and legends. Model-level
# checks; the drawing of math is checked in mathjax.jl.
using Test, PlotlySupply
import Dates

isdefined(@__MODULE__, :_PLOTLYSUPPLY_TESTUTILS) || include("testutils.jl")

@testset "text and legends" begin
	PS = PlotlySupply
	PB = PlotlySupply.PlotlyBase
	sd(v) = PS._symbol_dict(v)
	pl(f) = PS._plot_obj(f isa SubplotFigure ? f.fig : f)
	lg(f, key = :legend) = sd(get(pl(f).layout.fields, key, nothing))
	annotations(f) = Any[sd(a) for a in something(get(pl(f).layout.fields, :annotations, nothing), Any[])]
	named(f, name) = filter(a -> get(a, :name, nothing) == name, annotations(f))
	ann(f, what) = only(named(f, "plotlysupply:" * what))
	dom(f, axis) = collect(Float64, _lookup(pl(f).layout, axis, :domain))
	corner(f, key = :legend) = (lg(f, key)[:xanchor], lg(f, key)[:yanchor])
	margin(f, side) = sd(pl(f).layout.fields[:margin])[side]
	title(f) = sd(pl(f).layout.fields[:title])
	shown(f) = [get(t.fields, :showlegend, nothing) !== false for t in pl(f).data]
	column(t) = (m = match(r":(\d+)/(\d+)$", string(get(t.fields, :legendgroup, ""))); m === nothing ? nothing : parse.(Int, m.captures))
	state(f) = (PB.JSON.json(pl(f).data), PB.JSON.json(pl(f).layout))
	function throws_arg(f, needle)
		err = try f(); nothing catch e; e end
		return err isa ArgumentError && occursin(needle, err.msg)
	end
	x = collect(1.0:5.0)
	function grid(rows, cols; kw...)
		sf = subplots(rows, cols; sync = false, kw...)
		for r in 1:rows, c in 1:cols
			plot_scatter!(sf, x, x .* (r + c); legend = "s$(r)$(c)", row = r, col = c)
		end
		return sf
	end
	@testset "mathtext prints text and math as typed" begin
		for (input, want) in (
				"(a) Mesh, \$\\lambda=10^8\$" => "\$\\text{(a) Mesh, }{\\lambda=10^8}\$", "line one\r\nline two\nthree" => "line one<br>line two<br>three",
				"Plain <b>bold</b> x<sup>2</sup> & λ C:\\temp" => "Plain <b>bold</b> x<sup>2</sup> & λ C:\\temp", "cost \\\$5" => "cost &#36;5",
				"cost \\\$5 \$\\gamma\$" => "\$\\text{cost \\unicode{36}5 }\\gamma\$", "\$\\alpha^2 + \\beta_1\$" => "\$\\alpha^2 + \\beta_1\$",
				"\$\$\\sum_i x_i^2\$\$" => "\$\$\\sum_i x_i^2\$\$", "Error 5% \$\\epsilon\$" => "\$\\text{Error 5\\% }\\epsilon\$",
				"open { brace \$x\$" => "\$\\text{open \\{ brace }x\$", "C:\\temp \$x\$" => "\$\\text{C:\\unicode{92}temp }x\$",
				"a < b, \$x\$ > c" => "\$\\text{a \\unicode{60} b, }x\\text{ \\unicode{62} c}\$", "20&deg;C &mu; \$x\$" => "\$\\text{20°C μ }x\$",
				"a<br>b \$x\$" => "\$\\begin{array}{c}{\\text{a}}\\\\{\\text{b }x}\\end{array}\$",
				"x \$a<br/>b\$" => "\$\\begin{array}{c}{\\text{x }a}\\\\{b}\\end{array}\$", "\$a<b, c>d\$" => "\$a<b, c>d\$",
				"\$20\\degree\$C" => "\${20{^\\circ}}\\text{C}\$", "\$\\mathdefault{10^{3}}\$" => "\${10^{3}}\$",
				"\$50%\$ of \$a#b\$" => "\${50\\%}\\text{ of }{a\\#b}\$", "\$\\bf X\$ after" => "\${\\bf X}\\text{ after}\$",
				"sum \$\$\\sum_i x_i\$\$" => "\$\\text{sum }{\\displaystyle \\sum_i x_i}\$",
				"(a) Strain\n\$u=0.17\$" => "\$\\begin{array}{c}{\\text{(a) Strain}}\\\\{u=0.17}\\end{array}\$")
			@test mathtext(input) == want
			@test mathtext(mathtext(input)) == mathtext(input)                  # converting twice is harmless
		end
		@test mathtext("a\n\$x\$"; align = :left) == "\$\\begin{array}{@{}l@{}}{\\text{a}}\\\\{x}\\end{array}\$"
		@test mathtext(L"Area $A$") == mathtext(SubString("xx Area \$A\$", 4)) == "\$\\text{Area }A\$"
		@test mathtext("Time \$t\$"; size = "large") == "\$\\large{\\text{Time }t}\$"
		@test mathtext("plain"; size = "large") == "plain"
		for bad in ("cost \$5", "\$x", "\$a\$\$", "\$x}\$", "\$\\frac{a}{b\$", "\$\\left( x\$", "<b>bold</b> \$x\$")
			@test_throws ArgumentError mathtext(bad)
		end
		@test_throws ArgumentError mathtext("\$x\$"; align = :middle)
		@test_throws ArgumentError mathtext("\$x\$"; size = "12pt")
		# the error names the function the user called
		@test throws_arg(() -> xlabel!(plot_scatter(x, x), "bad \$x"), "xlabel!: ")
		@test throws_arg(() -> plot_scatter(x, x; legend = "bad \$x"), "plot_scatter: ")
	end
	@testset "set_default_mathtext!" begin
		defaults = (enabled = true, size = "", font = "", inherit_text_font = nothing)
		@test get_default_mathtext() == defaults
		label() = _lookup(plot_scatter(x, x; xlabel = "price \$t\$\nnext").layout, :xaxis, :title, :text)
		try
			set_default_mathtext!(true; size = "large")
			@test get_default_mathtext().size == "\\large" && occursin("\\large", label())
			set_default_mathtext!(false)                                       # only newlines change
			@test label() == "price \$t\$<br>next"
			set_default_mathtext!()
			@test_throws ArgumentError set_default_mathtext!(true; size = "12pt")
			@test_throws ArgumentError set_default_mathtext!(true; font = "NoSuchFont")
			@test get_default_mathtext() == defaults
		finally
			set_default_mathtext!()
		end
	end
	@testset "math in text drawn without MathJax becomes Unicode" begin
		for (tex, text) in (raw"$\alpha$ (m)" => "<i>α</i> (m)", raw"$10^{-3}$" => "10<sup>−3</sup>", raw"$\hat{E_z}$" => "<i>E\u0302</i><sub><i>z</i></sub>",
				raw"$\frac{a+b}{2x}$" => "(<i>a</i>+<i>b</i>)/(2<i>x</i>)", raw"$\sqrt{2x}$" => "√(2<i>x</i>)", raw"$\overline{x_1}$" => "<i>x̅</i><sub>1̅</sub>",
				raw"$\vec{\mathbf{E}}$" => "<b>E⃗</b>", raw"$E_\mathrm{max}$" => "<i>E</i><sub>max</sub>", raw"$\log_{10} x$" => "log<sub>10</sub> <i>x</i>")
			@test only(plot_pie([1]; labels = [tex]).data)[:labels][1] == text
		end
	end
	@testset "colorbar ticks and point labels are typeset; a dollar stays a dollar" begin
		U = [1.0 2.0; 3.0 4.0]
		ticktext(f) = sd(f.data[1].fields[:colorbar])[:ticktext]
		f = plot_heatmap(U; colorbar_ticks = [1, 2], colorbar_ticklabels = ["\$\\sqrt{x}\$", "\$\\alpha\$ (m)"])
		@test ticktext(f) == ["\$\\sqrt{x}\$", "\$\\alpha\\text{ (m)}\$"]
		# a stock plotly.js (notebooks) never finishes drawing math there
		@test PB.JSON.parse(repr("application/vnd.plotly.v1+json", f))["data"][1]["colorbar"]["ticktext"] == ["√<i>x</i>", "<i>α</i> (m)"]
		points = plot_scatter(1:2, 1:2; mode = "markers+text", text = ["\$x_1\$", "b"]).data[1]
		@test (points[:text], points[:hovertext]) == (["\$x_1\$", "b"], ["<i>x</i><sub>1</sub>", "b"])
		# two raw `$` would be typeset by plotly.js: SVG text gets the entity
		dollars = ["\\\$1k to \\\$2k", "\\\$2k+"]
		@test ticktext(plot_heatmap(U; colorbar_ticks = [1, 4], colorbar_ticklabels = dollars)) == ["&#36;1k to &#36;2k", "&#36;2k+"]
		@test plot_bar(["a", "b"], [1, 2]; text = dollars).data[1][:text] == ["&#36;1k to &#36;2k", "&#36;2k+"]
		# 3-D (WebGL) text decodes no entities
		s = plot_surface([1.0, 2.0], [1.0, 2.0], U; xlabel = "\$\\Delta T\$ (K)", ylabel = dollars[1])
		@test _lookup(s.layout, :scene, :xaxis, :title, :text) == "Δ<i>T</i> (K)"
		@test _lookup(s.layout, :scene, :yaxis, :title, :text) == "\$1k to \$2k"
	end
	# never narrower than measured in the renderer (12 px, plotly's font); `<` and unstyled tags are text
	@testset "text extents count what plotly.js draws" begin
		for (text, drawn) in ("p<0.05 (n>30)" => 92.4, "<strong>Proposed</strong>" => 176.9, "<em>Proposed</em>" => 64.3)
			@test PS._text_extent(text, 12.0)[1] >= drawn
		end
	end
	@testset "title!" begin
		fig = plot_scatter(x, x)
		title!(fig, "Left"; align = :left, offset = (5, 3), fontsize = 20, bold = true)
		t = title(fig)
		@test (t[:text], t[:x], t[:xanchor], sd(t[:pad])[:l], sd(t[:font])[:size]) == ("<b>Left</b>", 0, "left", 5, 20)
		title!(fig, "Mesh \$h\$"; bold = true)                                 # no <b> around math
		@test title(fig)[:text] == "\$\\textbf{Mesh }h\$" && title(fig)[:x] == 0.5
		fresh, f = plot_scatter(x, x), plot_scatter(x, x)
		title!(f, "A two-line\ntitle")
		@test margin(f, :t) > margin(fresh, :t)
		title!(f, "")                                                          # gives the room back
		@test title(f)[:text] == "" && margin(f, :t) == margin(fresh, :t)
		# panel titles of one cell, aligned to its axes; "" removes only that one
		sf = grid(2, 2)
		title!(sf, "(b) err"; row = 1, col = 2, align = :left)
		title!(sf, "(c)"; row = 2, col = 1)
		a = ann(sf, "title:1:2")
		@test (a[:text], a[:x], a[:y], a[:xanchor]) == ("(b) err", dom(sf, :xaxis2)[1], dom(sf, :yaxis2)[2], "left")
		@test ann(sf, "title:2:1")[:x] ≈ sum(dom(sf, :xaxis3)) / 2
		title!(sf, ""; row = 1, col = 2)
		@test isempty(named(sf, "plotlysupply:title:1:2")) && ann(sf, "title:2:1")[:text] == "(c)"
		# it replaces the subplot title of its cell and stands below the column title
		sc = subplots(1, 2; sync = false, subplot_titles = ["one" "two"], column_titles = ["col 1", "col 2"])
		foreach(c -> plot_scatter!(sc, x, x; row = 1, col = c), 1:2)
		title!(sc, "Error"; row = 1, col = 1)
		@test sort([a[:text] for a in annotations(sc)]) == ["Error", "col 1", "col 2", "two"]
		boxes = sort(_svg_boxes(sc, ["g.annotation"])[1]["g.annotation"]; by = last)
		# Each edge is rounded to the nearest pixel. Rows must not overlap.
		@test boxes[1][4] ≈ boxes[2][4] atol = 1
		@test boxes[3][4] ≈ boxes[4][4] atol = 1
		@test boxes[2][4] < min(boxes[3][2], boxes[4][2])
		long = "A rather long panel title for a cell"
		sl = subplots(2, 2; sync = false)
		plot_scatter!(sl, x, x; row = 1, col = 1)
		title!(sl, long; row = 1, col = 1)
		figsize!(sl, :ieee; columns = 1)
		text = ann(sl, "title:1:1")[:text]
		@test occursin("<br>", text) && replace(text, "<br>" => " ") == long
	end
	@testset "a panel title has the size of the grid's titles and keeps its font" begin
		size(sf, c) = _lookup(only(a for a in sf.plot.layout.fields[:annotations] if a.fields[:name] == "plotlysupply:title:1:$c"), :font, :size)
		for style in (:default, :publication, :ieee)
			sf = with_style(() -> subplots(1, 3; sync = false, subplot_titles = ["a" "b" missing]), style)
			title!(sf, "x"; row = 1, col = 1)
			title!(sf, "y"; row = 1, col = 3)
			@test size(sf, 1) == size(sf, 2) == size(sf, 3)
			title!(sf, "x"; row = 1, col = 1, fontsize = 20)
			title!(sf, "z"; row = 1, col = 1)
			@test size(sf, 1) == 20
		end
	end
	@testset "panel_labels!" begin
		sf = grid(1, 3)
		panel_labels!(sf)
		for (c, letter) in enumerate(("a", "b", "c"))
			a = ann(sf, "panel_label:1:$c")
			@test a[:text] == "($letter)" && a[:x] == dom(sf, Symbol(:xaxis, c == 1 ? "" : c))[1] && a[:yanchor] == "bottom"
		end
		panel_labels!(sf; labels = :ABC, format = "{}.", position = :bottomright, outside = false, bold = true)
		a = ann(sf, "panel_label:1:2")
		@test (a[:text], a[:x], a[:y], a[:xanchor]) == ("<b>B.</b>", dom(sf, :xaxis2)[2], dom(sf, :yaxis2)[1], "right")
		@test length(annotations(sf)) == 3                                 # replaced, not added
		panel_labels!(sf; labels = :roman)
		@test [a[:text] for a in annotations(sf)] == ["(i)", "(ii)", "(iii)"]
		sm = subplots(1, 3; sync = false, specs = [Spec() missing Spec()])      # empty cells are skipped
		foreach(c -> plot_scatter!(sm, x, x; row = 1, col = c), (1, 3))
		panel_labels!(sm)
		@test [a[:text] for a in annotations(sm)] == ["(a)", "(b)"]
		# a panel title aligned to the label's corner moves the label beside it
		sf = grid(1, 2)
		panel_labels!(sf)
		title!(sf, "Mesh"; row = 1, col = 1, align = :left)
		a = ann(sf, "panel_label:1:1")
		@test a[:xanchor] == "right" && a[:xshift] < 0 && a[:y] > dom(sf, :yaxis)[2]
		title!(sf, ""; row = 1, col = 1)
		@test ann(sf, "panel_label:1:1")[:xanchor] == "left"
		# the labels of a row share one line, above an :outside_top legend
		set_legend!(sf; row = 1, col = 2, position = :outside_top)
		PS._finalize_figure!(sf)
		a, b = ann(sf, "panel_label:1:1"), ann(sf, "panel_label:1:2")
		@test a[:y] ≈ b[:y] && a[:y] > lg(sf, :legend2)[:y]
	end
	@testset "annotate!" begin
		f = plot_scatter(1:100, (1:100) .^ 2; yscale = "log")
		annotate!(f, 50, 1000, "knee \$k\$"; offset = (30, 20))
		a = annotations(f)[end]
		@test (a[:text], a[:x], a[:y], a[:ax], a[:ay]) == ("\$\\text{knee }k\$", 50, 3.0, 30, -20)
		annotate!(f, 0.02, 0.95, "(a)"; coords = :axes, showarrow = false)
		@test (annotations(f)[end][:xref], annotations(f)[end][:yref]) == ("x domain", "y domain")
		# it keeps its data value when the axis becomes linear or logarithmic
		update_yaxes!(f; type = "linear")
		@test annotations(f)[1][:y] ≈ 1000
		relayout!(f; yaxis_type = "log")
		@test annotations(f)[1][:y] ≈ 3 && annotations(f)[2][:y] == 0.95
		# anchored at an edge, the text clears the frame and its inward ticks
		ieee = with_style(() -> plot_scatter([0.0, 1.0], [0.0, 1.0]), :ieee)
		annotate!(ieee, 0, 0, "note"; coords = :axes, showarrow = false, anchor = :bottomleft)
		len = _lookup(ieee.layout, :yaxis, :ticklen)
		@test annotations(ieee)[end][:xshift] > len && annotations(ieee)[end][:yshift] > len
	end
	@testset "legend_entry!" begin
		fig = plot_scatter(x, [x, 2x])
		legend_entry!(fig, "math \$\\sigma\$"; color = :red, dash = :dash, linewidth = 3)
		t = fig.data[end].fields
		@test t[:x] == [nothing] && t[:name] == mathtext("math \$\\sigma\$") && t[:mode] == "lines"
		@test (sd(t[:line])[:color], sd(t[:line])[:dash], sd(t[:line])[:width]) == ("#FF0000", "dash", 3)
		legend_entry!(fig, "marker"; mode = :markers, color = "0.5", marker_symbol = "s", marker_size = 10)
		m = sd(fig.data[end].fields[:marker])
		@test (m[:symbol], m[:size], m[:color]) == ("square", 10, "#808080")
		# the lines of an entry begin below each other
		@test occursin("{@{}l@{}}", plot_scatter(x, x; legend = "a \$x\$<br>b").data[1][:name])
		@test shown(fig) == [false, false, true, true]
		# the entry joins its cell's legend, or the one figure legend
		sf = grid(2, 2)
		legend_entry!(sf, "proxy"; row = 2, col = 1)
		owner = only(t for t in pl(sf).data if t.fields[:name] == "s21")
		keys3(t) = (t.fields[:xaxis], t.fields[:yaxis], t.fields[:legend])
		@test keys3(pl(sf).data[end]) == keys3(owner)
		legend_entry!(sf, "all"; legend_target = :figure, row = 1, col = 1)
		@test lg(sf, Symbol(pl(sf).data[end].fields[:legend]))[:yref] == "container"
	end
	@testset "set_legend!: options and positions" begin
		fig = plot_scatter(x, [x, 2x]; legend = ["a", "b"], xlabel = "x")
		set_legend!(fig; title = "Runs \$n\$", fontsize = 9, frame = false, entrywidth = 80)
		d = lg(fig)
		@test (sd(d[:title])[:text], sd(d[:font])[:size], d[:borderwidth], d[:entrywidth]) == (mathtext("Runs \$n\$"), 9, 0, 80)
		for (kw, want) in (((position = (1.02, 1.0),), (1.02, 1.0, "left", "top")), ((inset = (0.1, 0.2),), (0.9, 0.8, "right", "top")),
				((position = "Upper-Left",), nothing), ((position = :outside_top,), nothing))
			set_legend!(fig; kw...)
			want === nothing || @test all((lg(fig)[:x], lg(fig)[:y]) .≈ want[1:2]) && corner(fig) == want[3:4]
		end
		@test lg(fig)[:y] > 1 && lg(fig)[:yanchor] == "bottom" && lg(fig)[:orientation] == "h"
		title!(fig, "Fit")                                    # the margin holds the title and the legend
		@test title(fig)[:y] == 1 && margin(fig, :t) > margin(plot_scatter(x, x; title = "Fit"), :t)
		set_legend!(fig; position = :outside_bottom)
		@test (lg(fig)[:yref], lg(fig)[:y]) == ("container", 0)
		set_legend!(fig; position = :outside_left)
		@test (lg(fig)[:xref], lg(fig)[:x]) == ("container", 0)
		set_legend!(fig; position = :outside_right)
		@test lg(fig)[:x] > 1 && lg(fig)[:xanchor] == "left"
		set_legend!(fig; showlegend = false)
		set_legend!(fig; fontsize = 10)                                        # stays hidden
		@test pl(fig).layout.fields[:showlegend] === false
	end
	@testset "set_legend!: columns" begin
		cm = plot_scatter(x, [x .+ k for k in 1:5]; legend = ["a", "b", "c", "d", "e"])
		set_legend!(cm; ncols = 2)                             # column by column, in order
		@test [column(t) for t in cm.data] == [[1, 2], [1, 2], [1, 2], [2, 2], [2, 2]]
		set_legend!(cm; ncols = 1)
		@test lg(cm)[:orientation] == "v" && all(t -> column(t) === nothing, cm.data)
		long = ["Graph eigenvalue error, mesh level 1 (h)", "Doublet projector error at level 2", "Full-model envelope, three frequencies"]
		lf = plot_scatter(x, [x .+ k for k in 1:3]; legend = long)
		@test_logs (:warn, r"3 legend columns .* using 2\.") set_legend!(lf; ncols = 3)
		@test [column(t) for t in lf.data] == [[1, 2], [1, 2], [2, 2]]
		# A click toggles one entry, not its column: a setting of each legend.
		sf = grid(1, 2)
		foreach(c -> plot_scatter!(sf, x, [x, 2x, 3x]; row = 1, col = c, legend = ["a", "b", "c"]), 1:2)
		set_legend!(sf; row = 1, col = 2, ncols = 2)
		clicks() = [get(_lookup(sf.plot.layout, id), :groupclick, nothing) for id in (:legend, :legend2)]
		@test clicks() == [nothing, "toggleitem"]
		set_legend!(sf; row = 1, col = 2, ncols = 1)
		@test clicks() == [nothing, nothing]
	end
	@testset "an automatic legend keeps off marks of every kind" begin
		place(f) = PlotlySupply._scat_legend_memo(f)
		up = [10.0, 11, 12, 13, 14, 15]
		tri = ([0.0, 1, 0, 1], [0.0, 0, 1, 1], [1 2 3; 2 4 3])
		funnel = plot_funnel([100, 60, 30], ["A", "B", "C"]; legend = "a")
		plot_funnel!(funnel, [90, 70, 40], ["A", "B", "C"]; legend = "b")
		for (f, want) in (
				(plot_area(1:6, [up, up]; stack = true, legend = ["a", "b"]), :topleft),
				# the sum peaks at the right, neither series does
				(plot_area(0:4, [[0, 0, 0, 4, 4], [0, 0, 0, 4, 4]]; stack = true, legend = ["a", "b"], yrange = [0, 14]), :topright),
				(plot_area([0:2:10, 0:10], [0:5, (0:10) ./ 5]; stack = true, legend = ["a", "b"]), :topleft),
				(plot_histogram(reduce(vcat, fill.(1:9, 1:9)); legend = "a"), :topleft),
				(plot_waterfall(["a", "b", "c", "d"], [1, 2, 3, 4]; legend = "a"), :topleft),
				(plot_candlestick(1:6, up, up .+ 2, up .- 1, up .+ 1; legend = "a"), :topleft),
				(plot_ohlc(1:6, up, up .+ 2, up .- 1, up .+ 1; legend = "a"), :topleft),
				(funnel, :bottomleft),                             # the first stage is at the top
				(plot_triplot(tri...; legend = "a"), :right))
			@test place(f) === want
		end
		# a legend placed by hand stays when a trace is added
		f = plot_waterfall(["a", "b"], [1, 2]; legend = "a")
		set_legend!(f; position = :bottomright)
		plot_waterfall!(f, ["a", "b"], [2, 2]; legend = "b")
		@test corner(f) == ("right", "bottom")
	end
	@testset "a legend lists each entry once" begin
		@test !any(shown(plot_scatter(x, [x, 2x])))                            # unnamed: no entry
		@test shown(plot_scatter(x, [x, 2x]; legend = ["a", ""])) == [true, false]
		# equal name and style merge; a different style or dedupe = false does not
		for (colors, kw, want) in ((["red", "red"], (;), [true, false]), (["red", "blue"], (;), [true, true]),
				(["red", "red"], (dedupe = false,), [true, true]))
			f = plot_scatter(x, [x, 2x]; legend = ["a", "a"], color = colors)
			set_legend!(f; kw...)
			@test shown(f) == want
		end
		# merges are made again from the traces present
		merged(; n = 3) = (f = plot_scatter(x, [k .* x for k in 1:n]; legend = fill("a", n), color = "red"); set_legend!(f); f)
		f = merged()
		deletetraces!(f, 1)
		@test shown(f) == [true, false]
		f = merged()                                           # hidden by the user: stays hidden
		restyle!(f, 1; showlegend = false)
		set_legend!(f; position = :topleft)
		@test !any(shown(f))
		# outside positions merge equal cell entries into one figure legend, and back
		sm = subplots(1, 3; sync = false)
		for c in 1:3
			plot_scatter!(sm, x, [x, 2x]; legend = ["model", "data"], color = ["black", "red"], row = 1, col = c)
		end
		set_legend!(sm; position = :outside_bottom)
		@test count(shown(sm)) == 2 && !sm.per_subplot_legends && !any(t -> haskey(t.fields, :legend), pl(sm).data)
		set_legend!(sm; legend_target = :cell, position = :topleft)
		@test count(shown(sm)) == 6 && length(unique(t.fields[:legend] for t in pl(sm).data)) == 3
	end
	@testset "SubplotFigure legends" begin
		sf = grid(2, 2; horizontal_spacing = 0.2)
		before = lg(sf)
		set_legend!(sf; row = 1, col = 2, position = (1.03, 1.0))
		@test lg(sf, :legend2)[:x] > dom(sf, :xaxis2)[2] && lg(sf, :legend2)[:y] ≈ dom(sf, :yaxis2)[2]
		set_legend!(sf; row = 2, col = 2, showlegend = false)
		@test lg(sf, :legend4)[:visible] === false && lg(sf) == before                 # other cells untouched
		subplot_legends!(sf; position = :bottomleft, bgcolor = "white", title = "cell")
		@test all(k -> lg(sf, k)[:bgcolor] == "white" && corner(sf, k) == ("left", "bottom"), (:legend, :legend2, :legend3))
		# secondary-y, added and inset traces use their cell's legend
		s = subplots(1, 2; sync = false, specs = [Spec() Spec(secondary_y = true)])
		plot_scatter!(s, x, x; legend = "left", row = 1, col = 1)
		plot_scatter!(s, x, x; legend = "sec", row = 1, col = 2, secondary_y = true)
		add_trace!(s, PB.scatter(x = x, y = 4x, name = "added"); row = 1, col = 2)
		k = inset!(s, (0.55, 0.55, 0.4, 0.4); row = 1, col = 1)
		plot_scatter!(s, x, x; inset = k, legend = "zoom")
		@test [t.fields[:legend] for t in pl(s).data] == ["legend", "legend2", "legend2", "legend"]
		relayout!(s.fig; legend2 = attr(bgcolor = "red", y = 0.5))             # survives later traces
		plot_scatter!(s, x, 3x; legend = "c", row = 1, col = 2)
		@test lg(s, :legend2)[:bgcolor] == "red" && lg(s, :legend2)[:y] == 0.5
		# an :outside_top figure legend goes above the panel titles
		sg = subplots(1, 2; sync = false, per_subplot_legends = false)
		for c in 1:2
			plot_scatter!(sg, x, c .* x; legend = "run $c", row = 1, col = c)
		end
		set_legend!(sg; position = :outside_top)
		title!(sg, "(a) meshes"; row = 1, col = 1)
		@test lg(sg)[:y] > ann(sg, "title:1:1")[:y]
	end
	@testset "outside legends start level with the axes and come back to their place" begin
		sf = grid(1, 2)
		set_legend!(sf; row = 1, col = 1, position = :outside_right)
		place() = (lg(sf), dom(sf, :xaxis))
		before = place()
		_, height = PS._fin_layout_size(pl(sf).layout)
		@test abs(lg(sf)[:y] - dom(sf, :yaxis)[2]) * height <= 1  # one CSS pixel
		@test lg(sf)[:x] > dom(sf, :xaxis)[2]
		set_legend!(sf; showlegend = false)                                    # the plot takes the room
		@test dom(sf, :xaxis)[2] > before[2][2]
		set_legend!(sf; showlegend = true)
		@test place() == before
	end
	@testset "a long legend is drawn whole; a page too small for it is reported" begin
		many(n = 24) = plot_scatter(x, [x .+ k for k in 1:n]; legend = ["design $k" for k in 1:n])
		entries(f) = count("class=\"legendtext\"", String(savefig(f; format = "svg")))
		@test (@test_logs entries(many())) == 24
		@test (@test_logs (:warn, r"too small for the legends.* px higher") entries(with_style(() -> many(60), :ieee))) == 60
	end
	@testset "legends of pie slices" begin
		pies, entries = "g.pielayer g.trace", "text[class^=legend][class\$=text]"
		drawn(f) = _svg_boxes(f, [_LEGENDS, pies, entries])[1]
		pie(; kw...) = plot_pie([3, 2, 1, 1]; labels = ["alpha", "beta", "gamma", "alpha"], kw...)
		# beside the pie on a wide page, below it on a tall one; a repeated label has one entry
		for (width, height, side) in ((500, 300, 1), (300, 500, 2))
			boxes = drawn(pie(; width, height))
			@test only(boxes[_LEGENDS])[side] >= only(boxes[pies])[side + 2]
			@test length(boxes[entries]) == 3
		end
		# each cell lists its own slices; the cell of a pie takes the room of a hidden legend
		sf = subplots(1, 2; sync = false, specs = [Spec(kind = "domain") Spec(kind = "domain")])
		foreach(c -> plot_pie!(sf, [3, 2, 1]; labels = ["alpha", "beta", "gamma"], row = 1, col = c), 1:2)
		boxes = drawn(sf)
		@test length(boxes[entries]) == 6
		@test !any(_overlap(a, b) for a in boxes[_LEGENDS], b in boxes[pies])
		width() = (d = pl(sf).data[1].fields[:domain][:x]; d[2] - d[1])
		set_legend!(sf; row = 1, col = 1, position = :outside_right)
		narrow = width()
		set_legend!(sf; showlegend = false)
		@test width() > narrow + 0.02
		# the place does not depend on the room it took itself, and `ncols` is not for slices
		f = with_style(pie, :ieee)
		place = copy(lg(f))
		foreach(_ -> PS._finalize_figure!(f), 1:3)
		@test lg(f) == place
		set_legend!(f; ncols = 2)
		@test get(lg(f), :orientation, "v") == "v"
	end
	@testset "legends of ternary and polar plots and of coloured map points" begin
		labels = ["g.xtick text", "g.ytick text", "g.ztick text", "g.angularaxistick text", ".atitle", ".btitle", ".ctitle", "g.colorbar"]
		clear(f) = (boxes = _svg_boxes(f, [_LEGENDS; labels])[1];
			!any(_overlap(only(boxes[_LEGENDS]), b) for name in labels for b in boxes[name]))
		soil() = (f = plot_ternary([0.6, 0.2], [0.3, 0.5], [0.1, 0.3]; alabel = "Sand", blabel = "Silt", clabel = "Clay", legend = "signal A");
			plot_ternary!(f, [0.5, 0.3], [0.3, 0.4], [0.2, 0.3]; legend = "measured data"); f)
		disc() = plot_scatterpolar(0:30:330, 1:12; legend = "measured data")
		for style in (:default, :nature)
			@test clear(with_style(soil, style))
			@test all(f -> clear(set_legend!(with_style(f, style); position = :outside_bottom)), (soil, disc))
		end
		@test corner(soil()) == ("right", "top")        # free beside the top of the triangle
		stations = with_style(() -> plot_scattergeo([2.35, 13.4], [48.86, 52.52]; color = [1.0, 2], scope = "europe", legend = "stations"), :ieee)
		colorbar!(stations; title = "Ozone")
		@test clear(stations)
	end
	@testset "the default legend keeps off the data" begin
		sf = subplots(1, 2; sync = false)
		plot_scatter!(sf, 1:10, (1:10) .^ 2; row = 1, col = 1, legend = "rising")
		plot_scatter!(sf, 1:10, 10 .- (1:10); row = 1, col = 2, legend = "falling")
		@test corner(sf) == ("left", "top") && corner(sf, :legend2) == ("right", "top")
		# a position the user chose stays when data arrive
		set_legend!(sf; row = 1, col = 2, position = :bottomright)
		plot_scatter!(sf, 1:10, 1:10; row = 1, col = 2, legend = "more")
		@test corner(sf, :legend2) == ("right", "bottom")
		# filled areas, bars and dates count as data
		days = collect(Dates.Date(2024, 1, 1):Dates.Day(1):Dates.Date(2024, 6, 30))
		for f in (plot_band(1:3, 0, [1, 2, 3]; legend = "b"), plot_scatter(days, eachindex(days); legend = "station"),
				plot_bar(["a", "b", "c", "d"], [[1.0, 2, 3, 4], [1.0, 1, 1, 1]]; legend = ["base", "extra"], barmode = "stack"))
			@test corner(f) != ("right", "top") || lg(f)[:x] > 1
		end
		# no free corner: beside the axes (with room), below them on a narrow figure
		xs = collect(range(0, 1; length = 40))
		function full(; kw...)
			f = plot_scatter(xs, [k .+ 0 .* xs for k in 0:0.25:1]; legend = ["a", "b", "c", "d", "e"], kw...)
			for k in 1:4
				plot_scatter!(f, fill(k / 5, 40), xs; mode = "lines", legend = "v$k")
			end
			return f
		end
		f = full()
		PS._finalize_figure!(f)
		boxes, width, _ = _svg_boxes(f, [_LEGENDS])
		legend = only(boxes[_LEGENDS])
		@test lg(f)[:x] > 1 && only(boxes["plot"])[3] <= legend[1] < legend[3] <= width + 1
		@test lg(full(width = 300, height = 250))[:yref] == "container"
	end
	@testset "invalid calls change nothing" begin
		fig = plot_scatter(x, [x, 2x]; legend = ["a", "b"], title = "keep")
		sf = grid(1, 2)
		for (target, call, needle) in (
				(fig, () -> legend_entry!(fig, "x"; color = "nope"), "invalid colour"), (fig, () -> legend_entry!(fig, ""), "`label` is empty"),
				(fig, () -> title!(fig, "t"; align = :middle), "title!: `align`"), (fig, () -> title!(fig, "t"; offset = (0, 11)), "above the top edge"),
				(fig, () -> title!(fig, "\$x"), "title!: invalid label"), (sf, () -> title!(sf, "t"; row = 1), "`row` and `col`"),
				(sf, () -> panel_labels!(sf; format = "x"), "`format` must contain"), (sf, () -> panel_labels!(sf; labels = ["a"]), "1 label(s) for 2 panel(s)"),
				(sf, () -> panel_labels!(sf; cells = [(1, 1), (1, 1)]), "lists a cell twice"), (fig, () -> set_legend!(fig; ncols = 2, entrywidth = 50), "either `ncols`"),
				(fig, () -> set_legend!(fig; position = :sideways), "unknown legend position :sideways"), (fig, () -> set_legend!(fig; title = "\$x"), "set_legend!: invalid label"),
				(fig, () -> set_legend!(fig; row = 1, col = 1), "omit them"), (sf, () -> set_legend!(sf; row = 1, col = 1, legend_target = :figure), "drop `row`/`col`"),
				(sf, () -> subplot_legends!(sf; position = :nowhere), "subplot_legends!: unknown legend position"), (fig, () -> annotate!(fig, 1, 1, "cost \$5"), "`text`"),
				(fig, () -> title!(fig, "t"; not_a_keyword = 1), "title!: unsupported keyword argument(s) `not_a_keyword`"),
				(fig, () -> set_legend!(fig; show = true), "set_legend!: `show` is not supported"), (fig, () -> tight_layout!(fig; pad = -1), "tight_layout!: "))
			before = state(target)
			@test throws_arg(call, needle)
			@test state(target) == before
		end
	end
	@testset "a SyncPlot window is updated" begin
		scripts = String[]
		backend = (isopen = w -> true, close = w -> nothing, run = (w, s) -> (push!(scripts, s); "ok"))
		sp = SyncPlot(plot_scatter(x, x; legend = "s"), nothing, :w, "div", PS._SyncPlotResources(nothing, backend))
		for (i, verb!) in enumerate((s -> title!(s, "Synced"), panel_labels!, s -> legend_entry!(s, "proxy"),
				s -> set_legend!(s; position = :outside_bottom)))
			verb!(sp)
			@test length(scripts) == i
		end
		@test title(sp.plot)[:text] == "Synced" && sp.plot.data[end].fields[:name] == "proxy" && lg(sp.plot)[:yref] == "container"
	end
end

@testset "an automatic legend comes back with the size of the figure" begin
    V = tan.(range(-1.2, 1.2, 60))
    for style in (:ieee, :nature)
        f = with_style(() -> plot_violin([V, V]; legend = ["a", "b"]), style)
        place() = [get(f.layout[:legend], key, nothing) for key in (:x, :y, :yref, :orientation)]
        before, w, h = place(), f.layout[:width], f.layout[:height]
        figsize!(f, 200, 160)
        @test place() != before
        figsize!(f, w, h)
        @test place() == before
    end
end
