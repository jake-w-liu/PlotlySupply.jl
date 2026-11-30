using Test, PlotlySupply, Dates

# Regression tests for the audit findings fixed in the 3-D track (v2
# "threed"). Each testset names its finding id and fails on the 1.x code.

_r3_fields(value) = value isa PlotlyBase.PlotlyAttribute ? value.fields : value
_r3_scene(fig, key::Symbol = :scene) = _r3_fields(
	(fig isa SubplotFigure ? fig.plot.layout : fig.layout).fields[key],
)
_r3_projection(fig, key::Symbol = :scene) =
	_r3_fields(_r3_fields(_r3_fields(_r3_scene(fig, key))[:camera])[:projection])[:type]
_r3_json(value) = PlotlyBase.JSON.parse(PlotlyBase.JSON.json(value; allownan = true))
_r3_viridis() = PlotlySupply._resolve_colorscale("Viridis"; who = "test").scale
_r3_resolved(name) = PlotlySupply._resolve_colorscale(name; who = "test").scale

@testset "regression: 3-D plotting" begin
	@testset "#238/#80 quiver3d cones default to sizemode=\"scaled\", sizeref=1" begin
		X = repeat([-1.0, 0, 1], 9)
		Y = repeat(repeat([-1.0, 0, 1]; inner = 3), 3)
		Z = repeat([-1.0, 0, 1]; inner = 9)
		U = -Y
		V = X
		W = fill(0.3, 27)
		for k in (1e-4, 1.0, 1e3)
			t = plot_quiver3d(X, Y, Z, k .* U, k .* V, k .* W).data[1].fields
			@test t[:sizemode] == "scaled"
			@test t[:sizeref] == 1
			g = plot_scatter3d([0.0], [0.0], [0.0])
			@test plot_quiver3d!(g, X, Y, Z, k .* U, k .* V, k .* W) === nothing
			@test g.data[end].fields[:sizemode] == "scaled"
			@test g.data[end].fields[:sizeref] == 1
		end
		absolute = plot_quiver3d(X, Y, Z, U, V, W; sizemode = "absolute", sizeref = 2).data[1].fields
		@test absolute[:sizemode] == "absolute"
		@test absolute[:sizeref] == 2
		@test plot_quiver3d(X, Y, Z, U, V, W; sizemode = :raw).data[1].fields[:sizemode] == "raw"
		@test_throws ArgumentError plot_quiver3d(X, Y, Z, U, V, W; sizeref = -1)
		@test_throws ArgumentError plot_quiver3d(X, Y, Z, U, V, W; sizeref = 0)
		@test_throws ArgumentError plot_quiver3d(X, Y, Z, U, V, W; sizemode = "bogus")
		f = plot_scatter3d(1:2, 1:2, 1:2)
		@test_throws ArgumentError plot_quiver3d!(f, X, Y, Z, U, V, W; sizeref = NaN)
		@test length(f.data) == 1
	end

	@testset "#91 quiver3d validates lengths and skips non-finite vectors" begin
		@test_throws ArgumentError plot_quiver3d(1:5, 1:5, 1:5, [1.0, 2.0], [1.0, 2.0, 3.0], [1.0])
		@test_throws ArgumentError plot_quiver3d([0.0], [0.0], [0.0], [1.0], [0.0], [0.0]; sizeref = -1)
		@test_throws ArgumentError plot_quiver3d([0.0], [0.0], [0.0], [1.0], [0.0], [0.0]; sizeref = NaN)
		@test_throws ArgumentError plot_quiver3d([0.0], [0.0], [0.0], Any["bad"], [0.0], [0.0])
		f = plot_scatter(1:2, 1:2)
		n = length(f.data)
		@test_throws ArgumentError plot_quiver3d!(f, [0.0], [0.0], [0.0], [1.0], [0.0], [0.0]; sizeref = -1)
		@test length(f.data) == n
		q = @test_logs (:warn, r"skipped 1") plot_quiver3d(
			[0.0, 2.0], [0.0, 0.0], [0.0, 0.0], [1.0, NaN], [0.0, 0.0], [0.0, 0.0],
		)
		@test collect(q.data[1].fields[:x]) == [0.0]
		@test all(isfinite, q.data[1].fields[:u])
		# A non-finite origin is skipped too, also for arrows.
		a = @test_logs (:warn, r"skipped 1") plot_quiver3d(
			[0.0, Inf], [0.0, 0.0], [0.0, 0.0], [1.0, 1.0], [0.0, 0.0], [0.0, 0.0]; style = :arrow,
		)
		@test a.data[2].fields[:x] == [1.0]
		# Without bad samples the inputs are passed through unchanged.
		x = [0.0, 1.0]
		@test plot_quiver3d(x, x, x, x, x, x).data[1].fields[:x] === x
	end

	@testset "#242 quiver3d anchor keyword; docs no longer say \"vector origins\"" begin
		@test plot_quiver3d([0.0], [0.0], [0.0], [1.0], [0.0], [0.0]).data[1].fields[:anchor] == "cm"
		@test plot_quiver3d([0.0], [0.0], [0.0], [1.0], [0.0], [0.0]; anchor = "tail").data[1].fields[:anchor] == "tail"
		fig = plot_scatter3d([0.0], [0.0], [0.0])
		plot_quiver3d!(fig, [0.0], [0.0], [0.0], [1.0], [0.0], [0.0]; anchor = :tip)
		@test fig.data[end].fields[:anchor] == "tip"
		@test_throws ArgumentError plot_quiver3d([0.0], [0.0], [0.0], [1.0], [0.0], [0.0]; anchor = "base")
		doc = string(@doc plot_quiver3d)
		@test !occursin("vector origins", doc)
		@test occursin("centre", doc)
	end

	@testset "#240/#94 plot_surface(!) accept `perspective`" begin
		f = plot_surface(rand(3, 3); perspective = false)
		@test _r3_projection(f) == "orthographic"
		@test _r3_projection(plot_surface(collect(1.0:3), collect(1.0:3), rand(3, 3); perspective = false)) ==
			  "orthographic"
		g = plot_surface(rand(3, 3))
		plot_surface!(g, rand(3, 3); perspective = false)
		@test _r3_projection(g) == "orthographic"
		sf = subplots(1, 1; sync = false, specs = Union{Missing, Spec}[Spec(kind = "scene");;])
		@test plot_surface!(sf, rand(3, 3); perspective = false) === sf
		@test _r3_projection(sf) == "orthographic"
	end

	@testset "#84/#294 plot_surface accepts the `color` alias of surfacecolor" begin
		Z = rand(3, 4)
		C = rand(3, 4)
		@test plot_surface(Z; color = C).data[1].fields[:surfacecolor] == C
		@test plot_surface(0:2, 0:3, Z; color = C).data[1].fields[:surfacecolor] == C
		g = plot_surface(Z)
		plot_surface!(g, Z; color = C)
		@test g.data[end].fields[:surfacecolor] == C
		@test_throws ArgumentError plot_surface(Z; color = C, surfacecolor = C)
		doc = string(@doc plot_surface!)
		@test occursin("shared_coloraxis", doc) && occursin("surfacecolor", doc)
	end

	@testset "#243 shared_coloraxis keeps an earlier surface's colorscale" begin
		fig = plot_surface(rand(3, 3); colorscale = "Hot")
		plot_surface!(fig, rand(3, 3); shared_coloraxis = true)
		d = _r3_json(fig)
		@test d["layout"]["coloraxis"]["colorscale"] == _r3_json(_r3_resolved("Hot"))
		@test all(t -> t["coloraxis"] == "coloraxis", d["data"])
		fig2 = plot_surface(rand(3, 3); colorscale = "Hot")
		plot_surface!(fig2, rand(3, 3); shared_coloraxis = true, colorscale = "Viridis")
		@test _r3_json(fig2)["layout"]["coloraxis"]["colorscale"] == _r3_json(_r3_viridis())
		fig3 = plot_surface(rand(3, 3))
		plot_surface!(fig3, rand(3, 3); shared_coloraxis = true, colorscale = "Hot")
		plot_surface!(fig3, rand(3, 3); shared_coloraxis = true)
		@test _r3_json(fig3)["layout"]["coloraxis"]["colorscale"] == _r3_json(_r3_resolved("Hot"))
	end

	@testset "#38/#101 SubplotFigure shared_coloraxis links existing surfaces" begin
		for psl in (true, false)
			sf = subplots(1, 2; sync = false, specs = fill(Spec(kind = "scene"), 1, 2), per_subplot_legends = psl)
			plot_surface!(sf, [1.0 2; 3 4]; row = 1, col = 1)
			plot_surface!(sf, [10.0 20; 30 40]; row = 1, col = 2, shared_coloraxis = true)
			@test [get(t.fields, :coloraxis, nothing) for t in sf.plot.data] == ["coloraxis", "coloraxis"]
			@test (sf.current_row, sf.current_col) == (1, 2)
		end
		# A failing call rolls back: the first surface does not join the axis.
		sf = subplots(1, 2; sync = false, specs = fill(Spec(kind = "scene"), 1, 2))
		plot_surface!(sf, rand(3, 3); row = 1, col = 1)
		@test_throws ArgumentError plot_surface!(
			sf, rand(3, 3); row = 1, col = 2, shared_coloraxis = true, aspectmode = "bogus",
		)
		@test length(sf.plot.data) == 1
		@test !haskey(sf.plot.data[1].fields, :coloraxis)

		# SyncPlot-backed SubplotFigure: one Plotly.react, old trace object kept.
		for psl in (true, false)
			base = subplots(1, 2; sync = false, specs = fill(Spec(kind = "scene"), 1, 2))
			p = base.plot
			plot_surface!(base, [1.0 2; 3 4]; row = 1, col = 1)
			scripts = String[]
			backend = (
				isopen = window -> true,
				close = window -> nothing,
				run = (window, script) -> (push!(scripts, String(script)); "ok"),
			)
			sp = SyncPlot(p, nothing, :r3_window, "r3-div", PlotlySupply._SyncPlotResources(nothing, backend))
			sf = SubplotFigure(sp, 1, 2, 1, 1, psl, :topright, (0.02, 0.03), "white", "black", 1.0)
			old = p.data[1]
			plot_surface!(sf, [10.0 20; 30 40]; row = 1, col = 2, shared_coloraxis = true)
			@test p.data[1] === old
			@test p.data[1].fields[:coloraxis] == "coloraxis"
			@test p.data[2].fields[:coloraxis] == "coloraxis"
			@test occursin("Plotly.react", only(scripts))
			@test !occursin("Plotly.addTraces", only(scripts))
		end
	end

	@testset "#241 isosurface/volume take 3-D arrays and flatten them" begin
		g = range(-1, 1; length = 4)
		X = [a for a in g, b in g, c in g]
		Y = [b for a in g, b in g, c in g]
		Z = [c for a in g, b in g, c in g]
		V = X .^ 2 .+ Y .^ 2 .+ Z .^ 2
		for f in (plot_isosurface, plot_volume), args in ((X, Y, Z, V), map(A -> view(A, :, :, :), (X, Y, Z, V)))
			t = only(f(args...).data)
			for k in (:x, :y, :z, :value)
				@test ndims(t.fields[k]) == 1
			end
			@test collect(t.fields[:x]) == vec(X)
			@test collect(t.fields[:value]) == vec(V)
		end
		# Axis vectors with a length(x)×length(y)×length(z) value array.
		t = only(plot_isosurface(collect(g), collect(g), collect(g), V).data)
		@test collect(t.fields[:x]) == vec(X)
		@test collect(t.fields[:y]) == vec(Y)
		@test collect(t.fields[:z]) == vec(Z)
		@test_throws ArgumentError plot_isosurface(X, Y, Z, V[:, :, 1:2])
		@test_throws ArgumentError plot_volume(X, Y, Z, V[:, :, 1:2])
		sf = subplots(1, 1; sync = false, specs = fill(Spec(kind = "scene"), 1, 1))
		plot_isosurface!(sf, X, Y, Z, V)
		@test ndims(only(sf.plot.data).fields[:x]) == 1
		h = plot_scatter3d([0.0], [0.0], [0.0])
		plot_volume!(h, X, Y, Z, V)
		@test ndims(h.data[end].fields[:value]) == 1
	end

	@testset "#245 scatter3d `dash`" begin
		f = plot_scatter3d(1:3, 1:3, 1:3; dash = "dash")
		@test f.data[1].fields[:line][:dash] == "dash"
		g = plot_scatter3d([[1, 2], [1, 2]], [[1, 2], [1, 2]], [[1, 2], [2, 1]]; dash = ["dot", ""])
		@test g.data[1].fields[:line][:dash] == "dot"
		@test !haskey(_r3_fields(g.data[2].fields[:line]), :dash)
		plot_scatter3d!(f, 1:3, 1:3, [3, 2, 1]; dash = "dot")
		@test f.data[end].fields[:line][:dash] == "dot"
		@test_throws ArgumentError plot_scatter3d(1:3, 1:3, 1:3; dash = "dashed")
	end

	@testset "#83/#95/#44/#104 (scatter3d) nested mode \"\" means \"lines\"" begin
		f = plot_scatter3d([[1, 2], [1, 2]], [[1, 2], [1, 2]], [[1, 2], [2, 1]]; mode = ["", "markers"])
		@test f.data[1].fields[:mode] == "lines"
		@test f.data[2].fields[:mode] == "markers"
		g = plot_scatter3d(1:2, 1:2, 1:2)
		plot_scatter3d!(g, [[1, 2], [1, 2]], [[1, 2], [1, 2]], [[1, 2], [2, 1]]; mode = [""])
		@test g.data[2].fields[:mode] == "lines"
		@test g.data[3].fields[:mode] == "lines"
		@test_throws ArgumentError plot_scatter3d(1:2, 1:2, 1:2; mode = "line")
	end

	@testset "#92 (surface) Bool matrices are sent as 0/1" begin
		for Z in (BitMatrix([true false; false true]), Matrix{Bool}([true false; false true]))
			p = plot_surface(Z)
			@test !(eltype(p.data[1].fields[:z]) <: Bool)
			s = PlotlyBase.JSON.json(p.data[1])
			@test !occursin("true", s) && !occursin("false", s)
			q = plot_surface(rand(2, 2))
			plot_surface!(q, Z)
			@test !(eltype(q.data[end].fields[:z]) <: Bool)
		end
		c = plot_surface(rand(2, 2); surfacecolor = trues(2, 2)).data[1].fields[:surfacecolor]
		@test !(eltype(c) <: Bool)
		# Non-Bool payloads keep their identity (lazy payloads).
		Z = rand(2, 2)
		@test plot_surface(Z).data[1].fields[:z] === Z
	end

	@testset "#93/#18 (3-D) range keywords are validated" begin
		@test_throws ArgumentError plot_surface(rand(3, 3); zrange = [5])
		@test_throws ArgumentError plot_scatter3d(1:3, 1:3, 1:3; zrange = [1])
		@test_throws ArgumentError plot_scatter3d(1:3, 1:3, 1:3; xrange = [1, 2, 3])
		@test_throws ArgumentError plot_quiver3d([0.0], [0.0], [0.0], [1.0], [0.0], [0.0]; yrange = [NaN, 1])
		@test_throws ArgumentError plot_mesh3d([0, 1, 0], [0, 0, 1], [0, 0, 0]; zrange = [1, 1])
		f = plot_scatter3d(1:3, 1:3, 1:3)
		@test_throws ArgumentError plot_scatter3d!(f, 1:3, 1:3, 1:3; zrange = [1])
		@test length(f.data) == 1
		@test !haskey(_r3_fields(_r3_scene(plot_surface(rand(3, 3); zrange = (0, 0)))[:zaxis]), :range)
		@test _r3_fields(_r3_scene(plot_surface(rand(3, 3); zrange = (0, 2)))[:zaxis])[:range] == [0, 2]
	end

	@testset "#239 (3-D) colorscale names resolve; unknown names throw" begin
		t = plot_surface(rand(3, 3); colorscale = "Plasma").data[1].fields
		@test t[:colorscale] == _r3_resolved("plasma")
		@test plot_surface(rand(3, 3); colorscale = "viridis").data[1].fields[:colorscale] == _r3_viridis()
		@test_throws ArgumentError plot_surface(rand(3, 3); colorscale = "NoSuchMap")
		@test_throws ArgumentError plot_mesh3d([0, 1, 0], [0, 0, 1], [0, 0, 0]; intensity = [1.0, 2, 3], colorscale = "NoSuchMap")
		@test_throws ArgumentError plot_quiver3d([0.0], [0.0], [0.0], [1.0], [0.0], [0.0]; colorscale = "NoSuchMap")
	end

	@testset "#40/#211 (scatter3d) Vector{Any} of series is multi-series" begin
		zs = []
		push!(zs, [1.0, 2.0, 3.0])
		push!(zs, [3.0, 2.0, 1.0])
		f = plot_scatter3d(1:3, 1:3, zs)
		@test length(f.data) == 2
		@test collect(f.data[2].fields[:z]) == [3.0, 2.0, 1.0]
		@test_throws ArgumentError plot_scatter3d(1:3, 1:3, Any[[1.0, 2.0, 3.0], 4.0])
	end

	@testset "#19 (3-D) LaTeXString / SubString labels" begin
		label = SubString("xx-axis", 2)
		f = plot_surface(rand(2, 2); xlabel = label, title = SubString("ttitle", 2))
		@test _r3_fields(_r3_fields(_r3_scene(f)[:xaxis])[:title])[:text] == "x-axis"
		g = plot_scatter3d(1:2, 1:2, 1:2; legend = SubString("aname", 2), color = :red)
		@test g.data[1].fields[:name] == "name"
		@test g.data[1].fields[:line][:color] == "red"
	end

	@testset "#75 (3-D) complex data is rejected" begin
		@test_throws ArgumentError plot_scatter3d(1:3, 1:3, [1.0im, 2, 3])
		@test_throws ArgumentError plot_surface(fill(1.0 + 1im, 2, 2))
		@test_throws ArgumentError plot_quiver3d([0.0], [0.0], [0.0], [1.0im], [0.0], [0.0])
		@test_throws ArgumentError plot_isosurface([0.0, 1], [0.0, 1], [0.0, 1], [1.0im, 2])
	end

	@testset "#86/#96/#105/#114/#302 (3-D) docstrings list every keyword" begin
		functions = (
			plot_surface, plot_surface!, plot_scatter3d, plot_scatter3d!, plot_quiver3d, plot_quiver3d!,
			plot_mesh3d, plot_mesh3d!, plot_isosurface, plot_isosurface!, plot_volume, plot_volume!,
			plot_streamtube, plot_streamtube!, plot_polygons3d, plot_polygons3d!, plot_wireframe,
			plot_wireframe!, plot_segments3d, plot_segments3d!, view!, scene!,
		)
		for f in functions
			doc = string(Base.Docs.doc(f))
			for m in methods(f)
				parentmodule(m) === PlotlySupply || continue
				for k in Base.kwarg_decl(m)
					name = string(k)
					endswith(name, "...") && continue
					@test (f, name, occursin(Regex("`" * name * "(`|::| =)"), doc)) == (f, name, true)
				end
			end
			@test occursin("# Examples", doc)
		end
		d = string(@doc plot_scatter3d)
		@test !occursin("must also be `Vector{Vector}`", d)
		@test !occursin("color::String = \"\"", string(@doc plot_quiver3d!))
		@test occursin("first", string(@doc plot_quiver3d))   # a colour vector uses its first entry
	end

	@testset "mutators reject `show` with a clear message" begin
		f = plot_scatter3d(1:2, 1:2, 1:2)
		err = try
			plot_scatter3d!(f, 1:2, 1:2, 1:2; show = true)
			nothing
		catch e
			e
		end
		@test err isa ArgumentError
		@test occursin("plot_scatter3d!: `show` is a constructor keyword", err.msg)
		@test length(f.data) == 1
		@test_throws ArgumentError plot_surface!(f, rand(2, 2); show = true)
		@test_throws ArgumentError plot_quiver3d!(f, [0.0], [0.0], [0.0], [1.0], [0.0], [0.0]; show = true)
		@test_throws ArgumentError plot_mesh3d!(f, [0, 1, 0], [0, 0, 1], [0, 0, 0]; show = true)
		@test_throws ArgumentError plot_surface(rand(2, 2); bogus = 1)
		@test length(f.data) == 1
	end

	# ---- v3 (threed-int) ----

	_r3_layout(fig) = (fig isa SubplotFigure ? fig.plot.layout : fig.layout).fields
	_r3_annotations(fig) = [_r3_fields(a) for a in get(_r3_layout(fig), :annotations, Any[])]
	_r3_names(fig) = [a[:name] for a in _r3_annotations(fig)]
	_r3_message(f) = try
		f()
		""
	catch e
		e isa ArgumentError ? e.msg : "not an ArgumentError: $(typeof(e))"
	end
	_r3_sf(cols = 2) = subplots(1, cols; sync = false, specs = fill(Spec(kind = "scene"), 1, cols))

	@testset "X1 (3-D) colorbar_title_side and math colorbar titles" begin
		xs, ys = 0:3, 0:2
		Z = [x + y for x in xs, y in ys]
		for side in (:top, :right, :bottom)
			g = plot_surface(xs, ys, Z; colorbar_title = "plain", colorbar_title_side = side)
			title = _r3_fields(_r3_fields(g.data[1].fields[:colorbar])[:title])
			@test title[:text] == "plain"
			@test title[:side] == String(side)
			@test isempty(_r3_names(g))
			# Math titles become a MathJax annotation beside the bar (plotly.js
			# cannot typeset colorbar titles).
			f = plot_surface(xs, ys, Z; colorbar_title = raw"$\phi$ (V)", colorbar_title_side = side)
			@test _r3_names(f) == ["plotlysupply:colorbar_title:scene:$(side)"]
			@test _r3_annotations(f)[1][:text] == "\$\\phi\\text{ (V)}\$"
			@test !haskey(_r3_fields(f.data[1].fields[:colorbar]), :title)
		end
		@test _r3_annotations(plot_surface(Z; colorbar_title = L"\phi", colorbar_title_side = :right))[1][:textangle] == -90
		@test _r3_annotations(plot_surface(Z; colorbar_title = L"\phi", colorbar_title_side = :bottom))[1][:yanchor] == "top"
		@test _r3_fields(_r3_fields(plot_surface(Z; colorbar_title = "p", colorbar_title_side = "right").data[1].fields[:colorbar])[:title])[:side] == "right"
		# Every coloured 3-D trace type.
		x4, y4, z4 = [0.0, 1, 0, 0], [0.0, 0, 1, 0], [0.0, 0, 0, 1]
		g3 = range(0, 1, length = 3)
		VX = vec([a for a in g3, b in g3, c in g3])
		VY = vec([b for a in g3, b in g3, c in g3])
		VZ = vec([c for a in g3, b in g3, c in g3])
		faces = [[0.0 0 0; 1 0 0; 0 1 0], [0.0 0 0; 1 0 0; 0 0 1]]
		builders = (
			kw -> plot_mesh3d(x4, y4, z4; i = [0, 0], j = [1, 2], k = [2, 3], intensity = [1.0, 2, 3, 4], kw...),
			kw -> plot_isosurface(VX, VY, VZ, VX .+ VY .+ VZ; kw...),
			kw -> plot_volume(VX, VY, VZ, VX .+ VY .+ VZ; kw...),
			kw -> plot_quiver3d([0.0, 1], [0.0, 1], [0.0, 1], [1.0, 1], [0.0, 1], [0.0, 1]; kw...),
			kw -> plot_streamtube(VX, VY, VZ, ones(27), zeros(27), zeros(27); kw...),
			kw -> plot_polygons3d(faces, [1.0, 2.0]; kw...),
		)
		for build in builders
			f = build((colorbar_title = L"\rho", colorbar_title_side = :right))
			@test _r3_names(f) == ["plotlysupply:colorbar_title:scene:right"]
			g = build((colorbar_title = "rho", colorbar_title_side = :bottom))
			@test _r3_fields(_r3_fields(g.data[1].fields[:colorbar])[:title])[:side] == "bottom"
		end
		# Validation (also with a uniform colour, where no bar is drawn), before
		# any change.
		@test occursin("plot_surface: `colorbar_title_side` must be :top, :right or :bottom; got :left",
			_r3_message(() -> plot_surface(Z; colorbar_title_side = :left)))
		@test_throws ArgumentError plot_surface(Z; color = "red", colorbar_title_side = :left)
		@test_throws ArgumentError plot_mesh3d(x4, y4, z4; colorbar_title_side = 1)
		f = plot_surface(Z)
		before = PlotlyBase.JSON.json(f)
		@test occursin("plot_surface!: `colorbar_title_side`", _r3_message(() -> plot_surface!(f, Z; colorbar_title_side = :left)))
		@test PlotlyBase.JSON.json(f) == before
		# A shared colour axis: a later plain title removes the math annotation.
		f = plot_surface(xs, ys, Z; coloraxis = :shared, colorbar_title = raw"$T$")
		@test _r3_names(f) == ["plotlysupply:colorbar_title:coloraxis:top"]
		plot_surface!(f, xs, ys, Z .+ 1; coloraxis = :shared, colorbar_title = "T plain")
		@test isempty(_r3_names(f))
		@test _r3_fields(_r3_fields(_r3_fields(_r3_layout(f)[:coloraxis])[:colorbar])[:title])[:text] == "T plain"
		# SubplotFigure cells, also on a second colour axis.
		sf = _r3_sf()
		plot_surface!(sf, xs, ys, Z; row = 1, col = 2, colorbar_title = raw"$\phi$", colorbar_title_side = :right)
		@test "plotlysupply:colorbar_title:scene2:right" in _r3_names(sf)
		plot_surface!(sf, xs, ys, Z; row = 1, col = 1, coloraxis = "coloraxis2", colorbar_title = raw"$\psi$")
		@test "plotlysupply:colorbar_title:coloraxis2:top" in _r3_names(sf)
		plot_surface!(sf, xs, ys, Z; row = 1, col = 1, coloraxis = :shared, colorbar_title = raw"$\chi$")
		@test "plotlysupply:colorbar_title:coloraxis:top" in _r3_names(sf)
		plot_surface!(sf, xs, ys, Z; row = 1, col = 1, coloraxis = :shared, colorbar_title = "chi plain")
		@test !("plotlysupply:colorbar_title:coloraxis:top" in _r3_names(sf))
		@test "plotlysupply:colorbar_title:coloraxis2:top" in _r3_names(sf)
		n = length(sf.plot.data)
		@test_throws ArgumentError plot_surface!(sf, Z; row = 1, col = 1, colorbar_title_side = :left)
		@test length(sf.plot.data) == n
	end

	@testset "#87/#114 (3-D) no commented-out code or dead helpers" begin
		src = read(joinpath(pkgdir(PlotlySupply), "src", "sci", "scene3d.jl"), String)
		@test !occursin(r"^\s*#\s*(fig|trace|layout|p)\s*[.\[]?\S*\s*=[^=]"m, src)
		for file in ("api.jl", joinpath("sci", "scene3d.jl"))
			text = read(joinpath(pkgdir(PlotlySupply), "src", file), String)
			@test !occursin("showlegendV", text)
			@test !occursin("_tuple_interleave", text)
		end
	end

	@testset "X13 (3-D) a legend first made by an append follows the template" begin
		f = plot_surface(rand(3, 3))
		relayout!(f; template = PlotlyBase.templates[:plotly_dark])
		plot_scatter3d!(f, [0, 1], [0, 1], [0, 1]; legend = "line")
		legend = _r3_fields(_r3_layout(f)[:legend])
		@test legend[:bgcolor] == "rgba(17,17,17,0.72)"
		@test legend[:bordercolor] == "rgba(255,255,255,0.25)"
	end

	@testset "X10 (3-D) the plot style's widths, sizes and dash/marker cycle" begin
		st = with_style(:default; linewidth = 4, marker_size = 7, cycle = :dash_marker) do
			q = plot_scatter3d(1:3, 1:3, 1:3)
			plot_scatter3d!(q, 1:3, 1:3, 3:-1:1)
			plot_scatter3d!(q, 1:3, 1:3, 3:-1:1; mode = "lines")
			plot_wireframe!(q, [0.0, 1.0], [0.0, 1.0], zeros(2, 2); rstride = 1, cstride = 1)
			plot_segments3d!(q, [0.0], [0.0], [0.0], [1.0], [1.0], [1.0]; linewidth = 2)
			q
		end
		line(i) = _r3_fields(st.data[i].fields[:line])
		marker(i) = _r3_fields(get(st.data[i].fields, :marker, Dict{Symbol, Any}()))
		@test st.data[1].fields[:mode] == "lines+markers"
		@test (line(1)[:dash], line(1)[:width], marker(1)[:symbol], marker(1)[:size]) == ("solid", 4, "circle", 7)
		@test (line(2)[:dash], marker(2)[:symbol]) == ("dash", "square")
		@test st.data[3].fields[:mode] == "lines"   # an explicit mode is kept
		@test line(4)[:width] == 4                  # wireframe: the style's width, no dash cycle
		@test !haskey(line(4), :dash)
		@test line(5)[:width] == 2                  # an explicit width is kept
		w = with_style(() -> plot_wireframe([0.0, 1.0], [0.0, 1.0], zeros(2, 2)), :default; linewidth = 3)
		@test _r3_fields(w.data[1].fields[:line])[:width] == 3
		# Without a style: plotly's scatter3d width, 1 px wireframes and segments.
		d = plot_scatter3d(1:3, 1:3, 1:3)
		plot_wireframe!(d, [0.0, 1.0], [0.0, 1.0], zeros(2, 2))
		plot_segments3d!(d, [0.0], [0.0], [0.0], [1.0], [1.0], [1.0])
		@test d.data[1].fields[:mode] == "lines"
		@test !haskey(_r3_fields(d.data[1].fields[:line]), :width)
		@test _r3_fields(d.data[2].fields[:line])[:width] == 1
		@test _r3_fields(d.data[3].fields[:line])[:width] == 1
		# The cycle restarts in every SubplotFigure cell (D20).
		sf = with_style(:default; cycle = :dash_marker) do
			s = _r3_sf()
			plot_scatter3d!(s, 1:3, 1:3, 1:3; row = 1, col = 1)
			plot_scatter3d!(s, 1:3, 1:3, 1:3; row = 1, col = 1)
			plot_scatter3d!(s, 1:3, 1:3, 1:3; row = 1, col = 2)
			s
		end
		@test [_r3_fields(t.fields[:line])[:dash] for t in sf.plot.data] == ["solid", "dash", "solid"]
	end

	@testset "Bool coordinates are sent as numbers (3-D)" begin
		b = [true, false, true]
		nobool(values) = !(eltype(values) <: Bool) && !occursin(r"true|false", PlotlyBase.JSON.json(values))
		s = plot_scatter3d(b, [1, 2, 3], BitVector(b))
		@test s.data[1].fields[:x] == [1, 0, 1] && nobool(s.data[1].fields[:x]) && nobool(s.data[1].fields[:z])
		q = plot_quiver3d(b, b, b, [1.0, 1, 1], [1.0, 1, 1], b)
		@test all(nobool(q.data[1].fields[k]) for k in (:x, :y, :z, :w))
		m = plot_mesh3d([true, false, false], [false, true, false], [false, false, true])
		@test m.data[1].fields[:x] == [1, 0, 0] && nobool(m.data[1].fields[:x])
		p = plot_polygons3d([true, false, false], [false, true, false], [false, false, true], [[1, 2, 3]])
		@test nobool(p.data[1].fields[:x])
		g = plot_segments3d([true], [false], [false], [false], [true], [true])
		@test g.data[1].fields[:x] == [1.0, 0.0, nothing]
		w = plot_wireframe([false, true], [false, true], [true false; false true])
		@test all(nobool(w.data[1].fields[k]) for k in (:x, :y, :z))
		f = plot_scatter3d(1:3, 1:3, 1:3)
		plot_scatter3d!(f, b, b, b)
		@test nobool(f.data[end].fields[:x])
		sf = _r3_sf()
		plot_scatter3d!(sf, b, b, b; row = 1, col = 2)
		@test nobool(sf.plot.data[end].fields[:y])
	end

	@testset "#19 (3-D) LaTeXString labels, titles and text" begin
		f = plot_surface(rand(2, 2); xlabel = L"x_1", zlabel = L"\lambda^2", title = L"\alpha")
		@test _r3_fields(_r3_fields(_r3_scene(f)[:xaxis])[:title])[:text] == "x<sub>1</sub>"
		@test _r3_fields(_r3_fields(_r3_scene(f)[:zaxis])[:title])[:text] == "λ<sup>2</sup>"
		@test _r3_fields(_r3_layout(f)[:title])[:text] == "\$\\alpha\$"
		g = plot_scatter3d(1:2, 1:2, 1:2; legend = L"\beta", text = [L"\gamma", "plain"])
		@test g.data[1].fields[:name] == "\$\\beta\$"
		@test g.data[1].fields[:text] == ["γ", "plain"]   # WebGL text: Unicode
		scene!(f; ylabel = L"y_2")
		@test _r3_fields(_r3_fields(_r3_scene(f)[:yaxis])[:title])[:text] == "y<sub>2</sub>"
		annotate!(f, 0.5, 0.5, 0.5, L"\gamma")   # scene annotations are SVG: MathJax
		@test _r3_fields(_r3_scene(f)[:annotations][1])[:text] == "\$\\gamma\$"
		sf = _r3_sf()
		plot_surface!(sf, rand(2, 2); row = 1, col = 2, xlabel = L"x_1")
		@test _r3_fields(_r3_fields(_r3_scene(sf, :scene2)[:xaxis])[:title])[:text] == "x<sub>1</sub>"
	end

	@testset "consistency sweep: every 3-D constructor and mutator" begin
		gx, gy = collect(0.0:3.0), collect(0.0:2.0)
		Zm = [x + y for x in gx, y in gy]
		Znan = copy(Zm)
		Znan[2, 2] = NaN
		g3 = range(0, 1, length = 3)
		VX = vec([a for a in g3, b in g3, c in g3])
		VY = vec([b for a in g3, b in g3, c in g3])
		VZ = vec([c for a in g3, b in g3, c in g3])
		VV = VX .+ VY .+ VZ
		VVnan = copy(VV)
		VVnan[5] = NaN
		mx, my, mz = [0.0, 1, 0, 0], [0.0, 0, 1, 0], [0.0, 0, 0, 1]
		faces = [[0.0 0 0; 1 0 0; 0 1 0], [0.0 0 0; 1 0 0; 0 0 1]]
		# (name, constructor, mutator, args (ranges/views), keywords (Symbol
		# colours, LaTeXString titles), args with NaN)
		cases = (
			("surface", plot_surface, plot_surface!, (0:3, 0:2, view(Zm, :, :)),
				(colorscale = :viridis, colorbar_title = L"\phi", edgecolor = :white), (gx, gy, Znan)),
			("surface Z", plot_surface, plot_surface!, (Zm,), (color = :red,), (Znan,)),
			("scatter3d", plot_scatter3d, plot_scatter3d!, (view(collect(0.0:4.0), 1:4), 1:4, view([1.0, 2, 3, 4], :)),
				(color = :red, marker_color = :blue, mode = "lines+markers", text = L"\alpha"), ([1.0, NaN, 3.0], [1.0, 2, 3], [1.0, 2, 3])),
			("quiver3d", plot_quiver3d, plot_quiver3d!, (0:1, 0:1, 0:1, [1.0, 1], [0.0, 1], view([1.0, 1], :)),
				(colorscale = :plasma, colorbar_title = L"|v|"), ([0.0, NaN], [0.0, 1], [0.0, 1], [1.0, 1], [0.0, 1], [1.0, 1])),
			("quiver3d arrow", plot_quiver3d, plot_quiver3d!, (0:1, 0:1, 0:1, [1.0, 1], [0.0, 1], [1.0, 1]),
				(style = :arrow, color = :green), ([0.0, NaN], [0.0, 1], [0.0, 1], [1.0, 1], [0.0, 1], [1.0, 1])),
			("mesh3d", plot_mesh3d, plot_mesh3d!, (mx, my, view(mz, :)),
				(i = [0, 0], j = [1, 2], k = [2, 3], intensity = 1:4, colorbar_title = L"I", edgecolor = :black, edges = true),
				([0.0, 1, NaN, 0], my, mz)),
			("isosurface", plot_isosurface, plot_isosurface!, (VX, VY, VZ, VV), (colorscale = :viridis, colorbar_title = L"V"),
				(VX, VY, VZ, VVnan)),
			("volume", plot_volume, plot_volume!, (VX, VY, VZ, view(VV, :)), (colorbar_title = L"\rho",), (VX, VY, VZ, VVnan)),
			("streamtube", plot_streamtube, plot_streamtube!, (VX, VY, VZ, ones(27), zeros(27), zeros(27)), (colorbar_title = L"s",),
				(VX, VY, VZ, ones(27), zeros(27), fill(NaN, 27))),
			("polygons3d", plot_polygons3d, plot_polygons3d!, (faces, 1:2), (colorscale = :viridis, edgecolor = :black), (faces, [1.0, NaN])),
			("polygons3d indexed", plot_polygons3d, plot_polygons3d!, (mx, my, mz, [[1, 2, 3], [1, 2, 4]], 1:2), (),
				(mx, my, mz, [[1, 2, 3], [1, 2, 4]], [NaN, 1.0])),
			("wireframe", plot_wireframe, plot_wireframe!, (0:3, 0:2, view(Zm, :, :)), (color = :blue,), (gx, gy, Znan)),
			("segments3d", plot_segments3d, plot_segments3d!, (0:1, 0:1, 0:1, 1:2, 1:2, view([1.0, 2], :)), (color = :black,),
				([0.0, NaN], [0.0, 1], [0.0, 1], [1.0, 2], [1.0, 2], [1.0, 2])),
			("segments3d edges", plot_segments3d, plot_segments3d!, (mx, my, mz, [1 2; 2 3]), (), ([0.0, NaN, 0, 0], my, mz, [1 2; 2 3])),
		)
		scene_kw = (xrange = (0, 5), yrange = [0, 5], zrange = (-1, 6), xlabel = L"x_1", ylabel = L"\mathbf{b}", zlabel = L"\lambda^2")
		axis(fig, key, name) = _r3_fields(_r3_scene(fig, key)[name])
		for (name, ctor, mut, args, kw, nanargs) in cases
			@testset "$(name)" begin
				f = ctor(args...; kw..., scene_kw...)
				@test f isa Plot
				@test _r3_fields(axis(f, :scene, :xaxis)[:title])[:text] == "x<sub>1</sub>"
				@test axis(f, :scene, :yaxis)[:range] == [0, 5]
				@test axis(f, :scene, :zaxis)[:range] == [-1, 6]
				@test ctor(args...; kw..., xrange = [0, 5], yrange = (0, 5)) isa Plot
				@test ctor(nanargs...) isa Plot
				@test_throws ArgumentError ctor(args...; bogus_keyword = 1)
				# Mutator on a Plot: errors leave the figure unchanged.
				fig = plot_scatter3d([0.0, 1.0], [0.0, 1.0], [0.0, 1.0])
				@test mut(fig, args...; kw..., scene_kw...) === nothing
				@test mut(fig, nanargs...) === nothing
				@test _r3_fields(axis(fig, :scene, :zaxis)[:title])[:text] == "λ<sup>2</sup>"
				before = PlotlyBase.JSON.json(fig; allownan = true)
				@test occursin("`show`", _r3_message(() -> mut(fig, args...; show = true)))
				@test_throws ArgumentError mut(fig, args...; bogus_keyword = 1)
				@test PlotlyBase.JSON.json(fig; allownan = true) == before
				# SubplotFigure scene cell (1, 2).
				sf = _r3_sf()
				@test mut(sf, args...; row = 1, col = 2, kw..., scene_kw...) === sf
				@test mut(sf, nanargs...; row = 1, col = 2) === sf
				@test unique(String(get(t.fields, :scene, "scene")) for t in sf.plot.data) == ["scene2"]
				@test _r3_fields(axis(sf, :scene2, :xaxis)[:title])[:text] == "x<sub>1</sub>"
				@test axis(sf, :scene2, :xaxis)[:range] == [0, 5]
				before = PlotlyBase.JSON.json(sf.plot; allownan = true)
				@test occursin("`show`", _r3_message(() -> mut(sf, args...; row = 1, col = 2, show = true)))
				@test_throws ArgumentError mut(sf, args...; row = 1, col = 2, bogus_keyword = 1)
				@test PlotlyBase.JSON.json(sf.plot; allownan = true) == before
			end
		end
		# view!, scene! and annotate! with the same kinds of input.
		f = plot_surface(Zm)
		@test view!(f; elev = 20, azim = 30) === nothing
		@test scene!(f; xrange = (0, 4), zrange = [0, 6], xlabel = L"x_1", xticks = 0:2, xticklabels = [L"a", "b", "c"],
			backgroundcolor = :lightgray) === nothing
		@test annotate!(f, 1, 1, 1, L"\alpha"; color = :red) === f
		before = PlotlyBase.JSON.json(f)
		@test_throws ArgumentError view!(f; show = true)
		@test_throws ArgumentError scene!(f; show = true)
		@test_throws ArgumentError annotate!(f, 1, 1, 1, "x"; bogus = 1)
		@test PlotlyBase.JSON.json(f) == before
		sf = _r3_sf()
		plot_surface!(sf, Zm; row = 1, col = 2)
		@test view!(sf; row = 1, col = 2, elev = 20, azim = 30) === sf
		@test scene!(sf; row = 1, col = 2, zrange = (0, 6), zlabel = L"z") === sf
		@test annotate!(sf, 1, 1, 1, L"\beta"; row = 1, col = 2) === sf
		@test _r3_fields(axis(sf, :scene2, :zaxis)[:title])[:text] == "z"
	end
