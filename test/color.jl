using Test, PlotlySupply
# Colour names and parsing, colormaps, colour cycles, colour norms, colour bars and shared colour scales.

_c_obj(f) = f isa SubplotFigure ? f.plot : f
_c_sd(x) = PlotlySupply._symbol_dict(x)
_c_json(f) = PlotlySupply.PlotlyBase.JSON.json(_c_obj(f))
_c_msg(f) = try
	f()
	"no error"
catch err
	err isa ArgumentError ? err.msg : string(typeof(err))
end
_c_layout(f) = _c_obj(f).layout.fields
_c_domain(f, key) = _c_sd(_c_layout(f)[key])[:domain]
_c_trace(f, k = 1) = _c_obj(f).data[k].fields
_c_bar(f, k = 1) = _c_sd(_c_trace(f, k)[:colorbar])
_c_axis(f) = _c_sd(_c_layout(f)[:coloraxis])
_c_scale(f, k = 1) = _c_trace(f, k)[:colorscale]
_c_line(f) = _c_sd(_c_trace(f)[:line])[:color]
# Math colour-bar titles (drawn as annotations), by "<area>:<side>".
_c_titles(f) = Dict(chopprefix(String(a[:name]), "plotlysupply:colorbar_title:") => a
	for a in _c_sd.(get(_c_layout(f), :annotations, Any[])) if startswith(string(get(a, :name, "")), "plotlysupply:colorbar_title:"))

@testset "colormaps, colour helpers and the colorscale keyword" begin
	# First and last colours of matplotlib's maps (cividis follows plotly.py).
	ends = ["viridis 440154 FDE725", "plasma 0D0887 F0F921", "inferno 000004 FCFFA4", "magma 000004 FCFDBF", "cividis 00204D FFEA46", "turbo 30123B 7A0403",
		"twilight E2D9E2 E2D9E2", "coolwarm 3B4CC0 B40426", "seismic 00004C 800000", "bwr 0000FF FF0000", "RdBu 67001F 053061", "PuOr 7F3B08 2D004B",
		"RdYlBu A50026 313695", "Spectral 9E0142 5E4FA2", "PiYG 8E0152 276419", "PRGn 40004B 00441B", "RdGy 67001F 1A1A1A", "BrBG 543005 003C30", "Blues F7FBFF 08306B",
		"Greys FFFFFF 000000", "Reds FFF5F0 67000D", "Greens F7FCF5 00441B", "Oranges FFF5EB 7F2704", "Purples FCFBFD 3F007D", "YlGnBu FFFFD9 081D58",
		"YlOrRd FFFFCC 800026", "hot 0B0000 FFFFFF", "jet 000080 800000", "rainbow 8000FF FF0000", "gray 000000 FFFFFF", "grey 000000 FFFFFF"]
	@test Set(keys(PlotlySupply.COLORMAPS)) == Set(first.(split.(ends)))
	for (name, lo, hi) in split.(ends)
		stops = colormap(name)
		@test stops[1] == (0.0, "#" * lo) && stops[end] == (1.0, "#" * hi) && issorted(first.(stops))
	end
	@test colormap_colors("viridis", 5)[[1, 3, 5]] == ["#440154", "#21908C", "#FDE725"]
	@test colormap_colors("RdBu", 3) == ["#67001F", "#F7F7F7", "#053061"]
	@test colormap("MAGMA") == colormap(:magma) == colormap(" magma ")
	@test last.(colormap("RdBu_r")) == reverse(last.(colormap("RdBu"))) == last.(colormap("RdBu"; reverse = true))
	@test length(colormap("batlow")) == length(PlotlySupply.ColorSchemes.colorschemes[:batlow].colors)
	@test colormap(["red", "blue"]; n = 3) == [(0.0, "#FF0000"), (0.5, "#800080"), (1.0, "#0000FF")]
	@test colormap_colors("viridis", 5; range = (1, 0)) == colormap_colors("viridis", 5; reverse = true)
	@test discrete_colormap(["red", "blue"]) == [(0.0, "#FF0000"), (0.5, "#FF0000"), (0.5, "#0000FF"), (1.0, "#0000FF")]
	@test lighten("#000000", 0.5) == "#808080" && lighten(:red, 0.25) == "#FF4040"
	@test lighten("rgba(0,0,0,0.5)", 0.5) == "rgba(128,128,128,0.5)"
	for (call, needle) in ((() -> colormap("magmma"), "did you mean: magma"), (() -> colormap("SPRING"), "Spring, spring"),
			(() -> colormap("viridis"; n = 1), "`n`"), (() -> colormap("viridis"; reversed = true), "`reversed`"),
			(() -> colormap_colors("viridis", 0), "`n`"), (() -> colormap_colors("viridis", true), "`n`"),
			(() -> colormap_colors("viridis", 3; range = (0, 1.5)), "range"),
			(() -> discrete_colormap(["nope"]), "invalid colour"), (() -> lighten("#000000", 1.5), "lighten"))
		@test occursin(needle, _c_msg(call))
	end
	# The `colorscale` keyword.
	z = [1.0 2; 3 4]
	scale(cs) = _c_scale(plot_heatmap(z; colorscale = cs))
	@test scale("RdBu_r")[1] == Any[0.0, "#053061"]
	@test scale("picnic") == "Picnic" && scale("Picnic_r")[1] == Any[0.0, "#FF0000"]   # plotly.js-only names
	expected = [Any[0.0, "#FF0000"], Any[0.5, "#008000"], Any[1.0, "#0000FF"]]
	for stops in ([(0, "red"), (0.5, :green), (1, "#00f")], [0 => "red", 0.5 => "green", 1 => "blue"], ["red", "green", "blue"])
		@test scale(stops) == expected
	end
	for bad in ([(0.1, "red"), (1, "blue")], [(0, "red"), (0.6, "green"), (0.5, "blue"), (1, "black")],
			[(0, "red"), (1, "notacolour")], [(0, "red")], 42)
		@test _c_msg(() -> scale(bad)) != "no error"
	end
