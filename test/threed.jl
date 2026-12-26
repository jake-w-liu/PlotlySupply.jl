# 3-D figures: trace constructors and mutators, camera (view!), scene!, 3-D
# annotate!, aspect, SubplotFigure scene cells and one real export.
using Test, PlotlySupply, Base64

isdefined(@__MODULE__, :_PLOTLYSUPPLY_TESTUTILS) || include("testutils.jl")

_t3F(v) = v isa PlotlyBase.PlotlyAttribute ? v.fields : v
_t3lay(f) = (f isa SubplotFigure ? f.plot : f).layout.fields
_t3sc(f, key = :scene) = _t3F(_t3lay(f)[key])
_t3ax(f, a, key = :scene) = _t3F(_t3sc(f, key)[a])
_t3title(f, a, key = :scene) = _t3F(_t3ax(f, a, key)[:title])[:text]
_t3xyz(v) = (d = _t3F(v); Float64[d[:x], d[:y], d[:z]])
_t3cam(f, key = :scene) = _t3F(_t3sc(f, key)[:camera])
_t3ratio(f) = _t3xyz(_t3sc(f)[:aspectratio])
_t3center(f, key = :scene) = haskey(_t3cam(f, key), :center) ? _t3xyz(_t3cam(f, key)[:center]) : zeros(3)
_t3offset(f, key = :scene) = _t3xyz(_t3cam(f, key)[:eye]) .- _t3center(f, key)
_t3dist(f, key = :scene) = sqrt(sum(abs2, _t3offset(f, key)))
_t3sph(elev, azim) = [cosd(elev) * cosd(azim), cosd(elev) * sind(azim), sind(elev)]
_t3line(t) = _t3F(t.fields[:line])
_t3json(k, f) = PlotlyBase.JSON.json(_t3lay(f)[k])
# No two labels of the scene overlap and nothing lies outside its cell.
_t3clear(f, key = :scene) = PlotlySupply._s3_drawn_score(f isa SubplotFigure ? f.plot : f, key) == (0, 0.0)
# A failing call throws ArgumentError and leaves the figure as it was.
function _t3atomic(f, call)
    state() = PlotlyBase.JSON.json(f isa SubplotFigure ? f.plot : f; allownan = true)
    before = state()
    threw = try call(); false catch e; e isa ArgumentError end
    return threw && state() == before
end

const _T3_XS, _T3_YS, _T3_G = 0.0:1.0:3.0, 0.0:0.5:1.0, [0.0, 1.0]
const _T3_Z = [x + y for x in _T3_XS, y in _T3_YS]
const _T3_ONE = ([0.0], [0.0], [0.0], [1.0], [0.0], [0.0])