end

# Wave-4 3-D items (v4 "threed"); each testset names its item id.
_v4_fields(value) = value isa PlotlyBase.PlotlyAttribute ? value.fields : value
_v4_message(f) = try
	f()
	""
catch err
	err isa ArgumentError || rethrow()
	err.msg
end
_v4_marker(trace) = _v4_fields(trace.fields[:marker])
_v4_line(trace) = _v4_fields(trace.fields[:line])
_v4_camera(p::Plot, key::Symbol = :scene) = _v4_fields(_v4_fields(p.layout.fields[key])[:camera])
_v4_xyz(value) = [Float64(_v4_fields(value)[k]) for k in (:x, :y, :z)]
_v4_copy(p::Plot) = Plot(copy(p.data), deepcopy(p.layout), p.frames; config = p.config)
function _v4_surface_data()
	xs = range(-2, 2; length = 25)
	ys = range(-1, 1; length = 21)
	return xs, ys, [exp(-x^2 - 2y^2) for x in xs, y in ys]
end
# Largest coordinate of the modelled drawing (box corners, tick labels and axis
# titles) of scene `key` in `p` exported at `size`, as a fraction of its half
# viewport, with the camera distance scaled by `scale`.
function _v4_label_extent(p::Plot, key::Symbol, size, scale::Float64 = 1.0)
	PS = PlotlySupply
	return Base.ScopedValues.with(PS._S3_EXPORT_SIZE => (Float64(size[1]), Float64(size[2]))) do
		camera = _v4_camera(p, key)
		eye = _v4_xyz(camera[:eye])
		center = haskey(camera, :center) ? _v4_xyz(camera[:center]) : zeros(3)
		offset = eye .- center
		distance = sqrt(sum(abs2, offset))
		frame = PS._s3_camera_frame(offset ./ distance, PS._s3_camera_up(camera))
		width, height = PS._s3_viewport(p, PS._s3_layout_target(p, key))
		corners, quads = PS._s3_label_layout(PS._s3_drawn_box(p, key), Tuple(center), frame, distance * scale,
			Float64(width), Float64(height), PS._s3_axis_labels(p, key), PS._s3_scene_spans(p, key))
		points = collect(Iterators.flatten((corners, Iterators.flatten(quads))))
		return maximum(point -> max(abs(point[1]) / (width / 2), abs(point[2]) / (height / 2)), points)
	end
end
# Ticks plotly.js labels on [lo, hi] with `count` automatic ticks.
function _v4_labelled(lo, hi, count)
	step = PlotlySupply._s3_plotly_tick_step(hi - lo, count)
	return floor(Int, hi / step + 1e-9) - ceil(Int, lo / step - 1e-9) + 1
end

