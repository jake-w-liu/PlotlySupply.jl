using Test, PlotlySupply

isdefined(@__MODULE__, :_PLOTLYSUPPLY_TESTUTILS) || include("testutils.jl")

# Geographic (geo) and MapLibre tile (map) maps, their updaters and grid cells.
const _MAP_SQUARE = Dict("type" => "FeatureCollection", "features" => [Dict("type" => "Feature", "id" => "A",
    "properties" => Dict("name" => "Alpha"), "geometry" => Dict("type" => "Polygon", "coordinates" => [[[0, 0], [0, 5], [5, 5], [5, 0], [0, 0]]]))])

_mroot(fig, key...) = _lookup(PlotlySupply._plot_obj(fig).layout, key...)
_mmissing(fig, key...) = try _mroot(fig, key...); false catch e; e isa KeyError end
_mstate(fig) = PlotlySupply.PlotlyBase.JSON.json(PlotlySupply._plot_obj(fig); allownan = true)
# `f()` throws an ArgumentError naming `needle` and leaves `fig` as it was.
function _mrejects(f, needle, fig = Plot())
    before = _mstate(fig)
    err = try f(); nothing catch e; e end
    return err isa ArgumentError && occursin(needle, err.msg) && _mstate(fig) == before
end
_mgrid(kind, n = 2) = subplots(1, n; sync = false, specs = fill(Spec(kind = kind), 1, n))
# (constructor, mutator, data, trace type, cell kind, data fields)
const _MAP_CASES = (
    (plot_choropleth, plot_choropleth!, (["France", "Spain"], [1.0, 2.0]), "choropleth", "geo", (:locations, :z)),
    (plot_scattergeo, plot_scattergeo!, ([1.0, 2.0], [3.0, 4.0]), "scattergeo", "geo", (:lon, :lat)),
    (plot_scattermap, plot_scattermap!, ([1.0, 2.0], [3.0, 4.0]), "scattermap", "map", (:lon, :lat)),
    (plot_choroplethmap, plot_choroplethmap!, (_MAP_SQUARE, ["A"], [1.0]), "choroplethmap", "map", (:geojson, :locations, :z)),
    (plot_densitymap, plot_densitymap!, ([1.0, 2.0], [3.0, 4.0], [5.0, 6.0]), "densitymap", "map", (:lon, :lat, :z)),
)
@testset "map functions: $(type)" for (ctor, mut, data, type, kind, fields) in _MAP_CASES
    fig = ctor(data...; title = "T", width = 600, height = 400, fontsize = 12, legend = "a")
    tr = only(fig.data)
    @test tr[:type] == type && tr[:name] == "a" && [tr[f] for f in fields] == collect(data)
    _test_cartesian_options(fig; title = "T", width = 600, height = 400, fontsize = 12)
    @test mut(fig, data...; title = "New") === nothing
    @test length(fig.data) == 2 && _mroot(fig, :title, :text) == "New"
    @test _mrejects(() -> ctor(data...; bogus = 1), "$(nameof(ctor)): unknown keyword argument(s) `bogus`")
    @test _mrejects(() -> mut(fig, data...; show = true), "$(nameof(mut)): mutators do not take `show`", fig)
    @test _mrejects(() -> mut(plot_scatter(1:2, 1:2), data...), "cannot be added")
    sf = _mgrid(kind)
    @test mut(sf, data...; row = 1, col = 2) === sf
    @test only(sf.plot.data)[kind == "geo" ? :geo : :subplot] == "$(kind)2"
    @test _mrejects(() -> mut(sf, data...; row = 3, col = 1), "`row` must be in 1:1", sf)
