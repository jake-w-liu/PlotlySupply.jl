# PlotlySupply 2.0 scientific-plotting extensions: mixed text + LaTeX label pipeline (`mathtext`, `_label`).
#
# Public names defined here are exported from this file. Untyped-first-argument
# mutators that must run as one renderer transaction on `Plot`/`SyncPlot` are
# listed in `_SCI_MATHTEXT_MUTATORS`; api.jl splices that tuple into the
# transactional wrapper registry.
#
# How plotly.js typesets text (svg_text_utils.js) and why this file exists:
# - A label is sent to MathJax when it matches /([^$]*)([$]+[^$]*[$]+)([^$]*)/.
#   Only the first `$…$` group is typeset; the text before and after it is
#   dropped. Mixed "text $math$ text" labels therefore lose their text, and any
#   label with two literal `$` characters is mistaken for math.
# - Before typesetting, `<`, `&lt;`, `&#60;` become `\lt ` and `>`, `&gt;`,
#   `&#62;` become `\gt `, which are errors inside `\text{}`.
# - Plain (non-math) labels: newlines are replaced by spaces, a small set of
#   HTML tags is interpreted and entities are decoded.
# `mathtext` turns a matplotlib-style label into one MathJax expression
# (`\text{…}` for the text parts) so nothing is dropped.

export mathtext, set_default_mathtext!, get_default_mathtext

const _SCI_MATHTEXT_MUTATORS = ()

struct _MathtextSettings
	enabled::Bool
	# MathJax size switch ("" defers to the active PlotStyle's `mathsize`).
	size::String
	# Math font (`_MATHJAX_FONTS`; "" defers to PLOTLYSUPPLY_MATHJAX_SVG_FONT,
	# then "Latin-Modern"); read by the export window and live SyncPlot pages.
	font::String
	# Typeset `\text{…}` in the label's own font instead of the MathJax font:
	# `nothing` follows the figure's style (inherit when it sets a text font
	# family), `true`/`false` force it for every figure.
	inherit_text_font::Union{Nothing, Bool}
end

const _MATHTEXT_SETTINGS = Ref(_MathtextSettings(true, "", "", nothing))

# MathJax's size switches and the size each one sets, relative to
# `\normalsize` (MathJax 4, input/tex/base/BaseMappings).
const _MATHTEXT_SIZE_FACTORS = (
	"Tiny" => 0.5, "tiny" => 0.6, "scriptsize" => 0.7, "SMALL" => 0.7,
	"footnotesize" => 0.8, "Small" => 0.8, "small" => 0.9, "normalsize" => 1.0,
	"large" => 1.095, "Large" => 1.2, "LARGE" => 1.44,
	"huge" => 1.728, "Huge" => 2.074, "HUGE" => 2.49,
)
const _MATHTEXT_SIZES = map(first, _MATHTEXT_SIZE_FACTORS)

# Plotly's HTML tags (svg_text_utils.js TAG_STYLES plus `br`).
const _MATHTEXT_HTML_TAGS = ("br", "sup", "sub", "s", "u", "b", "i", "a", "span", "em")

# Named entities that plotly decodes in plain labels (svg_text_utils.js).
const _MATHTEXT_ENTITIES = Dict(
	"mu" => 'μ', "amp" => '&', "lt" => '<', "gt" => '>', "nbsp" => '\u00a0',
	"times" => '×', "plusmn" => '±', "deg" => '°',
)

# Macros of matplotlib and LaTeX that MathJax does not define (it prints their
# names in red), and what draws the same. `\mathdefault{x}` is an identity
# wrapper: without the name the `{x}` group remains.
const _MATHTEXT_MACRO_REWRITES = Dict(
	"mathdefault" => "",
	"mathregular" => "\\mathrm",
	"degree" => "{^\\circ}",
	"bm" => "\\boldsymbol",
	"emph" => "\\textit",
	"textsl" => "\\textit",
	"textmd" => "\\text",
)

# Macros whose first braced argument is text, and those whose first argument is
# a name (a colour, a URL, CSS): no macro in it is rewritten.
const _MATHTEXT_TEXT_MACROS = Set([
	"text", "textrm", "textit", "textbf", "textsf", "texttt", "textnormal",
	"textup", "textmd", "textsl", "emph", "mbox", "hbox", "fbox",
])
const _MATHTEXT_NAME_MACROS = Set([
	"tag", "href", "url", "class", "cssId", "style",
	"color", "textcolor", "colorbox", "fcolorbox", "definecolor",
])

# `c` as it is written inside `\text{…}` to be drawn as typed. MathJax reads
# text like LaTeX (`%` starts a comment, `_` and `^` are errors, `'` is a
# closing quote), and plotly.js reads `<`, `>`, `&lt;` and `$` in a label
# before MathJax does.
# A typed `√` is the text sign `\surd` draws: MathJax sets the character itself
# as the top of a root, which hangs below the line in its default font.
_mathtext_escape(c::Char) =
	c == '√' ? "\\(\\surd\\)" :
	c in "%#_{}" ? string('\\', c) :
	c in "\\\$&<>^~'`" ? "\\unicode{$(Int(c))}" : string(c)

# Declarations that act on the rest of the current group (font, style and size
# switches, and the infix fraction commands). A math segment containing one at
# its top level is wrapped in braces before text follows it, otherwise the
# switch would also restyle the following `\text{…}` (verified: `\bf X\text{a}`
# renders "a" bold, `\large x\text{a}` renders "a" large).
const _MATHTEXT_SWITCH_MACROS = Set([
	"rm", "it", "bf", "sf", "tt", "cal", "mit", "oldstyle", "scr", "frak",
	"bbFont", "bold",
	"displaystyle", "textstyle", "scriptstyle", "scriptscriptstyle",
	_MATHTEXT_SIZES...,
	"color",
	"over", "atop", "above", "choose", "brace", "brack",
	"overwithdelims", "atopwithdelims", "abovewithdelims",
])

# Macro definitions use `#1`, `#2`, … parameters; `#` is left alone after one.
const _MATHTEXT_DEFINITION_MACROS = Set([
	"def", "gdef", "edef", "xdef", "let",
	"newcommand", "renewcommand", "newenvironment", "renewenvironment",
])

_mathtext_isletter(c::Char) = ('a' <= c <= 'z') || ('A' <= c <= 'Z')

function _mathtext_snippet(s::AbstractString)
	return length(s) <= 80 ? repr(s) : repr(first(s, 77) * "...")
end

function _mathtext_error(message::AbstractString, label::AbstractString)
	throw(ArgumentError("$(_mathtext_who()): $(message) in label $(_mathtext_snippet(label))."))
end

# The package's source directory: frames of PlotlySupply's own functions.
const _MATHTEXT_SRC_DIR = dirname(@__DIR__)

# Name of the exported PlotlySupply function the user called, so a label
# error names it (`xlabel!: unbalanced \$ …`, `plot_scatter: …`; the D6
# error-prefix rule; tm-error-prefix): the outermost frame on the stack of an
# exported function defined in the package's sources (a keyword method's
# body `#plot_scatter#12` counts as `plot_scatter`). "mathtext" when there is
# none. Only called while throwing.
function _mathtext_who()
	who = "mathtext"
	for frame in stacktrace()
		file = string(frame.file)
		startswith(file, _MATHTEXT_SRC_DIR) || continue
		m = match(r"^#*([^#]+)", string(frame.func))
		m === nothing && continue
		name = Symbol(m.captures[1])
		(isdefined(@__MODULE__, name) && Base.isexported(@__MODULE__, name)) || continue
		who = String(name)              # frames run innermost first: the last match is outermost
	end
	return who
end

# `ArgumentError` for a label that is not valid UTF-8, named as above.
_mathtext_invalid_utf8(s::AbstractString) =
	ArgumentError("$(_mathtext_who()): label is not valid UTF-8: $(repr(s)).")

function _normalize_mathtext_size(size::AbstractString, who::AbstractString)
	name = strip(String(size))
	isempty(name) && return ""
	startswith(name, '\\') && (name = name[2:end])
	name in _MATHTEXT_SIZES && return "\\" * name
	valid = join(("\\" * s for s in _MATHTEXT_SIZES), ", ")
	throw(ArgumentError(
		"$(who): `size` must be \"\" or one of the MathJax size switches $(valid); got $(repr(size)).",
	))
end

# The size switch applied when a label writer or `mathtext` is not given one:
# the `set_default_mathtext!` size, or else the active PlotStyle's `mathsize`
# (`_style_mathsize`, src/sci/style.jl). Every
# PlotStyle field write is validated (constructor and `setproperty!`) against
# `_STYLE_MATHSIZES`, which is built from `_MATHTEXT_SIZES`, so the style's
# value is always "" or a `\name` switch MathJax knows (X55).
function _mathtext_default_size()
	size = _MATHTEXT_SETTINGS[].size
	return isempty(size) ? _style_mathsize() : size
end

function _mathtext_align_column(align::Symbol, who::AbstractString)
	align in (:c, :center) && return 'c'
	align in (:l, :left) && return 'l'
	align in (:r, :right) && return 'r'
	throw(ArgumentError(
		"$(who): `align` must be :c, :l or :r (or :center, :left, :right); got $(repr(align)).",
	))
