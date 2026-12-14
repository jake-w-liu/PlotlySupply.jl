using Test, PlotlySupply

# Colour handling: colormaps and colour cycles, colour parsing, colour norms
# (log, two-slope cmid, levels) and colour bars (colorbar!, shared_colorbar!).

isdefined(@__MODULE__, :_PLOTLYSUPPLY_TESTUTILS) || include("testutils.jl")

const _C = PlotlySupply
_c_sd(x) = _C._symbol_dict(x)
_c_json(f) = _C.PlotlyBase.JSON.json(_C._plot_obj(f))
_c_err(f) = try
	f()
	nothing
catch err
	err
end
_c_msg(f) = (e = _c_err(f); e isa ArgumentError ? e.msg : string(typeof(e)))
_c_rgb(h) = (parse(Int, h[2:3]; base = 16), parse(Int, h[4:5]; base = 16), parse(Int, h[6:7]; base = 16))
_c_near(a, b; tol = 1) = maximum(abs.(_c_rgb(a) .- _c_rgb(b))) <= tol
_c_layout(f) = _C._plot_obj(f).layout.fields
_c_domain(f, key) = _c_sd(_c_layout(f)[key])[:domain]
_c_bar(t) = _c_sd(t.fields[:colorbar])
_c_axis_bar(f, id = :coloraxis) = _c_sd(_c_sd(_c_layout(f)[id])[:colorbar])
_c_scale(f, k = 1) = _C._plot_obj(f).data[k].fields[:colorscale]

function _c_heatmap_grid(rows, cols; scale = 1.0)
	sf = subplots(rows, cols; sync = false)
	values = Matrix{Float64}[]
	for r in 1:rows, c in 1:cols
		z = scale * ((r - 1) * cols + c) .+ rand(4, 4)
		push!(values, z)
		plot_heatmap!(sf, z; row = r, col = c)
	end
	return sf, values
end

@testset "named colormaps follow matplotlib" begin
	# First/last colours of matplotlib's maps (cividis follows plotly.py).
	ends = Dict(
		"viridis" => ("#440154", "#FDE725"), "plasma" => ("#0D0887", "#F0F921"),
		"inferno" => ("#000004", "#FCFFA4"), "magma" => ("#000004", "#FCFDBF"),
		"turbo" => ("#30123B", "#7A0403"), "twilight" => ("#E2D9E2", "#E2D9E2"),
		"coolwarm" => ("#3B4CC0", "#B40426"), "seismic" => ("#00004C", "#800000"),
		"bwr" => ("#0000FF", "#FF0000"), "RdBu" => ("#67001F", "#053061"),
		"PuOr" => ("#7F3B08", "#2D004B"), "RdYlBu" => ("#A50026", "#313695"),
		"Spectral" => ("#9E0142", "#5E4FA2"), "PiYG" => ("#8E0152", "#276419"),
		"PRGn" => ("#40004B", "#00441B"), "RdGy" => ("#67001F", "#1A1A1A"),
		"BrBG" => ("#543005", "#003C30"), "Blues" => ("#F7FBFF", "#08306B"),
		"Greys" => ("#FFFFFF", "#000000"), "Reds" => ("#FFF5F0", "#67000D"),
		"Greens" => ("#F7FCF5", "#00441B"), "Oranges" => ("#FFF5EB", "#7F2704"),
		"Purples" => ("#FCFBFD", "#3F007D"), "YlGnBu" => ("#FFFFD9", "#081D58"),
		"YlOrRd" => ("#FFFFCC", "#800026"), "hot" => ("#0B0000", "#FFFFFF"),
		"jet" => ("#000080", "#800000"), "rainbow" => ("#8000FF", "#FF0000"),
		"gray" => ("#000000", "#FFFFFF"), "grey" => ("#000000", "#FFFFFF"),
		"cividis" => ("#00204D", "#FFEA46"),
	)
	@test Set(keys(_C.COLORMAPS)) == Set(keys(ends))
	for (name, (lo, hi)) in ends
		stops = colormap(name)
		@test stops[1] == (0.0, lo) && stops[end] == (1.0, hi)
		@test issorted(first.(stops))
	end
	# Interior samples at 0.25 / 0.5 / 0.75, within 1/255.
	for (name, expected) in ("viridis" => ("#3B528B", "#21908C", "#5DC963"),
			"RdBu" => ("#E58268", "#F7F7F7", "#6AACD0"), "coolwarm" => ("#8DB0FE", "#DDDDDD", "#F49A7B"))
		@test all(_c_near.(colormap_colors(name, 5)[2:4], collect(expected)))
	end
	# Names are case-insensitive, Symbols work, `_r` reverses.
	@test colormap("MAGMA") == colormap(:magma) == colormap(" magma ")
	for name in ("RdBu", "viridis", "twilight")
		@test last.(colormap(name * "_r")) == reverse(last.(colormap(name)))
		@test first.(colormap(name * "_r")) ≈ first.(colormap(name))
	end
	# The plotly.js-reversed names resolve in matplotlib's orientation.
	@test colormap("Blues")[1][2] == "#F7FBFF" && colormap("RdBu")[1][2] == "#67001F"
	# ColorSchemes.jl names and ColorScheme objects.
	batlow = _C.ColorSchemes.colorschemes[:batlow]
	@test length(colormap("batlow")) == length(batlow.colors)
	@test colormap(_C.ColorSchemes.colorschemes[:viridis]) == colormap("viridis")
end

@testset "the colorscale keyword" begin
	z = rand(3, 3)
	@test _c_scale(plot_heatmap(z; colorscale = "RdBu_r"))[1] == Any[0.0, "#053061"]
	# plotly.js-only names pass through by name; their `_r` is expanded.
	@test _c_scale(plot_heatmap(z; colorscale = "picnic")) == "Picnic"
	@test _c_scale(plot_heatmap(z; colorscale = "Picnic_r"))[1] == Any[0.0, "#FF0000"]
	# Custom stops: tuples, pairs, plain colour lists; colormap() output round-trips.
	expected = [Any[0.0, "#FF0000"], Any[0.5, "#008000"], Any[1.0, "#0000FF"]]
	@test _c_scale(plot_heatmap(z; colorscale = [(0, "red"), (0.5, :green), (1, "#00f")])) == expected
	@test _c_scale(plot_heatmap(z; colorscale = [0 => "red", 0.5 => "green", 1 => "blue"])) == expected
	@test _c_scale(plot_heatmap(z; colorscale = ["red", "green", "blue"])) == expected
	@test _c_scale(plot_heatmap(z; colorscale = colormap("viridis"))) == _c_scale(plot_heatmap(z; colorscale = "viridis"))
	# Unset: the template's scale (no key written).
	@test !haskey(plot_heatmap(z; colorscale = "").data[1].fields, :colorscale)
	@test occursin("did you mean: magma", _c_msg(() -> plot_heatmap(z; colorscale = "magmma")))
	@test occursin("Spring, spring", _c_msg(() -> colormap("SPRING")))   # ambiguous ColorSchemes name
	for bad in ([(0.1, "red"), (1, "blue")], [(0, "red"), (0.6, "green"), (0.5, "blue"), (1, "black")],
			[(0, "red"), (1, "notacolour")], [(0, "red")], [0.0, 1.0], 42)
		@test _c_err(() -> plot_heatmap(z; colorscale = bad)) isa ArgumentError
	end
end

