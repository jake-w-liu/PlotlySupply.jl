using Test, PlotlySupply

isdefined(@__MODULE__, :_PLOTLYSUPPLY_TESTUTILS) || include("testutils.jl")

# Math labels: the plotly.js and MathJax files every renderer loads, and what an
# export draws with them.

const _PSM = PlotlySupply

# The math labels of an exported SVG, in drawing order: size (px) and markup.
function _drawn_math(svg::AbstractString)
	return map(eachmatch(r"<svg class=\"[a-z-]+-math\"[^>]*>.*?</svg>"s, svg)) do m
		attribute(name) = parse(Float64, match(Regex(" $(name)=\"([0-9.]+)\""), m.match).captures[1])
		(width = attribute("width"), height = attribute("height"), markup = String(m.match))
	end
end

# An SVG that draws each of `labels` as an annotation.
function _math_sheet(labels; size = 16)
	fig = plot_scatter(0:1, 0:1)
	for (i, label) in enumerate(labels)
		annotate!(fig, 0.5, i / (length(labels) + 1), label; fontsize = size)
	end
	return String(savefig(fig; format = "svg"))
end

@testset "the patched plotly.js" begin
	raw = _PSM._plotlyjs_asset_path()
	source, license = read(raw, String), read(joinpath(dirname(raw), "LICENSE"), String)
	patched = _PSM._patch_plotlyjs(source)
	@test all(occursin(last(patch), patched) for patch in values(_PSM._PLOTLYJS_PATCHES))
	seam = first(first(values(_PSM._PLOTLYJS_PATCHES)))
	for other in (replace(source, seam => ""), source * seam, patched)      # another or a patched bundle
		@test_throws ErrorException _PSM._patch_plotlyjs(other)
	end
	mktempdir() do parent
		state = _PSM._PlotlyJSCompatAssetState()
		path = _PSM._plotlyjs_render_asset_path(; state, cache_parent = parent)
		@test read(path, String) == patched && read(joinpath(dirname(path), "LICENSE"), String) == license
		@test _PSM._plotlyjs_render_asset_path(; state, cache_parent = parent) == path
		write(path, "changed")                                              # refused, not served
		@test_throws ErrorException _PSM._plotlyjs_render_asset_path(; state, cache_parent = parent)
		_PSM._cleanup_plotlyjs_compat_asset!(state)
		@test isempty(readdir(parent)) && read(raw, String) == source
	end
	uri = _PSM._plotlyjs_render_asset_uri()
	@test occursin(uri, _PSM._export_window_html("export"))
end

@testset "larger math labels take more space" begin
	label = raw"$\frac{a}{b}$"
	small = only(_drawn_math(_math_sheet([label]; size = 12)))
	large = only(_drawn_math(_math_sheet([label]; size = 24)))
	@test small.width < large.width && small.height < large.height
end

@testset "text beside math is printed as typed" begin
	typed = "5% & < 7 > \"q\" 'r' #1 ^b_c~{d} `e` |f| "
	markup = only(_drawn_math(with_style(() -> _math_sheet([typed * raw"$\alpha$"]), :ieee))).markup
	drawn = join(m.captures[1] for m in eachmatch(r"<text[^>]*>([^<]*)</text>", markup))
	characters = ("&amp;" => "&", "&lt;" => "<", "&gt;" => ">", "&quot;" => "\"", "&#60;" => "<", "&#62;" => ">", "&#39;" => "'", "\u00a0" => " ")
	@test replace(drawn, characters...) == typed
end

@testset "the alphabets of each math font differ" begin
	outlines(label) = [m.captures[1] for m in eachmatch(r"<path[^>]* d=\"([^\"]+)\"", only(_drawn_math(_math_sheet([label]))).markup)]
	try
		for font in _PSM._MATHJAX_FONT_NAMES
			set_default_mathtext!(; font)
			# \mathit was upright in the Unicode fonts of MathJax 2
			letters = outlines.([raw"$\mathrm{W}$", raw"$\mathit{W}$", raw"$\mathbf{W}$", raw"$\mathcal{W}$", raw"$\mathbb{W}$"])
			@test all(==(1) ∘ length, letters) && allunique(letters)
		end
	finally
		set_default_mathtext!()
	end
	@test_throws ArgumentError set_default_mathtext!(; font = "Comic")
	# A retired font is replaced, with a warning.
	@test (@test_logs (:warn, r"Neo-Euler") PlotlySupply._mathjax_font_name("neo-euler", "font")) == "Latin-Modern"
end

@testset "HTML pages carry the patched plotly.js and load MathJax for math" begin
	fig = plot_scatter(0:2, 0:2; legend = raw"$\mathit{Field}$")
	before = savefig(fig; format = "json")
	html = String(savefig(fig; format = "html"))
	@test savefig(fig; format = "json") == before
	@test all(occursin(last(patch), html) for patch in values(_PSM._PLOTLYJS_PATCHES))
	@test !occursin(_PSM._PLOTLY_CDN_URL, html) && occursin("mathjax@$(_PSM._MATHJAX_VERSION)", html)
	@test !occursin("mathjax@", String(savefig(plot_scatter(0:2, 0:2; legend = "Field"); format = "html")))
	notebook = sprint(show, MIME("text/html"), fig)
	@test occursin(_PSM._PLOTLY_CDN_URL, notebook) && occursin("mathjax@$(_PSM._MATHJAX_VERSION)", notebook)
end

@testset "invalid TeX falls back to text" begin
	for tex in (raw"\begin{nosuch} x \end{nosuch}", raw"\nosuchmacro{x}", raw"\frac{a}")
		bad = plot_scatter(1:3, 1:3; title = "\$$tex\$ MATHTITLE")
		svg = @test_logs (:warn, r"could not typeset") String(savefig(bad; format = "svg"))
		@test isempty(_drawn_math(svg)) && occursin("MATHTITLE", svg)
	end
	good = plot_scatter(1:3, 1:3; title = raw"$\alpha^2$")
	@test length(_drawn_math(String(savefig(good; format = "svg")))) == 1
end
