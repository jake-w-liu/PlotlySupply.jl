using Test, PlotlySupply

isdefined(@__MODULE__, :_PLOTLYSUPPLY_TESTUTILS) || include("testutils.jl")

# The page every renderer loads: the bundled plotly.js with its MathJax
# compatibility patch, and the MathJax configuration. Nothing is rendered here.

@testset "MathJax renderer page" begin
	PS = PlotlySupply
	raw = PS._plotlyjs_asset_path()
	source = read(raw, String)
	license = read(joinpath(dirname(raw), "LICENSE"), String)
	patched = PS._patch_plotlyjs_math_fonts(source)

	@testset "the compatibility patch applies to the bundled plotly.js only" begin
		@test patched != source
		@test occursin(PS._PLOTLYJS_MATH_FONT_REPLACEMENT, patched) && !occursin(PS._PLOTLYJS_MATH_FONT_SEAM, patched)
		# Plotly.toImage settles the subplot data layers of its copy before it captures it,
		# and _doPlot realigns them on screen in the pages that opt in.
		@test occursin(PS._PLOTLYJS_TO_IMAGE_SETTLE_REPLACEMENT, patched) &&
			!occursin(PS._PLOTLYJS_TO_IMAGE_SETTLE_SEAM, patched)
		@test occursin(PS._PLOTLYJS_REALIGN_LAYERS_REPLACEMENT, patched) &&
			!occursin(PS._PLOTLYJS_REALIGN_LAYERS_SEAM, patched)
		# a source without its seams, or with one twice, or already patched, is refused
		seam = PS._PLOTLYJS_MATH_FONT_SEAM
		for bad in (replace(source, seam => ""), source * seam, patched)
			@test_throws ErrorException PS._patch_plotlyjs_math_fonts(bad)
		end
		@test read(raw, String) == source                               # the artifact is never changed
	end

	@testset "the render asset is published once and removed on cleanup" begin
		mktempdir() do parent
			state = PS._PlotlyJSCompatAssetState()
			path = PS._plotlyjs_render_asset_path(; state, cache_parent = parent)
			@test read(path, String) == patched
			@test read(joinpath(dirname(path), "LICENSE"), String) == license
			@test PS._plotlyjs_render_asset_path(; state, cache_parent = parent) == path
			@test length(readdir(parent)) == 1
			# a published file changed behind its back is refused, not served
			write(path, "changed")
			@test_throws ErrorException PS._plotlyjs_render_asset_path(; state, cache_parent = parent)
			PS._cleanup_plotlyjs_compat_asset!(state)
			@test isempty(readdir(parent)) && isfile(raw)
			# an unexpected plotly.js source is refused and nothing is published
			input = mkpath(joinpath(parent, "input"))
			write(joinpath(input, "plotly.min.js"), source * " ")
			write(joinpath(input, "LICENSE"), license)
			@test_throws ErrorException PS._plotlyjs_render_asset_path(; state,
				source_path = joinpath(input, "plotly.min.js"), cache_parent = parent)
			@test readdir(parent) == ["input"]
		end
	end

	@testset "the export window and the live window load the patched asset" begin
		uri = PS._plotlyjs_render_asset_uri()
		@test uri != PS._file_uri(PS._plotlyjs_asset_path())
		@test occursin(uri, PS._export_window_html("font-export"))
		@test occursin(uri, PS._syncplot_html("font-live"; autoplay = false, timeout_s = 1.0))
		# The live page realigns data layers on screen; exports keep their own settle step.
		@test occursin("window.__plotlysupplyRealignLayers = true;",
			PS._syncplot_html("font-live"; autoplay = false, timeout_s = 1.0))
		@test !occursin("__plotlysupplyRealignLayers", PS._export_window_html("font-export"))
	end

	@testset "HTML export carries the patched plotly.js and the MathJax settings" begin
		p = plot_scatter(0:2, 0:2; legend = raw"$\mathit{Field}$", fontsize = 18)
		before = savefig(p; format = "json")
		html = String(savefig(p; format = "html"))
		@test occursin(PS._PLOTLYJS_MATH_FONT_REPLACEMENT, html) && occursin(license, html)
		@test occursin("window.__plotlysupplyRealignLayers = true;", html)   # as in the live window
		@test !occursin("<script src=\"$(PS._PLOTLY_CDN_URL)\"></script>", html)   # standalone, no CDN plotly.js
		@test occursin("SVG: {font: \"Latin-Modern\"}", html)
		@test occursin("-tex-caligraphic", html)                        # \mathcal drawn as script letters
		@test savefig(p; format = "json") == before                     # exporting does not change the figure
		try
			set_default_mathtext!(; font = "TeX")
			@test occursin("SVG: {font: \"TeX\"}", String(savefig(p; format = "html")))
		finally
			set_default_mathtext!()
		end
	end

	@testset "update! restyles a trace" begin
		p = plot_scatter([0.0, 1.0], [1.0, 2.0])
		update!(p, 1, Dict(:opacity => 0.25))
		@test p.data[1][:opacity] == 0.25 && p.data[1][:y] == [1.0, 2.0]
	end
