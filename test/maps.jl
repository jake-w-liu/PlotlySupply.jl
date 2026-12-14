using Test, PlotlySupply, Dates

isdefined(@__MODULE__, :_PLOTLYSUPPLY_TESTUTILS) || include("testutils.jl")

# Geographic and tile maps (geo, mapbox, map), update_maps!/update_mapboxes!/
# update_geos!, and subplot grids with map cells.

const _MAP_SQUARE = Dict(
	"type" => "FeatureCollection",
	"features" => [Dict("type" => "Feature", "id" => "A", "properties" => Dict("name" => "Alpha"),
		"geometry" => Dict("type" => "Polygon", "coordinates" => [[[0, 0], [0, 5], [5, 5], [5, 0], [0, 0]]]))],
)

_mF(v) = v isa PlotlyBase.PlotlyAttribute ? v.fields : v
_mlay(fig) = (fig isa SubplotFigure ? fig.plot.layout : fig.layout).fields
_mroot(fig, key) = _mF(_mlay(fig)[key])
_mstate(fig) = PlotlyBase.JSON.json(fig isa SubplotFigure ? fig.plot : fig; allownan = true)
_mplain(v) = v isa Union{PlotlyBase.PlotlyAttribute, AbstractDict} ?
	Dict{Symbol, Any}(Symbol(k) => _mplain(x) for (k, x) in pairs(_mF(v))) : v
_mresolved(name) = PlotlySupply._resolve_colorscale(name; who = "test").scale
# `f()` throws an ArgumentError whose message contains `needle`.
_mthrows(f, needle) = try
	f(); false
catch e
	e isa ArgumentError && occursin(needle, e.msg)
end
# ... and leaves `fig` exactly as it was.
_matomic(fig, f, needle = "") = (before = _mstate(fig); _mthrows(f, needle) && _mstate(fig) == before)
_mgrid(kind, n = 2) = subplots(1, n; sync = false, show = false, specs = fill(Spec(kind = kind), 1, n))

