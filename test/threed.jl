using Test, PlotlySupply, Dates

isdefined(@__MODULE__, :_PLOTLYSUPPLY_TESTUTILS) || include("testutils.jl")

# 3-D plotting: the trace constructors and mutators, view!, scene!, 3-D
# annotate!, scene framing and SubplotFigure scene cells.

_t3F(v) = v isa PlotlyBase.PlotlyAttribute ? v.fields : v
_t3lay(fig) = (fig isa SubplotFigure ? fig.plot.layout : fig.layout).fields
_t3sc(fig, key::Symbol = :scene) = _t3F(_t3lay(fig)[key])
_t3ax(fig, a::Symbol, key::Symbol = :scene) = _t3F(_t3sc(fig, key)[a])
_t3cam(fig, key::Symbol = :scene) = _t3F(_t3sc(fig, key)[:camera])
_t3xyz(v) = (f = _t3F(v); Float64[f[:x], f[:y], f[:z]])
_t3title(fig, a::Symbol, key::Symbol = :scene) = _t3F(_t3ax(fig, a, key)[:title])[:text]
_t3line(t) = _t3F(t.fields[:line])
_t3marker(t) = _t3F(t.fields[:marker])
_t3state(fig) = PlotlyBase.JSON.json(fig isa SubplotFigure ? fig.plot : fig; allownan = true)
_t3sf(cols = 2) = subplots(1, cols; sync = false, specs = fill(Spec(kind = "scene"), 1, cols))
_t3center(fig, key = :scene) = (c = _t3cam(fig, key); haskey(c, :center) ? _t3xyz(c[:center]) : zeros(3))
_t3offset(fig, key = :scene) = _t3xyz(_t3cam(fig, key)[:eye]) .- _t3center(fig, key)
_t3dist(fig, key = :scene) = sqrt(sum(abs2, _t3offset(fig, key)))
_t3dir(fig, key = :scene) = _t3offset(fig, key) ./ _t3dist(fig, key)
_t3proj(fig, key = :scene) = _t3F(_t3F(_t3cam(fig, key))[:projection])[:type]
_t3resolved(name) = PlotlySupply._resolve_colorscale(name; who = "test").scale
_t3sph(elev, azim) = [cosd(elev) * cosd(azim), cosd(elev) * sind(azim), sind(elev)]
# `f()` throws an ArgumentError whose message contains `needle`.
_t3throws(f, needle) = try
	f(); false
catch e
	e isa ArgumentError && occursin(needle, e.msg)
end
# A failing call throws ArgumentError and leaves `fig` as it was.
_t3atomic(fig, f) = (before = _t3state(fig); ok = try f(); false catch e; e isa ArgumentError end; ok && _t3state(fig) == before)
# No two labels of the scene overlap and nothing lies outside its cell.
_t3clear(fig, key = :scene) = PlotlySupply._s3_drawn_score(fig isa SubplotFigure ? fig.plot : fig, key) == (0, 0.0)