@testset "colormap, colormap_colors, discrete_colormap, lighten" begin
	five = colormap("RdBu"; n = 5)
	@test first.(five) == [0.0, 0.25, 0.5, 0.75, 1.0] && last.(five)[3] == "#F7F7F7"
	@test last.(colormap("RdBu"; reverse = true)) == last.(colormap("RdBu_r"))
	@test colormap(["red", "blue"]; n = 3) == [(0.0, "#FF0000"), (0.5, "#800080"), (1.0, "#0000FF")]
	@test colormap(:magma; n = 2) == [(0.0, "#000004"), (1.0, "#FCFDBF")]
	for bad in (() -> colormap("viridis"; n = 1), () -> colormap(""), () -> colormap(nothing))
		@test _c_err(bad) isa ArgumentError
	end
	@test startswith(_c_msg(() -> colormap("magmma")), "colormap: unknown colorscale")

	@test colormap_colors("RdBu", 3) == ["#67001F", "#F7F7F7", "#053061"]
	@test colormap_colors("viridis", 5; reverse = true) == reverse(colormap_colors("viridis", 5))
	@test colormap_colors("viridis", 5; range = (1, 0)) == reverse(colormap_colors("viridis", 5))
	@test colormap_colors("gray", 3; range = (0.5, 0.5)) == fill("#808080", 3)
	@test colormap_colors("viridis", 1) == [colormap_colors("viridis", 3)[2]]
	for bad in (() -> colormap_colors("viridis", 0), () -> colormap_colors("viridis", 3; range = (0, 1.5)),
			() -> colormap_colors("viridis", 3; range = 0.5), () -> colormap_colors("viridis", 2^24 + 1))
		@test _c_err(bad) isa ArgumentError
	end
	# A Bool is no colour count, as for colormap's `n` (true gave one colour).
	for flag in (true, false)
		@test _c_msg(() -> colormap_colors("viridis", flag)) == "colormap_colors: `n` must be an integer (at least 1); got $(flag)."
	end

	@test discrete_colormap(["red", "green", "blue"]) == [(0.0, "#FF0000"), (1 / 3, "#FF0000"),
		(1 / 3, "#008000"), (2 / 3, "#008000"), (2 / 3, "#0000FF"), (1.0, "#0000FF")]
	@test _c_scale(plot_heatmap(rand(2, 2); colorscale = discrete_colormap(["red", "blue"]))) ==
		[Any[0.0, "#FF0000"], Any[0.5, "#FF0000"], Any[0.5, "#0000FF"], Any[1.0, "#0000FF"]]
	@test _c_err(() -> discrete_colormap(String[])) isa ArgumentError
	@test startswith(_c_msg(() -> discrete_colormap(["nope"])), "discrete_colormap: invalid colour")

	@test lighten("#000000", 0.5) == "#808080" && lighten(:red, 0.25) == "#FF4040"
	@test lighten("#1f77b4", 1) == "#FFFFFF"
	@test lighten("rgba(0,0,0,0.5)", 0.5) == "rgba(128,128,128,0.5)"
	for bad in (1.5, -0.5, NaN)
		@test _c_err(() -> lighten("#000000", bad)) isa ArgumentError
	end
end

@testset "colour parsing" begin
	# lighten(c, 0) returns the colour as parsed.
	parsed(c) = lighten(c, 0)
	for (input, hex) in ("red" => "#FF0000", "Red" => "#FF0000", "#f00" => "#FF0000",
			"rgb(31, 119, 180)" => "#1F77B4", "rgb(100%, 0%, 50%)" => "#FF0080", "hsl(120, 100%, 25%)" => "#008000",
			"rgb(300, -5, 0)" => "#FF0000", "#ff000080" => "rgba(255,0,0,0.502)", "transparent" => "rgba(0,0,0,0)",
			"0.35" => "#595959", _C.Colors.RGB(1, 0, 0) => "#FF0000", _C.Colors.Gray(0.5) => "#808080")
		@test parsed(input) == hex
	end
	for bad in ("", "notacolour", "#12", "rgb(1,2)", "rgb(a,b,c)")
		@test occursin("invalid colour", _c_msg(() -> parsed(bad)))
	end
	@test occursin("grey level", _c_msg(() -> parsed("1.5")))
	# Colour keywords: grey levels and Colorants are converted, names pass through.
	line_color(f) = _c_sd(f.data[1].fields[:line])[:color]
	@test line_color(plot_scatter(1:3, 1:3; color = "0.35")) == "#595959"
	@test line_color(plot_scatter(1:3, 1:3; color = "red")) == "red"
	@test line_color(plot_scatter(1:3, 1:3; color = _C.Colors.RGB(1, 0, 0))) == "#FF0000"
	@test startswith(_c_msg(() -> plot_scatter(1:3, 1:3; color = "nope")), "plot_scatter: `color`: invalid colour")
	@test subplots(1, 1; sync = false, legend_bgcolor = "0.9").legend_bgcolor == "#E6E6E6"
end

@testset "colours reach plotly.js as it reads them" begin
	# plotly.js draws its default colour for a colour it cannot read (a
	# "navyblue" line came out rgb(99, 110, 250)) and drops a whole colorway
	# with one such entry. The names it reads are the table of the tinycolor
	# copy in the bundled plotly.min.js: the 148 CSS names and "burntsienna".
	bundle = read(_C._plotlyjs_asset_path(), String)
	start = findfirst("aliceblue:\"f0f8ff\"", bundle)
	table = bundle[first(start):last(findnext("yellowgreen:\"9acd32\"", bundle, last(start)))]
	entries = [(String(m[1]), String(m[2])) for m in eachmatch(r"([a-z]+):\"([0-9a-f]+)\"", table)]
	@test length(entries) == 149 && _C._PLOTLYJS_COLOR_NAMES == Set(first.(entries))
	# Each name is the same colour to the package and to plotly.js, also
	# tinycolor's own "burntsienna", which Colors.jl does not know (it was
	# refused as an invalid colour).
	full(h) = "#" * uppercase(length(h) == 3 ? join(string(c, c) for c in h) : h)
	@test all(lighten(name, 0) == full(hex) for (name, hex) in entries)
	line_color(f) = _c_sd(f.data[1].fields[:line])[:color]
	@test line_color(plot_scatter(1:3, 1:3; color = "burntsienna")) == "burntsienna"
	@test line_color(plot_scatter(1:3, 1:3; color = :BurntSienna)) == "BurntSienna"
	@test PlotStyle(; colorway = ["burntsienna"]).colorway == ["burntsienna"]
	@test _C._rgba("burntsienna", 0.5) == "rgba(234,126,93,0.5)"
	# Colors.jl-only (X11) names are written as hex (values of X11 rgb.txt).
	for (name, hex) in ("navyblue" => "#000080", "NavyBlue" => "#000080", :navyblue => "#000080",
			"gray80" => "#CCCCCC", "red3" => "#CD0000", "steelblue4" => "#36648B")
		@test line_color(plot_scatter(1:3, 1:3; color = name)) == hex
	end
	# Text plotly.js reads as written is kept byte for byte.
	for text in ("red", "RED", " red ", "transparent", "#1f77b4", "#ff000080", "rgb(31, 119, 180)", "rgba(31,119,180,0.2)")
		@test line_color(plot_scatter(1:3, 1:3; color = text)) == text
	end
	@test line_color(plot_scatter(1:3, 1:3; color = :red)) == "red"
	# Text plotly.js reads otherwise than CSS is written as the colour it
	# means: tinycolor takes a channel "1.0" as 100 %, an alpha in percent or
	# below 0 as 1, and clamps the hue to 360 instead of wrapping it.
	for (text, hex) in ("rgb(1.0, 0, 0)" => "#010000", "rgba(255,0,0,50%)" => "rgba(255,0,0,0.5)",
			"rgba(255,0,0,-0.5)" => "rgba(255,0,0,0)", "hsl(480, 100%, 50%)" => "#00FF00",
			"rgb(100%, 0%, 50%)" => "#FF0080")
		@test line_color(plot_scatter(1:3, 1:3; color = text)) == hex
	end
	# The same for styles, fonts, markers, legends and the extended charts.
	@test PlotStyle(; colorway = ["navyblue", "#d62728"]).colorway == ["#000080", "#d62728"]
	@test PlotStyle(; font_color = "gray80").font_color == "#CCCCCC" && PlotStyle(; font_color = "red").font_color == "red"
	@test occursin("`colorway[1]`: invalid colour \"rgba(1,2,3)\"", _c_msg(() -> PlotStyle(; colorway = ["rgba(1,2,3)"])))
	fig = plot_scatter(1:3, 1:3; legend = "a")
	set_fonts!(fig; color = "navyblue")
	set_legend!(fig; bgcolor = "navyblue", bordercolor = "red")
	legend = _c_sd(_c_layout(fig)[:legend])
	@test (_c_sd(_c_layout(fig)[:font])[:color], legend[:bgcolor], legend[:bordercolor]) == ("#000080", "#000080", "red")
	marker = _c_sd(plot_scatter(1:3, 1:3; mode = "markers", marker_color = "navyblue", marker_line_color = "gray50").data[1].fields[:marker])
	@test (marker[:color], _c_sd(marker[:line])[:color]) == ("#000080", "#7F7F7F")
	funnel(c) = _c_sd(plot_funnel([3, 2], ["a", "b"]; color = c).data[1].fields[:marker])[:color]
	@test (funnel("navyblue"), funnel("0.35"), funnel("red"), funnel(["navyblue", "red"])) ==
		("#000080", "#595959", "red", ["#000080", "red"])