# Whether a count above `count` (up to plotly.js's 9) labels two ticks of
# scene axis `d` of `p` on [lo, hi] with consecutive labels at least the
# widest of them plus one character apart along the axis as drawn at `size`
# (K4: the rule `_s3_cell_tick_count` follows; the counts are scanned while
# the labels stay apart, as their spacing only shrinks with the count).
function _v4_two_labels_fit(p::Plot, key::Symbol, d::Int, lo, hi, count, size)
	PS = PlotlySupply
	length_px = Base.ScopedValues.with(PS._S3_EXPORT_SIZE => (Float64(size[1]), Float64(size[2]))) do
		PS._s3_axis_pixel_lengths(p, PS._s3_layout_target(p, key), PS._s3_drawn_box(p, key))[d]
	end
	axis = _v4_fields(_v4_fields(p.layout.fields[key])[(:xaxis, :yaxis, :zaxis)[d]])
	layout_font = _v4_fields(get(p.layout.fields, :font, Dict{Symbol, Any}()))
	font = haskey(axis, :tickfont) ? _v4_fields(axis[:tickfont])[:size] : get(layout_font, :size, 12)
	char_px = PS._S3_CHAR_EM * PS._s3_tick_text_size(Float64(font))
	for n in (count + 1):9
		step = PS._s3_plotly_tick_step(hi - lo, n)
		first_tick, last_tick = ceil(lo / step - 1e-9) * step, floor(hi / step + 1e-9) * step
		chars = max(PS._s3_tick_text_chars(first_tick, step), PS._s3_tick_text_chars(last_tick, step))
		step / (hi - lo) * length_px >= (chars + 1) * char_px || return false
		_v4_labelled(lo, hi, n) >= 2 && return true
	end
	return false
end

@testset "regression: 3-D wave 4 (v4 threed)" begin
	PS = PlotlySupply

	@testset "G34 view!/scene! return nothing on a Plot" begin
		f = plot_surface(rand(3, 3))
		@test view!(f; elev = 10, azim = 20) === nothing
		@test scene!(f; aspectratio = (1, 1, 1)) === nothing
		@test _v4_fields(_v4_fields(f.layout.fields[:scene])[:aspectratio])[:x] == 1
	end

	@testset "Y7 the delegate's warnings and errors name the 3-D mutator" begin
		sf = subplots(1, 2; sync = false, specs = fill(Spec(kind = "scene"), 1, 2))
		@test_logs (:warn, r"^plot_surface!: per-subplot plot_\*! ignores figure-level keyword\(s\) \[:width\]") match_mode = :any plot_surface!(sf, rand(3, 3); row = 1, col = 1, width = 500)
		@test_logs (:warn, r"^plot_scatter3d!: per-subplot plot_\*! ignores figure-level keyword\(s\) \[:height\]") match_mode = :any plot_scatter3d!(sf, 1:3, 1:3, 1:3; row = 1, col = 2, height = 300)
		@test _v4_message(() -> plot_surface!(sf, rand(3, 3); row = 3, col = 1)) == "plot_surface!: `row` must be in 1:1; got 3."
		@test _v4_message(() -> plot_scatter3d!(sf, 1:3, 1:3, 1:3; row = 1, col = 5)) == "plot_scatter3d!: `col` must be in 1:2; got 5."
	end

	@testset "G18/G74 scatter3d marker symbols, hollow markers and edges" begin
		x = [1.0, 2, 3]
		m(; kw...) = _v4_marker(plot_scatter3d(x, x, x; mode = "markers", kw...).data[1])
		for (code, symbol) in ("o" => "circle", "." => "circle", "s" => "square", "D" => "diamond", "d" => "diamond",
			"+" => "cross", "P" => "cross", "x" => "x", "X" => "x", "diamond-open" => "diamond-open")
			@test m(marker_symbol = code)[:symbol] == symbol
		end
		@test m(marker_symbol = ".")[:size] == PS._CMN_POINT_MARKER_SIZE
		# Hollow: the open symbol in the series colour, no outline.
		hollow = m(marker_color = "none")
		@test (hollow[:symbol], hollow[:color], haskey(hollow, :line)) == ("circle-open", "#636EFA", false)
		@test m(marker_color = :none, marker_symbol = "s")[:symbol] == "square-open"
		@test m(marker_color = "none", marker_symbol = "x")[:symbol] == "x"
		ring = m(marker_color = "none", marker_line_width = 2, color = "#123456")
		@test ring[:color] == "#123456"
		@test _v4_fields(ring[:line]) == Dict(:color => "#123456", :width => 2.0)
		# A face colour gets an outline in the series colour (a white face stays visible).
		white = m(marker_color = "white", color = "blue")
		@test white[:color] == "white"
		@test _v4_fields(white[:line]) == Dict(:color => "blue", :width => PS._CMN_DEFAULT_MARKER_EDGE_WIDTH)
		edge = m(marker_line_color = "red", marker_line_width = 3)
		@test !haskey(edge, :color)
		@test _v4_fields(edge[:line]) == Dict(:color => "red", :width => 3.0)
		@test _v4_fields(m(marker_line_width = 2, color = "green")[:line])[:color] == "green"
		# Edge colours with an alpha channel are blended like line colours (G62).
		@test _v4_fields(m(marker_color = "white", marker_line_color = "rgba(0,0,0,0.5)")[:line])[:color] == "#808080"
		two = plot_scatter3d([x, x], [x, x], [x, 2x]; mode = "markers", marker_line_color = ["red", "blue"], marker_line_width = [1, 2])
		@test [_v4_fields(_v4_marker(t)[:line])[:color] for t in two.data] == ["red", "blue"]
		@test [_v4_fields(_v4_marker(t)[:line])[:width] for t in two.data] == [1.0, 2.0]
		g = plot_scatter3d(x, x, x)
		@test plot_scatter3d!(g, x, x, x; mode = "markers", marker_color = "none", marker_symbol = "D") === nothing
		@test _v4_marker(g.data[end])[:symbol] == "diamond-open"
		@test startswith(_v4_message(() -> plot_scatter3d(x, x, x; marker_symbol = "^")),
			"plot_scatter3d: `marker_symbol` must be one of \"circle\"")
		@test _v4_message(() -> plot_scatter3d(x, x, x; marker_line_width = -1)) ==
			"plot_scatter3d: `marker_line_width` must be >= 0; got -1."
		@test startswith(_v4_message(() -> plot_scatter3d(x, x, x; marker_line_color = "notacolor")),
			"plot_scatter3d: `marker_line_color`: invalid colour \"notacolor\"")
		@test startswith(_v4_message(() -> plot_scatter3d!(g, x, x, x; marker_color = "bogus")),
			"plot_scatter3d!: `marker_color`: invalid colour \"bogus\"")
		@test _v4_message(() -> plot_scatter3d(x, x, x; markevery = 0)) ==
			"plot_scatter3d: an integer `markevery` is a step and must be >= 1; got 0."
	end

	@testset "G18 scatter3d markevery" begin
		x = collect(1.0:5)
		f = plot_scatter3d(x, x, x; mode = "lines", markevery = 2, color = "red", legend = "s")
		@test length(f.data) == 2
		line, marked = f.data
		@test (line.fields[:mode], line.fields[:x], line.fields[:showlegend], haskey(line.fields, :marker)) ==
			("lines", x, false, false)
		@test (marked.fields[:mode], marked.fields[:hoverinfo], marked.fields[:name]) == ("lines+markers", "skip", "s")
		@test get(marked.fields, :showlegend, true) != false
		@test isequal(marked.fields[:x], [1.0, nothing, 3.0, nothing, 5.0, nothing])
		@test _v4_line(line)[:color] == _v4_line(marked)[:color] == "red"
		@test plot_scatter3d(x, x, x; mode = "markers", markevery = [1, 3]).data[1].fields[:x] == [1.0, 3.0]
		# A split series keeps its colour and the next series the next one.
		two = plot_scatter3d([x, x], [x, x], [x, 2x]; mode = "lines", markevery = [2, nothing])
		@test [t.fields[:mode] for t in two.data] == ["lines", "lines+markers", "lines"]
		@test [_v4_line(t)[:color] for t in two.data] == ["#636EFA", "#636EFA", "#EF553B"]
		g = plot_scatter3d(x, x, x)
		@test plot_scatter3d!(g, x, x, x; mode = "lines", markevery = 2) === nothing
		@test length(g.data) == 3
	end

	@testset "G62/G81 translucent 3-D line colours are blended over the background" begin
		tri = [[0.0 0 0; 1 0 0; 0 1 0]]
		edge(color) = only(_v4_line(t)[:color] for t in plot_polygons3d(tri; edgecolor = color).data if t.fields[:type] == "scatter3d")
		@test edge("rgba(255,255,255,0.48)") == "#FFFFFF"
		@test edge("rgba(0,0,0,0.48)") == "#858585"
		@test edge("#FF000080") == "#FF7F7F"
		@test edge(PS.Colors.RGBA(1, 0, 0, 0.5)) == "#FF8080"
		@test edge("0.5") == "#808080"
		@test edge("red") == "red"
		seg = ([0.0], [0.0], [0.0], [1.0], [1.0], [1.0])
		@test _v4_line(plot_segments3d(seg...; color = "rgba(255,0,0,0.5)").data[1])[:color] == "#FF8080"
		@test _v4_line(plot_scatter3d([1.0, 2], [1.0, 2], [1.0, 2]; color = "rgba(0,0,255,0.5)").data[1])[:color] == "#8080FF"
		@test _v4_line(plot_wireframe([0.0, 1.0], [0.0, 1.0], rand(2, 2); color = "rgba(0,0,0,0.25)").data[1])[:color] == "#BFBFBF"
		arrows = plot_quiver3d([0.0], [0.0], [0.0], [1.0], [0.0], [0.0]; style = :arrow, color = "rgba(0,128,0,0.5)")
		@test _v4_line(arrows.data[1])[:color] == "#80C080"
		s = plot_surface([0.0, 1, 2], [0.0, 1, 2], rand(3, 3); edges = true, edgecolor = "rgba(0,0,0,0.5)")
		@test _v4_fields(_v4_fields(s.data[1].fields[:contours])[:x])[:color] == "#808080"
		mesh = plot_mesh3d([0.0, 1, 0], [0.0, 0, 1], [0.0, 0, 0]; i = [0], j = [1], k = [2], edges = true,
			edgecolor = "rgba(0,0,0,0.5)")
		@test [_v4_line(t)[:color] for t in mesh.data if t.fields[:type] == "scatter3d"] == ["#808080"]
		# Cones are surfaces: the colour scale keeps the alpha channel.
		cone = plot_quiver3d([0.0], [0.0], [0.0], [1.0], [0.0], [0.0]; color = "rgba(0,128,0,0.5)")
		@test cone.data[1].fields[:colorscale] == [[0, "rgba(0,128,0,0.5)"], [1, "rgba(0,128,0,0.5)"]]
		# The background is the figure's, also in a subplot cell.
		sf = subplots(1, 2; sync = false, specs = fill(Spec(kind = "scene"), 1, 2))
		plot_segments3d!(sf, seg...; row = 1, col = 2, color = "rgba(255,0,0,0.5)")
		@test _v4_line(sf.plot.data[end])[:color] == "#FF8080"
		dark = plot_scatter3d([1.0, 2], [1.0, 2], [1.0, 2])
		relayout!(dark; paper_bgcolor = "black")
		@test plot_segments3d!(dark, seg...; color = "rgba(255,255,255,0.5)") === nothing
		@test _v4_line(dark.data[end])[:color] == "#808080"
		@test startswith(_v4_message(() -> plot_segments3d(seg...; color = "rgba(1,2)")),
			"plot_segments3d: `color`: invalid colour \"rgba(1,2)\"")
	end

	@testset "G45 documented: content outside the scene ranges" begin
		@test occursin("outside the scene's axis ranges is not drawn", string(@doc annotate!))
		for f in (plot_quiver3d, plot_segments3d, plot_scatter3d)
			@test occursin("A scene draws only what lies inside its axis ranges", string(Base.Docs.doc(f)))
		end
	end

	@testset "V3 plotly.js tick steps and cell tick counts" begin
		@test PS._s3_plotly_tick_step(4.25, 2) == 5.0
		@test PS._s3_plotly_tick_step(2.0, 1) == 5.0
		@test PS._s3_plotly_tick_step(1.0, 1) == 2.0
		@test PS._s3_plotly_tick_step(4.25, 3) == 2.0
		# log(1000)/LN10 is just below 3, as in JavaScript.
		@test PS._s3_plotly_tick_step(1000.0, 1) == 1000.0
		@test PS._s3_tick_text_chars(-0.5, 0.5) == 4
		@test PS._s3_tick_text_chars(12.0, 2.0) == 2
		@test PS._s3_tick_text_chars(10000.0, 5000.0) == 4
		@test PS._s3_tick_text_chars(0.0002, 0.0001) == 4
		xs, ys, Z = _v4_surface_data()
		f = plot_surface(xs, ys, Z)
		@test PS._s3_axis_range(f, :scene, 1, nothing) == (-2.125, 2.125)
		@test PS._s3_axis_range(plot_scatter3d([3.0], [1.0], [1.0]), :scene, 1, nothing) == (2.0, 4.0)
		@test PS._s3_axis_range(f, :scene, 1, Dict(:range => [0, 5])) == (0.0, 5.0)
		# Two ticks over 4.25 label only 0; three label -2, 0 and 2 once the
		# axis is long enough to keep "-2" and "0" apart.
		@test _v4_labelled(-2.125, 2.125, 2) == 1
		@test [PS._s3_cell_tick_count(f, :scene, 1, nothing, L, 2, 12.0) for L in (30.0, 60.0, 100.0)] == [2, 3, 3]
		@test PS._s3_cell_tick_count(f, :scene, 1, Dict(:type => "log"), 100.0, 2, 12.0) == 2
		@test PS._s3_cell_tick_count(f, :scene, 1, nothing, 400.0, 9, 12.0) == 9
	end

	@testset "V3 export viewport leaves room for colorbars" begin
		xs, ys, Z = _v4_surface_data()
		# 2 xpad + thickness + outline/2 + gap + "0.5" (3 × 0.56 × 12 px) wide,
		# at x = 1.02 of the plot area: r = (0.02·650 + bar + 12) / 1.02.
		bar = 2 * 10 + 30 + 0.5 + 4 + 3 * 0.56 * 12
		f = plot_surface(xs, ys, Z)
		r = PS._s3_colorbar_right_margin(f, 700.0, 50.0, 50.0)
		@test r ≈ (0.02 * 650 + bar + 12) / 1.02 atol = 0.01
		@test PS._s3_colorbar_right_margin(plot_surface(xs, ys, Z; colorbar_title = "amplitude", colorbar_title_side = :right),
			700.0, 50.0, 50.0) ≈ (0.02 * 650 + bar + 1.4 * 12 + 12) / 1.02 atol = 0.01
		@test PS._s3_colorbar_right_margin(plot_surface(xs, ys, Z; showscale = false), 700.0, 50.0, 50.0) == 50.0
		horizontal = plot_surface(xs, ys, Z)
		horizontal.data[1].fields[:colorbar] = attr(orientation = "h")
		@test PS._s3_colorbar_right_margin(horizontal, 700.0, 50.0, 50.0) == 50.0
		# The viewport is the plot area the finalizer's margins leave (W6), with
		# the colorbar's room on the right.
		width, height = Base.ScopedValues.with(PS._S3_EXPORT_SIZE => (700.0, 500.0)) do
			PS._s3_viewport(f, PS._s3_layout_target(f, :scene))
		end
		m = PS._fin_margins(f.layout, PS._fin_collect_axes(f), 700.0, 500.0, Dict{Symbol, Any}(), ())
		@test width ≈ 700 - m.l - PS._s3_colorbar_right_margin(f, 700.0, m.l, m.r)
		@test height ≈ 500 - m.t - m.b
		@test PS._s3_colorbar_right_margin(f, 700.0, m.l, m.r) > m.r
		# Outside an export the figure's own size is used: here none is set, so
		# the active style's default size (700 x 500 under :default, Z69).
		@test PS._style_default_figure_size() == (700, 500)
		@test PS._s3_viewport(f, PS._s3_layout_target(f, :scene)) == (width, height)
	end

	@testset "G72/G82/V3 export refit of scene cameras and cell ticks" begin
		xs, ys, Z = _v4_surface_data()
		f = plot_surface(xs, ys, Z; xlabel = "Material scale α", ylabel = "Time step Δt", zlabel = "Frequency ratio R")
		before = PlotlyBase.JSON.json(f)
		camera0 = _v4_camera(f)
		offset0 = _v4_xyz(camera0[:eye]) .- (haskey(camera0, :center) ? _v4_xyz(camera0[:center]) : zeros(3))
		# The figure is framed for its own size when it is built (W6): an export
		# at that size has nothing to refit.
		@test PS._s3_refit_scenes!(_v4_copy(f), f, (700, 500)) === false
		@test 0.97 < _v4_label_extent(f, :scene, (700, 500)) <= 1
		target = _v4_copy(f)
		@test PS._s3_refit_scenes!(target, f, (900, 350)) === true
		@test PlotlyBase.JSON.json(f) == before
		camera = _v4_camera(target)
		eye = _v4_xyz(camera[:eye])
		center = _v4_xyz(camera[:center])
		offset = eye .- center
		# The direction is kept; the drawing, labels included, uses the viewport.
		@test offset ./ sqrt(sum(abs2, offset)) ≈ offset0 ./ sqrt(sum(abs2, offset0)) atol = 1e-9
		@test 0.97 < _v4_label_extent(target, :scene, (900, 350)) <= 1
		@test _v4_label_extent(target, :scene, (900, 350), 0.97) > 1
		# Without `pan` the camera centre returns to the origin.
		fixed = _v4_copy(f)
		PS._s3_refit_scenes!(fixed, f, (700, 500); pan = false)
		@test !haskey(_v4_camera(fixed), :center)
		@test _v4_label_extent(fixed, :scene, (700, 500)) <= 1
		# A camera the user placed is left alone.
		user = plot_surface(xs, ys, Z)
		view!(user; elev = 30, azim = 40, distance = 3)
		user_copy = _v4_copy(user)
		PS._s3_refit_scenes!(user_copy, user, (900, 350))   # (its tick counts follow the size)
		@test _v4_camera(user_copy) == _v4_camera(user)
		# A 1x3 grid at 900x350: every scene fits its cell, labels included,
		# and its x and y axes label two ticks whenever two labels fit (K4).
		sf = subplots(1, 3; sync = false, specs = fill(Spec(kind = "scene"), 1, 3))
		for c in 1:3
			plot_surface!(sf, xs, ys, Z .* c; row = 1, col = c, xlabel = "x", ylabel = "y", zlabel = "height")
		end
		grid = _v4_copy(sf.plot)
		@test PS._s3_refit_scenes!(grid, sf.plot, (900, 350)) === true
		for key in (:scene, :scene2, :scene3)
			@test 0.9 < _v4_label_extent(grid, key, (900, 350)) <= 1
			scene = _v4_fields(grid.layout.fields[key])
			counts = [_v4_fields(scene[axis])[:nticks] for axis in (:xaxis, :yaxis, :zaxis)]
			@test all(n -> 2 <= n <= 9, counts)
			for (d, (lo, hi)) in ((1, (-2.125, 2.125)), (2, (-1.0625, 1.0625)))
				@test _v4_labelled(lo, hi, counts[d]) >= 2 || !_v4_two_labels_fit(grid, key, d, lo, hi, counts[d], (900, 350))
			end
		end
		@test _v4_message(() -> PS._s3_refit_scenes!(_v4_copy(f), f, (0, 500))) ==
			"_s3_refit_scenes!: `size` must be (width, height) in px; got (0, 500)."
		@test _v4_message(() -> PS._s3_refit_scenes!(f, f, (700, 500))) ==
			"_s3_refit_scenes!: `target` must have its own layout (it is written in place)."
	end
end

# Wave-5 3-D items (v5 "threed"); each testset names its item id.
_v5_scene(p::Plot, key::Symbol = :scene) = _v4_fields(p.layout.fields[key])
_v5_axis(p::Plot, key::Symbol, axis::Symbol) = _v4_fields(_v5_scene(p, key)[axis])
_v5_center(camera) = haskey(camera, :center) ? _v4_xyz(camera[:center]) : zeros(3)
_v5_offset(p::Plot, key::Symbol = :scene) = (c = _v4_camera(p, key); _v4_xyz(c[:eye]) .- _v5_center(c))
_v5_distance(p::Plot, key::Symbol = :scene) = sqrt(sum(abs2, _v5_offset(p, key)))
_v5_width(p::Plot, key::Symbol) = (d = _v4_fields(_v5_scene(p, key)[:domain]); d[:x][2] - d[:x][1])
# The size a scene axis draws its tick labels at: its `tickfont.size`, else
# (plotly.js's inheritance) the figure font size, else plotly's 12.
function _v5_tickfont(p::Plot, key::Symbol, axis::Symbol)
	axis_fields = _v5_axis(p, key, axis)
	haskey(axis_fields, :tickfont) && return _v4_fields(axis_fields[:tickfont])[:size]
	font = get(p.layout.fields, :font, nothing)
	return font === nothing ? 12 : get(_v4_fields(font), :size, 12)
end
_v5_scene_sf(rows, cols) = subplots(rows, cols; sync = false, specs = fill(Spec(kind = "scene"), rows, cols))
# Run `f` under `style`; `with_style` restores the previous style afterwards
# (`set_default_style!()` without arguments would keep `style` active).
_v5_with_style(f, style) = with_style(f, style)