end

"""
	get_default_mathtext()

Return the package-wide label settings as a `NamedTuple`
`(enabled, size, font, inherit_text_font)`, as set by
[`set_default_mathtext!`](@ref):

- `enabled::Bool`: every PlotlySupply label writer converts mixed text +
  `\$…\$` labels with [`mathtext`](@ref).
- `size::String`: the MathJax size switch (e.g. `"\\\\large"`) prefixed to math
  labels, or `""`, which defers to the active [`PlotStyle`](@ref)'s `mathsize`.
- `font::String`: the math font, or `""`, which defers to the
  `PLOTLYSUPPLY_MATHJAX_SVG_FONT` environment variable and then to
  `"Latin-Modern"`.
- `inherit_text_font::Union{Nothing,Bool}`: whether the text parts of math
  labels are drawn in the label's own font; `nothing` follows each figure's
  style (see [`set_default_mathtext!`](@ref)).

The package default is
`(enabled = true, size = "", font = "", inherit_text_font = nothing)`.

# Example
```julia
get_default_mathtext().enabled             # true
set_default_mathtext!(true; font = "TeX")
get_default_mathtext().font                # "TeX"
set_default_mathtext!()                    # back to the package defaults
```
"""
function get_default_mathtext()
	settings = _MATHTEXT_SETTINGS[]
	return (
		enabled = settings.enabled,
		size = settings.size,
		font = settings.font,
		inherit_text_font = settings.inherit_text_font,
	)
end

"""
	set_default_mathtext!(enabled::Bool = true; size::AbstractString = "",
	                      font::AbstractString = "",
	                      inherit_text_font::Union{Nothing,Bool} = nothing)

Configure how PlotlySupply writes and typesets every user-visible label
(titles, axis titles, legend names, colorbar titles, tick labels, annotations).

#### Arguments
- `enabled::Bool = true`: when `true`, labels go through [`mathtext`](@ref), so
  mixed labels such as `"Time \\\$t\\\$ (s)"` render completely instead of losing
  their text, and an unbalanced `\$` raises an `ArgumentError`. When `false`,
  labels are passed to plotly as written, as in 1.x, except that a newline
  becomes `<br>` (1.x passed newlines through as well).

#### Keywords
- `size::AbstractString = ""`: MathJax size switch prefixed to every label that
  contains math, with LaTeX's sizes: `\\tiny`, `\\scriptsize`,
  `\\footnotesize`, `\\small`, `\\normalsize`, `\\large` (1.095 times the
  normal size), `\\Large` (1.2), `\\LARGE`, `\\huge`, `\\Huge`, and MathJax's
  own `\\Tiny`, `\\SMALL`, `\\Small`, `\\HUGE` (the leading backslash is
  optional). `""` uses the active [`PlotStyle`](@ref)'s
  `mathsize` (none under the built-in styles: MathJax matches the x-height of
  math to the label's font, and with `inherit_text_font` the text parts are
  drawn at the label's size); pass `"\\\\normalsize"` to switch a style's
  sizing off. The switch scales the whole label, its text parts included.
  Plain labels are not affected. Other values throw an `ArgumentError`.
  The size is written into the label strings when a figure is built, so it
  applies to figures created afterwards.
- `font::AbstractString = ""`: the font used to typeset math: `"Latin-Modern"`
  or `"TeX"` (both draw New Computer Modern), `"STIX-Web"` (STIX Two, matches
  Times) or `"Asana-Math"` (matches Palatino); case-insensitive. `""` falls back to the
  `PLOTLYSUPPLY_MATHJAX_SVG_FONT` environment variable (same names) and then to
  `"Latin-Modern"`. Other names throw an `ArgumentError`.
- `inherit_text_font::Union{Nothing,Bool} = nothing`: when `true`, the text
  parts of a math label (the `\\text{…}` segments [`mathtext`](@ref) produces,
  `\\textbf{…}`, `\\mbox{…}`) are drawn in the font family, weight, style and
  size of the label itself (e.g. the figure's Times or Arial) instead of the
  MathJax font, so "Time \\\$t\\\$ (s)" has the face and size of a plain label;
  math symbols keep the MathJax font (italic letters from the math font), and
  MathJax scales them to the x-height of the label's font. When `false`, the
  whole label is typeset in the MathJax font (with the default Latin-Modern
  font: Computer Modern throughout the label). `nothing` (the default) decides
  per figure: text parts follow the label's font when the figure's
  [`PlotStyle`](@ref) sets a `font_family` (every journal preset and
  `:publication`), and the MathJax font under `:default`. For Computer Modern
  in every label under a preset, call
  `set_default_mathtext!(; inherit_text_font = false)` (and give the style a
  Computer Modern `font_family`, e.g. `"CMU Serif"`, if installed, for the
  plain labels).

`font` and `inherit_text_font` take effect at render time: every following
`savefig` (all formats, including HTML) uses them, and an open `SyncPlot`
window reloads its page with the new configuration before its next update
(`relayout!`, `react!`, `plot_*!`, …); until then it keeps its current
typesetting (the reload also resets any interactive zoom or pan in it).

All four settings are replaced on every call (an omitted keyword resets it to
its default). Validation happens before anything changes. Returns the new
settings, like [`get_default_mathtext`](@ref).

#### Example
```julia
set_default_mathtext!(true; size = "\\\\large", font = "TeX", inherit_text_font = true)
fig = plot_scatter(1:3, [1, 4, 9]; xlabel = "Contrast \\\$\\\\lambda\\\$")
savefig(fig, "contrast.pdf")   # "Contrast" in the figure font, λ in MathJax TeX
set_default_mathtext!()          # back to the defaults
```
"""
function set_default_mathtext!(
	enabled::Bool = true;
	size::AbstractString = "",
	font::AbstractString = "",
	inherit_text_font::Union{Nothing, Bool} = nothing,
	kwargs...,
)
	_reject_keywords("set_default_mathtext!", kwargs; accepted = (:size, :font, :inherit_text_font))
	normalized = _normalize_mathtext_size(size, "set_default_mathtext!")
	font_name = if isempty(strip(font))
		""
	else
		_mathjax_font_name(font, "set_default_mathtext!")
	end
	_MATHTEXT_SETTINGS[] =
		_MathtextSettings(enabled, normalized, font_name, inherit_text_font)
	return get_default_mathtext()
end

# Internal label hook used by every label writer in the package for text plotly
# renders with MathJax (titles, axis titles, legend names, colorbar titles, tick
# labels, 2-D and 3-D annotations). Applies the mathtext pipeline when it is
# enabled (`set_default_mathtext!`); otherwise only converts newlines to `<br>`.
# Idempotent: `_label(_label(s)) == _label(s)`, so a label that passes through
# two writers is not mangled. Throws `ArgumentError` for labels that cannot be
# rendered (see `mathtext`). Text plotly draws WITHOUT MathJax must use
# `_label_plain` instead (SVG text: shape, bar and slice labels, …), or
# `_label3d` (3-D scene axis titles and tick labels, drawn by WebGL).
function _label(s::AbstractString; align::Symbol = :c)::String
	settings = _MATHTEXT_SETTINGS[]
	column = _mathtext_align_column(align, "mathtext")
	settings.enabled || return _mathtext_newlines_to_br(String(s))
	return _mathtext(String(s), column, nothing)
end

# A legend entry: its lines begin below each other, like those of plain entries.
_legend_label(text::AbstractString) = isempty(text) ? "" : _label(text; align = :l)