end

@testset "COLOR_CYCLES and the COLORMAPS registry" begin
	@test Set(keys(_C.COLOR_CYCLES)) == Set([:okabe_ito, :tol_bright, :tol_vibrant, :tol_muted, :tol_high_contrast])
	# The published palettes (ColorSchemes.jl copies) in a line-safe order:
	# the documented number of leading colours have contrast >= 3 on white.
	lin(u) = u <= 0.04045 ? u / 12.92 : ((u + 0.055) / 1.055)^2.4
	contrast(h) = (rgb = _c_rgb(h) ./ 255; 1.05 / (0.2126 * lin(rgb[1]) + 0.7152 * lin(rgb[2]) + 0.0722 * lin(rgb[3]) + 0.05))
	sources = Dict(:okabe_ito => :okabe_ito, :tol_bright => :tol_bright, :tol_vibrant => :tol_vibrant,
		:tol_muted => :tol_muted, :tol_high_contrast => :tol_highcontrast)
	line_safe = Dict(:okabe_ito => 5, :tol_bright => 4, :tol_vibrant => 4, :tol_muted => 6, :tol_high_contrast => 2)
	for (name, colours) in _C.COLOR_CYCLES
		@test Set(colours) == Set(lighten(c, 0) for c in _C.ColorSchemes.colorschemes[sources[name]].colors)
		k = line_safe[name]
		@test all(>=(3), contrast.(colours[1:k])) && all(<(3), contrast.(colours[(k + 1):end]))
	end
	@test PlotStyle(; colorway = :tol_vibrant).colorway == _C.COLOR_CYCLES[:tol_vibrant]
	@test PlotStyle(; colorway = :tab10).colorway[1] == "#1F77B4"     # a ColorScheme keeps its order
	@test occursin(":tol_high_contrast", _c_msg(() -> PlotStyle(; colorway = :no_such_cycle)))
	# User entries are validated when used.
	_C.COLOR_CYCLES[:c_test] = ["#000000", "0.5"]
	_C.COLORMAPS["CTestIce"] = ["#000033", "#3366cc", "#ffffff"]
	try
		@test PlotStyle(; colorway = :c_test).colorway == ["#000000", "#808080"]
		_C.COLOR_CYCLES[:c_test] = ["#000000", "nope"]
		@test occursin("colorway[2]", _c_msg(() -> PlotStyle(; colorway = :c_test)))
		@test colormap("ctestice") == [(0.0, "#000033"), (0.5, "#3366CC"), (1.0, "#FFFFFF")]
		@test colormap("ctestice_r")[1] == (0.0, "#FFFFFF")
		_C.COLORMAPS["CTestIce"] = ["#000033", "not a colour"]
		@test _c_err(() -> colormap("CTestIce")) isa ArgumentError
	finally
		delete!(_C.COLOR_CYCLES, :c_test)
		delete!(_C.COLORMAPS, "CTestIce")
	end
end

@testset "the print properties the COLORMAPS docstring states hold" begin
	# The docstring's table lists every built-in map with its class and
	# whether it is uniform and greyscale-safe, as `_COLORMAP_PRINT_CLASSES`.
	doc = join(string.(only(values(Base.Docs.meta(_C)[Base.Docs.Binding(_C, :COLORMAPS)].docs)).text))
	documented = Dict{String, Any}()
	for row in eachmatch(r"(?m)^\| (\w+) \| `([^`]+)` \| (yes|no)\b[^|]*\| (yes|no)\b[^|]*\|\s*$", doc), name in split(row[2])
		documented[name] = (class = Symbol(row[1]), uniform = row[3] == "yes", greyscale = row[4] == "yes")
	end
	@test documented == _C._COLORMAP_PRINT_CLASSES && Set(keys(documented)) == Set(keys(_C.COLORMAPS))
	# CIELAB L* (D65) of "#RRGGBB", computed here from the sRGB definition.
	lin(u) = u <= 0.04045 ? u / 12.92 : ((u + 0.055) / 1.055)^2.4
	function lstar(hex)
		r, g, b = (lin(parse(Int, hex[i:(i + 1)]; base = 16) / 255) for i in 2:2:6)
		Y = 0.2126r + 0.7152g + 0.0722b
		return Y > 216 / 24389 ? 116cbrt(Y) - 16 : Y * 24389 / 27
	end
	# The largest change of L* against the direction from the first colour to the last.
	function reversal(L)
		up = L[end] >= L[1]
		extreme, worst = L[1], 0.0
		for l in L
			extreme = up ? max(extreme, l) : min(extreme, l)
			worst = max(worst, up ? extreme - l : l - extreme)
		end
		return worst
	end
	for (name, cls) in _C._COLORMAP_PRINT_CLASSES
		L = lstar.(_C.COLORMAPS[name])
		if cls.greyscale
			# L* runs one way across a wide range. The 8-bit colours keep the
			# published data's order up to rounding, which turns four steps of
			# viridis by at most 0.032 L* (cividis has flat steps), far below a
			# visible lightness difference: 0.05 L* is allowed.
			@test reversal(L) <= 0.05 && abs(L[end] - L[1]) >= 50
		else
			# Both ends dark, back to the start or a rainbow: L* turns back by
			# at least 38 L* in every such map.
			@test reversal(L) >= 30
		end
		if cls.uniform
			# Nearly constant L* steps: between 11 evenly spaced samples the
			# largest step is at most twice the smallest (at most 1.9 here).
			steps = abs.(diff(lstar.(colormap_colors(name, 11))))
			@test maximum(steps) <= 2 * minimum(steps)
		end
	end
end