@testset "maps" begin
	@testset "raw map trace constructors" begin
		t = scattermap(Dict{String, Any}("lon" => 1:3, "lat" => 4:6); customdata = 7:9)
		@test t.fields[:type] == "scattermap" && t.fields[:lon] == 1:3 && t.fields[:customdata] == 7:9
		c = choroplethmap(geojson = _MAP_SQUARE, locations = ["A"], z = [1.0])
		@test c.fields[:type] == "choroplethmap" && c.fields[:geojson] == _MAP_SQUARE
		d = densitymap(lon = 1:3, lat = 4:6)
		@test d.fields[:type] == "densitymap" && !haskey(d.fields, :z)
	end

	@testset "map data and high-level colours" begin
		lon, lat = 1.0:3.0, 41.0:43.0
		gaps = Union{Float64, Missing, Nothing}[1.0, missing, nothing]
		for (ctor, mut) in ((plot_scattergeo, plot_scattergeo!),
				(plot_scattermap, plot_scattermap!), (plot_scattermapbox, plot_scattermapbox!))
			fig = ctor(lon, lat)
			@test _matomic(fig, () -> mut(fig, Any[1.0, 2.0 + im, 3.0], lat), "`lon[2]`")
			@test _mthrows(() -> ctor(lon, Day.(1:3)), "`lat[1]`")
			@test _mthrows(() -> ctor(lon, lat; color = :boguscolour), "`color`")
			@test _mthrows(() -> ctor(lon, lat; color = [:red, :boguscolour, :blue]), "`color[2]`")
			trace = only(ctor(gaps, lat; color = [:red, :green, :blue]).data)
			@test trace.fields[:lon] === gaps
			@test _mF(trace.fields[:marker])[:color] == ["red", "green", "blue"]
			@test _mF(only(ctor(lon, lat; color = "0.35").data).fields[:marker])[:color] == "#595959"
			numeric = [1.0, NaN, 3.0]
			@test _mF(only(ctor(lon, lat; color = numeric, colorscale = "Viridis").data).fields[:marker])[:color] === numeric
		end
		for ctor in (plot_densitymap, plot_densitymapbox)
			@test _mthrows(() -> ctor(lon, lat, Any[1.0, Time(2), 3.0]), "`z[2]`")
			@test only(ctor(lon, lat, gaps).data).fields[:z] === gaps
		end
		@test _mthrows(() -> plot_choropleth(["France"], [1.0 + im]), "`z[1]`")
		for ctor in (plot_choroplethmap, plot_choroplethmapbox)
			@test _mthrows(() -> ctor(_MAP_SQUARE, ["A"], [Day(1)]), "`z[1]`")
			@test _mthrows(() -> ctor(_MAP_SQUARE, ["A"], [1.0]; marker_line_color = ["boguscolour"]), "`marker_line_color[1]`")
		end
	end

	@testset "plot_scattermap, plot_choroplethmap, plot_densitymap" begin
		lon, lat, z = 1.0:3.0, 11.0:13.0, 21.0:23.0
		style = Dict("version" => 8, "sources" => Dict{String, Any}(), "layers" => Any[])
		s = plot_scattermap(lon, lat; color = 31.0:33.0, marker_size = 7.0:9.0, trace = attr(customdata = z),
			style = style, zoom = 0, center_lon = 120)
		t = only(s.data).fields
		@test t[:type] == "scattermap" && t[:lon] == lon && t[:lat] == lat && t[:customdata] == z
		@test _mF(t[:marker])[:color] == 31.0:33.0 && _mF(t[:marker])[:size] == 7.0:9.0
		m = _mroot(s, :map)
		@test m[:style] == style && m[:zoom] == 0 && _mplain(m[:center]) == Dict(:lon => 120)
		c = only(plot_choroplethmap(_MAP_SQUARE, 1:3, z; marker_line_color = :white, marker_line_width = 0,
			marker_opacity = 0, style = "white-bg").data).fields
		@test c[:type] == "choroplethmap" && c[:geojson] == _MAP_SQUARE && c[:z] == z
		@test _mplain(c[:marker]) == Dict(:line => Dict(:color => "white", :width => 0), :opacity => 0)
		@test !haskey(only(plot_densitymap(lon, lat; style = "white-bg").data).fields, :z)
		w = only(plot_densitymap(lon, lat, z; radius = 4.0:6.0).data).fields
		@test w[:z] == z && w[:radius] == 4.0:6.0
		# Lengths, radii, view values and styles are validated.
		@test_throws ArgumentError plot_scattermap(lon, 1.0:2.0)
		@test_throws ArgumentError plot_scattermap(lon, lat; color = 1.0:2.0)
		@test_throws ArgumentError plot_scattermap(lon, lat; marker_size = 1.0:2.0)
		@test_throws ArgumentError plot_choroplethmap(_MAP_SQUARE, 1:2, z)
		@test_throws ArgumentError plot_choroplethmap(_MAP_SQUARE, 1:3, z; marker_line_width = 1.0:2.0)
		@test_throws ArgumentError plot_choroplethmap(_MAP_SQUARE, 1:3, z; marker_opacity = [0.5, 0.5])
		@test_throws ArgumentError plot_densitymap(lon, lat, 1.0:2.0)
		for r in (true, -1, NaN, big(10)^400, [1.0, 0.0, 2.0], [1.0, Inf, 2.0], 1.0:2.0)
			@test_throws ArgumentError plot_densitymap(lon, lat; radius = r)
		end
		for v in (true, NaN, Inf, big"1e400")
			@test_throws ArgumentError plot_scattermap(lon, lat; zoom = v)
			@test_throws ArgumentError plot_scattermap(lon, lat; center_lon = v)
		end
		for bad in ("", "   ", Dict(), 7)
			@test_throws ArgumentError plot_scattermap(lon, lat; style = bad)
		end
		target = plot_scattermap(lon, lat; style = "white-bg")
		@test _matomic(target, () -> plot_densitymap!(target, lon, lat, 1.0:2.0))
		# Tile-map scatter traces take no line style.
		@test !haskey(plot_scattermap([1.0], [2.0]; mode = "lines").data[1].fields, :line)
		@test !haskey(plot_scattermapbox([1.0], [2.0]; mode = "lines").data[1].fields, :line)
	end

	@testset "mapbox cell updates keep the bounds and centre parts they do not set" begin
		sf = _mgrid("mapbox")
		plot_scattermapbox!(sf, [1.0], [2.0]; row = 1, col = 2)
		update_mapboxes!(sf; row = 1, col = 2, bounds_west = -10, bounds_east = 50, bounds_south = -20, bounds_north = 40)
		update_mapboxes!(sf; row = 1, col = 2, bounds_east = 60)
		b = _mroot(sf, :mapbox2)[:bounds]
		@test b[:east] == 60 && b[:west] == -10 && b[:south] == -20 && b[:north] == 40
		update_mapboxes!(sf; row = 1, col = 2, center_lat = 5)
		update_mapboxes!(sf; row = 1, col = 2, center_lon = 7)
		c = _mroot(sf, :mapbox2)[:center]
		@test c[:lat] == 5 && c[:lon] == 7
	end

	@testset "mapbox maps: token-free default style and style validation" begin
		for build! in (p -> plot_scattermapbox!(p, [1.0], [2.0]), p -> plot_densitymapbox!(p, [1.0], [2.0], [3.0]),
			p -> plot_choroplethmapbox!(p, _MAP_SQUARE, ["A"], [1.0]))
			p = Plot()
			build!(p)
			@test _mroot(p, :mapbox)[:style] == "open-street-map"
		end
		kept = plot_scattermapbox([1.0], [2.0]; style = "carto-darkmatter", zoom = 2)
		plot_scattermapbox!(kept, [3.0], [4.0])
		@test _mroot(kept, :mapbox)[:style] == "carto-darkmatter"   # an existing style is kept
		plot_densitymapbox!(kept, [3.0], [4.0], [1.0]; style = "white-bg")
		@test _mroot(kept, :mapbox)[:style] == "white-bg"
		# In a grid only the target cell gets the default.
		sf = _mgrid("mapbox")
		@test plot_scattermapbox!(sf, [1.0], [2.0]; row = 1, col = 2) === sf
		@test _mroot(sf, :mapbox2)[:style] == "open-street-map" && !haskey(_mroot(sf, :mapbox), :style)
		update_mapboxes!(sf; row = 1, col = 2, style = "white-bg")
		plot_densitymapbox!(sf, [1.0], [2.0], [3.0]; row = 1, col = 2)
		@test _mroot(sf, :mapbox2)[:style] == "white-bg"
		for bad in ("", "   ", 7)
			@test_throws ArgumentError plot_scattermapbox([1.0], [2.0]; style = bad)
			@test_throws ArgumentError plot_densitymapbox([1.0], [2.0], [3.0]; style = bad)
			p = plot_scattermapbox([1.0], [2.0])
			@test _matomic(p, () -> plot_scattermapbox!(p, [1.0], [2.0]; style = bad))
			@test _matomic(p, () -> update_mapboxes!(p; style = bad))
		end
		@test _matomic(sf, () -> update_mapboxes!(sf; row = 1, col = 2, style = "  "))
		geo = _mgrid("geo", 1)
		@test _matomic(geo, () -> plot_scattermapbox!(geo, [1.0], [2.0]; row = 1, col = 1))
		# Per-point vectors must match the points.
		@test_throws ArgumentError plot_scattermapbox([1.0, 2.0], [3.0, 4.0]; color = [1.0, 2.0, 3.0])
		@test_throws ArgumentError plot_choroplethmapbox(_MAP_SQUARE, ["A", "B"], [1.0, 2.0]; marker_line_color = ["red"])
		@test_throws ArgumentError plot_densitymapbox([1.0, 2.0], [3.0, 4.0], [1.0, 1.0]; radius = [5.0])
		@test plot_densitymapbox([1.0, 2.0], [3.0, 4.0], [1.0, 1.0]; radius = [5, 6]).data[1].fields[:radius] == [5, 6]
	end

	@testset "plot_choropleth and plot_scattergeo" begin
		g = plot_choropleth(["A"], [1.0]; geojson = _MAP_SQUARE).data[1].fields
		@test g[:locationmode] == "geojson-id" && g[:geojson] == _MAP_SQUARE
		@test plot_choropleth(["France"], [1.0]).data[1].fields[:locationmode] == "country names"
		@test plot_choropleth(["FRA"], [1.0]; locationmode = SubString("ISO-3xyz", 1, 5)).data[1].fields[:locationmode] == "ISO-3"
		@test plot_choropleth(["Alpha"], [1.0]; geojson = _MAP_SQUARE, featureidkey = "properties.name").data[1].fields[:featureidkey] == "properties.name"
		p = plot_choropleth(["France"], [1.0])
		plot_choropleth!(p, ["A"], [2.0]; geojson = "https://example.invalid/regions.geojson")
		@test p.data[2].fields[:locationmode] == "geojson-id"
		for kw in ((locationmode = "geojson-id",), (locationmode = "countries",), (featureidkey = "properties.name",),
			(geojson = 5,), (geojson = "",))
			@test_throws ArgumentError plot_choropleth(["A"], [1.0]; kw...)
		end
		@test _matomic(p, () -> plot_choropleth!(p, ["A"], [1.0]; locationmode = "geojson-id"))
		ok = plot_scattergeo([1.0, 2.0], [3.0, 4.0]; color = ["red", "blue"], marker_size = [4, 6]).data[1].fields
		@test _mF(ok[:marker])[:color] == ["red", "blue"] && _mF(ok[:marker])[:size] == [4, 6]
		@test_throws ArgumentError plot_scattergeo([1.0, 2.0], [3.0, 4.0]; color = ["red"])
		@test_throws ArgumentError plot_scattergeo([1.0, 2.0], [3.0, 4.0]; marker_size = [4.0])
		@test _mthrows(() -> plot_scattergeo([1.0], [2.0]; marker_size = -1), "scattergeo")
		# scattergeo lines follow the active style like plot_scatter.
		with_style(PlotStyle(; linewidth = 3, marker_size = 9, cycle = :dash_marker)) do
			ref = plot_scatter(1:2, [1, 2]; mode = "lines")
			plot_scatter!(ref, 1:2, [2, 1]; mode = "lines")
			fig = plot_scattergeo([1.0, 2.0], [2.0, 3.0]; mode = "lines")
			plot_scattergeo!(fig, [1.0, 2.0], [3.0, 4.0]; mode = "lines", marker_size = 4)
			for i in 1:2
				@test _mF(fig.data[i].fields[:line])[:width] == 3
				@test _mF(fig.data[i].fields[:line])[:dash] == _mF(ref.data[i].fields[:line])[:dash]
			end
			@test _mF(fig.data[1].fields[:marker])[:size] == 9 && _mF(fig.data[2].fields[:marker])[:size] == 4
		end
		@test !haskey(plot_scattergeo([1.0], [2.0]).data[1].fields, :line)
		# A Plot holds one subplot kind: a map or ternary trace onto another kind is rejected.
		for (fig, add!) in ((plot_scatter(1:2, 1:2), f -> plot_scattergeo!(f, [1.0], [2.0])),
				(plot_scatterpolar([0.0, 90], [1.0, 2]), f -> plot_ternary!(f, [0.2], [0.3], [0.5])),
				(plot_scattergeo([1.0], [2.0]), f -> plot_scattermap!(f, [1.0], [2.0])),
				(plot_pie([1.0, 2]), f -> plot_choroplethmapbox!(f, _MAP_SQUARE, ["A"], [1.0])))
			@test _matomic(fig, () -> add!(fig), "cannot be added")
		end
	end

	# (constructor, mutator, data, empty data, cell kind, first argument name, trace subplot key)
	cases = (
		(plot_choropleth, plot_choropleth!, (["France", "Spain"], 1:2), (String[], Float64[]), "geo", "locations", :geo),
		(plot_scattergeo, plot_scattergeo!, (1:2, view([1.0, 2.0], :)), (Float64[], Float64[]), "geo", "lon", :geo),
		(plot_scattermapbox, plot_scattermapbox!, (1:2, [1.0, 2.0]), (Float64[], Float64[]), "mapbox", "lon", :subplot),
		(plot_choroplethmapbox, plot_choroplethmapbox!, (_MAP_SQUARE, ["A"], 1:1), (_MAP_SQUARE, String[], Float64[]), "mapbox", "locations", :subplot),
		(plot_densitymapbox, plot_densitymapbox!, (1:2, [1.0, 2.0], 1:2), (Float64[], Float64[], Float64[]), "mapbox", "lon", :subplot),
		(plot_scattermap, plot_scattermap!, (1:2, view([1.0, 2.0], :)), (Float64[], Float64[]), "map", "lon", :subplot),
		(plot_choroplethmap, plot_choroplethmap!, (_MAP_SQUARE, ["A"], 1:1), (_MAP_SQUARE, String[], Float64[]), "map", "locations", :subplot),
		(plot_densitymap, plot_densitymap!, (1:2, [1.0, 2.0]), (Float64[], Float64[]), "map", "lon", :subplot),
	)

	@testset "common keywords of every map function: $(nameof(ctor))" for (ctor, mut, data, empty, kind, first_name, key) in cases
		who = String(nameof(ctor))
		# Figure options.
		fig = ctor(data...; title = L"Map $\alpha$", width = 600.4, height = 400, fontsize = 12)
		@test _mroot(fig, :title)[:text] == PlotlySupply._label(L"Map $\alpha$")
		@test _mlay(fig)[:width] === 600 && _mlay(fig)[:height] === 400 && _mroot(fig, :font)[:size] == 12
		@test !haskey(_mlay(ctor(data...)), :title)
		for (name, value) in ((:width, 5), (:height, NaN), (:height, true), (:fontsize, 0.5))
			@test_throws ArgumentError ctor(data...; (name => value,)...)
		end
		# Raw plotly attributes go through `trace` only, and the caller's value is not changed.
		raw = attr(hovertemplate = "%{lon}", hoverlabel = attr(bgcolor = "white"), legendgroup = "g")
		before = _mplain(raw)
		t = only(ctor(data...; trace = raw).data).fields
		@test t[:hovertemplate] == "%{lon}" && _mF(t[:hoverlabel])[:bgcolor] == "white" && t[:legendgroup] == "g"
		@test _mplain(raw) == before
		@test only(ctor(data...; trace = Dict("hoverlabel_bgcolor" => "red")).data).fields[:hoverlabel][:bgcolor] == "red"
		for (call, needle) in (
			(() -> ctor(data...; hovertemplate = "%{lon}"), "$(who): unknown keyword argument(s) `hovertemplate`"),
			(() -> ctor(data...; trace = (no_such_attr = 1,)), "$(who): `trace` attribute `no_such_attr` is not a plotly.js"),
			(() -> ctor(data...; trace = (type = "bar",)), "fixed"),
			(() -> ctor(data...; trace = Dict(Symbol(first_name) => [0])), "$(who): `trace` attribute `$(first_name)` sets the trace's"),
			(() -> ctor(data...; trace = attr(name = "raw")), "which comes from the `legend` keyword"),
			(() -> ctor(data...; trace = "hovertemplate"), "$(who): `trace` must be an `attr(...)`"),
			(() -> ctor(empty...), "$(who): `$(first_name)` is empty"),
			(() -> ctor(data...; title = "cost \$5"), "$(who): `title`"),
		)
			@test _mthrows(call, needle)
		end
		# Legend names are mathtext; a name shows the entry of traces plotly hides by default.
		named = only(ctor(data...; legend = "Stations \$\\alpha\$").data).fields
		@test named[:name] == PlotlySupply._label("Stations \$\\alpha\$") && !haskey(named, :legend)
		if named[:type] in ("scattergeo", "scattermap", "scattermapbox")
			@test !haskey(named, :showlegend)
		else
			@test named[:showlegend] === true
		end
		@test !haskey(only(ctor(data...).data).fields, :name)
		# The mutator: appends, updates the title, rejects bad keywords atomically.
		target = ctor(data...)
		@test mut(target, data...; title = "New", legend = L"$\beta$", trace = attr(legendgroup = "m")) === nothing
		@test length(target.data) == 2 && _mroot(target, :title)[:text] == "New"
		@test last(target.data).fields[:name] == PlotlySupply._label(L"$\beta$") && last(target.data).fields[:legendgroup] == "m"
		for (call, needle) in (
			(() -> mut(target, data...; show = true), "$(who)!: mutators do not take `show`"),
			(() -> mut(target, data...; row = 1, col = 1), "$(who)!: `row`/`col` select a SubplotFigure cell"),
			(() -> mut(target, data...; hovertemplate = "x"), "$(who)!: unknown keyword argument(s) `hovertemplate`"),
			(() -> mut(target, data...; legend = "a \$b"), "$(who)!: `legend`"),
			(() -> mut(target, data...; width = 5), "$(who)!: `width`"),
			(() -> mut(target, empty...), "$(who)!: `$(first_name)` is empty"),
		)
			@test _matomic(target, call, needle)
		end
		# SubplotFigure: routed to the chosen cell; errors leave the grid unchanged.
		sf = _mgrid(kind)
		@test mut(sf, data...; row = 1, col = 2) === sf
		@test last(sf.plot.data).fields[key] == "$(kind)2"
		@test _matomic(sf, () -> mut(sf, data...; row = 3, col = 1), "`row` must be in 1:1")
		@test _matomic(sf, () -> mut(sf, empty...; row = 1, col = 1), "`$(first_name)` is empty")
	end

	@testset "map colour scales" begin
		@test plot_choropleth(["France"], [1.0]; colorscale = :viridis).data[1].fields[:colorscale] == _mresolved("viridis")
		@test plot_choroplethmap(_MAP_SQUARE, ["A"], [1.0]; colorscale = "magma_r").data[1].fields[:colorscale] == _mresolved("magma_r")
		@test plot_densitymapbox([0.0], [1.0], [1.0]; colorscale = ["white", "red"]).data[1].fields[:colorscale] == _mresolved(["white", "red"])
		# "Blues" runs light to dark as on a heatmap.
		@test plot_choroplethmapbox(_MAP_SQUARE, ["A"], [1.0]; colorscale = "Blues").data[1].fields[:colorscale] ==
			plot_heatmap(rand(2, 2); colorscale = "Blues").data[1].fields[:colorscale]
		@test !haskey(plot_densitymap([0.0], [1.0]).data[1].fields, :colorscale)
		@test _mthrows(() -> plot_densitymap([0.0], [1.0]; colorscale = "nope"), "plot_densitymap: unknown colorscale")
		# Numeric scatter-map colours (RdBu runs red to blue).
		for (ctor, mut) in ((plot_scattergeo, plot_scattergeo!), (plot_scattermap, plot_scattermap!), (plot_scattermapbox, plot_scattermapbox!))
			who = String(nameof(ctor))
			mk = _mF(ctor([0.0, 1.0], [0.0, 1.0]; color = [1.0, 2.0], colorscale = "RdBu").data[1].fields[:marker])
			@test mk[:colorscale] == _mresolved("RdBu") && first(mk[:colorscale])[2] == "#67001F" && mk[:color] == [1.0, 2.0]
			@test !haskey(_mF(ctor([0.0], [1.0]; color = [3]).data[1].fields[:marker]), :colorscale)
			target = ctor([0.0], [1.0])
			mut(target, [1.0], [2.0]; color = [5], colorscale = :viridis)
			@test _mF(last(target.data).fields[:marker])[:colorscale] == _mresolved("viridis")
			for (call, needle) in (
				(() -> ctor([0.0], [1.0]; colorscale = "RdBu"), "$(who): `colorscale` colours numeric `color` values"),
				(() -> ctor([0.0], [1.0]; color = "red", colorscale = "RdBu"), "$(who): `colorscale` colours numeric `color` values"),
				(() -> ctor([0.0], [1.0]; trace = attr(marker = attr(line = attr(colorscale = "RdBu")))), "$(who): `trace` may not set a `colorscale`"),
				(() -> ctor([0.0], [1.0]; trace = attr(marker_color = "red")), "is set by the `color` keyword"),
				(() -> ctor([0.0], [1.0]; trace = attr(mode = "lines")), "which comes from the `mode` keyword"),
			)
				@test _mthrows(call, needle)
			end
			@test _matomic(target, () -> mut(target, [1.0], [2.0]; color = [1], colorscale = "nope"), "$(who)!: unknown colorscale")
			mk = _mF(ctor([0.0], [1.0]; color = "red", trace = attr(marker_symbol = "square")).data[1].fields[:marker])
			@test (mk[:color], mk[:symbol]) == ("red", "square")   # other marker attributes pass through
		end
		@test _mthrows(() -> plot_choropleth(["USA"], [1.0]; trace = attr(locationmode = "ISO-3")), "which comes from the `locationmode` keyword")
		@test _mthrows(() -> plot_densitymap([0.0], [1.0]; trace = attr(radius = 3)), "which comes from the `radius` keyword")
	end

	@testset "a single map keeps its legend off the colorbar" begin
		at(fig) = (l = _mroot(fig, :legend); (l[:x], l[:xanchor], l[:y], l[:yanchor]))
		left, right = (0.02, "left", 0.97, "top"), (0.98, "right", 0.97, "top")
		geo = plot_choropleth(["France", "Germany"], [1.0, 2.0]; legend = "Regions \$\\alpha\$", scope = "europe")
		@test at(geo) == left   # a vertical colorbar: the legend takes the top-left corner
		plot_scattergeo!(geo, [2.35], [48.86]; legend = "cities")
		@test at(geo) == left
		@test at(plot_densitymap([2.0, 2.5], [2.0, 2.5], [1.0, 2.0]; legend = "density")) == left
		@test at(plot_scattergeo([2.35, 13.4], [48.86, 52.52]; legend = "cities")) == right   # no colorbar
		pts = plot_scattermap([2.0, 3.0], [48.0, 49.0]; color = [1.0, 2.0], colorscale = "Viridis", legend = "pts")
		@test at(pts) == right   # numeric marker colours draw no bar by default
		plot_scattermap!(pts, [4.0], [50.0]; color = [3.0], colorscale = "Viridis", legend = "bar", trace = attr(marker_showscale = true))
		@test at(pts) == left
		@test at(plot_choropleth(["France"], [1.0]; legend = "r", trace = attr(colorbar_orientation = "h"))) == right
		placed = plot_scattergeo([2.35], [48.86]; legend = "p")
		set_legend!(placed; position = :bottomright)
		before = at(placed)
		plot_choropleth!(placed, ["France"], [1.0]; legend = "r")
		@test at(placed) == before   # a user-placed legend stays
	end

	@testset "update_maps!" begin
		style = Dict("version" => 8, "sources" => Dict{String, Any}(), "layers" => Any[])
		layout = Layout()
		layout.fields[:map] = attr(domain = attr(x = [0.0, 0.4], y = [0.0, 1.0]), center = attr(lon = 10, lat = 20), style = "white-bg")
		layout.fields[:map2] = attr(domain = attr(x = [0.6, 1.0], y = [0.0, 1.0]), center = attr(lon = 30, lat = 40))
		layout.fields[:mapbox] = attr(zoom = 9)
		layout.fields[:map0] = attr(zoom = 8)   # not a valid map key
		fig = Plot(GenericTrace[], layout)
		# Every map root is updated; domains, other centre fields and non-map roots are kept.
		@test update_maps!(fig; style = style, zoom = 0, center_lat = 5) === fig
		for (key, lon, x) in ((:map, 10, [0.0, 0.4]), (:map2, 30, [0.6, 1.0]))
			m = _mroot(fig, key)
			@test m[:style] == style && m[:zoom] == 0
			@test _mplain(m[:center]) == Dict(:lon => lon, :lat => 5) && _mplain(m[:domain])[:x] == x
		end
		@test _mroot(fig, :mapbox)[:zoom] == 9 && _mroot(fig, :map0)[:zoom] == 8
		for kw in ((zoom = NaN,), (center_lon = true,), (bearing = Inf,), (pitch = -Inf,), (style = Dict(),),
			(bounds = Dict(:west => NaN),), (center = nothing, center_lon = 3), (bounds_west = 0, bounds = nothing))
			@test _matomic(fig, () -> update_maps!(fig; kw...))
		end
		for (field, leaf) in ((:center, :lat), (:bounds, :east))
			conflicting = Dict{Any,Any}(leaf => 1, String(leaf) => 2)
			@test _matomic(fig, () -> update_maps!(fig; field => conflicting), "map update.$field")
			with = attr()
			with.fields[field] = conflicting
			@test _matomic(fig, () -> update_maps!(fig, with), "map update.$field")
			@test length(conflicting) == 2
		end
		# `nothing` clears; structured objects compose with flattened keywords and are not mutated.
		update_maps!(fig; center = nothing, bounds = nothing)
		@test _mroot(fig, :map)[:center] === nothing && _mroot(fig, :map2)[:bounds] === nothing
		caller_center, with = Dict("lon" => 12), attr()
		with.fields[:center] = caller_center
		with.fields[:bounds] = (west = -4,)
		update_maps!(fig, with; center_lat = 34, bounds_east = 5)
		@test caller_center == Dict("lon" => 12)
		@test _mplain(_mroot(fig, :map)[:center]) == Dict(:lon => 12, :lat => 34)
		@test _mplain(_mroot(fig, :map)[:bounds]) == Dict(:west => -4, :east => 5)
		for obj in (p -> p, p -> p.layout)   # a Plot or its Layout
			p = plot_scattermap([1.0], [2.0]; center_lon = 1, center_lat = 2)
			update_maps!(obj(p); center_lon = 3, center = attr(lat = 9))
			@test _mplain(_mroot(p, :map)[:center]) == Dict(:lon => 3, :lat => 9)
		end
		# A `nothing` root and a String-keyed root are updated in place.
		q = plot_scattermap([1.0], [2.0])
		q.layout.fields[:map2] = nothing
		update_maps!(q; zoom = 4)
		@test _mroot(q, :map2)[:zoom] == 4 && _mroot(q, :map)[:zoom] == 4
		sroot = Dict{String, Any}("style" => style)
		sl = Layout()
		sl.fields[:map] = sroot
		sp = Plot(GenericTrace[], sl)
		update_maps!(sp; zoom = 2)
		@test _mlay(sp)[:map]["zoom"] == 2 && _mlay(sp)[:map]["style"] == style && !haskey(sroot, "zoom")
	end

	@testset "update_maps! on a live window rolls back when the renderer fails" begin
		ec = _LifecycleFakeElectron()
		sp = PlotlySupply._create_syncplot_window(ec, plot_scattermap([0.0], [0.0]; style = "white-bg"); app = :fake, show = false)
		try
			@test sp.window.use_content_size
			before = _mstate(sp.plot)
			ec.run_error = ErrorException("injected renderer failure")
			@test_throws Exception update_maps!(sp; zoom = 4)
			@test _mstate(sp.plot) == before
		finally
			ec.run_error = nothing
			close(sp)
		end
	end

	@testset "update_maps!, update_mapboxes!, update_geos!, update_scenes! on grids" begin
		sm = _mgrid("map")
		relayout!(sm; map2 = nothing)
		update_maps!(sm; row = 1, col = 2, zoom = 3)
		@test _mroot(sm, :map2)[:zoom] == 3 && !haskey(_mroot(sm, :map), :zoom)
		sg = _mgrid("geo")
		domain = _mplain(_mroot(sg, :geo)[:domain])
		@test_logs (:warn, r"ignores `domain`") update_geos!(sg; row = 1, col = 1, domain = attr(x = [0.0, 0.2]))
		@test _mplain(_mroot(sg, :geo)[:domain]) == domain
		@test_logs (:warn, r"ignores `domain`") update_mapboxes!(_mgrid("mapbox", 1); domain_x = [0.0, 0.5])
		@test_logs (:warn, r"ignores `domain`") update_maps!(_mgrid("map", 1); domain_x = [0.0, 0.5])
		# update_geos! on a grid changes one cell: the active one without row/col.
		@test update_geos!(sg; showland = true) === sg
		@test _mroot(sg, :geo)[:showland] === true && !haskey(_mroot(sg, :geo2), :showland)
		relayout!(sg; geo2 = nothing)
		update_geos!(sg; row = 1, col = 2, showocean = true)
		@test _mroot(sg, :geo2)[:showocean] === true && !haskey(_mroot(sg, :geo), :showocean)
		sc = _mgrid("scene")
		@test update_scenes!(sc; row = 1, col = 2, aspectmode = "cube") === sc
		@test _mroot(sc, :scene2)[:aspectmode] == "cube" && !haskey(_mroot(sc, :scene), :aspectmode)
		update_scenes!(sc; dragmode = "orbit")
		@test all(_mroot(sc, k)[:dragmode] == "orbit" for k in (:scene, :scene2))
	end

	@testset "subplot grids with map cells" begin
		specs = [Spec(kind = "map") Spec(kind = "mapbox") Spec(kind = "scattermap")
			Spec(kind = "scattermapbox") missing Spec(kind = "densitymap")]
		sf = subplots(2, 3; sync = false, show = false, specs = specs,
			insets = [Inset(cell = (1, 1), kind = "choroplethmap"), Inset(cell = (1, 2), kind = "densitymapbox")])
		for key in (:map, :mapbox, :map2, :mapbox2, :map3, :map4, :mapbox3)
			@test haskey(_mroot(sf, key), :domain)
		end
		@test _mplain(_mroot(sf, :map4)[:domain]) == _mplain(_mroot(sf, :map)[:domain])   # insets share their cell's domain here
		lon, lat = 1.0:3.0, 4.0:6.0
		plot_scattermap!(sf, lon, lat; row = 1, col = 3)
		@test sf.plot.data[end].fields[:subplot] == "map2"
		plot_densitymap!(sf, lon, lat; row = 2, col = 3)
		@test sf.plot.data[end].fields[:subplot] == "map3"
		plot_choroplethmap!(sf, _MAP_SQUARE, 1:3, 7.0:9.0; row = 1, col = 1)
		@test sf.plot.data[end].fields[:subplot] == "map"
		selection = (sf.current_row, sf.current_col)
		@test _matomic(sf, () -> plot_scattermap!(sf, lon, lat; row = 1, col = 2))      # a mapbox cell
		@test _matomic(sf, () -> plot_scattermapbox!(sf, lon, lat; row = 1, col = 1))   # a map cell
		@test _matomic(sf, () -> plot_scattermap!(sf, lon, lat; row = 2, col = 2))      # a blank cell
		@test (sf.current_row, sf.current_col) == selection
		geo = _mgrid("geo")
		@test _matomic(geo, () -> plot_densitymap!(geo, [1.0], [2.0], nothing; row = 1, col = 1))
		dm = _mgrid("map")
		plot_densitymap!(dm, [1.0], [2.0], nothing; row = 1, col = 2)
		@test dm.plot.data[end].fields[:subplot] == "map2" && !haskey(dm.plot.data[end].fields, :z)
		update_maps!(sf; row = 1, col = 3, center_lon = 100, zoom = 0)
		@test _mroot(sf, :map2)[:zoom] == 0 && _mroot(sf, :map2)[:center][:lon] == 100 && !haskey(_mroot(sf, :map), :zoom)
		@test make_subplots(rows = 1, cols = 1, specs = fill(Spec(kind = "map"), 1, 1)) isa Plot
		blank = subplots(1, 1; sync = false, show = false, specs = fill(missing, 1, 1))
		@test _matomic(blank, () -> plot_scatter!(blank, [1.0], [2.0]))
		# Titles are centred over map cells; blank cells, rows and columns get none.
		titled = subplots(2, 2; sync = false, show = false, specs = Union{Missing, Spec}[Spec(kind = "map") missing; Spec(kind = "mapbox") Spec(kind = "map")],
			subplot_titles = ["map-11" "blank"; "legacy-21" "map-22"])
		ann = Dict(_mF(a)[:text] => _mF(a) for a in _mlay(titled)[:annotations])
		@test Set(keys(ann)) == Set(["map-11", "legacy-21", "map-22"])
		for (text, key) in ("map-11" => :map, "legacy-21" => :mapbox, "map-22" => :map2)
			d = _mplain(_mroot(titled, key)[:domain])
			@test ann[text][:x] ≈ sum(d[:x]) / 2 && ann[text][:y] ≈ d[:y][2]
		end
		lane_specs = Matrix{Union{Missing, Spec}}(missing, 3, 3)
		lane_specs[1, 3], lane_specs[3, 1] = Spec(kind = "map"), Spec(kind = "mapbox")
		lanes = subplots(3, 3; sync = false, show = false, specs = lane_specs, column_titles = ["L", "E", "R"],
			row_titles = ["top", "empty", "bottom"], x_title = "all-x", y_title = "all-y")
		la = Dict(_mF(a)[:text] => _mF(a) for a in _mlay(lanes)[:annotations])
		@test Set(keys(la)) == Set(["L", "R", "top", "bottom", "all-x", "all-y"])
		rd = _mplain(_mroot(lanes, :map)[:domain])
		@test la["R"][:x] ≈ sum(rd[:x]) / 2 && la["top"][:y] ≈ sum(rd[:y]) / 2 && la["top"][:textangle] == 90
	end

	@testset "shared axes, specs and subplot titles" begin
		# shared "all" follows plotly.py: the bottom-left cell is the reference; only
		# the bottom row keeps x tick labels and only the first column y tick labels.
		matches(f, k) = get(_mroot(f, k), :matches, nothing)
		ticks(f, k) = get(_mroot(f, k), :showticklabels, true)
		for f in (make_subplots(rows = 2, cols = 2, shared_xaxes = "all", shared_yaxes = "all"),
			subplots(2, 2; sync = false, show = false, shared_xaxes = "all", shared_yaxes = "all"))
			@test matches(f, :xaxis3) === nothing && all(matches(f, k) == "x3" for k in (:xaxis, :xaxis2, :xaxis4))
			@test all(matches(f, k) == "y3" for k in (:yaxis, :yaxis2, :yaxis4))
			@test [ticks(f, k) for k in (:xaxis, :xaxis2, :xaxis3, :xaxis4)] == [false, false, true, true]
			@test [ticks(f, k) for k in (:yaxis, :yaxis2, :yaxis3, :yaxis4)] == [true, false, true, false]
		end
		bottom = make_subplots(rows = 3, cols = 3, start_cell = "bottom-left", shared_xaxes = "all", shared_yaxes = "all")
		@test matches(bottom, :xaxis) === nothing && all(matches(bottom, Symbol("xaxis", i)) == "x" for i in 2:9)
		@test all(ticks(bottom, Symbol("xaxis", i)) === false for i in 4:9)
		# A non-xy reference cell is skipped.
		mixed = subplots(2, 2; sync = false, show = false, specs = [Spec() Spec(); Spec(kind = "map") Spec()], shared_xaxes = "all")
		@test matches(mixed, :xaxis3) === nothing && matches(mixed, :xaxis) == "x3"
		# shared = true with blank and map cells: columns and rows link around them.
		shared = subplots(2, 3; sync = false, show = false, shared_xaxes = true, shared_yaxes = true,
			specs = Union{Missing, Spec}[Spec(kind = "xy") missing Spec(kind = "xy"); Spec(kind = "xy") Spec(kind = "map") Spec(kind = "xy")])
		@test matches(shared, :xaxis) == "x3" && matches(shared, :xaxis2) == "x4" && matches(shared, :yaxis2) == "y"
		@test ticks(shared, :xaxis) === false && ticks(shared, :yaxis4) === false && matches(shared, :yaxis) === nothing
		# specs must match the grid.
		@test _mthrows(() -> subplots(2, 2; sync = false, show = false, specs = [Spec() Spec()]), "(2, 2)")
		@test_throws ArgumentError make_subplots(rows = 2, cols = 2, specs = [Spec() Spec()])
		# subplot_titles: a 1xN row lists the cells in order, skipping spanned ones.
		titles(f) = [_mF(a)[:text] for a in _mlay(f)[:annotations]]
		@test _mstate(subplots(2, 2; sync = false, show = false, subplot_titles = ["P1" "P2" "P3" "P4"])) ==
			_mstate(subplots(2, 2; sync = false, show = false, subplot_titles = ["P1" "P2"; "P3" "P4"]))
		spans = Union{Missing, Spec}[Spec(colspan = 2) missing; Spec() Spec()]
		@test titles(subplots(2, 2; sync = false, show = false, specs = spans, subplot_titles = ["Top" "BL" "BR"])) == ["Top", "BL", "BR"]
		@test titles(subplots(2, 2; sync = false, show = false, subplot_titles = ["only" "two"])) == ["only", "two"]
		@test_throws ArgumentError subplots(2, 2; sync = false, show = false, subplot_titles = ["a" "b" "c" "d" "e"])
	end

	@testset "HTML of a map figure loads the plotly.js that draws map traces" begin
		io = IOBuffer()
		show(io, MIME("text/html"), plot_scattermap([0.0], [0.0]; style = "white-bg"); include_plotlyjs = "cdn", full_html = true)
		html = String(take!(io))
		@test occursin("https://cdn.plot.ly/plotly-2.35.2.min.js", html) && occursin("\"type\":\"scattermap\"", html)
	end
end

@testset "the projections of the bundled plotly.js 2.35.2" begin
	f = plot_scattergeo([10.0, 20.0], [0.0, 30.0]; projection = "equal earth")
	@test _mF(_mroot(f, :geo)[:projection])[:type] == "equal earth"
	@test _mthrows(() -> plot_scattergeo([10.0], [0.0]; projection = "equal mars"), "plot_scattergeo: `projection` must be one of")
end