end

@testset "colour names and parsing" begin
	line(c) = _c_line(plot_scatter(1:3, 1:3; color = c))
	# What plotly.js reads as CSS does is written unchanged; every other spelling is translated.
	for text in ("red", "RED", " red ", "transparent", "#1f77b4", "#ff000080", "#abcd", "rgb(31, 119, 180)", "rgba(31,119,180,.25)")
		@test line(text) == text
	end
	for (input, written) in ("burntsienna" => "#EA7E5D", "navyblue" => "#000080", :NavyBlue => "#000080", "gray80" => "#CCCCCC",
			"0.35" => "#595959", "rgb(1.0, 0, 0)" => "#010000", "rgba(255,0,0,50%)" => "rgba(255,0,0,0.5)",
			"rgba(255,0,0,-0.5)" => "rgba(255,0,0,0)", "hsl(480, 100%, 50%)" => "#00FF00", "rgb(100%, 0%, 50%)" => "#FF0080",
			PlotlySupply.Colors.RGB(1, 0, 0) => "#FF0000", :red => "red")
		@test line(input) == written
	end
	for bad in ("notacolour", "#12", "rgb(1,2)", "1.5")
		@test occursin("plot_scatter: `color`", _c_msg(() -> line(bad)))
	end
	# The same translation reaches styles, fonts, legends and markers.
	@test PlotStyle(; colorway = ["navyblue", "#d62728"], font_color = "gray80").colorway == ["#000080", "#d62728"]
	fig = plot_scatter(1:3, 1:3; legend = "a", mode = "markers", marker_color = "navyblue")
	set_legend!(fig; bgcolor = "gray80")
	@test (_c_sd(_c_trace(fig)[:marker])[:color], _c_sd(_c_layout(fig)[:legend])[:bgcolor]) == ("#000080", "#CCCCCC")
	# Colour cycles, and a user colormap.
	@test PlotStyle(; colorway = :okabe_ito).colorway[1:2] == ["#0072B2", "#D55E00"]
	@test PlotStyle(; colorway = :tab10).colorway[1] == "#1F77B4"
	@test occursin(":tol_high_contrast", _c_msg(() -> PlotStyle(; colorway = :no_such_cycle)))
	PlotlySupply.COLORMAPS["CTestIce"] = ["#000033", "#3366cc", "#ffffff"]
	try
		@test colormap("ctestice_r") == [(0.0, "#FFFFFF"), (0.5, "#3366CC"), (1.0, "#000033")]
	finally
		delete!(PlotlySupply.COLORMAPS, "CTestIce")
	end