@testset "colour norms: crange, cmid, log, levels" begin
	z = [0.0 1.0; 2.0 3.0]
	f = plot_heatmap(z; crange = (0, 2))
	@test (f.data[1][:zmin], f.data[1][:zmax]) == (0.0, 2.0)
	@test plot_heatmap(z; cmid = 0.3).data[1][:zmid] == 0.3
	# cmid inside an explicit crange: the scale is remapped (two-slope), its
	# middle colour moving to cmid's position; a centred cmid changes nothing.
	two = plot_heatmap(z; crange = (-1, 3), cmid = 0, colorscale = "RdBu")
	@test (two.data[1][:zmin], two.data[1][:zmax]) == (-1.0, 3.0)
	@test Any[0.25, "#F7F7F7"] in _c_scale(two)
	@test _c_scale(two)[1] == Any[0.0, "#67001F"] && _c_scale(two)[end] == Any[1.0, "#053061"]
	@test _c_scale(plot_heatmap(z; crange = (-2, 2), cmid = 0, colorscale = "RdBu")) ==
		_c_scale(plot_heatmap(z; colorscale = "RdBu"))
	# Log norm: log10 values, the raw values for hover, decade colour-bar labels.
	raw = [1e-3 1e2; 1.0 10.0]
	lg = plot_heatmap(raw; colornorm = :log)
	@test lg.data[1][:z] == [-3.0 0.0; 2.0 1.0]
	@test lg.data[1][:customdata] == raw
	@test _c_bar(lg.data[1])[:tickvals] == [-3.0, -2.0, -1.0, 0.0, 1.0, 2.0]
	@test _c_bar(lg.data[1])[:ticktext][[1, 4, 6]] == ["10<sup>−3</sup>", "1", "10<sup>2</sup>"]
	@test _c_bar(plot_heatmap([2.0 8.0]; colornorm = :log).data[1])[:ticktext] == ["2", "5"]
	# An explicit log crange: limits in decades, non-positive values floored.
	clipped = plot_heatmap([1e-3 1e2; 1.0 0.0]; colornorm = :log, crange = (1e-2, 1e2))
	@test (clipped.data[1][:zmin], clipped.data[1][:zmax]) == (-2.0, 2.0) && clipped.data[1][:z][2, 2] == -2.0
	# Levels: one flat colour per interval, ticks at the boundaries.
	lv = plot_heatmap(rand(3, 3); levels = [0, 0.25, 0.5, 0.75, 1.0], colorscale = "viridis")
	@test first.(_c_scale(lv)) == [0.0, 0.25, 0.25, 0.5, 0.5, 0.75, 0.75, 1.0]
	@test last.(_c_scale(lv))[1] == last.(_c_scale(lv))[2]
	@test (lv.data[1][:zmin], lv.data[1][:zmax]) == (0.0, 1.0)
	@test _c_bar(lv.data[1])[:tickvals] == [0.0, 0.25, 0.5, 0.75, 1.0]
	lvlog = plot_heatmap([5.0 50.0]; levels = [1, 10, 100, 1000], colornorm = :log, colorscale = "magma")
	@test _c_bar(lvlog.data[1])[:ticktext] == ["1", "10", "10<sup>2</sup>", "10<sup>3</sup>"]
	# User colour-bar ticks are data values on a log bar.
	for make in (plot_heatmap, plot_contour)
		g = make([10.0^(a + b / 10) for a in 0:3, b in 0:3]; colornorm = :log)
		colorbar!(g; ticks = [1, 10, 100])
		@test _c_bar(g.data[1])[:tickvals] == [0.0, 1.0, 2.0]
		@test _c_bar(g.data[1])[:ticktext] == ["1", "10", "10<sup>2</sup>"]
	end
	for bad in ((crange = (3, 1),), (crange = (-1, 3), cmid = 5), (crange = (-1, 3), cmid = 3), (cmid = NaN,),
			(colornorm = :symlog,), (levels = [1, 0],), (levels = [0.5],), (levels = [0, 1], cmid = 0.5),
			(levels = [0, 1], crange = (0, 1)), (colornorm = :log, cmid = 1), (colornorm = :log, crange = (0, 10)))
		@test _c_err(() -> plot_heatmap(z .+ 1; bad...)) isa ArgumentError
	end
	@test occursin("positive", _c_msg(() -> plot_heatmap([0.0 -1.0]; colornorm = :log)))
end

@testset "colour bars of subplot cells" begin
	sf = subplots(1, 2; sync = false)
	plot_heatmap!(sf, rand(5, 5); row = 1, col = 1)
	plot_heatmap!(sf, 1000 .* rand(5, 5); row = 1, col = 2)
	b1, b2 = _c_bar(sf.plot.data[1]), _c_bar(sf.plot.data[2])
	# Each bar sits right of its own cell and spans its height.
	@test _c_domain(sf, :xaxis)[2] < b1[:x] < _c_domain(sf, :xaxis2)[1]
	@test b2[:x] > _c_domain(sf, :xaxis2)[2]
	@test b1[:len] ≈ 1.0 && b1[:y] ≈ 0.5 && b1[:xanchor] == "left"
	col = subplots(2, 1; sync = false)
	plot_contour!(col, rand(5, 5); row = 1, col = 1)
	plot_heatmap!(col, rand(5, 5); row = 2, col = 1)
	for (k, key) in ((1, :yaxis), (2, :yaxis2))
		d = _c_domain(col, key)
		@test _c_bar(col.plot.data[k])[:y] ≈ (d[1] + d[2]) / 2 && _c_bar(col.plot.data[k])[:len] ≈ d[2] - d[1]
	end
	# Scene cells use the scene domain; traces without a colour scale get no bar.
	scenes = subplots(1, 2; sync = false, specs = [Spec(kind = "scene") Spec(kind = "scene")])
	plot_surface!(scenes, rand(3, 3); row = 1, col = 1)
	@test _c_bar(scenes.plot.data[1])[:x] > _c_sd(_c_sd(_c_layout(scenes)[:scene])[:domain])[:x][2]
	plain = subplots(1, 1; sync = false)
	plot_scatter!(plain, [1.0, 2.0], [1.0, 2.0])
	@test !haskey(plain.plot.data[1].fields, :colorbar)
	# A short bar (wide equal-aspect strip) still shows two labelled ticks.
	xw = collect(range(-12, 126; length = 70)); yw = collect(range(0, 15.8; length = 12))
	zw = [sin(0.12 * a) * cos(0.3 * b) for a in xw, b in yw]
	short = _c_bar(plot_heatmap(xw, yw, zw; equalar = true, width = 700, height = 450).data[1])
	@test length(short[:tickvals]) >= 2 && all(v -> minimum(zw) <= v <= maximum(zw), short[:tickvals])
	# A cell bar is never longer than its fitted plot box nor reaches the next row.
	g = subplots(3, 1; sync = false, width = 700, height = 600)
	plot_pcolormesh!(g, 0:3, 0:2, [0.28 0.08; 1.23 -1.19; -1.11 -0.45]; row = 1, col = 1, equalar = true)
	foreach(r -> plot_scatter!(g, 1:5, [1.0, 3, 2, 5, 4]; row = r, col = 1), 2:3)
	colorbar!(g; row = 1, col = 1, len = 0.5)
	bar, yd = _c_bar(g.plot.data[1]), _c_domain(g, :yaxis)
	@test bar[:len] <= yd[2] - yd[1] + 1e-9 && bar[:y] - bar[:len] / 2 >= _c_domain(g, :yaxis2)[2]
end