@testset "regression: 3-D wave 5 (v5 threed)" begin
	PS = PlotlySupply
	xs, ys, Z = _v4_surface_data()

	@testset "W6 identical cells give identical scenes (topo_torus layout)" begin
		# Three equal scene cells sharing one colour axis whose colorbar the
		# finalizer places (beside the last cell drawn so far, then beside the
		# row), above a full-width 2-D row; also under a style with colorbar
		# defaults (topo_torus's), whose styled shared bar must not lose its
		# placement and leave the middle cell narrowed.
		for style in (:default, PlotStyle(; tick_fontsize = 9))
			with_style(style) do
				sf = subplots(2, 3; sync = false, height_ratios = [2, 1],
					specs = [Spec(kind = "scene") Spec(kind = "scene") Spec(kind = "scene"); Spec(colspan = 3) missing missing])
				for c in 1:3
					plot_surface!(sf, xs, ys, Z; row = 1, col = c, shared_coloraxis = true, crange = (0, 1))
					view!(sf; row = 1, col = c, elev = 33, azim = -61)
				end
				colorbar!(sf; coloraxis = :shared, len = 0.3, y = 0.78)
				plot_heatmap!(sf, 1:4, 1:3, rand(4, 3); row = 2, col = 1, showscale = false)
				p = sf.plot
				keys3 = (:scene, :scene2, :scene3)
				widths = [_v5_width(p, k) for k in keys3]
				@test maximum(widths) - minimum(widths) < 1e-9
				distances = [_v5_distance(p, k) for k in keys3]
				@test maximum(distances) / minimum(distances) - 1 < 1e-6
				@test all(k -> _v5_offset(p, k) ./ _v5_distance(p, k) ≈ _v5_offset(p, :scene) ./ _v5_distance(p, :scene), keys3)
				for axis in (:xaxis, :yaxis, :zaxis)
					@test length(unique(get(_v5_axis(p, k, axis), :nticks, nothing) for k in keys3)) == 1
					@test length(unique(PlotlyBase.JSON.json(get(_v5_axis(p, k, axis), :tickfont, nothing)) for k in keys3)) == 1
				end
			end
		end
	end

	@testset "W6/Z45 framed live, at the layout size and at another size" begin
		f = plot_surface(xs, ys, Z; xlabel = "x", ylabel = "y", zlabel = "height")
		# A constructor returns the figure framed (labels included) for its size.
		@test PS._s3_finalize_scenes!(f) === false
		@test 0.97 < _v4_label_extent(f, :scene, (700, 500)) <= 1
		@test _v4_label_extent(f, :scene, (700, 500), 0.97) > 1
		# savefig at the layout size renders the figure itself; at another size
		# a copy framed for that size.
		@test PS._export_source(f, PS._normalize_export_options(f, (width = 700, height = 500))) === f
		other = PS._export_source(f, PS._normalize_export_options(f, (width = 900, height = 350)))
		@test other !== f
		@test 0.97 < _v4_label_extent(other, :scene, (900, 350)) <= 1
		@test _v4_label_extent(other, :scene, (900, 350), 0.97) > 1
		# Mutations keep it framed: data, axis titles (Z45), ranges, the size.
		plot_scatter3d!(f, [0.0, 4.0], [0.0, 1.0], [0.0, 2.0])
		@test PS._s3_finalize_scenes!(f) === false
		@test 0.97 < _v4_label_extent(f, :scene, (700, 500)) <= 1
		d0 = _v5_distance(f)
		# (Titles that fit the 232 px tall viewport at 900 x 350: a 40-character
		# z title, about 314 px long at 14 px, overflows at any distance.)
		zlabel!(f, "A long z title")
		xlabel!(f, "A long x axis title")
		# (Longer titles never bring the camera closer; the distance is found to
		# 2e-4, so a small change may not show in it.)
		@test _v5_distance(f) >= d0 * (1 - 2e-4)
		@test PS._s3_finalize_scenes!(f) === false
		@test 0.97 < _v4_label_extent(f, :scene, (700, 500)) <= 1
		zrange!(f, (0, 3))
		@test PS._s3_finalize_scenes!(f) === false
		@test 0.97 < _v4_label_extent(f, :scene, (700, 500)) <= 1
		figsize!(f, 900, 350)
		@test PS._s3_finalize_scenes!(f) === false
		@test 0.97 < _v4_label_extent(f, :scene, (900, 350)) <= 1
		@test PS._export_source(f, PS._normalize_export_options(f, NamedTuple())) === f
		# The same in a scene cell of a SubplotFigure.
		sf = _v5_scene_sf(1, 2)
		plot_surface!(sf, xs, ys, Z; row = 1, col = 2)
		d0 = _v5_distance(sf.plot, :scene2)
		xlabel!(sf, "A long x title"; row = 1, col = 2)
		@test _v5_distance(sf.plot, :scene2) > d0
		@test PS._s3_finalize_scenes!(sf.plot) === false
		@test 0.97 < _v4_label_extent(sf.plot, :scene2, (700, 500)) <= 1
		ylabel!(sf, ""; row = 1, col = 2)
		zrange!(sf, (0, nothing); row = 1, col = 2)
		@test PS._s3_finalize_scenes!(sf.plot) === false
		@test 0.97 < _v4_label_extent(sf.plot, :scene2, (700, 500)) <= 1
		@test _v4_message(() -> PS._s3_finalize_scenes!(_v4_copy(f), (0, 500))) ==
			"_s3_finalize_scenes!: `size` must be (width, height) in px; got (0, 500)."
		@test _v4_message(() -> PS._s3_finalize_scenes!(_v4_copy(f), (700, NaN))) ==
			"_s3_finalize_scenes!: `size` must be (width, height) in px; got (700, NaN)."
		# Scenes PlotlySupply did not frame (no mark) are left alone.
		raw = Plot(PlotlyBase.GenericTrace("surface"; z = Z))
		@test PS._s3_finalize_scenes!(raw, (700, 500)) === false
		@test !haskey(raw.layout.fields, :scene)
	end

	@testset "W6 an elongated scene seen nearly end-on is centred and fills its viewport" begin
		# The camera centre is moved to centre the drawing; close to a long
		# box the first pan step overshoots (labels near the eye), which used
		# to make the search stop at a distance that left a fifth of the
		# viewport empty.
		h = plot_scatter3d([0.0, 1.0], [0.0, 1.0], [0.0, 1.0]; aspectmode = "data", zrange = (0, 1))
		view!(h; elev = 20, azim = 10)
		plot_scatter3d!(h, [0.0, 9.0], [0.0, 1.0], [0.0, 1.0])
		@test 0.97 < _v4_label_extent(h, :scene, (700, 500)) <= 1
		@test _v4_label_extent(h, :scene, (700, 500), 0.97) > 1
		@test PS._s3_finalize_scenes!(h) === false
		# The same in a cell, at another size.
		sf = _v5_scene_sf(1, 2)
		plot_scatter3d!(sf, [0.0, 9.0], [0.0, 1.0], [0.0, 1.0]; row = 1, col = 2, aspectmode = "data")
		view!(sf; row = 1, col = 2, elev = 20, azim = 10)
		other = PS._export_source(sf.plot, PS._normalize_export_options(sf.plot, (width = 900, height = 350)))
		@test 0.97 < _v4_label_extent(other, :scene2, (900, 350)) <= 1
	end

	@testset "W6 a small cell gives its box room for the labels (no title cut off by the viewport)" begin
		# 7.16 in wide, three columns: the fixed pixel offsets of plotly.js's tick
		# labels and titles leave a box of under half the cell; the old floor of
		# half the cell left the y title outside the viewport.
		with_style(:ieee) do
			sf = subplots(1, 3; sync = false, specs = [Spec(kind = "scene") Spec(kind = "scene") Spec(kind = "scene")])
			for c in 1:3
				plot_surface!(sf, xs, ys, Z; row = 1, col = c, xlabel = "x", ylabel = "y", zlabel = "z", showscale = false)
			end
			figsize!(sf, :ieee; columns = 2, aspect = 0.32)
			size_px = (sf.plot.layout.fields[:width], sf.plot.layout.fields[:height])
			for key in (:scene, :scene2, :scene3)
				@test 0.97 < _v4_label_extent(sf.plot, key, size_px) <= 1
			end
			@test PS._s3_finalize_scenes!(sf.plot) === false
		end
	end

	@testset "W6 a user camera is kept; zoom scales the fitted distance" begin
		g = plot_surface(xs, ys, Z)
		relayout!(g; scene_camera_center = attr(x = 0.1, y = 0.0, z = 0.0))
		eye = _v4_xyz(_v4_camera(g)[:eye])
		plot_scatter3d!(g, [0.0, 1.0], [0.0, 1.0], [0.0, 1.0])
		@test _v5_center(_v4_camera(g)) == [0.1, 0.0, 0.0]
		@test _v4_xyz(_v4_camera(g)[:eye]) == eye
		h = plot_surface(xs, ys, Z)
		relayout!(h; scene_camera_eye = attr(x = 0.5, y = -2.0, z = 1.0))
		plot_scatter3d!(h, [0.0, 1.0], [0.0, 1.0], [0.0, 1.0])
		@test _v4_xyz(_v4_camera(h)[:eye]) == [0.5, -2.0, 1.0]
		PS._s3_finalize_scenes!(h, (900, 350))   # (its tick counts follow the size)
		@test _v4_xyz(_v4_camera(h)[:eye]) == [0.5, -2.0, 1.0]
		k = plot_surface(xs, ys, Z; width = 1100, height = 800)   # axes long enough for plotly's own tick counts
		view!(k; elev = 30, azim = -60)
		auto = _v5_distance(k)
		view!(k; elev = 30, azim = -60, zoom = 1.5)
		@test _v5_distance(k) ≈ auto / 1.5 rtol = 1e-6
		# The zoom survives an export at another size: the distance fitted there
		# divided by 1.5, so the drawing overflows the viewport.
		opts = PS._normalize_export_options(k, (width = 900, height = 350))
		unzoomed = plot_surface(xs, ys, Z; width = 1100, height = 800)
		view!(unzoomed; elev = 30, azim = -60)
		at = PS._export_source(k, opts)
		# (the tick counts of the short axes at 900 x 350 follow the zoomed axes' length, so the labels differ a little)
		@test _v5_distance(at) ≈ _v5_distance(PS._export_source(unzoomed, opts)) / 1.5 rtol = 0.1
		@test _v4_label_extent(at, :scene, (900, 350)) > 1.2
	end

	@testset "W6 scene tick and title fonts follow the style" begin
		_v5_with_style(PlotStyle(; tick_fontsize = 9, label_fontsize = 11)) do
			sf = subplots(1, 2; sync = false, specs = [Spec(kind = "scene") Spec()])
			plot_surface!(sf, xs, ys, Z; row = 1, col = 1, xlabel = "x")
			plot_scatter!(sf, 1:3, 1:3; row = 1, col = 2)
			p = sf.plot
			# gl3d draws scene tick text tickfont.size^2/12 px large: 9 px wants
			# sqrt(12 * 9); axis titles are drawn at their size.
			for axis in (:xaxis, :yaxis, :zaxis)
				@test _v5_tickfont(p, :scene, axis) ≈ sqrt(12 * 9)
			end
			@test _v4_fields(_v4_fields(_v5_axis(p, :scene, :xaxis)[:title])[:font])[:size] == 11
			two_d = [k for k in keys(p.layout.fields) if occursin(r"^xaxis\d*$", String(k))]
			@test !isempty(two_d)
			@test all(k -> _v4_fields(_v4_fields(p.layout.fields[k])[:tickfont])[:size] == 9, two_d)
			# Repeated finalizing does not compound; a size the user writes is
			# compensated in turn.
			@test PS._s3_finalize_scenes!(p) === false
			relayout!(p; scene_xaxis_tickfont_size = 20)
			plot_surface!(sf, xs, ys, Z; row = 1, col = 1)
			@test _v5_tickfont(p, :scene, :xaxis) ≈ sqrt(12 * 20)
			@test _v5_tickfont(p, :scene, :yaxis) ≈ sqrt(12 * 9)
		end
		# Without a style the scene ticks are drawn at the figure font size.
		f = plot_surface(xs, ys, Z)
		@test _v5_tickfont(f, :scene, :zaxis) ≈ 12
		relayout!(f; font = attr(size = 16))
		view!(f; elev = 20, azim = 30)
		@test _v5_tickfont(f, :scene, :zaxis) ≈ sqrt(12 * 16)
	end

	@testset "W6 perf guard: framing reads each trace's data once per axis" begin
		big = _v5_scene_sf(1, 3)
		Zb = [sin(i / 9) * cos(j / 7) for i in 1:250, j in 1:250]
		for c in 1:3
			plot_surface!(big, Zb; row = 1, col = c, xlabel = "x", zlabel = "z")
		end
		PS._s3_finalize_scenes!(_v4_copy(big.plot), (900, 350))   # compile
		framed = _v4_copy(big.plot)
		elapsed = @elapsed PS._s3_finalize_scenes!(framed, (800, 450))
		@test elapsed < 1.0
		@test PS._s3_finalize_scenes!(framed, (800, 450)) === false
	end

	@testset "Z69 the framing size falls back to the style's default size" begin
		_v5_with_style(PlotStyle(; width = 350, aspect = 0.8)) do
			@test PS._style_default_figure_size() == (350, 280)
			g = plot_surface(xs, ys, Z)
			delete!(g.layout.fields, :width)
			delete!(g.layout.fields, :height)
			m = PS._fin_margins(g.layout, PS._fin_collect_axes(g), 350.0, 280.0, Dict{Symbol, Any}(), ())
			w, h = PS._s3_viewport(g, PS._s3_layout_target(g, :scene))
			@test w ≈ 350 - m.l - PS._s3_colorbar_right_margin(g, 350.0, m.l, m.r)
			@test h ≈ 280 - m.t - m.b
		end
	end

	@testset "Z55 one-sided ranges on the 3-D constructor and mutator keywords" begin
		lo, hi = extrema(Z)
		top = hi + (hi - lo) / 32   # the open end: data end widened by 1/32 (zrange!)
		a = plot_surface(xs, ys, Z; zrange = (0, nothing))
		b = plot_surface(xs, ys, Z)
		zrange!(b, (0, nothing))
		@test _v5_axis(a, :scene, :zaxis)[:range] ≈ [0, top]
		@test _v5_axis(a, :scene, :zaxis)[:range] == _v5_axis(b, :scene, :zaxis)[:range]
		@test _v5_scene(a)[:aspectmode] == "manual"   # the range is pinned (Y26)
		s = plot_scatter3d([0.0, 2.0], [0.0, 1.0], [0.5, 3.0]; xrange = (nothing, 5))
		@test _v5_axis(s, :scene, :xaxis)[:range] ≈ [-2 / 32, 5]
		# A mutator resolves against all the scene's data.
		plot_scatter3d!(s, [0.0, 4.0], [0.0, 1.0], [0.0, 1.0]; zrange = (-1, nothing))
		@test _v5_axis(s, :scene, :zaxis)[:range] ≈ [-1, 3 + 3 / 32]
		scene!(s; yrange = (nothing, 2))
		@test _v5_axis(s, :scene, :yaxis)[:range] ≈ [-1 / 32, 2]
		# SubplotFigure cells: the open end comes from the cell's data.
		sf = _v5_scene_sf(1, 2)
		plot_scatter3d!(sf, [0.0, 1.0], [0.0, 1.0], [0.0, 8.0]; row = 1, col = 2)
		plot_surface!(sf, xs, ys, Z; row = 1, col = 2, zrange = (-1, nothing))
		@test _v5_axis(sf.plot, :scene2, :zaxis)[:range] ≈ [-1, 8 + 8 / 32]
		# A reversed axis keeps its direction; the bounds are in the order the
		# axis is drawn, as zrange! takes them.
		r = plot_scatter3d([0.0, 2.0], [0.0, 1.0], [0.0, 4.0])
		relayout!(r; scene_zaxis_autorange = "reversed")
		r2 = plot_scatter3d([0.0, 2.0], [0.0, 1.0], [0.0, 4.0])
		relayout!(r2; scene_zaxis_autorange = "reversed")
		scene!(r; zrange = (1, nothing))
		zrange!(r2, (1, nothing))
		@test _v5_axis(r, :scene, :zaxis)[:range] ≈ [1, -4 / 32]
		@test _v5_axis(r, :scene, :zaxis)[:range] == _v5_axis(r2, :scene, :zaxis)[:range]
		# On a log axis the fixed bound is a data value, as with xrange!.
		l = plot_scatter3d([1.0, 100.0], [0.0, 1.0], [0.0, 1.0])
		relayout!(l; scene_xaxis_type = "log")
		l2 = plot_scatter3d([1.0, 100.0], [0.0, 1.0], [0.0, 1.0])
		relayout!(l2; scene_xaxis_type = "log")
		scene!(l; xrange = (10, nothing))
		xrange!(l2, (10, nothing))
		@test _v5_axis(l, :scene, :xaxis)[:range] ≈ _v5_axis(l2, :scene, :xaxis)[:range]
		@test _v5_axis(l, :scene, :xaxis)[:range][1] ≈ 1
		@test startswith(_v4_message(() -> scene!(l; xrange = (-1, nothing))),
			"scene!: `xrange` bounds on a logarithmic scene axis")
		# Errors name the call and leave the figure unchanged.
		before = PlotlyBase.JSON.json(s)
		@test startswith(_v4_message(() -> plot_scatter3d!(s, [0.0, 1.0], [0.0, 1.0], [0.0, 1.0]; xrange = (100, nothing))),
			"plot_scatter3d!: `range` = (100, nothing) leaves no room for the data on the x axis")
		@test PlotlyBase.JSON.json(s) == before
		@test startswith(_v4_message(() -> plot_surface(xs, ys, Z; zrange = (missing, 1))),
			"plot_surface: `zrange`: an open bound of a one-sided limit is written `nothing`")
		@test occursin("has none yet", _v4_message(() -> scene!(_v5_scene_sf(1, 2); row = 1, col = 1, zrange = (0, nothing))))
		# (nothing, nothing) is the automatic range.
		@test !haskey(_v5_axis(plot_surface(xs, ys, Z; zrange = (nothing, nothing)), :scene, :zaxis), :range)
	end

	@testset "Z61 3-D traces and colour axes take the style's colorbar defaults" begin
		g = [0.0, 1.0]
		V = [x + y + z for x in g, y in g, z in g]
		_v5_with_style(PlotStyle(; tick_fontsize = 9, label_fontsize = 11, axis_linewidth = 1.5)) do
			styled(bar) = (b = _v4_fields(bar); _v4_fields(b[:tickfont])[:size] == 9 &&
				_v4_fields(_v4_fields(b[:title])[:font])[:size] == 11 && b[:outlinewidth] == 1.5)
			f = plot_surface(xs, ys, Z; colorbar_title = "c")
			plot_surface!(f, xs, ys, Z .+ 1; colorbar_title = "d")
			plot_isosurface!(f, g, g, g, V)
			plot_volume!(f, g, g, g, V)
			plot_mesh3d!(f, [0.0, 1, 0], [0.0, 0, 1], [0.0, 0, 0]; intensity = [0.0, 1, 2])
			plot_quiver3d!(f, g, g, g, g, g, g)
			plot_streamtube!(f, g, g, g, V, V, V)
			@test length(f.data) == 7
			@test all(t -> styled(t.fields[:colorbar]), f.data)
			@test _v4_fields(_v4_fields(f.data[2].fields[:colorbar])[:title])[:text] == "d"
			# SubplotFigure cells, and a colour axis a mutator creates.
			sf = _v5_scene_sf(1, 2)
			plot_surface!(sf, xs, ys, Z; row = 1, col = 1)
			@test styled(sf.plot.data[1].fields[:colorbar])
			plot_surface!(sf, xs, ys, Z; row = 1, col = 2, shared_coloraxis = true)
			plot_surface!(sf, xs, ys, Z; row = 1, col = 1, shared_coloraxis = true)
			@test styled(_v4_fields(sf.plot.layout.fields[:coloraxis])[:colorbar])
		end
	end

	@testset "Z63 3-D colour keywords are checked as colours" begin
		x = [0.0, 1.0]
		# A matplotlib grey level is drawn as its hex colour.
		@test _v4_line(plot_scatter3d(x, x, x; color = "0.35").data[1])[:color] == "#595959"
		@test _v4_line(plot_scatter3d(x, x, x; color = :red).data[1])[:color] == "red"
		@test _v4_line(plot_scatter3d(x, x, x; color = PS.Colors.RGB(1, 0, 0)).data[1])[:color] == "#FF0000"
		# Wrong types are ArgumentErrors naming the call and the keyword.
		@test _v4_message(() -> plot_scatter3d(x, x, x; color = 3.5)) ==
			"plot_scatter3d: `color` must be a colour string, Symbol or Colors.jl Colorant (or a vector of them, one per series); got Float64."
		@test _v4_message(() -> plot_scatter3d([x, x], [x, x], [x, x]; marker_color = ["red", 2])) ==
			"plot_scatter3d: `marker_color[2]` must be a colour string, Symbol or Colors.jl Colorant (or a vector of them, one per series); got Int64."
		@test _v4_message(() -> plot_quiver3d(x, x, x, x, x, x; color = 3.5)) ==
			"plot_quiver3d: `color` must be a colour string, Symbol or Colors.jl Colorant; got Float64."
		# Colours are checked also where they are not drawn.
		@test startswith(_v4_message(() -> plot_surface(xs, ys, Z; edgecolor = "notacolor")),
			"plot_surface: `edgecolor`: invalid colour \"notacolor\"")
		@test startswith(_v4_message(() -> plot_mesh3d([0.0, 1, 0], [0.0, 0, 1], [0.0, 0, 0]; edgecolor = "nope")),
			"plot_mesh3d: `edgecolor`: invalid colour \"nope\"")
		f = plot_scatter3d(x, x, x)
		before = PlotlyBase.JSON.json(f)
		for key in (:bgcolor, :bordercolor, :arrowcolor)
			@test startswith(_v4_message(() -> annotate!(f, 0.5, 0.5, 0.5, "t"; (key => "notacolor",)...)),
				"annotate!: `$(key)`: invalid colour \"notacolor\"")
		end
		@test PlotlyBase.JSON.json(f) == before
		annotate!(f, 0.5, 0.5, 0.5, "t"; bgcolor = "0.9")
		@test _v4_fields(only(_v5_scene(f)[:annotations]))[:bgcolor] == "#E6E6E6"
	end

	@testset "Z44 scene-grid legends: clear of the scenes; one figure legend dedupes" begin
		build() = begin
			sf = _v5_scene_sf(1, 3)
			for c in 1:3
				plot_surface!(sf, xs, ys, Z .* c; row = 1, col = c, xlabel = "x", ylabel = "y", zlabel = "height",
					showscale = false)
				plot_scatter3d!(sf, collect(xs), zeros(length(xs)), fill(2.0 * c, length(xs)); row = 1, col = c,
					legend = "ridge", color = "black")
			end
			sf
		end
		sf = build()
		p = sf.plot
		area = PS._s3_plot_area(p)
		plot_w, plot_h = area.width - area.l - area.r, area.height - area.t - area.b
		for key in (:scene, :scene2, :scene3)
			ridge = only(t for t in p.data if get(t.fields, :scene, "scene") == String(key) && get(t.fields, :name, "") == "ridge")
			id = string(get(ridge.fields, :legend, "legend"))
			box = _v4_fields(p.layout.fields[Symbol(id)])
			# Each cell legend lists its own cell's entry, at the cell's top right.
			@test (box[:xanchor], box[:yanchor], get(box, :xref, "paper"), get(box, :yref, "paper")) == ("right", "top", "paper", "paper")
			w, h = PS._legend_box_size(p, id)
			legend = (area.l + box[:x] * plot_w - w, area.t + (1 - box[:y]) * plot_h, area.l + box[:x] * plot_w, area.t + (1 - box[:y]) * plot_h + h)
			# The drawing (box corners, tick labels, titles) stays out of it.
			camera = _v4_camera(p, key)
			center = _v5_center(camera)
			offset = _v4_xyz(camera[:eye]) .- center
			distance = sqrt(sum(abs2, offset))
			target = PS._s3_layout_target(p, key)
			vw, vh = PS._s3_viewport(p, target)
			corners, quads = PS._s3_label_layout(PS._s3_drawn_box(p, key), Tuple(center),
				PS._s3_camera_frame(offset ./ distance, PS._s3_camera_up(camera)), distance, vw, vh,
				PS._s3_axis_labels(p, key), PS._s3_scene_spans(p, key))
			cx = area.l + plot_w * target.xdomain[1] + vw / 2
			cy = area.t + plot_h * (1 - target.ydomain[2]) + vh / 2
			points = [(cx + q[1], cy - q[2]) for q in Iterators.flatten((corners, Iterators.flatten(quads)))]
			drawing = (minimum(first, points), minimum(last, points), maximum(first, points), maximum(last, points))
			@test drawing[3] <= legend[1] || drawing[2] >= legend[4]
			# ... and still fills the rest of its cell.
			@test drawing[3] - drawing[1] > 0.6 * vw || drawing[4] - drawing[2] > 0.6 * vh
		end
		# One figure legend for the grid lists the identical entries once.
		set_legend!(sf; position = :outside_bottom)
		shown = [t for t in sf.plot.data if get(t.fields, :name, "") == "ridge" && get(t.fields, :showlegend, true) != false]
		@test length(shown) == 1
		@test PS._s3_finalize_scenes!(sf.plot) === false
	end