"""
	mathtext(s::AbstractString; align::Symbol = :c, size::Union{Nothing,AbstractString} = nothing)

Convert a matplotlib-style label, where math is written between `\$` signs and
everything else is text, into the single MathJax expression plotly can
typeset. Plotly typesets only the first `\$…\$` group of a label and silently
drops the text around it; `mathtext` keeps all of it. PlotlySupply's label
writers apply this automatically (see [`set_default_mathtext!`](@ref)); call it
directly when you write raw Plotly attributes.

#### Arguments
- `s::AbstractString`: the label. `String`, `SubString` and `LaTeXString`
  (`L"…"`, which wraps its content in `\$…\$`) are accepted.

#### Keywords
- `align::Symbol = :c`: horizontal alignment of the lines of a multi-line label
  that contains math: `:c`, `:l` or `:r` (`:center`, `:left`, `:right` are
  synonyms). Plain multi-line labels are aligned by the plotly element itself.
- `size::Union{Nothing,AbstractString} = nothing`: MathJax size switch for
  labels that contain math, one of `\\tiny … \\Huge`, or `""` for none.
  `nothing` uses the package setting ([`set_default_mathtext!`](@ref)) and,
  when that is `""`, the active [`PlotStyle`](@ref)'s `mathsize`.

#### Rules
- A `\$` preceded by an odd number of backslashes is escaped (`\\\$` is a
  literal dollar sign); every other `\$` delimits math. `\$\$…\$\$` is display math.
- **Plain labels** (no math) are returned unchanged, HTML tags such as `<b>`,
  `<sup>` and `<br>` included, except that newlines become `<br>` and `\\\$`
  becomes the entity `&#36;` (plotly renders it as `\$`; a raw `\$` would make a
  label with two of them look like math to plotly).
- An odd number of unescaped `\$` throws an `ArgumentError`.
- **Labels with math** become one `\$…\$` expression:
  - Text parts are written as `\\text{…}` and print as typed, without TeX
    escaping: `% & # _ ^ ~ { } < >`, quotes, backslashes and unicode are
    escaped for you (`5\\%` prints the backslash; `\\\$` is a dollar sign). The
    HTML entities plotly knows (`&amp;`, `&lt;`, `&#36;`, …) are decoded, `<br>`
    starts a new line, and any other HTML tag throws an `ArgumentError` (use TeX
    such as `\\textbf{…}` inside the math instead).
  - Each math part that shares its line with text (or with another math part)
    is wrapped in a group `{…}`, so it is typeset as its own formula, exactly
    as TeX and matplotlib typeset every `\$…\$`: in `"Angle: \$-3.1^\\circ\$"` the
    minus stays a unary sign. A part that is a single ordinary symbol (`\$t\$`,
    `\$\\phi\$`) is spaced the same either way and is left bare.
  - Math parts are kept verbatim, except that macros MathJax does not define
    are rewritten (`\\mathdefault{x}` → `{x}`, `\\mathregular` → `\\mathrm`,
    `\\degree` → `{^\\circ}`, `\\bm` → `\\boldsymbol`), and a raw `%` or `#` is
    escaped (it would comment out the rest of the label or be an error).
    `\\text{…}` inside the math is read as LaTeX reads it (`\\%`, `\\textit{…}`, `~`),
    but a raw `% # & _ ^` in it prints as typed. Unbalanced braces, `\\begin`/`\\end`
    or `\\left`/`\\right`, and a literal `\\\$` inside math (which blanks the whole
    label in plotly; write `\\unicode{36}` instead) throw an `ArgumentError`.
  - A newline (or `<br>`) anywhere produces an `array` environment with one row
    per line, aligned by `align`.
  - A label that is already one `\$…\$` (or `\$\$…\$\$`) expression is returned
    unchanged apart from those rewrites, newlines and `size`.
  - `size` is applied as `\$\\large{…}\$`, unless the math already starts with a
    size switch.

Returns a `String`.

#### Examples
```julia
mathtext("(a) Mesh study, \\\$\\\\lambda=10^8\\\$")   # "\\\$\\\\text{(a) Mesh study, }{\\\\lambda=10^8}\\\$"
mathtext("Mode axis: \\\$-3.1^\\\\circ\\\$")           # "\\\$\\\\text{Mode axis: }{-3.1^\\\\circ}\\\$"
mathtext("Plain <b>bold</b>\\nline 2")             # "Plain <b>bold</b><br>line 2"
mathtext("Error 5% \\\$\\\\epsilon\\\$\\nsecond"; align = :l)
```
"""
function mathtext(
	s::AbstractString;
	align::Symbol = :c,
	size::Union{Nothing,AbstractString} = nothing,
	kwargs...,
)::String
	_reject_keywords("mathtext", kwargs; accepted = (:align, :size))
	column = _mathtext_align_column(align, "mathtext")
	normalized_size = size === nothing ? nothing :
		_normalize_mathtext_size(size, "mathtext")
	return _mathtext(String(s), column, normalized_size)
end

# Newline handling shared by every path: "\r\n", "\r" and "\n" each count as one
# line break (plotly turns all three into spaces in plain text).
function _mathtext_newlines_to_br(s::String)
	occursin(r"[\r\n]", s) || return s
	return replace(s, r"\r\n|\r|\n" => "<br>")
end

# `size === nothing` means the default size (`_mathtext_default_size`). It is
# resolved only for labels that contain math, so plain labels never depend on
# (or fail because of) the active style's `mathsize`.
function _mathtext(s::String, column::Char, size::Union{Nothing,String})::String
	isvalid(s) || throw(_mathtext_invalid_utf8(s))
	chars = collect(s)
	segments = _mathtext_segments(chars, s)
	if all(segment -> segment[1] === :text, segments)
		return _mathtext_plain(chars)
	end
	resolved = size === nothing ? _mathtext_default_size() : size
	return _mathtext_compose(segments, s, column, resolved)
end

# Number of consecutive backslashes immediately before position `k`.
function _mathtext_backslashes_before(chars::Vector{Char}, k::Int)
	count = 0
	j = k - 1
	while j >= 1 && chars[j] == '\\'
		count += 1
		j -= 1
	end
	return count
end

# Split a label into (:text | :math | :display, content) segments at the
# unescaped `$` signs, with TeX's rules: outside math `$$` opens display math
# and `$` inline math; inside inline math the next `$` closes; inside display
# math only `$$` closes.
function _mathtext_segments(chars::Vector{Char}, label::String)
	segments = Tuple{Symbol, String}[]
	n = length(chars)
	mode = :text
	start = 1
	unescaped = 0
	k = 1
	while k <= n
		if chars[k] == '$' && iseven(_mathtext_backslashes_before(chars, k))
			double = k < n && chars[k + 1] == '$'
			if mode === :text
				k > start && push!(segments, (:text, String(chars[start:(k - 1)])))
				if double
					mode = :display
					unescaped += 2
					k += 2
				else
					mode = :math
					unescaped += 1
					k += 1
				end
				start = k
			elseif mode === :math
				push!(segments, (:math, String(chars[start:(k - 1)])))
				mode = :text
				unescaped += 1
				k += 1
				start = k
			else
				double || _mathtext_error(
					"a single unescaped \$ inside \$\$…\$\$ display math (write \\\$ for a literal dollar sign)",
					label,
				)
				push!(segments, (:display, String(chars[start:(k - 1)])))
				mode = :text
				unescaped += 2
				k += 2
				start = k
			end
			continue
		end
		k += 1
	end
	if mode !== :text
		opener = mode === :display ? "\$\$" : "\$"
		_mathtext_error(
			"unbalanced \$: the $(opener) opening math is never closed ($(unescaped) unescaped \$ found; " *
			"write \\\$ for a literal dollar sign)",
			label,
		)
	end
	start <= n && push!(segments, (:text, String(chars[start:n])))
	return segments
end

# Plain label (or a text segment): only escaped dollars and newlines change.
# `\$` becomes `dollar`: the entity `&#36;` for text plotly draws as SVG (a
# raw `$` pair would be taken for math by plotly), a raw `$` for the WebGL
# text of 3-D scenes, which decodes no entities (`_label3d`).
function _mathtext_plain(chars::AbstractVector{Char}; dollar::AbstractString = "&#36;")
	out = IOBuffer()
	n = length(chars)
	k = 1
	while k <= n
		c = chars[k]
		if c == '\\' && k < n && chars[k + 1] == '$'
			# Every `$` of a plain label is escaped, i.e. preceded by an odd
			# backslash run; this backslash is the escaping one.
			print(out, dollar)
			k += 2
		elseif c == '\r'
			print(out, "<br>")
			k += (k < n && chars[k + 1] == '\n') ? 2 : 1
		elseif c == '\n'
			print(out, "<br>")
			k += 1
		elseif c == '\\'
			# Copy backslashes in pairs, so the backslash seen right before a `$`
			# above is always the odd (escaping) one of its run.
			print(out, c)
			if k < n && chars[k + 1] == '\\'
				print(out, '\\')
				k += 2
			else
				k += 1
			end
		else
			print(out, c)
			k += 1
		end
	end
	return String(take!(out))
end

# --- composing a math label ---------------------------------------------------

# A character that goes inside `\text{…}`.
struct _MathtextChar
	c::Char
end

# A user math piece (one line of a `$…$` segment).
struct _MathtextMath
	tex::String
	display::Bool
	leaks::Bool
end

const _MathtextItem = Union{_MathtextChar, _MathtextMath}

# A line break inside a math segment: a newline, or a `<br>` tag as the text
# parts take it (`_mathtext_text_items!`: a tag named `br` or `br/`, any case,
# so `<br>`, `<br/>`, `<br />` and `</br>`). Left in the math, `<br>` reached
# MathJax as `a \lt br \gt b` on one row (L19).
const _MATHTEXT_MATH_BREAK = r"\r\n|\r|\n|</?br/?(?: [^<>]*)?>"i

function _mathtext_compose(segments, label::String, column::Char, size::String)
	if length(segments) == 1
		kind, content = segments[1]
		if !occursin(_MATHTEXT_MATH_BREAK, content)
			rewritten = _mathtext_rewrite_math(content, label)
			delimiter = kind === :display ? "\$\$" : "\$"
			body = rewritten.tex
			if !isempty(size) && !_mathtext_starts_with_size(body)
				body = size * "{" * body * "}"
			end
			return delimiter * body * delimiter
		end
	end
	lines = Vector{_MathtextItem}[_MathtextItem[]]
	for (kind, content) in segments
		if kind === :text
			_mathtext_text_items!(lines, content, label)
		else
			pieces = split(content, _MATHTEXT_MATH_BREAK)
			for (index, piece) in enumerate(pieces)
				index > 1 && push!(lines, _MathtextItem[])
				rewritten = _mathtext_rewrite_math(String(piece), label)
				isempty(strip(rewritten.tex)) && continue
				push!(lines[end], _MathtextMath(rewritten.tex, kind === :display, rewritten.leaks))
			end
		end
	end
	wrap_leaks = length(lines) > 1 || any(line -> length(line) > 1, lines)
	rows = [_mathtext_render_line(line, wrap_leaks) for line in lines]
	body = if length(rows) == 1
		rows[1]
	else
		# Each row is braced: MathJax would otherwise read a row starting with
		# `[` as the optional `\\[<dimension>]` argument, which blanks the label
		# (verified). A bare `\\{}` guard is not used because the empty group
		# turns a leading `-` into a binary minus.
		"\\begin{array}{$(column == 'c' ? "c" : "@{}$(column)@{}")}" * join(("{" * row * "}" for row in rows), "\\\\") * "\\end{array}"
	end
	isempty(size) || (body = size * "{" * body * "}")
	return "\$" * body * "\$"