@testset "colorbar!" begin
	sf, _ = _c_heatmap_grid(1, 2)
	subplot!(sf, 1, 1)
	@test colorbar!(sf; row = 1, col = 2, title = "Power", title_side = :right) === sf
	@test (sf.current_row, sf.current_col) == (1, 2)
	b2 = _c_bar(sf.plot.data[2])
	@test _c_sd(b2[:title])[:text] == "Power" && _c_sd(b2[:title])[:side] == "right"
	@test !haskey(_c_bar(sf.plot.data[1]), :title)
	colorbar!(sf; row = 1, col = 1, side = :bottom, ticks = [0, 0.5, 1], ticklabels = ["lo", "mid", "hi"],
		thickness = 8, len = 0.3, tickformat = ".1f", exponentformat = "power", outlinewidth = 0)
	b1 = _c_bar(sf.plot.data[1])
	@test b1[:orientation] == "h" && b1[:yanchor] == "top" && b1[:y] < _c_domain(sf, :yaxis)[1]
	@test (b1[:tickmode], b1[:tickvals], b1[:ticktext]) == ("array", [0.0, 0.5, 1.0], ["lo", "mid", "hi"])
	@test (b1[:thickness], b1[:len], b1[:tickformat], b1[:exponentformat], b1[:outlinewidth]) == (8, 0.3, ".1f", "power", 0.0)
	colorbar!(sf; row = 1, col = 1, x = 0.2, y = 0.9)          # x/y place it, settings stay
	b1 = _c_bar(sf.plot.data[1])
	@test (b1[:x], b1[:y], b1[:orientation], b1[:tickvals]) == (0.2, 0.9, "v", [0.0, 0.5, 1.0])
	# A math title is drawn as an annotation beside the bar; a plain one goes back on it.
	math_notes(f) = [a for a in _c_sd.(get(_c_layout(f), :annotations, Any[])) if a[:text] == "\$|E|^2\$"]
	colorbar!(sf; row = 1, col = 2, title = "\$|E|^2\$", title_side = :right)
	@test length(math_notes(sf)) == 1 && !haskey(_c_bar(sf.plot.data[2]), :title)
	colorbar!(sf; row = 1, col = 2, title = "plain")
	@test isempty(math_notes(sf)) && _c_sd(_c_bar(sf.plot.data[2])[:title])[:text] == "plain"
	colorbar!(sf; row = 1, col = 2, thickness = 10)             # no title: kept
	@test _c_sd(_c_bar(sf.plot.data[2])[:title])[:text] == "plain"
	# offset: one ×10^k on the last label.
	p = plot_heatmap(3e-5 .+ 1e-5 .* rand(6, 6))
	@test colorbar!(p; offset = :auto) === nothing
	@test (_c_bar(p.data[1])[:exponentformat], _c_bar(p.data[1])[:showexponent]) == ("power", "last")
	colorbar!(p; offset = :none)
	@test !haskey(_c_bar(p.data[1]), :showexponent)
	# User errors: ArgumentError naming the function, raised before any change.
	before = _c_json(sf)
	for (kw, needle) in (((side = :left,), "`side`"), ((title_side = :left,), "`title_side`"),
			((ticks = [1, 2], ticklabels = ["a"]), "ticklabels"), ((ticks = [1, NaN],), "ticks"),
			((exponentformat = "bogus",), "exponentformat"), ((len = -1,), "len"), ((col = 3,), "`col`"),
			((col = nothing,), "together"), ((coloraxis = :shared,), "no trace uses coloraxis"),
			((offset = :sometimes,), "`offset`"), ((offset = :auto, tickformat = ".1f"), "tickformat"),
			((show = true,), "show"), ((inset = 1,), "inset"))
		msg = _c_msg(() -> colorbar!(sf; merge((row = 1, col = 1), kw)...))
		@test startswith(msg, "colorbar!") && occursin(needle, msg)
	end
	@test _c_json(sf) == before
	@test occursin("omit them", _c_msg(() -> colorbar!(plot_heatmap(rand(3, 3)); row = 1, col = 1)))
	@test occursin("no coloured trace", _c_msg(() -> colorbar!(plot_scatter(1:3, 1:3))))
end

@testset "each bar of a plot area keeps its own math title" begin
	# The first bar of a plot area shown without a title of its own draws its
	# math title as "plotlysupply:colorbar_title:<area>:<side>", any other bar
	# of the area as "...:<area>#<n>:<side>" (n kept in its trace's meta).
	# With one annotation per area, a second math title replaced the first and
	# was drawn at the first bar; the second bar had none.
	xs = collect(range(0, 1; length = 30)); ys = collect(range(0, 1; length = 30))
	U = [sin(4x) * cos(3y) for x in xs, y in ys]
	prefix = "plotlysupply:colorbar_title:"
	titles(f) = Dict(String(a[:name])[(length(prefix) + 1):end] => a
		for a in _c_sd.(get(_c_layout(f), :annotations, Any[])) if startswith(string(get(a, :name, "")), prefix))
	fig = plot_heatmap(xs, ys, U; colorbar_title = "\$|E|\$")
	plot_contour!(fig, xs, ys, U .^ 2; coloring = "lines", colorbar_title = "\$\\phi\$")
	t = titles(fig)
	@test sort!(collect(keys(t))) == ["x#2:top", "x:top"]
	@test t["x:top"][:text] == "\$|E|\$" && t["x:top"][:x] == _c_bar(fig.data[1])[:x]
	@test t["x#2:top"][:text] == "\$\\phi\$" && t["x#2:top"][:x] == _c_bar(fig.data[2])[:x]
	@test _c_bar(fig.data[1])[:x] < _c_bar(fig.data[2])[:x]
	before = _c_json(fig)
	@test !_C._finalize_figure!(fig) && _c_json(fig) == before
	# moved bars take their own titles along
	colorbar!(fig; side = :bottom)
	t = titles(fig)
	@test sort!(collect(keys(t))) == ["x#2:top", "x:top"]
	@test t["x:top"][:y] == _c_bar(fig.data[1])[:y] && t["x#2:top"][:y] == _c_bar(fig.data[2])[:y]
	@test _c_bar(fig.data[1])[:y] != _c_bar(fig.data[2])[:y]
	# the title stays with its bar when another trace goes, and goes with its own
	deletetraces!(fig, 1)
	t = titles(fig)
	@test collect(keys(t)) == ["x#2:top"] && t["x#2:top"][:text] == "\$\\phi\$" && t["x#2:top"][:y] == _c_bar(fig.data[1])[:y]
	# a plain title goes on the bar, and the annotation goes
	colorbar!(fig; title = "phase")
	@test isempty(titles(fig)) && _c_sd(_c_bar(fig.data[1])[:title])[:text] == "phase"
	# a titled contour over an untitled heatmap labels its own bar
	g = plot_heatmap(xs, ys, U)
	plot_contour!(g, xs, ys, U .^ 2; coloring = "lines", colorbar_title = "\$\\phi\$")
	@test collect(keys(titles(g))) == ["x#2:top"] && titles(g)["x#2:top"][:x] == _c_bar(g.data[2])[:x]
	# shared_colorbar! draws one bar with the first title; the bars' own titles go
	shared_colorbar!(fig)
	@test isempty(filter(k -> startswith(k, "x"), collect(keys(titles(fig)))))
	h = plot_heatmap(xs, ys, U; colorbar_title = "\$|E|\$")
	plot_heatmap!(h, xs, ys, 2 .* U; colorbar_title = "\$|H|\$")
	shared_colorbar!(h)
	@test collect(keys(titles(h))) == ["coloraxis:top"] && titles(h)["coloraxis:top"][:text] == "\$|E|\$"
	# a field's tag sits in a meta mapping that keeps the field's kind
	l = plot_heatmap(xs, ys, U; colorbar_title = "\$|E|\$")
	plot_heatmap!(l, xs, ys, 2 .* U; colorbar_title = "\$|H|\$", tight = false)
	@test sort!(collect(keys(titles(l)))) == ["x#2:top", "x:top"]
	@test _C._fin_field_kind(_C._plot_obj(l).data[1]) === :tight && _C._fin_field_kind(_C._plot_obj(l).data[2]) === :loose
	# one bar: the name it always had
	@test collect(keys(titles(plot_heatmap(U; colorbar_title = "\$u\$")))) == ["x:top"]
	# A bar `figsize!` moves takes its title along, and the figure is the one
	# built at that size: the finalize of `figsize!` moved the bar inside the
	# live trace on the fast path, and the call staged in full started from
	# the moved bar, so the title stayed (beside the x tick labels; over the
	# heatmap's bar for the contour's).
	xs2 = collect(1.0:13.0); ys2 = collect(1.0:27.0)
	V = [2 + sin(a) * cos(b / 3) for a in xs2, b in ys2]
	builds = (
		(f -> colorbar!(f; side = :bottom, title = "\$|E|\$ (V/m)", title_side = :right), "x:right", :y, 1),
		(f -> plot_contour!(f, xs2, ys2, V .^ 2; coloring = "lines", colorbar_title = "\$\\phi\$ (rad)"), "x#2:top", :x, 2),
	)
	for (decorate!, name, at, n) in builds
		late = plot_heatmap(xs2, ys2, V; xlabel = "x", ylabel = "y")
		decorate!(late)
		before = _c_json(late)
		figsize!(late, 300, 250)
		@test _c_json(late) != before && titles(late)[name][at] == _c_bar(late.data[n])[at]
		early = plot_heatmap(xs2, ys2, V; xlabel = "x", ylabel = "y")
		figsize!(early, 300, 250)
		decorate!(early)
		# (parsed: the two builds write their keys in different orders)
		@test _C.PlotlyBase.JSON.parse(_c_json(late)) == _C.PlotlyBase.JSON.parse(_c_json(early))
		@test !_C._finalize_figure!(late)
	end