end
@testset "scatter maps: colours, sizes, gaps and the raw `trace` attributes" begin
    lon, lat = [1.0, 2.0, 3.0], [41.0, 42.0, 43.0]
    for ctor in (plot_scattergeo, plot_scattermap)
        tr = only(ctor(Union{Float64, Missing}[1.0, missing, 3.0], lat; color = [:red, "0.35", :blue], marker_size = [4, 5, 6]).data)
        @test isequal(tr[:lon], [1.0, missing, 3.0])
        @test _lookup(tr, :marker, :color) == ["red", "#595959", "blue"] && _lookup(tr, :marker, :size) == [4, 5, 6]
        tr = only(ctor(lon, lat; color = [1.0, 2.0, 3.0], colorscale = "RdBu", trace = attr(marker_symbol = "square")).data)
        @test _lookup(tr, :marker, :color) == [1.0, 2.0, 3.0] && _lookup(tr, :marker, :colorscale)[1][2] == "#67001F"
        @test _lookup(tr, :marker, :symbol) == "square"
        for (kw, needle) in (((color = "nope",), "`color`"), ((color = [1.0],), "color must share"), ((marker_size = [1.0],), "marker_size must share"),
                ((colorscale = "RdBu",), "`colorscale` colours numeric"), ((trace = (no_such_attr = 1,),), "no_such_attr"))
            @test _mrejects(() -> ctor(lon, lat; kw...), needle)
        end
        @test _mrejects(() -> ctor(lon, lat[1:2]), "lat")
        @test _mrejects(() -> ctor(Float64[], Float64[]), "`lon` is empty")
    end
    @test !haskey(only(plot_scattermap(lon, lat; mode = "lines").data).fields, :line)
    with_style(PlotStyle(; linewidth = 3, marker_size = 9)) do     # scattergeo follows the active style
        tr = only(plot_scattergeo(lon, lat; mode = "lines+markers").data)
        @test _lookup(tr, :line, :width) == 3 && _lookup(tr, :marker, :size) == 9
    end
end
@testset "choropleth and density maps" begin
    @test only(plot_choropleth(["A"], [1.0]; geojson = _MAP_SQUARE).data)[:locationmode] == "geojson-id"
    @test only(plot_choropleth(["France"], [1.0]).data)[:locationmode] == "country names"
    tr = only(plot_choropleth(["Alpha"], [1.0]; geojson = _MAP_SQUARE, featureidkey = "properties.name", colorscale = "Blues").data)
    @test tr[:featureidkey] == "properties.name" && tr[:colorscale] == plot_heatmap(rand(2, 2); colorscale = "Blues").data[1][:colorscale]
    c = only(plot_choroplethmap(_MAP_SQUARE, ["A"], [1.0]; marker_line_color = :white, marker_line_width = 0, marker_opacity = 0.5).data)
    @test (_lookup(c, :marker, :line, :color), _lookup(c, :marker, :line, :width), _lookup(c, :marker, :opacity)) == ("white", 0, 0.5)
    w = only(plot_densitymap([1.0, 2.0], [3.0, 4.0]; radius = [5, 6]).data)
    @test w[:radius] == [5, 6] && !haskey(w.fields, :z)
    for (call, needle) in ((() -> plot_choropleth(["A"], [1.0]; locationmode = "countries"), "locationmode"),
            (() -> plot_choropleth(["A"], [1.0, 2.0]), "z"), (() -> plot_choroplethmap(_MAP_SQUARE, ["A"], [1.0, 2.0]), "z"),
            (() -> plot_densitymap([1.0], [2.0]; radius = -1), "radius"), (() -> plot_densitymap([1.0], [2.0], [1.0, 2.0]), "z"),
            (() -> plot_densitymap([1.0], [2.0]; colorscale = "nope"), "unknown colorscale"),
            (() -> plot_scattergeo([1.0], [2.0]; projection = "equal mars"), "`projection` must be one of"))
        @test _mrejects(call, needle)
    end
    @test _mroot(plot_scattergeo([1.0], [2.0]; projection = "equal earth", scope = "europe"), :geo, :projection, :type) == "equal earth"
end
@testset "a geo map is zoomed to its data, a stated scope is shown whole" begin
    # Fitting to the two locations moves their markers farther apart.
    function separation(f)
        boxes = _svg_boxes(f, ["path.point"])[1]["path.point"]
        @test length(boxes) == length(lon)
        a, b = boxes
        return hypot(a[1] - b[1], a[2] - b[2])
    end
    lon, lat = [121.5, 120.3], [25.0, 22.6]
    @test _mmissing(plot_scattergeo(lon, lat), :geo, :fitbounds)
    whole = plot_scattergeo(lon, lat; scope = "asia")
    zoomed = plot_scattergeo(lon, lat; scope = "asia")
    relayout!(zoomed; geo_fitbounds = "locations")
    @test _mroot(whole, :geo, :fitbounds) === false && _mroot(zoomed, :geo, :fitbounds) == "locations"
    @test separation(whole) < separation(zoomed)