@testset "surface: data, colour, lighting and edges" begin
    f = plot_surface(_T3_XS, _T3_YS, _T3_Z; color = "steelblue", opacity = 0.6, lighting = :flat, edges = true, edgecolor = "white")
    t = only(f.data).fields
    @test (t[:type], t[:z], t[:opacity], t[:showscale]) == ("surface", _T3_Z, 0.6, false)
    @test t[:colorscale] == [[0, "steelblue"], [1, "steelblue"]] && _t3F(t[:lighting])[:diffuse] == 0.0
    cx, cy = (_t3F(_t3F(t[:contours])[a]) for a in (:x, :y))   # edges follow the grid lines
    @test (cx[:size], cy[:size], cx[:color]) == (1.0, 0.5, "white")
    C = rand(4, 3)   # a colour matrix is the surfacecolor
    @test plot_surface(_T3_XS, _T3_YS, _T3_Z; color = C).data[1].fields[:surfacecolor] == C
    r = plot_surface(_T3_Z; crange = [0, 10], colorbar_title = "T").data[1].fields
    @test (r[:cmin], r[:cmax]) == (0.0, 10.0) && haskey(r, :colorbar)
    @test plot_surface(_T3_Z .+ 1; colornorm = :log).data[1].fields[:surfacecolor] ≈ log10.(_T3_Z .+ 1)
    for kw in ((color = "red", colorscale = "viridis"), (lighting = (shininess = 1,),), (colorscale = "NoSuchMap",),
            (zrange = [5],), (color = C, surfacecolor = C), (bogus = 1,))
        @test_throws ArgumentError plot_surface(_T3_XS, _T3_YS, _T3_Z; kw...)
    end
    @test_throws ArgumentError plot_surface([0.0, 1, 3, 4], _T3_YS, _T3_Z; edges = true)   # non-uniform grid
    single = Float32.(range(0, 10; length = 101))                                          # uniform up to rounding
    @test plot_surface(single, single, single .* single'; edges = true) isa Plot
    @test_throws ArgumentError plot_surface(_T3_XS, [0.0, 1.0], _T3_Z)
end

@testset "TeX in scene text" begin
    # Axis titles and point text are WebGL (HTML/Unicode); the figure title keeps MathJax.
    f = plot_surface(rand(3, 3); xlabel = raw"$x_1$", ylabel = raw"$\frac{a}{b}$", title = L"\alpha")
    @test (_t3title(f, :xaxis), _t3title(f, :yaxis), _t3F(_t3lay(f)[:title])[:text]) ==
        ("<i>x</i><sub>1</sub>", "<i>a</i>/<i>b</i>", raw"$\alpha$")
    @test plot_scatter3d(1:2, 1:2, 1:2; text = [L"\gamma", "plain"]).data[1].fields[:text] == ["<i>γ</i>", "plain"]
end

@testset "scatter3d" begin
    opts = (mode = ["markers", "lines"], color = ["red", "blue"], legend = ["first"], marker_size = [5, 6], linewidth = [1, 2])
    m = plot_scatter3d([1:3, 4:6], [1:3, 4:6], [1:3, 4:6]; opts...)
    @test [t.fields[:mode] for t in m.data] == ["markers", "lines"] && [_t3line(t)[:color] for t in m.data] == ["red", "blue"]
    @test m.data[1].fields[:name] == "first" && m.data[2].fields[:showlegend] === false
    # Opacity is blended over the scene background (WebGL lines have no alpha).
    o = plot_scatter3d(1:3, 1:3, 1:3; color = "black", opacity = 0.35).data[1]
    @test _t3line(o)[:color] == "#A6A6A6" && !haskey(o.fields, :opacity)
    for kw in ((text = ["a"],), (opacity = 2,), (marker_symbol = "triangle-up",), (color = "notacolour",), (dash = "dashed",), (mode = "line",))
        @test_throws ArgumentError plot_scatter3d(1:3, 1:3, 1:3; kw...)
    end
    @test_throws ArgumentError plot_scatter3d(1:3, 1:2, 1:3)
end

@testset "quiver3d" begin
    q = @test_logs (:warn, r"skipped 1") plot_quiver3d([0.0, 2], [0.0, 0], [0.0, 0], [1.0, NaN], [0.0, 0], [0.0, 0])
    @test q.data[1].fields[:x] == [0.0]
    # style = :arrow: line shafts plus cone heads at the tips, zero vectors skipped.
    shaft, heads = plot_quiver3d([0.0, 1, 5], [0.0, 0, 5], [0.0, 0, 5], [2.0, 0, 0], [0.0, 0, 0], [0.0, 4, 0];
        style = :arrow, color = "red", headsize = 0.25).data
    @test shaft.fields[:x] == [0.0, 1.5, nothing, 1.0, 1.0, nothing]
    @test (heads.fields[:type], heads.fields[:color], heads.fields[:showlegend]) == ("mesh3d", shaft.fields[:line][:color], false)
    # The heads are round cones on the screen: tip, base and rim of each arrow, scaled to the drawn axes.
    for (p, scale) in ((plot_quiver3d([0.0, 0, 0], zeros(3), zeros(3), [800.0, 0, 0], [0.0, 0.8, 0], [0.0, 0, 80]; style = :arrow), (1 / 850, 1 / 0.85, 1 / 85)),
            (plot_quiver3d([0.0, 0], zeros(2), zeros(2), [2.0, 0], [0.0, 1], [0.0, 0]; style = :arrow), (1, 1, 1)))
        v = [p.data[2].fields[axis] for axis in (:x, :y, :z)]
        point(k) = Tuple(v[d][k] * scale[d] for d in 1:3)
        # Two copies of the rim (side and cap) follow the tip and centre.
        # The final pair of vertices sets the scene bounds.
        vertices = 2 + 2 * PlotlySupply._S3_HEAD_SIDES
        for k in 1:vertices:(length(v[1]) - 2)
            len = hypot((point(k) .- point(k + 1))...)
            @test all(m -> hypot((point(m) .- point(k + 1))...) ≈ len / 4, (k + 2):(k + vertices - 1))
        end
        # The three scaled arrows have equal lengths. For the flat pair the
        # scene is as deep as it is wide, and the y arrow is shorter.
        x, y, z = [(maximum(v[d]) - minimum(v[d])) * scale[d] for d in 1:3]
        @test x ≈ z
        @test scale == (1, 1, 1) ? 0 < y < x : y ≈ x
    end
    # Vectors of one length get a colour range around that length.
    t = range(0, 2π; length = 20)
    cone = plot_quiver3d(cos.(t), sin.(t), zero(t), -sin.(t), cos.(t), zero(t)).data[1].fields
    @test cone[:cmin] < 1 < cone[:cmax]
    for kw in ((sizeref = -1,), (sizemode = "bogus",), (anchor = "base",), (headsize = 0.3,), (style = :arrow, sizeref = 2), (color = "red", crange = [0, 1]))
        @test_throws ArgumentError plot_quiver3d(_T3_ONE...; kw...)
    end
end

@testset "mesh3d, polygons3d, wireframe, segments3d" begin
    x, y, z = [0.0, 1, 0, 0], [0.0, 0, 1, 0], [0.0, 0, 0, 1]
    tri = (i = [0, 0, 0, 1], j = [1, 1, 2, 2], k = [2, 3, 3, 3])
    h = plot_mesh3d(x, y, z; tri..., facecolor = ["red", "green", "blue", "gold"], edges = true)
    @test h.data[1].fields[:facecolor][4] == "gold" && count(isnothing, h.data[2].fields[:x]) == 6   # tetrahedron edges
    @test_throws ArgumentError plot_mesh3d(x, y, z; tri..., facecolor = ["red"])
    cx, cy, cz = [0.0, 1, 1, 0, 0, 1, 1, 0], [0.0, 0, 1, 1, 0, 0, 1, 1], [0.0, 0, 0, 0, 1, 1, 1, 1]
    faces = [1 2 3 4; 5 6 7 8; 1 2 6 5; 2 3 7 6; 3 4 8 7; 4 1 5 8]
    mesh, edges = plot_polygons3d(cx, cy, cz, faces, collect(1.0:6); colorscale = "viridis").data
    @test length(mesh.fields[:i]) == 12 && mesh.fields[:intensity] == repeat(1.0:6.0; inner = 2)   # 2 triangles per quad
    @test count(isnothing, edges.fields[:x]) == 12                                                 # a cube has 12 edges
    @test_throws ArgumentError plot_polygons3d(cx, cy, cz, [1 2 9])
    WZ = [0.0 1; 2 3; 4 5]
    w = plot_wireframe([0.0, 1, 2], _T3_G, WZ).data[1].fields
    @test length(w[:x]) == 3 * 3 + 2 * 4 && w[:z][10:12] == [0.0, 2.0, 4.0]
    s = plot_segments3d([0.0, 1, 1], [0.0, 0, 1], [0.0, 0, 0], [1 2; 2 3]).data[1].fields   # vertex + edge list
    @test s[:x] == [0.0, 1.0, nothing, 1.0, 1.0, nothing]
end

@testset "isosurface, volume, streamtube" begin
    r = range(-1, 1; length = 4)
    X = [a for a in r, b in r, c in r]; Y = [b for a in r, b in r, c in r]; Z = [c for a in r, b in r, c in r]
    V = X .^ 2 .+ Y .^ 2 .+ Z .^ 2
    # 3-D arrays and axis vectors become plotly's point lists.
    t = only(plot_volume(X, Y, Z, V).data).fields
    @test collect(t[:x]) == vec(X) && collect(t[:value]) == vec(V)
    @test collect(only(plot_isosurface(collect(r), collect(r), collect(r), V).data).fields[:y]) == vec(Y)
    g, W = _T3_G, [x + y + z for x in _T3_G, y in _T3_G, z in _T3_G]
    c = plot_streamtube(g, g, g, W, W, W; crange = [0, 2], colorbar_title = "v").data[1].fields
    @test (c[:cmin], c[:cmax]) == (0.0, 2.0) && haskey(_t3F(c[:colorbar]), :title)
    # plotly.js cannot typeset a colorbar title: TeX becomes an annotation by the bar.
    m = plot_surface(_T3_Z; colorbar_title = raw"$\phi$ (V)")
    @test only(_t3F(a) for a in _t3lay(m)[:annotations])[:text] == raw"$\phi\text{ (V)}$"
    @test !haskey(_t3F(m.data[1].fields[:colorbar]), :title)
end

@testset "view!: camera, zoom, projection" begin
    f = plot_scatter3d(_T3_G, _T3_G, _T3_G; aspectmode = "cube")
    @test _t3offset(f) ./ _t3dist(f) ≈ fill(1 / sqrt(3), 3)   # plotly's default direction
    view!(f; elev = 30, azim = -60, distance = 2, up = :y)
    e = 2 .* _t3sph(30, -60)
    @test _t3xyz(_t3cam(f)[:eye]) ≈ e[[2, 3, 1]]
    # Any elevation, as matplotlib's view_init: the up axis flips beyond ±90.
    for elev in (-135, -90, 0, 45, 90, 120, 200)
        view!(f; elev, azim = 30, distance = 2)
        @test _t3offset(f) ≈ 2 .* _t3sph(elev, 30)
        up = PlotlySupply._s3_camera_frame(Tuple(_t3offset(f)), Tuple(_t3xyz(_t3cam(f)[:up])))[2:3][2]
        @test collect(up) ≈ [-sind(elev) * cosd(30), -sind(elev) * sind(30), cosd(elev)]
    end
    # Automatic distance fits the labels; zoom divides it.
    view!(f; elev = 30, azim = -60)
    auto = _t3dist(f)
    @test _t3clear(f)
    view!(f; elev = 30, azim = -60, zoom = 2)
    @test _t3dist(f) ≈ auto / 2
    # Orthographic zoom scales the box and does not compound.
    o = plot_surface(_T3_XS, _T3_YS, _T3_Z)
    for _ in 1:2
        view!(o; elev = 90, azim = -90, projection = "orthographic", zoom = 2)
        @test maximum(_t3ratio(o)) ≈ 2
    end
    for kw in ((zoom = 0,), (up = :w,), (elev = NaN,), (distance = -1,), (projection = "fisheye",), (row = 1, col = 1))
        @test _t3atomic(f, () -> view!(f; kw...))
    end
    @test_throws ArgumentError view!(plot_scatter(1:2, 1:2))
end

# The box edge and the side of each axis's labels, as plotly.js draws them.
function _t3page(f)
    js = """(async () => { const h = document.createElement("div"); h.style.cssText = "width:700px;height:500px";
      document.body.appendChild(h);
      try { const f = $(PlotlyBase.JSON.json(f)); await Plotly.newPlot(h, f.data, f.layout, {staticPlot: true});
        const c = h._fullLayout.scene._scene.glplot.axes.lastCubeProps; return [Array.from(c.cubeEdges), Array.from(c.axis)]; }
      finally { Plotly.purge(h); h.remove(); } })()"""
    return PlotlySupply._with_export_window((ec, app, win, divid) -> PlotlySupply._ec_run(ec, win, js))
end

@testset "views straight along an axis" begin
    PS = PlotlySupply
    for (elev, azim) in ((90, -90), (0, 0), (0, -90), (90, 0), (0, 180), (7, 8), (30, -60))
        f = plot_surface(_T3_Z; zlabel = "height")
        view!(f; elev, azim)
        box, eye = PS._s3_drawn_box(f, :scene), _t3xyz(_t3cam(f)[:eye])
        distance, center = _t3dist(f), _t3center(f)
        frame = PS._s3_camera_frame(Tuple(_t3offset(f) ./ distance), PS._s3_camera_up(_t3cam(f)))
        view = PS._S3Projector(Tuple(eye), frame..., tan(PS._S3_HALF_FOVY), 7 / 5, 700.0, 500.0)
        edges, signs = PS._s3_cube_edges(box, Tuple(eye), view)
        bits(e) = [Int(e[a]) & ~(1 << (a - 1)) for a in 1:3]
        page = _t3page(f)
        @test (bits(page[1]), Int.(page[2])) == (bits(edges), collect(signs))
        # No label of the axes seen from the side stands on the box.
        corners, quads, tags, _ = PS._s3_label_layout_tagged(box, Tuple(center), frame, distance, 700.0, 500.0,
            PS._s3_axis_labels(f, :scene), PS._s3_scene_spans(f, :scene))
        outline = PS._s3_outline(corners)
        middle(quad) = reduce((a, b) -> a .+ b, quad) ./ 4
        # Count an axis as side-on when its projection on the view plane
        # is longer than its projection on the viewing direction.
        side_on(axis) = abs(frame[1][axis]) < cospi(1 / 4)
        @test all(PS._s3_outline_depth(outline, middle(q)) < 0 for (q, t) in zip(quads, tags) if side_on(t[1]))
    end
    # The title of the axis seen end-on goes with its ticks, and comes back with them.
    f = plot_surface(_T3_Z; zlabel = "height")
    view!(f; elev = 90, azim = -90)
    @test isempty(strip(_t3title(f, :zaxis))) && _t3ax(f, :zaxis)[:showticklabels] === false
    view!(f; elev = 30, azim = -60)
    @test _t3title(f, :zaxis) == "height" && !haskey(_t3ax(f, :zaxis), :showticklabels)
end

@testset "aspect and camera follow the data, keep user settings" begin
    d = plot_scatter3d([0.0, 2], [0.0, 1], [0.0, 1]; aspectmode = "data", zrange = (0, 4))
    @test _t3ratio(d) ≈ [2.125, 1.0625, 4.0] ./ 4
    plot_scatter3d!(d, [0.0, 4], [0.0, 1], [0.0, 1])
    @test _t3ratio(d) ≈ [4.25, 1.0625, 4.0] ./ 4.25
    scene!(d; aspectratio = (1, 2, 3))
    relayout!(d; scene_camera_eye = attr(x = 3.0, y = 0.0, z = 0.0))
    plot_scatter3d!(d, [0.0, 8], [0.0, 1], [0.0, 1])
    @test _t3ratio(d) == [1, 2, 3] && _t3xyz(_t3cam(d)[:eye]) == [3, 0, 0]
    # view! pins the box plotly.js would draw: unpadded extents, log axes in decades.
    flat = plot_surface(0:3, 0:3, zeros(4, 4))
    view!(flat)
    @test _t3ratio(flat) ≈ [1, 1, 1 / 3]
    # Hidden traces take no part in the scene extent.
    p = plot_scatter3d(_T3_G, _T3_G, _T3_G; mode = "markers")
    plot_scatter3d!(p, [0.0, 3], _T3_G, [0.0, 2]; mode = "markers")
    restyle!(p, 2; visible = "legendonly")
    title!(p, "T")
    @test PlotlySupply._s3_drawn_box(p, :scene) ≈ ones(3)
    zrange!(p, (0, nothing))
    @test _t3ax(p, :zaxis)[:range] ≈ [0, 1 + 1 / 32]
end

@testset "scene! and scene ranges" begin
    f = plot_surface(rand(5, 4))
    scene!(f; aspectratio = (2, 1, 0.5), showgrid = false, nticks = 4, backgroundcolor = "lightyellow")
    ax = _t3ax(f, :zaxis)
    @test _t3ratio(f) == [2, 1, 0.5] && (ax[:showgrid], ax[:nticks], ax[:backgroundcolor]) == (false, 4, "lightyellow")
    scene!(f; xticks = [0, 2], xticklabels = [raw"$0$", raw"$\pi$"])
    scene!(f; zrange = (0, 2))
    @test _t3ax(f, :xaxis)[:ticktext] == ["0", "<i>π</i>"] && _t3ax(f, :zaxis)[:range] == [0, 2]
    for kw in ((aspectratio = (1, 0, 1),), (xticklabels = ["a"],), (nticks = -1,), (zrange = [1],), (bogus = true,))
        @test _t3atomic(f, () -> scene!(f; kw...))
    end
    # One-sided ranges: the open end is the data end widened by 1/32.
    s = plot_scatter3d([0.0, 2], [0.0, 1], [0.5, 3]; xrange = (nothing, 5))
    @test _t3ax(s, :xaxis)[:range] ≈ [-2 / 32, 5]
    # A log axis takes data values.
    l = plot_scatter3d([1.0, 100], [1.0, 2], [1.0, 2])
    update_scenes!(l; xaxis_type = :log)
    scene!(l; xrange = [1, 1000])
    @test _t3ax(l, :xaxis)[:range] ≈ [0, 3]
    @test _t3atomic(l, () -> scene!(l; xrange = [0, 10]))
    # Scene keywords on a mutator keep what they do not name.
    k = plot_scatter3d(1:3, 1:3, 1:3; xlabel = "x0", ylabel = "y0", perspective = false)
    plot_scatter3d!(k, 1:3, 1:3, 1:3; xlabel = "x1")
    @test (_t3title(k, :xaxis), _t3title(k, :yaxis), _t3F(_t3cam(k)[:projection])[:type]) == ("x1", "y0", "orthographic")
end

@testset "annotate! in a scene" begin
    f = plot_scatter3d(_T3_G, _T3_G, _T3_G)
    annotate!(f, 1, 1, 1, raw"$\alpha$"; fontsize = 14, color = "red")
    a = _t3F(only(_t3sc(f)[:annotations]))
    @test (a[:x], a[:y], a[:z], a[:text], a[:showarrow]) == (1, 1, 1, raw"$\alpha$", false)
    @test !haskey(_t3lay(f), :annotations)
    for (args, kw) in (((NaN, 0, 0, "x"), (;)), ((0, 0, 0, "x"), (xref = "paper",)), ((0, 0, 0, "x"), (color = "nope",)))
        @test _t3atomic(f, () -> annotate!(f, args...; kw...))
    end
    l = plot_scatter3d([1.0, 100], [1.0, 2], [1.0, 2])
    relayout!(l; scene_xaxis_type = "log")
    annotate!(l, 10, 1, 1, "ten")   # data units on a log axis
    @test _t3F(only(_t3sc(l)[:annotations]))[:x] ≈ 1
end

@testset "SubplotFigure scene cells" begin
    sf = subplots(1, 3; sync = false, width = 900, height = 330, specs = fill(Spec(kind = "scene"), 1, 3))
    for c in 1:3
        plot_surface!(sf, _T3_XS, _T3_YS, _T3_Z; row = 1, col = c, shared_coloraxis = true)
    end
    before = _t3json.((:scene, :scene3), Ref(sf))
    view!(sf; row = 1, col = 2, elev = 0, azim = 90, distance = 2)
    scene!(sf; row = 1, col = 2, zlabel = "w")
    annotate!(sf, 1, 1, 1, "cell 2"; row = 1, col = 2)
    plot_scatter3d!(sf, 1:2, 1:2, 1:2; row = 1, col = 2)
    @test last(sf.plot.data).fields[:scene] == "scene2" && _t3xyz(_t3cam(sf, :scene2)[:eye]) ≈ [0, 2, 0]
    @test _t3title(sf, :zaxis, :scene2) == "w" && length(_t3sc(sf, :scene2)[:annotations]) == 1
    @test _t3json.((:scene, :scene3), Ref(sf)) == before
    @test _t3atomic(sf, () -> plot_surface!(sf, _T3_Z; row = 2, col = 1))
end

@testset "tick labels at the corners and on a short z axis" begin
    x = -3:0.1:3
    peak = plot_surface(x, x, [5 * exp(-(a^2 + b^2)) for a in x, b in x])
    @test _t3clear(peak)                                                # "0" of z and "-3" of y
    # Two titles longer than their axes are broken in lines, clear of the numbers.
    long = plot_scatter3d(0:1, 0:1, 0:1; xlabel = "Distance from the source plane along the optical axis (mm)",
        zlabel = "Normalised transmitted power averaged over angles (a.u.)", width = 500, height = 400)
    @test _t3clear(long) && count(a -> occursin("<br>", a[:text]), long.layout[:annotations]) == 2
    # The numbers of an upright axis need a line of height, not their width.
    a, b = range(0, 4; length = 31), range(0, 1; length = 21)
    waves(s) = with_style(() -> plot_surface(a, b, [s * u * (1 - v) * sin(3u) for u in a, v in b]; zlabel = "z", view = (30, -60)), :aps)
    @test _t3ax(waves(1e3), :zaxis)[:nticks] == _t3ax(waves(1e-3), :zaxis)[:nticks] == 4
end

@testset "a 3-D export draws, with typeset math" begin
    function has_colour(svg)
        data = match(r"<image[^>]*href=\"data:image/png;base64,([^\"]+)\"", svg)[1]
        _, _, channels, pixels = PlotlySupply._png_decode(base64decode(data))
        return any(c -> !allequal(c[1:3]), eachcol(reshape(pixels, channels, :)))
    end
    export_svg(f) = String(savefig(f; format = "svg", width = 500, height = 400))
    f = plot_surface(0:3, 0:3, [x * y for x in 0:3, y in 0:3]; showscale = false)
    annotate!(f, 1, 1, 1, raw"$\frac{a}{b}$")
    svg = export_svg(f)
    @test occursin("class=\"math-strut\"", svg) && !occursin(">\$\\frac", svg)
    empty = plot_surface(0:3, 0:3, zeros(4, 4); showscale = false, showaxis = false)
    restyle!(empty; visible = false)
    @test has_colour(svg) && !has_colour(export_svg(empty))
end