end

@testset "math titles beside a horizontal bar or of a bar placed by the user get room" begin
	# A math title at the end of a horizontal bar is upright: it reaches its
	# text width past the bar, not its height (a :ieee contour's 124 px title
	# was given 24 px of margin and drawn off the page). A bar placed with
	# `x`/`y` is the user's: plotly pushes the margins for the bar but not for
	# its title, which was cut at the page bottom.
	U = [sin(a) * cos(b) for a in range(0, 3; length = 20), b in range(0, 3; length = 20)]
	note(f) = only(a for a in _c_sd.(get(_c_layout(f), :annotations, Any[]))
		if startswith(string(get(a, :name, "")), "plotlysupply:colorbar_title:"))
	margin(f) = _c_sd(_c_layout(f)[:margin])
	font(f) = _C._fin_font_size(_C._plot_obj(f).layout)
	fig = with_style(() -> plot_contour(U), :ieee)
	colorbar!(fig; side = :bottom, title = "\$|E|^2\$ normalised intensity", title_side = :right)
	a = note(fig)
	# (measured in the figure's own style, as the finalizer measures it)
	width = _C._with_figure_style(() -> _C._text_extent(a[:text], font(fig))[1], _C._plot_obj(fig))
	@test a[:x] == 1 && margin(fig)[:r] >= a[:xshift] + width
	before = _c_json(fig)
	@test !_C._finalize_figure!(fig) && _c_json(fig) == before
	g = plot_heatmap(U)
	colorbar!(g; side = :bottom, y = -0.3, title = "\$|E|\$", title_side = :bottom)
	a, m = note(g), margin(g)
	Hp = something(get(_c_layout(g), :height, nothing), 500) - m[:t] - m[:b]
	# the title's top lies -y * Hp - yshift px below the plot area; one row more
	@test m[:b] >= -a[:y] * Hp - a[:yshift] + 1.6 * font(g)
	before = _c_json(g)
	@test !_C._finalize_figure!(g) && _c_json(g) == before
end

