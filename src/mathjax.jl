# MathJax 4 typesets every `$...$` label. This file holds its version, fonts and
# local files, and the script with which a page loads it. How a label is typeset
# is a patch of plotly.js (`_TYPESET_MATH_JS`, src/plotlyjs_compat_asset.jl).
#
# Windows and exports load MathJax from the package's artifacts, so they need no
# network once those are installed. Pages that leave this computer (HTML export,
# notebook output) load the same version from a CDN.

const _MATHJAX_VERSION = "4.1.3"
const _MATHJAX_CDN_ROOT = "https://cdn.jsdelivr.net/npm"

# The math fonts and the MathJax 4 font package of each one (artifact
# `mathjax_<name>`, npm package `@mathjax/mathjax-<name>-font`): New Computer
# Modern (the extended Latin Modern) for both Computer Modern names, STIX Two
# (Times) and Asana (Palatino). The names are those MathJax 2 had.
#
# MathJax 4.1.3 has more font packages, but places accents wrongly with them:
# compared with the accent positions in the fonts themselves, `\hat`, `\vec`,
# ... are off by 0.17 em on average in `modern` (Latin Modern), by up to 0.4 em
# on Greek letters in `termes` and `pagella`, and `tex` has no positions for
# italic letters. In the three packages used here they agree within 0.01 em.
const _MATHJAX_FONTS = (
	"Latin-Modern" => "newcm",
	"TeX" => "newcm",
	"STIX-Web" => "stix2",
	"Asana-Math" => "asana",
)
const _MATHJAX_FONT_NAMES = map(first, _MATHJAX_FONTS)
const _MATHJAX_FONT_DEFAULT = "Latin-Modern"
const _MATHJAX_FONT_ENV_VAR = "PLOTLYSUPPLY_MATHJAX_SVG_FONT"

# Fonts of MathJax 2 that are drawn with another font, and why.
const _MATHJAX_FONT_SUCCESSORS = (
	"Gyre-Termes" => ("STIX-Web", ", the same typeface, because MathJax $(_MATHJAX_VERSION) misplaces accents with \"Gyre-Termes\""),
	"Gyre-Pagella" => ("Asana-Math", ", the same typeface, because MathJax $(_MATHJAX_VERSION) misplaces accents with \"Gyre-Pagella\""),
	"Neo-Euler" => (_MATHJAX_FONT_DEFAULT, ", because MathJax $(_MATHJAX_VERSION) has no version of it"),
)

# The spelling of a math font name used in this package (names match without
# regard to case). `who` names the setting in the error for any other name.
function _mathjax_font_name(name::AbstractString, who::AbstractString)
	wanted = lowercase(strip(name))
	for font in _MATHJAX_FONT_NAMES
		lowercase(font) == wanted && return font
	end
	for (font, (successor, reason)) in _MATHJAX_FONT_SUCCESSORS
		lowercase(font) == wanted || continue
		@warn "$who: the math font \"$font\" is drawn with \"$successor\"$reason." maxlog = 1 _id = Symbol(font)
		return successor
	end
	names = join(_MATHJAX_FONT_NAMES, ", ")
	throw(ArgumentError("$who: unknown math font $(repr(String(name))); use one of $names."))
end

# The math font in effect: `set_default_mathtext!(; font)`, else the environment
# variable, else the default. It is read for every export and live-window
# update, never cached, so a change takes effect immediately.
function _mathjax_font()
	configured = _MATHTEXT_SETTINGS[].font
	isempty(configured) || return configured
	font = strip(get(ENV, _MATHJAX_FONT_ENV_VAR, ""))
	return isempty(font) ? _MATHJAX_FONT_DEFAULT : _mathjax_font_name(font, _MATHJAX_FONT_ENV_VAR)
end

# What a page typesets its math with. MathJax takes its font when it starts, so a
# page is rebuilt when these values change.
_mathjax_page_config() = (
	font = _mathjax_font(),
	inherit_text_font = _MATHTEXT_SETTINGS[].inherit_text_font,
)
const _MathJaxPageConfig = NamedTuple{(:font, :inherit_text_font),Tuple{String,Union{Nothing,Bool}}}

# The folders with MathJax and the font package `mathjax-<name>-font`: the
# artifacts, downloaded once on first use, or the same files on the CDN.
_mathjax_local_urls(name::AbstractString) = (
	_file_uri(joinpath(artifact"mathjax", "package")),
	_file_uri(joinpath(@artifact_str("mathjax_" * name), "package")),
)
_mathjax_cdn_urls(name::AbstractString) = (
	"$(_MATHJAX_CDN_ROOT)/mathjax@$(_MATHJAX_VERSION)",
	"$(_MATHJAX_CDN_ROOT)/@mathjax/mathjax-$(name)-font@$(_MATHJAX_VERSION)",
)