end

function _mathtext_starts_with_size(tex::AbstractString)
	m = match(r"^\s*\\([A-Za-z]+)", tex)
	return m !== nothing && m.captures[1] in _MATHTEXT_SIZES
end

# Decode the entities plotly decodes in plain labels. Returns (char, literal)
# pairs; `literal` marks characters that came from an entity: a decoded line
# feed starts no line, a decoded backslash escapes no `$`.
function _mathtext_decode_entities(text::AbstractString)
	decoded = Tuple{Char, Bool}[]
	position = firstindex(text)
	for m in eachmatch(r"&(#\d+|#x[\da-fA-F]+|[a-z]+);", text)
		for c in SubString(text, position, prevind(text, m.offset))
			push!(decoded, (c, false))
		end
		name = m.captures[1]
		code = if startswith(name, "#x")
			tryparse(UInt32, name[3:end]; base = 16)
		elseif startswith(name, "#")
			tryparse(UInt32, name[2:end]; base = 10)
		else
			nothing
		end
		replacement = if code !== nothing
			(code != 0 && isvalid(Char, code)) ? Char(code) : nothing
		else
			get(_MATHTEXT_ENTITIES, name, nothing)
		end
		if replacement === nothing
			for c in m.match
				push!(decoded, (c, false))
			end
		else
			push!(decoded, (replacement, true))
		end
		position = m.offset + ncodeunits(m.match)
	end
	for c in SubString(text, position, lastindex(text))
		push!(decoded, (c, false))
	end
	return decoded
end

# Append the items of a text segment to `lines` (a new line starts at every
# newline or `<br>`).
function _mathtext_text_items!(lines, text::String, label::String)
	position = 1
	for m in eachmatch(r"<[^<>]*>", text)
		_mathtext_plain_text_items!(lines, SubString(text, position, prevind(text, m.offset)))
		tag = match(r"^<(/?)([^ >]*)(\s+(.*))?>$"s, m.match)
		name = tag === nothing ? "" : lowercase(tag.captures[2])
		if name in ("br", "br/")
			push!(lines, _MathtextItem[])
		elseif name in _MATHTEXT_HTML_TAGS || rstrip(name, '/') in _MATHTEXT_HTML_TAGS
			_mathtext_error(
				"HTML tag $(m.match) cannot be combined with \$…\$ math in one label (MathJax renders " *
				"the whole label; only <br> is supported). Use TeX inside the math instead, e.g. " *
				"\$\\textbf{…}\$, \$\\textit{…}\$, \$^{…}\$ or \$_{…}\$",
				label,
			)
		else
			_mathtext_plain_text_items!(lines, m.match)
		end
		position = m.offset + ncodeunits(m.match)
	end
	_mathtext_plain_text_items!(lines, SubString(text, position, lastindex(text)))
	return lines
end

function _mathtext_plain_text_items!(lines, text::AbstractString)
	isempty(text) && return lines
	decoded = _mathtext_decode_entities(text)
	n = length(decoded)
	k = 1
	while k <= n
		c, literal = decoded[k]
		if !literal && c == '\r'
			push!(lines, _MathtextItem[])
			k += (k < n && decoded[k + 1] == ('\n', false)) ? 2 : 1
			continue
		elseif !literal && c == '\n'
			push!(lines, _MathtextItem[])
		elseif !literal && c == '\\' && k < n && decoded[k + 1] == ('$', false)
			push!(lines[end], _MathtextChar('$'))
			k += 2
			continue
		else
			push!(lines[end], _MathtextChar(c))
		end
		k += 1
	end
	return lines
end

# Control words TeX typesets as ordinary symbols (class Ord): a math piece that
# is just one of these, or a run of letters, digits and periods, is spaced the
# same with or without a surrounding group.
const _MATHTEXT_ORD_SYMBOLS = Set([
	"alpha", "beta", "gamma", "delta", "epsilon", "varepsilon", "zeta", "eta", "theta",
	"vartheta", "iota", "kappa", "varkappa", "lambda", "mu", "nu", "xi", "omicron", "pi",
	"varpi", "rho", "varrho", "sigma", "varsigma", "tau", "upsilon", "phi", "varphi", "chi",
	"psi", "omega", "digamma", "Gamma", "Delta", "Theta", "Lambda", "Xi", "Pi", "Sigma",
	"Upsilon", "Phi", "Psi", "Omega", "varGamma", "varDelta", "varTheta", "varLambda",
	"varXi", "varPi", "varSigma", "varUpsilon", "varPhi", "varPsi", "varOmega",
	"infty", "partial", "nabla", "ell", "hbar", "hslash", "imath", "jmath", "aleph",
	"beth", "gimel", "daleth", "emptyset", "varnothing", "Re", "Im", "wp", "eth",
])

function _mathtext_is_simple_ord(tex::AbstractString)
	body = strip(tex)
	occursin(r"^[A-Za-z0-9.]+$", body) && return true
	m = match(r"^\\([A-Za-z]+)$", body)
	return m !== nothing && m.captures[1] in _MATHTEXT_ORD_SYMBOLS
end

# Whether the whole piece is one `{…}` group already (its first `{` closes at
# its last character); escaped braces `\{`/`\}` do not count. Pieces reaching
# here have balanced braces (`_mathtext_rewrite_math` validated them).
function _mathtext_is_group(tex::AbstractString)
	chars = collect(strip(tex))
	(length(chars) >= 2 && first(chars) == '{' && last(chars) == '}') || return false
	depth = 0
	k = 1
	while k <= length(chars)
		c = chars[k]
		if c == '\\'
			k += 2
			continue
		elseif c == '{'
			depth += 1
		elseif c == '}'
			depth -= 1
			depth == 0 && return k == length(chars)
		end
		k += 1
	end
	return false
end

# Render one line: runs of text characters become `\text{…}`. A math piece that
# shares its line with text or other pieces is wrapped in a group, so it is typeset as
# its own formula, as TeX and matplotlib typeset each `$…$`: a leading `-` or
# `\pm` stays a unary sign and a leading `=` or a trailing `,` gets no spacing
# against the neighbouring text (G71: "Mode axis: $-3.1^\circ$" printed a
# binary minus, "axis:  − 3.1°"). Single ordinary symbols are left bare, since
# a group changes nothing for them; a piece alone on its line is wrapped only
# when it ends in a font/size switch that would leak into the next row.
function _mathtext_render_line(items::Vector{_MathtextItem}, wrap_leaks::Bool)
	chunks = String[]
	run = Char[]
	shared = length(items) > 1
	for item in items
		if item isa _MathtextChar
			push!(run, item.c)
			continue
		end
		_mathtext_flush_text_run!(chunks, run)
		if item.display
			push!(chunks, "{\\displaystyle " * item.tex * "}")
		elseif ((shared && !_mathtext_is_simple_ord(item.tex)) || (item.leaks && wrap_leaks)) &&
			   !_mathtext_is_group(item.tex)
			push!(chunks, "{" * item.tex * "}")
		else
			push!(chunks, item.tex)
		end
	end
	_mathtext_flush_text_run!(chunks, run)
	out = IOBuffer()
	for (index, chunk) in enumerate(chunks)
		# A control word followed by a letter would merge into another name
		# (`\phi` + `x` -> `\phix`); a space separates them and is ignored in
		# math mode.
		if index > 1 && _mathtext_isletter(last(chunks[index - 1])) && _mathtext_isletter(first(chunk))
			print(out, ' ')
		end
		print(out, chunk)
	end
	return String(take!(out))
end

function _mathtext_flush_text_run!(chunks::Vector{String}, run::Vector{Char})
	isempty(run) || push!(chunks, "\\text{" * join(Iterators.map(_mathtext_escape, run)) * "}")
	empty!(run)
	return chunks
end