@testset "shared_colorbar!" begin
	sf, values = _c_heatmap_grid(1, 3; scale = 5.0)
	@test shared_colorbar!(sf; title = "I", colorscale = "viridis") === sf
	@test all(t -> t.fields[:coloraxis] == "coloraxis" && !haskey(t.fields, :colorbar), sf.plot.data)
	axis = _c_sd(_c_layout(sf)[:coloraxis])
	@test (axis[:cmin], axis[:cmax]) == (minimum(minimum.(values)), maximum(maximum.(values)))
	@test axis[:colorscale] == _c_scale(plot_heatmap(rand(2, 2); colorscale = "viridis"))
	bar = _c_axis_bar(sf)
	@test bar[:x] > _c_domain(sf, :xaxis3)[2] && _c_sd(bar[:title])[:text] == "I"
	# A subset of cells; the others keep their own bars.
	grid, _ = _c_heatmap_grid(2, 2)
	shared_colorbar!(grid; cells = [(1, 1), (1, 2)], crange = [0, 3], side = :bottom, len = 0.5)
	@test [get(t.fields, :coloraxis, nothing) for t in grid.plot.data] == ["coloraxis", "coloraxis", nothing, nothing]
	@test haskey(grid.plot.data[3].fields, :colorbar)
	bar = _c_axis_bar(grid)
	@test bar[:orientation] == "h" && bar[:len] ≈ 0.5
	@test _c_domain(grid, :yaxis3)[2] < bar[:y] < _c_domain(grid, :yaxis)[1]   # between the rows
	# cmid: automatic limits centred on it; crange + cmid: a two-slope scale.
	centred, _ = _c_heatmap_grid(1, 2)
	shared_colorbar!(centred; cmid = 0)
	@test _c_sd(_c_layout(centred)[:coloraxis])[:cmid] == 0.0
	ts, _ = _c_heatmap_grid(1, 2)
	shared_colorbar!(ts; crange = [-1, 3], cmid = 0, colorscale = "RdBu")
	@test Any[0.25, "#F7F7F7"] in _c_sd(_c_layout(ts)[:coloraxis])[:colorscale]
	# Without a scale the traces keep the template's (not plotly's autocolorscale);
	# a scale a trace set wins.
	named = subplots(1, 2; sync = false)
	plot_heatmap!(named, rand(2, 2); row = 1, col = 1, colorscale = "viridis")
	plot_heatmap!(named, rand(2, 2); row = 1, col = 2)
	shared_colorbar!(named)
	@test _c_sd(_c_layout(named)[:coloraxis])[:colorscale] == named.plot.data[1].fields[:colorscale]
	# ticks / ticklabels; the caller's vector is not changed.
	ticks = [2.0, 4.0, 6.0]
	shared_colorbar!(named; ticks = ticks, ticklabels = ["low", "mid", "high"])
	@test _c_axis_bar(named)[:tickvals] == ticks && _c_axis_bar(named)[:ticktext] == ["low", "mid", "high"]
	# Filled contours keep their own scale settings, equal to the shared ones.
	mixed = subplots(1, 2; sync = false)
	plot_heatmap!(mixed, rand(4, 4); row = 1, col = 1)
	plot_contour!(mixed, 2 .+ rand(4, 4); row = 1, col = 2)
	shared_colorbar!(mixed; colorscale = "viridis")
	filled = mixed.plot.data[2].fields
	axis = _c_sd(_c_layout(mixed)[:coloraxis])
	@test !haskey(filled, :coloraxis) && filled[:showscale] == false
	@test (filled[:zmin], filled[:zmax], filled[:colorscale]) == (axis[:cmin], axis[:cmax], axis[:colorscale])
	# A shared bar on a lone contour remains a trace bar and participates
	# in the room solve, including when the contour is in an interior cell.
	contour = subplots(1, 3; sync = false)
	plot_scatter!(contour, 1:3, [2, 1, 3]; row = 1, col = 1)
	plot_contour!(contour, [1.0 3.0; 2.0 4.0]; row = 1, col = 2)
	plot_scatter!(contour, 1:3, [2, 1, 3]; row = 1, col = 3)
	shared_colorbar!(contour)
	bar = _c_sd(_c_bar(contour.plot.data[2]))
	@test _C._fin_bar_owned(bar)
	@test _c_domain(contour, :xaxis2)[2] < bar[:x] < _c_domain(contour, :xaxis3)[1]
	@test _C._finalize_figure!(contour) === false
	# A pcolormesh drawn for 0 .. 5 beside a heatmap of 0 .. 10 is recoloured for 0 .. 10.
	x = collect(range(0, 4; length = 21)); y = collect(range(0, 2; length = 11))
	U = [2.5 * a for a in x, b in y]
	r = range(1, 2; length = 5); th = range(0, pi; length = 9)
	X = [ri * cos(t) for ri in r, t in th]; Y = [ri * sin(t) for ri in r, t in th]
	C = [5.0 * (i - 1) / 3 for i in 1:4, j in 1:8]
	mesh = subplots(1, 2; sync = false)
	plot_heatmap!(mesh, x, y, U; row = 1, col = 1)
	plot_pcolormesh!(mesh, X, Y, C; row = 1, col = 2)
	shared_colorbar!(mesh)
	@test (_c_sd(_c_layout(mesh)[:coloraxis])[:cmin], _c_sd(_c_layout(mesh)[:coloraxis])[:cmax]) == (0.0, 10.0)
	# The Plot form.
	p = plot_heatmap(rand(3, 3))
	plot_heatmap!(p, 2 .+ rand(3, 3))
	@test shared_colorbar!(p; crange = [0, 3]) === nothing
	@test all(t -> t.fields[:coloraxis] == "coloraxis", p.data)
	# Refusals (nothing changes): bad arguments, a log panel beside a linear one,
	# a levels panel beside a continuous one, a mesh whose crange clamps its values.
	check, _ = _c_heatmap_grid(1, 2)
	refused = Any[(check, kw) for kw in ((crange = [1, 0],), (crange = [0, 1], cmid = 1.0), (len = 0,),
		(side = :left,), (colorscale = "no-such-scale",), (coloraxis = "axis",), (cells = [(3, 1)],),
		(cells = Tuple{Int, Int}[],), (ticks = [1.0, NaN],), (row = 1, col = 2), (show = false,))]
	for a in ((colornorm = :log,), (levels = [0, 1, 2, 5, 12],))
		s = subplots(1, 2; sync = false)
		plot_heatmap!(s, x, y, U .+ 1; row = 1, col = 1, a...)
		plot_heatmap!(s, x, y, 2 .* U .+ 1; row = 1, col = 2)
		push!(refused, (s, NamedTuple()))
	end
	clamp = subplots(1, 2; sync = false)
	plot_heatmap!(clamp, x, y, U; row = 1, col = 1)
	plot_pcolormesh!(clamp, X, Y, C; row = 1, col = 2, crange = (1, 4))
	push!(refused, (clamp, NamedTuple()))
	for (fig, kw) in refused
		before = _c_json(fig)
		@test startswith(_c_msg(() -> shared_colorbar!(fig; kw...)), "shared_colorbar!")
		@test _c_json(fig) == before
	end
	@test occursin("no coloured trace", _c_msg(() -> shared_colorbar!(plot_scatter(1:3, 1:3))))
	# The same norm on every panel is accepted.
	both_log = subplots(1, 2; sync = false)
	foreach(c -> plot_heatmap!(both_log, x, y, c .* U .+ 1; row = 1, col = c, colornorm = :log), 1:2)
	shared_colorbar!(both_log)
	@test haskey(_c_layout(both_log), :coloraxis)
end

@testset "colormap keywords are checked" begin
	for (kw, needle) in (((reversed = true,), "unsupported keyword argument(s) `reversed`"), ((n = 2.5,), "`n`"),
			((n = 1,), "`n`"), ((n = typemax(Int128),), "`n`"), ((reverse = 1,), "`reverse`"))
		msg = _c_msg(() -> colormap("viridis"; kw...))
		@test startswith(msg, "colormap: ") && occursin(needle, msg)
	end
	@test length(colormap("viridis"; n = 5, reverse = true)) == 5
end

@testset "shared colour axes over mesh builds" begin
	X = [[0.0, 1, 1, 0], [1.0, 2, 2, 1]]
	Y = [[0.0, 0, 1, 1], [0.0, 0, 1, 1]]
	fills(sf) = [t[:fillcolor] for t in sf.plot.data if get(t.fields, :fill, nothing) == "toself"]
	function build()
		sf = subplots(1, 2; sync = false)
		plot_polygons!(sf, X, Y, [1.0, 2.0]; row = 1, col = 1)
		plot_polygons!(sf, X, Y, [10.0, 20.0]; row = 1, col = 2)
		return sf
	end
	# Carrier builds are recoloured for the shared limits.
	sf = build()
	before = fills(sf)
	shared_colorbar!(sf)
	ca = _c_sd(_c_layout(sf)[:coloraxis])
	@test (ca[:cmin], ca[:cmax]) == (1.0, 20.0)
	@test fills(sf) != before && length(unique(fills(sf))) == 4
	@test _C._finalize_figure!(sf) === false
	sf = build()
	snapshot = _c_json(sf)
	@test startswith(_c_msg(() -> shared_colorbar!(sf; cmid = 5)), "shared_colorbar!: ")
	@test _c_json(sf) == snapshot
	# A log mesh of one decade joins a log colour axis; a linear one does not.
	x = collect(range(0, 4; length = 21)); y = collect(range(0, 2; length = 11))
	r = range(1, 2; length = 5); th = range(0, pi; length = 9)
	MX = [ri * cos(t) for ri in r, t in th]; MY = [ri * sin(t) for ri in r, t in th]
	mesh = [10.0^((i - 1) / 3) for i in 1:4, j in 1:8]
	heat = [10.0^(a / 4) for a in x, b in y]
	for mesh_first in (false, true)
		g = subplots(1, 2; sync = false)
		steps = [() -> plot_heatmap!(g, x, y, heat; row = 1, col = 1, colornorm = :log),
			() -> plot_pcolormesh!(g, MX, MY, mesh; row = 1, col = 2, colornorm = :log)]
		foreach(s -> s(), mesh_first ? reverse(steps) : steps)
		@test shared_colorbar!(g) === g
		@test _C._finalize_figure!(g) === false
	end
	g = subplots(1, 2; sync = false)
	plot_heatmap!(g, x, y, heat; row = 1, col = 1, colornorm = :log)
	plot_pcolormesh!(g, MX, MY, mesh; row = 1, col = 2, crange = (1, 10))
	@test occursin("continuous linear scale", _c_msg(() -> shared_colorbar!(g)))
end