end

# ── Wave 6 (v6 threed): scenes in grid cells fill them; labels apart ─────────

# The modelled drawing of every scene of `fig` as exported with the options
# `kw` (the layout size when empty): per scene key the viewport (cell) size,
# the span of the union of the box and all label rectangles, the share of the
# cell that union spans in the dimension that limits it (`fill`: the larger of
# its two shares), whether it lies inside
# the cell, the intersecting label rectangles with their (axis, kind) tags and
# the title placements. Positions in px from the cell centre, y up
# (`_s3_label_layout_tagged` at the camera written).
function _v6_drawing(fig; kw...)
	PS = PlotlySupply
	p = fig isa SubplotFigure ? fig.plot : fig
	options = PS._normalize_export_options(p, NamedTuple(kw))
	src = PS._export_source(p, options)
	size = (Float64(options.width), Float64(options.height))
	out = Dict{Symbol, Any}()
	Base.ScopedValues.with(PS._S3_EXPORT_SIZE => size) do
		for key in keys(src.layout.fields)
			(key isa Symbol && occursin(PS._S3_SCENE_KEY, String(key))) || continue
			target = PS._s3_layout_target(src, key)
			scene = src.layout.fields[key]
			camera = PS._cmn_mapping_get(scene, :camera)
			eye = PS._s3_vector3(PS._cmn_mapping_get(camera, :eye))
			center = PS._s3_vector3(PS._cmn_mapping_get(camera, :center))
			distance = PS._s3_norm(eye .- center)
			frame = PS._s3_camera_frame((eye .- center) ./ distance, PS._s3_camera_up(camera))
			w, h = PS._s3_viewport(src, target)
			mark = PS._s3_mark(scene)
			own = mark !== nothing && any(!isempty, mark.titles)
			corners, quads, tags, placed = PS._s3_label_layout_tagged(PS._s3_drawn_box(src, key), Tuple(center), frame,
				distance, w, h, PS._s3_axis_labels(src, key), PS._s3_scene_spans(src, key); own = own)
			xs = vcat(first.(corners), [pt[1] for q in quads for pt in q])
			ys = vcat(last.(corners), [pt[2] for q in quads for pt in q])
			hits = [(tags[i], tags[j]) for i in eachindex(quads) for j in (i + 1):length(quads)
				if PS._s3_quads_intersect(quads[i], quads[j]; tolerance = PS._S3_LABEL_TOUCH_PX)]
			span = (maximum(xs) - minimum(xs), maximum(ys) - minimum(ys))
			fill = max(span[1] / w, span[2] / h)
			inside = minimum(xs) >= -w / 2 - 0.5 && maximum(xs) <= w / 2 + 0.5 &&
				minimum(ys) >= -h / 2 - 0.5 && maximum(ys) <= h / 2 + 0.5
			out[key] = (; viewport = (w, h), span, fill, inside, hits, placed, own, mark)
		end
	end
	return out
end

function _v6_topo_cell()
	sf = subplots(1, 2; sync = false, specs = [Spec(kind = "scene") Spec()], width_ratios = [1.25, 1],
		horizontal_spacing = 0.1)
	α = range(0.8, 1.4; length = 15)
	τ = range(0, 0.125; length = 15)
	R = [(1 - 0.55 * (a - 1)) * (1 + 1.6 * t^2 * a) for a in α, t in τ]
	plot_surface!(sf, collect(α), collect(τ), R; row = 1, col = 1)
	scene!(sf; row = 1, col = 1, aspectratio = (1.30, 1.0, 0.85), showbackground = false,
		xlabel = "Material scale \$\\alpha\$", ylabel = "Time step \$\\Delta t/T_h\$", zlabel = "Frequency ratio \$R\$")
	view!(sf; row = 1, col = 1, elev = 24, azim = -61)
	θ = range(0, 2π; length = 61)
	plot_scatter!(sf, cos.(θ), sin.(θ); row = 1, col = 2)
	return sf
end

const _V6_TOPO_EXPORT = (width = 6.6, height = 2.0, units = :in, dpi = 200, tight = true)

@testset "regression: 3-D wave 6 (v6 threed)" begin
	PS = PlotlySupply

	@testset "V4 scenes in cells fill them, labels never overlap (the projection model)" begin
		cases = Pair{String, Any}[]
		# (a) three long rotated axis titles in a small cell (topo_response (a))
		push!(cases, "topo_response" => (_v6_topo_cell(), _V6_TOPO_EXPORT))
		# (b) three scenes of one row at Nature double-column width, one colour bar
		xs = range(-2, 2; length = 21)
		Z(a) = [exp(-(x^2 + y^2) / a) * cos(2x) * cos(2y) for x in xs, y in xs]
		nature = with_style(:nature) do
			w = journal_width(:nature; columns = 2, units = :px)
			sf = subplots(1, 3; sync = false, width = w, height = 0.36w, specs = fill(Spec(kind = "scene"), 1, 3))
			for (c, a) in enumerate((1.0, 2.0, 4.0))
				plot_surface!(sf, xs, xs, Z(a); row = 1, col = c, shared_coloraxis = true, xlabel = "\$x\$", ylabel = "\$y\$",
					zlabel = "\$u\$", aspectmode = "cube")
				view!(sf; row = 1, col = c, elev = 25, azim = -55)
			end
			colorbar!(sf; coloraxis = :shared, title = "\$u\$", title_side = :right)
			sf
		end
		push!(cases, "nature_1x3" => (nature, NamedTuple()))
		# (c) a single column export: one scene at the IEEE column width
		ieee = with_style(:ieee) do
			w = journal_width(:ieee; columns = 1, units = :px)
			plot_surface(xs, xs, Z(2.0); width = w, height = 0.8w, xlabel = "x", ylabel = "y", zlabel = "z")
		end
		push!(cases, "ieee_single" => (ieee, NamedTuple()))
		# (d) scenes beside a 2-D panel
		mixed = subplots(1, 3; sync = false, width = 900, height = 300,
			specs = [Spec(kind = "scene") Spec() Spec(kind = "scene")])
		plot_surface!(mixed, xs, xs, Z(2.0); row = 1, col = 1, xlabel = "x", ylabel = "y", zlabel = "z")
		plot_scatter!(mixed, collect(xs), Z(2.0)[:, 10]; row = 1, col = 2)
		plot_surface!(mixed, xs, xs, Z(2.0); row = 1, col = 3, xlabel = "x", ylabel = "y", zlabel = "z")
		push!(cases, "mixed_scene_xy" => (mixed, NamedTuple()))
		for (name, (fig, kw)) in cases
			drawing = _v6_drawing(fig; kw...)
			@test !isempty(drawing)
			for (key, d) in drawing
				@test (name, key, d.fill >= 0.8) == (name, key, true)
				@test (name, key, d.inside) == (name, key, true)
				@test (name, key, d.hits) == (name, key, [])
			end
		end
		# the identical cells of the row are drawn identically (Q39)
		d = _v6_drawing(nature)
		scenes = sort(collect(keys(d)); by = string)
		@test length(scenes) == 3
		@test all(k -> isapprox(collect(d[k].viewport), collect(d[scenes[1]].viewport); atol = 1e-6) &&
		isapprox(collect(d[k].span), collect(d[scenes[1]].span); atol = 1e-6), scenes)
	end

	@testset "titles PlotlySupply draws itself: annotations at the projected axis, settled, restored" begin
		sf = _v6_topo_cell()
		d = _v6_drawing(sf; _V6_TOPO_EXPORT...)[:scene]
		@test d.own
		# TeX drops the source space of `\Delta t` (v7 tm-tex-plain-spaces).
		@test d.mark.titles == ("Material scale α", "Time step Δt/T<sub>h</sub>", "Frequency ratio R")
		@test length(d.placed) == 3
		# the live figure (framed for the layout size) carries the same
		figsize!(sf, 6.6, 2.0; units = :in)
		layout = sf.plot.layout.fields
		names = [PS._cmn_mapping_get(a, :name) for a in layout[:annotations]]
		for letter in ("x", "y", "z")
			@test "plotlysupply:scene3d:scene:title:$letter" in names
		end
		for axis in (:xaxis, :yaxis, :zaxis)
			@test _r3_fields(_r3_fields(_r3_fields(layout[:scene])[axis])[:title])[:text] == PS._S3_TITLE_HIDDEN
		end
		one = [a for a in layout[:annotations] if PS._cmn_mapping_get(a, :name) == "plotlysupply:scene3d:scene:title:x"][1]
		@test PS._cmn_mapping_get(one, :xref) == "paper" && PS._cmn_mapping_get(one, :showarrow) === false
		@test 0 <= PS._cmn_mapping_get(one, :x) <= 1 && 0 <= PS._cmn_mapping_get(one, :y) <= 1
		# settled: nothing is written by another pass, a savefig changes nothing
		@test PS._finalize_figure!(sf) === false
		@test PS._s3_finalize_scenes!(sf.plot) === false
		before = PlotlyBase.JSON.json(sf.plot.layout.fields)
		mktempdir() do dir
			savefig(sf, joinpath(dir, "own.png"))
		end
		@test PlotlyBase.JSON.json(sf.plot.layout.fields) == before
		# a camera of the user's gets the scene's own titles back
		view!(sf; row = 1, col = 1, elev = 24, azim = -61, distance = 6.0)
		names = [PS._cmn_mapping_get(a, :name) for a in get(sf.plot.layout.fields, :annotations, [])]
		@test !any(n -> n isa AbstractString && startswith(n, "plotlysupply:scene3d:"), names)
		@test _r3_fields(_r3_fields(_r3_fields(sf.plot.layout.fields[:scene])[:zaxis])[:title])[:text] == "Frequency ratio R"
		@test all(isempty, PS._s3_mark(sf.plot.layout.fields[:scene]).titles)
		@test PS._s3_finalize_scenes!(sf.plot) === false
	end

	@testset "_s3_wrap_title and _s3_quads_intersect" begin
		@test PS._s3_wrap_title("Material scale α") == ("Material<br>scale α", 8)
		@test PS._s3_wrap_title("Frequency ratio R") == ("Frequency<br>ratio R", 9)
		@test PS._s3_wrap_title("Time step Δ t/T<sub>h</sub>") !== nothing
		@test PS._s3_wrap_title("Energy") === nothing
		@test PS._s3_wrap_title("a<br>b c") === nothing
		@test PS._s3_wrap_title("\$a b\$") === nothing
		@test PS._s3_wrap_title(" lone") === nothing
		sq(x, y, s = 1.0) = ((x, y), (x + s, y), (x + s, y + s), (x, y + s))
		@test PS._s3_quads_intersect(sq(0, 0), sq(0.5, 0.5))
		@test !PS._s3_quads_intersect(sq(0, 0), sq(2, 0))
		@test !PS._s3_quads_intersect(sq(0, 0), sq(1, 0))
		@test !PS._s3_quads_intersect(sq(0, 0), sq(0.9, 0.9); tolerance = 0.2)
		@test PS._s3_quads_intersect(sq(0, 0), sq(0.5, 0.5); tolerance = 0.2)
	end

	@testset "label pads: the asset reads them, the model writes and reads them" begin
		layout = Layout()
		@test !PS._s3_write_pads!(layout, :scene, PS._S3_GL_DEFAULT_PADS)
		@test PS._s3_write_pads!(layout, :scene, (8.0, 12.5))
		@test layout.fields[:meta][Symbol("plotlysupply:gl3d")][:scene] == [8.0, 12.5]
		@test !PS._s3_write_pads!(layout, :scene, (8.0, 12.5))
		p = Plot(layout)
		@test PS._s3_scene_pads(p, :scene) == (8.0, 12.5)
		@test PS._s3_scene_pads(p, :scene2) == PS._S3_GL_DEFAULT_PADS
		@test PS._s3_write_pads!(layout, :scene, PS._S3_GL_DEFAULT_PADS)
		@test !haskey(layout.fields, :meta)
		# the user's own meta is kept; a meta that is not a mapping is left alone
		layout = Layout()
		layout.fields[:meta] = Dict{Any, Any}("mine" => 1)
		@test PS._s3_write_pads!(layout, :scene, (8.0, 12.5))
		@test layout.fields[:meta]["mine"] == 1
		@test PS._s3_write_pads!(layout, :scene, PS._S3_GL_DEFAULT_PADS)
		@test layout.fields[:meta] == Dict{Any, Any}("mine" => 1)
		layout = Layout()
		layout.fields[:meta] = "text"
		@test !PS._s3_write_pads!(layout, :scene, (8.0, 12.5))
		@test layout.fields[:meta] == "text"
		# the patched Plotly.js: the seam occurs once and the patch reads the record
		source = read(PS._plotlyjs_asset_path(), String)
		@test count(PS._PLOTLYJS_GL3D_PAD_SEAM, source) == 1
		@test occursin("plotlysupply:gl3d", PS._patch_plotlyjs_math_fonts(source))
		# the scenes of a figure framed by PlotlySupply carry compact pads
		f = _v6_topo_cell()
		figsize!(f, 6.6, 2.0; units = :in)
		@test PS._s3_scene_pads(f.plot, :scene)[1] < PS._S3_GL_TICK_PAD
		@test PS._s3_finalize_scenes!(f.plot) === false
	end

	@testset "Z92 corner tick labels: one end tick of one axis is dropped, tracked, never stale" begin
		xs = range(-1, 1; length = 31)
		Zs = [sqrt(max(1 - x^2 - y^2, 0.0)) for x in xs, y in xs]
		make() = plot_surface(xs .* 0.5, xs .* 0.5, 2 .* Zs .- 1; aspectmode = "data", xlabel = "x", ylabel = "y", zlabel = "z")
		f = make()
		axes = (:xaxis, :yaxis, :zaxis)
		mark = PS._s3_mark(f.layout.fields[:scene])
		trimmed = [d for d in 1:3 if !isempty(mark.tickvals[d])]
		@test length(trimmed) == 1
		d = only(trimmed)
		values = _r3_fields(_r3_fields(f.layout.fields[:scene])[axes[d]])[:tickvals]
		@test collect(Float64, values) == collect(mark.tickvals[d])
		@test issorted(values) && length(values) >= 2
		@test isempty(_v6_drawing(f)[:scene].hits)
		@test PS._finalize_figure!(f) === false
		# data that moves the range re-derives the tick values: never a stale list
		plot_scatter3d!(f, [0.0, 3.0], [0.0, 3.0], [0.0, 5.0])
		mark2 = PS._s3_mark(f.layout.fields[:scene])
		scene2 = _r3_fields(f.layout.fields[:scene])
		for e in 1:3
			axis = _r3_fields(scene2[axes[e]])
			tv = get(axis, :tickvals, nothing)
			if isempty(mark2.tickvals[e])
				@test tv === nothing
			else
				@test collect(Float64, tv) == collect(mark2.tickvals[e])
				range = PS._s3_axis_range(f, :scene, e, axis)
				@test all(v -> range[1] - 1e-9 <= v <= range[2] + 1e-9, mark2.tickvals[e])
			end
		end
		@test PS._s3_finalize_scenes!(f) === false
		# a tick placement of the user's is never touched
		g = make()
		scene!(g; zticks = [-1.0, 0.0, 1.0], xticks = [-0.5, 0.0, 0.5])
		mg = PS._s3_mark(g.layout.fields[:scene])
		@test isempty(mg.tickvals[1]) && isempty(mg.tickvals[3])
		@test collect(Float64, _r3_fields(_r3_fields(g.layout.fields[:scene])[:zaxis])[:tickvals]) == [-1.0, 0.0, 1.0]
		@test PS._s3_finalize_scenes!(g) === false
		# plotly.js's step inside the range
		@test PS._s3_nice_ticks((-1.0625, 1.0625), 5) == ([-1.0, -0.5, 0.0, 0.5, 1.0], 0.5)
		@test PS._s3_nice_ticks((0.0, 0.0), 5)[1] == Float64[]
	end

	@testset "Q18 identical scene cells stay identical when one colour bar is shared" begin
		xs = range(-2, 2; length = 21)
		sf = subplots(1, 3; sync = false, width = 900, height = 330, specs = fill(Spec(kind = "scene"), 1, 3))
		for c in 1:3
			plot_surface!(sf, xs, xs, [exp(-(x^2 + y^2)) for x in xs, y in xs]; row = 1, col = c, shared_coloraxis = true,
				aspectmode = "cube")
			view!(sf; row = 1, col = c, elev = 25, azim = -55)
		end
		colorbar!(sf; coloraxis = :shared, title = "u", title_side = :right)
		d = _v6_drawing(sf)
		scenes = sort(collect(keys(d)); by = string)
		@test length(scenes) == 3
		@test all(k -> isapprox(collect(d[k].viewport), collect(d[scenes[1]].viewport); atol = 1e-6) &&
		isapprox(collect(d[k].span), collect(d[scenes[1]].span); atol = 1e-6), scenes)
		widths = [(dm = _r3_fields(_r3_fields(sf.plot.layout.fields[k])[:domain]); dm[:x][2] - dm[:x][1]) for k in scenes]
		@test maximum(widths) - minimum(widths) < 1e-9
	end

	@testset "a second framing pass is cheap (own titles + corner ticks)" begin
		sf = _v6_topo_cell()
		figsize!(sf, 6.6, 2.0; units = :in)
		PS._s3_finalize_scenes!(sf.plot)
		t = @elapsed PS._s3_finalize_scenes!(sf.plot)
		@test t < 2.0
	end
end