# Rewrite one math piece (no newlines): macros MathJax does not define, raw `%`
# and `#`, and in text arguments every raw character that is an error there;
# validate braces, environments and \left/\right.
# Returns (tex, leaks), where `leaks` says the piece has a top-level switch.
function _mathtext_rewrite_math(piece::String, label::String)
	chars = collect(piece)
	n = length(chars)
	out = IOBuffer()
	depth = 0
	arguments = Tuple{Int, Symbol}[]   # open text (:text) and name (:name) arguments and their brace depths
	pending = :math                    # the kind of the argument a macro just read asks for
	environments = 0
	delimiters = 0
	leaks = false
	definitions = false
	k = 1
	while k <= n
		c = chars[k]
		mode = isempty(arguments) ? :math : arguments[end][2]
		if c == '\\'
			k == n && _mathtext_error(
				"math $(repr(piece)) ends with a lone backslash (before a line break)",
				label,
			)
			next = chars[k + 1]
			if _mathtext_isletter(next)
				stop = k + 1
				while stop < n && _mathtext_isletter(chars[stop + 1])
					stop += 1
				end
				name = String(chars[(k + 1):stop])
				if mode !== :math
					print(out, '\\', name)
				else
					print(out, get(_MATHTEXT_MACRO_REWRITES, name, "\\" * name))
					pending = name in _MATHTEXT_TEXT_MACROS ? :text : name in _MATHTEXT_NAME_MACROS ? :name : :math
					name in _MATHTEXT_SWITCH_MACROS && depth == 0 && (leaks = true)
					name in _MATHTEXT_DEFINITION_MACROS && (definitions = true)
					if name == "begin"
						environments += 1
					elseif name == "end"
						environments -= 1
						environments < 0 && _mathtext_error(
							"\\end without a matching \\begin in math $(repr(piece))",
							label,
						)
					elseif name == "left"
						delimiters += 1
					elseif name == "right"
						delimiters -= 1
						delimiters < 0 && _mathtext_error(
							"\\right without a matching \\left in math $(repr(piece))",
							label,
						)
					end
				end
				k = stop + 1
			else
				next == '$' && _mathtext_error(
					"a literal \\\$ inside \$…\$ math cannot be rendered by plotly (it blanks the whole label); " *
					"write \\unicode{36} in the math, or put \\\$ in the text outside the math",
					label,
				)
				if mode === :text && next == '('
					push!(arguments, (depth, :math))   # `\(…\)`: math inside text
				elseif next == ')' && !isempty(arguments) && arguments[end] == (depth, :math)
					pop!(arguments)
				end
				pending = :math
				print(out, '\\', next)
				k += 2
			end
			continue
		end
		if c == '{'
			depth += 1
			pending === :math || push!(arguments, (depth, pending))
			pending = :math
			print(out, c)
		elseif c == '}'
			depth -= 1
			depth < 0 && _mathtext_error("unbalanced braces (an unmatched }) in math $(repr(piece))", label)
			while !isempty(arguments) && arguments[end][1] > depth
				pop!(arguments)
			end
			print(out, c)
		elseif isspace(c)
			print(out, c)
		else
			# (a pending argument is this single token: `\text x`)
			if (pending === :text || mode === :text) && c in "%#&_^<>√"
				print(out, _mathtext_escape(c))
			elseif mode === :math && c == '√'
				print(out, "{\\surd}")
			elseif mode === :math && c == '%'
				print(out, "\\%")
			elseif mode === :math && c == '#' && !definitions
				print(out, "\\#")
			else
				print(out, c)
			end
			pending = :math
		end
		k += 1
	end
	depth > 0 && _mathtext_error("unbalanced braces (an unclosed {) in math $(repr(piece))", label)
	environments > 0 && _mathtext_error("\\begin without a matching \\end in math $(repr(piece))", label)
	delimiters > 0 && _mathtext_error("\\left without a matching \\right in math $(repr(piece))", label)
	return (tex = String(take!(out)), leaks = leaks)
end

# --- labels for text plotly draws without MathJax ------------------------------
#
# 3-D scene axis titles and tick labels are drawn by WebGL: `$…$` is printed raw
# there and HTML entities are not decoded, while `<br>` and `<b>` work
# (verified in an export); `_label3d` (scene3d.jl) writes them. plotly also
# never typesets math in SVG text it marks `data-notex` (bar, slice, cell and
# contour labels, shape labels, sankey nodes, slider and updatemenu labels).
# `_label_plain` is the label hook for that SVG text: text segments are kept,
# and math segments are approximated with Unicode symbols and tags (`_tex_to_plain`).
# Every dollar sign it writes is the entity `&#36;`, which plotly decodes in
# all SVG text: two raw `$` make plotly typeset text that is not `data-notex`.

# Internal label hook for SVG text plotly draws without MathJax (see above).
# The `$` rules and errors match `mathtext`; when mathtext is disabled only
# newlines change, as in `_label`.
function _label_plain(s::AbstractString)::String
	# Typed: compiled for `::AbstractString` (colorbar and cell labels),
	# `String(s)` infers as Any and `isvalid(str)` became a dynamic
	# `isvalid(::Any)` that loading the export backend (URIs' `isvalid(::URI)`)
	# invalidated with every caller above it.
	str = String(s)::String
	_MATHTEXT_SETTINGS[].enabled || return _mathtext_newlines_to_br(str)
	isvalid(str) || throw(_mathtext_invalid_utf8(str))
	return _math_to_plain(str)
end

# `dollar`: how a dollar sign is written (WebGL text has no entities).
function _math_to_plain(str::String; dollar::String = "&#36;")::String
	segments = _mathtext_segments(collect(str), str)
	out = IOBuffer()
	for (kind, content) in segments
		if kind === :text
			print(out, _mathtext_plain(collect(content); dollar))
		else
			# The math may give a dollar sign too (`\unicode{36}`, `\text{\$}`).
			print(out, replace(_tex_to_plain(content), '$' => dollar))
		end
	end
	return _mathtext_newlines_to_br(String(take!(out)))
end

# Label hook for text among the data that plotly typesets (point labels,
# colorbar tick labels): `_label`, but a label that mixes HTML tags with math,
# which MathJax cannot draw, is approximated as a whole (`_label_plain`).
function _label_or_plain(s::AbstractString)::String
	try
		return _label(s)
	catch err
		err isa ArgumentError || rethrow()
		return _label_plain(s)
	end
end

const _TEX_PLAIN_SYMBOLS = Dict{String, String}(
	# Greek (TeX's \epsilon and \phi are the lunate/closed forms)
	"alpha" => "α", "beta" => "β", "gamma" => "γ", "delta" => "δ", "epsilon" => "ϵ",
	"varepsilon" => "ε", "zeta" => "ζ", "eta" => "η", "theta" => "θ", "vartheta" => "ϑ",
	"iota" => "ι", "kappa" => "κ", "varkappa" => "ϰ", "lambda" => "λ", "mu" => "μ",
	"nu" => "ν", "xi" => "ξ", "omicron" => "ο", "pi" => "π", "varpi" => "ϖ", "rho" => "ρ",
	"varrho" => "ϱ", "sigma" => "σ", "varsigma" => "ς", "tau" => "τ", "upsilon" => "υ",
	"phi" => "ϕ", "varphi" => "φ", "chi" => "χ", "psi" => "ψ", "omega" => "ω",
	"Gamma" => "Γ", "Delta" => "Δ", "Theta" => "Θ", "Lambda" => "Λ", "Xi" => "Ξ",
	"Pi" => "Π", "Sigma" => "Σ", "Upsilon" => "Υ", "Phi" => "Φ", "Psi" => "Ψ", "Omega" => "Ω",
	# letter-like symbols
	"infty" => "∞", "partial" => "∂", "nabla" => "∇", "ell" => "ℓ", "hbar" => "ℏ",
	"imath" => "ı", "jmath" => "ȷ",
	"Re" => "ℜ", "Im" => "ℑ", "aleph" => "ℵ", "emptyset" => "∅", "varnothing" => "∅",
	"degree" => "°", "AA" => "Å", "circ" => "∘", "prime" => "′", "dagger" => "†",
	"ddagger" => "‡", "angle" => "∠", "triangle" => "△", "square" => "□", "Box" => "□",
	# operators and relations
	"pm" => "±", "mp" => "∓", "times" => "×", "cdot" => "⋅", "div" => "÷", "ast" => "∗",
	"star" => "⋆", "bullet" => "•", "oplus" => "⊕", "otimes" => "⊗", "odot" => "⊙",
	"setminus" => "∖", "cup" => "∪", "cap" => "∩", "wedge" => "∧", "land" => "∧",
	"vee" => "∨", "lor" => "∨", "neg" => "¬", "lnot" => "¬",
	"approx" => "≈", "sim" => "∼", "simeq" => "≃", "cong" => "≅", "equiv" => "≡",
	"neq" => "≠", "ne" => "≠", "leq" => "≤", "le" => "≤", "geq" => "≥", "ge" => "≥",
	"ll" => "≪", "gg" => "≫", "lt" => "<", "gt" => ">", "propto" => "∝", "perp" => "⊥",
	"parallel" => "∥", "mid" => "|", "in" => "∈", "notin" => "∉", "ni" => "∋",
	"subset" => "⊂", "subseteq" => "⊆", "supset" => "⊃", "supseteq" => "⊇",
	"forall" => "∀", "exists" => "∃",
	# arrows
	"to" => "→", "rightarrow" => "→", "leftarrow" => "←", "gets" => "←",
	"leftrightarrow" => "↔", "Rightarrow" => "⇒", "Leftarrow" => "⇐",
	"Leftrightarrow" => "⇔", "mapsto" => "↦", "uparrow" => "↑", "downarrow" => "↓",
	# big operators
	"sum" => "∑", "prod" => "∏", "int" => "∫", "iint" => "∬", "iiint" => "∭", "oint" => "∮",
	# dots, delimiters, spacing
	"ldots" => "…", "dots" => "…", "cdots" => "⋯", "vdots" => "⋮", "ddots" => "⋱",
	"langle" => "⟨", "rangle" => "⟩", "lbrace" => "{", "rbrace" => "}", "lbrack" => "[",
	"rbrack" => "]", "vert" => "|", "lvert" => "|", "rvert" => "|", "Vert" => "‖",
	"lVert" => "‖", "rVert" => "‖", "lfloor" => "⌊", "rfloor" => "⌋", "lceil" => "⌈",
	"rceil" => "⌉", "backslash" => "\\", "colon" => ":",
	"quad" => " ", "qquad" => "  ",
)