end

@testset "the export window typesets only figures with math" begin
	PS = PlotlySupply
	# A fresh export window draws a plain figure first.
	lock(() -> PS._retire_export_window_locked!(PS._EXPORT_STATE; throw_errors = false), PS._EXPORT_STATE.lock)
	@test !occursin("MathJax_SVG_glyphs", String(savefig(plot_scatter(1:3, 1:3; xlabel = "plain"); format = "svg")))
	@test occursin("MathJax_SVG_glyphs", String(savefig(plot_scatter(1:3, 1:3; xlabel = raw"$\alpha_1$"); format = "svg")))
end

# LaTeX sets \mathit in italics. The MathJax data of the Unicode math fonts lists the
# roman letters for it, so \mathit{Width} came out upright, like \mathrm{Width}.
@testset "\\mathit draws italic letters" begin
	glyphs(label) = [m.captures[1] for m in eachmatch(r"href=\"#([A-Z]+-[0-9A-F]+)\"",
		String(savefig(plot_scatter(1:3, 1:3; xlabel = label); format = "svg")))]
	code(glyph) = parse(Int, last(split(glyph, '-')); base = 16)
	try
		for font in ("Latin-Modern", "STIX-Web", "Asana-Math", "Gyre-Pagella", "Gyre-Termes")
			set_default_mathtext!(; font)
			# W, i, d, t of the math italic alphabet; its h is the Planck constant
			@test code.(glyphs(raw"$\mathit{Width}$")) == [0x1D44A, 0x1D456, 0x1D451, 0x1D461, 0x210E]
			@test code.(glyphs(raw"$\mathit{\Gamma}$")) == [0x1D6E4]
			@test code.(glyphs(raw"$\mathrm{Width}$")) == Int.(collect("Width"))   # stays upright
		end
		# The TeX font has a text italic of its own and keeps it.
		set_default_mathtext!(; font = "TeX")
		@test glyphs(raw"$\mathit{Width}$") == ["MJMAINI-" * string(Int(c); base = 16, pad = 2) |> uppercase for c in "Width"]
	finally
		set_default_mathtext!()
	end
end

# An export whose MathJax cannot be loaded draws its math as TeX source and
# warns once until an export typesets again; the next figure with math loads
# MathJax again instead of reusing the failed load for the rest of the session.
@testset "the export window loads MathJax again after a failed load" begin
	PS = PlotlySupply
	typeset(svg) = occursin("MathJax_SVG_glyphs", svg)
	math = plot_scatter(1:3, [1.0, 3.0, 2.0]; title = raw"$\alpha^2 + \beta$ MATHTITLE")
	fresh_window() = lock(() -> PS._retire_export_window_locked!(PS._EXPORT_STATE; throw_errors = false),
		PS._EXPORT_STATE.lock)
	fresh_window()
	savefig(plot_scatter(1:3, 1:3; title = "PLAIN"); format = "svg")     # MathJax not loaded yet
	ec, app = PS._electroncall(), PS._EXPORT_STATE.app
	cdn(blocked) = PS._ec_run(ec, app, "(function () { const r = require('electron').session.defaultSession.webRequest; " *
		(blocked ? "r.onBeforeRequest({urls: ['*://cdnjs.cloudflare.com/*']}, function (d, cb) { cb({cancel: true}); });" :
			"r.onBeforeRequest(null);") * " return 'ok'; })()")
	try
		cdn(true)
		svg = @test_logs (:warn, r"MathJax could not be loaded") String(savefig(math; format = "svg"))
		@test typeset(svg) === false && occursin("MATHTITLE", svg)
		svg = @test_logs String(savefig(math; format = "svg"))          # the same failure: no new warning
		@test typeset(svg) === false
		cdn(false)
		for _ in 1:2
			@test typeset(@test_logs String(savefig(math; format = "svg"))) === true
		end
		# A failure after a success warns again.
		fresh_window()
		cdn(true)
		@test_logs (:warn, r"MathJax could not be loaded") savefig(math; format = "svg")
	finally
		cdn(false)
	end
	@test typeset(String(savefig(math; format = "svg"))) === true
end