end
@testset "country names and unknown places" begin
    old = PlotlySupply._RETIRED_COUNTRY_NAMES
    @test all(PlotlySupply._current_country_name(name) == name for name in values(old))     # no chains
    fig = Plot(choropleth(locations = ["Korea, Dem. People’s Rep.", "Republic of the Congo", "Atlantis"], z = [1, 2, 3],
        locationmode = "country names"))
    svg = @test_logs (:warn, r"does not know these locations.*: Atlantis$") match_mode = :any String(savefig(fig; format = "svg"))
    @test count("choroplethlocation", svg) == 3 && fig.data[1][:locations][1] == "Korea, Dem. People’s Rep."
    drawn(name) = match(r"class=\"choroplethlocation\"[^>]* d=\"([^\"]+)\"",
        String(savefig(plot_choropleth([name], [1.0]; scope = "africa"); format = "svg")))[1]
    @test drawn("Republic of the Congo") == drawn("COG") != drawn("COD")
end
@testset "the legend of a map stands beside or below it, clear of its colour bar" begin
    lon, lat = [2.35, 13.4], [48.86, 52.52]
    side(fig) = (_mroot(fig, :legend, :xanchor), _mroot(fig, :legend, :yanchor))
    @test side(plot_scattergeo(lon, lat; legend = "p")) == ("center", "bottom")
    @test side(plot_scattergeo(lon, lat; legend = "p", scope = "europe")) == ("left", "top")        # as high as wide
    @test side(plot_scattermap(lon, lat; legend = "p", style = "white-bg")) == ("center", "bottom")
    f = plot_choropleth(["France", "Germany"], [1.0, 2.0]; scope = "europe")
    plot_scattergeo!(f, lon, lat; legend = "p")
    s = plot_surface(1:3, 1:3, rand(3, 3)); plot_scatter3d!(s, 1:3, 1:3, 1:3; legend = "p")
    set_legend!(s; position = :outside_right)
    for fig in (f, s)
        boxes, W, _ = _svg_boxes(fig, ("g.legend", "g.colorbar g.cbfills, g.colorbar g.cbaxis"))
        legend = only(boxes["g.legend"])
        @test legend[1] > maximum(b -> b[3], boxes["g.colorbar g.cbfills, g.colorbar g.cbaxis"]) && legend[3] <= W
    end
end
@testset "tile map view and style" begin
    f = plot_scattermap([1.0], [2.0]; style = "white-bg", zoom = 0, center_lon = 120, center_lat = 5)
    @test (_mroot(f, :map, :style), _mroot(f, :map, :zoom)) == ("white-bg", 0)
    @test (_mroot(f, :map, :center, :lon), _mroot(f, :map, :center, :lat)) == (120, 5)
    plot_scattermap!(f, [3.0], [4.0])
    @test _mroot(f, :map, :style) == "white-bg"             # a later trace keeps the style
    sf = _mgrid("map")                                      # a zoom alone shows the data, not (0, 0)
    plot_scattermap!(sf, [2.0, 14.0], [48.0, 52.0]; row = 1, col = 2, zoom = 4)
    @test _mroot(sf, :map2, :center, :lon) ≈ (2 + 14) / 2
    for (kw, needle) in (((style = " ",), "style"), ((zoom = NaN,), "zoom"))
        @test _mrejects(() -> plot_scattermap!(f, [1.0], [2.0]; kw...), needle, f)
    end