# Named operators that TeX prints upright as their own name (`\sin` -> "sin").
const _TEX_PLAIN_FUNCTION_NAMES = Set([
	"sin", "cos", "tan", "cot", "sec", "csc", "arcsin", "arccos", "arctan", "sinh",
	"cosh", "tanh", "coth", "log", "ln", "lg", "exp", "lim", "liminf", "limsup",
	"max", "min", "sup", "inf", "det", "arg", "deg", "dim", "ker", "gcd", "hom", "Pr",
])

# Control symbols (backslash + non-letter). `\\` is a line break.
const _TEX_PLAIN_CONTROL_SYMBOLS = Dict{Char, String}(
	',' => " ", ':' => " ", '>' => " ", ';' => " ", '!' => "",
	' ' => " ", '\\' => "\n", '|' => "‖",
)

# Macros and declarations that choose the font of their argument or of the rest
# of the group (`_tex_plain_styled`). Script and Fraktur letters are shown as
# the letters they are.
const _TEX_PLAIN_FONT_MACROS = Dict{String, Symbol}(
	"mathrm" => :up, "mathsf" => :up, "mathtt" => :up, "mathdefault" => :up, "mathregular" => :up,
	"mathbf" => :bf, "mathit" => :it, "boldsymbol" => :bi, "bm" => :bi, "pmb" => :bi,
	(name => :math for name in ("mathnormal", "mathcal", "mathfrak", "mathscr", "mathop", "mathbin",
		"mathrel", "mathord", "mathopen", "mathclose", "mathpunct", "overbrace", "underbrace", "boxed"))...,
)
const _TEX_PLAIN_FONT_DECLARATIONS = Dict{String, Symbol}(
	"rm" => :up, "sf" => :up, "tt" => :up, "it" => :it, "mit" => :math, "bf" => :bf, "bold" => :bf,
)

# Declarations and spacing/sizing commands with no plain-text equivalent.
const _TEX_PLAIN_IGNORED = Set([
	keys(_TEX_PLAIN_FONT_DECLARATIONS)..., "cal", "oldstyle", "scr", "frak", "bbFont",
	"displaystyle", "textstyle", "scriptstyle", "scriptscriptstyle", _MATHTEXT_SIZES...,
	"limits", "nolimits", "displaylimits", "strut", "mathstrut", "relax", "nonumber", "notag",
])

const _TEX_PLAIN_DELIMITER_SIZES = Set([
	"left", "right", "middle", "big", "Big", "bigg", "Bigg", "bigl", "bigr", "Bigl",
	"Bigr", "biggl", "biggr", "Biggl", "Biggr", "bigm", "Bigm", "biggm", "Biggm",
])

# Accents as Unicode combining marks.
const _TEX_PLAIN_ACCENTS = Dict{String, Char}(
	"hat" => '̂', "widehat" => '̂', "check" => '̌', "tilde" => '̃',
	"widetilde" => '̃', "acute" => '́', "grave" => '̀', "dot" => '̇',
	"ddot" => '̈', "breve" => '̆', "bar" => '̄', "vec" => '⃗',
	"mathring" => '̊', "overline" => '̅', "underline" => '̲',
)

const _TEX_PLAIN_BLACKBOARD = Dict{String, String}(
	"R" => "ℝ", "N" => "ℕ", "Z" => "ℤ", "Q" => "ℚ", "C" => "ℂ", "P" => "ℙ", "H" => "ℍ",
)

# A position in the characters of a math segment and the font of the letters
# there (`_tex_plain_styled`).
mutable struct _TexPlainCursor
	chars::Vector{Char}
	pos::Int
	font::Symbol
end
_TexPlainCursor(chars::Vector{Char}) = _TexPlainCursor(chars, 1, :math)

_tex_plain_done(cur::_TexPlainCursor) = cur.pos > length(cur.chars)

function _tex_plain_skip_spaces!(cur::_TexPlainCursor)
	while !_tex_plain_done(cur) && cur.chars[cur.pos] in (' ', '\t')
		cur.pos += 1
	end
	return cur
end

# TeX math as text with the tags plotly.js styles in SVG and in WebGL text:
# `<sub>`, `<sup>`, `<i>` (TeX sets variables in italics) and `<b>`.
_tex_to_plain(tex::AbstractString) = _tex_plain_tags(_tex_plain_until!(_TexPlainCursor(collect(tex)), false))

# While a formula is converted, a mark before a character says that it is
# italic or bold; `_tex_plain_tags` writes the tags at the end. The marks are
# Unicode noncharacters, which a label never holds.
const _TEX_PLAIN_ITALIC = '\ufdd0'
const _TEX_PLAIN_BOLD = '\ufdd1'

_tex_plain_is_mark(c::Char) = c == _TEX_PLAIN_ITALIC || c == _TEX_PLAIN_BOLD
_tex_plain_is_combining(c::Char) = Base.Unicode.category_abbrev(c) == "Mn"

# `text` in `font`: `:math` (italic letters, but upright capital Greek ones),
# `:up` (upright), `:it` (italic letters and digits), `:bf` (bold) or `:bi`
# (bold `:math`).
function _tex_plain_styled(text::AbstractString, font::Symbol)
	font === :up && return String(text)
	out = IOBuffer()
	for c in text
		if !(isspace(c) || _tex_plain_is_combining(c))
			(font === :bf || font === :bi) && print(out, _TEX_PLAIN_BOLD)
			italic = font === :it ? (isletter(c) || isdigit(c)) :
				font !== :bf && (c in 'a':'z' || c in 'A':'Z' || c in 'α':'ω' || c in "ϵϑϰϕϖϱıȷ")
			italic && print(out, _TEX_PLAIN_ITALIC)
		end
		print(out, c)
	end
	return String(take!(out))
end

# `inner` used inside `outer`: bold type stays bold (`\bm{\mathrm{E}}`).
_tex_plain_font(outer::Symbol, inner::Symbol) =
	!(outer in (:bf, :bi)) ? inner : inner in (:up, :bf) ? :bf : :bi

# The marks of `s` as tags around the runs of characters they style.
function _tex_plain_tags(s::AbstractString)
	out = IOBuffer()
	bold = italic = false                    # the open tags, `<i>` inside `<b>`
	next_bold = next_italic = false
	for c in s
		if c == _TEX_PLAIN_BOLD
			next_bold = true
			continue
		elseif c == _TEX_PLAIN_ITALIC
			next_italic = true
			continue
		elseif !_tex_plain_is_combining(c)       # an accent has the style of its letter
			if (bold, italic) != (next_bold, next_italic)
				italic && print(out, "</i>")
				bold && !next_bold && print(out, "</b>")
				!bold && next_bold && print(out, "<b>")
				next_italic && print(out, "<i>")
				bold, italic = next_bold, next_italic
			end
			next_bold = next_italic = false
		end
		print(out, c)
	end
	italic && print(out, "</i>")
	bold && print(out, "</b>")
	return String(take!(out))
end

function _tex_plain_char(c::Char)
	c == '-' && return "−"
	c == '\'' && return "′"
	c == '~' && return "\u00a0"
	c == '&' && return " "
	return string(c)
end

# Spacing in math mode (tm-tex-plain-spaces): TeX ignores the spaces typed
# between atoms and spaces them by their class. Plain text keeps one typed
# space next to an operator, relation, punctuation or named function
# (`a + b`, `x \leq y`, `\log x`) and drops it between two ordinary atoms
# (`\Delta T` is "ΔT", `k_0 a` is "k<sub>0</sub>a"); an explicit spacing
# command (`\,`, `\quad`) is the space itself.
const _TEX_PLAIN_OPERATOR_CHARS = Set("+-*=<>,;:")
const _TEX_PLAIN_OPERATOR_NAMES = Set([
	"pm", "mp", "times", "cdot", "div", "ast", "star", "bullet", "oplus", "otimes", "odot",
	"setminus", "cup", "cap", "wedge", "land", "vee", "lor", "approx", "sim", "simeq", "cong",
	"equiv", "neq", "ne", "leq", "le", "geq", "ge", "ll", "gg", "lt", "gt", "propto", "perp",
	"parallel", "mid", "in", "notin", "ni", "subset", "subseteq", "supset", "supseteq", "to",
	"rightarrow", "leftarrow", "gets", "leftrightarrow", "Rightarrow", "Leftarrow",
	"Leftrightarrow", "mapsto", "uparrow", "downarrow", "colon", "not", "sum", "prod", "int",
	"iint", "iiint", "oint",
])
const _TEX_PLAIN_SPACE_NAMES = Set(["quad", "qquad"])
const _TEX_PLAIN_WHITESPACE = (' ', '\t', '\r', '\n')