# ── Wave 7 (release fix round, "threed") ─────────────────────────────────────
# threed-f01/vm-09 (framing settles), f04, f05, f07, f08, lw02 and the framing
# memo. Each fails on 45446e8.
@testset "wave 7 threed" begin
	PS = PlotlySupply
	mesh() = plot_mesh3d([0.0, 1, 0, 0], [0.0, 0, 1, 0], [0.0, 0, 0, 1];
		i = [0, 0, 0, 1], j = [1, 2, 3, 2], k = [2, 3, 1, 3], intensity = [1.0, 2, 3, 4])
	grid_fig(style, rows, cols) = with_style(style) do
		sf = subplots(rows, cols; sync = false, specs = fill(Spec(kind = "scene"), rows, cols))
		xs = collect(range(-2, 2; length = 31)); ys = collect(range(-1, 1; length = 21))
		Z = [exp(-x^2 - 4y^2) for x in xs, y in ys]
		for r in 1:rows, c in 1:cols
			plot_surface!(sf, xs, ys, Z; row = r, col = c)
		end
		sf
	end

	@testset "f01/vm-09: the framing settles under journal styles" begin
		for style in (:default, :ieee, :nature)
			fig = with_style(mesh, style)
			@test [PS._finalize_figure!(fig) for _ in 1:3] == [false, false, false]
			before = _r3_json(fig)
			PS._finalize_figure!(fig)
			@test _r3_json(fig) == before
			# What is drawn is clear: no two labels of the scene overlap.
			@test PS._s3_drawn_score(fig, :scene)[1] == 0
		end
		for (style, rows, cols) in ((:ieee, 1, 2), (:ieee, 2, 2), (:nature, 1, 3))
			sf = grid_fig(style, rows, cols)
			fig = sf.plot
			@test [PS._finalize_figure!(fig) for _ in 1:3] == [false, false, false]
			a = _r3_json(fig)
			PS._finalize_figure!(fig)
			@test _r3_json(fig) == a
		end
	end

	@testset "f01: the same input gives the same framing, at any export size" begin
		for size in ((500.0, 400.0), (700.0, 500.0), (333.0, 251.0))
			first_copy = deepcopy(with_style(mesh, :ieee))
			second_copy = deepcopy(with_style(mesh, :ieee))
			PS._s3_finalize_scenes!(first_copy, size)
			PS._s3_finalize_scenes!(second_copy, size)
			@test _r3_json(first_copy) == _r3_json(second_copy)
			@test !PS._s3_finalize_scenes!(first_copy, size)
		end
	end

	@testset "framing memo: a settled scene is not framed again" begin
		fig = with_style(mesh, :ieee)
		PS._finalize_figure!(fig)
		hit = minimum(@allocated(PS._s3_finalize_scenes!(fig)) for _ in 1:3)
		empty!(PS._S3_FIT_MEMO)
		PS._s3_finalize_scenes!(fig)   # warm and refill
		empty!(PS._S3_FIT_MEMO)
		miss = @allocated PS._s3_finalize_scenes!(fig)
		@test hit < miss / 4
		@test !PS._s3_finalize_scenes!(fig)
		# A change of what the framing reads is noticed.
		eye_before = PS._cmn_mapping_get(fig.layout[:scene][:camera], :eye)
		relayout!(fig, width = 420, height = 300)
		PS._finalize_figure!(fig)
		@test PS._cmn_mapping_get(fig.layout[:scene][:camera], :eye) != eye_before
		xlabel_before = PS._s3_drawn_score(fig, :scene)
		@test !PS._finalize_figure!(fig)
		# Another size on a copy re-frames it.
		copy_plot = deepcopy(fig)
		@test PS._s3_finalize_scenes!(copy_plot, (900.0, 600.0))
	end

	@testset "f05: matrix-shaped coordinates raise ArgumentError, not MethodError" begin
		m = reshape([1.0, 2, 3], 3, 1)
		for bad in (m, [1.0 2 3]', transpose([1.0 2 3]), [1.0 4; 2 5; 3 6], [1.0 2 3; 4 5 6]')
			err = try plot_scatter3d(bad, bad, bad); nothing catch e; e end
			@test err isa ArgumentError
			@test startswith(err.msg, "plot_scatter3d: ")
		end
		fig = plot_scatter3d([1.0, 2], [1.0, 2], [1.0, 2])
		n = length(fig.data)
		err = try plot_scatter3d!(fig, m, m, m); nothing catch e; e end
		@test err isa ArgumentError && startswith(err.msg, "plot_scatter3d!: ")
		@test length(fig.data) == n
	end

	@testset "f07: 3-D legend names go through mathtext" begin
		x = [0.0, 1, 2]; y = [0.0, 1, 0]; z = [0.0, 0, 1]
		name(f) = f.data[1].fields[:name]
		cut = "cut \$y=0\$"
		expected = PS._label(cut)
		@test occursin("\\text{cut", expected)
		@test name(plot_scatter3d(x, y, z; legend = cut)) == expected
		@test name(plot_segments3d([0.0], [0.0], [0.0], [1.0], [1.0], [1.0]; legend = cut)) == expected
		X = [0.0 1; 0 1]; Y = [0.0 0; 1 1]; Z = [0.0 1; 1 0]
		@test name(plot_wireframe(X, Y, Z; legend = cut)) == expected
		@test name(plot_quiver3d(x, y, z, x, y, z; style = :arrow, legend = cut)) == expected
		@test name(plot_mesh3d(x, y, z; i = [0], j = [1], k = [2], legend = cut)) == expected
		@test plot_scatter3d(x, y, z; legend = "line 1\nline 2").data[1].fields[:name] == PS._label("line 1\nline 2")
		fig = plot_scatter3d(x, y, z)
		n = length(fig.data)
		for f in (() -> plot_scatter3d(x, y, z; legend = "cost \$5"),
			() -> plot_scatter3d!(fig, x, y, z; legend = "cost \$5"),
			() -> plot_wireframe(X, Y, Z; legend = "cost \$5"),
			() -> plot_mesh3d(x, y, z; i = [0], j = [1], k = [2], legend = "cost \$5"))
			err = try f(); nothing catch e; e end
			@test err isa ArgumentError
		end
		@test length(fig.data) == n
		# 2-D and 3-D agree.
		@test name(plot_scatter3d(x, y, z; legend = cut)) == plot_scatter(x, y; legend = cut).data[1].fields[:name]
	end

	@testset "f04: a 3-D call on a Cartesian plot raises before the figure changes" begin
		X = [0.0 1; 0 1]; Y = [0.0 0; 1 1]; Z = [0.0 1; 1 0]
		x = [0.0, 1, 2]; y = [0.0, 1, 0]; z = [0.0, 0, 1]
		calls = (
			f -> plot_surface!(f, X, Y, Z),
			f -> plot_scatter3d!(f, x, y, z),
			f -> plot_mesh3d!(f, x, y, z; i = [0], j = [1], k = [2]),
			f -> plot_quiver3d!(f, x, y, z, x, y, z),
			f -> plot_wireframe!(f, X, Y, Z),
			f -> plot_segments3d!(f, [0.0], [0.0], [0.0], [1.0], [1.0], [1.0]),
			f -> plot_polygons3d!(f, [0.0, 1, 0], [0.0, 0, 1], [0.0, 0, 0], [[1, 2, 3]]),
		)
		for call in calls
			fig = plot_scatter([1, 2, 3], [1, 4, 9])
			before = _r3_json(fig)
			err = try call(fig); nothing catch e; e end
			@test err isa ArgumentError
			@test occursin("not a 3-D scene", err.msg)
			@test _r3_json(fig) == before
		end
		# A scene figure still takes more 3-D traces.
		fig = plot_scatter3d(x, y, z)
		@test plot_surface!(fig, X, Y, Z) === nothing
		@test length(fig.data) == 2
	end

	@testset "f08: an end-on axis hides its tick labels, a later view shows them" begin
		fig = plot_scatter3d([0.0, 1, 0.5], [0.0, 1, 0.5], [0.0, 1, 0.5])
		axis(f, a) = _r3_fields(_r3_scene(f)[a])
		view!(fig; elev = 90, azim = -90, projection = "orthographic")
		@test get(axis(fig, :zaxis), :showticklabels, nothing) == false
		@test get(axis(fig, :xaxis), :showticklabels, nothing) === nothing
		@test get(axis(fig, :yaxis), :showticklabels, nothing) === nothing
		view!(fig; elev = 30, azim = -60)
		@test get(axis(fig, :zaxis), :showticklabels, nothing) === nothing
		# elev = 0, azim = 0 looks along x
		view!(fig; elev = 0, azim = 0)
		@test get(axis(fig, :xaxis), :showticklabels, nothing) == false
		@test get(axis(fig, :zaxis), :showticklabels, nothing) === nothing
		# The user's own choice wins both ways.
		g = plot_scatter3d([0.0, 1], [0.0, 1], [0.0, 1])
		scene!(g; zticks = [0, 1])
		relayout!(g, scene_zaxis_showticklabels = true)
		view!(g; elev = 90, azim = -90)
		@test axis(g, :zaxis)[:showticklabels] == true
		@test !PS._finalize_figure!(fig)
	end

	@testset "lw02: label pads are written copy-on-write" begin
		x = collect(range(0.0, 2pi; length = 12))
		U = [sin(a) * cos(b) for a in x, b in x]
		fig = plot_surface(x, x, U)
		old_meta = fig.layout.fields[:meta]
		old_record = PS._s3_pads_record(fig.layout)
		old_pads = deepcopy(old_record)
		for pads in ((8.0, 16.0), (9.5, 17.0))
			PS._s3_write_pads!(fig.layout, :scene, pads)
			@test PS._s3_scene_pads(fig, :scene) == pads
		end
		# The record is copied on write: the record that existed before is
		# untouched. `meta` itself is written in place like every finalizer
		# record (`_fin_meta_set!`), so a reference into the layout taken
		# before shows the figure's meta as it is now (layout_merge_preservation);
		# a staged run owns its `meta` first.
		@test old_record == old_pads
		@test PS._s3_pads_record(fig.layout)[:scene] == [9.5, 17.0]
		@test _r3_json(old_meta) == _r3_json(fig.layout.fields[:meta])
		stage = deepcopy(fig.layout)
		shared_record = PS._s3_pads_record(stage)
		PS._s3_write_pads!(stage, :scene, (7.0, 15.0))
		@test PS._s3_scene_pads(PlotlyBase.Plot(GenericTrace[], stage), :scene) == (7.0, 15.0)
		@test shared_record[:scene] == [9.5, 17.0]
		@test PS._s3_scene_pads(fig, :scene) == (9.5, 17.0)
		# The append-only fast path: a staged run gets its own `meta` (and
		# records), so the pads it writes never reach the live figure early.
		live_meta = fig.layout.fields[:meta]
		staged = deepcopy(fig.layout)
		staged.fields[:meta] = live_meta   # shared, as the fast path stages it
		PS._fin_own_meta!(staged)
		PS._s3_write_pads!(staged, :scene, (6.0, 14.0))
		@test PS._s3_scene_pads(fig, :scene) == (9.5, 17.0)
		@test _r3_json(live_meta) == _r3_json(fig.layout.fields[:meta])
	end
end

@testset "v8 r1 threed" begin
	PS = PlotlySupply
	settled(fig) = (j = _r3_json(fig); !PS._finalize_figure!(fig) && _r3_json(fig) == j)
	arg_error(f, prefix) = (e = try f(); nothing catch err; err end; e isa ArgumentError && startswith(e.msg, prefix))

	@testset "apib-09: plot_wireframe of an empty grid draws nothing instead of a BoundsError" begin
		for (x, y, Z) in ((Float64[], Float64[], zeros(0, 0)), ([0.0], Float64[], zeros(1, 0)), (Float64[], [0.0, 1], zeros(0, 2)))
			fig = plot_wireframe(x, y, Z)
			t = fig.data[1].fields
			@test isempty(t[:x]) && isempty(t[:y]) && isempty(t[:z])
			@test settled(fig)
			g = plot_wireframe([0.0, 1], [0.0, 1], [0.0 1; 1 0])
			@test plot_wireframe!(g, x, y, Z) === nothing
			@test length(g.data) == 2 && isempty(g.data[2].fields[:x])
		end
		# A non-empty grid is unchanged: every stride-th line plus the last.
		@test PS._s3_stride_lines(5, 2) == [1, 3, 5]
		@test PS._s3_stride_lines(0, 3) == Int[]
		@test PS._s3_stride_lines(4, 0) == Int[]
	end

	@testset "errors-inputs-11: a non-array surfacecolor is an ArgumentError" begin
		Z = [1.0 2; 3 4]
		for bad in (:abc, missing, sin, "abc", 1.5)
			@test arg_error(() -> plot_surface(Z; surfacecolor = bad), "plot_surface: ")
			fig = plot_surface(Z)
			before = _r3_json(fig)
			@test arg_error(() -> plot_surface!(fig, Z; surfacecolor = bad), "plot_surface!: ")
			@test _r3_json(fig) == before
		end
		# An empty array still means "no colour array".
		@test !haskey(plot_surface(Z; surfacecolor = Float64[]).data[1].fields, :surfacecolor)
		@test plot_surface(Z; surfacecolor = [1.0 0; 0 1]).data[1].fields[:surfacecolor] == [1.0 0; 0 1]
	end

	@testset "errors-inputs-12: scene range bounds must suit the scene axis" begin
		Z = [1.0 2; 3 4]
		bad_bounds = (("a", "b"), (1 + 2im, 2), (Dates.Date(2020), Dates.Date(2021)), (Dates.Day(1), Dates.Day(2)),
			('a', 'b'), (Dates.Time(1), Dates.Time(2)))
		for r in bad_bounds
			@test arg_error(() -> plot_surface(Z; zrange = r), "plot_surface: ")
			@test arg_error(() -> plot_surface([1.0, 2], [1.0, 2], Z; xrange = r), "plot_surface: ")
			fig = plot_surface(Z)
			before = _r3_json(fig)
			@test arg_error(() -> zrange!(fig, r), "zrange!: ")
			@test arg_error(() -> plot_surface!(fig, Z; yrange = r), "plot_surface!: ")
			@test arg_error(() -> scene!(fig; zrange = r), "scene!: ")
			@test _r3_json(fig) == before
			s = plot_scatter3d([1.0, 2], [1.0, 2], [1.0, 2])
			@test arg_error(() -> xrange!(s, r), "xrange!: ")
		end
		# Numbers stay valid; a scene axis of dates takes dates.
		@test _r3_scene(plot_surface(Z; zrange = (0, 5)))[:zaxis][:range] == [0, 5]
		d = plot_scatter3d([Dates.Date(2020, 1, k) for k in 1:3], [1.0, 2, 3], [1.0, 2, 3])
		xrange!(d, (Dates.Date(2020, 1, 1), Dates.Date(2020, 1, 5)))
		@test _r3_scene(d)[:xaxis][:range] == [Dates.Date(2020, 1, 1), Dates.Date(2020, 1, 5)]
		@test arg_error(() -> xrange!(d, ("a", "b")), "xrange!: ")
		# On a subplot cell too.
		sf = subplots(1, 2; sync = false, specs = [Spec(kind = "scene") Spec(kind = "scene")])
		plot_surface!(sf, Z; row = 1, col = 2)
		@test arg_error(() -> zrange!(sf, ("a", "b"); row = 1, col = 2), "zrange!: ")
	end

	@testset "threed-live-09: view! with the default zoom undoes an earlier orthographic zoom" begin
		aspect(f) = (s = _r3_scene(f); a = get(s, :aspectratio, nothing);
			(get(s, :aspectmode, nothing), a === nothing ? nothing : round.((a[:x], a[:y], a[:z]); digits = 9)))
		xs = range(-2, 2; length = 21); ys = range(-1, 1; length = 11)
		G = [exp(-x^2 - 4y^2) for x in xs, y in ys]
		fresh = plot_surface(xs, ys, G)
		view!(fresh; elev = 90, azim = -90, projection = "orthographic")
		fig = plot_surface(xs, ys, G)
		view!(fig; elev = 90, azim = -90, projection = "orthographic", zoom = 2)
		zoomed = aspect(fig)
		@test zoomed[1] == "manual" && maximum(zoomed[2]) ≈ 2
		view!(fig; elev = 90, azim = -90, projection = "orthographic", zoom = 2)
		@test aspect(fig) == zoomed                 # repeats do not compound
		view!(fig; elev = 90, azim = -90, projection = "orthographic")
		@test aspect(fig) == aspect(fresh)          # zoom 1: as on a fresh figure
		@test _r3_json(fig)["layout"]["scene"]["camera"] == _r3_json(fresh)["layout"]["scene"]["camera"]
		view!(fig; elev = 90, azim = -90, projection = "orthographic", zoom = 3)
		view!(fig; elev = 30, azim = -60, projection = "perspective")
		p2 = plot_surface(xs, ys, G)
		view!(p2; elev = 30, azim = -60, projection = "perspective")
		@test aspect(fig) == aspect(p2)
		@test settled(fig)
		# A user's manual aspect from before the zoom comes back; one set after it is kept.
		u = plot_surface(xs, ys, G)
		scene!(u; aspectratio = (1, 1, 0.5))
		view!(u; projection = "orthographic", zoom = 2)
		view!(u; projection = "orthographic")
		@test aspect(u) == ("manual", (1.0, 1.0, 0.5))
		view!(u; projection = "orthographic", zoom = 2)
		scene!(u; aspectratio = (3, 1, 1))
		view!(u; projection = "orthographic")
		@test aspect(u) == ("manual", (3.0, 1.0, 1.0))
	end

	@testset "apib-06: 3-D constructors with a TeX colorbar title on the right return settled figures" begin
		Z = [1.0 2 3; 4 5 6]
		figs = (
			plot_surface(Z; colorbar_title = "\$T\$", colorbar_title_side = :right),
			plot_volume(collect(0.0:1), collect(0.0:1), collect(0.0:1), reshape(collect(1.0:8), 2, 2, 2);
				colorbar_title = "\$T\$", colorbar_title_side = :right),
			plot_quiver3d([0.0], [0.0], [0.0], [1.0], [1.0], [1.0]; colorbar_title = "\$T\$", colorbar_title_side = :right),
			plot_polygons3d([0.0, 1, 0], [0.0, 0, 1], [0.0, 0, 0], [1 2 3], [1.0]; colorbar_title = "\$T\$", colorbar_title_side = :right),
			with_style(() -> plot_surface(Z; colorbar_title = "\$\\theta\$ (K)", colorbar_title_side = :right), :ieee),
		)
		for fig in figs
			@test settled(fig)
		end
		# The room was made at construction: the right margin is the grown one.
		@test _r3_fields(figs[1].layout.fields[:margin])[:r] > 50
	end

	@testset "O11: an array changed in place re-frames at the next call" begin
		# A scatter3d has no colour range that would change the plot area.
		t = collect(range(0, 4π; length = 200))
		zs = sin.(t)
		fig = plot_scatter3d(cos.(t), t, zs)
		zs .*= 20
		@test PS._finalize_figure!(fig)              # the framing noticed the new extent
		@test _r3_json(fig)["layout"]["scene"] == _r3_json(plot_scatter3d(cos.(t), t, copy(zs)))["layout"]["scene"]
		@test settled(fig)
		# Corner-trimmed tick values follow the data (threed-live-01's case).
		W = [exp(-x^2 - 4y^2) for x in range(-2, 2; length = 41), y in range(-1, 1; length = 21)]
		g = with_style(() -> plot_surface(W), :ieee)
		W .+= 5
		PS._finalize_figure!(g)
		mine = _r3_json(g)["layout"]["scene"]
		fresh = _r3_json(with_style(() -> plot_surface(copy(W)), :ieee))["layout"]["scene"]
		for axis in ("xaxis", "yaxis", "zaxis")
			@test mine[axis] == fresh[axis]       # ticks and trimmed tick values follow the data
		end
		# The camera agrees to rounding (a refit from the previous camera, not a fresh fit).
		@test isapprox([mine["camera"]["eye"][k] for k in ("x", "y", "z")], [fresh["camera"]["eye"][k] for k in ("x", "y", "z")]; rtol = 1e-12)
		# The memo stays cheap: a settled scene is not framed again.
		hit = minimum(@allocated(PS._s3_finalize_scenes!(fig)) for _ in 1:3)
		empty!(PS._S3_FIT_MEMO)
		PS._s3_finalize_scenes!(fig)
		empty!(PS._S3_FIT_MEMO)
		miss = @allocated PS._s3_finalize_scenes!(fig)
		@test hit < miss / 4
	end

	@testset "mr-03/perf-quiver3d: quiver3d validation and later mutations do not allocate per arrow" begin
		amin(f) = (f(); minimum(_ -> @allocated(f()), 1:3))
		per_arrow = Float64[]
		mutation = Float64[]
		fields = Int[]
		for n in (1_000, 20_000)
			x, y, z, u, v, w = (rand(n) for _ in 1:6)
			field = amin(() -> PS._s3_vector_field("plot_quiver3d", "x" => x, "y" => y, "z" => z, "u" => u, "v" => v, "w" => w))
			push!(fields, field)
			push!(per_arrow, amin(() -> plot_quiver3d(x, y, z, u, v, w)) / n)
			fig = plot_quiver3d(x, y, z, u, v, w)
			push!(mutation, amin(() -> title!(fig, "t")))
		end
		# A bit mask of the finite arrows (under 1 B per arrow) and a fixed
		# part, not about 1.6 KB per arrow.
		@test fields[1] < 8_000
		@test fields[2] - fields[1] < 19_000
		@test per_arrow[2] < 250                       # 1730 B per arrow before
		@test mutation[2] < 1.5 * mutation[1] + 200_000  # title! does not grow with the arrows
		# Non-finite vectors are still skipped with one warning, in order.
		out = @test_logs (:warn, r"skipped 1 vector") PS._s3_vector_field("t", "x" => [0.0, 1, 2], "u" => [1.0, NaN, 1])
		@test out == ([0.0, 2], [1.0, 1])
		@test arg_error(() -> PS._s3_vector_field("t", "x" => Any[0.0, "a"], "u" => [1.0, 2]), "t: `x[2]`")
		# The cone colour range is the range of the vector norms.
		c = plot_quiver3d([0.0, 1], [0.0, 1], [0.0, 1], [3.0, 0], [4.0, 0], [0.0, 1])
		@test PS._cbar_slot_range(c.data[1], PS._cbar_slot(c.data[1], 1)) == (1.0, 5.0)
		@test collect(PS._CbarConeNorms(Any[3, nothing], [4.0, 1], [0.0, 1])) |> v -> v[1] == 5.0 && isnan(v[2])
	end

	@testset "threed-live-04: no two tick labels on each other at a corner for user cameras" begin
		mesh() = plot_mesh3d([0.0, 1, 0, 0], [0.0, 0, 1, 0], [0.0, 0, 0, 1]; i = [0, 0, 0, 1], j = [1, 2, 3, 2], k = [2, 3, 1, 3],
			intensity = [1.0, 2, 3, 4], intensitymode = "cell", edges = true, colorbar_title = "face")
		with_style(:ieee) do
			for e in -60:30:60, a in 0:30:330
				fig = mesh()
				figsize!(fig, :ieee; columns = 1)
				view!(fig; elev = e, azim = a)
				@test PS._s3_drawn_score(fig, :scene)[1] == 0
				@test !PS._finalize_figure!(fig)
			end
		end
		@test PS._s3_finer_ticks((-0.03, 1.03), 1.0) == ([0.0, 0.5, 1.0], 0.5)
	end

	@testset "O9: scatter3d figures and grids settle in one finalize under every style" begin
		pts = collect(range(-1, 1; length = 40))
		for style in (:default, :ieee, :nature), (rows, cols) in ((1, 1), (1, 2), (2, 2))
			sf = with_style(style) do
				sf = subplots(rows, cols; sync = false, specs = fill(Spec(kind = "scene"), rows, cols))
				for r in 1:rows, c in 1:cols
					plot_scatter3d!(sf, pts, sin.(3 .* pts), cos.(2 .* pts); row = r, col = c, mode = "lines+markers")
				end
				sf
			end
			@test settled(sf.plot)
			small = with_style(style) do
				f = plot_scatter3d(pts, sin.(3 .* pts), cos.(2 .* pts))
				figsize!(f, 240, 200; units = :px)
				f
			end
			@test settled(small)
			@test settled(with_style(() -> plot_scatter3d(pts, sin.(3 .* pts), cos.(2 .* pts)), style))
		end
	end

	# The box of scene `key` as drawn by the export renderer: the bounding box
	# (figure px) of the strongly coloured pixels (the viridis surface; labels
	# and box lines are grey) inside the scene's cell.
	function drawn_surface_box(fig, key::Symbol = :scene)
		p = fig isa SubplotFigure ? fig.plot : fig
		prepared = PS._prepare_export(p, ("png",), NamedTuple()).renderer
		w = prepared.options.width
		h = prepared.options.height
		area = PS._s3_plot_area(p)
		t = PS._s3_layout_target(p, key)
		pw, ph = w - area.l - area.r, h - area.t - area.b
		cell = (area.l + pw * t.xdomain[1], area.l + pw * t.xdomain[2], area.t + ph * (1 - t.ydomain[2]), area.t + ph * (1 - t.ydomain[1]))
		body = """
$(PS._EXPORT_RESET_DIV_JS)
    const layout = Object.assign({}, $(prepared.layout_js), {width: $(PS._json_js(w)), height: $(PS._json_js(h))});
    await Plotly.newPlot(div, $(prepared.data_js), layout, Object.assign({}, $(prepared.config_js)));
    const url = await Plotly.toImage(div, {format: 'png', width: $(PS._json_js(w)), height: $(PS._json_js(h)), scale: 1});
    const img = new Image(); img.src = url; await img.decode();
    const cv = document.createElement('canvas'); cv.width = img.width; cv.height = img.height;
    const cx = cv.getContext('2d'); cx.drawImage(img, 0, 0);
    const px = cx.getImageData(0, 0, cv.width, cv.height).data;
    const c = $(PS._json_js(collect(cell)));
    let x0 = Infinity, x1 = -Infinity, y0 = Infinity, y1 = -Infinity;
    for (let y = Math.max(0, Math.floor(c[2])); y < Math.min(cv.height, Math.ceil(c[3])); y++) {
      for (let x = Math.max(0, Math.floor(c[0])); x < Math.min(cv.width, Math.ceil(c[1])); x++) {
        const i = 4 * (y * cv.width + x); const r = px[i], g = px[i + 1], b = px[i + 2];
        if (Math.max(r, g, b) - Math.min(r, g, b) > 60) { x0 = Math.min(x0, x); x1 = Math.max(x1, x); y0 = Math.min(y0, y); y1 = Math.max(y1, y); }
      }
    }
    return JSON.stringify([x0, x1, y0, y1]);
"""
		raw = PS._with_export_window(PS._EXPORT_STATE) do ec, app, win, divid
			Base.invokelatest(() -> ec.run(win, PS._guarded_export_script(divid, 60.0, body)))
		end
		return PlotlyBase.JSON.parse(raw), cell
	end

	@testset "vm-mixed3d: a scene next to a heatmap fills its cell under the sized styles" begin
		xs = range(-2, 2; length = 31)
		Z = [exp(-(x^2 + y^2)) for x in xs, y in xs]
		# vm-mixed3d (r2): one floor for every style did not guard the sized
		# ones (0.45 sat under :aps's 0.51); each style has its own, a few
		# hundredths under what it draws (v8 r2: :default 0.68-0.69, :ieee
		# 0.59-0.60, :aps 0.51-0.52, :nature 0.45).
		floors = Dict(:default => 0.65, :ieee => 0.56, :aps => 0.48, :nature => 0.43)
		for style in (:default, :ieee, :aps, :nature), eq in (true, false)
			sf = with_style(style) do
				sf = subplots(1, 2; sync = false, specs = [Spec() Spec(kind = "scene")])
				plot_heatmap!(sf, xs, xs, Z; row = 1, col = 1, colorscale = "viridis", colorbar_title = "\$u\$", equalar = eq,
					xlabel = "\$x\$ (m)", ylabel = "\$y\$ (m)")
				plot_surface!(sf, xs, xs, Z; row = 1, col = 2, colorscale = "viridis", showscale = false,
					xlabel = "\$x\$ (m)", ylabel = "\$y\$ (m)", zlabel = "\$u\$")
				panel_labels!(sf; labels = :abc, format = "({})")
				sf
			end
			@test settled(sf.plot)
			# The model: no label on another and nothing outside the cell.
			@test PS._s3_drawn_score(sf.plot, :scene) == (0, 0.0)
			# Rendered: the surface spans its style's share of the cell's width
			# (0.31 under :ieee at v7, its titles outside the cell).
			box, cell = drawn_surface_box(sf)
			@test (style, (box[2] - box[1]) / (cell[2] - cell[1]) >= floors[style]) == (style, true)
		end
	end

	@testset "threed-live-07: a window frames an unsized 3-D figure for the size it draws it at" begin
		xs = range(-2, 2; length = 41); ys = range(-1, 1; length = 21)
		G = [exp(-x^2 - 4y^2) for x in xs, y in ys]
		fig = plot_surface(xs, ys, G; xlabel = "frequency f (GHz)", ylabel = "wavenumber k (1/m)", zlabel = "amplitude |E| (V/m)")
		@test PS._s3_window_size(fig.layout) === nothing
		sp = to_syncplot(fig; width = 420, height = 320, show = false)
		try
			drawn = Base.invokelatest(() -> PS._syncplot_backend(sp).run(sp.window,
				"(() => { const d = document.getElementById($(PS._json_js(sp.divid))); return [d._fullLayout.width, d._fullLayout.height]; })()"))
			@test PS._s3_window_size(sp.plot.layout) == (Float64(drawn[1]), Float64(drawn[2]))
			@test PS._s3_plot_area(sp.plot).width == drawn[1]
			# Framed for that size: the same framing as an export at that size,
			# and the window shows it (its camera is the figure's).
			copy_plot = deepcopy(sp.plot)
			@test !PS._s3_finalize_scenes!(copy_plot, (Float64(drawn[1]), Float64(drawn[2])))
			eye = Base.invokelatest(() -> PS._syncplot_backend(sp).run(sp.window,
				"(() => { const d = document.getElementById($(PS._json_js(sp.divid))); return d.layout.scene.camera.eye; })()"))
			mine = _r3_scene(sp.plot)[:camera][:eye]
			@test isapprox([eye["x"], eye["y"], eye["z"]], [mine[:x], mine[:y], mine[:z]]; rtol = 1e-9)
			@test PS._s3_drawn_score(sp.plot, :scene) == (0, 0.0)
			@test settled(sp.plot)
			# A later call keeps the window's framing (settled for that size).
			title!(sp, "run")
			@test PS._s3_window_size(sp.plot.layout) == (Float64(drawn[1]), Float64(drawn[2]))
			@test settled(sp.plot)
		finally
			close(sp)
		end
		# A figure with a size of its own is not touched.
		sized = plot_surface(xs, ys, G)
		figsize!(sized, 500, 400)
		j = _r3_json(sized)
		sp2 = to_syncplot(sized; width = 420, height = 320, show = false)
		try
			@test _r3_json(sp2.plot) == j
		finally
			close(sp2)
		end
	end