end
@testset "the old Mapbox names draw MapLibre maps" begin
    Base.CoreLogging.with_logger(Base.CoreLogging.NullLogger()) do      # deprecation warnings
        for (old, mut, args, type) in ((plot_scattermapbox, plot_scattermapbox!, ([1.0], [2.0]), "scattermap"),
                (plot_choroplethmapbox, plot_choroplethmapbox!, (_MAP_SQUARE, ["A"], [1.0]), "choroplethmap"),
                (plot_densitymapbox, plot_densitymapbox!, ([1.0], [2.0], [3.0]), "densitymap"))
            fig = old(args...); mut(fig, args...)
            @test [t[:type] for t in fig.data] == [type, type] && haskey(fig.layout.fields, :map) && !haskey(fig.layout.fields, :mapbox)
        end
        sf = _mgrid("mapbox")
        plot_scattermapbox!(sf, [1.0], [2.0]; row = 1, col = 2)
        update_mapboxes!(sf; row = 1, col = 2, zoom = 3)
        @test only(sf.plot.data)[:subplot] == "map2" && _mroot(sf, :map2, :zoom) == 3
        add_trace!(sf, scattermapbox(lon = [1.0], lat = [2.0]); row = 1, col = 2)
        @test last(sf.plot.data)[:type] == "scattermap" && last(sf.plot.data)[:subplot] == "map2"
    end
end
@testset "update_maps!, update_geos! and grid cells" begin
    # A zoom without a centre shows the middle of the points, across 180° too.
    centre(f) = (_mroot(f, :map, :center, :lon), _mroot(f, :map, :center, :lat))
    @test all(centre(plot_scattermap([2.0, 14.0], [48.0, 52.0]; zoom = 4, style = "white-bg")) .≈ (8, 50))
    @test abs(centre(plot_densitymap([179.0, -179.0], [1.0, 3.0], [1, 2]; zoom = 4, style = "white-bg"))[1]) ≈ 180
    # Neither half of an incomplete coordinate pair shifts the view.
    g = plot_scattermap([2.0, 14, 140, NaN], [48.0, 52, missing, -70]; zoom = 4, style = "white-bg")
    @test centre(g) == (8, 50)
    g = plot_scattermap([2.0], [48.0]; style = "white-bg")
    plot_scattermap!(g, [14.0, 140.0], [52.0, NaN]; zoom = 4)
    @test centre(g) == (8, 50)
    @test _mmissing(plot_scattermap([1.0, NaN], [NaN, 3.0]; zoom = 4), :map, :center)
    f = plot_scattermap([1.0], [2.0]; center_lon = 1, center_lat = 2, style = "white-bg")
    @test update_maps!(f; zoom = 4, center_lat = 9) === f
    @test (_mroot(f, :map, :zoom), _mroot(f, :map, :center, :lat), _mroot(f, :map, :center, :lon)) == (4, 9, 1)
    @test _mrejects(() -> update_maps!(f; zoom = NaN), "zoom", f)
    update_maps!(f; bounds_west = -10, bounds_east = 50); update_maps!(f; bounds_east = 60)
    @test (_mroot(f, :map, :bounds, :west), _mroot(f, :map, :bounds, :east)) == (-10, 60)
    sm = _mgrid("map")
    update_maps!(sm; row = 1, col = 2, zoom = 3)
    @test _mroot(sm, :map2, :zoom) == 3 && _mmissing(sm, :map, :zoom)
    sg = _mgrid("geo")
    update_geos!(sg; row = 1, col = 2, showocean = true)
    @test _mroot(sg, :geo2, :showocean) === true && _mmissing(sg, :geo, :showocean)
    @test_logs (:warn, r"ignores `domain`") update_geos!(sg; row = 1, col = 1, domain = attr(x = [0.0, 0.2]))
    @test_logs (:warn, r"ignores `domain`") update_maps!(sm; row = 1, col = 1, domain_x = [0.0, 0.5])

    # Cells of another kind refuse a map trace; titles sit over their map cell.
    titled = subplots(1, 2; sync = false, specs = [Spec(kind = "map") Spec(kind = "geo")], subplot_titles = ["M" "G"])
    @test _mrejects(() -> plot_scattermap!(titled, [1.0], [2.0]; row = 1, col = 2), "geo", titled)
    ann = first(_mroot(titled, :annotations))
    @test ann[:text] == "M" && ann[:x] ≈ sum(_mroot(titled, :map, :domain, :x)) / 2
end