# Spacing class of the atom at the cursor: `:op` (operator, relation,
# punctuation), `:name` (a named function), `:space` (a spacing command),
# `:none` (nothing follows in this group), `:ignored` (prints nothing), else `:ord`.
function _tex_plain_peek_class(cur::_TexPlainCursor)
	_tex_plain_done(cur) && return :none
	c = cur.chars[cur.pos]
	c == '}' && return :none
	c in _TEX_PLAIN_OPERATOR_CHARS && return :op
	c == '\\' || return :ord
	n = length(cur.chars)
	cur.pos == n && return :ord
	next = cur.chars[cur.pos + 1]
	if !_mathtext_isletter(next)
		next == '\\' && return :none                      # a line break
		return next in keys(_TEX_PLAIN_CONTROL_SYMBOLS) && next != '|' ? :space : :ord
	end
	stop = cur.pos + 1
	while stop < n && _mathtext_isletter(cur.chars[stop + 1])
		stop += 1
	end
	name = String(cur.chars[(cur.pos + 1):stop])
	name in _TEX_PLAIN_OPERATOR_NAMES && return :op
	(name in _TEX_PLAIN_FUNCTION_NAMES || name == "operatorname") && return :name
	name in _TEX_PLAIN_SPACE_NAMES && return :space
	name in _TEX_PLAIN_IGNORED && return :ignored
	return :ord
end

# The TeX source spaces at the cursor (skipped) after an atom of class `prev`:
# one space is printed only between an operator and another atom (`a + b`,
# `\sin \theta`), none between ordinary atoms (`\Delta T` is "ΔT").
function _tex_plain_whitespace!(out::IO, cur::_TexPlainCursor, prev::Symbol)
	while !_tex_plain_done(cur) && cur.chars[cur.pos] in _TEX_PLAIN_WHITESPACE
		cur.pos += 1
	end
	next = _tex_plain_peek_class(cur)
	next === :ignored && return nothing                 # `\bf z`: decided before `z`
	spaced = (:op, :name)
	keep = (prev in spaced || next in spaced) && !(prev in (:none, :space)) && !(next in (:none, :space))
	keep && print(out, ' ')
	return nothing
end

# Convert until the end of input, or (in_group) until the closing `}`. A font
# declaration (`\bf`) holds until there.
function _tex_plain_until!(cur::_TexPlainCursor, in_group::Bool)
	out = IOBuffer()
	font = cur.font
	# Class of the last atom printed (`_tex_plain_peek_class`).
	prev = :none
	while !_tex_plain_done(cur)
		c = cur.chars[cur.pos]
		if c in _TEX_PLAIN_WHITESPACE
			_tex_plain_whitespace!(out, cur, prev)
			continue
		end
		class = _tex_plain_peek_class(cur)
		if c == '}'
			cur.pos += 1
			in_group && break
			print(out, '}')   # a stray `}` is shown rather than dropped
			prev = :ord
		elseif c == '{'
			cur.pos += 1
			group = _tex_plain_until!(cur, true)
			print(out, group)
			isempty(group) || (prev = :ord)
		elseif c == '^' || c == '_'
			cur.pos += 1
			arg = _tex_plain_arg!(cur)
			tag = c == '^' ? "sup" : "sub"
			if c == '^' && arg in ("∘", "′", "*")
				print(out, arg == "∘" ? "°" : arg)          # raised already
			else
				print(out, "<", tag, ">", arg, "</", tag, ">")
			end
			# The scripts of an operator leave its spacing: `\log_{10} x`, `\sin^2\theta`.
			prev === :name && print(out, _tex_plain_spaced(cur, ""))
			prev in (:op, :name) || (prev = :ord)
		elseif c == '\\'
			text = _tex_plain_control!(cur)
			print(out, text)
			if class === :none
				prev = :none                                # after a line break
			elseif class !== :ignored && !isempty(text)
				prev = class
			end
		else
			cur.pos += 1
			print(out, _tex_plain_styled(_tex_plain_char(c), cur.font))
			prev = class
		end
	end
	cur.font = font
	return String(take!(out))
end

# One macro argument in `font`: a braced group or a single token, converted.
function _tex_plain_arg!(cur::_TexPlainCursor, font::Symbol = cur.font)
	_tex_plain_skip_spaces!(cur)
	_tex_plain_done(cur) && return ""
	outer, cur.font = cur.font, font
	c = cur.chars[cur.pos]
	text = if c == '{'
		cur.pos += 1
		_tex_plain_until!(cur, true)
	elseif c == '\\'
		_tex_plain_control!(cur)
	else
		cur.pos += 1
		_tex_plain_styled(_tex_plain_char(c), font)
	end
	cur.font = outer
	return text
end

# The argument of a text macro as MathJax prints it: braces only group, an
# escaped character (`\%`) prints itself, `~` is a space, `\(…\)` is math and
# a macro is converted.
function _tex_plain_text_arg!(cur::_TexPlainCursor, font::Symbol)
	_tex_plain_skip_spaces!(cur)
	_tex_plain_done(cur) && return ""
	outer, cur.font = cur.font, font
	out = IOBuffer()
	depth = 0
	while !_tex_plain_done(cur)
		c = cur.chars[cur.pos]
		if c == '\\'
			next = get(cur.chars, cur.pos + 1, '\\')
			if next in "%#&_{}\$"
				print(out, _tex_plain_styled(string(next), font))
				cur.pos += 2
			elseif next == '('
				start = cur.pos + 2
				stop = findfirst(k -> cur.chars[k] == '\\' && get(cur.chars, k + 1, ' ') == ')', start:length(cur.chars))
				last_math = stop === nothing ? length(cur.chars) : start + stop - 2
				math = _TexPlainCursor(cur.chars[start:last_math], 1, _tex_plain_font(font, :math))
				print(out, _tex_plain_until!(math, false))
				cur.pos = last_math + 3
			else
				print(out, _tex_plain_control!(cur))
			end
		else
			cur.pos += 1
			c == '{' ? (depth += 1) : c == '}' ? (depth -= 1) :
				print(out, _tex_plain_styled(string(c == '~' ? ' ' : c), font))
		end
		depth <= 0 && break
	end
	cur.font = outer
	return String(take!(out))
end

# One macro argument taken literally (colour names, environment names).
function _tex_plain_raw_arg!(cur::_TexPlainCursor)
	_tex_plain_skip_spaces!(cur)
	_tex_plain_done(cur) && return ""
	if cur.chars[cur.pos] != '{'
		c = cur.chars[cur.pos]
		cur.pos += 1
		return string(c)
	end
	cur.pos += 1
	out = IOBuffer()
	depth = 0
	n = length(cur.chars)
	while cur.pos <= n
		c = cur.chars[cur.pos]
		if c == '\\' && cur.pos < n && cur.chars[cur.pos + 1] in ('{', '}', '$', '\\')
			print(out, cur.chars[cur.pos + 1])
			cur.pos += 2
			continue
		elseif c == '{'
			depth += 1
		elseif c == '}'
			if depth == 0
				cur.pos += 1
				return String(take!(out))
			end
			depth -= 1
		end
		print(out, c)
		cur.pos += 1
	end
	return String(take!(out))
end

# An operand of a fraction or root, in parentheses where it would be misread
# without: a numerator that is not a product, a denominator or radicand of
# several factors (`\frac{1}{2x}` is "1/(2x)"). A factor is a number, a word, a
# letter with its accents and scripts, a differential (`\partial x`), or what
# stands in bars or parentheses, each also under a root.
const _TEX_PLAIN_SCRIPT = r"<(su[bp])>(?:(?!</?\1>).)*</\1>"s
const _TEX_PLAIN_ONE_FACTOR = raw"[√∛∜]?(?:[\p{N}.]+|[\p{L}\p{M}]+|(?:\ufdd0?[∂∇Δδd])?\ufdd0?\p{L}\p{M}*|\|[^|]*\||‖[^‖]*‖|\([^()]*\))"
const _TEX_PLAIN_FACTOR = Regex("^(?:$(_TEX_PLAIN_ONE_FACTOR))?\$")
const _TEX_PLAIN_PRODUCT = Regex("^(?>$(_TEX_PLAIN_ONE_FACTOR)|[∂∇⋅×])*+\$")

function _tex_plain_operand(s::AbstractString, single::Bool)
	bare = replace(replace(s, _TEX_PLAIN_SCRIPT => ""), _TEX_PLAIN_BOLD => "")
	return occursin(single ? _TEX_PLAIN_FACTOR : _TEX_PLAIN_PRODUCT, bare) ? String(s) : "(" * s * ")"
end

# `arg` under the accent `name`: on its letter, which scripts may follow
# (`\hat{E_z}`), or, for a line over or under several, on every character.
# Another accent over several letters has no plain form and is left out.
function _tex_plain_accent(arg::AbstractString, name::String)
	mark = _TEX_PLAIN_ACCENTS[name]
	letters = count(c -> !(_tex_plain_is_mark(c) || _tex_plain_is_combining(c)), replace(arg, _TEX_PLAIN_SCRIPT => ""))
	all = name in ("overline", "underline") || (name == "bar" && letters > 1)
	if !(all || letters == 1)
		letters > 1 && _tex_plain_warn_unsupported(name, "over several letters is left out")
		return String(arg)
	end
	out = IOBuffer()
	tag = done = false
	for c in arg
		print(out, c)
		c == '<' && (tag = true)
		if !(tag || done || _tex_plain_is_mark(c) || _tex_plain_is_combining(c))
			print(out, mark)
			done = !all
		end
		c == '>' && (tag = false)
	end
	return String(take!(out))