@testset "mesh colour limits include every shared member" begin
	x, y = [1.0, 2, 2, 3], [1.0, 1, 2, 3]
	cell = ([[5.0, 6, 6, 5]], [[0.0, 0, 1, 1]], [12.0])
	axis(p) = _c_sd(_c_layout(p)[:coloraxis])
	limits(p) = (axis(p)[:cmin], axis(p)[:cmax])
	# No bin of this histogram can contain more than four observations.
	# The mesh alone would give 11.5 .. 12.5 and clamp every count.
	p = plot_histogram2d(x, y; coloraxis = :shared)
	before = _c_json(p)
	@test occursin("crange", _c_msg(() -> plot_polygons!(p, cell...; coloraxis = :shared)))
	@test _c_json(p) == before
	plot_polygons!(p, cell...; coloraxis = :shared, crange = (0, 18))
	@test limits(p) == (0, 18)
	# Arrow and streamline colours are sampled from the same bins.
	for (draw!, by) in ((plot_quiver!, :magnitude), (plot_streamlines!, :speed))
		group = plot_histogram2d(x, y; coloraxis = :shared)
		before = _c_json(group)
		grid = (0:2, 0:2, fill(12.0, 3, 3), zeros(3, 3))
		options = by === :speed ? (seeds = [(0.5, 0.5)],) : (;)
		@test occursin("crange", _c_msg(() -> draw!(group, grid...; colorby = by, coloraxis = :shared, options...)))
		@test _c_json(group) == before
		draw!(group, grid...; colorby = by, coloraxis = :shared, crange = (0, 18), options...)
		@test length(group.data) > 1 && limits(group) == (0, 18)
	end
	sf = subplots(1, 2; sync = false)
	plot_histogram2d!(sf, x, y; row = 1, col = 1, coloraxis = :shared)
	before = _c_json(sf)
	@test_throws ArgumentError plot_polygons!(sf, cell...; row = 1, col = 2, coloraxis = :shared, cmid = 10)
	@test _c_json(sf) == before && (sf.current_row, sf.current_col) == (1, 1)
	plot_polygons!(sf, cell...; row = 1, col = 2)
	before = _c_json(sf)
	@test occursin("crange", _c_msg(() -> shared_colorbar!(sf)))
	@test _c_json(sf) == before
	@test shared_colorbar!(sf; crange = (0, 18)) === sf && limits(sf) == (0, 18)
	# An explicit range on the existing axis suffices in both routes.
	for combined in (false, true)
		q = plot_histogram2d(x, y; coloraxis = :shared, crange = (0, 20))
		plot_polygons!(q, cell...; coloraxis = combined ? nothing : :shared)
		combined && shared_colorbar!(q)
		@test limits(q) == (0, 20)
	end
	# A rectilinear mesh is a heatmap. Plotly can still set the range
	# from the actual counts and the mesh values together.
	dynamic = plot_histogram2d(x, y; coloraxis = :shared)
	plot_pcolormesh!(dynamic, 1:3, 1:3, fill(12.0, 2, 2); coloraxis = :shared, cmid = 10)
	@test axis(dynamic)[:cmid] == 10 && !haskey(axis(dynamic), :cmin) && !haskey(axis(dynamic), :cmax)
	@test dynamic.data[end][:type] == "heatmap" && dynamic.data[end][:coloraxis] == "coloraxis"
	# The smallest interval centred on 10 containing 0, 12 and 30 is [-10, 30].
	for first_mid in (false, true)
		f = plot_heatmap([0.0 1.0; 30.0 0.0]; coloraxis = :shared, cmid = first_mid ? 10 : nothing)
		plot_polygons!(f, cell...; coloraxis = :shared, cmid = first_mid ? nothing : 10)
		@test limits(f) == (-10, 30)
	end
end

@testset "Shared axis compares colour mappings independently of ticks" begin
	z = [1.0 10.0; 25.0 100.0]
	log_custom = (colornorm = :log, colorbar_ticks = [1, 100], colorbar_ticklabels = ["small", "large"])
	linear_decades = (colorbar_ticks = [0, 2], colorbar_ticklabels = ["1", "10<sup>2</sup>"])
	levels_custom = (levels = [1, 10, 100], colorbar_ticks = [1, 100])
	function panels(a, b)
		sf = subplots(1, 2; sync = false)
		plot_heatmap!(sf, z; row = 1, col = 1, a...)
		plot_heatmap!(sf, z; row = 1, col = 2, b...)
		return sf
	end
	for (a, b) in ((log_custom, (;)), (levels_custom, (;)),
			((colornorm = :log, levels = [1, 10, 100]), (colornorm = :log, levels = [1, 20, 100])))
		sf = panels(a, b)
		before = _c_json(sf)
		@test_throws ArgumentError shared_colorbar!(sf)
		@test _c_json(sf) == before
	end
	for (a, b) in ((linear_decades, (;)), (log_custom, (colornorm = :log,)),
			(levels_custom, (levels = [1, 10, 100],)))
		sf = panels(a, b)
		@test shared_colorbar!(sf) === sf
		@test haskey(_c_layout(sf), :coloraxis)
	end
end

@testset "constant and huge mesh colour values" begin
	xs = [[0.0, 1.0, 0.5], [1.0, 2.0, 1.5]]; ys = [[0.0, 0.0, 1.0], [0.0, 0.0, 1.0]]
	tx = [0.0, 1.0, 0.0, 1.0]; ty = [0.0, 0.0, 1.0, 1.0]; tri = [1 2 3; 2 4 3]
	carrier(f) = only(t for t in f.data if _C._cbar_is_carrier(t))
	limits(f) = (m = _c_sd(carrier(f).fields[:marker]); (m[:cmin], m[:cmax]))
	fills(f) = Set(t.fields[:fillcolor] for t in f.data if haskey(t.fields, :fillcolor))
	# A constant field gets a bar around its value and one colour.
	for v in (1.0, 1e17, -3e18, 1e300)
		for f in (plot_polygons(xs, ys, [v, v]), plot_tripcolor(tx, ty, tri, fill(v, 4)))
			lo, hi = limits(f)
			@test isfinite(lo) && isfinite(hi) && lo < v < hi
			@test length(fills(f)) == 1
			@test _C._finalize_figure!(f) === false
		end
	end
	# Limits past what plotly.js draws are refused before the figure changes.
	M = floatmax(Float64)
	@test occursin("plot_polygons: the colour limits", _c_msg(() -> plot_polygons(xs, ys, [M, M])))
	@test occursin("plot_tripcolor: the colour limits", _c_msg(() -> plot_tripcolor(tx, ty, tri, [-1e308, 1e308, 0, 0])))
	sf = subplots(1, 1; sync = false)
	before = _c_json(sf)
	@test occursin("plot_polygons!: the colour limits", _c_msg(() -> plot_polygons!(sf, xs, ys, [M, M]; row = 1, col = 1)))
	@test _c_json(sf) == before
	# A huge constant beside other values shares a colour axis.
	for st in (:default, :ieee)
		g = with_style(st) do
			g = subplots(1, 2; sync = false)
			plot_polygons!(g, xs, ys, [1e17, 1e17]; row = 1, col = 1)
			plot_polygons!(g, xs, ys, [1.0, 2.0]; row = 1, col = 2)
			g
		end
		@test with_style(() -> shared_colorbar!(g), st) === g
		@test with_style(() -> _C._finalize_figure!(g), st) === false
		ca = _c_sd(_c_layout(g)[:coloraxis])
		@test ca[:cmin] <= 1.0 && 1e17 <= ca[:cmax]
	end
	# The user's colorbar! ticks on a huge constant cell survive a wider shared bar.
	g = subplots(1, 2; sync = false)
	plot_polygons!(g, xs, ys, [1e17, 1e17]; row = 1, col = 1)
	colorbar!(g; row = 1, col = 1, ticks = [1e17], ticklabels = ["N_D"])
	plot_polygons!(g, xs, ys, [0.0, 2e17]; row = 1, col = 2)
	shared_colorbar!(g)
	bar = _c_sd(_c_sd(_c_layout(g)[:coloraxis])[:colorbar])
	@test bar[:tickvals] == [1e17] && bar[:ticktext] == ["N_D"]
end