end

@testset "colour norms: crange, cmid, log, levels" begin
	z = [0.0 1.0; 2.0 3.0]
	f = plot_heatmap(z; crange = (0, 2))
	@test (_c_trace(f)[:zmin], _c_trace(f)[:zmax]) == (0.0, 2.0)
	@test _c_trace(plot_heatmap(z; cmid = 0.3))[:zmid] == 0.3
	# Two-slope: the middle colour moves to cmid's position inside crange.
	two = plot_heatmap(z; crange = (-1, 3), cmid = 0, colorscale = "RdBu")
	@test Any[0.25, "#F7F7F7"] in _c_scale(two) && _c_scale(two)[[1, end]] == [Any[0.0, "#67001F"], Any[1.0, "#053061"]]
	# Log norm: log10 values are coloured, raw values kept for hover, bar labelled in data units.
	raw = [1e-3 1e2; 1.0 10.0]
	lg = plot_heatmap(raw; colornorm = :log)
	@test _c_trace(lg)[:z] == [-3.0 0.0; 2.0 1.0] && _c_trace(lg)[:customdata] == raw
	@test _c_trace(lg)[:hoverongaps] == false        # an empty cell shows no "0.00"
	@test _c_bar(lg)[:tickvals] == -3.0:2.0
	@test _c_bar(lg)[:ticktext][[1, 4, 6]] == ["10<sup>−3</sup>", "1", "10<sup>2</sup>"]
	clipped = plot_heatmap([1e-3 1e2; 1.0 0.0]; colornorm = :log, crange = (1e-2, 1e2))
	@test (_c_trace(clipped)[:zmin], _c_trace(clipped)[:zmax], _c_trace(clipped)[:z][2, 2]) == (-2.0, 2.0, -2.0)
	g =   plot_contour([10.0^(a + b / 10) for a in 0:3, b in 0:3]; colornorm = :log)
	colorbar!(g; ticks = [1, 10, 100])
	@test _c_bar(g)[:tickvals] == [0.0, 1.0, 2.0] && _c_bar(g)[:ticktext] == ["1", "10", "10<sup>2</sup>"]
	# Levels: one flat colour per interval.
	lv = plot_heatmap(z; levels = [0, 1, 2, 3], colorscale = "viridis")
	@test first.(_c_scale(lv)) ≈ [0, 1 / 3, 1 / 3, 2 / 3, 2 / 3, 1] && last.(_c_scale(lv))[1] == last.(_c_scale(lv))[2]
	@test (_c_trace(lv)[:zmin], _c_trace(lv)[:zmax], _c_bar(lv)[:tickvals]) == (0.0, 3.0, [0.0, 1.0, 2.0, 3.0])
	for bad in ((crange = (3, 1),), (crange = (-1, 3), cmid = 5), (colornorm = :symlog,), (levels = [1, 0],), (colornorm = :log, cmid = 1))
		@test _c_msg(() -> plot_heatmap(z .+ 1; bad...)) != "no error"
	end
	@test occursin("positive", _c_msg(() -> plot_heatmap([0.0 -1.0]; colornorm = :log)))
end