# The argument of `window.__plotlysupplyLoadMathJax` (JavaScript source).
function _mathjax_settings_js(config = _mathjax_page_config(); cdn::Bool = false)
	name = last(_MATHJAX_FONTS[findfirst(==(config.font), _MATHJAX_FONT_NAMES)])
	root, font_path = cdn ? _mathjax_cdn_urls(name) : _mathjax_local_urls(name)
	return _json_js(Dict(
		"root" => root,
		"font" => "mathjax-" * name,
		"fontPath" => font_path,
		"inheritTextFont" => config.inherit_text_font,
	))
end

# The settings for a page on this computer, or `null` when the artifacts cannot
# be installed (first use without a network). The page then draws math as TeX
# source, and the export reports it (`_note_export`).
function _mathjax_local_settings_js(config = _mathjax_page_config())
	try
		return _mathjax_settings_js(config)
	catch err
		err isa InterruptException && rethrow()
		@warn "The files of MathJax $(_MATHJAX_VERSION), which typesets math labels, could not be " *
			"installed. They are downloaded once, on first use." exception = err maxlog = 1
		return "null"
	end
end

# `window.__plotlysupplyLoadMathJax(settings, budget)` loads MathJax once per
# page and resolves to whether it is ready. A figure without math never calls it,
# so it never waits for MathJax. A failed load is forgotten, so the next figure
# with math tries again; meanwhile plotly.js finds no MathJax and draws the TeX
# source. With a `budget` (ms) the promise settles with `false` once the load has
# run that long, without stopping it.
#
# MathJax reads rarer glyphs (the calligraphic letters, say) from extra files. Its
# `FontData.getChar` forgets that a glyph is missing as soon as it starts loading
# the file, so a second conversion of that glyph meanwhile got the plain letter.
# Conversions therefore run one after the other, and
# `window.__plotlysupplyTypesetting` counts those still to finish.
#
# TeX that MathJax cannot parse is drawn as its source, not as MathJax's red and
# yellow error box, and is listed in `window.__plotlysupplyTexErrors`, from which
# exports warn about it. That includes a macro MathJax does not know, which its
# `noundefined` package would draw in red without an error.
const _MATHJAX_LOADER_JS = raw"""
window.__plotlysupplyTexErrors = [];
window.__plotlysupplyLoadMathJax = (function () {
  var pending = null, ready = false, started = 0;
  function convertInTurn(mathjax) {
    var convert = mathjax.handleRetriesFor, last = Promise.resolve();
    function finished() { window.__plotlysupplyTypesetting -= 1; }
    window.__plotlysupplyTypesetting = 0;
    mathjax.handleRetriesFor = function (code) {
      window.__plotlysupplyTypesetting += 1;
      var result = last.then(function () { return convert(code); });
      last = result.then(finished, finished);
      return result;
    };
  }
  function load(settings) {
    return new Promise(function (resolve) {
      var script = document.createElement("script");
      function failed(error) {
        console.warn("PlotlySupply: MathJax could not be loaded from " + settings.root +
          (error && error.message ? " (" + error.message + ")" : ""));
        if (script.parentNode) script.parentNode.removeChild(script);
        pending = null;
        window.MathJax = undefined;
        resolve(false);
      }
      window.__plotlysupplyInheritTextFont = settings.inheritTextFont;
      window.MathJax = {
        loader: {load: ["input/tex", "output/svg"], paths: {mathjax: settings.root}, failed: failed},
        output: {font: settings.font, fontPath: settings.fontPath},
        tex: {
          packages: {"[-]": ["noundefined"]},
          formatError: function (jax, error) {
            window.__plotlysupplyTexErrors.push([jax.latex, error.message]);
            throw error;
          }
        },
        startup: {
          typeset: false,
          ready: function () {
            window.MathJax.startup.defaultReady();
            convertInTurn(window.MathJax._.mathjax.mathjax);
            window.MathJax.startup.promise.then(function () { ready = true; resolve(true); }, failed);
          }
        }
      };
      script.src = settings.root + "/startup.js";
      script.onerror = failed;
      document.head.appendChild(script);
    });
  }
  return function (settings, budget) {
    if (!pending) {
      if (!settings) return Promise.resolve(false);
      started = Date.now();
      pending = load(settings);
    }
    if (budget === undefined || ready) return pending;
    var left = started + budget - Date.now();
    if (left <= 0) return Promise.resolve(false);
    return Promise.race([pending, new Promise(function (resolve) {
      setTimeout(function () { resolve(false); }, left);
    })]);
  };
})();
"""

_mathjax_loader_html() = "  <script type=\"text/javascript\">" * _MATHJAX_LOADER_JS * "  </script>"