end

@testset "v8 r2 threed" begin
	PS = PlotlySupply
	settled(fig) = (j = _r3_json(fig); !PS._finalize_figure!(fig) && _r3_json(fig) == j)
	# Draw `fig` as `savefig` does (its export copy, at its export size) and
	# return what `js` (statements ending in `return <JSON string>`, the plot
	# div is `div`) reads from the drawing.
	function drawn(fig, js::AbstractString)
		p = fig isa SubplotFigure ? fig.plot : fig
		prepared = PS._prepare_export(p, ("png",), NamedTuple()).renderer
		w, h = prepared.options.width, prepared.options.height
		body = """
$(PS._EXPORT_RESET_DIV_JS)
    const layout = Object.assign({}, $(prepared.layout_js), {width: $(PS._json_js(w)), height: $(PS._json_js(h))});
    await Plotly.newPlot(div, $(prepared.data_js), layout, Object.assign({}, $(prepared.config_js)));
    $(js)
"""
		raw = PS._with_export_window(PS._EXPORT_STATE) do ec, app, win, divid
			Base.invokelatest(() -> ec.run(win, PS._guarded_export_script(divid, 60.0, body)))
		end
		return PlotlyBase.JSON.parse(raw)
	end
	# gl-axes's label edges and axis signs (`lastCubeProps`) of every scene as drawn.
	cube_js = """
    const out = {};
    for (const k of Object.keys(div._fullLayout)) {
      if (!/^scene\\d*\$/.test(k)) continue;
      const props = div._fullLayout[k]._scene.glplot.axes.lastCubeProps;
      out[k] = {edges: Array.from(props.cubeEdges), axis: Array.from(props.axis)};
    }
    return JSON.stringify(out);
"""
	# The label edges and axis signs the framing's model gives scene `key`.
	function model_cube(p::Plot, key::Symbol)
		PS._with_figure_style(p) do
			scene = get(p.layout.fields, key, nothing)
			camera = PS._cmn_mapping_get(scene, :camera)
			box = PS._s3_drawn_box(p, key)
			center = PS._s3_vector3(PS._cmn_mapping_get(camera, :center))
			offset = PS._s3_vector3(PS._cmn_mapping_get(camera, :eye), NaN) .- center
			distance = PS._s3_norm(offset)
			v, r, u = PS._s3_camera_frame(offset ./ distance, PS._s3_camera_up(camera))
			w, h = PS._s3_viewport(p, PS._s3_layout_target(p, key))
			eye = Tuple(center) .+ distance .* v
			t3(x) = (Float64(x[1]), Float64(x[2]), Float64(x[3]))
			project = PS._S3Projector(t3(eye), t3(v), t3(r), t3(u), tan(PS._S3_HALF_FOVY), w / h, w, h)
			edges, signs = PS._s3_cube_edges(box, eye, project)
			(edges = edges, axis = collect(signs))
		end
	end

	@testset "threed-live-r2-01: the label model picks gl-axes's label edges for side and top views" begin
		# Cameras level with a face pair of the box (side views, the top view):
		# gl-axes breaks the tie by the clipped fan area of its bow-tie face
		# quads, which the model followed only for generic cameras (df57553:
		# 9 of these 13 differed, and the framing kept z labels it placed
		# 150 px inside the figure that were drawn past its left edge).
		t = range(0, 4π; length = 120)
		for (elev, azim) in ((0, 0), (10, 0), (10, -90), (0, 45), (0, 270), (10, -10), (10, -2), (10, 0.5), (10, 85),
				(20, -100), (25, 0), (30, -60), (90, -90))
			fig = plot_scatter3d(cos.(t), sin.(t), t ./ 4π; xlabel = "x", ylabel = "y", zlabel = "z/(4π)")
			view!(fig; elev = elev, azim = azim)
			gl = drawn(fig, cube_js)["scene"]
			model = model_cube(fig, :scene)
			@test (elev, azim, model.edges) == (elev, azim, Int.(gl["edges"]))
			@test (elev, azim, model.axis) == (elev, azim, Int.(gl["axis"]))
			@test settled(fig)
		end
	end

	@testset "docs-truth-r2-01: an orthographic view draws gl-axes's own label offsets" begin
		vx = [0.0, 1, 0, 0]; vy = [0.0, 0, 1, 0]; vz = [0.0, 0, 0, 1]
		fig = plot_mesh3d(vx, vy, vz; i = [0, 0, 0], j = [1, 1, 2], k = [2, 3, 3],
			intensity = [1.0, 2.0, 3.0], intensitymode = "cell", edges = true, crange = [0, 4])
		@test PS._s3_scene_pads(fig, :scene) != PS._S3_GL_DEFAULT_PADS     # framed: compact offsets
		view!(fig; elev = 30, azim = -60, projection = "orthographic")
		scene!(fig; aspectratio = (1, 1, 0.5))
		# The compact offsets were fitted for the perspective camera; under
		# the orthographic one they put "z" on the tick "0.5" (df57553 kept
		# them). No offsets are written, so plotly.js draws its own.
		@test PS._s3_scene_pads(fig, :scene) == PS._S3_GL_DEFAULT_PADS
		@test PS._cmn_mapping_get(PS._s3_pads_record(fig.layout), :scene) === nothing
		@test settled(fig)
		# Back to perspective: framed again, with compact offsets.
		view!(fig; elev = 30, azim = -60, projection = "perspective")
		@test PS._s3_scene_pads(fig, :scene) != PS._S3_GL_DEFAULT_PADS
		@test settled(fig)
	end

	@testset "perf-poly3d: explicit polygon faces cost no boxed closure per coordinate" begin
		faces = [rand(4, 3) .+ i for i in 1:10_000]
		values = rand(10_000)
		PS._s3_explicit_polygons(faces, "test")
		bytes = minimum(_ -> @allocated(PS._s3_explicit_polygons(faces, "test")), 1:3)
		# df57553: 2439 B per face (`face` reassigned inside the closure that
		# reads it, so every coordinate went through a Core.Box); 668 B now.
		@test bytes / length(faces) < 1200
		xs, ys, zs, polygons = PS._s3_explicit_polygons(faces, "test")
		@test length(polygons) == length(faces)
		@test all(f -> [xs[polygons[f]] ys[polygons[f]] zs[polygons[f]]] == faces[f], (1, 5000, 10_000))
		@test_throws ArgumentError PS._s3_explicit_polygons([[0.0 0 0; 1 0 0; 0 NaN 0]], "test")
		@test settled(plot_polygons3d(faces[1:100], values[1:100]))
	end

	@testset "threed-live-r2-02: a shared coloraxis without a colorscale keeps the surface default" begin
		xs = range(-2, 2; length = 31)
		Z = [exp(-(x^2 + y^2)) * cos(2x) * cos(2y) for x in xs, y in xs]   # signed: plotly.js would autocolour it diverging
		scale(fig) = _r3_json(fig)["layout"]["coloraxis"]["colorscale"]
		for style in (:default, :ieee)
			default = PS._cbar_default_scale(with_style(() -> plot_surface(xs, xs, Z), style), "surface")
			@test default !== nothing
			# df57553 wrote no colorscale: plotly.js drew its PiYG autoscale.
			single = with_style(() -> plot_surface(xs, xs, Z; shared_coloraxis = true), style)
			@test scale(single) == _r3_json(default)
			@test settled(single)
			later = with_style(style) do
				f = plot_surface(xs, xs, Z)
				plot_surface!(f, xs, xs, Z .+ 1; shared_coloraxis = true)
				f
			end
			@test scale(later) == _r3_json(default)
			sf = with_style(style) do
				sf = subplots(1, 2; sync = false, specs = [Spec(kind = "scene") Spec(kind = "scene")])
				plot_surface!(sf, xs, xs, Z; row = 1, col = 1, shared_coloraxis = true)
				plot_surface!(sf, xs, xs, 2 .* Z; row = 1, col = 2, shared_coloraxis = true)
				sf
			end
			@test scale(sf.plot) == _r3_json(default)
		end
		# A colorscale given is the axis's; one a trace had is inherited.
		@test scale(plot_surface(xs, xs, Z; shared_coloraxis = true, colorscale = "viridis")) == _r3_json(_r3_viridis())
		kept = plot_surface(xs, xs, Z; colorscale = "viridis")
		plot_surface!(kept, xs, xs, Z .+ 1; shared_coloraxis = true)
		@test scale(kept) == _r3_json(_r3_viridis())
	end

	@testset "seams-24: power-format tick labels are counted at their drawn width" begin
		# "2×10⁻⁵" (D21: every template draws "power"); df57553 counted 4 ("B").
		@test PS._s3_tick_text_chars(2e-5, 1e-5, "power", 2e-5) == 6
		@test PS._s3_tick_text_chars(-2e-5, 1e-5, "power", 2e-5) == 7
		@test PS._s3_tick_text_chars(1.5e-5, 5e-6, "power", 2e-5) == 8      # "1.5×10⁻⁵"
		@test PS._s3_tick_text_chars(0.0, 1e-5, "power", 2e-5) == 1
		@test PS._s3_tick_text_chars(2e5, 1e5, "power", 2e5) == 5           # "2×10⁵"
		@test PS._s3_tick_text_chars(2e5, 1e5, "e", 2e5) == 4               # "2e+5"
		@test PS._s3_tick_text_chars(2e-5, 1e-5, "E", 2e-5) == 4            # "2E-5"
		@test PS._s3_tick_text_chars(2e5, 1e5, "B", 2e5) == 4               # "200k"
		@test PS._s3_tick_text_chars(0.002, 0.001, "power", 0.002) == 5     # |e| = 3: plain "0.002"
		@test PS._s3_tick_text_chars(2e5, 1e5, "none", 2e5) == 6
		xg = collect(range(-1, 1; length = 21))
		for style in (:ieee, :nature)
			fig = with_style(() -> plot_surface(xg, xg, 1e-5 .* [x^2 + y^2 for x in xg, y in xg]; zlabel = "z"), style)
			zaxis = PS._cmn_mapping_get(fig.layout.fields[:scene], :zaxis)
			@test PS._s3_axis_number_format(fig, zaxis, 3) == ("power", 3.0)
			@test PS._s3_tick_extent(fig, :scene, 3, zaxis)[3] >= 6
			@test PS._s3_drawn_score(fig, :scene) == (0, 0.0)
			@test settled(fig)
		end
	end

	@testset "quiver3d: arrows of one length get a non-degenerate cone colour range" begin
		t = range(0, 2π; length = 20)
		fig = plot_quiver3d(cos.(t), sin.(t), zero(t), -sin.(t), cos.(t), zero(t))
		cone = fig.data[1].fields
		# Every norm is 1: with cmin == cmax plotly.js drew every cone in one
		# end colour of the scale (df57553 wrote no range).
		@test cone[:cmin] < 1 < cone[:cmax]
		@test (cone[:cmin] + cone[:cmax]) / 2 ≈ 1
		@test settled(fig)
		still = plot_quiver3d([0.0, 1], [0.0, 0], [0.0, 0], [0.0, 0], [0.0, 0], [0.0, 0]).data[1].fields
		@test still[:cmin] < 0 < still[:cmax]
		varied = plot_quiver3d(cos.(t), sin.(t), zero(t), -sin.(t), 2 .* cos.(t), zero(t)).data[1].fields
		@test !haskey(varied, :cmin) && !haskey(varied, :cmax)
		given = plot_quiver3d(cos.(t), sin.(t), zero(t), -sin.(t), cos.(t), zero(t); crange = (0, 2)).data[1].fields
		@test (given[:cmin], given[:cmax]) == (0, 2)
	end

	@testset "vm3-06/vm3-11: one colorbar per trace in a scene: the margin model, the title follows the first bar" begin
		n = 8
		node(i, j) = j * (n + 1) + i + 1
		x = [i / n for j in 0:n for i in 0:n]; y = [j / n for j in 0:n for i in 0:n]
		tris = reduce(vcat, [[node(i, j) node(i + 1, j) node(i + 1, j + 1); node(i, j) node(i + 1, j + 1) node(i, j + 1)]
			for j in 0:(n - 1) for i in 0:(n - 1)])
		function slabs(count = 3)
			f = nothing
			for z0 in (0.2, 0.5, 0.8)[1:count]
				val = [sin(3sum(x[tris[t, :]]) / 3) * (1 + z0) for t in axes(tris, 1)]
				kw = (colorscale = "viridis", crange = (-2, 2), edgecolor = "")
				if f === nothing
					f = plot_polygons3d(x, y, fill(z0, length(x)), tris, val; colorbar_title = "\$|\\mathbf{u}|\$", kw...)
				else
					plot_polygons3d!(f, x, y, fill(z0, length(x)), tris, val; kw...)
				end
			end
			f
		end
		size_js = "const s = div._fullLayout._size; return JSON.stringify([s.l, s.r, s.t, s.b]);"
		title_x(f) = only(PS._cmn_mapping_get(a, :x) for a in f.layout.fields[:annotations]
			if startswith(string(PS._cmn_mapping_get(a, :name)), "plotlysupply:colorbar_title:"))
		first_bar_x(f) = PS._symbol_dict(f.data[1].fields[:colorbar])[:x]
		for style in (:ieee, :nature, :default)
			f = with_style(slabs, style)
			@test settled(f)
			# The right margin plotly.js grows for three bars side by side
			# (the last at x ≈ 2): the model's iteration diverged there
			# (df57553: 165 px against plotly's 200 under :ieee, 93 against
			# 206 under :nature), so the scene was framed for a plot area
			# wider than drawn and cut at its right edge.
			r = drawn(f, size_js)[2]
			model = PS._with_figure_style(() -> PS._s3_plot_area(f).r, f)
			@test r - 1 <= model <= r + 12
			@test PS._s3_drawn_score(f, :scene) == (0, 0.0)
			# The math title belongs to the first bar (df57553: the last).
			@test title_x(f) == first_bar_x(f)
			# vm3-06: room for that one title is kept once, as for one bar
			# (df57553 kept it above each bar: a top margin of 82 px against
			# 30 under :ieee, a blank band of a third of the page).
			one = with_style(() -> slabs(1), style)
			@test drawn(f, size_js)[3] <= drawn(one, size_js)[3] + 1
		end
		f = with_style(slabs, :nature)
		figsize!(f, :nature; columns = 2)
		# df57553 left the title at the x of the old last bar (2.06, off the page).
		@test title_x(f) == first_bar_x(f)
		@test settled(f)
	end

	@testset "layout-fuzz-r2-16: a lone scene cell's colorbar labels and a titled scene stay on the page" begin
		gl = collect(range(0, 1; length = 10))
		S = [a * b for a in gl, b in gl]
		labels_js = """
    const s = div._fullLayout._size;
    const boxes = Array.from(div.querySelectorAll('.colorbar text')).map(t => { const r = t.getBoundingClientRect(); return [r.top, r.bottom]; });
    return JSON.stringify({t: s.t, H: div._fullLayout.height, boxes: boxes});
"""
		for style in (:ieee, :nature, :aps), titled in (false, true)
			sf = with_style(style) do
				sf = subplots(1, 1; sync = false, specs = fill(Spec(kind = "scene"), 1, 1))
				plot_surface!(sf, gl, gl, S; row = 1, col = 1)
				titled && title!(sf, "A figure title")
				sf
			end
			@test settled(sf.plot)
			d = drawn(sf, labels_js)
			# The bar's end labels are centred on its ends; with `ypad = 0`
			# (df57553) they ran 1-3 px past the page top and bottom.
			@test minimum(b[1] for b in d["boxes"]) >= 0
			@test maximum(b[2] for b in d["boxes"]) <= d["H"]
			# A title's margin: the scene is framed for the plot area plotly.js
			# draws (df57553 framed it for a 4 px top margin plotly grew to 26).
			model_t = PS._with_figure_style(() -> PS._s3_plot_area(sf.plot).t, sf.plot)
			@test d["t"] - 3 <= model_t <= d["t"] + 3
			@test PS._s3_drawn_score(sf.plot, :scene) == (0, 0.0)
		end
	end

	@testset "seams-21: a shared colorbar next to a scene does not halve its box" begin
		g = collect(range(-1, 1; length = 31))
		G = [exp(-(x^2 + y^2) * 3) for x in g, y in g]
		# The fit for few ticks gave a box large enough for more ticks, whose
		# longer labels sent the camera far away (the box 0.40 of the cell's
		# width under :ieee at df57553) and so took the ticks back: a cycle
		# that settled on the far camera. It now settles on the close camera
		# with the counts held at the fewer.
		for style in (:ieee, :nature, :aps)
			sf = with_style(style) do
				sf = subplots(1, 2; sync = false, specs = [Spec() Spec(kind = "scene")])
				plot_heatmap!(sf, g, g, G; row = 1, col = 1, equalar = true)
				plot_surface!(sf, g, g, G; row = 1, col = 2, xlabel = "x", ylabel = "y", zlabel = "z")
				shared_colorbar!(sf; title = "intensity")
				sf
			end
			@test settled(sf.plot)
			@test PS._s3_drawn_score(sf.plot, :scene) == (0, 0.0)
			# Drawn as exported: inside the cell. (Each of x and y draws the one
			# tick "0", whose `tick_lo` and `tick_hi` are the same label, so the
			# drawing's pairwise `hits` list it against itself; the label
			# collisions are the score's above.)
			d = _v6_drawing(sf)[:scene]
			@test d.inside
			corners = PS._with_figure_style(sf.plot) do
				p = sf.plot
				camera = PS._cmn_mapping_get(p.layout.fields[:scene], :camera)
				center = PS._s3_vector3(PS._cmn_mapping_get(camera, :center))
				offset = PS._s3_vector3(PS._cmn_mapping_get(camera, :eye), NaN) .- center
				distance = PS._s3_norm(offset)
				w, h = PS._s3_viewport(p, PS._s3_layout_target(p, :scene))
				first(PS._s3_label_layout_tagged(PS._s3_drawn_box(p, :scene), Tuple(center),
					PS._s3_camera_frame(offset ./ distance, PS._s3_camera_up(camera)), distance, w, h,
					PS._s3_axis_labels(p, :scene), PS._s3_scene_spans(p, :scene)))
			end
			@test (maximum(first, corners) - minimum(first, corners)) / d.viewport[1] >= 0.55
		end
	end
	@testset "O11: a settled large surface's data extents are scanned in one fast pass" begin
		n = 1000
		g = collect(range(-2, 2; length = n))
		Z = [sin(a) * cos(b) for a in g, b in g]
		walk(b, v, lg = false) = invoke(PS._s3_extend_bounds!, Tuple{Vector{Float64}, Any, Bool}, b, v, lg)
		# The same extents as the element walk, also where it skips or keeps
		# a value the fast pass cannot (NaN, Inf, a zero end, a log axis).
		w = copy(Z); w[1] = NaN; w[2] = Inf; w[3] = -Inf; w[4] = 7.0
		z0 = copy(Z); z0[5] = -0.0; z0[9] = 0.0; z0 .= abs.(z0)
		for v in (Z, w, z0, fill(NaN, 3, 3), Float32.(w), Float64[], [1e-3, 10.0, -1.0], [-0.0, 0.0, 1.0]), lg in (false, true)
			a = [Inf, -Inf]; walk(a, v, lg)
			b = [Inf, -Inf]; PS._s3_extend_bounds!(b, v, lg)
			@test isequal(a, b)
			a = [-5.0, 5.0]; walk(a, v, lg)
			b = [-5.0, 5.0]; PS._s3_extend_bounds!(b, v, lg)
			@test isequal(a, b)
		end
		# The fingerprint scans every data array at each finalize so a change in
		# place is seen; a dense array is scanned by `extrema` (df57553 walked
		# it element by element: 5.3 ms against 0.9 ms at 2000 x 2000).
		PS._s3_extend_bounds!([Inf, -Inf], Z, false); walk([Inf, -Inf], Z)
		# Interleaved, best of 15 each: a load on the machine (another test
		# process) slows both alike.
		fast, slow = Inf, Inf
		for _ in 1:15
			fast = min(fast, @elapsed(PS._s3_extend_bounds!([Inf, -Inf], Z, false)))
			slow = min(slow, @elapsed(walk([Inf, -Inf], Z)))
		end
		@test fast < 0.6 * slow
		fig = plot_surface(g, g, Z)
		@test settled(fig)
		Z[1] = 5.0   # a change in place is still seen
		@test PS._finalize_figure!(fig)
		@test settled(fig)
	end
	@testset "threed-live-07 (r2): a live scene grid: gaps for the window's size, scenes added after the window" begin
		xs = range(-2, 2; length = 41); ys = range(-1, 1; length = 21)
		G = [exp(-x^2 - 4y^2) for x in xs, y in ys]
		lab = (xlabel = "frequency f (GHz)", ylabel = "wavenumber k (1/m)", zlabel = "amplitude |E| (V/m)")
		function fill_grid!(sf)
			plot_surface!(sf, xs, ys, G; row = 1, col = 1, lab...)
			plot_surface!(sf, xs, ys, 2 .* G; row = 1, col = 2, lab...)
			sf
		end
		run_js(sp, body) = Base.invokelatest(() -> PS._syncplot_backend(sp).run(getfield(sp, :window),
			"(() => { const d = document.getElementById($(PS._json_js(getfield(sp, :divid)))); $(body) })()"))
		size_js = "return [d._fullLayout.width, d._fullLayout.height];"
		# Px (from the div's left) of each colorbar's tick labels and of the
		# second scene's left edge.
		bars_js = """
			const o = d.getBoundingClientRect().left, s = d._fullLayout._size;
			const bars = Array.from(d.querySelectorAll('.colorbar')).map(cb => {
				const r = Array.from(cb.querySelectorAll('text')).map(t => t.getBoundingClientRect());
				return [Math.min(...r.map(b => b.left)) - o, Math.max(...r.map(b => b.right)) - o]; });
			return [bars, s.l + s.w * d._fullLayout.scene2.domain.x[0]];"""
		# The room engine sizes the figure for the recorded window size.
		layout = deepcopy(fill_grid!(subplots(1, 2; sync = false, specs = [Spec(kind = "scene") Spec(kind = "scene")])).plot.layout)
		layout.fields[:meta][PS._S3_WINDOW_KEY] = [500.0, 268.0]
		@test PS._fin_layout_size(layout) == (500.0, 268.0)
		# to_syncplot at 500 x 300: the gap between the cells was sized for
		# 700 px (df57553), and the left cell's bar labels ran 14 px into the
		# second scene, onto its z title.
		sf = fill_grid!(subplots(1, 2; sync = false, specs = [Spec(kind = "scene") Spec(kind = "scene")]))
		sp = to_syncplot(sf.plot; width = 500, height = 300, show = false)
		try
			wsize = run_js(sp, size_js)
			@test PS._s3_window_size(sp.plot.layout) == (Float64(wsize[1]), Float64(wsize[2]))
			@test settled(sp.plot)
			@test PS._s3_drawn_score(sp.plot, :scene) == (0, 0.0) && PS._s3_drawn_score(sp.plot, :scene2) == (0, 0.0)
			bars, left2 = run_js(sp, bars_js)
			@test any(b -> b[1] < left2, bars)
			@test all(b -> b[1] >= left2 || b[2] <= left2, bars)
		finally
			close(sp)
		end
		# subplots(...; sync = true) opens its window before the scenes exist:
		# they are framed for the window's size when they appear (df57553
		# framed them for 700 x 500 in a 960 x 688 window).
		sf = subplots(1, 2; sync = true, specs = [Spec(kind = "scene") Spec(kind = "scene")], show = false)
		try
			@test PS._s3_window_size(sf.fig.plot.layout) === nothing
			fill_grid!(sf)
			wsize = run_js(sf.fig, size_js)
			@test PS._s3_window_size(sf.fig.plot.layout) == (Float64(wsize[1]), Float64(wsize[2]))
			@test settled(sf.fig.plot)
			copy_plot = deepcopy(sf.fig.plot)
			@test !PS._s3_finalize_scenes!(copy_plot, (Float64(wsize[1]), Float64(wsize[2])))
			title!(sf, "later")
			@test PS._s3_window_size(sf.fig.plot.layout) == (Float64(wsize[1]), Float64(wsize[2]))
			@test settled(sf.fig.plot)
		finally
			close(sf.fig)
		end
	end
	@testset "vm3-08: the :aps surface is framed for the plot area plotly.js draws" begin
		# df57553 modelled the right margin under the one plotly.js draws
		# (97.8 px against 100: the bar's tick labels counted in the "B"
		# format, not the "power" format :aps draws), framed the scene for a
		# viewport wider than drawn, and "Height (m)" ran into
		# "Position y (mm)" as drawn while the model scored (0, 0). The model
		# may err wide (the labels of up to 10 ticks are counted), never narrow.
		x = range(-2, 2; length = 41)
		f = with_style(:aps) do
			plot_surface(x, x, [exp(-(a^2 + b^2)) * cos(2a) * 1e-3 for a in x, b in x]; colorscale = "viridis",
				xlabel = "Position x (mm)", ylabel = "Position y (mm)", zlabel = "Height (m)", colorbar_title = "\$h\$ (m)")
		end
		r = drawn(f, "const s = div._fullLayout._size; return JSON.stringify(s.r);")
		model = PS._with_figure_style(() -> PS._s3_plot_area(f).r, f)
		@test r - 1 <= model <= r + 12
		gl = drawn(f, cube_js)["scene"]
		cube = model_cube(f, :scene)
		@test cube.edges == Int.(gl["edges"]) && cube.axis == Int.(gl["axis"])
		@test PS._s3_drawn_score(f, :scene) == (0, 0.0)
		@test settled(f)
	end
	@testset "r2 aliases: a 3-D SubplotFigure call keeps the user's objects in the layout" begin
		# df57553: a refit cycle restored the scene from a deep copy (a
		# 1234 px left margin squeezes the scene into one), so the x title
		# font became a copy while `meta` still held the user's. And a
		# finalize write below a container (here the shared bar's
		# `coloraxis.colorbar.ypad`, beside a scene since r2) gave the staged
		# layout a new `fields` dict, so the SubplotFigure call committed
		# copies of every layout object (S-api-export-2 failed on the branch
		# before `_fin_relayout!` kept the dict).
		fields(x) = x isa AbstractDict ? x : x.fields
		for margin in (true, false)
			sf = subplots(1, 1; sync = false, show = false, per_subplot_legends = false,
				specs = fill(Spec(kind = "scene"), 1, 1))
			font = attr(color = "red")
			title = attr(); fields(title)[:text] = "old"; fields(title)[:font] = font
			xaxis = attr(); fields(xaxis)[:title] = title; fields(sf.layout.fields[:scene])[:xaxis] = xaxis
			sf.layout.fields[:meta] = Dict{Symbol, Any}(:font => font)
			margin && (sf.layout.fields[:margin] = Dict{Symbol, Any}(:l => 1234))
			plot_surface!(sf, [1.0 2.0; 3.0 4.0]; xlabel = "surface-x", shared_coloraxis = true)
			committed = fields(fields(fields(sf.layout.fields[:scene])[:xaxis])[:title])
			# (In the squeezed scene PlotlySupply draws the axis titles itself,
			# the scene's own title then holds a blank.)
			margin || @test committed[:text] == "surface-x"
			@test (margin, committed[:font] === font) == (margin, true)
			@test (margin, sf.layout.fields[:meta][:font] === font) == (margin, true)
			margin || @test PS._symbol_dict(PS._symbol_dict(sf.layout.fields[:coloraxis])[:colorbar])[:ypad] > 0
			@test settled(sf.plot)
		end
		# The restore itself: the scene's own objects come back, an array the
		# rounds replaced is the snapshot's (equal) original, a dict they
		# wrote is written back in place.
		p = Plot(GenericTrace[], Layout())
		font = attr(color = "red")
		title = attr(); title.fields[:text] = "t"; title.fields[:font] = font
		ticks = [1.0, 2.0]
		xaxis = attr(); xaxis.fields[:title] = title; xaxis.fields[:tickvals] = ticks
		eye = attr(); eye.fields[:x] = 1.0
		camera = attr(); camera.fields[:eye] = eye
		scene = attr(); scene.fields[:xaxis] = xaxis; scene.fields[:camera] = camera
		p.layout.fields[:scene] = scene
		snapshot = PS._s3_snapshot(p, :scene)
		eye.fields[:x] = 3.0
		camera.fields[:eye] = attr(x = 9.0)
		xaxis.fields[:tickvals] = [5.0]
		delete!(title.fields, :text)
		PS._s3_restore!(p, :scene, snapshot)
		@test p.layout.fields[:scene] === scene
		@test scene.fields[:camera].fields[:eye] === eye && eye.fields[:x] == 1.0
		@test xaxis.fields[:tickvals] === ticks
		@test xaxis.fields[:title] === title && title.fields[:text] == "t" && title.fields[:font] === font
		# A snapshot restores again after its objects were written.
		eye.fields[:x] = 4.0
		PS._s3_restore!(p, :scene, snapshot)
		@test eye.fields[:x] == 1.0 && snapshot.scene.fields[:camera].fields[:eye].fields[:x] == 1.0
		# A finalize write below `coloraxis` replaces the container; the kept
		# `fields` then held a new `meta` whose entries were the staged copies,
		# so `meta` and the layout parted (layout_merge_preservation, r2 full
		# suite). Every replaced container keeps its identity
		# (`_fin_keep_container!`).
		sf = subplots(1, 1; sync = false, show = false, per_subplot_legends = false,
			specs = fill(Spec(kind = "scene"), 1, 1))
		lfont = Dict{Symbol, Any}(:family => "monospace", :size => 10)
		cax = Dict{Symbol, Any}(:cmin => 0.0)
		scene = sf.layout.fields[:scene]
		tfont = attr(color = "red")
		title = attr(); title.fields[:text] = "old"; title.fields[:font] = tfont
		xaxis = attr(); xaxis.fields[:title] = title; fields(scene)[:xaxis] = xaxis
		projection = attr(type = "perspective")
		camera = attr(); camera.fields[:projection] = projection
		fields(scene)[:camera] = camera
		sf.layout.fields[:font] = lfont
		sf.layout.fields[:coloraxis] = cax
		sf.layout.fields[:meta] = Dict{Symbol, Any}(:scene => scene, :xaxis => xaxis, :title => title,
			:title_font => tfont, :camera => camera, :font => lfont, :coloraxis => cax, :projection => projection)
		plot_surface!(sf, [1.0 2.0; 3.0 4.0]; xlabel = "surface-x", fontsize = 21, shared_coloraxis = true, colorscale = "Viridis")
		holder = sf.layout.fields[:meta]
		@test sf.layout.fields[:font] === holder[:font] && holder[:font][:size] == 21
		@test fields(fields(fields(sf.layout.fields[:scene])[:xaxis])[:title])[:font] === holder[:title_font]
		@test sf.layout.fields[:coloraxis] === holder[:coloraxis] && holder[:coloraxis][:cmin] == 0.0
		plot_scatter3d!(sf, [0.0, 1.0], [0.0, 1.0], [0.0, 1.0]; perspective = false)
		holder = sf.layout.fields[:meta]
		projection = fields(fields(fields(sf.layout.fields[:scene])[:camera])[:projection])
		@test projection === fields(holder[:projection]) && projection[:type] == "orthographic"
		@test settled(sf.plot)
		# The helper itself: a replaced dict is written in place at every
		# depth, an alias of it maps to the same kept object, arrays are new.
		inner = Dict{Symbol, Any}(:a => 1)
		old = Dict{Symbol, Any}(:c => inner, :m => Dict{Symbol, Any}(:c => inner), :v => [1], :gone => 2)
		newinner = Dict{Symbol, Any}(:a => 2)
		newv = [3]
		new = Dict{Symbol, Any}(:c => newinner, :m => Dict{Symbol, Any}(:c => newinner), :v => newv)
		meta_old = old[:m]
		@test PS._fin_keep_container!(old, new, IdDict{Any, Any}()) === old
		@test old[:c] === inner && inner[:a] == 2 && old[:m] === meta_old && meta_old[:c] === inner
		@test old[:v] === newv && !haskey(old, :gone)
	end
	@testset "#243 (r2): a later shared surface keeps the axis colorscale under the surface default" begin
		sf = subplots(1, 2; sync = false, specs = [Spec(kind = "scene") Spec(kind = "scene")])
		plot_surface!(sf, rand(3, 3); row = 1, col = 1, colorscale = "Viridis", shared_coloraxis = true)
		plot_surface!(sf, rand(3, 3); row = 1, col = 2, shared_coloraxis = true)
		@test PS._symbol_dict(sf.plot.layout.fields[:coloraxis])[:colorscale] == [Any[t, c] for (t, c) in colormap("Viridis")]
		# Without any colorscale the axis takes the surface default (r2-02).
		plain = subplots(1, 2; sync = false, specs = [Spec(kind = "scene") Spec(kind = "scene")])
		plot_surface!(plain, rand(3, 3); row = 1, col = 1, shared_coloraxis = true)
		plot_surface!(plain, rand(3, 3); row = 1, col = 2, shared_coloraxis = true)
		@test PS._symbol_dict(plain.plot.layout.fields[:coloraxis])[:colorscale] == PS._cbar_default_scale(plain.plot, "surface")
	end
	@testset "int-2: a flat scene cell trims a corner tick against an axis of one tick" begin
		# A 2x2 grid with a heatmap, two scenes and a scatter at a journal
		# column: the (2,1) scene's cell is about 140 x 57 px, where x and y
		# show the one tick "0" each and z the ticks "-1" and "0". The z tick
		# "-1" sat on the y tick "0" (df57553: `_s3_drawn_score` (2, 0.0); the
		# corner trim needed two axes it could trim).
		xs = range(-2, 2; length = 31)
		Z = [exp(-(x^2 + y^2)) for x in xs, y in xs]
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
			p = sf.plot
			@test settled(p)
			for key in (:scene, :scene2)
				@test (style, key, PS._s3_drawn_score(p, key)) == (style, key, (0, 0.0))
				d = _v6_drawing(sf)[key]
				@test d.inside
			end
			# The z axis keeps one end of its finer ticks; the others draw theirs.
			zaxis = PS._cmn_mapping_get(p.layout.fields[:scene2], :zaxis)
			@test PS._cmn_mapping_get(zaxis, :tickvals) == [-0.5, 0.0]
		end
	end

	@testset "O10: displays and JSON documents hand stock plotly.js a figure framed for its label pads" begin
		# A plotly.js without PlotlySupply's patch (Jupyter, VS Code, Documenter
		# through the text/html or plotly JSON MIME types; any reader of a JSON
		# document) ignores the compact label pads in `meta` and draws gl-axes's
		# constants, so the titles of a scene framed for compact pads ran past
		# its viewport (df57553: the :ieee z title "u" was not drawn, the 1x3
		# grid lost its z titles). Those routes get a copy framed for the
		# constants; the figure, its live window and its image exports keep
		# the compact framing.
		xs = range(-2, 2; length = 31)
		Z = [exp(-(x^2 + y^2)) for x in xs, y in xs]
		single = with_style(() -> plot_surface(xs, xs, Z; xlabel = "x (m)", ylabel = "y (m)", zlabel = "u"), :ieee)
		grid = subplots(1, 3; sync = false, specs = fill(Spec(kind = "scene"), 1, 3))
		for c in 1:3
			plot_surface!(grid, xs, xs, Z; row = 1, col = c, xlabel = "x", ylabel = "y", zlabel = "z")
		end
		figsize!(grid, 900, 320)
		scenes(p) = sort([k for k in keys(p.layout.fields) if k isa Symbol && occursin(PS._S3_SCENE_KEY, String(k))]; by = String)
		score(p, k) = PS._with_figure_style(() -> PS._s3_drawn_score(p, k), p)
		meta_record(d) = get(get(d["layout"], "meta", Dict()), "plotlysupply:gl3d", nothing)
		eyes(d) = [d["layout"][String(k)]["camera"]["eye"] for k in sort([k for k in keys(d["layout"]) if occursin(r"^scene\d*$", k)])]
		for p in (single, grid.plot)
			record = PS._s3_pads_record(p.layout)
			@test record !== nothing && !isempty(record)   # framed with compact pads
			# The figure's own camera, drawn with the constants, loses labels
			# past the viewport (what the stock displays drew).
			unpatched = deepcopy(p)
			delete!(unpatched.layout.fields[:meta], PS._S3_PADS_KEY)
			@test any(k -> score(unpatched, k) != (0, 0.0), scenes(p))
			before = _r3_json(p)
			stock = PS._s3_stock_copy(p)
			@test _r3_json(p) == before
			@test settled(p)
			@test all(i -> stock.data[i] === p.data[i], eachindex(p.data))   # traces shared, not copied
			@test PS._s3_pads_record(stock.layout) === nothing
			for k in scenes(stock)
				@test PS._s3_scene_pads(stock, k) == PS._S3_GL_DEFAULT_PADS
				@test (k, score(stock, k)) == (k, (0, 0.0))
			end
			want = eyes(_r3_json(stock))
			@test want != eyes(before)
			# text/html (to_html: the layout is embedded as JSON).
			html = sprint(show, MIME"text/html"(), p)
			@test !occursin("plotlysupply:gl3d", html)
			@test occursin(PlotlyBase.JSON.json(want[1]["x"]), html)
			# The plotly JSON MIME type.
			shown = PlotlyBase.JSON.parse(sprint(show, MIME"application/vnd.plotly.v1+json"(), p))
			@test meta_record(shown) === nothing && eyes(shown) == want
			# A JSON document (framed at the figure's size with the scene
			# centres kept, as before).
			io = IOBuffer()
			savefig(io, p; format = "json")
			doc = PlotlyBase.JSON.parse(String(take!(io)))
			@test meta_record(doc) === nothing
			@test all(k -> !haskey(doc["layout"][k]["camera"], "center"), [k for k in keys(doc["layout"]) if occursin(r"^scene\d*$", k)])
			@test _r3_json(p) == before
			# The figure itself, `json` of it and its image exports keep the
			# compact framing.
			@test meta_record(PlotlyBase.JSON.parse(json(p))) !== nothing
		end
		# A figure without compact pads is handed on as it is.
		plain = plot_scatter([1.0, 2.0], [3.0, 4.0])
		@test PS._s3_stock_copy(plain) === plain
	end
end