@testset "colorbar! and the bars of subplot cells" begin
	sf = subplots(1, 2; sync = false)
	foreach(c -> plot_heatmap!(sf, [1.0 2; 3 4] .* 10^c; row = 1, col = c), 1:2)
	# Each bar: right of its own cell, spanning its height.
	@test _c_domain(sf, :xaxis)[2] < _c_bar(sf, 1)[:x] < _c_domain(sf, :xaxis2)[1]
	@test _c_bar(sf, 2)[:x] > _c_domain(sf, :xaxis2)[2] && _c_bar(sf, 2)[:len] ≈ 1
	colorbar!(sf; row = 1, col = 2, title = "Power", title_side = :right)
	@test _c_sd(_c_bar(sf, 2)[:title])[:text] == "Power" && !haskey(_c_bar(sf, 1), :title)
	colorbar!(sf; row = 1, col = 1, side = :bottom, ticks = [0, 0.5, 1], ticklabels = ["lo", "mid", "hi"],
		thickness = 8, len = 0.3, tickformat = ".1f")
	b = _c_bar(sf, 1)
	@test b[:orientation] == "h" && b[:y] < _c_domain(sf, :yaxis)[1]
	@test (b[:tickvals], b[:ticktext], b[:thickness], b[:len], b[:tickformat]) == ([0.0, 0.5, 1.0], ["lo", "mid", "hi"], 8, 0.3, ".1f")
	colorbar!(sf; row = 1, col = 1, x = 0.2, y = 0.9)
	@test (_c_bar(sf)[:x], _c_bar(sf)[:y], _c_bar(sf)[:tickvals]) == (0.2, 0.9, [0.0, 0.5, 1.0])   # placed by the user
	before = _c_json(sf)
	for (kw, needle) in (((side = :left,), "`side`"), ((ticks = [1, 2], ticklabels = ["a"]), "ticklabels"), ((col = 3,), "`col`"))
		msg = _c_msg(() -> colorbar!(sf; merge((row = 1, col = 1), kw)...))
		@test startswith(msg, "colorbar!") && occursin(needle, msg)
	end
	@test _c_json(sf) == before
end

@testset "math colour-bar titles stay with their bar and on the page" begin
	U = [sin(a) * cos(b) for a in range(0, 3; length = 20), b in range(0, 3; length = 20)]
	# Two bars of one plot area: each title beside its own bar, also after figsize! moves them.
	fig = plot_heatmap(U; colorbar_title = "\$|E|\$")
	plot_contour!(fig, U .^ 2; coloring = "lines", colorbar_title = "\$\\phi\$")
	for _ in 1:2
		t = _c_titles(fig)
		@test (t["x:top"][:text], t["x:top"][:x]) == ("\$|E|\$", _c_bar(fig, 1)[:x])
		@test (t["x#2:top"][:text], t["x#2:top"][:x]) == ("\$\\phi\$", _c_bar(fig, 2)[:x])
		@test _c_bar(fig, 1)[:x] < _c_bar(fig, 2)[:x]
		figsize!(fig, 300, 250)
	end
	deletetraces!(fig, 1)
	@test collect(values(_c_titles(fig)))[1][:text] == "\$\\phi\$" && length(_c_titles(fig)) == 1
	# As large as the axis titles, also after a font change.
	font() = _c_sd(only(values(_c_titles(fig)))[:font])[:size]
	@test font() == 14                                                        # plotly.js: 1.2 x 12 px
	set_fonts!(fig; size = 20)
	@test font() == 24
	set_fonts!(fig; colorbar = 9)
	@test font() == 9
	# An upright title at the end of a horizontal bar gets margin for its width.
	margin(title) = (f = plot_contour(U); colorbar!(f; side = :bottom, title = title, title_side = :right); _c_sd(_c_layout(f)[:margin])[:r])
	@test margin("\$|E|^2\$ normalised intensity") >= margin("\$E\$") + 80
end

