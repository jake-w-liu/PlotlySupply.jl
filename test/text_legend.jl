using Test, PlotlySupply
import Dates

isdefined(@__MODULE__, :_PLOTLYSUPPLY_TESTUTILS) || include("testutils.jl")

# Text and legends: mathtext, title!, panel_labels!, legend_entry!,
# set_legend!/subplot_legends!, the default legend placement and the room the
# finalizer gives titles, labels and legends. Model-level checks only (nothing
# is rendered here).

@testset "text and legends" begin
	PS = PlotlySupply
	PB = PlotlySupply.PlotlyBase
	sd(v) = PS._symbol_dict(v)
	pl(f) = PS._plot_obj(f isa SubplotFigure ? f.fig : f)
	lg(f, key = :legend) = sd(get(pl(f).layout.fields, key, nothing))
	layout_json(f) = PB.JSON.json(pl(f).layout)
	data_json(f) = PB.JSON.json(pl(f).data)
	annotations(f) = Any[sd(a) for a in something(get(pl(f).layout.fields, :annotations, nothing), Any[])]
	named(f, name) = filter(a -> get(a, :name, nothing) == name, annotations(f))
	ann(f, name) = only(named(f, name))
	dom(f, axis) = collect(Float64, _lookup(pl(f).layout, axis, :domain))
	corner(f, key = :legend) = (lg(f, key)[:xanchor], lg(f, key)[:yanchor])
	margin(f, side) = sd(pl(f).layout.fields[:margin])[side]
	shown(t) = get(t.fields, :showlegend, nothing) !== false
	# (column, columns) of a trace in a legend split into columns, else nothing
	column(t) = (m = match(r":(\d+)/(\d+)$", string(get(t.fields, :legendgroup, ""))); m === nothing ? nothing : parse.(Int, m.captures))
	function throws_arg(f, needle::AbstractString)
		err = try
			f(); nothing
		catch caught
			caught
		end
		return err isa ArgumentError && occursin(needle, err.msg)
	end
	function fake_syncplot(p)
		scripts = String[]
		backend = (isopen = w -> true, close = w -> nothing, run = (w, s) -> (push!(scripts, String(s)); "ok"))
		return SyncPlot(p, nothing, :text_probe, "text-probe", PS._SyncPlotResources(nothing, backend)), scripts
	end
	x = collect(1.0:5.0)
	function grid(rows, cols; kw...)
		sf = subplots(rows, cols; sync = false, kw...)
		for r in 1:rows, c in 1:cols
			plot_scatter!(sf, x, x .* (r + c); legend = "s$(r)$(c)", row = r, col = c)
		end
		return sf
	end

	@testset "mathtext conversion" begin
		cases = [
			"(a) Mesh study, \$\\lambda=10^8\$" => "\$\\text{(a) Mesh study, }{\\lambda=10^8}\$",
			"Time \$t\$ (s)" => "\$\\text{Time }t\\text{ (s)}\$",
			"line one\nline two" => "line one<br>line two",
			"a\r\nb\rc" => "a<br>b<br>c",
			"" => "",
			# plain labels (HTML, unicode, backslashes) pass through
			"Plain <b>bold</b> x<sup>2</sup> & λ 温度" => "Plain <b>bold</b> x<sup>2</sup> & λ 温度",
			"C:\\temp\\file" => "C:\\temp\\file",
			# an escaped dollar is a literal dollar
			"cost \\\$5" => "cost &#36;5",
			"cost \\\$5 \$\\gamma\$" => "\$\\text{cost }\\unicode{36}\\text{5 }\\gamma\$",
			# whole-math labels are unchanged
			"\$\\alpha^2 + \\beta_1\$" => "\$\\alpha^2 + \\beta_1\$",
			"\$\$\\sum_i x_i^2\$\$" => "\$\$\\sum_i x_i^2\$\$",
			# text segments print literally: %, braces, backslashes, < and >
			"Error 5% \$\\epsilon\$" => "\$\\text{Error 5% }\\epsilon\$",
			"open { brace \$x\$" => "\$\\text{open }\\{\\text{ brace }x\$",
			"C:\\temp \$x\$" => "\$\\text{C:}\\backslash\\text{temp }x\$",
			"a < b, \$x\$ > c" => "\$\\text{a }{<}\\text{ b, }x\\text{ }{>}\\text{ c}\$",
			# entities decode, <br> starts a row
			"20&deg;C &mu; \$x\$" => "\$\\text{20°C μ }x\$",
			"a<br>b \$x\$" => "\$\\begin{array}{c}{\\text{a}}\\\\{\\text{b }x}\\end{array}\$",
			# matplotlib macros, raw % and # inside math
			"\$\\mathdefault{10^{3}}\$" => "\${10^{3}}\$",
			"\$20\\degree\$C" => "\${20{^\\circ}}\\text{C}\$",
			"\$50%\$ rate" => "\${50\\%}\\text{ rate}\$",
			"\$a#b\$" => "\$a\\#b\$",
			# a switch inside a math piece does not restyle the following text
			"\$\\bf X\$ after" => "\${\\bf X}\\text{ after}\$",
			"sum \$\$\\sum_i x_i\$\$ end" => "\$\\text{sum }{\\displaystyle \\sum_i x_i}\\text{ end}\$",
			# each math piece is its own formula (a leading sign stays unary)
			"Mode axis: \$-3.1^\\circ\$" => "\$\\text{Mode axis: }{-3.1^\\circ}\$",
			"\$\\alpha\$\$x\$" => "\$\\alpha x\$",
			# several lines become an array
			"(a) Mixed strain\n\$-u_2(0,1)=0.17\$" => "\$\\begin{array}{c}{\\text{(a) Mixed strain}}\\\\{-u_2(0,1)=0.17}\\end{array}\$",
			"\$x\$\n\$[0,1]\$" => "\$\\begin{array}{c}{x}\\\\{[0,1]}\\end{array}\$",
			# a <br> tag inside the math breaks the line too (a tag named br or br/)
			"\$a<br>b\$" => "\$\\begin{array}{c}{a}\\\\{b}\\end{array}\$",
			"x \$a<br/>b\$" => "\$\\begin{array}{c}{\\text{x }a}\\\\{b}\\end{array}\$",
			"\$a<BR />b\$ c" => "\$\\begin{array}{c}{a}\\\\{b\\text{ c}}\\end{array}\$",
			# other < and > stay math
			"\$a<b, c>d\$" => "\$a<b, c>d\$",
		]
		for (input, want) in cases
			@test mathtext(input) == want
		end
		@test mathtext("a\n\$x\$"; align = :left) == "\$\\begin{array}{l}{\\text{a}}\\\\{x}\\end{array}\$"
		@test mathtext("a\n\$x\$"; align = :right) == "\$\\begin{array}{r}{\\text{a}}\\\\{x}\\end{array}\$"
		@test mathtext(L"Area $A$ (m)") == "\$\\text{Area }A\\text{ (m)}\$"
		@test mathtext(SubString("xx Time \$t\$", 4)) == "\$\\text{Time }t\$"
		# size prefix: math only, not applied twice
		@test mathtext("Time \$t\$"; size = "large") == "\$\\large{\\text{Time }t}\$"
		@test mathtext("plain"; size = "\\large") == "plain"
		@test mathtext(mathtext("Time \$t\$"; size = "\\large"); size = "\\large") == "\$\\large{\\text{Time }t}\$"
		# converting a converted label again changes nothing
		for s in ("(a) Mesh, \$\\lambda\$", "cost \\\$5 and \\\$10", "a < b, \$x\$", "&amp;lt; \$x\$", "\$x\$\n\$[0,1]\$",
				"\$a<br>b\$")
			once = mathtext(s)
			@test mathtext(once) == once
		end
		# errors: ArgumentError for labels MathJax would blank or garble
		for bad in ("cost \$5", "\$x", "x\$", "\$a\$\$", "\$\\\$5\$", "\$x}\$", "\$\\frac{a}{b\$", "\$\\left( x\$",
				"<b>bold</b> \$x\$", "\$\\frac{a\n}{b}\$", String(UInt8[0x61, 0xff, 0x24, 0x78, 0x24]))
			@test_throws ArgumentError mathtext(bad)
		end
		for kw in ((align = :middle,), (size = "\\footnotesize",), (size = "12pt",))
			@test_throws ArgumentError mathtext("\$x\$"; kw...)
		end
		# a label error names the function the user called
		for (name, call) in ("xlabel!" => () -> xlabel!(plot_scatter(x, x), "bad \$x"),
				"plot_scatter" => () -> plot_scatter(x, x; legend = "bad \$x"),
				"plot_heatmap" => () -> plot_heatmap([1.0 2.0; 3.0 4.0]; colorbar_title = "bad \$x"),
				"xticks!" => () -> xticks!(plot_scatter(x, x), [1, 2], ["a", "bad \$x"]))
			@test throws_arg(call, name * ": ")
		end
	end

	@testset "set_default_mathtext! / get_default_mathtext" begin
		defaults = (enabled = true, size = "", font = "", inherit_text_font = nothing)
		@test get_default_mathtext() == defaults
		try
			@test set_default_mathtext!(true; size = "large") == (enabled = true, size = "\\large", font = "", inherit_text_font = nothing)
			# labels written by the plotting functions follow the setting
			@test _lookup(plot_scatter(x, x; xlabel = "Time \$t\$").layout, :xaxis, :title, :text) == "\$\\large{\\text{Time }t}\$"
			@test mathtext("\$x\$"; size = "") == "\$x\$"
			# disabled: 1.x labels pass through (only newlines change)
			set_default_mathtext!(false)
			@test _lookup(plot_scatter(x, x; xlabel = "price \$5\nnext").layout, :xaxis, :title, :text) == "price \$5<br>next"
			@test mathtext("Time \$t\$") == "\$\\text{Time }t\$"
			# validation happens before the settings change
			set_default_mathtext!()
			@test_throws ArgumentError set_default_mathtext!(true; size = "\\footnotesize")
			@test_throws ArgumentError set_default_mathtext!(true; font = "NoSuchFont")
			@test get_default_mathtext() == defaults
		finally
			set_default_mathtext!()
		end
	end

	@testset "text drawn without MathJax is written as Unicode" begin
		# colorbar tick labels (plotly.js never finishes MathJax there)
		labels = ["\$10^{-3}\$", "b", "\$\\alpha\$"]
		want = ["10<sup>\u22123</sup>", "b", "\u03b1"]
		ticktext(tr) = sd(get(tr.fields, :colorbar, nothing))[:ticktext]
		U = [1.0 2.0; 3.0 4.0]
		@test ticktext(plot_heatmap(U; colorbar_ticks = [1, 2.5, 4], colorbar_ticklabels = labels).data[1]) == want
		fig = plot_contour(U)
		colorbar!(fig; ticks = [1, 2.5, 4], ticklabels = labels)
		@test ticktext(fig.data[1]) == want
		fig = plot_heatmap(U)
		colorbar!(fig; ticks = [1, 2, 3], ticklabels = ["\$\\frac{a+b}{2}\$", "\$\\sqrt{x}\$", "Height \$h\$ (m)"])
		@test ticktext(fig.data[1]) == ["(a+b)/2", "√x", "Height h (m)"]
		# 3-D (WebGL) axis titles
		s = plot_surface([1.0, 2.0], [1.0, 2.0], U; xlabel = "\$\\Delta T\$ (K)", ylabel = "\$k_0 a\$")
		@test _lookup(s.layout, :scene, :xaxis, :title, :text) == "\u0394T (K)"
		@test _lookup(s.layout, :scene, :yaxis, :title, :text) == "k<sub>0</sub>a"
		# A literal dollar is written as the entity plotly decodes, never as `$`:
		# plotly hands any SVG text with two `$` to MathJax, and colorbar tick
		# labels "\$1k to \$2k" were typeset (the export waited for its timeout).
		escaped = "\\\$1k to \\\$2k"
		@test PS._label_plain(escaped) == "&#36;1k to &#36;2k"
		@test PS._label_plain(PS._label_plain(escaped)) == PS._label_plain(escaped)
		# a dollar sign the math converts to (`\unicode{36}`, `\text{\$}`) as well
		@test PS._label_plain("\$\\unicode{36}5\$ or \$\\text{\\\$}x\$") == "&#36;5 or &#36;x"
		dollars = ["&#36;1k to &#36;2k", "&#36;2k+"]
		@test ticktext(plot_heatmap(U; colorbar_ticks = [1, 4], colorbar_ticklabels = [escaped, "\\\$2k+"]).data[1]) == dollars
		fig = plot_contour(U)
		colorbar!(fig; ticks = [1, 4], ticklabels = [escaped, "\\\$2k+"])
		@test ticktext(fig.data[1]) == dollars
		@test ticktext(plot_surface([1.0, 2.0], [1.0, 2.0], U; colorbar_ticks = [1, 4],
			colorbar_ticklabels = [escaped, "\\\$2k+"]).data[1]) == dollars
		@test pl(plot_bar(["a", "b"], [1, 2]; text = [escaped, "b"])).data[1][:text] == [dollars[1], "b"]
		# WebGL scene text does not decode entities: a raw dollar there
		s = plot_surface([1.0, 2.0], [1.0, 2.0], U; xlabel = escaped)
		@test _lookup(s.layout, :scene, :xaxis, :title, :text) == "\$1k to \$2k"
	end

	@testset "text estimates count what plotly.js draws" begin
		# plotly.js 2.35.2 (svg_text_utils) styles the tags sup, sub, s, u, b, i,
		# a, span and em (bold italic) and decodes a few entities; any other
		# `<…>` or `&…;` is drawn as written.
		ext(s) = PS._text_extent(s, 12.0; family = "Arial")[1]
		@test ext("p<0.05 (n>30)") ≈ ext("p&lt;0.05 (n&gt;30)")
		@test ext("<strong>Proposed</strong>") ≈ ext("&lt;strong&gt;Proposed&lt;/strong&gt;")
		@test ext("a<br/>b") ≈ ext("a&lt;br/&gt;b")                   # no line break for plotly
		@test ext("A&mdash;B") ≈ ext("A&amp;mdash;B")
		@test ext("&#X41;&AMP;") ≈ ext("&amp;#X41;&amp;AMP;")       # not entities (upper case)
		@test ext("&#x41;&#65;&lt;") ≈ ext("AA<")
		@test ext("a&nbsp;b") ≈ ext("a b") && ext("a&#160;b") ≈ ext("a b")
		# the styled tags: bold, italic (wider than bold: the slant's ink), the
		# rest plain; scripts shrink, nested ones again; a closing tag ends the
		# innermost open one, and an open tag goes on over a line break
		@test ext("<b>Proposed</b>") > ext("Proposed") && ext("<B>Proposed</B>") ≈ ext("<b>Proposed</b>")
		@test ext("<i>Proposed</i>") > ext("<b>Proposed</b>")
		@test ext("<em>Proposed</em>") ≈ ext("<b><i>Proposed</i></b>")
		@test ext("<span style=\"color:red\">x</span><u>y</u><s>z</s><a href=\"#\">w</a>") ≈ ext("xyzw")
		@test ext("x<sup>2</sup>") < ext("x2") && ext("<sup>a<sup>b</sup></sup>") < ext("<sup>ab</sup>")
		@test ext("<b>a</i>b</b>c") ≈ ext("<b>a</b>bc")
		@test ext("<b>x<br>Proposed</b>") ≈ ext("<b>Proposed</b>")
		# never smaller than drawn: legend entries measured in the renderer
		# (12 px, plotly's default font list)
		for (text, drawn) in ("p<0.05 (n>30)" => 92.4, "<strong>Proposed</strong>" => 176.9, "<em>Proposed</em>" => 64.3)
			@test PS._text_extent(text, 12.0)[1] >= drawn
		end
	end

	@testset "the character counts of tick labels and titles decode entities" begin
		# The tick-label and title-wrap estimates count characters; an entity
		# plotly.js decodes (the `&#36;` an escaped dollar is written as)
		# counted as its five characters: "&#36;5" was six wide.
		@test PS._fin_text_chars("&#36;5") == 2 && PS._fin_text_chars("a&amp;b") == 3
		@test PS._fin_text_chars("&#x24;&lt;") == 2 && PS._fin_text_chars("&nbsp;") == 1
		# what plotly.js draws as written is counted as written
		@test PS._fin_text_chars("&mdash;") == 7 && PS._fin_text_chars("&#X41;") == 6
		# Only the tags plotly.js styles are markup; any other `<…>` is drawn
		# as written ("p<0.05 (n>30)" counted 4 for its 13 characters).
		@test PS._fin_text_chars("p<0.05 (n>30)") == 13 && PS._fin_text_chars("x <strong>y</strong>") == 20
		@test PS._fin_text_chars("<b>bold</b> a<SUP>2</SUP>") == 7 && PS._fin_text_chars("a<br>b") == 2
		@test PS._fin_text_chars("<span style=\"color:red\">red</span>") == 3
		f = plot_scatter(1:2, [1.0, 2.0])
		yticks!(f, [1, 2], ["\\\$1", "\\\$2"])
		axis = pl(f).layout.fields[:yaxis]
		@test _lookup(pl(f).layout, :yaxis, :ticktext) == ["&#36;1", "&#36;2"]
		@test PS._fin_tick_chars(axis, 1.0, 2.0, 300.0, false, true) == 2
	end

	@testset "title!: figure title" begin
		fig = plot_scatter(x, x)
		@test title!(fig, "Hello") === nothing
		t = sd(pl(fig).layout.fields[:title])
		@test t[:text] == "Hello" && t[:x] == 0.5 && t[:xanchor] == "center"
		@test t[:yref] == "container" && t[:y] == 1 && t[:yanchor] == "top"
		top = sd(t[:pad])[:t]
		title!(fig, "Left"; align = :left, offset = (5, 3), fontsize = 20, bold = true)
		t = sd(pl(fig).layout.fields[:title])
		@test t[:text] == "<b>Left</b>" && t[:x] == 0 && t[:xanchor] == "left"
		@test sd(t[:pad])[:t] == top - 3 && sd(t[:pad])[:l] == 5          # offset (dx, dy): right and up
		@test sd(t[:font])[:size] == 20
		title!(fig, "Right"; align = "right", offset = [-4, -2])
		t = sd(pl(fig).layout.fields[:title])
		@test t[:x] == 1 && t[:xanchor] == "right" && sd(t[:pad])[:r] == 4 && sd(t[:pad])[:t] == top + 2
		# bold math: \textbf on the text runs, never <b> around math
		title!(fig, "Mesh \$h\$"; bold = true)
		@test sd(pl(fig).layout.fields[:title])[:text] == "\$\\textbf{Mesh }h\$"
		title!(fig, L"\alpha")
		@test sd(pl(fig).layout.fields[:title])[:text] == "\$\\alpha\$"
		title!(fig, SubString("abcdef", 1, 3))
		@test sd(pl(fig).layout.fields[:title])[:text] == "abc"
		title!(fig, "")
		@test sd(pl(fig).layout.fields[:title])[:text] == ""
		# a title of several lines gets more room than one line
		one, two = plot_scatter(x, x), plot_scatter(x, x)
		title!(one, "One line"); title!(two, "Two-line\nfigure title")
		PS._finalize_figure!(one); PS._finalize_figure!(two)
		@test margin(two, :t) > margin(one, :t)
		# the room above does not depend on the order of title! and secondary_xaxis!
		a = plot_scatter(x, x; xlabel = "x"); secondary_xaxis!(a, v -> 2v, v -> v / 2; title = "double"); title!(a, "Field")
		b = plot_scatter(x, x; xlabel = "x"); title!(b, "Field"); secondary_xaxis!(b, v -> 2v, v -> v / 2; title = "double")
		PS._finalize_figure!(a); PS._finalize_figure!(b)
		@test margin(a, :t) == margin(b, :t)
	end

	@testset "title!: panel titles of SubplotFigure cells" begin
		sf = grid(2, 2)
		@test title!(sf, "(b) err \$e\$"; row = 1, col = 2, align = :left) === sf
		a = ann(sf, "plotlysupply:title:1:2")
		@test a[:text] == mathtext("(b) err \$e\$"; align = :left)
		@test a[:x] == dom(sf, :xaxis2)[1] && a[:y] == dom(sf, :yaxis2)[2]
		@test a[:xanchor] == "left" && a[:yanchor] == "bottom" && a[:xref] == "paper" && a[:showarrow] === false
		gap = a[:yshift]
		title!(sf, "(b)"; row = 1, col = 2, align = :right, offset = (2, 3), fontsize = 11, bold = true)
		a = ann(sf, "plotlysupply:title:1:2")
		@test a[:text] == "<b>(b)</b>" && a[:x] == dom(sf, :xaxis2)[2] && a[:xanchor] == "right"
		@test a[:xshift] == 2 && a[:yshift] == gap + 3 && sd(a[:font])[:size] == 11
		title!(sf, "(c)"; row = 2, col = 1)
		@test ann(sf, "plotlysupply:title:2:1")[:x] ≈ sum(dom(sf, :xaxis3)) / 2
		title!(sf, ""; row = 1, col = 2)                         # removes only that title
		@test isempty(named(sf, "plotlysupply:title:1:2")) && length(named(sf, "plotlysupply:title:2:1")) == 1
		title!(sf, "Figure"; align = :left)
		@test sd(pl(sf).layout.fields[:title])[:text] == "Figure"
		# subplot_titles are panel titles: set_fonts! sizes them, title! replaces them
		st = subplots(1, 2; sync = false, subplot_titles = ["A" "B"])
		plot_scatter!(st, x, x; row = 1, col = 2)
		set_fonts!(st; title = 17)
		@test sd(ann(st, "plotlysupply:title:1:2")[:font])[:size] == 17
		title!(st, "New B"; row = 1, col = 2)
		@test sort([a[:text] for a in annotations(st)]) == ["A", "New B"]
		# column and row titles keep the panel titles' gap from the frame
		sc = subplots(2, 2; sync = false, subplot_titles = ["a" "b"; "c" "d"], column_titles = ["\$\\alpha\$", "C2"], row_titles = ["R1", "R2"])
		byname = Dict(a[:name] => a for a in annotations(sc) if haskey(a, :name))
		@test byname["plotlysupply:title!:1:1:column"][:yshift] == byname["plotlysupply:title:1:1"][:yshift]
		@test byname["plotlysupply:title!:1:2:row"][:xshift] == byname["plotlysupply:title:1:1"][:yshift]
		# a row title beside a cell spanning two rows: one per row band, upper first
		sr = subplots(2, 1; sync = false, specs = Any[Spec(rowspan = 2); missing], row_titles = ["Row 1", "Row 2"])
		plot_scatter!(sr, x, x; row = 1, col = 1)
		rows = [a for a in annotations(sr) if startswith(string(get(a, :text, "")), "Row")]
		@test [a[:text] for a in rows] == ["Row 1", "Row 2"] && rows[1][:y] > rows[2][:y]
		@test all(a -> a[:x] ≈ dom(sr, :xaxis)[2], rows)
	end

	@testset "title!: long panel titles are broken into lines for the figure size" begin
		xs = collect(range(0.0, 1.0; length = 40))
		long = "A rather long panel title for a cell"
		sf = subplots(2, 2; sync = false)
		for r in 1:2, c in 1:2
			plot_scatter!(sf, xs, xs .^ (r + c); row = r, col = c, xlabel = "x", ylabel = "y")
		end
		title!(sf, long; row = 1, col = 1, align = :right)
		panel_labels!(sf)
		figsize!(sf, :ieee; columns = 1, aspect = 0.8)
		text = ann(sf, "plotlysupply:title:1:1")[:text]
		lines = split(text, "<br>")
		@test length(lines) >= 2 && replace(text, "<br>" => " ") == long
		@test all(l -> length(split(l)) >= 2, lines)                # balanced: no lone word
		# a larger export draws it whole and leaves the figure as it was
		before = PB.JSON.json(pl(sf))
		e = PS._finalize_export_copy(pl(sf), (width = 1400, height = 1000))
		@test only(a for a in sd.(e.layout.fields[:annotations]) if get(a, :name, "") == "plotlysupply:title:1:1")[:text] == long
		@test PB.JSON.json(pl(sf)) == before
		# a bold title keeps its weight on every line; a math title stays whole
		sb = with_style(:ieee) do
			sb = subplots(1, 2; sync = false)
			for c in 1:2
				plot_scatter!(sb, xs, xs .^ c; row = 1, col = c)
			end
			title!(sb, "Electric field magnitude near the tip"; row = 1, col = 1, bold = true)
			title!(sb, "\$E_z\$ along the axis of the probe tip, normalised"; row = 1, col = 2)
			sb
		end
		t1, t2 = ann(sb, "plotlysupply:title:1:1")[:text], ann(sb, "plotlysupply:title:1:2")[:text]
		@test occursin("<br>", t1) && replace(t1, "<br>" => " ") == "<b>Electric field magnitude near the tip</b>"
		@test !occursin("<br>", t2)
	end

	@testset "panel_labels!" begin
		sf = grid(1, 3)
		@test panel_labels!(sf) === sf
		for (c, letter) in enumerate(("a", "b", "c"))
			a = ann(sf, "plotlysupply:panel_label:1:$(c)")
			xa = c == 1 ? :xaxis : Symbol("xaxis", c)
			ya = c == 1 ? :yaxis : Symbol("yaxis", c)
			@test a[:text] == "($(letter))" && a[:x] == dom(sf, xa)[1] && a[:y] == dom(sf, ya)[2]
			@test a[:xanchor] == "left" && a[:yanchor] == "bottom"      # outside, above the top-left corner
		end
		panel_labels!(sf; labels = :ABC, format = "{}.", position = :bottomright, outside = false, bold = true, fontsize = 9)
		@test count(a -> startswith(string(get(a, :name, "")), "plotlysupply:panel_label:"), annotations(sf)) == 3
		a = ann(sf, "plotlysupply:panel_label:1:2")
		@test a[:text] == "<b>B.</b>" && a[:x] == dom(sf, :xaxis2)[2] && a[:y] == dom(sf, :yaxis2)[1]
		@test a[:xanchor] == "right" && a[:yanchor] == "bottom" && a[:xshift] < 0 && a[:yshift] > 0   # inside the corner
		@test sd(a[:font])[:size] == 9
		panel_labels!(sf; labels = :roman)
		@test [ann(sf, "plotlysupply:panel_label:1:$(c)")[:text] for c in 1:3] == ["(i)", "(ii)", "(iii)"]
		panel_labels!(sf; labels = ["x", "y"], cells = [(1, 3), (1, 1)])
		@test ann(sf, "plotlysupply:panel_label:1:3")[:text] == "(x)" && ann(sf, "plotlysupply:panel_label:1:1")[:text] == "(y)"
		# empty grid cells are skipped in row-major order
		sm = subplots(1, 3; sync = false, specs = [Spec() missing Spec()])
		plot_scatter!(sm, x, x; row = 1, col = 1)
		plot_scatter!(sm, x, x; row = 1, col = 3)
		panel_labels!(sm)
		@test ann(sm, "plotlysupply:panel_label:1:3")[:text] == "(b)" && isempty(named(sm, "plotlysupply:panel_label:1:2"))
		fig = plot_scatter(x, x)
		@test panel_labels!(fig; labels = ["A"], format = "{}") === nothing
		@test ann(fig, "plotlysupply:panel_label:1:1")[:text] == "A"
		@test throws_arg(() -> panel_labels!(fig; cells = [(1, 1)]), "omit it")
	end

	@testset "panel labels make way for corner-aligned panel titles" begin
		sf = grid(1, 2)
		panel_labels!(sf; bold = true)
		label(c) = ann(sf, "plotlysupply:panel_label:1:$(c)")
		# a left-aligned title takes the corner; the label moves beside it, outside the axes
		title!(sf, L"Mesh, $h = 0.1$"; row = 1, col = 1, align = :left)
		@test label(1)[:xanchor] == "right" && label(1)[:xshift] < 0 && label(1)[:x] == dom(sf, :xaxis)[1]
		@test ann(sf, "plotlysupply:title:1:1")[:xanchor] == "left"
		# the label rides on the title's line (baselines aligned, so y differs by less than the gap to the frame)
		top = dom(sf, :yaxis)[2]
		ty = ann(sf, "plotlysupply:title:1:1")[:y]
		@test label(1)[:y] > top && ty > top && abs(label(1)[:y] - ty) < ty - top
		# a centred title leaves its label at the corner; removing the title puts it back
		title!(sf, "Error"; row = 1, col = 2)
		@test label(2)[:xanchor] == "left" && !haskey(label(2), :xshift)
		title!(sf, ""; row = 1, col = 1)
		@test label(1)[:xanchor] == "left" && !haskey(label(1), :xshift)
		# the right corner mirrors the left one
		title!(sf, "Error"; row = 1, col = 2, align = :right)
		panel_labels!(sf; position = :topright)
		@test label(2)[:x] == dom(sf, :xaxis2)[2] && label(2)[:xanchor] == "left" && label(2)[:xshift] > 0
		# a centred math title of a narrow :ieee cell also pushes its label beside the corner
		xs = range(0, 1; length = 40)
		sv = with_style(:ieee) do
			sv = subplots(2, 2; sync = false, subplot_titles = ["Mesh \$h = 0.1\$", "Mesh \$h = 0.05\$", "Error map", "Convergence"])
			plot_scatter!(sv, xs, sin.(4xs); row = 1, col = 1, legend = "\$u_h\$")
			plot_scatter!(sv, xs, sin.(4xs); row = 1, col = 2)
			plot_heatmap!(sv, collect(range(0, 4; length = 41)), collect(range(0, 2; length = 21)), rand(41, 21); row = 2, col = 1)
			plot_scatter!(sv, xs, xs .^ 2; row = 2, col = 2)
			panel_labels!(sv)
			sv
		end
		@test ann(sv, "plotlysupply:panel_label:1:1")[:xanchor] == "right"
		@test get(ann(sv, "plotlysupply:panel_label:2:1"), :xanchor, "left") == "left"
	end

	@testset "the titles and labels of a row share one line" begin
		xs = collect(range(0, 1; length = 30))
		for legend_cell in (1, 2)
			sf = subplots(1, 2; sync = false)
			plot_scatter!(sf, xs, xs .^ 2; row = 1, col = 1, legend = "square", xlabel = "x", ylabel = "y")
			plot_scatter!(sf, xs, [xs, 1 .- xs]; row = 1, col = 2, legend = ["radiated", "TM\$_0\$ reflected"], xlabel = "x", ylabel = "y")
			title!(sf, "reduced model"; row = 1, col = 1)
			set_legend!(sf; row = 1, col = legend_cell, position = :outside_top, ncols = 2)
			panel_labels!(sf; bold = true)
			PS._finalize_figure!(sf)
			a, b = ann(sf, "plotlysupply:panel_label:1:1"), ann(sf, "plotlysupply:panel_label:1:2")
			@test abs(a[:y] - b[:y]) <= 1e-6 && get(a, :yshift, 0) == get(b, :yshift, 0)
			@test ann(sf, "plotlysupply:title:1:1")[:y] ≈ a[:y]
			key = legend_cell == 1 ? :legend : :legend2
			@test a[:y] > lg(sf, key)[:y]                          # the line is above the legend
		end
		# titles of different depths share a baseline: a plain title sits higher than a fraction
		sf = subplots(1, 2; sync = false)
		for c in 1:2
			plot_scatter!(sf, 1:3, (1:3) .* c; row = 1, col = c)
		end
		title!(sf, "(a) plain"; row = 1, col = 1)
		title!(sf, "\$\\frac{a}{b}\$"; row = 1, col = 2)
		@test ann(sf, "plotlysupply:title:1:1")[:y] > ann(sf, "plotlysupply:title:1:2")[:y]
	end

	@testset "legend_entry!" begin
		fig = plot_scatter(x, [x, 2x]; legend = ["", ""])
		@test legend_entry!(fig, "line only"; color = :red, dash = :dash, linewidth = 3) === nothing
		t = fig.data[end].fields
		@test t[:x] == [nothing] && t[:y] == [nothing]                 # a proxy draws nothing
		@test t[:name] == "line only" && t[:showlegend] === true && t[:mode] == "lines"
		@test sd(t[:line])[:color] == "#FF0000" && sd(t[:line])[:dash] == "dash" && sd(t[:line])[:width] == 3
		legend_entry!(fig, "marker only"; mode = :markers, color = "#d62728", marker_symbol = "o", marker_size = 10)
		m = sd(fig.data[end].fields[:marker])
		@test fig.data[end].fields[:mode] == "markers" && m[:symbol] == "circle" && m[:size] == 10
		legend_entry!(fig, "patch"; patch = true, color = "rgba(0,0,255,0.3)")
		m = sd(fig.data[end].fields[:marker])
		@test m[:symbol] == "square" && m[:color] == "rgba(0,0,255,0.3)"
		legend_entry!(fig, " ")                                         # a spacer: no symbol
		@test sd(fig.data[end].fields[:line])[:color] == "rgba(0,0,0,0)"
		# matplotlib grey levels and "none" colours
		legend_entry!(fig, "grey"; mode = "lines+markers", color = "0.35", marker_color = "0.5", marker_line_color = :black)
		t = fig.data[end].fields
		@test sd(t[:line])[:color] == "#595959" && sd(t[:marker])[:color] == "#808080"
		legend_entry!(fig, "hollow"; mode = "markers", marker_symbol = "s", marker_color = "None", color = "0")
		m = sd(fig.data[end].fields[:marker])
		@test m[:symbol] == "square-open" && m[:color] == "#000000"
		legend_entry!(fig, "math \$\\sigma\$"; legendgroup = "g1", opacity = 0.5)
		t = fig.data[end].fields
		@test t[:name] == mathtext("math \$\\sigma\$") && t[:legendgroup] == "g1" && t[:opacity] == 0.5
		legend_entry!(fig, "custom dash"; dash = "5px,10px")
		@test sd(fig.data[end].fields[:line])[:dash] == "5px,10px"
		@test pl(fig).layout.fields[:showlegend] === true
		@test all(i -> fig.data[i].fields[:showlegend] === false, 1:2)  # the unnamed data stay hidden
		n, before = length(fig.data), layout_json(fig)
		for (kw, needle) in (((;), "`label` is empty"), ((mode = "bars",), "`mode` must be"),
				((dash = "dashed",), "`dash` must be one of"), ((opacity = 2,), "`opacity`"),
				((legend_target = :axes,), "`legend_target`"), ((color = "nope",), "invalid colour \"nope\""),
				((marker_color = "1.5",), "`marker_color`"), ((row = 1, col = 1), "legend_entry!"))
			@test throws_arg(() -> legend_entry!(fig, isempty(kw) ? "" : "x"; kw...), needle)
		end
		@test length(fig.data) == n && layout_json(fig) == before
		# cells: the proxy joins its cell's axes and legend, or the figure legend
		sf = grid(2, 2)
		@test legend_entry!(sf, "proxy21"; color = "black", row = 2, col = 1) === sf
		t = pl(sf).data[end].fields
		owner = only(tr for tr in pl(sf).data if tr.fields[:name] == "s21")
		@test (t[:xaxis], t[:yaxis], t[:legend]) == (owner.fields[:xaxis], owner.fields[:yaxis], owner.fields[:legend])
		legend_entry!(sf, "all panels"; color = "gray", legend_target = :figure, row = 1, col = 1)
		id = pl(sf).data[end].fields[:legend]
		@test id != owner.fields[:legend] && lg(sf, Symbol(id))[:yref] == "container"
		cell_box = lg(sf, :legend2)
		set_legend!(sf; legend_target = :figure, position = :outside_top, ncols = 1)   # moves only that box
		@test lg(sf, Symbol(id))[:y] > 1 && lg(sf, :legend2) == cell_box
		sg = subplots(1, 2; sync = false, per_subplot_legends = false)
		plot_scatter!(sg, x, x; legend = "a", row = 1, col = 1)
		legend_entry!(sg, "p"; row = 1, col = 2)
		@test !haskey(pl(sg).data[end].fields, :legend)                 # the one figure legend
	end

	@testset "label helpers accept LaTeXString and SubString" begin
		sub = SubString("xx time (s) yy", 4, 11)
		math = L"$\alpha_1$ (rad)"
		sf = grid(2, 2)
		title!(sf, math)
		@test sd(pl(sf).layout.fields[:title])[:text] == mathtext(String(math))
		xlabel!(sf, math; row = 2, col = 2)
		ylabel!(sf, sub; row = 2, col = 2)
		@test _lookup(pl(sf).layout, :xaxis4, :title, :text) == mathtext(String(math))
		@test _lookup(pl(sf).layout, :yaxis4, :title, :text) == "time (s)"
		xticks!(sf, [1, 2], [math, sub]; row = 2, col = 2)
		@test _lookup(pl(sf).layout, :xaxis4, :ticktext) == [mathtext(String(math)), "time (s)"]
		panel_labels!(sf; labels = [sub, math, "c", "d"], format = SubString("[({})]", 2, 5))
		@test ann(sf, "plotlysupply:panel_label:1:1")[:text] == "(time (s))"
		fig = plot_scatter(x, x)
		legend_entry!(fig, math; color = SubString("xred", 2, 4))
		@test fig.data[end].fields[:name] == mathtext(String(math))
	end

	@testset "set_legend!: options of a Plot" begin
		fig = plot_scatter(x, [x, 2x, 3x]; legend = ["a", "b", "c"])
		placed = (lg(fig)[:x], lg(fig)[:y])
		set_legend!(fig; ncols = 3)
		d = lg(fig)
		@test d[:orientation] == "h" && d[:traceorder] == "grouped"
		@test [column(t) for t in pl(fig).data] == [[1, 3], [2, 3], [3, 3]]
		@test (d[:x], d[:y]) == placed                                   # the position is kept
		set_legend!(fig; entrywidth = 80, itemwidth = 40)
		d = lg(fig)
		@test d[:entrywidth] == 80 && d[:entrywidthmode] == "pixels" && d[:itemwidth] == 40
		set_legend!(fig; ncols = 1)                                      # one column: a plain vertical legend
		@test lg(fig)[:orientation] == "v" && all(t -> column(t) === nothing, pl(fig).data)
		set_legend!(fig; title = "Runs \$n\$", fontsize = 9)
		@test sd(lg(fig)[:title])[:text] == mathtext("Runs \$n\$") && sd(lg(fig)[:font])[:size] == 9
		set_legend!(fig; title_side = :left)
		@test sd(lg(fig)[:title])[:side] == "left"
		set_legend!(fig; title_side = "top-center")
		@test sd(lg(fig)[:title])[:side] == "top center"
		set_legend!(fig; frame = false)
		@test lg(fig)[:bgcolor] == "rgba(0,0,0,0)" && lg(fig)[:borderwidth] == 0
		set_legend!(fig; frame = true)
		@test lg(fig)[:borderwidth] > 0
		set_legend!(fig; bgcolor = :white, bordercolor = "black", borderwidth = 2)
		@test lg(fig)[:bgcolor] == "white" && lg(fig)[:borderwidth] == 2
		# positions: a point, anchors only, an inset from the default corner
		set_legend!(fig; position = (1.02, 1.0))
		@test (lg(fig)[:x], lg(fig)[:y], corner(fig)...) == (1.02, 1.0, "left", "top")
		set_legend!(fig; position = [0.5, 0.5])
		@test corner(fig) == ("center", "middle")
		set_legend!(fig; xanchor = :right)
		@test lg(fig)[:xanchor] == "right" && lg(fig)[:x] == 0.5
		set_legend!(fig; inset = (0.1, 0.2))
		@test lg(fig)[:x] ≈ 0.9 && lg(fig)[:y] ≈ 0.8 && corner(fig) == ("right", "top")
		set_legend!(fig; position = "Upper-Left")                        # matplotlib names
		@test corner(fig) == ("left", "top")
		set_legend!(fig; position = :topleft, orientation = :horizontal)
		@test lg(fig)[:orientation] == "h"
		set_legend!(fig; showlegend = false)
		@test pl(fig).layout.fields[:showlegend] === false
		set_legend!(fig; showlegend = true)
		@test pl(fig).layout.fields[:showlegend] === true
		# a title above columns
		tc = plot_scatter(x, [x, 2x]; legend = ["a", "b"])
		set_legend!(tc; title = "Runs", ncols = 2)
		@test sd(lg(tc)[:title])[:side] == "top"
		# duplicates of the same name and style are listed once
		dd = plot_scatter(x, [x, 2x]; legend = ["same", "same"], color = ["black", "black"])
		set_legend!(dd)
		@test dd.data[1].fields[:legendgroup] == dd.data[2].fields[:legendgroup] && !shown(dd.data[2])
		nd = plot_scatter(x, [x, 2x]; legend = ["same", "same"], color = ["black", "red"])
		set_legend!(nd)
		@test shown(nd.data[2])
		kd = plot_scatter(x, [x, 2x]; legend = ["same", "same"], color = ["black", "black"])
		set_legend!(kd; dedupe = false)
		@test shown(kd.data[2])
		# merges are made again from the traces present: an entry whose listed
		# trace was deleted or renamed is listed again ...
		md = plot_scatter(x, [x, 2x, 3x]; legend = ["a", "a", "b"], color = "red")
		set_legend!(md)
		deletetraces!(md, 1)
		set_legend!(md)
		@test all(shown, md.data) && !any(t -> haskey(t.fields, :legendgroup), md.data)
		mr = plot_scatter(x, [x, 2x]; legend = ["a", "a"], color = "red")
		set_legend!(mr)
		restyle!(mr, 1; name = "renamed")
		set_legend!(mr)
		@test all(shown, mr.data) && !any(t -> haskey(t.fields, :legendgroup), mr.data)
		ms = plot_scatter(x, [x, 2x]; legend = ["a", "a"], color = "red")
		set_legend!(ms)
		restyle!(ms, 1; line_color = "blue")
		set_legend!(ms)
		@test all(shown, ms.data) && !any(t -> haskey(t.fields, :legendgroup), ms.data)
		# ... and every merge has its own group, whatever indices insertions
		# or deletions gave the traces of earlier merges
		mg = plot_scatter(x, [x, 2x, 3x, 4x]; legend = ["a", "a", "b", "b"], color = ["red", "red", "blue", "blue"])
		set_legend!(mg)
		deletetraces!(mg, 1, 2)
		plot_scatter!(mg, x, [5x, 6x]; legend = ["c", "c"], color = "green")
		set_legend!(mg)
		merged = [t.fields[:legendgroup] for t in mg.data]
		@test merged[1] == merged[2] && merged[3] == merged[4] && merged[1] != merged[3]
		@test [shown(t) for t in mg.data] == [true, false, true, false]
		settled = data_json(mg)
		set_legend!(mg)
		@test data_json(mg) == settled
		# a style sizes the legend title like the legend; a user size is kept
		f = with_style(:nature) do
			g = plot_scatter(x, [x, 2x]; legend = ["alpha", "beta"])
			set_legend!(g; title = "Mode")
			g
		end
		@test sd(sd(lg(f)[:title])[:font])[:size] == sd(lg(f)[:font])[:size]
		relayout!(f; legend_title_font_size = 11)
		set_legend!(f; title = "Mode 2")
		@test sd(sd(lg(f)[:title])[:font])[:size] == 11
	end

	@testset "set_legend!: outside positions re-anchor to the figure edges" begin
		fig = plot_scatter(x, [x, 2x]; legend = ["a", "b"], xlabel = "x", ylabel = "y")
		set_legend!(fig; position = :outside_bottom)
		d = lg(fig)
		@test d[:yref] == "container" && d[:y] == 0 && d[:yanchor] == "bottom" && d[:x] == 0.5 && d[:orientation] == "h"
		set_legend!(fig; position = :outside_left)
		d = lg(fig)
		@test d[:xref] == "container" && d[:x] == 0 && d[:xanchor] == "left" && !haskey(d, :yref)
		set_legend!(fig; position = :outside_top)
		@test lg(fig)[:y] > 1 && lg(fig)[:yanchor] == "bottom" && !haskey(lg(fig), :xref)
		set_legend!(fig; position = :outside_right)
		@test lg(fig)[:x] > 1 && lg(fig)[:xanchor] == "left" && !haskey(lg(fig), :orientation)
		set_legend!(fig; position = :outside_bottom, orientation = :v)
		@test lg(fig)[:orientation] == "v"
		# an :outside_top legend and the figure title: the title stays at the top, the margin holds both
		g = plot_scatter(x, [x, 2x]; legend = ["a", "b"])
		set_legend!(g; position = :outside_top)
		alone = margin(g, :t)
		title!(g, "Fit \$\\alpha\$")
		t = sd(pl(g).layout.fields[:title])
		@test t[:yref] == "container" && t[:y] == 1 && t[:yanchor] == "top"
		@test margin(g, :t) > alone
		relayout!(g; margin_t = 300)                                     # a larger user margin is kept
		set_legend!(g; position = :outside_top)
		@test margin(g, :t) == 300
		# a two-row horizontal math legend above the axes gets two rows of room
		xs = collect(range(0, 10; length = 100))
		w = with_style(:ieee) do
			f = plot_scatter(xs, [sin.(xs), cos.(xs), sin.(xs) .* cos.(xs), 0.3 .* xs .- 1.5];
				legend = ["\$\\sin x\$", "\$\\cos x\$", "product", "linear trend"], xlabel = "x", ylabel = "y")
			set_legend!(f; position = :outside_top)
			f
		end
		@test margin(w, :t) >= 48
		# an :outside_bottom legend rises above a caption at the bottom of the figure
		c = plot_scatter(1:5, [[1, 3, 2, 4, 3], [2, 1, 3, 2, 4]]; legend = ["alpha", "beta"], xlabel = "time t")
		annotate!(c, 0.5, 0.01, "Figure 1. A caption below the figure."; coords = :figure, showarrow = false, yanchor = "bottom")
		set_legend!(c; position = :outside_bottom)
		@test lg(c)[:yref] == "container" && lg(c)[:y] > 0.01
		# the default legend position applies to new figures
		original = get_default_legend_position()
		try
			@test set_default_legend_position!("upper left") === :topleft
			@test get_default_legend_position() === :topleft
			@test set_default_legend_position!(:left_outside) === :outside_left
			set_default_legend_position!(:outside_bottom)
			@test lg(plot_scatter(x, [x, 2x]; legend = ["a", "b"]))[:yref] == "container"
			@test throws_arg(() -> set_default_legend_position!(42), "must be a Symbol or a string")
			@test throws_arg(() -> set_default_legend_position!(:nowhere), "unknown legend position :nowhere")
			@test get_default_legend_position() === :outside_bottom
		finally
			set_default_legend_position!(original)
		end
	end

	@testset "set_legend!: columns" begin
		# column-major, as matplotlib: the first columns take one more entry
		cm = plot_scatter(x, [x .+ k for k in 1:5]; legend = ["a", "b", "c", "d", "e"])
		set_legend!(cm; ncols = 2)
		@test [column(t)[1] for t in cm.data] == [1, 1, 1, 2, 2]
		# columns that do not fit the plot area are reduced, with a warning
		long = ["Graph eigenvalue error, mesh level 1 (h)", "Doublet projector error at level 2", "Full-model envelope, three frequencies"]
		lf = plot_scatter(x, [x .+ k for k in 1:3]; legend = long)
		@test_logs (:warn, r"3 legend columns .* using 2\.") set_legend!(lf; ncols = 3)
		@test [column(t) for t in lf.data] == [[1, 2], [1, 2], [2, 2]]
		wide = plot_scatter(x, [x .+ k for k in 1:3]; legend = long)
		relayout!(wide; width = 1600)
		@test_logs set_legend!(wide; ncols = 3)
		@test column(wide.data[3]) == [3, 3]
		# a merged duplicate rejoins its listed entry without a column
		dp = plot_scatter(x, [x, 2x, 3x]; legend = ["same", "same", "other"], color = ["black", "black", "red"])
		set_legend!(dp; ncols = 2)
		@test column(dp.data[1]) == [1, 2] && column(dp.data[3]) == [2, 2] && !shown(dp.data[2])
		# pie legends list slices: never split into columns
		pp = plot_pie([3, 2, 1]; labels = ["a", "b", "c"])
		set_legend!(pp; ncols = 2)
		@test column(pp.data[1]) === nothing
		# entries added later join the last column of a cell legend; other cells keep none
		sc = subplots(1, 2; sync = false)
		plot_scatter!(sc, x, [x, 2x, 3x]; legend = ["a", "b", "c"], row = 1, col = 1)
		plot_scatter!(sc, x, x; legend = "z", row = 1, col = 2)
		set_legend!(sc; row = 1, col = 1, ncols = 2)
		@test [column(t) for t in pl(sc).data] == [[1, 2], [1, 2], [2, 2], nothing]
		plot_scatter!(sc, x, 4x; legend = "d", row = 1, col = 1)
		@test column(pl(sc).data[end]) == [2, 2]
		# a legend above its cell may use the band beside it; one inside keeps the cell width
		sh = subplots(1, 3; sync = false)
		for c in 1:3
			plot_scatter!(sh, x, [x, 2x]; legend = ["model $(c)", "data $(c)"], row = 1, col = c)
		end
		@test_logs set_legend!(sh; row = 1, col = 1, position = (1.0, 1.0), xanchor = "right", yanchor = "bottom", ncols = 2)
		@test column(pl(sh).data[2]) == [2, 2]
		sn = subplots(1, 3; sync = false)
		plot_scatter!(sn, x, [x, 2x]; legend = ["model 1", "data 1"], row = 1, col = 1)
		@test_logs (:warn, r"2 legend columns .* using 1\.") set_legend!(sn; row = 1, col = 1, position = :topleft, ncols = 2)
		# an outside legend moved above the grid sizes its columns on the plot area it gives back
		sf = subplots(1, 2; sync = false, per_subplot_legends = false)
		figsize!(sf, 7.2, 4.0; units = :in)
		for c in 1:2
			plot_scatter!(sf, [1.0, 2, 3], [1.0, 4, 9] .* c; row = 1, col = c)
		end
		for name in ["macroelement, unit square", "mixed enhanced strain, unit square", "macroelement, Cook's membrane", "mixed enhanced strain, Cook's membrane"]
			legend_entry!(sf, name; color = "red", legend_target = :figure)
		end
		set_legend!(sf; position = :outside_right, legend_target = :figure)
		PS._finalize_figure!(sf)
		@test margin(sf, :r) > 150
		@test_logs min_level = Base.CoreLogging.Warn set_legend!(sf; position = (0.5, 1.09), xanchor = "center",
			yanchor = "bottom", ncols = 2, frame = false, legend_target = :figure)
		@test sort(unique(column(t) for t in pl(sf).data if column(t) !== nothing)) == [[1, 2], [2, 2]]
		PS._finalize_figure!(sf)
		@test margin(sf, :r) < 60
	end

	@testset "set_legend!: SubplotFigure cells and the figure legend" begin
		sf = grid(2, 2; horizontal_spacing = 0.2)
		id12 = Symbol(only(t.fields[:legend] for t in pl(sf).data if t.fields[:name] == "s12"))
		@test set_legend!(sf; row = 1, col = 2, position = (1.03, 1.0)) === sf
		d = lg(sf, id12)
		@test dom(sf, :xaxis2)[2] < d[:x] && d[:xanchor] == "left" && d[:y] ≈ dom(sf, :yaxis2)[2]   # just right of its cell
		id21 = Symbol(only(t.fields[:legend] for t in pl(sf).data if t.fields[:name] == "s21"))
		set_legend!(sf; row = 2, col = 1, position = :top, ncols = 2, frame = false)
		@test lg(sf, id21)[:orientation] == "h" && lg(sf, id21)[:bgcolor] == "rgba(0,0,0,0)"
		@test column(only(t for t in pl(sf).data if t.fields[:name] == "s21")) == [1, 1]   # one entry, one column
		id11 = Symbol(only(t.fields[:legend] for t in pl(sf).data if t.fields[:name] == "s11"))
		before11 = lg(sf, id11)
		set_legend!(sf; row = 2, col = 2, position = :bottomleft, title = "cell")
		@test lg(sf, id11) == before11                                   # other cells are untouched
		id22 = Symbol(only(t.fields[:legend] for t in pl(sf).data if t.fields[:name] == "s22"))
		set_legend!(sf; row = 2, col = 2, showlegend = false)
		@test lg(sf, id22)[:visible] === false
		@test set_legend!(sf; showlegend = false) === sf
		@test pl(sf).layout.fields[:showlegend] === false
		# keywords left at their defaults keep a legend the user hid, in both modes
		set_legend!(sf; ncols = 2)
		subplot_legends!(sf; position = :bottomleft)
		set_legend!(sf; row = 1, col = 2, fontsize = 9)
		@test pl(sf).layout.fields[:showlegend] === false
		hidden_figure_legend = subplots(1, 2; sync = false, per_subplot_legends = false)
		plot_scatter!(hidden_figure_legend, x, x; legend = "a", row = 1, col = 1)
		relayout!(hidden_figure_legend; showlegend = false)
		set_legend!(hidden_figure_legend; fontsize = 10)
		set_legend!(hidden_figure_legend; position = :outside_bottom)
		@test pl(hidden_figure_legend).layout.fields[:showlegend] === false
		set_legend!(hidden_figure_legend; showlegend = true)
		@test pl(hidden_figure_legend).layout.fields[:showlegend] === true
		# an outside position merges the cell legends into one deduplicated figure legend ...
		sm = subplots(1, 3; sync = false)
		for c in 1:3
			plot_scatter!(sm, x, [x, 2x]; legend = ["model", "data"], color = ["black", "red"], row = 1, col = c)
		end
		set_legend!(sm; position = :outside_bottom, ncols = 2, frame = false)
		@test !sm.per_subplot_legends && all(t -> !haskey(t.fields, :legend), pl(sm).data)
		@test count(shown, pl(sm).data) == 2 && lg(sm)[:yref] == "container"
		@test throws_arg(() -> set_legend!(sm; row = 1, col = 1, position = :top), "per-subplot legends")
		# ... and back to cell legends undoes the merge
		set_legend!(sm; legend_target = :cell, position = :topleft)
		@test sm.per_subplot_legends && count(shown, pl(sm).data) == 6
		@test length(unique(t.fields[:legend] for t in pl(sm).data)) == 3
		# a merge made after traces were inserted before the merged ones gets
		# its own group (a click on "c" does not hide "a")
		fm = subplots(1, 2; sync = false, per_subplot_legends = false)
		plot_scatter!(fm, x, x; legend = "a", color = "red", row = 1, col = 1)
		plot_scatter!(fm, x, 2x; legend = "a", color = "red", row = 1, col = 2)
		set_legend!(fm)
		addtraces!(fm, 1, PB.scatter(x = x, y = 3x, name = "c", line_color = "green"),
			PB.scatter(x = x, y = 4x, name = "c", line_color = "green"); row = 1, col = 1)
		set_legend!(fm)
		fg = [t.fields[:legendgroup] for t in pl(fm).data]
		@test fg[1] == fg[2] && fg[3] == fg[4] && fg[1] != fg[3] && count(shown, pl(fm).data) == 2
		# a merged entry the user hid stays hidden: the merge, set aside with
		# the others, listed it again
		for fig in (plot_scatter(x, [x, 2x]; legend = ["a", "a"], color = "red"),
				(s = subplots(1, 2; sync = false, per_subplot_legends = false);
				plot_scatter!(s, x, x; legend = "a", color = "red", row = 1, col = 1);
				plot_scatter!(s, x, 2x; legend = "a", color = "red", row = 1, col = 2); s))
			set_legend!(fig)
			@test [shown(t) for t in pl(fig).data] == [true, false]
			restyle!(fig, 1; showlegend = false)
			set_legend!(fig; position = :bottomright)
			@test !any(shown, pl(fig).data)
			settled = data_json(fig)
			set_legend!(fig)
			@test data_json(fig) == settled
			# shown again, it is merged again
			restyle!(fig, 1; showlegend = true)
			set_legend!(fig)
			@test count(shown, pl(fig).data) == 1
		end
		# a merge of three whose listed trace is deleted lists the next one at
		# once, and is made again by the next set_legend!
		m3 = plot_scatter(x, [x, 2x, 3x]; legend = ["a", "a", "a"], color = "red")
		set_legend!(m3)
		deletetraces!(m3, 1)
		@test [shown(t) for t in m3.data] == [true, false]
		set_legend!(m3)
		@test [shown(t) for t in m3.data] == [true, false]
		# hidden by the user, it stays hidden when another of its traces goes
		h3 = plot_scatter(x, [x, 2x, 3x]; legend = ["a", "a", "a"], color = "red")
		set_legend!(h3)
		restyle!(h3, 1; showlegend = false)
		deletetraces!(h3, 3)
		set_legend!(h3; position = :topleft)
		@test !any(shown, h3.data)
		# in a legend of two columns: hidden by the user, it stays hidden; its
		# column entry renamed, its other trace is listed again; back in one
		# column, the entry rejoins its merge (a click toggles both)
		cols() = (f = plot_scatter(x, [x, 2x, 4x]; legend = ["a", "a", "b"], color = ["black", "black", "red"]);
			set_legend!(f; ncols = 2); f)
		c1 = cols()
		@test [shown(t) for t in c1.data] == [true, false, true]
		restyle!(c1, 1; showlegend = false)
		set_legend!(c1; ncols = 2)
		@test [shown(t) for t in c1.data] == [false, false, true]
		c2 = cols()
		restyle!(c2, 1; name = "renamed")
		set_legend!(c2; ncols = 2)
		@test [shown(t) for t in c2.data] == [true, true, true]
		c3 = cols()
		set_legend!(c3; ncols = 1)
		@test c3.data[1].fields[:legendgroup] == c3.data[2].fields[:legendgroup] && [shown(t) for t in c3.data] == [true, false, true]
		# its listed column entry deleted, the merge's next trace is listed at
		# once, also when it was the legend's only entry (it was then taken
		# for an entry the user hid, and never listed again)
		for names in (["a", "a", "a", "b"], ["a", "a", "a"])
			c4 = plot_scatter(x, [k .* x for k in eachindex(names)]; legend = names,
				color = [n == "a" ? "black" : "red" for n in names])
			set_legend!(c4; ncols = 2)
			deletetraces!(c4, 1)
			@test count(t -> shown(t) && t.fields[:name] == "a", c4.data) == 1
			set_legend!(c4; ncols = 2)
			@test count(t -> shown(t) && t.fields[:name] == "a", c4.data) == 1
			# the trace listed instead is the merge's column entry: hidden by
			# the user, it stays hidden (it was made again)
			c5 = plot_scatter(x, [k .* x for k in eachindex(names)]; legend = names,
				color = [n == "a" ? "black" : "red" for n in names])
			set_legend!(c5; ncols = 2)
			deletetraces!(c5, 1)
			restyle!(c5, findfirst(t -> shown(t) && t.fields[:name] == "a", c5.data); showlegend = false)
			set_legend!(c5; ncols = 2)
			@test !any(t -> shown(t) && t.fields[:name] == "a", c5.data)
		end
		# identical entries of 3-D cells merge too
		zs = [exp(-(a^2 + b^2)) for a in -1:0.5:1, b in -1:0.5:1]
		s3 = subplots(1, 3; sync = false, specs = fill(Spec(kind = "scene"), 1, 3))
		for c in 1:3
			plot_surface!(s3, -1:0.5:1, -1:0.5:1, c .* zs; row = 1, col = c)
			plot_scatter3d!(s3, [0, 3], [0, 0], [0, 0]; color = "red", linewidth = 8, legend = "+x", row = 1, col = c)
		end
		lines() = [t for t in pl(s3).data if t.fields[:type] == "scatter3d"]
		@test [t.fields[:legend] for t in lines()] == ["legend", "legend2", "legend3"]
		set_legend!(s3; position = :outside_right)
		@test count(shown, lines()) == 1 && !haskey(pl(s3).layout.fields, :legend2)
		# subplot_legends! takes set_legend!'s keywords; 1.x names are deprecated aliases
		sl = grid(1, 2)
		@test subplot_legends!(sl; position = :bottomleft, inset = (0.05, 0.05), bgcolor = "white", title = "cell", title_side = :top_left) === sl
		@test lg(sl)[:bgcolor] == "white" && lg(sl, :legend2)[:bgcolor] == "white" && corner(sl) == ("left", "bottom")
		@test sd(lg(sl, :legend2)[:title])[:side] == "top left"
		subplot_legends!(sl; legend_bgcolor = "black")
		@test lg(sl)[:bgcolor] == "black"
		@test throws_arg(() -> subplot_legends!(sl; bgcolor = "red", legend_bgcolor = "blue"), "deprecated alias")
		p2 = deepcopy(pl(sl))
		@test subplot_legends!(p2; position = :topleft, showlegend = false) === p2
		@test p2.layout.fields[:showlegend] === false
		empty_cell = subplots(1, 2; sync = false)
		plot_scatter!(empty_cell, x, x; legend = "a", row = 1, col = 1)
		@test throws_arg(() -> set_legend!(empty_cell; row = 1, col = 2, position = :top), "no legend entries yet")
	end

	@testset "legend membership and boxes" begin
		# unnamed traces get no legend entry; raw traces keep theirs
		fig = plot_scatter(x, [x, 2x])
		@test !any(shown, fig.data)
		named_fig = plot_scatter(x, [x, 2x]; legend = ["a", ""])
		@test shown(named_fig.data[1]) && !shown(named_fig.data[2])
		plot_scatter!(named_fig, x, 3x)
		@test !shown(named_fig.data[end])
		@test !any(shown, plot_bar([[1.0, 2.0], [2.0, 1.0]]).data)
		@test !any(t -> PS._trace_will_showlegend(t), plot_stem([3.0, 1.0, 2.0]).data)
		raw = PB.Plot([PB.scatter(x = x, y = x, name = "a"), PB.scatter(x = x, y = x, name = " "),
			PB.scatter(x = x, y = x, name = "", showlegend = true), PB.pie(values = [1, 2], name = "")])
		set_legend!(raw)
		@test raw.data[2].fields[:showlegend] === false && raw.data[3].fields[:showlegend] === true
		@test !haskey(raw.data[4].fields, :showlegend)
		# secondary-y, later and added traces use their cell's legend
		sf = subplots(1, 2; sync = false, specs = [Spec() Spec(secondary_y = true)])
		plot_scatter!(sf, x, x; legend = "left", row = 1, col = 1)
		plot_scatter!(sf, x, x; legend = "right-sec", row = 1, col = 2, secondary_y = true)
		plot_scatter!(sf, x, 2x; legend = "right", row = 1, col = 2)
		add_trace!(sf, PB.scatter(x = x, y = 4x, name = "added"); row = 1, col = 2)
		ids = Dict(t.fields[:name] => t.fields[:legend] for t in pl(sf).data)
		@test ids["right-sec"] == ids["right"] == ids["added"] != ids["left"]
		@test lg(sf, Symbol(ids["right"]))[:x] > 0.5
		# a figure-mode canvas switched to cell legends routes later traces
		sg = subplots(1, 2; sync = false, per_subplot_legends = false)
		plot_scatter!(sg, x, x; legend = "a", row = 1, col = 1)
		plot_scatter!(sg, x, 2x; legend = "b", row = 1, col = 2)
		subplot_legends!(sg)
		plot_scatter!(sg, x, 3x; legend = "late", row = 1, col = 2)
		ids = Dict(t.fields[:name] => t.fields[:legend] for t in pl(sg).data)
		@test sg.per_subplot_legends && ids["late"] == ids["b"] != ids["a"]
		# an inset's traces join the host cell legend
		xs = collect(range(0, 2pi; length = 60))
		si = subplots(1, 2; sync = false)
		plot_scatter!(si, xs, sin.(xs); legend = "host", row = 1, col = 1)
		plot_scatter!(si, xs, cos.(xs); legend = "right cell", row = 1, col = 2)
		k = inset!(si, (0.55, 0.55, 0.4, 0.4); row = 1, col = 1)
		plot_scatter!(si, xs, xs .^ 2; inset = k, legend = "zoom")
		@test [t.fields[:legend] for t in pl(si).data] == ["legend", "legend2", "legend"]
		# relayout! customisations survive later appends
		sr = grid(1, 2)
		relayout!(sr.fig; legend = attr(bgcolor = "red", x = 0.1, xanchor = "left"), legend2 = attr(bordercolor = "blue", y = 0.5))
		plot_scatter!(sr, x, 3x; legend = "c", row = 1, col = 2)
		@test lg(sr)[:bgcolor] == "red" && lg(sr)[:x] == 0.1 && lg(sr, :legend2)[:bordercolor] == "blue" && lg(sr, :legend2)[:y] == 0.5
		# a figure-mode legend uses the settings given to subplots
		sm = subplots(1, 2; sync = false, per_subplot_legends = false, legend_position = :outside_left, legend_bgcolor = "rgb(255,0,0)")
		plot_scatter!(sm, x, x; legend = "only", row = 1, col = 1)
		set_legend!(sm)
		@test lg(sm)[:xref] == "container" && lg(sm)[:bgcolor] == "#FF0000" && pl(sm).layout.fields[:showlegend] === true
		# legend boxes follow a dark template (the default one or the figure's own)
		dark = PS._template_legend_colors(PB.templates[:plotly_dark])
		original = get_default_template()
		try
			set_default_template!(:plotly_dark)
			@test lg(plot_scatter(x, [x, 2x]; legend = ["a", "b"]))[:bgcolor] == dark.bgcolor
		finally
			set_default_template!(original)
		end
		f = plot_scatter(x, [x, 2x]; legend = ["a", "b"])
		@test lg(f)[:bgcolor] != dark.bgcolor
		relayout!(f; template = PB.templates[:plotly_dark])
		set_legend!(f; frame = true)
		@test lg(f)[:bgcolor] == dark.bgcolor
	end

	@testset "legend estimates follow plotly.js" begin
		# plotly.js 2.35.2 (legend/draw.js computeLegendDimensions) keeps
		# `tracegroupgap` (10 px) between the groups of a vertical legend whose
		# order is "grouped" - its default once a trace has a legendgroup, as
		# the stems of plot_stem do.
		f = plot_stem(1:5, [collect(1.0:5), collect(2.0:6), collect(3.0:7)]; legend = ["a", "b", "c"])
		set_legend!(f; position = :outside_right)
		grouped = PS._legend_box_height(pl(f), "legend")
		relayout!(f; legend_traceorder = "normal")
		@test grouped - PS._legend_box_height(pl(f), "legend") == 2 * 10
		relayout!(f; legend_traceorder = "grouped", legend_tracegroupgap = 4)
		@test grouped - PS._legend_box_height(pl(f), "legend") == 2 * (10 - 4)
		# entries without a group form one group: no gap
		g = plot_scatter(x, [x, 2x, 3x]; legend = ["a", "b", "c"])
		ungrouped = PS._legend_box_height(pl(g), "legend")
		relayout!(g; legend_traceorder = "grouped")
		@test PS._legend_box_height(pl(g), "legend") == ungrouped
		# A title without a size of its own is drawn at Math.round(1.2 x) the
		# entries' size (Lib.bigFont, a half rounds up): 8.75 px entries, 11 px.
		fig = plot_scatter(1:3, [[1, 2, 3], [3, 2, 1]]; legend = ["a", "b"])
		set_legend!(fig; fontsize = 8.75, title = "T")
		@test PS._legend_title_size(pl(fig), lg(fig)) == 11
		# A title left of column entries takes its drawn width (at the title
		# size, in the legend's family) from the room the columns may use.
		fig = plot_scatter(1:3, [[1, 2, 3], [2, 3, 4], [3, 4, 5], [4, 5, 6]]; legend = ["alpha", "beta", "gamma", "delta"])
		set_legend!(fig; position = :topright, title = "Simulation method", title_side = :left)
		p, box = pl(fig), lg(fig)
		widths = PS._legend_entry_widths(p, box, PS._legend_entry_indices(p, "legend"))
		body = PS._legend_columns_width(widths, PS._legend_column_assignment(4, 4, 'c'), 0.0, 0.0)
		title = PS._text_extent("Simulation method", PS._legend_title_size(p, box);
			family = PS._legend_entry_font_family(p, box))[1] + 2 * PS._LEGEND_ITEM_GAP
		area = body + title - 5
		used = @test_logs (:warn, r"legend columns") PS._legend_apply_columns!(p, "legend", 4; area = area, who = "probe")
		@test used < 4 && PS._legend_box_size(p, "legend")[1] <= area
	end

	@testset "set_fonts!: the family reaches the text estimates" begin
		# The estimates measure in the family of the figure's style; set_fonts!
		# recorded the sizes it set there but not the family, so a long x title
		# under :publication was measured in Times after a switch to Courier New,
		# left unbroken and drawn past both page edges.
		long = "temperature of the sample measured at the probe position near the inlet of the channel (K)"
		xtitle(f) = PS._fin_title_text(pl(f).layout.fields[:xaxis])
		f = with_style(() -> plot_scatter(1:10, sin.(1:10); xlabel = long), :publication)
		@test !occursin("<br>", xtitle(f))
		set_fonts!(f; family = "Courier New")
		@test PS._figure_recorded_style(pl(f)).font_family == "Courier New"
		@test PS._with_figure_style(PS._text_scope_family, pl(f)) == "Courier New"
		@test occursin("<br>", xtitle(f))
		# a family without a table is estimated with the widest measured faces
		set_fonts!(f; family = "Fira Mono")
		@test PS._with_figure_style(() -> [m.name for m in PS._text_family_candidates(PS._text_scope_family())], pl(f)) ==
			[PS._TEXT_FAMILY_DEFAULT.name]
		# a call without a family keeps it; the sizes are recorded as before
		set_fonts!(f; size = 9)
		@test PS._figure_recorded_style(pl(f)).font_family == "Fira Mono" &&
			PS._figure_recorded_style(pl(f)).fontsize == 9
	end

	@testset "default legend placement avoids the data" begin
		# a rising curve leaves the top left free, a falling one the top right
		sf = subplots(1, 2; sync = false)
		plot_scatter!(sf, 1:10, (1:10) .^ 2; row = 1, col = 1, legend = "rising", mode = "lines+markers")
		plot_scatter!(sf, 1:10, 10 .- (1:10); row = 1, col = 2, legend = "falling", mode = "lines+markers")
		@test corner(sf, :legend) == ("left", "top") && corner(sf, :legend2) == ("right", "top")
		# an automatic legend follows its cell's data; a position the user chose stays
		sg = subplots(1, 2; sync = false)
		plot_scatter!(sg, 1:10, 10 .- (1:10); row = 1, col = 1, legend = "falling")
		plot_scatter!(sg, 1:10, 1:10; row = 1, col = 1, legend = "rising")
		@test corner(sg) != ("right", "top")
		set_legend!(sg; row = 1, col = 1, position = :topright)
		plot_scatter!(sg, 1:10, (1:10) .^ 0.5; row = 1, col = 1, legend = "root")
		@test corner(sg) == ("right", "top")
		# the first named trace of a cell is placed by the rule; a box placed while empty stays
		su = subplots(1, 2; sync = false)
		plot_scatter!(su, 1:10, 1:10; row = 1, col = 1)
		plot_scatter!(su, 1:10, 1:10; row = 1, col = 1, legend = "rising")
		@test corner(su) == ("left", "top")
		sv = subplots(1, 2; sync = false)
		plot_scatter!(sv, 1:10, 1:10; row = 1, col = 1)
		set_legend!(sv; row = 1, col = 1, position = :bottomright)
		plot_scatter!(sv, 1:10, 1:10; row = 1, col = 1, legend = "rising")
		@test corner(sv) == ("right", "bottom")
		# a rule-placed legend follows a range change
		sx = subplots(1, 2; sync = false, width = 700, height = 300)
		r = collect(range(0.0, 0.2; length = 21))
		for c in (0.07, 0.10, 0.17)
			plot_scatter!(sx, r, clamp.(1 .- (r .- c) ./ 0.03, 0, 1); row = 1, col = 1, legend = "n$c")
		end
		plot_scatter!(sx, [0.0, 1.0], [0.0, 1.0]; row = 1, col = 2, legend = "other")
		@test corner(sx) != ("right", "top")
		xrange!(sx, (0, 0.6); row = 1, col = 1)                        # the right of the cell is now free
		@test lg(sx)[:xanchor] == "right"
		# filled areas, bars, boxes, violins, dates, categories, shapes and reference lines count
		days = collect(Dates.Date(2024, 1, 1):Dates.Day(1):Dates.Date(2024, 6, 30))
		covered = [
			plot_band(1:3, 0, [1, 2, 3]; legend = "b"),
			plot_bar(["Si", "Ge", "GaAs", "InP"], [[3.1, 4.0, 2.2, 5.1], [2.5, 3.6, 3.1, 4.4]]; legend = ["300 K", "77 K"]),
			plot_bar(["A", "B", "C", "D"], [[1.0, 2.0, 3.0, 4.0], [1.0, 1.0, 1.0, 1.0]]; legend = ["base", "extra"], barmode = "stack"),
			plot_box([[-2.0, 0.0, 0.5, 2.5], [-1.0, 1.0, 1.5, 3.5], [0.5, 2.5, 3.5, 5.5]]; legend = ["a", "b", "c"]),
			plot_violin([[-3.0, -1.0, 0.0, 1.0, 3.3], [0.0, 0.5, 1.0, 1.5, 2.0], [-5.0, -1.0, 1.0, 2.5, 6.3]]; legend = ["a", "b", "c"], points = false),
			plot_scatter(days, collect(range(0, 18; length = length(days))); legend = "station A"),
			plot_scatter(["control", "dose 1", "dose 2", "dose 3"], [1.0, 1.6, 2.3, 3.0]; mode = "markers", legend = "wild type"),
		]
		for f in covered
			@test corner(f) != ("right", "top") || lg(f)[:x] > 1
		end
		# (a shape is read when the legend is next placed: at the next append)
		xs = collect(range(0, 1; length = 20))
		low = plot_scatter(xs, 0.2 .* xs; legend = "low", yrange = [0, 1])
		@test corner(low) == ("right", "top")
		ellipse!(low, 0.85, 0.85, 0.12, 0.12)
		plot_scatter!(low, xs, 0.1 .* xs; legend = "lower")
		@test corner(low) != ("right", "top")
		t = collect(0.0:1:200)
		ref = plot_scatter(t, -10 .+ 2 .* sin.(t ./ 15); legend = "signal", yrange = (-14, 2))
		@test corner(ref) == ("right", "top")
		vline!(ref, 185; dash = "dot", legend = "event")
		@test corner(ref) != ("right", "top")
		# an explicit range on a date axis is the window scored, as a numeric
		# one is: a curve that rises, then stays at its top, leaves only the
		# bottom of its second half free
		year = collect(Dates.Date(2020, 1, 1):Dates.Day(1):Dates.Date(2020, 12, 31))
		plateau = min.(1.0, range(0.0, 2.0; length = length(year)))
		@test corner(plot_scatter(collect(1.0:366.0), plateau; legend = "plateau", xrange = (183, 366))) == ("left", "bottom")
		for half in ((Dates.Date(2020, 7, 1), Dates.Date(2020, 12, 31)), (Dates.DateTime(2020, 7, 1), Dates.DateTime(2020, 12, 31)),
				("2020-07-01", "2020-12-31"), (Dates.Date(2020, 7, 1), nothing))
			@test corner(plot_scatter(year, plateau; legend = "plateau", xrange = half)) == ("left", "bottom")
			cell = subplots(1, 1; sync = false)
			plot_scatter!(cell, year, plateau; legend = "plateau", xrange = half)
			@test corner(cell) == ("left", "bottom")
		end
		partial = plot_scatter(year, plateau; legend = "plateau")
		relayout!(partial; xaxis_range = ["2020-07-01", nothing], xaxis_autorange = "max")
		@test PS._scat_best_legend_position(pl(partial)) === :bottomleft
		# numeric strings are placed as the numbers plotly.js draws
		years = ["2019", "2020", "2021", "2022", "2023"]
		stacks = [[12.0, 15, 18, 22, 25], [5.0, 6, 8, 9, 12]]
		a = plot_bar(years, stacks; barmode = "stack", legend = ["solar", "wind"])
		b = plot_bar(parse.(Int, years), stacks; barmode = "stack", legend = ["solar", "wind"])
		@test (lg(a)[:x], lg(a)[:y], corner(a)...) == (lg(b)[:x], lg(b)[:y], corner(b)...) && lg(a)[:xanchor] != "right"
		# traces plotly.js bins keep the default corner
		@test corner(plot_histogram(randn(200); legend = "samples")) == ("right", "top")
		# the rule is off while the default position is not :topright
		original = get_default_legend_position()
		try
			set_default_legend_position!(:topleft)
			so = subplots(1, 1; sync = false)
			plot_scatter!(so, 1:10, 10 .- (1:10); row = 1, col = 1, legend = "falling")
			@test corner(so) == ("left", "top")
		finally
			set_default_legend_position!(original)
		end
	end

	@testset "a legend with no free place goes outside the data" begin
		xs = collect(range(0, 1; length = 40))
		function full_figure(; kwargs...)
			fig = plot_scatter(xs, [k .+ 0 .* xs for k in 0:0.25:1]; legend = ["a", "b", "c", "d", "e"], kwargs...)
			for k in 1:4
				plot_scatter!(fig, fill(k / 5, 40), xs; mode = "lines", legend = "v$k")
			end
			return fig
		end
		f = full_figure()
		@test lg(f)[:x] > 1 && lg(f)[:xanchor] == "left"                 # beside the axes
		PS._finalize_figure!(f)
		@test margin(f, :r) > 50                                         # with its room reserved
		@test lg(full_figure(width = 300, height = 250))[:yref] == "container"   # below at a column width
		g = full_figure()
		set_legend!(g; position = :topright)
		plot_scatter!(g, xs, xs .^ 2; legend = "g")
		@test lg(g)[:x] < 1 && corner(g) == ("right", "top")
		# quiver glyphs fill the field
		gr = range(-2, 2; length = 9)
		X = [a for a in gr, b in gr]; Y = [b for a in gr, b in gr]
		@test lg(plot_quiver(X, Y, -Y, X; sizeref = 1.0, legend = "F", colorby = :magnitude, style = :triangle))[:x] > 1
		# a legend wider than the plot area the axis labels leave goes outside
		# (a journal style's margins are a few px: the y tick labels and a long,
		# wrapped y title take a third of an :aps figure)
		xs1 = collect(range(0.0, 1000.0; length = 30))
		names3 = ["a 1", "a long legend entry name for a series 2", "\$\\alpha = 0.5\$ 3"]
		aps(ylabel, names) = with_style(:aps) do
			plot_scatter([xs1 for _ in names], [100.0 .* (xs1 .^ k .+ 1) for k in 1:length(names)];
				xlabel = "x", ylabel = ylabel, title = "Title", legend = names)
		end
		wide = aps("normalised transmitted power through the device (a.u.)", names3)
		w, h = PS._scat_legend_plot_px(pl(wide))
		@test PS._legend_box_size(pl(wide), "legend")[1] > w && w < 200
		@test lg(wide)[:yref] == "container" && lg(wide)[:yanchor] == "bottom"
		PS._finalize_figure!(wide)
		W, H = PS._fin_layout_size(pl(wide).layout)
		m = sd(PS._finalize_export_copy(pl(wide), (width = W, height = H)).layout.fields[:margin])
		@test m[:r] < 20 && W - m[:l] - m[:r] > 100                      # no room beside the axes is taken
		# a legend the plot area holds stays inside it
		@test 0 <= lg(aps("power (a.u.)", ["a", "b", "c"]))[:x] <= 1
		# a very long name: below the axes while its entry fits, else inside; a plot area is kept
		p = plot_scatter([1.0, 2, 3], [1.0, 4, 9]; legend = repeat("abcdefghij", 10))
		@test lg(p)[:yref] == "container" && lg(p)[:y] == 0
		q = plot_scatter([1.0, 2, 3], [1.0, 4, 9]; legend = repeat("abcdefghij", 100))
		@test 0 <= lg(q)[:x] <= 1 && 0 <= lg(q)[:y] <= 1
		for fig in (p, q)
			m = sd(PS._finalize_export_copy(pl(fig), (width = 700, height = 500)).layout.fields[:margin])
			@test 700 - m[:l] - m[:r] >= 300 && 500 - m[:t] - m[:b] >= 150
		end
		# a covered cell: below its cell; another cell keeps a free corner
		gx, gy = repeat(xs, 40), repeat(xs, inner = 40)
		sf = subplots(1, 2; sync = false)
		for name in ("a", "b")
			plot_scatter!(sf, gx, gy; mode = "markers", legend = name, row = 1, col = 1)
		end
		plot_scatter!(sf, xs, xs; row = 1, col = 2, legend = "free")
		PS._finalize_figure!(sf)
		@test lg(sf)[:yanchor] == "top" && lg(sf)[:y] < dom(sf, :yaxis)[1]
		@test lg(sf, :legend2)[:y] > 0.5
		# twin-y cells of an :ieee grid: below each cell, as a column under its own plot area
		tt = collect(0:0.1:10)
		st = with_style(:ieee) do
			st = subplots(1, 2; sync = false, specs = fill(Spec(secondary_y = true), 1, 2))
			for c in 1:2
				plot_scatter!(st, tt, sin.(c .* tt); row = 1, col = c, legend = "voltage")
				plot_scatter!(st, tt, 1000 .* cos.(tt); row = 1, col = c, secondary_y = true, legend = "current")
			end
			st
		end
		for (id, xa) in ((:legend, :xaxis), (:legend2, :xaxis2))
			d = lg(st, id)
			@test d[:yanchor] == "top" && d[:y] < 0.5 && dom(st, xa)[1] < d[:x] < dom(st, xa)[2] && get(d, :orientation, "v") == "v"
		end
		# the default figure legend of a grid goes right of the cells, below them at a journal size
		function covered_grid()
			g = subplots(1, 2; sync = false, per_subplot_legends = false)
			plot_scatter!(g, [0.0, 1, 2, 3], [0.0, 0.5, 1.0, 0.2]; row = 1, col = 1, legend = "left data")
			plot_scatter!(g, xs, xs; row = 1, col = 2, legend = "right diagonal")
			g
		end
		@test lg(covered_grid())[:x] > 1
		@test lg(with_style(covered_grid, :ieee))[:yref] == "container"
		sk = subplots(1, 2; sync = false, per_subplot_legends = false)
		plot_scatter!(sk, [0.0, 1], [0.0, 1]; row = 1, col = 2, legend = "a")
		set_legend!(sk; position = :topright)
		@test lg(sk)[:x] < 1
		# polar: a free corner when there is one, else beside the disk
		th = collect(range(0, 2pi; length = 361))
		polar() = plot_scatterpolar([th, th], [1 .+ cos.(th), 0.5 .+ 0.5 .* abs.(sin.(2 .* th))]; thetaunit = "radians", legend = ["cardioid", "rose"])
		@test corner(polar()) == ("right", "top") && lg(polar())[:x] < 1
		@test lg(with_style(polar, :ieee))[:x] > 1
		sp = subplots(1, 1; sync = false, specs = fill(Spec(kind = "polar"), 1, 1))
		relayout!(sp, width = 500, height = 500)
		plot_scatterpolar!(sp, [50, 60, 70], [1, 1, 1]; row = 1, col = 1, legend = "measured pattern (dB)", mode = "markers")
		@test corner(sp) == ("center", "bottom")                         # the rim's top right is covered
	end

	@testset "room for decorations between and above cells" begin
		xs = collect(range(0, 1; length = 20))
		# a y title between two cells moves the right cell; a user domain is kept
		sf = subplots(1, 2; sync = false)
		plot_scatter!(sf, xs, xs; row = 1, col = 1)
		plot_scatter!(sf, xs, 1000 .* xs; row = 1, col = 2)
		start = dom(sf, :xaxis2)[1]
		ylabel!(sf, "y title"; row = 1, col = 2)
		@test dom(sf, :xaxis2)[1] > start
		relayout!(sf; xaxis2_domain = [0.8, 1.0])
		PS._finalize_figure!(sf)
		@test dom(sf, :xaxis2) == [0.8, 1.0]
		# a cell legend above the axes pushes the panel title up, and entries added later push further
		sl = subplots(1, 2; sync = false)
		plot_scatter!(sl, x, x; legend = "a", row = 1, col = 1)
		plot_scatter!(sl, x, [x, 2x]; legend = ["model", "measured"], row = 1, col = 2)
		title!(sl, "(b) Ellipse"; row = 1, col = 2, align = :left)
		y0 = ann(sl, "plotlysupply:title:1:2")[:y]
		set_legend!(sl; row = 1, col = 2, position = (0.5, 1.0), yanchor = "bottom", orientation = :h)
		y1 = ann(sl, "plotlysupply:title:1:2")[:y]
		@test y1 > y0 && y1 > lg(sl, :legend2)[:y]
		plot_scatter!(sl, x, 3x; legend = "a much longer third entry name", row = 1, col = 2)
		@test ann(sl, "plotlysupply:title:1:2")[:y] >= y1
		title!(sl, "(b) Ellipse"; row = 1, col = 2, align = :left, offset = (0, 80))   # a user offset is kept
		@test ann(sl, "plotlysupply:title:1:2")[:yshift] >= 80
		# a top x axis added after a panel title lifts the title
		ss = subplots(1, 2; sync = false)
		plot_scatter!(ss, x, x; row = 1, col = 1)
		title!(ss, "(a) top axis"; row = 1, col = 1, align = :left)
		before = ann(ss, "plotlysupply:title:1:1")[:y]
		secondary_xaxis!(ss, v -> 2v, v -> v / 2; title = "frequency (Hz)", row = 1, col = 1)
		@test ann(ss, "plotlysupply:title:1:1")[:y] > before
		# an :outside_top figure legend goes above the panel titles, under the figure title
		sg = subplots(1, 2; sync = false, per_subplot_legends = false)
		for c in 1:2
			plot_scatter!(sg, x, x .* c; legend = "run $(c)", row = 1, col = c)
		end
		set_legend!(sg; position = :outside_top)
		title!(sg, "(a) structured meshes"; row = 1, col = 1)
		@test lg(sg)[:y] > ann(sg, "plotlysupply:title:1:1")[:y]
		title!(sg, "Convergence")
		t = sd(pl(sg).layout.fields[:title])
		@test t[:yref] == "container" && t[:y] == 1
		tight_layout!(sg)
		@test lg(sg)[:y] > ann(sg, "plotlysupply:title:1:1")[:y]
		set_legend!(sg; position = (0.2, 1.1))                          # a legend the user placed is not moved
		@test lg(sg)[:y] == 1.1
		# a single figure: an outside panel label goes above an :outside_top legend
		f = plot_scatter(x, [x, 2x]; legend = ["model", "data"])
		set_legend!(f; position = :outside_top)
		panel_labels!(f)
		@test ann(f, "plotlysupply:panel_label:1:1")[:y] > lg(f)[:y]
	end

	@testset "annotate! at an axes edge clears the frame and its inward ticks" begin
		shift(f) = (a = last(annotations(f)); (get(a, :xshift, 0.0), get(a, :yshift, 0.0)))
		note!(f, ax, ay; kw...) = annotate!(f, ax, ay, "note"; coords = :axes, showarrow = false, kw...)
		ieee = with_style(() -> plot_scatter([0.0, 1.0], [0.0, 1.0]), :ieee)
		len = Float64(_lookup(ieee.layout, :yaxis, :ticklen))
		note!(ieee, 1, 0.5; anchor = :right)
		@test shift(ieee)[1] < -len && shift(ieee)[2] == 0
		note!(ieee, 0, 0; anchor = :bottomleft)
		@test shift(ieee)[1] > len && shift(ieee)[2] > len
		# no pad: anchored away from the edge, an explicit offset, data coordinates
		note!(ieee, 1, 0.5; anchor = :left)
		@test shift(ieee) == (0.0, 0.0)
		note!(ieee, 1, 0.5; anchor = :right, offset = (0, 0))
		@test shift(ieee) == (0.0, 0.0)
		annotate!(ieee, 1.0, 0.5, "data"; showarrow = false, anchor = :right)
		@test shift(ieee) == (0.0, 0.0)
		plain = plot_scatter([0.0, 1.0], [0.0, 1.0])                     # outside ticks: only the frame
		note!(plain, 1, 0.5; anchor = :right)
		@test -len < shift(plain)[1] < 0
	end

	@testset "SyncPlot: text and legend verbs update the model and the window" begin
		for (call, check) in (
				(sp -> title!(sp, "Synced"; align = :right), sp -> sd(sp.plot.layout.fields[:title])[:text] == "Synced"),
				(sp -> panel_labels!(sp), sp -> ann(sp, "plotlysupply:panel_label:1:1")[:text] == "(a)"),
				(sp -> legend_entry!(sp, "proxy"; color = "green"), sp -> sp.plot.data[end].fields[:name] == "proxy"),
				(sp -> set_legend!(sp; position = :outside_bottom, ncols = 2), sp -> lg(sp)[:yref] == "container"))
			sp, scripts = fake_syncplot(plot_scatter(x, [x, 2x]; legend = ["s", "s2"]))
			call(sp)
			@test check(sp) && !isempty(scripts)
		end
	end

	@testset "errors: ArgumentError before any change" begin
		fig = plot_scatter(x, [x, 2x]; legend = ["a", "b"], title = "keep")
		sf = grid(1, 2)
		for (target, call, needle) in (
				(fig, () -> title!(fig, "t"; align = :middle), "title!: `align`"),
				(fig, () -> title!(fig, "t"; offset = (3, 0)), "centred figure title"),
				(fig, () -> title!(fig, "t"; offset = (0, 11)), "above the top edge"),
				(fig, () -> title!(fig, "t"; offset = (0, Inf)), "title!: `offset[2]`"),
				(fig, () -> title!(fig, "t"; fontsize = -1), "title!: `fontsize`"),
				(fig, () -> title!(fig, "t"; row = 1, col = 1), "title!"),
				(fig, () -> title!(fig, "\$x"), "title!: invalid label"),
				(sf, () -> title!(sf, "t"; row = 1), "`row` and `col`"),
				(sf, () -> title!(sf, "t"; row = 3, col = 1), "row"),
				(sf, () -> panel_labels!(sf; format = "x"), "`format` must contain"),
				(sf, () -> panel_labels!(sf; position = :middle), "`position` must be one of"),
				(sf, () -> panel_labels!(sf; labels = :greek), "`labels` must be"),
				(sf, () -> panel_labels!(sf; labels = ["a"]), "1 label(s) for 2 panel(s)"),
				(sf, () -> panel_labels!(sf; cells = [(1, 1), (1, 1)]), "lists a cell twice"),
				(sf, () -> panel_labels!(sf; row = 1, col = 1), "panel_labels!: "),
				(sf, () -> legend_entry!(sf, "x"; row = 3, col = 1), "row"),
				(fig, () -> set_legend!(fig; ncols = 2, entrywidth = 50), "either `ncols`"),
				(fig, () -> set_legend!(fig; ncols = 1.5), "whole number"),
				(fig, () -> set_legend!(fig; orientation = :diagonal), "`orientation`"),
				(fig, () -> set_legend!(fig; itemwidth = 10), "at least 30"),
				(fig, () -> set_legend!(fig; yanchor = "left"), "`yanchor`"),
				(fig, () -> set_legend!(fig; frame = false, bgcolor = "red"), "frame=false"),
				(fig, () -> set_legend!(fig; position = [1, 2, 3]), "`position`"),
				(fig, () -> set_legend!(fig; inset = (-0.1, 0)), "`inset[1]`"),
				(fig, () -> set_legend!(fig; borderwidth = -1), "`borderwidth`"),
				(fig, () -> set_legend!(fig; title_side = :bottom), "`title_side` must be one of"),
				(fig, () -> set_legend!(fig; title = "\$x"), "set_legend!: invalid label"),
				(fig, () -> set_legend!(fig; row = 1, col = 1), "omit them"),
				(fig, () -> set_legend!(fig; position = :sideways, ncols = 2), "set_legend!: unknown legend position :sideways"),
				(sf, () -> set_legend!(sf; row = 1, col = 1, legend_target = :figure), "drop `row`/`col`"),
				(sf, () -> set_legend!(sf; row = 1, col = 2, position = :nowhere), "unknown legend position :nowhere"),
				(sf, () -> subplot_legends!(sf; position = :nowhere), "subplot_legends!: unknown legend position"),
				(sf, () -> subplot_legends!(sf; row = 1, col = 1), "subplot_legends!: "),
				(sf, () -> tight_layout!(sf; pad = "4"), "tight_layout!: "),
				(fig, () -> title!(fig, "t"; bold = "yes"), "title!: `bold` must be true or false"),
				(sf, () -> title!(sf, "t"; row = 1, col = 1, bold = 1), "title!: `bold` must be true or false"),
				(fig, () -> title!(fig, 1), "title!: the title text must be a string"),
				(sf, () -> title!(sf, "t"; row = 1.5, col = 1), "title!: `row` must be an integer"),
				(sf, () -> panel_labels!(sf; bold = "yes"), "panel_labels!: `bold` must be true or false"),
				(sf, () -> panel_labels!(sf; outside = "no"), "panel_labels!: `outside` must be true or false"),
				(sf, () -> panel_labels!(sf; format = 1), "panel_labels!: `format` must be a string"),
				(fig, () -> annotate!(fig, Dict(:a => 1), 1, "label"), "annotate!: `x` must be"),
				(fig, () -> annotate!(fig, 1, (1, 2), "label"), "annotate!: `y` must be"),
				(fig, () -> annotate!(fig, 1 + 2im, 1, "label"), "annotate!: `x` must be"),
				(fig, () -> tight_layout!(fig; pad = -1), "tight_layout!: "))
			before = (data_json(target), layout_json(target))
			@test throws_arg(call, needle)
			@test (data_json(target), layout_json(target)) == before
		end
		# an unknown position lists the valid names
		msg = try set_legend!(fig; position = :sideways); "" catch err; err.msg end
		@test all(n -> occursin(repr(n), msg), PS._VALID_LEGEND_POSITIONS)
		@test throws_arg(() -> subplots(1, 2; sync = false, legend_position = :nowhere), "subplots: unknown legend position")
		# unknown keywords and `show` name the function
		for target in (fig, sf), (who, call) in (("title!", t -> title!(t, "t"; not_a_keyword = 1)),
				("panel_labels!", t -> panel_labels!(t; not_a_keyword = 1)),
				("legend_entry!", t -> legend_entry!(t, "t"; not_a_keyword = 1)),
				("set_legend!", t -> set_legend!(t; not_a_keyword = 1)),
				("subplot_legends!", t -> subplot_legends!(t; not_a_keyword = 1)))
			@test throws_arg(() -> call(target), "$(who): unsupported keyword argument(s) `not_a_keyword`")
		end
		for (who, call) in (("title!", () -> title!(fig, "t"; show = true)), ("panel_labels!", () -> panel_labels!(sf; show = true)),
				("legend_entry!", () -> legend_entry!(fig, "x"; show = true)), ("set_legend!", () -> set_legend!(fig; show = true)),
				("subplot_legends!", () -> subplot_legends!(sf; show = true)), ("tight_layout!", () -> tight_layout!(fig; show = true)))
			@test throws_arg(call, "$(who): `show` is not supported")
		end
	end

	@testset "a decorated figure is settled" begin
		sf = subplots(2, 2; sync = false, subplot_titles = ["Mesh \$h\$", "b", "c", "d"])
		for r in 1:2, c in 1:2
			plot_scatter!(sf, x, x .^ (r + c); legend = "s$(r)$(c)", row = r, col = c, xlabel = "x", ylabel = "y")
		end
		panel_labels!(sf)
		title!(sf, "Convergence")
		set_legend!(sf; row = 1, col = 2, position = :outside_top)
		legend_entry!(sf, "model"; legend_target = :figure, color = "red")
		set_legend!(sf; legend_target = :figure, position = :outside_top)
		PS._finalize_figure!(sf)
		before = layout_json(sf)
		@test PS._finalize_figure!(sf) === false
		@test layout_json(sf) == before
	end

	@testset "title! keeps its records: empty titles, column titles, moved titles" begin
		# title!(fig, "") gives back the top margin a title took.
		for style in (:default, :ieee)
			with_style(style) do
				fresh = plot_scatter(1:5, [1, 3, 2, 5, 4])
				f = plot_scatter(1:5, [1, 3, 2, 5, 4])
				title!(f, "A two-line\ntitle")
				@test margin(f, :t) > margin(fresh, :t)
				title!(f, "")
				@test margin(f, :t) == margin(fresh, :t)
				@test PS._finalize_figure!(f) === false
			end
		end
		# title! on a column_titles cell replaces the column title; row titles stay.
		sf = subplots(2, 2; sync = false, column_titles = ["col 1", "col 2"], row_titles = ["row 1", "row 2"])
		for r in 1:2, c in 1:2
			plot_scatter!(sf, 1:3, (1:3) .* (r + c); row = r, col = c)
		end
		title!(sf, "Error"; row = 1, col = 1)
		names = [get(a, :name, nothing) for a in annotations(sf)]
		@test isempty(named(sf, "plotlysupply:title!:1:1:column")) && length(named(sf, "plotlysupply:title!:1:2:column")) == 1
		@test length(named(sf, "plotlysupply:title:1:1")) == 1
		@test count(n -> n isa String && endswith(n, ":row"), names) == 2
		@test PS._finalize_figure!(sf) === false
		# title! places a title the user moved again.
		fig = plot_scatter(1:3, [1, 2, 3]; title = "Run 3")
		relayout!(fig; title_x = 0.05, title_xref = "container", title_xanchor = "left")
		title!(fig, "Run 4")
		t = sd(pl(fig).layout.fields[:title])
		@test (t[:x], t[:xref]) == (0.5, "paper")
		# A figure title wider than the page is broken into lines; math titles stay whole.
		long = "A rather long figure title for the whole multi-panel figure"
		gtext(f) = string(sd(pl(f).layout.fields[:title])[:text])
		w = plot_scatter(1:5, [1, 3, 2, 5, 4]; title = long)
		figsize!(w, 3.5, 2.6; units = :in)
		@test PS._finalize_figure!(w) === false
		@test occursin("<br>", gtext(w)) && replace(gtext(w), "<br>" => " ") == long
		title!(w, "Short")
		@test gtext(w) == "Short"
		m = plot_scatter(1:5, 1:5; title = "\$\\alpha\$ " * long)
		figsize!(m, 3.5, 2.6; units = :in)
		@test !occursin("<br>", gtext(m)) && PS._finalize_figure!(m) === false
	end

	@testset "cell legends: repeated subplot_legends!, legends the user moved" begin
		Z = [sin(i / 3) * cos(j / 4) for i in 1:12, j in 1:10]
		places(sf) = Dict(k => (sd(v)[:x], sd(v)[:y]) for (k, v) in pl(sf).layout.fields if occursin(r"^legend\d*$", String(k)))
		for pos in (:outside_right, :outside_bottom)
			sf = subplots(2, 2; sync = false)
			plot_scatter!(sf, 1:5, (1:5) .^ 2; row = 1, col = 1, legend = "a")
			plot_heatmap!(sf, Z; row = 1, col = 2, colorbar_title = "\$u\$")
			plot_scatter!(sf, 1:5, 1:5; row = 2, col = 2, legend = "b")
			subplot_legends!(sf; position = pos)
			first_call = places(sf)
			@test PS._finalize_figure!(sf) === false
			subplot_legends!(sf; position = pos)
			@test places(sf) == first_call
		end
		# A rule legend the user moves inside its cell stays where it was put.
		t = collect(range(-0.15, 0.15; length = 60))
		p = subplots(2, 1; sync = false, per_subplot_legends = true, legend_position = :topright, legend_inset = (0.02, 0.45))
		for (k, name) in enumerate(("cross, signed", "cross, |a_m|", "co, -g/10", "floor"))
			plot_scatter!(p, t, k .* sin.(2pi .* t ./ 0.3); row = 1, col = 1, legend = name)
		end
		plot_scatter!(p, t, cos.(60 .* t); row = 2, col = 1, legend = "weights")
		relayout!(p; legend = PB.attr(x = 0.97, y = 0.70, xanchor = "right", yanchor = "top"))
		xrange!(p, [-0.2, 0.2]; row = 1, col = 1)
		d = lg(p)
		@test d[:x] == 0.97 && d[:y] == 0.70 && get(d, :orientation, "v") == "v"
		@test PS._finalize_figure!(p) === false
	end

	@testset "cell legends below side-by-side cells, figure legend and title on the page" begin
		ts = collect(range(0, 1; length = 12))
		curves = [[sin(4v + i) + 3i for v in ts] for i in 1:3]
		below(sf, key, ydom) = (d = lg(sf, key); d[:yanchor] == "top" && d[:y] < ydom[1])
		above(sf, key, ydom) = (d = lg(sf, key); d[:yanchor] == "bottom" && d[:y] > ydom[2])
		ydom(sf, axis) = collect(Float64, _lookup(pl(sf).layout, axis, :domain))
		# two long column legends that would overlap below a 1 x 2 grid: one goes above its cell
		sf = with_style(:aps) do
			sf = subplots(1, 2; sync = false)
			for c in 1:2
				plot_scatter!(sf, ts, curves; row = 1, col = c, legend = ["series 1", "series 2 measured", "series 3 a long legend entry name"])
			end
			sf
		end
		@test below(sf, :legend, ydom(sf, :yaxis)) && above(sf, :legend2, ydom(sf, :yaxis2))
		@test PS._finalize_figure!(sf) === false
		# legends that do not meet, and legends of a grid with several rows, stay below their cells
		for (rows, cols) in ((1, 3), (2, 3))
			sg = with_style(:ieee) do
				sg = subplots(rows, cols; sync = false)
				for r in 1:rows, c in 1:cols
					plot_scatter!(sg, ts, curves[1:2]; row = r, col = c, legend = ["measured $r$c", "model $r$c"], xlabel = "time t (s)")
				end
				sg
			end
			for k in 1:(rows * cols)
				@test below(sg, Symbol(:legend, k == 1 ? "" : k), ydom(sg, Symbol(:yaxis, k == 1 ? "" : k)))
			end
		end
		# an :outside_top figure legend above a tall wrapped panel title gets a y plotly.js draws
		Z = [sin(3a) * cos(2b) for a in range(0, 4; length = 20), b in range(0, 1; length = 10)]
		sh = with_style(:elsevier) do
			sh = subplots(1, 3; sync = false)
			plot_heatmap!(sh, Z; row = 1, col = 1)
			plot_bar!(sh, ["alpha", "beta", "gamma"], [3.0, 7.5, 5.2]; row = 1, col = 2, ylabel = "error")
			plot_histogram!(sh, [sin(37.0i) for i in 1:100]; row = 1, col = 3)
			title!(sh, "Convergence of the mixed method on the unit square"; row = 1, col = 3)
			legend_entry!(sh, "model"; legend_target = :figure, color = "red")
			set_legend!(sh; legend_target = :figure, position = :outside_top)
			sh
		end
		d = lg(sh, Symbol(PS._FIGURE_LEGEND_ID))
		@test get(d, :yref, "paper") == "container" ? (d[:yanchor] == "top" && 0.5 < d[:y] <= 1) : d[:y] <= 3
		@test PS._finalize_figure!(sh) === false
		# a figure title with math wider than the page is broken into rows
		f = with_style(:ieee) do
			f = plot_scatter(1:5, [1, 3, 2, 5, 4])
			title!(f, "Convergence of the mixed method for \$\\alpha = 0.5\$ on the unit square domain")
			figsize!(f, 2.5, 2.0; units = :in)
			f
		end
		@test occursin("\\\\", sd(pl(f).layout.fields[:title])[:text])
		@test PS._finalize_figure!(f) === false
	end
end
