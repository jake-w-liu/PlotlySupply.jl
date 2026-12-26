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

# The next export opens a new page, without any MathJax file loaded.
_fresh_export_window() =
	lock(() -> _PSM._retire_export_window_locked!(_PSM._EXPORT_STATE; throw_errors = false), _PSM._EXPORT_STATE.lock)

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
	@test occursin(uri, _PSM._syncplot_html("live"; autoplay = false, timeout_s = _PSM._SYNCPLOT_STARTUP_TIMEOUT_SECONDS))
end

@testset "math is as large as the layout expects it" begin
	labels = [raw"$x_2^2$", raw"$\frac{\partial E_y}{\partial x}$", raw"$\sqrt{\epsilon_r\mu_r}$", raw"$\sum_{i=1}^{N} a_i$",
		raw"$$\sum_{i=1}^{N} a_i$$", raw"$\left(\dfrac{a}{b}\right)^2$", raw"$\hat{\mathbf{k}}\times\vec{E}$", raw"$\overline{AB}$",
		raw"$\begin{pmatrix}a & b\\ c & d\end{pmatrix}$", raw"$\mathcal{L}\,\mathbb{R}^3\,\mathit{Re}\,\mathrm{Re}$", raw"$\Large x^2$",
		raw"Contrast $\epsilon_r - 1$ (dB)", raw"$\operatorname{Re} z = \cos\theta$", raw"$\boldsymbol{\alpha\beta}$"]
	try
		for font in _PSM._MATHJAX_FONT_NAMES, style in (:default, :ieee)
			with_style(style) do
				set_default_mathtext!(; font)
				size = 16
				drawn = _drawn_math(_math_sheet(labels; size))
				@test length(drawn) == length(labels)
				family = _PSM._active_style().font_family
				# MathJax scales the glyphs to the installed face's x-height.
				# Allow less than one lowercase x of horizontal error, and
				# less than one descender below the estimated line box.
				ex = size * _PSM._text_drawn_family(family).ex
				descender = size * _PSM._TEXT_LINE_BELOW_EM
				line = size * _PSM._TEXT_PLAIN_LINE_EM
				for (label, box) in zip(labels, drawn)
					width, height = _PSM._text_extent(_PSM._label(label), size; family)
					@test abs(width - box.width) < ex
					@test height >= line && abs(height - max(line, box.height)) < descender
				end
			end
		end
	finally
		set_default_mathtext!()
	end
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

@testset "a math title stands on the line of a plain one" begin
	number(tag, pattern) = parse(Float64, match(pattern, tag).captures[1])
	svg(title) = String(savefig(with_style(() -> plot_scatter(1:3, 1:3; title), :ieee); format = "svg"))
	plain = match(r"<text class=\"gtitle\"[^>]*>", svg("x field")).match
	math = match(r"<svg class=\"gtitle-math\"[^>]*>", svg(raw"$x$ field")).match
	view = parse.(Float64, split(match(r"viewBox=\"([^\"]+)\"", math).captures[1]))
	math_baseline = number(math, r" y=\"([-0-9.]+)\"") - view[2] / view[4] * number(math, r" height=\"([0-9.]+)\"")
	plain_baseline = number(plain, r" y=\"([-0-9.]+)\"") + number(plain, r" dy=\"([0-9.]+)em\"") * number(plain, r"font-size: ([0-9.]+)px")
	@test math_baseline ≈ plain_baseline atol = 0.5
end

# plotly.js remembers the measured size of a text, and MathJax loads the outlines
# of rare characters on first use: a figure shows neither.
@testset "one label in every role, with characters that are loaded on first use" begin
	function sheet(label)
		fig = plot_heatmap(1:3, 1:3, [i * j for i in 1:3, j in 1:3]; title = label, xlabel = label, ylabel = label, colorbar_title = label)
		plot_scatter!(fig, 1:3, 1:3; legend = label)
		annotate!(fig, 1.5, 2.5, label; showarrow = false)
		annotate!(fig, 2.5, 1.5, label; xytext = (2.0, 1.0))
		set_fonts!(fig; size = 12, title = 12, label = 12, legend = 12, colorbar = 12, annotation = 12)
		return fig
	end
	rare = sheet(raw"$\ce{H2O}\,\mathfrak{g}$")
	_fresh_export_window()
	svg = String(savefig(rare; format = "svg"))
	@test svg == String(savefig(rare; format = "svg"))
	labels = _drawn_math(svg)
	outlines(label) = [m[1] for m in eachmatch(r"<path[^>]* d=\"([^\"]+)\"", label.markup)]
	# Title, both axes, colour bar, legend and both annotations. The formula
	# has one glyph each for H, subscript 2, O and Fraktur g.
	@test length(labels) == 7 && allequal(outlines.(labels)) && length(outlines(labels[1])) >= length("H2Og")
end

@testset "a math label is centred where the plain one is" begin
	selectors = ["g.g-gtitle", "g.g-xtitle", "g.g-ytitle", "g.annotation-text-g"]
	centres = map(("N2=8", raw"$N_2=8$")) do label
		fig = plot_scatter(1:3, 1:3; title = label, xlabel = label, ylabel = label)
		annotate!(fig, 2.5, 1.5, label; xytext = (2.0, 1.0))
		boxes = _svg_boxes(fig, selectors)[1]
		return [((b[1] + b[3]) / 2, (b[2] + b[4]) / 2) for b in only.(getindex.(Ref(boxes), selectors))]
	end
	# At most half a CSS pixel of rounding on either axis.
	@test all(((a, b),) -> all(abs.(a .- b) .<= 0.5), zip(centres...))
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

@testset "TeX that MathJax cannot read, and MathJax that cannot be loaded" begin
	for tex in (raw"\begin{nosuch} x \end{nosuch}", raw"\nosuchmacro{x}", raw"\frac{a}")
		bad = plot_scatter(1:3, 1:3; title = "\$$tex\$ MATHTITLE")
		svg = @test_logs (:warn, r"could not typeset") String(savefig(bad; format = "svg"))
		@test isempty(_drawn_math(svg)) && occursin("MATHTITLE", svg)
	end
	# Without its files the TeX source is drawn, with one warning until math works again.
	math = plot_scatter(1:3, 1:3; title = raw"$\alpha^2$ MATHTITLE")
	_fresh_export_window()
	savefig(plot_scatter(1:3, 1:3); format = "svg")
	ec, app = _PSM._electroncall(), _PSM._EXPORT_STATE.app
	block(on) = _PSM._ec_run(ec, app, "(function () { const r = require('electron').session.defaultSession.webRequest; " *
		(on ? "r.onBeforeRequest({urls: ['file://*/*startup.js']}, function (d, cb) { cb({cancel: true}); });" :
			"r.onBeforeRequest(null);") * " return 'ok'; })()")
	try
		block(true)
		svg = @test_logs (:warn, r"could not be loaded") String(savefig(math; format = "svg"))
		@test isempty(_drawn_math(svg)) && occursin("MATHTITLE", svg)
		@test isempty(_drawn_math(@test_logs String(savefig(math; format = "svg"))))
	finally
		block(false)
	end
	@test length(_drawn_math(@test_logs String(savefig(math; format = "svg")))) == 1
end