@testset "3-D plotting" begin
	xs, ys = 0.0:1.0:3.0, 0.0:0.5:1.0
	Z = [x + y for x in xs, y in ys]
	g = [0.0, 1.0]
	V = [x + y + z for x in g, y in g, z in g]

	@testset "plot_surface" begin
		f = plot_surface(xs, ys, Z; xlabel = "x", title = "T", zrange = (0, 2), perspective = false)
		t = only(f.data).fields
		@test t[:type] == "surface" && t[:z] == Z
		@test _t3title(f, :xaxis) == "x"
		@test _t3ax(f, :zaxis)[:range] == [0, 2]
		@test _t3proj(f) == "orthographic"
		g2 = plot_surface(Z)
		plot_surface!(g2, Z; perspective = false)
		@test _t3proj(g2) == "orthographic"
		# Uniform colour, opacity, flat lighting and edges along the grid lines.
		u = plot_surface(xs, ys, Z; color = "steelblue", opacity = 0.6, lighting = :flat, edges = true,
			edgecolor = "white", edgewidth = 2).data[1].fields
		@test u[:colorscale] == [[0, "steelblue"], [1, "steelblue"]] && u[:showscale] === false
		@test u[:opacity] == 0.6
		@test _t3F(u[:lighting])[:diffuse] == 0.0
		cx, cy = _t3F(_t3F(u[:contours])[:x]), _t3F(_t3F(u[:contours])[:y])
		@test cx[:show] === true && cx[:start] == 0.0 && cx[:size] == 1.0 && cy[:size] == 0.5
		@test cx[:color] == "white" && cx[:width] == 2.0
		# A colour matrix is the surfacecolor; Bool data is sent as numbers.
		C = rand(4, 3)
		@test plot_surface(xs, ys, Z; color = C).data[1].fields[:surfacecolor] == C
		@test !(eltype(plot_surface(trues(2, 2)).data[1].fields[:z]) <: Bool)
		@test !haskey(plot_surface(Z; surfacecolor = Float64[]).data[1].fields, :surfacecolor)
		# Colour range, normalisation, levels and colour axes.
		r = plot_surface(xs, ys, Z; crange = [0, 10], colorscale = "RdBu", colorbar_title = "T").data[1].fields
		@test r[:cmin] == 0.0 && r[:cmax] == 10.0 && haskey(r, :colorbar)
		@test r[:colorscale] == _t3resolved("RdBu")
		@test plot_surface(xs, ys, Z .+ 1; colornorm = :log).data[1].fields[:surfacecolor] ≈ log10.(Z .+ 1)
		k = plot_surface(xs, ys, Z; levels = [0, 1, 2, 4]).data[1].fields
		@test k[:cmin] == 0 && k[:cmax] == 4
		a = plot_surface(xs, ys, Z; coloraxis = "coloraxis2", colorscale = "viridis")
		@test a.data[1].fields[:coloraxis] == "coloraxis2" && !haskey(a.data[1].fields, :colorscale)
		@test haskey(_t3F(_t3lay(a)[:coloraxis2]), :colorscale)
		# shared_coloraxis keeps the colour scale of an earlier surface.
		h = plot_surface(rand(3, 3); colorscale = "Hot")
		plot_surface!(h, rand(3, 3); shared_coloraxis = true)
		@test all(t -> t.fields[:coloraxis] == "coloraxis", h.data)
		@test _t3F(_t3lay(h)[:coloraxis])[:colorscale] == _t3resolved("Hot")
		# ... also when the earlier surface is in another cell of a grid.
		g2 = subplots(2, 1; sync = false, specs = [Spec(kind = "scene"); Spec(kind = "scene")])
		plot_surface!(g2, rand(3, 3); row = 1, col = 1, colorscale = "viridis")
		plot_surface!(g2, rand(3, 3); row = 2, col = 1, shared_coloraxis = true)
		@test _t3F(_t3lay(g2)[:coloraxis])[:colorscale] == _t3resolved("viridis")
		# Curvilinear grids are accepted.
		X = [ρ * cos(θ) for ρ in 1:3, θ in range(0, π; length = 4)]
		Y = [ρ * sin(θ) for ρ in 1:3, θ in range(0, π; length = 4)]
		@test plot_surface(X, Y, X .+ Y).data[1].fields[:x] == X
		# Errors: ArgumentError, and a mutator leaves the figure unchanged.
		for kw in ((color = "steelblue", colorscale = "viridis"), (edges = true, edgewidth = 20),
			(lighting = (shininess = 1,),), (colorscale = "NoSuchMap",), (zrange = [5],), (surfacecolor = :abc,),
			(color = C, surfacecolor = C), (bogus = 1,), (colorbar_title_side = :left,), (zrange = ("a", "b"),))
			@test_throws ArgumentError plot_surface(xs, ys, Z; kw...)
		end
		@test_throws ArgumentError plot_surface([0.0, 1, 3, 4], ys, Z; edges = true)   # non-uniform grid
		@test_throws ArgumentError plot_surface(X, Y, X .+ Y; edges = true)
		@test_throws ArgumentError plot_surface(xs, [0.0, 1.0], Z)
		@test_throws ArgumentError plot_surface(rand(2, 2, 2))
		@test_throws ArgumentError plot_surface(fill(1.0 + 1im, 2, 2))
		@test _t3atomic(h, () -> plot_surface!(h, Z; surfacecolor = "abc"))
		@test _t3atomic(h, () -> plot_surface!(h, Z; show = true))
	end

	@testset "TeX in scene labels, titles, legends and text" begin
		f = plot_surface(rand(3, 3); xlabel = "\$x_1\$", ylabel = L"\mathbf{b}", zlabel = "\$\\lambda^2\$", title = L"\alpha")
		# Scene axis titles are WebGL text: TeX becomes HTML/Unicode.
		@test _t3title(f, :xaxis) == "x<sub>1</sub>"
		@test _t3title(f, :yaxis) == "<b>b</b>"
		@test _t3title(f, :zaxis) == "λ<sup>2</sup>"
		@test _t3F(_t3lay(f)[:title])[:text] == "\$\\alpha\$"   # the figure title keeps MathJax
		for (tex, shown) in ("Energy \$E_{k}\$ (J)" => "Energy E<sub>k</sub> (J)", "\$\\frac{a}{b}\$" => "a/b",
			"\$\\sqrt{x}\$" => "√x", "price \\\$5" => "price \$5", "two\nlines" => "two<br>lines")
			scene!(f; xlabel = tex)
			@test _t3title(f, :xaxis) == shown
		end
		@test_throws ArgumentError scene!(f; xlabel = "\$x")
		sc = plot_scatter3d(1:2, 1:2, 1:2; legend = L"\beta", text = [L"\gamma", "plain"])
		@test sc.data[1].fields[:name] == "\$\\beta\$"                # legend: MathJax
		@test sc.data[1].fields[:text] == ["γ", "plain"]              # point text: Unicode
		@test sc.data[1].fields[:name] == plot_scatter(1:2, 1:2; legend = L"\beta").data[1].fields[:name]
		@test_throws ArgumentError plot_scatter3d(1:2, 1:2, 1:2; legend = "cost \$5")
	end

	@testset "plot_scatter3d" begin
		# Per-series style vectors: extra entries ignored, missing ones default.
		opts = (mode = ["markers", "lines", "lines+markers"], color = ["red", "blue", "green"],
			legend = ["first", "second", "third"], marker_size = [5, 6, 7], marker_symbol = ["circle", "diamond", "square"],
			linewidth = [1, 2, 3], showlegend = [true, false, true])
		m = plot_scatter3d([1:3, 4:6], [1:3, 4:6], [1:3, 4:6]; opts...)
		@test length(m.data) == 2
		@test [t.fields[:mode] for t in m.data] == ["markers", "lines"]
		@test [_t3line(t)[:color] for t in m.data] == ["red", "blue"]
		@test [t.fields[:name] for t in m.data] == ["first", "second"]
		@test _t3marker(m.data[1])[:size] == 5 && _t3marker(m.data[1])[:symbol] == "circle"
		@test _t3line(m.data[2])[:width] == 2 && m.data[2].fields[:showlegend] === false
		mm = plot_scatter3d(1:3, 1:3, 1:3)
		@test plot_scatter3d!(mm, [1:3, 4:6], [1:3, 4:6], [1:3, 4:6]; opts...) === nothing
		@test _t3state(Plot(mm.data[2:3])) == _t3state(Plot(m.data))   # mutator styles like the constructor
		short = plot_scatter3d([1:3, 4:6], [1:3, 4:6], [1:3, 4:6]; legend = ["first"])
		@test short.data[2].fields[:showlegend] === false              # an unnamed series is not in the legend
		# A Vector{Any} of series is multi-series; mode "" means lines.
		@test length(plot_scatter3d(1:3, 1:3, Any[[1.0, 2, 3], [3.0, 2, 1]]).data) == 2
		@test plot_scatter3d([[1, 2], [1, 2]], [[1, 2], [1, 2]], [[1, 2], [2, 1]]; mode = ["", "markers"]).data[1].fields[:mode] == "lines"
		@test _t3line(plot_scatter3d(1:3, 1:3, 1:3; dash = "dash").data[1])[:dash] == "dash"
		# Text, marker and line colours.
		t = plot_scatter3d(1:3, 1:3, 1:3; mode = "markers", text = ["a", "b", "c"], textposition = "top center",
			textsize = 14, marker_color = :red, color = :blue).data[1]
		@test t.fields[:mode] == "markers+text" && t.fields[:textposition] == "top center"
		@test _t3F(t.fields[:textfont])[:size] == 14
		@test _t3marker(t)[:color] == "red" && _t3line(t)[:color] == "blue"
		# Opacity is pre-blended over the scene background (WebGL lines have no alpha).
		o = plot_scatter3d(1:3, 1:3, 1:3; color = "black", opacity = 0.35).data[1]
		@test _t3line(o)[:color] == "#A6A6A6" && !haskey(o.fields, :opacity)
		@test _t3line(plot_scatter3d(g, g, g; color = "rgba(0,0,255,0.5)").data[1])[:color] == "#8080FF"
		@test _t3line(plot_scatter3d(g, g, g; color = "0.35").data[1])[:color] == "#595959"   # matplotlib grey level
		@test _t3line(plot_scatter3d(g, g, g; color = PlotlySupply.Colors.RGB(1, 0, 0)).data[1])[:color] == "#FF0000"
		# Marker symbols (matplotlib codes), hollow markers and edges.
		mk(; kw...) = _t3marker(plot_scatter3d(g, g, g; mode = "markers", kw...).data[1])
		for (code, symbol) in ("o" => "circle", "s" => "square", "D" => "diamond", "+" => "cross", "x" => "x")
			@test mk(marker_symbol = code)[:symbol] == symbol
		end
		hollow = mk(marker_color = "none", marker_symbol = "s")
		@test hollow[:symbol] == "square-open" && !haskey(hollow, :line)
		white = mk(marker_color = "white", color = "blue")
		@test white[:color] == "white" && _t3F(white[:line])[:color] == "blue"   # a white face keeps an outline
		@test _t3F(mk(marker_line_color = "red", marker_line_width = 3)[:line]) == Dict(:color => "red", :width => 3.0)
		# markevery: a line trace plus a marked trace of every n-th point.
		x5 = collect(1.0:5)
		line, marked = plot_scatter3d(x5, x5, x5; mode = "lines", markevery = 2, color = "red", legend = "s").data
		@test line.fields[:mode] == "lines" && line.fields[:showlegend] === false
		@test marked.fields[:mode] == "lines+markers" && marked.fields[:name] == "s"
		@test isequal(marked.fields[:x], [1.0, nothing, 3.0, nothing, 5.0, nothing])
		@test plot_scatter3d(x5, x5, x5; mode = "markers", markevery = [1, 3]).data[1].fields[:x] == [1.0, 3.0]
		# Bool coordinates are sent as numbers.
		b = plot_scatter3d([true, false, true], [1, 2, 3], [1, 2, 3]).data[1].fields[:x]
		@test b == [1, 0, 1] && !(eltype(b) <: Bool)
		for kw in ((text = ["a"],), (textposition = "top",), (opacity = 2,), (marker_symbol = "triangle-up",),
			(color = "notacolour",), (color = 3.5,), (linewidth = -1,), (dash = "dashed",), (mode = "line",),
			(marker_line_width = -1,), (markevery = 0,), (zrange = [1],), (xrange = [1, 2, 3],))
			@test_throws ArgumentError plot_scatter3d(1:3, 1:3, 1:3; kw...)
		end
		@test_throws ArgumentError plot_scatter3d(1:3, 1:2, 1:3)
		@test_throws ArgumentError plot_scatter3d(1:3, 1:3, [1.0im, 2, 3])
		@test _t3throws(() -> plot_scatter3d(Day.(1:3), 1:3, 1:3), "plot_scatter3d: `x` holds Day")
		@test _t3throws(() -> plot_scatter3d(1:3, 1:3, Any[1.0, 2.0im, 3.0]), "plot_scatter3d: `z` holds complex")
		@test _t3throws(() -> plot_surface(reshape(Any[1.0, 2.0, 3.0, 4.0im], 2, 2)), "holds complex")
		@test _t3atomic(mm, () -> plot_scatter3d!(mm, [1:3, 4:6], [1:3, 4:6], [1:3, Any[4.0, Time(5), 6.0]]))
		dates = [Date(2020, 1, k) for k in 1:3]
		@test only(plot_scatter3d(dates, 1:3, 1:3).data).fields[:x] === dates
		@test _t3throws(() -> plot_scatter3d([1.0 2 3]', [1.0 2 3]', [1.0 2 3]'), "plot_scatter3d: ")   # not a MethodError
		@test _t3atomic(mm, () -> plot_scatter3d!(mm, 1:3, 1:3, 1:3; zrange = [1]))
		@test _t3throws(() -> plot_scatter3d!(mm, 1:2, 1:2, 1:2; show = true), "plot_scatter3d!: `show` is a constructor keyword")
	end

	@testset "plot_quiver3d" begin
		X = repeat([-1.0, 0, 1], 9); Y = repeat(repeat([-1.0, 0, 1]; inner = 3), 3); Zc = repeat([-1.0, 0, 1]; inner = 9)
		U, W = -Y, fill(0.3, 27)
		# Cones are sized relative to the vectors whatever their magnitude.
		for s in (1e-4, 1e3)
			c = plot_quiver3d(X, Y, Zc, s .* U, s .* X, s .* W).data[1].fields
			@test c[:type] == "cone" && c[:sizemode] == "scaled" && c[:sizeref] == 1
		end
		c = plot_quiver3d(X, Y, Zc, U, X, W; sizemode = "absolute", sizeref = 2, anchor = :tip).data[1].fields
		@test (c[:sizemode], c[:sizeref], c[:anchor]) == ("absolute", 2, "tip")
		@test plot_quiver3d([0.0], [0.0], [0.0], [1.0], [0.0], [0.0]).data[1].fields[:anchor] == "cm"
		# Non-finite vectors or origins are skipped with a warning.
		q = @test_logs (:warn, r"skipped 1") plot_quiver3d([0.0, 2.0], [0.0, 0.0], [0.0, 0.0], [1.0, NaN], [0.0, 0.0], [0.0, 0.0])
		@test collect(q.data[1].fields[:x]) == [0.0]
		# style = :arrow: line shafts plus cone heads at the tips; zero vectors skipped.
		shaft, heads = plot_quiver3d([0.0, 1.0, 5.0], [0.0, 0.0, 5.0], [0.0, 0.0, 5.0], [2.0, 0.0, 0.0], [0.0, 0.0, 0.0],
			[0.0, 4.0, 0.0]; style = :arrow, color = "red", headsize = 0.25, linewidth = 3, legend = "F").data
		@test shaft.fields[:x] == [0.0, 1.5, nothing, 1.0, 1.0, nothing]
		@test _t3line(shaft) == Dict(:color => "red", :width => 3.0) && shaft.fields[:name] == "F"
		@test heads.fields[:type] == "cone" && heads.fields[:x] == [2.0, 1.0] && heads.fields[:anchor] == "tip"
		@test heads.fields[:colorscale] == [[0, "red"], [1, "red"]] && heads.fields[:showlegend] === false
		@test _t3line(plot_quiver3d([0.0], [0.0], [0.0], [1.0], [0.0], [0.0]; style = :arrow, color = "rgba(0,128,0,0.5)").data[1])[:color] == "#80C080"
		# A uniform colour wins over a colour scale, with a warning.
		args = ([0.0, 1.0], [0.0, 1.0], [0.0, 1.0], [1.0, 2.0], [0.0, 0.0], [0.0, 0.0])
		u = @test_logs (:warn, r"`colorscale` is ignored") plot_quiver3d(args...; color = "red", colorscale = "Viridis")
		@test u.data[1].fields[:colorscale] == [[0, "red"], [1, "red"]] && u.data[1].fields[:showscale] === false
		# The cone colour range is the range of the vector norms.
		n = plot_quiver3d([0.0, 1], [0.0, 1], [0.0, 1], [3.0, 0], [4.0, 0], [0.0, 1])
		@test PlotlySupply._cbar_slot_range(n.data[1], PlotlySupply._cbar_slot(n.data[1], 1)) == (1.0, 5.0)
		one = ([0.0], [0.0], [0.0], [1.0], [0.0], [0.0])
		for kw in ((sizeref = -1,), (sizeref = NaN,), (sizemode = "bogus",), (anchor = "base",), (headsize = 0.3,),
			(style = :quiver,), (style = :arrow, headsize = 1), (style = :arrow, sizeref = 2), (colornorm = :log,),
			(color = "red", crange = [0, 1]), (color = 3.5,), (yrange = [NaN, 1],))
			@test_throws ArgumentError plot_quiver3d(one...; kw...)
		end
		@test_throws ArgumentError plot_quiver3d(1:5, 1:5, 1:5, [1.0, 2.0], [1.0, 2.0, 3.0], [1.0])
		@test_throws ArgumentError plot_quiver3d([0.0], [0.0], [0.0], Any["bad"], [0.0], [0.0])
		f = plot_scatter3d(1:2, 1:2, 1:2)
		@test _t3atomic(f, () -> plot_quiver3d!(f, one...; sizeref = NaN))
	end

	@testset "plot_mesh3d" begin
		x, y, z = [0.0, 1, 0, 0], [0.0, 0, 1, 0], [0.0, 0, 0, 1]
		tri = (i = [0, 0, 0, 1], j = [1, 1, 2, 2], k = [2, 3, 3, 3])
		# One intensity per face (4 faces, 5 vertices) colours the faces.
		@test plot_mesh3d([x; 2.0], [y; 2.0], [z; 2.0]; tri..., intensity = [1.0, 2, 3, 4]).data[1].fields[:intensitymode] == "cell"
		h = plot_mesh3d(x, y, z; tri..., facecolor = ["red", "green", "blue", "gold"], edges = true,
			edgecolor = "white", edgewidth = 2, lighting = :flat)
		@test h.data[1].fields[:facecolor] == ["red", "green", "blue", "gold"] && h.data[1].fields[:flatshading] === true
		@test _t3line(h.data[2]) == Dict(:color => "white", :width => 2.0)
		@test count(isnothing, h.data[2].fields[:x]) == 6   # a tetrahedron has 6 edges
		@test plot_mesh3d(x, y, z; tri..., intensity = [1.0, 10, 100, 1000], colornorm = :log).data[1].fields[:intensity] ≈ 0:3
		@test plot_mesh3d([true, false, false], [false, true, false], [false, false, true]).data[1].fields[:x] == [1, 0, 0]
		for kw in ((facecolor = ["red"],), (intensity = [1.0, 2.0],), (intensity = [1.0, 2, 3, 4], color = "red"),
			(edgecolor = "nope",), (colorbar_title_side = 1,))
			@test_throws ArgumentError plot_mesh3d(x, y, z; tri..., kw...)
		end
		@test_throws ArgumentError plot_mesh3d(x, y, z; colorscale = "viridis")   # no intensity to colour
		@test_throws ArgumentError plot_mesh3d(x, y, z; edges = true)             # no faces
		@test _t3throws(() -> plot_mesh3d(x, y, z; i = [0], j = [1], k = [7]), "plot_mesh3d: ")
	end

	@testset "plot_isosurface, plot_volume, plot_streamtube" begin
		r = range(-1, 1; length = 4)
		X = [a for a in r, b in r, c in r]; Y = [b for a in r, b in r, c in r]; Zg = [c for a in r, b in r, c in r]
		Vg = X .^ 2 .+ Y .^ 2 .+ Zg .^ 2
		# 3-D arrays (and axis vectors) are flattened to plotly's point lists.
		for f in (plot_isosurface, plot_volume)
			t = only(f(X, Y, Zg, Vg).data).fields
			@test collect(t[:x]) == vec(X) && collect(t[:value]) == vec(Vg)
		end
		t = only(plot_isosurface(collect(r), collect(r), collect(r), Vg).data).fields
		@test collect(t[:y]) == vec(Y) && collect(t[:z]) == vec(Zg)
		# The colour keywords work on every coloured 3-D trace.
		for t in (plot_isosurface(g, g, g, V; colorscale = "viridis", crange = [0, 2], colorbar_title = "|v|").data[1],
			plot_volume(g, g, g, V; colorscale = "viridis", crange = [0, 2], colorbar_title = "|v|").data[1],
			plot_streamtube(g, g, g, V, V, V; colorscale = "viridis", crange = [0, 2], colorbar_title = "|v|").data[1],
			plot_quiver3d([0.0, 1], [0.0, 1], [0.0, 1], [1.0, 1], [0.0, 1], [0.0, 1]; colorscale = "viridis",
				crange = [0, 2], colorbar_title = "|v|").data[1])
			@test t.fields[:colorscale] == _t3resolved("viridis")
			@test t.fields[:cmin] == 0.0 && t.fields[:cmax] == 2.0
			@test haskey(_t3F(t.fields[:colorbar]), :title)
		end
		@test_throws ArgumentError plot_isosurface(X, Y, Zg, Vg[:, :, 1:2])
		@test_throws ArgumentError plot_isosurface(g, g, g, V; colornorm = :log)
		@test_throws ArgumentError plot_isosurface(g, g, g, V; caps = 1)
		@test_throws ArgumentError plot_isosurface([0.0, 1], [0.0, 1], [0.0, 1], [1.0im, 2])
		for kw in ((coloraxis = "axis2",), (isomin = 2, isomax = 1), (surface_count = -1,))
			@test_throws ArgumentError plot_volume(g, g, g, V; kw...)
		end
	end

	@testset "colorbar titles on 3-D traces" begin
		for side in (:top, :right, :bottom)
			plain = plot_surface(xs, ys, Z; colorbar_title = "plain", colorbar_title_side = side)
			title = _t3F(_t3F(plain.data[1].fields[:colorbar])[:title])
			@test title[:text] == "plain" && title[:side] == String(side)
			# plotly.js cannot typeset colorbar titles: TeX becomes an annotation by the bar.
			math = plot_surface(xs, ys, Z; colorbar_title = raw"$\phi$ (V)", colorbar_title_side = side)
			ann = only(_t3F(a) for a in _t3lay(math)[:annotations])
			@test ann[:text] == "\$\\phi\\text{ (V)}\$"
			@test !haskey(_t3F(math.data[1].fields[:colorbar]), :title)
		end
		@test _t3F(only(_t3lay(plot_surface(Z; colorbar_title = L"\phi", colorbar_title_side = :right))[:annotations]))[:textangle] == -90
		# On a shared colour axis a later plain title replaces the annotation.
		s = plot_surface(xs, ys, Z; coloraxis = :shared, colorbar_title = raw"$T$")
		plot_surface!(s, xs, ys, Z .+ 1; coloraxis = :shared, colorbar_title = "T plain")
		@test isempty(get(_t3lay(s), :annotations, []))
		@test _t3F(_t3F(_t3F(_t3lay(s)[:coloraxis])[:colorbar])[:title])[:text] == "T plain"
		# The room for the title is made at construction.
		@test _t3F(plot_surface(Z; colorbar_title = "\$T\$", colorbar_title_side = :right).layout.fields[:margin])[:r] > 50
	end

	@testset "plot_polygons3d" begin
		x = [0.0, 1, 1, 0, 0, 1, 1, 0]; y = [0.0, 0, 1, 1, 0, 0, 1, 1]; z = [0.0, 0, 0, 0, 1, 1, 1, 1]
		faces = [1 2 3 4; 5 6 7 8; 1 2 6 5; 2 3 7 6; 3 4 8 7; 4 1 5 8]
		mesh, edges = plot_polygons3d(x, y, z, faces, collect(1.0:6.0); colorscale = "viridis").data
		@test mesh.fields[:type] == "mesh3d" && length(mesh.fields[:i]) == 12   # two triangles per quad
		@test mesh.fields[:intensitymode] == "cell" && mesh.fields[:intensity] == repeat(1.0:6.0; inner = 2)
		@test mesh.fields[:flatshading] === true
		@test count(isnothing, edges.fields[:x]) == 12   # boundary edges only, each once: a cube has 12
		square(z0) = [0.0 0 z0; 1 0 z0; 1 1 z0; 0 1 z0]
		p = plot_polygons3d([square(0.0), [0.0 0 0; 1 0 0; 0.5 0.5 -1.0]], [1.0, NaN])
		@test length(p.data[1].fields[:x]) == 5 && length(p.data[1].fields[:i]) == 2   # shared vertices; NaN face unfilled
		h = plot_polygons3d([square(0.0)]; color = :orange, edgecolor = "")
		@test length(h.data) == 1 && h.data[1].fields[:color] == "orange"
		k = plot_polygons3d([square(0.0)])
		plot_polygons3d!(k, [square(1.0)], [3.0]; colorscale = "plasma", crange = [0, 5])
		@test length(k.data) == 4 && k.data[3].fields[:cmin] == 0.0 && k.data[3].fields[:cmax] == 5.0
		@test _t3line(only(t for t in plot_polygons3d([square(0.0)]; edgecolor = "#FF000080").data if t.fields[:type] == "scatter3d"))[:color] == "#FF7F7F"
		@test_throws ArgumentError plot_polygons3d([square(0.0)]; colorscale = "viridis")
		@test_throws ArgumentError plot_polygons3d([square(0.0)], [1.0, 2.0])
		@test_throws ArgumentError plot_polygons3d([square(0.0)], [1.0]; color = "red")
		@test_throws ArgumentError plot_polygons3d(x, y, z, [1 2 9])
		@test_throws ArgumentError plot_polygons3d([[0.0 0 0; 1 1 1]])
		@test _t3atomic(k, () -> plot_polygons3d!(k, [square(2.0)]; opacity = 2))
	end

	@testset "plot_wireframe" begin
		wx, wy, WZ = [0.0, 1.0, 2.0], [0.0, 1.0], [0.0 1.0; 2.0 3.0; 4.0 5.0]
		t = plot_wireframe(wx, wy, WZ).data[1].fields
		@test t[:type] == "scatter3d" && t[:mode] == "lines" && _t3F(t[:line])[:color] == "black"
		# 3 lines of constant x (2 points + gap) and 2 of constant y (3 points + gap).
		@test length(t[:x]) == 3 * 3 + 2 * 4
		@test t[:x][1:3] == [0.0, 0.0, nothing] && t[:z][10:12] == [0.0, 2.0, 4.0]
		@test length(plot_wireframe(wx, wy, WZ; rstride = 0, cstride = 1).data[1].fields[:x]) == 2 * 4
		@test count(isnothing, plot_wireframe(0:9, 0:9, rand(10, 10); rstride = 4, cstride = 4).data[1].fields[:x]) == 8
		# A ghost line over a surface: opacity blended over the scene background.
		ghost = plot_surface(WZ)
		plot_wireframe!(ghost, wx, wy, WZ; opacity = 0.35)
		@test _t3line(ghost.data[end])[:color] == "#A6A6A6"
		@test isempty(plot_wireframe(Float64[], Float64[], zeros(0, 0)).data[1].fields[:x])   # an empty grid draws nothing
		for kw in ((rstride = 0, cstride = 0), (rstride = -1,), (opacity = 1.5,), (dash = "dotted",))
			@test_throws ArgumentError plot_wireframe(wx, wy, WZ; kw...)
		end
		@test_throws ArgumentError plot_wireframe(wx, wy, Any[0 1; 2 "x"; 4 5])
		@test_throws ArgumentError plot_wireframe([0.0, 1.0], wy, WZ)
	end

	@testset "plot_segments3d" begin
		t = plot_segments3d([0.0, 1.0], [0.0, 0.0], [0.0, 0.0], [0.0, 1.0], [1.0, 1.0], [0.0, 0.0]; dash = "dash", linewidth = 2).data[1].fields
		@test t[:x] == [0.0, 0.0, nothing, 1.0, 1.0, nothing] && t[:y] == [0.0, 1.0, nothing, 0.0, 1.0, nothing]
		@test _t3F(t[:line]) == Dict(:color => "#999999", :width => 2.0, :dash => "dash")
		e = plot_segments3d([0.0, 1.0, 1.0], [0.0, 0.0, 1.0], [0.0, 0.0, 0.0], [1 2; 2 3])   # vertex + edge list
		@test e.data[1].fields[:x] == [0.0, 1.0, nothing, 1.0, 1.0, nothing]
		plot_segments3d!(e, [0.0], [0.0], [0.0], [0.0], [0.0], [1.0]; color = "rgba(255,0,0,0.5)", legend = "z")
		@test _t3line(e.data[end])[:color] == "#FF8080"
		@test e.data[end].fields[:name] == "z" && e.data[end].fields[:showlegend] === true
		# Blending uses the figure background.
		dark = plot_scatter3d([1.0, 2], [1.0, 2], [1.0, 2])
		relayout!(dark; paper_bgcolor = "black")
		plot_segments3d!(dark, [0.0], [0.0], [0.0], [1.0], [1.0], [1.0]; color = "rgba(255,255,255,0.5)")
		@test _t3line(dark.data[end])[:color] == "#808080"
		@test_throws ArgumentError plot_segments3d([0.0], [0.0], [0.0], [1.0, 2.0], [0.0], [0.0])
		@test_throws ArgumentError plot_segments3d([0.0, 1.0], [0.0, 1.0], [0.0, 1.0], [1 3])
		@test_throws ArgumentError plot_segments3d([0.0], [0.0], [0.0], [1.0], [1.0], [1.0]; color = "rgba(1,2)")
	end

	@testset "the plot style on 3-D lines and markers" begin
		st = with_style(:default; linewidth = 4, marker_size = 7, cycle = :dash_marker) do
			q = plot_scatter3d(1:3, 1:3, 1:3)
			plot_scatter3d!(q, 1:3, 1:3, 3:-1:1)
			plot_scatter3d!(q, 1:3, 1:3, 3:-1:1; mode = "lines")
			plot_wireframe!(q, [0.0, 1.0], [0.0, 1.0], zeros(2, 2))
			plot_segments3d!(q, [0.0], [0.0], [0.0], [1.0], [1.0], [1.0]; linewidth = 2)
			q
		end
		@test st.data[1].fields[:mode] == "lines+markers"
		@test (_t3line(st.data[1])[:dash], _t3line(st.data[1])[:width], _t3marker(st.data[1])[:size]) == ("solid", 4, 7)
		@test (_t3line(st.data[2])[:dash], _t3marker(st.data[2])[:symbol]) == ("dash", "square")
		@test st.data[3].fields[:mode] == "lines"                                  # an explicit mode is kept
		@test _t3line(st.data[4])[:width] == 4 && !haskey(_t3line(st.data[4]), :dash) # wireframe: width, no dash
		@test _t3line(st.data[5])[:width] == 2                                     # an explicit width is kept
		# Without a style: plotly's own scatter3d width.
		@test !haskey(_t3line(plot_scatter3d(1:3, 1:3, 1:3).data[1]), :width)
		# Colorbars take the style's fonts and outline.
		with_style(PlotStyle(; tick_fontsize = 9, label_fontsize = 11, axis_linewidth = 1.5)) do
			bar = _t3F(plot_surface(xs, ys, Z; colorbar_title = "c").data[1].fields[:colorbar])
			@test _t3F(bar[:tickfont])[:size] == 9 && _t3F(_t3F(bar[:title])[:font])[:size] == 11 && bar[:outlinewidth] == 1.5
			# gl3d draws scene tick text tickfont.size^2/12 px large: 9 px is written as sqrt(12 * 9).
			s = plot_surface(xs, ys, Z; xlabel = "x")
			@test _t3F(_t3ax(s, :xaxis)[:tickfont])[:size] ≈ sqrt(12 * 9)
			@test _t3F(_t3F(_t3ax(s, :xaxis)[:title])[:font])[:size] == 11
		end
		# A legend first made by an append follows the template.
		f = plot_surface(rand(3, 3))
		relayout!(f; template = PlotlyBase.templates[:plotly_dark])
		plot_scatter3d!(f, [0, 1], [0, 1], [0, 1]; legend = "line")
		@test _t3F(_t3lay(f)[:legend])[:bgcolor] == "rgba(17,17,17,0.72)"
	end

	@testset "view!" begin
		f = plot_scatter3d([0.0, 1.0], [0.0, 1.0], [0.0, 1.0]; aspectmode = "cube")
		@test view!(f; elev = 30, azim = -60, distance = 2) === nothing
		@test _t3xyz(_t3cam(f)[:eye]) ≈ 2 .* _t3sph(30, -60)
		@test _t3xyz(_t3cam(f)[:up]) == [0.0, 0.0, 1.0]
		view!(f; elev = 0, azim = 0, distance = 3)
		@test _t3xyz(_t3cam(f)[:eye]) ≈ [3.0, 0.0, 0.0]
		view!(f; elev = 90, azim = -90, distance = 2)   # looking down: +y up on screen
		@test _t3xyz(_t3cam(f)[:up]) ≈ [0.0, 1.0, 0.0] atol = 1e-12
		view!(f; elev = 30, azim = -60, distance = 2, up = :y)   # matplotlib vertical_axis = "y"
		e = 2 .* _t3sph(30, -60)
		@test _t3xyz(_t3cam(f)[:eye]) ≈ [e[2], e[3], e[1]]
		# Automatic distance: the box and its labels fit the viewport; zoom divides it.
		view!(f; elev = 30, azim = -60)
		@test _t3dir(f) ≈ _t3sph(30, -60)
		@test _t3clear(f)
		auto = _t3dist(f)
		view!(f; elev = 30, azim = -60, zoom = 2)
		@test _t3dist(f) ≈ auto / 2 rtol = 1e-6
		relayout!(f; font = attr(size = 20))   # larger labels need more room
		view!(f; elev = 30, azim = -60)
		@test _t3dist(f) > auto
		# Orthographic zoom scales the box; repeats do not compound; zoom 1 undoes it.
		xg, yg = range(-2, 2; length = 21), range(-1, 1; length = 11)
		G = [exp(-x^2 - 4y^2) for x in xg, y in yg]
		fresh = plot_surface(xg, yg, G)
		view!(fresh; elev = 90, azim = -90, projection = "orthographic")
		o = plot_surface(xg, yg, G)
		view!(o; elev = 90, azim = -90, projection = "orthographic", zoom = 2)
		@test _t3proj(o) == "orthographic" && _t3sc(o)[:aspectmode] == "manual"
		ratio = _t3xyz(_t3sc(o)[:aspectratio])
		@test maximum(ratio) ≈ 2
		view!(o; elev = 90, azim = -90, projection = "orthographic", zoom = 2)
		@test _t3xyz(_t3sc(o)[:aspectratio]) ≈ ratio
		view!(o; elev = 90, azim = -90, projection = "orthographic")
		@test _t3sc(o)[:aspectmode] == _t3sc(fresh)[:aspectmode] && !haskey(_t3sc(o), :aspectratio)
		# An axis seen end-on hides its tick labels until a later view.
		v = plot_scatter3d([0.0, 1, 0.5], [0.0, 1, 0.5], [0.0, 1, 0.5])
		view!(v; elev = 90, azim = -90, projection = "orthographic")
		@test _t3ax(v, :zaxis)[:showticklabels] == false && !haskey(_t3ax(v, :xaxis), :showticklabels)
		view!(v; elev = 30, azim = -60)
		@test !haskey(_t3ax(v, :zaxis), :showticklabels)
		# `view = (elev, azim)` on constructors and mutators.
		h = plot_surface(rand(3, 3); view = (10, 20), aspectmode = "cube")
		@test _t3dir(h) ≈ _t3sph(10, 20)
		plot_scatter3d!(h, 1:2, 1:2, 1:2; view = (45, 0))
		@test _t3dir(h) ≈ _t3sph(45, 0) atol = 1e-9
		@test_throws ArgumentError plot_surface(rand(3, 3); view = (10,))
		for kw in ((zoom = 0,), (up = :w,), (elev = NaN,), (distance = -1,), (projection = "fisheye",), (bogus = 1,),
			(row = 1, col = 1), (show = true,))
			@test _t3atomic(f, () -> view!(f; kw...))
		end
		@test_throws ArgumentError view!(plot_scatter(1:2, 1:2))
	end

	@testset "automatic camera and aspect" begin
		f = plot_scatter3d([0.0, 1.0], [0.0, 1.0], [0.0, 1.0]; aspectmode = "cube")
		@test _t3dir(f) ≈ fill(1 / sqrt(3), 3)   # plotly's default direction
		@test _t3clear(f)
		@test !haskey(_t3cam(plot_scatter3d(g, g, g; perspective = false)), :eye)   # orthographic keeps plotly's camera
		# "data" aspect with an explicit range: the drawn spans are pinned as manual
		# ratios (autorange spans pad 1/32 per side), re-derived by later appends.
		d = plot_scatter3d([0.0, 2.0], [0.0, 1.0], [0.0, 1.0]; aspectmode = "data", zrange = (0, 4))
		@test _t3sc(d)[:aspectmode] == "manual"
		@test _t3xyz(_t3sc(d)[:aspectratio]) ≈ [2.125, 1.0625, 4.0] ./ 4
		plot_scatter3d!(d, [0.0, 4.0], [0.0, 1.0], [0.0, 1.0])
		@test _t3xyz(_t3sc(d)[:aspectratio]) ≈ [4.25, 1.0625, 4.0] ./ 4.25
		@test _t3xyz(_t3sc(plot_scatter3d(g, g, g; zrange = (0, 10)))[:aspectratio]) ≈ ones(3)   # "auto": spans over 4:1 give a cube
		@test _t3sc(plot_scatter3d(g, g, g; aspectmode = "cube", zrange = (0, 10)))[:aspectmode] == "cube"
		# A user's aspect ratio and camera are kept by later calls.
		scene!(d; aspectratio = (1, 2, 3))
		relayout!(d; scene_camera_eye = attr(x = 3.0, y = 0.0, z = 0.0))
		plot_scatter3d!(d, [0.0, 8.0], [0.0, 1.0], [0.0, 1.0])
		@test _t3xyz(_t3sc(d)[:aspectratio]) ≈ [1.0, 2.0, 3.0]
		@test _t3xyz(_t3cam(d)[:eye]) ≈ [3.0, 0.0, 0.0]
		c = plot_surface(xs, ys, Z)
		relayout!(c; scene_camera_center = attr(x = 0.1, y = 0.0, z = 0.0))
		plot_scatter3d!(c, g, g, g)
		@test _t3center(c) == [0.1, 0.0, 0.0]
		# A fixed view! distance is kept; an automatic one follows the data.
		k = plot_scatter3d(g, g, g; aspectmode = "data", zrange = (0, 1))
		view!(k; elev = 20, azim = 10, distance = 3)
		plot_scatter3d!(k, [0.0, 5.0], g, g)
		@test _t3dist(k) ≈ 3
		view!(k; elev = 20, azim = 10)
		plot_scatter3d!(k, [0.0, 9.0], g, g)
		@test _t3dir(k) ≈ _t3sph(20, 10) && _t3clear(k)
		# Longer axis titles never bring the camera closer.
		t = plot_surface(xs, ys, Z; xlabel = "x")
		d0 = _t3dist(t)
		xlabel!(t, "A long x axis title")
		@test _t3dist(t) >= d0 * (1 - 2e-4) && _t3clear(t)
		# A small figure crowds plotly's tick count: fewer ticks are written.
		small = plot_scatter3d(g, g, g; aspectmode = "cube", width = 300, height = 220)
		@test all(n -> 2 <= n <= 3, [_t3ax(small, a)[:nticks] for a in (:xaxis, :yaxis, :zaxis)])
		@test !haskey(_t3ax(f, :xaxis), :nticks)
	end

	@testset "a pinned aspect follows the mode that pinned it" begin
		# "auto" with an explicit range is pinned by plotly's "auto" rule, so
		# spans more than 4:1 apart give a cube also when later data make them
		# so, as the same data in one call do.
		a = plot_scatter3d([0.0, 2.0], [0.0, 1.0], [0.0, 1.0]; xrange = (0, 2))
		@test _t3sc(a)[:aspectmode] == "manual" && _t3xyz(_t3sc(a)[:aspectratio]) ≈ [2.0, 1.0625, 1.0625] ./ 2
		plot_scatter3d!(a, [0.0, 1.0], [0.0, 30.0], [0.0, 0.0])
		one_call = plot_scatter3d([0.0, 2.0, 0.0, 1.0], [0.0, 1.0, 0.0, 30.0], [0.0, 1.0, 0.0, 0.0]; xrange = (0, 2))
		@test _t3xyz(_t3sc(one_call)[:aspectratio]) ≈ ones(3)
		@test _t3xyz(_t3sc(a)[:aspectratio]) ≈ ones(3)
		# A cube pinned by that rule is re-derived once the spans come within 4:1.
		c = plot_scatter3d([0.0, 20.0], [0.0, 1.0], [0.0, 1.0]; xrange = (0, 20))
		@test _t3xyz(_t3sc(c)[:aspectratio]) ≈ ones(3)
		plot_scatter3d!(c, [0.0, 1.0], [0.0, 10.0], [0.0, 10.0])
		@test _t3xyz(_t3sc(c)[:aspectratio]) ≈ [20.0, 10.625, 10.625] ./ 20
		# The "auto" aspect that view! pins, and a scene cell.
		v = plot_scatter3d([0.0, 2.0], [0.0, 1.0], [0.0, 1.0]; view = (30, -60))
		@test _t3xyz(_t3sc(v)[:aspectratio]) ≈ [1.0, 0.5, 0.5]
		plot_scatter3d!(v, [0.0, 1.0], [0.0, 30.0], [0.0, 0.0])
		@test _t3xyz(_t3sc(v)[:aspectratio]) ≈ ones(3)
		sf = _t3sf(1)
		plot_scatter3d!(sf, [0.0, 2.0], [0.0, 1.0], [0.0, 1.0]; row = 1, col = 1, xrange = (0, 2))
		plot_scatter3d!(sf, [0.0, 1.0], [0.0, 30.0], [0.0, 0.0]; row = 1, col = 1)
		@test _t3xyz(_t3sc(sf)[:aspectratio]) ≈ ones(3)
		# An aspect the user sets replaces the pin, also a cube equal to it.
		for set! in (f -> scene!(f; aspectratio = (1, 1, 1)), f -> plot_scatter3d!(f, [0.5], [0.5], [0.5]; aspectmode = "manual"))
			u = plot_scatter3d([0.0, 20.0], [0.0, 1.0], [0.0, 1.0]; xrange = (0, 20))
			set!(u)
			plot_scatter3d!(u, [0.0, 1.0], [0.0, 10.0], [0.0, 10.0])
			@test _t3sc(u)[:aspectmode] == "manual" && _t3xyz(_t3sc(u)[:aspectratio]) ≈ ones(3)
		end
		# "data" keeps equal units on the drawn spans.
		d = plot_scatter3d([0.0, 2.0], [0.0, 1.0], [0.0, 1.0]; aspectmode = "data", xrange = (0, 2))
		plot_scatter3d!(d, [0.0, 1.0], [0.0, 30.0], [0.0, 0.0])
		@test _t3xyz(_t3sc(d)[:aspectratio]) ≈ [2.0, 31.875, 1.0625] ./ 31.875
	end

	@testset "view! at any elevation" begin
		# matplotlib's view_init(elev, azim) reduces elev to (-180, 180] and
		# turns the up axis to -z beyond ±90 (_calc_view_axes), which gives the
		# screen right (-sin a, cos a, 0) and screen up (-sin e cos a,
		# -sin e sin a, cos e) for every elevation e and azimuth a.
		f = plot_surface(0:4, 0:5, [a + b for a in 0:4, b in 0:5])
		for elev in (-270, -200, -180, -135, -90.05, -90, -89.95, -45, 0, 45, 89.95, 90, 90.05, 120, 179.9, 180, 200, 270, 360, 450),
				azim in (-60, 30)
			view!(f; elev = elev, azim = azim, distance = 2)
			@test _t3dir(f) ≈ _t3sph(elev, azim) atol = 1e-9
			frame = PlotlySupply._s3_camera_frame(Tuple(_t3offset(f)), Tuple(_t3xyz(_t3cam(f)[:up])))
			@test frame !== nothing && all(isapprox.(frame[2], (-sind(azim), cosd(azim), 0.0); atol = 1e-9)) &&
				all(isapprox.(frame[3], (-sind(elev) * cosd(azim), -sind(elev) * sind(azim), cosd(elev)); atol = 1e-9))
		end
	end

	@testset "view! pins the box plotly.js draws" begin
		# plotly.js sizes an "auto"/"data" box by the unpadded data extents (1
		# for an axis with one value) over their geometric mean per axis type,
		# "auto" a cube beyond 4:1; pinning it for the camera keeps that box.
		for (n, box) in ((4, [1.0, 1.0, 1 / 3]), (7, ones(3)))   # flat: extents (n - 1, n - 1, 1)
			after = plot_surface(0:(n - 1), 0:(n - 1), zeros(n, n))
			view!(after; elev = 30, azim = -60)
			@test _t3sc(after)[:aspectmode] == "manual" && _t3xyz(_t3sc(after)[:aspectratio]) ≈ box
			zoomed = plot_surface(0:(n - 1), 0:(n - 1), zeros(n, n))
			view!(zoomed; projection = "orthographic", zoom = 2)
			@test _t3xyz(_t3sc(zoomed)[:aspectratio]) ≈ 2 .* box
		end
		d = plot_scatter3d([0.0, 3.0], [0.0, 3.0], [0.0, 0.0]; aspectmode = "data")
		view!(d)
		@test _t3xyz(_t3sc(d)[:aspectratio]) ≈ [1.0, 1.0, 1 / 3]
		# A log x axis (2 decades) beside linear y, z (extents 49, 19).
		l = plot_scatter3d([1.0, 100.0], [1.0, 50.0], [1.0, 20.0])
		relayout!(l; scene_xaxis_type = "log")
		view!(l)
		@test _t3xyz(_t3sc(l)[:aspectratio]) ≈ [sqrt(49 * 19) / 49, 1.0, 19 / 49]
		# Later data re-derive that pin by the same rule, as when all data are
		# there before view!.
		v = plot_surface(0:3, 0:3, zeros(4, 4); view = (30, -60))
		plot_scatter3d!(v, [0.0], [0.0], [1.5])
		@test _t3xyz(_t3sc(v)[:aspectratio]) ≈ [1.0, 1.0, 0.5]
		w = plot_surface(0:3, 0:3, zeros(4, 4))
		plot_scatter3d!(w, [0.0], [0.0], [1.5])
		view!(w)
		@test _t3xyz(_t3sc(w)[:aspectratio]) ≈ [1.0, 1.0, 0.5]
		# With an explicit range the drawn spans are pinned as before.
		r = plot_surface(0:3, 0:3, zeros(4, 4); zrange = (-1, 1))
		@test _t3xyz(_t3sc(r)[:aspectratio]) ≈ [3.1875, 3.1875, 2.0] ./ 3.1875
	end

	@testset "hidden traces take no part in the scene extent" begin
		# plotly.js gl3d sizes the box and autoranges the axes by the traces
		# with `visible = true` only (a pinhole camera, fovy = π/4, shows the
		# box corners inside the viewport at |x|, |y| <= 1).
		function corner_ndc(fig, box)
			p, cam = fig isa SubplotFigure ? fig.plot : fig, _t3cam(fig)
			eye, up = _t3xyz(cam[:eye]), haskey(cam, :up) ? _t3xyz(cam[:up]) : [0.0, 0.0, 1.0]
			w, h = PlotlySupply._s3_viewport(p, PlotlySupply._s3_layout_target(p, :scene))
			cross(a, b) = [a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1]]
			unit(a) = a ./ sqrt(sum(abs2, a))
			f = unit(_t3center(fig) .- eye)
			r = unit(cross(f, up))
			u = cross(r, f)
			worst = 0.0
			for sx in (-0.5, 0.5), sy in (-0.5, 0.5), sz in (-0.5, 0.5)
				q = [sx * box[1], sy * box[2], sz * box[3]] .- eye
				depth = sum(q .* f)
				worst = max(worst, abs(sum(q .* r)) / (depth * tan(pi / 8) * w / h), abs(sum(q .* u)) / (depth * tan(pi / 8)))
			end
			return worst
		end
		for hidden in ("legendonly", false)
			p = plot_scatter3d([0.0, 1.0], [0.0, 1.0], [0.0, 1.0]; mode = "markers")
			plot_scatter3d!(p, [0.0, 3.0], [0.0, 1.0], [0.0, 1.0]; mode = "markers")
			restyle!(p, 2; visible = hidden)
			title!(p, "T")   # a later call frames the scene again
			@test PlotlySupply._s3_drawn_box(p, :scene) ≈ ones(3)
			@test corner_ndc(p, ones(3)) < 1
			view!(p)
			@test _t3xyz(_t3sc(p)[:aspectratio]) ≈ ones(3)
			# The open end of a one-sided range is the visible data's end.
			o = plot_scatter3d([0.0, 1.0], [0.0, 1.0], [0.0, 1.0]; mode = "markers")
			plot_scatter3d!(o, [0.0, 1.0], [0.0, 1.0], [0.0, 2.0]; mode = "markers")
			restyle!(o, 2; visible = hidden)
			zrange!(o, (0, nothing))
			@test _t3ax(o, :zaxis)[:range] ≈ [0, 1 + 1 / 32]
			# Shown again, the trace counts.
			q = plot_scatter3d([0.0, 1.0], [0.0, 1.0], [0.0, 1.0]; mode = "markers")
			plot_scatter3d!(q, [0.0, 3.0], [0.0, 1.0], [0.0, 1.0]; mode = "markers")
			restyle!(q, 2; visible = hidden)
			title!(q, "T")
			restyle!(q, 2; visible = true)
			title!(q, "T2")
			box = PlotlySupply._s3_drawn_box(q, :scene)
			@test box ≈ [3.0, 1.0, 1.0] ./ cbrt(3.0) && corner_ndc(q, box) < 1
		end
	end

	@testset "scene keywords on the 3-D mutators" begin
		adds = (f -> plot_surface!(f, [1.0 2; 3 4]), f -> plot_scatter3d!(f, 1:3, 1:3, 1:3),
			f -> plot_quiver3d!(f, 1:3, 1:3, 1:3, ones(3), ones(3), ones(3)))
		for add! in adds
			# Omitted scene keywords leave the scene as it is.
			f = plot_scatter3d(1:3, 1:3, 1:3; xlabel = "x0", aspectmode = "cube", perspective = false)
			before = PlotlyBase.JSON.json(_t3lay(f)[:scene])
			@test add!(f) === nothing && length(f.data) == 2
			@test PlotlyBase.JSON.json(_t3lay(f)[:scene]) == before
		end
		# Given ones apply, and settings of the axes they do not name are kept.
		f = plot_scatter3d(1:3, 1:3, 1:3; xlabel = "x0", ylabel = "y0", perspective = false)
		relayout!(f; scene_xaxis_title_font_color = "red", scene_yaxis_tickfont_color = "blue")
		plot_scatter3d!(f, 1:3, 1:3, 1:3; xlabel = "x1", aspectmode = "auto", grid = false, showaxis = false)
		@test _t3title(f, :xaxis) == "x1" && _t3title(f, :yaxis) == "y0" && _t3sc(f)[:aspectmode] == "auto"
		@test _t3F(_t3F(_t3ax(f, :xaxis)[:title])[:font])[:color] == "red" && _t3F(_t3ax(f, :yaxis)[:tickfont])[:color] == "blue"
		@test all(a -> _t3ax(f, a)[:showgrid] === false && _t3ax(f, a)[:visible] === false, (:xaxis, :yaxis, :zaxis))
		@test _t3proj(f) == "orthographic"
		# Data changed in place is framed afresh at the next call.
		t = collect(range(0, 4π; length = 50))
		zs = sin.(t)
		live = plot_scatter3d(cos.(t), t, zs)
		zs .*= 20
		title!(live, "T")
		fresh = plot_scatter3d(cos.(t), t, copy(zs))
		title!(fresh, "T")
		@test _t3ax(live, :zaxis)[:tickvals] == _t3ax(fresh, :zaxis)[:tickvals]
		@test _t3xyz(_t3cam(live)[:eye]) ≈ _t3xyz(_t3cam(fresh)[:eye]) && _t3center(live) ≈ _t3center(fresh)
	end

	@testset "scene!" begin
		f = plot_surface(rand(5, 4))
		@test scene!(f; aspectratio = (2, 1, 0.5)) === nothing
		@test _t3sc(f)[:aspectmode] == "manual" && _t3xyz(_t3sc(f)[:aspectratio]) == [2.0, 1.0, 0.5]
		scene!(f; aspectratio = (x = 1, y = 2, z = 3))
		@test _t3xyz(_t3sc(f)[:aspectratio]) == [1.0, 2.0, 3.0]
		scene!(f; showbackground = false, showgrid = false, showticklabels = false, nticks = 4)
		for a in (:xaxis, :yaxis, :zaxis)
			ax = _t3ax(f, a)
			@test ax[:showbackground] === false && ax[:showgrid] === false && ax[:showticklabels] === false && ax[:nticks] == 4
		end
		scene!(f; backgroundcolor = "lightyellow")
		@test _t3ax(f, :zaxis)[:backgroundcolor] == "lightyellow" && _t3ax(f, :zaxis)[:showbackground] === true
		scene!(f; showaxis = false)
		@test _t3ax(f, :xaxis)[:visible] === false
		scene!(f; xticks = [0, 2, 4], xticklabels = ["\$0\$", "\$\\pi\$", "\$2\\pi\$"], zticks = (0.0, 0.5))
		@test _t3ax(f, :xaxis)[:tickmode] == "array" && _t3ax(f, :xaxis)[:tickvals] == [0, 2, 4]
		@test _t3ax(f, :xaxis)[:ticktext] == ["0", "π", "2π"] && _t3ax(f, :zaxis)[:tickvals] == [0.0, 0.5]
		scene!(f; xlabel = "x", zrange = (0, 2))
		@test _t3ax(f, :zaxis)[:range] == [0, 2] && _t3ax(f, :xaxis)[:tickvals] == [0, 2, 4]   # earlier settings kept
		for kw in ((aspectratio = (1, 0, 1),), (aspectratio = (1, 1),), (aspectratio = (1, 1, 1), aspectmode = "cube"),
			(xticklabels = ["a"],), (xticks = [1, 2], xticklabels = ["a"]), (xticks = [1, NaN],), (nticks = -1,),
			(backgroundcolor = "notacolour",), (zrange = [1],), (bogus = true,), (show = true,))
			@test _t3atomic(f, () -> scene!(f; kw...))
		end
		# One-sided ranges: the open end is the data end widened by 1/32.
		s = plot_scatter3d([0.0, 2.0], [0.0, 1.0], [0.5, 3.0]; xrange = (nothing, 5))
		@test _t3ax(s, :xaxis)[:range] ≈ [-2 / 32, 5]
		plot_scatter3d!(s, [0.0, 4.0], [0.0, 1.0], [0.0, 1.0]; zrange = (-1, nothing))
		@test _t3ax(s, :zaxis)[:range] ≈ [-1, 3 + 3 / 32]
		lo, hi = extrema(Z)
		a = plot_surface(xs, ys, Z; zrange = (0, nothing))
		zr = plot_surface(xs, ys, Z)
		zrange!(zr, (0, nothing))
		@test _t3ax(a, :zaxis)[:range] ≈ [0, hi + (hi - lo) / 32] && _t3ax(a, :zaxis)[:range] == _t3ax(zr, :zaxis)[:range]
		@test !haskey(_t3ax(plot_surface(xs, ys, Z; zrange = (nothing, nothing)), :zaxis), :range)
		@test !haskey(_t3ax(plot_surface(xs, ys, Z; zrange = (0, 0)), :zaxis), :range)
		@test _t3throws(() -> plot_scatter3d!(s, g, g, g; xrange = (100, nothing)), "leaves no room for the data")
		# A reversed axis keeps its direction.
		rv = plot_scatter3d([0.0, 2.0], [0.0, 1.0], [0.0, 4.0])
		relayout!(rv; scene_zaxis_autorange = "reversed")
		scene!(rv; zrange = (1, nothing))
		@test _t3ax(rv, :zaxis)[:range] ≈ [1, -4 / 32]
		@test _t3ax(rv, :zaxis)[:autorange] === false
		# A log scene axis takes data values.
		l = plot_scatter3d([1.0, 100.0], [1.0, 2.0], [1.0, 2.0])
		relayout!(l; scene_xaxis_type = "log")
		scene!(l; xrange = [1, 1000])
		@test _t3ax(l, :xaxis)[:range] ≈ [0.0, 3.0]
		@test_throws ArgumentError scene!(l; xrange = [0, 10])
		# A date axis takes dates.
		dd = plot_scatter3d([Date(2020, 1, k) for k in 1:3], [1.0, 2, 3], [1.0, 2, 3])
		xrange!(dd, (Date(2020, 1, 1), Date(2020, 1, 5)))
		@test _t3ax(dd, :xaxis)[:range] == [Date(2020, 1, 1), Date(2020, 1, 5)]
		@test_throws ArgumentError xrange!(dd, ("a", "b"))
	end

	@testset "Scene ranges after updates" begin
		for kind in (:log, "log")
			s = plot_scatter3d([1, 10, 100], 1:3, 1:3)
			update_scenes!(s; xaxis_type = kind)
			xrange!(s, nothing)
			scene!(s; xrange = (1, 100))
			@test _t3ax(s, :xaxis)[:range] ≈ [0, 2]
			@test _t3ax(s, :xaxis)[:autorange] === false
			@test _t3atomic(s, () -> scene!(s; xrange = (0, 10)))
			annotate!(s, 10, 1, 1, "ten")
			@test _t3F(only(_t3sc(s)[:annotations]))[:x] ≈ 1
			@test _t3atomic(s, () -> annotate!(s, -1, 1, 1, "negative"))
			xrange!(s, (1, nothing))
			@test _t3ax(s, :xaxis)[:range] ≈ [0, 2 + 2 / 32]
			xrange!(s, nothing)
			plot_scatter3d!(s, [1000], [2], [1]; xrange = (1, nothing))
			@test _t3ax(s, :xaxis)[:range] ≈ [0, 3 + 3 / 32]
			@test _t3ax(s, :xaxis)[:autorange] === false
		end
		sf = _t3sf()
		plot_scatter3d!(sf, [1, 100], 1:2, 1:2; row = 1, col = 2)
		relayout!(sf.plot; scene2_xaxis_type = :log, scene2_xaxis_autorange = true)
		plot_scatter3d!(sf, [10], [2], [1]; row = 1, col = 2, xrange = (1, nothing))
		@test _t3ax(sf, :xaxis, :scene2)[:range] ≈ [0, 2 + 2 / 32]
		@test _t3ax(sf, :xaxis, :scene2)[:autorange] === false
	end

	@testset "One-sided date and category limits in scenes" begin
		days = [Date(2020, 1, k) for k in 1:3]
		for values in (days, string.(days))
			f = plot_scatter3d(values, 1:3, 1:3; xrange = (Date(2019, 12, 31), nothing))
			@test DateTime.(_t3ax(f, :xaxis)[:range]) == [DateTime(2019, 12, 31), DateTime(2020, 1, 3, 1, 30)]
			xrange!(f, (nothing, "2020-01-04"))
			@test DateTime.(_t3ax(f, :xaxis)[:range]) == [DateTime(2019, 12, 31, 22, 30), DateTime(2020, 1, 4)]
			scene!(f; xrange = (days[end], days[1]))
			scene!(f; xrange = ("2020-01-02", nothing))
			@test DateTime.(_t3ax(f, :xaxis)[:range]) == [DateTime(2020, 1, 2), DateTime(2019, 12, 31, 22, 30)]
			@test _t3atomic(f, () -> xrange!(f, (nothing, "2020-01-10")))
		end
		short = plot_scatter3d(1:2, [DateTime(2020), DateTime(2020) + Second(1)], 1:2)
		yrange!(short, (DateTime(2020), nothing))
		@test _t3ax(short, :yaxis)[:range][2] == "2020-01-01T00:00:01.03125"
		stamp = 1577836800000
		numeric = plot_scatter3d([stamp, stamp + 1000], 1:2, 1:2)
		update_scenes!(numeric; xaxis_type = :date)
		xrange!(numeric, (stamp, nothing))
		@test _t3ax(numeric, :xaxis)[:range] == [stamp, stamp + 1031.25]
		single = plot_scatter3d(["a"], [1], [1]; xrange = (nothing, 2))
		@test _t3ax(single, :xaxis)[:range] == [-1, 2]
		cat = plot_scatter3d(["red", "blue", "red"], 1:3, 1:3; xrange = (-1, nothing))
		@test _t3ax(cat, :xaxis)[:range] == [-1, 1 + 1 / 32]
		update_scenes!(cat; xaxis_categoryarray = ["pink", "red", "blue", "green"])
		xrange!(cat, (nothing, 4))
		@test _t3ax(cat, :xaxis)[:range] == [1 - 1 / 32, 4]
		@test _t3atomic(cat, () -> scene!(cat; xrange = ("red", nothing)))
		years = plot_scatter3d(["2020", "2021", "2022"], 1:3, 1:3; xrange = (0, nothing))
		@test _t3ax(years, :xaxis)[:range] == [0, 2 + 2 / 32]

		sf = _t3sf()
		plot_scatter3d!(sf, ["left", "only"], 1:2, 1:2; row = 1, col = 1)
		plot_scatter3d!(sf, ["red", "blue"], 1:2, 1:2; row = 1, col = 2)
		plot_scatter3d!(sf, ["red", "green"], 1:2, 1:2; row = 1, col = 2, xrange = (0, nothing))
		@test _t3ax(sf, :xaxis, :scene2)[:range] == [0, 2 + 2 / 32]
		restyle!(sf.plot, 3; visible = "legendonly")
		xrange!(sf, (-1, nothing); row = 1, col = 2)
		@test _t3ax(sf, :xaxis, :scene2)[:range] == [-1, 1 + 1 / 32]
	end

	@testset "annotate! in a 3-D scene" begin
		f = plot_scatter3d(g, g, g)
		@test annotate!(f, 1, 1, 1, "\$\\alpha\$"; fontsize = 14, color = "red", bgcolor = "white") === f
		a = _t3F(only(_t3sc(f)[:annotations]))
		@test (a[:x], a[:y], a[:z]) == (1.0, 1.0, 1.0)
		@test a[:text] == "\$\\alpha\$"   # scene annotations are SVG: MathJax
		@test a[:showarrow] === false && a[:bgcolor] == "white"
		@test _t3F(a[:font]) == Dict(:size => 14, :color => "red")
		@test !haskey(_t3lay(f), :annotations)   # not a paper annotation
		annotate!(f, 1, 1, 1, "\$\\alpha\$"; fontsize = 20)   # same point and text: replaced
		@test length(_t3sc(f)[:annotations]) == 1
		annotate!(f, 0, 0, 0, "origin"; showarrow = true, ax = 20, ay = -20, bgcolor = "0.9")
		@test length(_t3sc(f)[:annotations]) == 2 && _t3F(_t3sc(f)[:annotations][2])[:bgcolor] == "#E6E6E6"
		for (args, kw) in (((NaN, 0, 0, "x"), (;)), ((0, 0, 0, "x"), (xref = "paper",)), ((0, 0, 0, "x"), (xanchor = "middle",)),
			((0, 0, 0, "x"), (fontsize = -1,)), ((0, 0, 0, "x"), (color = "nope",)), ((0, 0, 0, "\$x"), (;)),
			((0, 0, 0, "x"), (arrowcolor = "nope",)), ((0, 0, 0, "x"), (bogus = 1,)))
			@test _t3atomic(f, () -> annotate!(f, args...; kw...))
		end
		@test_throws ArgumentError annotate!(plot_scatter(1:2, 1:2), 1, 1, 1, "x")
		h = plot_scatter3d([1.0, 100.0], [1.0, 2.0], [1.0, 2.0])
		relayout!(h; scene_xaxis_type = "log")
		annotate!(h, 10, 1, 1, "ten")   # data units on a log axis
		@test _t3F(_t3sc(h)[:annotations][1])[:x] ≈ 1.0
		@test_throws ArgumentError annotate!(h, -1, 1, 1, "bad")
	end

	@testset "3-D calls on a Cartesian plot" begin
		X2, Y2, Z2 = [0.0 1; 0 1], [0.0 0; 1 1], [0.0 1; 1 0]
		x, y, z = [0.0, 1, 2], [0.0, 1, 0], [0.0, 0, 1]
		for call in (f -> plot_surface!(f, X2, Y2, Z2), f -> plot_scatter3d!(f, x, y, z),
			f -> plot_mesh3d!(f, x, y, z; i = [0], j = [1], k = [2]), f -> plot_quiver3d!(f, x, y, z, x, y, z),
			f -> plot_wireframe!(f, X2, Y2, Z2), f -> plot_segments3d!(f, [0.0], [0.0], [0.0], [1.0], [1.0], [1.0]),
			f -> plot_polygons3d!(f, [0.0, 1, 0], [0.0, 0, 1], [0.0, 0, 0], [[1, 2, 3]]))
			fig = plot_scatter([1, 2, 3], [1, 4, 9])
			@test _t3atomic(fig, () -> call(fig))
			@test _t3throws(() -> call(fig), "not a 3-D scene")
		end
	end

	@testset "SubplotFigure scene cells" begin
		# Every 3-D mutator draws into the chosen cell and returns the figure.
		cell = _t3sf()
		for add! in (s -> plot_surface!(s, rand(2, 2); row = 1, col = 2),
			s -> plot_scatter3d!(s, 1:2, 1:2, 1:2; row = 1, col = 2),
			s -> plot_quiver3d!(s, g, g, g, g, g, g; row = 1, col = 2),
			s -> plot_mesh3d!(s, [0.0, 1, 0], [0.0, 0, 1], [0.0, 0, 0]; row = 1, col = 2),
			s -> plot_isosurface!(s, g, g, g, V; row = 1, col = 2),
			s -> plot_volume!(s, g, g, g, V; row = 1, col = 2),
			s -> plot_streamtube!(s, g, g, g, V, V, V; row = 1, col = 2),
			s -> plot_polygons3d!(s, [[0.0 0 0; 1 0 0; 0 1 0]]; row = 1, col = 2),
			s -> plot_wireframe!(s, g, g, rand(2, 2); row = 1, col = 2),
			s -> plot_segments3d!(s, g, g, g, g, g, g; row = 1, col = 2))
			n = length(cell.plot.data)
			@test add!(cell) === cell
			@test length(cell.plot.data) > n
			@test all(t -> get(t.fields, :scene, "") == "scene2", cell.plot.data[(n + 1):end])
		end
		# Scene keywords, view!, scene! and annotate! change only the target scene.
		sf = _t3sf(3)
		for c in 1:3
			plot_surface!(sf, rand(4, 4); row = 1, col = c)
		end
		subplot!(sf, 1, 1)
		before1, before3 = PlotlyBase.JSON.json(_t3lay(sf)[:scene]), PlotlyBase.JSON.json(_t3lay(sf)[:scene3])
		@test view!(sf; row = 1, col = 2, elev = 0, azim = 90, distance = 2) === sf
		@test _t3xyz(_t3cam(sf, :scene2)[:eye]) ≈ [0.0, 2.0, 0.0] atol = 1e-12
		@test scene!(sf; row = 1, col = 2, aspectratio = (1, 1, 2), zlabel = L"z") === sf
		@test annotate!(sf, 1, 1, 1, "cell 2"; row = 1, col = 2) === sf
		plot_scatter3d!(sf, 1:2, 1:2, 1:2; row = 1, col = 2, xlabel = "\$x_1\$", zrange = [0, 2], perspective = false)
		@test _t3title(sf, :xaxis, :scene2) == "x<sub>1</sub>" && _t3ax(sf, :zaxis, :scene2)[:range] == [0, 2]
		@test _t3proj(sf, :scene2) == "orthographic" && length(_t3sc(sf, :scene2)[:annotations]) == 1
		@test PlotlyBase.JSON.json(_t3lay(sf)[:scene]) == before1
		@test PlotlyBase.JSON.json(_t3lay(sf)[:scene3]) == before3
		@test (sf.current_row, sf.current_col) == (1, 2)
		plot_scatter3d!(sf, 1:3, 1:3, 1:3; row = 1, col = 1, view = (0, 180))
		@test _t3dir(sf, :scene) ≈ [-1.0, 0.0, 0.0] atol = 1e-9
		# Each scene cell is framed in its own viewport.
		@test all(k -> _t3clear(sf, k), (:scene, :scene2, :scene3))
		# The colour cycle and the dash cycle restart in every cell.
		cyc = with_style(:default; cycle = :dash_marker) do
			s = _t3sf()
			plot_scatter3d!(s, 1:3, 1:3, 1:3; row = 1, col = 1)
			plot_scatter3d!(s, 1:3, 1:3, 1:3; row = 1, col = 1)
			plot_scatter3d!(s, 1:3, 1:3, 1:3; row = 1, col = 2)
			s
		end
		@test [_t3line(t)[:dash] for t in cyc.plot.data] == ["solid", "dash", "solid"]
		@test _t3line(cyc.plot.data[3])[:color] == _t3line(cyc.plot.data[1])[:color]
		# shared_coloraxis links the surfaces of all cells.
		sh = _t3sf()
		plot_surface!(sh, [1.0 2; 3 4]; row = 1, col = 1)
		plot_surface!(sh, [10.0 20; 30 40]; row = 1, col = 2, shared_coloraxis = true)
		@test [get(t.fields, :coloraxis, nothing) for t in sh.plot.data] == ["coloraxis", "coloraxis"]
		@test _t3atomic(sh, () -> plot_surface!(sh, rand(3, 3); row = 1, col = 2, shared_coloraxis = true, aspectmode = "bogus"))
		# Identical cells sharing one colorbar are drawn identically.
		xg = range(-2, 2; length = 21)
		row = subplots(1, 3; sync = false, width = 900, height = 330, specs = fill(Spec(kind = "scene"), 1, 3))
		for c in 1:3
			plot_surface!(row, xg, xg, [exp(-(x^2 + y^2)) for x in xg, y in xg]; row = 1, col = c, shared_coloraxis = true)
			view!(row; row = 1, col = c, elev = 25, azim = -55)
		end
		colorbar!(row; coloraxis = :shared, title = "u", title_side = :right)
		keys3 = (:scene, :scene2, :scene3)
		widths = [(d = _t3F(_t3sc(row, k)[:domain]); d[:x][2] - d[:x][1]) for k in keys3]
		@test maximum(widths) - minimum(widths) < 1e-9
		@test maximum(_t3dist(row, k) for k in keys3) / minimum(_t3dist(row, k) for k in keys3) - 1 < 1e-6
		# Errors.
		@test _t3throws(() -> plot_surface!(sf, rand(3, 3); row = 3, col = 1), "plot_surface!: `row` must be in 1:1; got 3.")
		@test _t3atomic(sf, () -> plot_surface!(sf, rand(3, 3); row = 1, col = 2, secondary_y = true))
		@test_logs (:warn, r"^plot_surface!: per-subplot plot_\*! ignores figure-level keyword\(s\) \[:width\]") match_mode = :any plot_surface!(sf, rand(3, 3); row = 1, col = 1, width = 500)
		mixed = subplots(1, 2; sync = false, specs = [Spec(kind = "xy") Spec(kind = "scene")])
		@test _t3atomic(mixed, () -> plot_scatter3d!(mixed, 1:2, 1:2, 1:2; row = 1, col = 1))
		@test_throws ArgumentError view!(mixed; row = 1, col = 1)
		@test_throws ArgumentError view!(sf; row = 1, col = 4)
	end

	@testset "scene-grid legends" begin
		sf = _t3sf(3)
		for c in 1:3
			plot_surface!(sf, xs, ys, Z .* c; row = 1, col = c, showscale = false)
			plot_scatter3d!(sf, collect(xs), zeros(length(xs)), fill(2.0 * c, length(xs)); row = 1, col = c,
				legend = "ridge", color = "black")
		end
		# Each cell legend sits at its cell's top right, clear of the drawing.
		for key in (:scene, :scene2, :scene3)
			ridge = only(t for t in sf.plot.data if get(t.fields, :scene, "scene") == String(key) && get(t.fields, :name, "") == "ridge")
			box = _t3F(_t3lay(sf)[Symbol(get(ridge.fields, :legend, "legend"))])
			@test (box[:xanchor], box[:yanchor]) == ("right", "top")
			@test _t3clear(sf, key)
		end
		# One figure legend lists identical entries once.
		set_legend!(sf; position = :outside_bottom)
		@test count(t -> get(t.fields, :name, "") == "ridge" && get(t.fields, :showlegend, true) != false, sf.plot.data) == 1
	end

	@testset "SyncPlot mutators" begin
		scripts = String[]
		backend = (isopen = w -> true, close = w -> nothing, run = (w, s) -> (push!(scripts, String(s)); "ok"))
		p = plot_scatter3d(1:3, 1:3, 1:3)
		sp = SyncPlot(p, nothing, :t3_window, "t3-div", PlotlySupply._SyncPlotResources(nothing, backend))
		@test plot_surface!(sp, rand(3, 3)) === nothing
		@test view!(sp; elev = 10, azim = 10) === nothing
		@test scene!(sp; aspectratio = (1, 1, 1)) === nothing
		@test annotate!(sp, 1, 1, 1, "x") === sp
		@test plot_wireframe!(sp, g, g, rand(2, 2)) === nothing
		@test length(p.data) == 3 && length(scripts) == 5   # one renderer update per call
		@test_throws ArgumentError plot_surface!(sp, rand(3, 3); show = true)
		@test length(scripts) == 5
	end
end

@testset "colour axes, cone ranges and colorbars of scenes" begin
	xs = range(-2, 2; length = 31)
	Z = [exp(-(x^2 + y^2)) * cos(2x) * cos(2y) for x in xs, y in xs]
	# A shared coloraxis without a colorscale is drawn with the surface default,
	# not plotly.js's diverging autocolorscale; a given one is the axis's.
	shared = plot_surface(xs, xs, Z; shared_coloraxis = true)
	@test _t3F(_t3lay(shared)[:coloraxis])[:colorscale] isa AbstractVector
	given = plot_surface(xs, xs, Z; shared_coloraxis = true, colorscale = "viridis")
	@test _t3F(_t3lay(given)[:coloraxis])[:colorscale] == _t3resolved("viridis")
	# Arrows of one length get a colour range around that length.
	t = range(0, 2π; length = 20)
	cone = plot_quiver3d(cos.(t), sin.(t), zero(t), -sin.(t), cos.(t), zero(t)).data[1].fields
	@test cone[:cmin] < 1 < cone[:cmax]
	varied = plot_quiver3d(cos.(t), sin.(t), zero(t), -sin.(t), 2 .* cos.(t), zero(t)).data[1].fields
	@test !haskey(varied, :cmin) && !haskey(varied, :cmax)
	# Beside a lone scene the bar keeps its end labels on the page (ypad > 0).
	g = collect(range(0, 1; length = 10))
	sf = with_style(:ieee) do
		sf = _t3sf(1)
		plot_surface!(sf, g, g, [a * b for a in g, b in g]; row = 1, col = 1)
		sf
	end
	@test _t3F(sf.plot.data[1].fields[:colorbar])[:ypad] > 0
	# Several bars in one scene: the math title belongs to the first bar.
	n = 4
	node(i, j) = j * (n + 1) + i + 1
	px = [i / n for j in 0:n for i in 0:n]; py = [j / n for j in 0:n for i in 0:n]
	tris = reduce(vcat, [[node(i, j) node(i + 1, j) node(i + 1, j + 1); node(i, j) node(i + 1, j + 1) node(i, j + 1)]
		for j in 0:(n - 1) for i in 0:(n - 1)])
	vals(z0) = [sin(3sum(px[tris[k, :]]) / 3) * (1 + z0) for k in axes(tris, 1)]
	f = with_style(:ieee) do
		f = plot_polygons3d(px, py, fill(0.2, length(px)), tris, vals(0.2); colorbar_title = "\$|u|\$", crange = (-2, 2))
		plot_polygons3d!(f, px, py, fill(0.8, length(px)), tris, vals(0.8); crange = (-2, 2))
		f
	end
	title = only(a for a in _t3lay(f)[:annotations] if startswith(string(get(_t3F(a), :name, "")), "plotlysupply:colorbar_title:"))
	@test _t3F(title)[:x] == _t3F(f.data[1].fields[:colorbar])[:x]
	@test with_style(() -> PlotlySupply._finalize_figure!(f), :ieee) === false
end

@testset "scene framing: flat cells, top bar titles, stock plotly.js documents" begin
	xs = range(-2, 2; length = 31)
	Z = [exp(-(x^2 + y^2)) for x in xs, y in xs]
	# A flat scene cell drops the z tick at the corner where the one x and y
	# ticks are drawn (its short edge holds no finer step).
	for style in (:nature, :ieee)
		sf = with_style(style) do
			sf = subplots(2, 2; sync = false, specs = [Spec() Spec(kind = "scene"); Spec(kind = "scene") Spec()])
			plot_heatmap!(sf, xs, xs, Z; row = 1, col = 1, colorbar_title = "u", xlabel = "x (m)", ylabel = "y (m)")
			plot_surface!(sf, xs, xs, Z; row = 1, col = 2, showscale = false, xlabel = "x (m)", ylabel = "y (m)", zlabel = "u")
			plot_surface!(sf, xs, xs, -Z; row = 2, col = 1, showscale = false, xlabel = "x (m)", ylabel = "y (m)", zlabel = "v (V)")
			plot_scatter!(sf, xs, xs .^ 2; row = 2, col = 2, xlabel = "t", ylabel = "s")
			panel_labels!(sf)
			sf
		end
		@test with_style(() -> PlotlySupply._finalize_figure!(sf), style) === false
		@test _t3ax(sf, :zaxis, :scene2)[:tickvals] == [0.0]
		@test _t3clear(sf, :scene2)
	end
	# An :ieee surface with a top colorbar title keeps its camera close.
	g = range(0, 1; length = 15)
	f = with_style(:ieee) do
		f = plot_surface(g, g, [a * b for a in g, b in g]; xlabel = "Wavelength of the probe (nm)",
			ylabel = "Incidence angle (deg)", zlabel = "Power")
		colorbar!(f; title = "Normalised power density", title_side = :top)
		f
	end
	@test with_style(() -> PlotlySupply._finalize_figure!(f), :ieee) === false
	@test _t3dist(f) < 4.0
	# HTML and JSON documents, read by a plotly.js without PlotlySupply's
	# patch, carry no compact label pads; `json` of the figure keeps them.
	s = with_style(() -> plot_surface(xs, xs, Z; xlabel = "x (m)", ylabel = "y (m)", zlabel = "u"), :ieee)
	before = _t3state(s)
	@test occursin("plotlysupply:gl3d", json(s))
	@test !occursin("plotlysupply:gl3d", sprint(show, MIME"text/html"(), s))
	io = IOBuffer()
	savefig(io, s; format = "json")
	@test !occursin("plotlysupply:gl3d", String(take!(io)))
	@test _t3state(s) == before
end

@testset "paper scene titles clear their own middle tick" begin
	ps = PlotlySupply
	turn = range(0, 4π; length = 200)
	fig = with_style(:default) do
		f = plot_scatter3d(cos.(turn), sin.(turn), turn ./ 4π;
			legend = "helix", xlabel = "x", ylabel = "y", zlabel = "z/(4π)")
		view!(f; elev = 0, azim = 0)
		f
	end
	ps._with_figure_style(fig) do
		key = :scene
		target = ps._s3_layout_target(fig, key)
		width, height = ps._s3_viewport(fig, target)
		labels = ps._s3_axis_labels(fig, key)
		@test labels[3].title_own
		frame = ps._s3_camera_frame(_t3dir(fig), ps._s3_camera_up(_t3cam(fig)))
		_, quads, tags, _ = ps._s3_label_layout_tagged(ps._s3_drawn_box(fig, key),
			Tuple(_t3center(fig)), frame, _t3dist(fig), width, height, labels, ps._s3_scene_spans(fig, key))
		title = quads[findfirst(==((3, :title)), tags)]
		tick = quads[findfirst(==((3, :tick_mid)), tags)]
		@test !ps._s3_quads_intersect(title, tick; tolerance = -2.0)
	end
	@test ps._s3_drawn_score(fig, :scene) == (0, 0.0)
end