end

function _tex_plain_control!(cur::_TexPlainCursor)
	n = length(cur.chars)
	cur.pos += 1                    # the backslash
	cur.pos > n && return "\\"
	c = cur.chars[cur.pos]
	if !_mathtext_isletter(c)
		cur.pos += 1
		return _tex_plain_styled(get(_TEX_PLAIN_CONTROL_SYMBOLS, c, string(c)), cur.font)
	end
	stop = cur.pos
	while stop < n && _mathtext_isletter(cur.chars[stop + 1])
		stop += 1
	end
	name = String(cur.chars[cur.pos:stop])
	cur.pos = stop + 1
	return _tex_plain_macro!(cur, name)
end

# Matrix environments and the signs around them: written on one line, the rows
# separated by semicolons, "(a b; c d)".
const _TEX_PLAIN_MATRICES = Dict(
	"pmatrix" => ("(", ")"), "bmatrix" => ("[", "]"), "Bmatrix" => ("{", "}"),
	"vmatrix" => ("|", "|"), "Vmatrix" => ("‖", "‖"),
)

# The matrix whose `\begin{environment}` was just read, up to its `\end`.
function _tex_plain_matrix!(cur::_TexPlainCursor, environment::String)
	rest = String(cur.chars[cur.pos:end])
	depth, stop, after = 1, ncodeunits(rest), ncodeunits(rest)
	for m in eachmatch(Regex("\\\\(begin|end)\\{\\Q$(environment)\\E\\}"), rest)
		depth += m.captures[1] == "begin" ? 1 : -1
		depth == 0 || continue
		stop, after = m.offset - 1, m.offset + ncodeunits(m.match) - 1
		break
	end
	body = _tex_plain_until!(_TexPlainCursor(collect(SubString(rest, 1, thisind(rest, stop))), 1, cur.font), false)
	cur.pos += length(SubString(rest, 1, thisind(rest, after)))
	rows = filter!(!isempty, strip.(split(body, '\n')))
	left, right = _TEX_PLAIN_MATRICES[environment]
	return left * join(rows, "; ") * right
end

# Whether the next atom multiplies the one just read: a letter, number,
# opening bracket or named function, also after spaces.
function _tex_plain_factor_follows(cur::_TexPlainCursor)
	ahead = _TexPlainCursor(cur.chars, cur.pos, cur.font)
	while !_tex_plain_done(ahead)
		c = ahead.chars[ahead.pos]
		if c in _TEX_PLAIN_WHITESPACE
			ahead.pos += 1
		elseif c == '\\' && get(ahead.chars, ahead.pos + 1, ' ') in ",:>;! "
			ahead.pos += 2
		else
			break
		end
	end
	class = _tex_plain_peek_class(ahead)
	class === :name && return true
	class === :ord || return false
	c = ahead.chars[ahead.pos]
	return !(c in ")]|/!'" || (c == '\\' && startswith(String(ahead.chars[ahead.pos:end]), r"\\(right|end|%|\||\})")))
end

# TeX separates an operator name from a following symbol (`\sin\theta`).
function _tex_plain_spaced(cur::_TexPlainCursor, name::AbstractString)
	next = _tex_plain_done(cur) ? ' ' : cur.chars[cur.pos]
	return (next == '\\' || _mathtext_isletter(next)) ? name * " " : String(name)
end

function _tex_plain_macro!(cur::_TexPlainCursor, name::String)
	symbol = get(_TEX_PLAIN_SYMBOLS, name, nothing)
	symbol === nothing || return _tex_plain_styled(symbol, cur.font)
	upright = _tex_plain_font(cur.font, :up)
	if name in _TEX_PLAIN_FUNCTION_NAMES
		return _tex_plain_spaced(cur, _tex_plain_styled(name, upright))
	elseif haskey(_TEX_PLAIN_FONT_MACROS, name)
		return _tex_plain_arg!(cur, _tex_plain_font(cur.font, _TEX_PLAIN_FONT_MACROS[name]))
	elseif haskey(_TEX_PLAIN_FONT_DECLARATIONS, name)
		cur.font = _TEX_PLAIN_FONT_DECLARATIONS[name]
		return ""
	elseif name in _TEX_PLAIN_IGNORED
		return ""
	elseif name in _MATHTEXT_TEXT_MACROS
		return _tex_plain_text_arg!(cur, name == "textbf" ? :bf : name in ("textit", "textsl", "emph") ? _tex_plain_font(cur.font, :it) : upright)
	elseif name == "operatorname"
		!_tex_plain_done(cur) && cur.chars[cur.pos] == '*' && (cur.pos += 1)
		return _tex_plain_spaced(cur, _tex_plain_arg!(cur, upright))
	elseif name == "mathbb"
		arg = _tex_plain_arg!(cur, :up)
		return get(_TEX_PLAIN_BLACKBOARD, arg, arg)
	elseif name in _TEX_PLAIN_DELIMITER_SIZES
		_tex_plain_skip_spaces!(cur)
		# `\left.` is an invisible delimiter.
		!_tex_plain_done(cur) && cur.chars[cur.pos] == '.' && (cur.pos += 1)
		return ""
	elseif haskey(_TEX_PLAIN_ACCENTS, name)
		return _tex_plain_accent(_tex_plain_arg!(cur), name)
	elseif name in ("frac", "dfrac", "tfrac", "cfrac")
		numerator = _tex_plain_arg!(cur)
		denominator = _tex_plain_arg!(cur)
		fraction = _tex_plain_operand(numerator, false) * "/" * _tex_plain_operand(denominator, true)
		# "1/2x" reads as 1/(2x): a factor after the fraction needs it grouped.
		return _tex_plain_factor_follows(cur) ? "(" * fraction * ")" : fraction
	elseif name == "sqrt"
		_tex_plain_skip_spaces!(cur)
		index = ""
		if !_tex_plain_done(cur) && cur.chars[cur.pos] == '['
			close = findnext(==(']'), cur.chars, cur.pos)
			if close !== nothing
				index = _tex_plain_until!(_TexPlainCursor(cur.chars[(cur.pos + 1):(close - 1)], 1, cur.font), false)
				cur.pos = close + 1
			end
		end
		radicand = _tex_plain_operand(_tex_plain_arg!(cur), true)
		index == "3" && return "∛" * radicand
		index == "4" && return "∜" * radicand
		isempty(index) && return "√" * radicand
		return "<sup>" * index * "</sup>√" * radicand
	elseif name == "not"
		return _tex_plain_arg!(cur) * "̸"
	elseif name in ("color", "label", "phantom", "hphantom", "vphantom", "tag", "end")
		# The argument is not printed (a colour name, a label, invisible content).
		_tex_plain_raw_arg!(cur)
		return ""
	elseif name == "textcolor"
		_tex_plain_raw_arg!(cur)
		return _tex_plain_arg!(cur)
	elseif name == "begin"
		environment = _tex_plain_raw_arg!(cur)
		environment in ("array", "tabular") && _tex_plain_raw_arg!(cur)   # column spec
		haskey(_TEX_PLAIN_MATRICES, environment) && return _tex_plain_matrix!(cur, environment)
		return ""
	elseif name == "unicode"
		arg = strip(_tex_plain_raw_arg!(cur))
		code = (startswith(arg, "x") || startswith(arg, "X")) ?
			tryparse(UInt32, arg[2:end]; base = 16) : tryparse(UInt32, arg; base = 10)
		(code !== nothing && code != 0 && isvalid(Char, code)) && return string(Char(code))
		return "\\unicode{" * arg * "}"
	end
	# Unknown macro: shown as written, with its braced arguments, so nothing is
	# silently lost.
	_tex_plain_warn_unsupported(name)
	out = IOBuffer()
	print(out, '\\', name)
	while !_tex_plain_done(cur) && cur.chars[cur.pos] == '{'
		cur.pos += 1
		print(out, '{', _tex_plain_until!(cur, true), '}')
	end
	return String(take!(out))
end

# Macros reported as unsupported; each warns once per session.
const _TEX_PLAIN_WARNED = Set{String}()
const _TEX_PLAIN_WARNED_LOCK = ReentrantLock()

function _tex_plain_warn_unsupported(name::String, effect::String = "is shown as written")
	lock(_TEX_PLAIN_WARNED_LOCK) do
		name in _TEX_PLAIN_WARNED && return true
		push!(_TEX_PLAIN_WARNED, name)
		return false
	end && return nothing
	@warn "plotly.js cannot typeset math in this text (3-D axis titles, tick labels and points; bar, slice, " *
		"cell, node and shape labels): `\\$(name)` $(effect). Supported there: Greek letters and " *
		"common symbols, `_{…}`, `^{…}`, `\\mathbf`, `\\mathit`, `\\mathrm`, `\\text`, `\\frac`, `\\sqrt` and accents."
	return nothing
end