@testset "shared_colorbar!" begin
	function grid(; kws...)
		sf = subplots(1, 2; sync = false)
		plot_heatmap!(sf, [1.0 2; 3 4]; row = 1, col = 1, kws...)
		plot_heatmap!(sf, [5.0 6; 7 40]; row = 1, col = 2)
		return sf
	end
	sf = grid()
	@test shared_colorbar!(sf; title = "I", colorscale = "viridis") === sf
	@test all(t -> t.fields[:coloraxis] == "coloraxis" && !haskey(t.fields, :colorbar), sf.plot.data)
	@test (_c_axis(sf)[:cmin], _c_axis(sf)[:cmax]) == (1.0, 40.0)
	@test _c_axis(sf)[:colorscale] == _c_scale(plot_heatmap([1.0 2; 3 4]; colorscale = "viridis"))
	bar = _c_sd(_c_axis(sf)[:colorbar])
	@test bar[:x] > _c_domain(sf, :xaxis2)[2] && _c_sd(bar[:title])[:text] == "I"
	ts = grid(); shared_colorbar!(ts; crange = [-1, 3], cmid = 0, colorscale = "RdBu", ticks = [0, 2], ticklabels = ["lo", "hi"])
	@test Any[0.25, "#F7F7F7"] in _c_axis(ts)[:colorscale] && _c_sd(_c_axis(ts)[:colorbar])[:ticktext] == ["lo", "hi"]
	# Panels whose colour mappings differ are refused and left unchanged.
	for (fig, kw) in ((grid(; colornorm = :log), (;)), (grid(; levels = [1, 2, 5]), (;)), (grid(), (crange = [1, 0],)),
			(grid(), (crange = [0, 1], cmid = 1.0)), (grid(), (side = :left,)), (grid(), (cells = [(3, 1)],)))
		before = _c_json(fig); @test startswith(_c_msg(() -> shared_colorbar!(fig; kw...)), "shared_colorbar!")
		@test _c_json(fig) == before
	end
	# A filled contour keeps its own settings, equal to the shared ones.
	mixed = subplots(1, 2; sync = false)
	plot_heatmap!(mixed, [1.0 2; 3 4]; row = 1, col = 1)
	plot_contour!(mixed, [5.0 6; 7 8]; row = 1, col = 2)
	shared_colorbar!(mixed; colorscale = "viridis")
	@test [_c_trace(mixed, 2)[k] for k in (:zmin, :zmax, :colorscale, :showscale)] == Any[1.0, 8.0, _c_axis(mixed)[:colorscale], false]
end

@testset "shared colour limits of meshes" begin
	X, Y = [[0.0, 1, 1, 0], [1.0, 2, 2, 1]], [[0.0, 0, 1, 1], [0.0, 0, 1, 1]]
	fills(sf) = [t[:fillcolor] for t in sf.plot.data if get(t.fields, :fill, nothing) == "toself"]
	sf = subplots(1, 2; sync = false)
	plot_polygons!(sf, X, Y, [1.0, 2.0]; row = 1, col = 1)
	plot_polygons!(sf, X, Y, [10.0, 20.0]; row = 1, col = 2)
	before = fills(sf); shared_colorbar!(sf)
	# Polygons are recoloured: four values, four colours, on limits 1 .. 20.
	@test (_c_axis(sf)[:cmin], _c_axis(sf)[:cmax]) == (1.0, 20.0)
	@test fills(sf) != before && length(unique(fills(sf))) == 4
	# Histogram counts are unknown to Julia: a mesh may not clamp them.
	p = plot_histogram2d([1.0, 2, 2, 3], [1.0, 1, 2, 3]; coloraxis = :shared)
	cell = ([[5.0, 6, 6, 5]], [[0.0, 0, 1, 1]], [12.0])
	before = _c_json(p); @test occursin("crange", _c_msg(() -> plot_polygons!(p, cell...; coloraxis = :shared)))
	@test _c_json(p) == before
	plot_polygons!(p, cell...; coloraxis = :shared, crange = (0, 18))
	@test (_c_axis(p)[:cmin], _c_axis(p)[:cmax]) == (0, 18)
end
