# The size of a math label before it is drawn.
#
# Margins, title rooms, line breaks and overlaps are settled before anything is
# rendered, so they need the box of a math label without MathJax. This file
# parses the label's TeX and sets it by the rules of MathJax's SVG output (its
# sources: ts/output/common; they are the TeXbook's appendix G with MathJax's
# parameters), from the glyph metrics in math_metrics.jl. test/text_legend.jl
# compares the boxes with those MathJax draws.
#
# All lengths are in em of the style they are used in; a script or a `\small`
# part is laid out at its own size and then scaled.

# TeX's atom classes, which decide the space between neighbours. A space is
# transparent: its neighbours see each other.
const _MATH_SPACE, _MATH_ORD, _MATH_OP, _MATH_BIN, _MATH_REL, _MATH_OPEN, _MATH_CLOSE, _MATH_PUNCT, _MATH_INNER = Int8.(-1:7)

# A box: width (the italic correction `ic` included), height above and depth
# below the baseline, class. `glyph`: whether it is one character (1), to which
# scripts attach at fixed heights, one large operator (2) or anything else (0).
# `limits`: scripts go above and below it never (0), in display style (1) or
# always (2). `accented`: a brace or line above or below it already leaves the
# gap to a label there. `last`: how far below the baseline that of the last row
# of a table lies (a table is centred on the line it stands in).
struct _MathBox
	w::Float64
	h::Float64
	d::Float64
	class::Int8
	ic::Float64
	glyph::Int8
	limits::Int8
	accented::Bool
	last::Float64
end
_MathBox(w, h, d; class = _MATH_ORD, ic = 0.0, glyph = 0, limits = 0, accented = false, last = 0.0) =
	_MathBox(w, h, d, class, ic, glyph, limits, accented, last)

const _MATH_NOTHING = _MathBox(0.0, 0.0, 0.0)

_math_scaled(b::_MathBox, x::Real) =
	x == 1 ? b : _MathBox(x * b.w, x * b.h, x * b.d, b.class, x * b.ic, 0, b.limits, b.accented, x * b.last)
_math_with(b::_MathBox; class = b.class, glyph = b.glyph, limits = b.limits) =
	_MathBox(b.w, b.h, b.d, class, b.ic, glyph, limits, b.accented, b.last)

# The metrics of one math font (math_metrics.jl) in em.
struct _MathFont
	x_height::Float64
	rule::Float64
	surd_gap::Float64
	surd_overhang::Float64
	accent_gap::Float64
	primes::NTuple{2, Float64}
	letters::Dict{Symbol, Dict{Char, _MathBox}}           # by alphabet
	text::NTuple{3, Dict{Char, Float64}}                  # widths in \text, \textbf and \textit
	symbols::Dict{String, _MathBox}                       # by command
	chars::Dict{Char, _MathBox}
	display::Dict{String, _MathBox}                       # operators that grow in display style
	bold_greek::Dict{String, Float64}
	accents::Dict{String, NTuple{4, Float64}}
	stretched::Dict{String, NTuple{2, Vector{Float64}}}   # accents that stretch: widths, what each adds
	delimiters::Dict{Char, Tuple{Vector{NTuple{2, Float64}}, Float64}}
end

function _MathFont(m::NamedTuple)
	em(x) = x / 1000
	classes(digits) = [Int8(c - '0') for c in digits]
	# Heights and depths are those of the italic letters; an upright f does not descend.
	slanted = (:math, :mathit, :boldsymbol)
	letters = Dict(alphabet => Dict(
			c => _MathBox(em(w), em(h), c == 'f' && !(alphabet in slanted) ? 0.0 : em(d); ic = em(get(m.letter_ic[alphabet], c, 0)), glyph = 1) for
			(c, w, h, d) in zip(_MATH_LETTERS, widths, m.letter_h, m.letter_d)
		) for (alphabet, widths) in pairs(m.alphabets))
	limits(name) = name in _MATH_LIMIT_OPERATORS ? 1 : 0
	symbols = Dict(String(name) => _MathBox(em(w), em(h), em(d); class = class, ic = em(get(m.symbol_ic, name, 0)),
			glyph = class != _MATH_OP ? 1 : haskey(m.display, name) ? 2 : 0, limits = limits(name)) for
		(name, w, h, d, class) in zip(_MATH_SYMBOLS, m.symbol_w, m.symbol_h, m.symbol_d, classes(_MATH_SYMBOL_CLASSES)))
	chars = Dict(c => _MathBox(em(w), em(h), em(d); class = class, glyph = 1) for
		(c, w, h, d, class) in zip(_MATH_CHARS, m.char_w, m.char_h, m.char_d, classes(_MATH_CHAR_CLASSES)))
	for (c, name) in _MATH_TYPED_SYMBOLS
		chars[c] = symbols[name]
	end
	text = map((:text, :textbf, :textit)) do variant
		widths = Dict(zip(_MATH_TEXT_CHARS, em.(m.text[variant])))
		widths[' '] = em(m.space[variant])
		widths
	end
	display = Dict(name => _MathBox(em(w), em(h), em(d); class = _MATH_OP, ic = em(ic), glyph = 2, limits = limits(name)) for
		(name, (w, h, d, ic)) in m.display)
	return _MathFont(
		em(m.x_height), em(m.rule), em(m.surd_gap), em(m.surd_overhang), em(m.accent_gap), (em(m.prime), em(m.primes)),
		letters, text, symbols, chars, display,
		Dict(name => em(w) for (name, w) in m.bold_greek),
		Dict(name => em.(values) for (name, values) in m.accents),
		Dict(name => map(v -> em.(v), sizes) for (name, sizes) in m.stretched),
		Dict(c => ([em.(size) for size in sizes], em(stretched)) for (c, (sizes, stretched)) in m.delimiters),
	)
end

const _MATH_FONTS = Dict(name => _MathFont(metrics) for (name, metrics) in _MATH_METRICS)

# The metrics of the MathJax font `name` ("TeX" draws the font of "Latin-Modern").
_math_font(name::AbstractString) = get(_MATH_FONTS, name, _MATH_FONTS["Latin-Modern"])

# MathJax's layout parameters (FontData.defaultParams), the same for all fonts.
const _MATH_AXIS = 0.25                  # the height of the math axis (fraction bars, delimiters)
const _MATH_FRACTION_RULE = 0.06
const _MATH_NULL_DELIMITER = 0.12
const _MATH_SCRIPT_SPACE = 0.05          # after a script
const _MATH_BEFORE_SCRIPT = 0.033        # between a base and its scripts
const _MATH_LIMIT_PADDING = 0.1          # beyond limits, accents and lines
const _MATH_BOX_PADDING = 0.267          # around a boxed or cancelled part: padding 0.2, line 0.067

# Space between neighbouring atoms (TeXbook, p. 170) in 1/18 em: rows are the
# left, columns the right atom. A negative one is kept in script styles too.
const _MATH_SPACING = (
	#	ord  op  bin  rel open close punct inner
	(0, -3, 4, 5, 0, 0, 0, 3),    # ord
	(-3, -3, 0, 5, 0, 0, 0, 3),   # op
	(4, 4, 0, 0, 4, 0, 0, 4),     # bin
	(5, 5, 0, 0, 5, 0, 0, 5),     # rel
	(0, 0, 0, 0, 0, 0, 0, 0),     # open
	(0, -3, 4, 5, 0, 0, 0, 3),    # close
	(3, 3, 0, 3, 3, 3, 3, 3),     # punct
	(3, -3, 4, 5, 3, 0, 3, 3),    # inner
)

# Explicit spaces in 1/18 em. (`\ ` and `~` are the text font's space.)
const _MATH_SPACES = Dict(
	"," => 3, ":" => 4, ">" => 4, ";" => 5, "!" => -3, "enspace" => 9, "enskip" => 9, "quad" => 18, "qquad" => 36,
	"thinspace" => 3, "medspace" => 4, "thickspace" => 5,
	"negthinspace" => -3, "negmedspace" => -4, "negthickspace" => -5,
)
const _MATH_SIZES = Dict(_MATHTEXT_SIZE_FACTORS)
const _MATH_STYLES = Dict("displaystyle" => 0, "textstyle" => 1, "scriptstyle" => 2, "scriptscriptstyle" => 3)
const _MATH_ALPHABETS = Dict(
	"mathrm" => :mathrm, "mathup" => :mathrm, "mathbf" => :mathbf, "mathit" => :mathit, "mathnormal" => :math,
	"boldsymbol" => :boldsymbol, "bm" => :boldsymbol, "pmb" => :boldsymbol, "mathbfit" => :boldsymbol,
	"mathcal" => :mathcal, "mathscr" => :mathscr, "mathbb" => :mathbb, "mathfrak" => :mathfrak,
	"mathsf" => :mathsf, "mathtt" => :mathtt,
)
# Declarations that change the alphabet of the rest of a group.
const _MATH_ALPHABET_SWITCHES = Dict(
	"rm" => :mathrm, "bf" => :mathbf, "it" => :mathit, "mit" => :math, "cal" => :mathcal, "sf" => :mathsf, "tt" => :mathtt,
	"frak" => :mathfrak, "Bbb" => :mathbb,
)
# Text commands: bold, italic.
const _MATH_TEXT_STYLES = Dict(
	"text" => (false, false), "textrm" => (false, false), "textup" => (false, false), "textnormal" => (false, false),
	"textsf" => (false, false), "texttt" => (false, false), "mbox" => (false, false), "hbox" => (false, false),
	"fbox" => (false, false), "textbf" => (true, false), "textit" => (false, true), "emph" => (false, true),
)
const _MATH_CLASS_COMMANDS = Dict(
	"mathord" => _MATH_ORD, "mathop" => _MATH_OP, "mathbin" => _MATH_BIN, "mathrel" => _MATH_REL,
	"mathopen" => _MATH_OPEN, "mathclose" => _MATH_CLOSE, "mathpunct" => _MATH_PUNCT, "mathinner" => _MATH_INNER,
)
# Fractions: the style they are set in (`nothing`: the current one), whether a
# rule is drawn, their delimiters.
const _MATH_FRACTIONS = Dict(
	"frac" => (nothing, true, false), "dfrac" => (0, true, false), "tfrac" => (1, true, false), "cfrac" => (0, true, false),
	"binom" => (nothing, false, true), "dbinom" => (0, false, true), "tbinom" => (1, false, true),
)
# Delimiters by the character whose sizes they have; '.' is the empty one.
const _MATH_DELIMITERS = Dict(
	"(" => '(', ")" => '(', "[" => '[', "]" => '[', "lbrack" => '[', "rbrack" => '[',
	"{" => '{', "}" => '{', "lbrace" => '{', "rbrace" => '{', "/" => '/', "backslash" => '/',
	"|" => '|', "vert" => '|', "lvert" => '|', "rvert" => '|', "Vert" => '‖', "lVert" => '‖', "rVert" => '‖',
	"langle" => '⟨', "rangle" => '⟨', "<" => '⟨', ">" => '⟨', "lt" => '⟨', "gt" => '⟨',
	"lfloor" => '⌊', "rfloor" => '⌊', "lceil" => '⌈', "rceil" => '⌈',
	"uparrow" => '↑', "downarrow" => '↑', "updownarrow" => '↑', "Uparrow" => '⇑', "Downarrow" => '⇑', "Updownarrow" => '⇑',
	"." => '.',
)
# `\big` and its relatives: total height, class.
const _MATH_BIG_DELIMITERS = Dict(
	size * side => (total, class) for (size, total) in ("big" => 1.2, "Big" => 1.6235, "bigg" => 2.047, "Bigg" => 2.4706) for
	(side, class) in ("" => _MATH_ORD, "l" => _MATH_OPEN, "r" => _MATH_CLOSE, "m" => _MATH_REL)
)
# Environments: delimiters, space between columns and rows, padding at the
# sides and above and below, whether cells are set in display style and
# whether a row has the height of a line of text at least.
struct _MathTable
	left::Char
	right::Char
	columns::NTuple{2, Float64}   # after odd and after even columns
	rows::Float64
	padding::NTuple{2, Float64}
	display::Bool
	struts::Bool
end
_MathTable(left, right; columns = (1.0, 1.0), rows = 0.4, padding = (0.0, 0.0), display = false, struts = true) =
	_MathTable(left, right, columns, rows, padding, display, struts)
const _MATH_NO_FENCE = '\0'
const _MATH_TABLES = let
	plain = _MathTable(_MATH_NO_FENCE, _MATH_NO_FENCE)
	array(display) = _MathTable(_MATH_NO_FENCE, _MATH_NO_FENCE; padding = (0.5, 0.125), display = display)
	aligned = _MathTable(_MATH_NO_FENCE, _MATH_NO_FENCE; columns = (0.0, 2.0), rows = 0.3, display = true)
	tables = Dict(
		"matrix" => plain, "pmatrix" => _MathTable('(', '('), "bmatrix" => _MathTable('[', '['), "Bmatrix" => _MathTable('{', '{'),
		"vmatrix" => _MathTable('|', '|'), "Vmatrix" => _MathTable('‖', '‖'), "array" => array(false), "darray" => array(true),
		"cases" => _MathTable('{', '.'; rows = 0.2), "eqnarray" => _MathTable(_MATH_NO_FENCE, _MATH_NO_FENCE; columns = (5 / 18, 5 / 18), rows = 0.3, display = true),
		"smallmatrix" => _MathTable(_MATH_NO_FENCE, _MATH_NO_FENCE; columns = (1 / 3, 1 / 3), rows = 0.2, struts = false),
		"subarray" => _MathTable(_MATH_NO_FENCE, _MATH_NO_FENCE; rows = 0.1, struts = false),
	)
	for name in ("aligned", "align", "alignedat", "alignat", "split", "flalign", "gathered", "gather", "multline")
		tables[name] = tables[name * "*"] = aligned
	end
	tables
end
# Commands that print nothing; those whose first argument is not printed.
const _MATH_INVISIBLE = Set(["nonumber", "notag", "hline", "hdashline", "relax", "allowbreak", "nobreak", "goodbreak", "badbreak", "break", "displaylimits", "strut", "mathstrut"])
const _MATH_NAMED = Set(["textcolor", "colorbox", "class", "style", "cssId", "href", "texttip", "mathtip", "data", "bbox"])

# The state of the parser: the text and read position, the font, the label's
# family when text runs are drawn in it (`inherit_text_font`), the size of a
# math em per em of the label, the style (0 display, 1 text, 2 and more
# scripts), whether superscripts are lowered (TeX's cramped styles) and the
# alphabet of letters.
mutable struct _MathSetter
	chars::Vector{Char}
	pos::Int
	font::_MathFont
	family::Union{Nothing, _TextFamilyMetrics}
	bold::Bool
	k::Float64
	level::Int
	cramped::Bool
	alphabet::Symbol
	middles::Vector{Char}
end

# The box of the math `tex` in em of the math font `font`. `family` is the
# label's font when it draws the text runs, `k` the size of a math em in em of
# the label. Never throws: what MathJax cannot read is counted as it prints it.
function _math_box(tex::AbstractString, font::_MathFont, family::Union{Nothing, _TextFamilyMetrics}, k::Float64, display::Bool; bold::Bool = false)
	s = _MathSetter(collect(tex), 1, font, family, bold, k, display ? 0 : 1, false, :math, Char[])
	box = _math_row!(s, '\0')
	while s.pos <= length(s.chars)       # an unmatched `}`, `&` or `\right`
		s.chars[s.pos] == '\\' && _math_command_name!(s)
		s.pos += 1
		rest = _math_row!(s, '\0')
		box = _MathBox(box.w + rest.w, max(box.h, rest.h), max(box.d, rest.d))
	end
	return box
end

# ── Reading ──────────────────────────────────────────────────────────────────

_math_peek(s::_MathSetter) = s.pos <= length(s.chars) ? s.chars[s.pos] : '\0'

function _math_skip_spaces!(s::_MathSetter)
	while s.pos <= length(s.chars) && isspace(s.chars[s.pos])
		s.pos += 1
	end
	return nothing
end

# The command at the read position (its backslash) without the backslash:
# letters, or one other character.
function _math_command_name!(s::_MathSetter)
	start = s.pos + 1
	stop = start
	while stop <= length(s.chars) && _mathtext_isletter(s.chars[stop])
		stop += 1
	end
	stop == start && (stop = min(start + 1, length(s.chars) + 1))
	s.pos = stop
	return String(s.chars[start:(stop - 1)])
end

function _math_peek_command(s::_MathSetter)
	_math_peek(s) == '\\' || return ""
	start = s.pos
	name = _math_command_name!(s)
	s.pos = start
	return name
end

# The text of a `{…}` group (or one character), unread by the parser.
function _math_name!(s::_MathSetter)
	_math_skip_spaces!(s)
	c = _math_peek(s)
	c == '\0' && return ""
	s.pos += 1
	c == '{' || return string(c)
	start = s.pos
	depth = 1
	while s.pos <= length(s.chars)
		c = s.chars[s.pos]
		c == '\\' ? (s.pos += 1) : c == '{' ? (depth += 1) : c == '}' ? (depth -= 1) : nothing
		s.pos += 1
		depth == 0 && return String(s.chars[start:(s.pos - 2)])
	end
	return String(s.chars[start:end])
end

# The text of an optional `[…]` argument, or `nothing`.
function _math_option!(s::_MathSetter)
	_math_skip_spaces!(s)
	_math_peek(s) == '[' || return nothing
	start = s.pos + 1
	depth = 0
	for i in start:length(s.chars)
		c = s.chars[i]
		c == '{' ? (depth += 1) : c == '}' ? (depth -= 1) : nothing
		if c == ']' && depth == 0
			s.pos = i + 1
			return String(s.chars[start:(i - 1)])
		end
	end
	return nothing
end

# A delimiter after `\left`, `\big` and the like, as its key in the font.
function _math_delimiter_name!(s::_MathSetter)
	_math_skip_spaces!(s)
	c = _math_peek(s)
	name = c == '\\' ? _math_command_name!(s) : (s.pos += 1; string(c))
	name == "|" && c == '\\' && (name = "Vert")
	return get(_MATH_DELIMITERS, name, '(')
end

# A TeX length in em; an unreadable one counts as nothing.
function _math_length(s::_MathSetter, spec::AbstractString)
	m = match(r"^\s*([-+]?[0-9]*\.?[0-9]+)\s*(em|ex|pt|pc|mu|px|in|cm|mm)?", spec)
	m === nothing && return 0.0
	value = parse(Float64, m.captures[1])
	unit = something(m.captures[2], "em")
	# (MathJax counts 10 pt and 16 px to the em)
	factor = unit == "ex" ? s.font.x_height : unit == "mu" ? 1 / 18 : unit == "pt" ? 0.1 : unit == "pc" ? 1.2 :
			 unit == "px" ? 1 / 16 : unit == "in" ? 7.2 : unit == "cm" ? 7.2 / 2.54 : unit == "mm" ? 7.2 / 25.4 : 1.0
	return factor * value
end

# ── Styles ───────────────────────────────────────────────────────────────────

# Size of the style `level`: MathJax shrinks every script by 1/√2, to 0.4 em at least.
_math_scale(level::Int) = level <= 1 ? 1.0 : max(2.0^((1 - level) / 2), 0.4)
_math_script(level::Int) = max(level, 1) + 1

# `action()` with the parser in another style; the box it returns is in em of
# the current one.
function _math_in_style(action, s::_MathSetter, level::Int; cramped::Bool = s.cramped)
	outer = (s.level, s.cramped)
	s.level, s.cramped = level, cramped
	box = action()
	s.level, s.cramped = outer
	return _math_scaled(box, _math_scale(level) / _math_scale(s.level))
end

# One argument: a group, a command with its arguments or one character.
function _math_argument!(s::_MathSetter; level::Int = s.level, cramped::Bool = s.cramped)
	return _math_in_style(s, level; cramped = cramped) do
		_math_skip_spaces!(s)
		_math_peek(s) in ('}', '&', '\0') ? _MATH_NOTHING : _math_atom!(s)
	end
end

# ── Rows ─────────────────────────────────────────────────────────────────────

# The atoms up to `stop` (consumed; '\0' is the end of the text) or up to a
# `&`, `\\`, `\end`, `\right` or unmatched `}` (left for the caller), side by
# side. `led`: an empty atom comes first (the right column of `aligned`, whose
# relation sign is spaced as between two formulas).
function _math_row!(s::_MathSetter, stop::Char; led::Bool = false)
	boxes = led ? [_MATH_NOTHING] : _MathBox[]
	alphabet = s.alphabet
	while true
		_math_skip_spaces!(s)
		c = _math_peek(s)
		if c == stop
			s.pos += 1
			break
		elseif c in ('\0', '&', '}')
			break
		elseif c == '\\'
			start = s.pos
			name = _math_command_name!(s)
			if name in ("\\", "cr", "end", "right")
				s.pos = start
				break
			elseif haskey(_MATH_ALPHABET_SWITCHES, name)
				s.alphabet = _MATH_ALPHABET_SWITCHES[name]
				continue
			elseif haskey(_MATH_SIZES, name)
				push!(boxes, _math_scaled(_math_row!(s, stop), _MATH_SIZES[name]))
				break
			elseif haskey(_MATH_STYLES, name)
				push!(boxes, _math_in_style(() -> _math_row!(s, stop), s, _MATH_STYLES[name]))
				break
			elseif name in ("over", "atop", "choose")
				# (the numerator was read before the fraction was known)
				numerator = _math_scaled(_math_joined(s, boxes), s.level == 0 ? 1.0 : _math_scale(_math_script(s.level)) / _math_scale(s.level))
				denominator = _math_in_style(() -> _math_row!(s, stop), s, s.level == 0 ? 1 : _math_script(s.level); cramped = true)
				boxes = [_math_fraction(s, numerator, denominator, name == "over", name == "choose")]
				break
			end
			s.pos = start
		end
		push!(boxes, _math_scripts!(s, c in ('^', '_', '\'') ? _MATH_NOTHING : _math_atom!(s)))
	end
	s.alphabet = alphabet
	return _math_joined(s, boxes)
end

# Boxes side by side with TeX's spaces between them. One box alone keeps what
# scripts need to know about it.
function _math_joined(s::_MathSetter, boxes::Vector{_MathBox})
	isempty(boxes) && return _MATH_NOTHING
	length(boxes) == 1 && return _math_with(only(boxes); class = _MATH_ORD, limits = 0)
	w, h, d = 0.0, -Inf, -Inf
	previous = _MATH_SPACE        # class of the last atom
	for (i, box) in enumerate(boxes)
		class = box.class
		w += box.w
		h, d = max(h, box.h), max(d, box.d)
		class == _MATH_SPACE && continue
		# A binary sign without an operand on either side is an ordinary symbol.
		if class == _MATH_BIN
			next = findnext(b -> b.class != _MATH_SPACE, boxes, i + 1)
			if previous in (_MATH_SPACE, _MATH_OP, _MATH_BIN, _MATH_REL, _MATH_OPEN, _MATH_PUNCT) ||
			   next === nothing || boxes[next].class in (_MATH_REL, _MATH_CLOSE, _MATH_PUNCT)
				class = _MATH_ORD
			end
		end
		if previous != _MATH_SPACE
			space = _MATH_SPACING[previous + 1][class + 1]
			(space < 0 || s.level <= 1) && (w += abs(space) / 18)
		end
		previous = class
	end
	return _MathBox(max(w, 0.0), h, d)
end

# `base` with the primes, scripts and `\limits` that follow it.
function _math_scripts!(s::_MathSetter, base::_MathBox)
	primes = 0
	limits = base.limits == 2 || (base.limits == 1 && s.level == 0)
	below = above = nothing
	while true
		_math_skip_spaces!(s)
		c = _math_peek(s)
		if c == '\'' && above === nothing
			s.pos += 1
			primes += 1
		elseif c == '^' && above === nothing
			s.pos += 1
			above = _math_argument!(s; level = _math_script(s.level))
		elseif c == '_' && below === nothing
			s.pos += 1
			below = _math_argument!(s; level = _math_script(s.level), cramped = true)
		elseif c == '\\' && (name = _math_peek_command(s); name in ("limits", "nolimits"))
			_math_command_name!(s)
			limits = name == "limits"
		else
			break
		end
	end
	if primes > 0
		x = _math_scale(_math_script(s.level)) / _math_scale(s.level)
		one, two = s.font.primes
		sign = s.font.symbols["prime"]
		mark = _MathBox(x * (primes == 1 ? one : two + (primes - 2) * (two - one)), x * sign.h, x * sign.d)
		above = above === nothing ? mark : _MathBox(mark.w + above.w, max(mark.h, above.h), max(mark.d, above.d))
	end
	below === nothing && above === nothing && return base
	return limits ? _math_limits(s.font, base, below, above) : _math_with_scripts(s, base, below, above)
end

function _math_with_scripts(s::_MathSetter, base::_MathBox, below, above)
	f = s.font
	x = _math_scale(_math_script(s.level)) / _math_scale(s.level)
	left = base.w - base.ic + _MATH_BEFORE_SCRIPT
	slant = base.ic > 0 ? 1.05 * base.ic + 0.05 : 0.0
	up = above === nothing ? 0.0 :
		max(base.glyph == 1 ? 0.0 : base.h - 0.386x, s.cramped ? 0.289 : s.level == 0 ? 0.413 : 0.363, above.d + f.x_height / 4)
	down = below === nothing ? 0.0 :
		max(base.glyph == 1 ? 0.0 : base.d + 0.05x, above === nothing ? max(0.15, below.h - 0.8 * f.x_height) : 0.247)
	w, h, d = base.w, base.h, base.d
	if above !== nothing && below !== nothing
		gap = (up - above.d) - (below.h - down)
		if gap < 3 * f.rule
			down += 3 * f.rule - gap
			lift = 0.8 * f.x_height - (up - above.d)
			if lift > 0
				up += lift
				down -= lift
			end
		end
	end
	if above !== nothing
		w = max(w, left + slant + above.w)
		h, d = max(h, up + above.h), max(d, above.d - up)
	end
	if below !== nothing
		w = max(w, left + (base.glyph > 0 ? 0.0 : slant) + below.w)
		h, d = max(h, below.h - down), max(d, down + below.d)
	end
	return _MathBox(w + _MATH_SCRIPT_SPACE, h, d; class = base.class)
end

# `base` with one part centred below it and one above it.
function _math_limits(f::_MathFont, base::_MathBox, below, above; class = base.class)
	h, d = base.h, base.d
	shift = 0.75 * base.ic
	parts = [(base.w, 0.0)]
	gap = base.accented ? f.accent_gap : 0.0
	if above !== nothing
		h += max(0.111, 0.2 - max(0.0, above.d)) - gap + above.d + above.h + _MATH_LIMIT_PADDING
		push!(parts, (above.w, shift))
	end
	if below !== nothing
		d += max(0.167, 0.6 - below.h) - gap + below.h + below.d + _MATH_LIMIT_PADDING
		push!(parts, (below.w, -shift))
	end
	left = minimum(offset - w / 2 for (w, offset) in parts)
	right = maximum(offset + w / 2 for (w, offset) in parts)
	return _MathBox(right - left, h, d; class = class)
end

# ── Atoms ────────────────────────────────────────────────────────────────────

# The atom at the read position without its scripts.
function _math_atom!(s::_MathSetter)
	c = _math_peek(s)
	if c == '\\'
		return _math_command!(s, _math_command_name!(s))
	end
	s.pos += 1
	c == '{' && return _math_row!(s, '}')
	c == '~' && return _MathBox(s.font.text[1][' '], 0.0, 0.0; class = _MATH_SPACE)
	if isdigit(c)
		# A number is one atom, as MathJax reads it.
		box = _math_char(s, c)
		while isdigit(_math_peek(s)) || (_math_peek(s) == '.' && s.pos < length(s.chars) && isdigit(s.chars[s.pos + 1]))
			digit = _math_char(s, s.chars[s.pos])
			box = _MathBox(box.w + digit.w, max(box.h, digit.h), max(box.d, digit.d))
			s.pos += 1
		end
		return box
	elseif s.alphabet in (:math, :boldsymbol) || !_mathtext_isletter(c)
		return _math_char(s, c)
	end
	# In the other alphabets a word is one atom, too.
	box = _math_char(s, c)
	while _mathtext_isletter(_math_peek(s))
		letter = _math_char(s, s.chars[s.pos])
		box = _MathBox(box.w - box.ic + letter.w, max(box.h, letter.h), max(box.d, letter.d); ic = letter.ic)
		s.pos += 1
	end
	return box
end

function _math_char(s::_MathSetter, c::Char)
	box = get(s.font.letters[s.alphabet], c, nothing)
	box === nothing || return box
	box = get(s.font.chars, c, nothing)
	box === nothing || return box
	return _MathBox(_math_foreign_char(s, c, false), 0.75, 0.2; glyph = 1)
end

# Width of a character the math font does not have: the browser draws it at the
# label's size, in the label's font or its default one.
_math_foreign_char(s::_MathSetter, c::Char, bold::Bool) =
	_text_family_advance(s.family === nothing ? _TEXT_FAMILY_TIMES : s.family, c, bold) / s.k

function _math_command!(s::_MathSetter, name::String)
	f = s.font
	if haskey(_MATH_SPACES, name)
		return _MathBox(_MATH_SPACES[name] / 18, 0.0, 0.0; class = _MATH_SPACE)
	elseif name == " "
		return _MathBox(f.text[1][' '], 0.0, 0.0; class = _MATH_SPACE)
	elseif s.level == 0 && haskey(f.display, name)
		return f.display[name]
	elseif haskey(f.symbols, name)
		box = f.symbols[name]
		return s.alphabet === :boldsymbol && haskey(f.bold_greek, name) ? _MathBox(f.bold_greek[name], box.h, box.d; glyph = 1) : box
	elseif haskey(_MATH_TEXT_STYLES, name)
		box = _math_text!(s, _MATH_TEXT_STYLES[name]...)
		return name == "fbox" ? _math_padded(box) : box
	elseif haskey(_MATH_ALPHABETS, name)
		return _math_in_alphabet(() -> _math_argument!(s), s, _MATH_ALPHABETS[name])
	elseif haskey(_MATH_CLASS_COMMANDS, name)
		class = _MATH_CLASS_COMMANDS[name]
		return _math_with(_math_argument!(s); class = class, limits = class == _MATH_OP ? 1 : 0)
	elseif name in ("operatorname", "DeclareMathOperator")
		star = _math_peek(s) == '*'
		star && (s.pos += 1)
		return _math_with(_math_in_alphabet(() -> _math_argument!(s), s, :mathrm); class = _MATH_OP, glyph = 0, limits = star ? 1 : 0)
	elseif haskey(f.accents, name)
		return _math_accent(f, name, _math_argument!(s; cramped = true))
	elseif haskey(_MATH_FRACTIONS, name)
		style, rule, fenced = _MATH_FRACTIONS[name]
		return _math_in_style(() -> _math_fraction!(s, rule, fenced), s, something(style, s.level))
	elseif name == "genfrac"
		return _math_genfrac!(s)
	elseif name == "sqrt"
		return _math_root!(s)
	elseif name == "left"
		return _math_fenced!(s)
	elseif name == "middle"
		push!(s.middles, _math_delimiter_name!(s))
		return _MathBox(0.0, 0.0, 0.0; class = _MATH_SPACE)
	elseif haskey(_MATH_BIG_DELIMITERS, name)
		total, class = _MATH_BIG_DELIMITERS[name]
		return _math_delimiter(f, _math_delimiter_name!(s), total, total, class)
	elseif name == "begin"
		return _math_environment!(s)
	elseif name == "substack"
		_math_skip_spaces!(s)
		_math_peek(s) == '{' && (s.pos += 1)
		return _math_in_style(() -> _math_table!(s, _MATH_TABLES["subarray"], '}'), s, 2)
	elseif name in ("overset", "stackrel", "stackbin", "underset", "overunderset")
		return _math_stacked!(s, name)
	elseif startswith(name, "x") && (occursin("arrow", name) || name in ("xmapsto", "xlongequal", "xtofrom"))
		return _math_long_arrow!(s)
	elseif name in ("boxed", "fbox", "cancel", "bcancel", "xcancel", "enclose", "framebox")
		name == "enclose" && (_math_name!(s); _math_option!(s))
		return _math_padded(_math_argument!(s))
	elseif name in ("phantom", "hphantom", "vphantom", "smash", "llap", "rlap", "mathllap", "mathrlap", "mathclap")
		part = name == "smash" ? something(_math_option!(s), "") : ""
		box = _math_argument!(s)
		return _MathBox(
			name in ("vphantom", "llap", "rlap", "mathllap", "mathrlap", "mathclap") ? 0.0 : box.w,
			name == "hphantom" || (name == "smash" && part != "b") ? 0.0 : box.h,
			name == "hphantom" || (name == "smash" && part != "t") ? 0.0 : box.d,
		)
	elseif name in ("color", "tag", "label", "ref", "eqref", "definecolor")
		_math_name!(s)
		return _MathBox(0.0, 0.0, 0.0; class = _MATH_SPACE)
	elseif name in _MATH_NAMED
		_math_option!(s)
		name == "bbox" || _math_name!(s)
		box = _math_argument!(s)
		return name == "colorbox" ? _math_padded(box) : box
	elseif name == "fcolorbox"
		_math_name!(s)
		_math_name!(s)
		return _math_padded(_math_argument!(s))
	elseif name in ("kern", "mkern", "hskip", "mskip", "hspace", "mspace", "Space", "rule", "Rule")
		return _math_kern!(s, name)
	elseif name in ("raise", "lower")
		_math_dimension!(s)
		return _math_argument!(s)
	elseif name in ("unicode", "U", "char")
		return _math_unicode!(s, name)
	elseif name == "not"
		sign = _math_argument!(s)
		return _MathBox(sign.w, max(sign.h, 0.73), max(sign.d, 0.23); class = sign.class, glyph = 1)
	elseif name in ("pmod", "pod")
		inner = _math_argument!(s)
		label = name == "pmod" ? sum(c -> f.letters[:mathrm][c].w, "mod") + 6 / 18 : 0.0
		return _MathBox((s.level == 0 ? 1.0 : 8 / 18) + 2 * f.chars['('].w + label + inner.w, max(inner.h, 0.75), max(inner.d, 0.25))
	elseif name in ("bra", "ket", "braket", "Bra", "Ket", "Braket")
		inner = _math_argument!(s)
		return _MathBox(inner.w + 2 * f.symbols["langle"].w, max(inner.h, 0.75), max(inner.d, 0.25))
	elseif name in _MATH_INVISIBLE || haskey(_MATH_SIZES, name) || haskey(_MATH_STYLES, name) || haskey(_MATH_ALPHABET_SWITCHES, name)
		return _MathBox(0.0, 0.0, 0.0; class = _MATH_SPACE)
	end
	# MathJax prints the name of an undefined command.
	isempty(name) && return _MATH_NOTHING
	return _math_text_box(s, collect("\\" * name), false, false)
end

function _math_in_alphabet(action, s::_MathSetter, alphabet::Symbol)
	outer = s.alphabet
	s.alphabet = alphabet
	box = action()
	s.alphabet = outer
	return box
end

_math_padded(b::_MathBox) = _MathBox(b.w + 2 * _MATH_BOX_PADDING, b.h + _MATH_BOX_PADDING, b.d + _MATH_BOX_PADDING)

# `base` under an accent, line, brace or arrow. The font tells what it adds to
# a narrow letter, a wide letter and a longer base, and its least width.
function _math_accent(f::_MathFont, name::String, base::_MathBox)
	narrow, wide, long, w = f.accents[name]
	added = base.w <= 0.65 ? narrow : base.w <= 1 ? wide : long
	stretched = get(f.stretched, name, nothing)
	if stretched !== nothing
		widths, heights = stretched
		i = something(findfirst(>=(max(0.901 * base.w, base.w - 0.3)), widths), length(heights))
		added = heights[i]
		w = i > length(widths) ? base.w : widths[i]
	end
	w = max(base.w, w)
	labelled = endswith(name, "brace") || endswith(name, "paren")
	kept = (class = max(base.class, _MATH_ORD), ic = base.ic, glyph = stretched === nothing ? base.glyph : 0, limits = labelled ? 2 : 0, accented = labelled)
	startswith(name, "under") && return _MathBox(w, base.h, base.d + added; kept...)
	return _MathBox(w, max(base.h, f.x_height) + added, base.d; kept...)
end

# ── Fractions and roots ──────────────────────────────────────────────────────

function _math_fraction!(s::_MathSetter, rule::Bool, fenced::Bool)
	level = s.level == 0 ? 1 : _math_script(s.level)
	numerator = _math_argument!(s; level = level)
	denominator = _math_argument!(s; level = level, cramped = true)
	return _math_fraction(s, numerator, denominator, rule, fenced)
end

function _math_fraction(s::_MathSetter, numerator::_MathBox, denominator::_MathBox, rule::Bool, fenced::Bool)
	display = s.level == 0
	w = max(numerator.w, denominator.w)
	if rule
		half = (display ? 3.5 : 1.5) * _MATH_FRACTION_RULE
		h = _MATH_AXIS + half + max(numerator.d, (display ? 0.676 : 0.394) - _MATH_AXIS - half) + numerator.h
		d = half - _MATH_AXIS + max(denominator.h, (display ? 0.686 : 0.345) + _MATH_AXIS - half) + denominator.d
		return _MathBox(w + 0.2 + 2 * _MATH_NULL_DELIMITER, h, d)
	end
	up, down = display ? (0.676, 0.686) : (0.444, 0.345)
	gap = up - numerator.d - (denominator.h - down)
	extra = max(0.0, (display ? 7 : 3) * s.font.rule - gap) / 2
	h, d = up + extra + numerator.h, down + extra + denominator.d
	fenced || return _MathBox(w + 2 * _MATH_NULL_DELIMITER, h, d)
	total = first(_MATH_BIG_DELIMITERS[display ? "bigg" : "big"])
	fence = _math_delimiter(s.font, '(', total, total, _MATH_OPEN)
	return _MathBox(w + 2 * fence.w, max(h, fence.h), max(d, fence.d))
end

# `\genfrac{(}{)}{0pt}{1}{a}{b}`
function _math_genfrac!(s::_MathSetter)
	left, right, thickness, style = _math_name!(s), _math_name!(s), _math_name!(s), _math_name!(s)
	level = something(tryparse(Int, strip(style)), s.level)
	rule = isempty(strip(thickness)) || _math_length(s, thickness) > 0
	return _math_in_style(() -> _math_fraction!(s, rule, !isempty(strip(left * right))), s, level)
end

function _math_root!(s::_MathSetter)
	f = s.font
	option = _math_option!(s)
	index = option === nothing ? nothing :
			_math_scaled(_math_box(option, f, s.family, s.k, false; bold = s.bold), _math_scale(max(s.level, 1) + 2) / _math_scale(s.level))
	base = _math_argument!(s; cramped = true)
	clearance = s.level == 0 ? f.x_height : f.rule
	needed = base.h + base.d + f.rule + f.surd_gap + clearance / 4
	total, width = _math_delimiter_size(f, '√', needed)
	gap = total > needed ? (total - (needed - f.rule - f.surd_gap - clearance / 2)) / 2 : f.surd_gap + clearance / 4
	top = base.h + gap + f.rule
	w, h = width + f.surd_overhang + base.w, top + f.surd_gap
	if index !== nothing
		w += max(0.0, index.w - 0.6 * width)
		h = max(h, top - 0.45 * total + max(0.0, index.d) + index.h)
	end
	return _MathBox(w, h, max(base.d, total - top))
end

# ── Delimiters ───────────────────────────────────────────────────────────────

# Total height and width of the delimiter `c` that covers `size`: the first of
# its glyphs that is large enough, or one put together from pieces.
function _math_delimiter_size(f::_MathFont, c::Char, size::Float64, stretched::Float64 = size)
	sizes, width = f.delimiters[c]
	for (total, w) in sizes
		total >= size && return (total, w)
	end
	return width > 0 ? (stretched, width) : last(sizes)
end

function _math_delimiter(f::_MathFont, c::Char, size::Float64, stretched::Float64, class::Int8)
	c == _MATH_NO_FENCE && return _MATH_NOTHING
	c == '.' && return _MathBox(_MATH_NULL_DELIMITER, 0.0, 0.0; class = class)
	total, w = _math_delimiter_size(f, c, size, stretched)
	return _MathBox(w, total / 2 + _MATH_AXIS, total / 2 - _MATH_AXIS; class = class)
end

# `inner` between delimiters that cover it (90 % of it, or all but 0.3 em).
function _math_fenced(f::_MathFont, left::Char, inner::_MathBox, right::Char, middles = ())
	extent = 2 * max(inner.h - _MATH_AXIS, inner.d + _MATH_AXIS)
	size = max(0.901 * extent, extent - 0.3)
	w, h, d = inner.w, inner.h, inner.d
	for c in (left, right, middles...)
		fence = _math_delimiter(f, c, size, extent, _MATH_ORD)
		w += fence.w
		h, d = max(h, fence.h), max(d, fence.d)
	end
	return _MathBox(w, h, d; class = _MATH_INNER)
end

function _math_fenced!(s::_MathSetter)
	left = _math_delimiter_name!(s)
	outer = s.middles
	s.middles = Char[]
	inner = _math_row!(s, '\0')
	right = '.'
	if _math_peek_command(s) == "right"
		_math_command_name!(s)
		right = _math_delimiter_name!(s)
	end
	box = _math_fenced(s.font, left, inner, right, s.middles)
	s.middles = outer
	return box
end

# ── Stacks and tables ────────────────────────────────────────────────────────

function _math_stacked!(s::_MathSetter, name::String)
	script = _math_script(s.level)
	below = name in ("underset", "overunderset") ? nothing : _MATH_NOTHING
	above = name == "underset" ? nothing : _math_argument!(s; level = script)
	below = name in ("underset", "overunderset") ? _math_argument!(s; level = script) : nothing
	base = _math_argument!(s)
	class = name == "stackrel" ? _MATH_REL : name == "stackbin" ? _MATH_BIN : base.class
	return _math_limits(s.font, base, below, above; class = class)
end

# An arrow (or long equals sign) as wide as its label.
function _math_long_arrow!(s::_MathSetter)
	script = _math_script(s.level)
	option = _math_option!(s)
	x = _math_scale(script) / _math_scale(s.level)
	below = option === nothing ? nothing : _math_scaled(_math_box(option, s.font, s.family, s.k, false; bold = s.bold), x)
	above = _math_argument!(s; level = script)
	arrow = s.font.symbols["rightarrow"]
	w = max(arrow.w, above.w + x * 15 / 18, below === nothing ? 0.0 : below.w + x * 15 / 18)
	return _math_limits(s.font, _MathBox(w, arrow.h, arrow.d), below, above; class = _MATH_REL)
end

function _math_environment!(s::_MathSetter)
	name = String(strip(_math_name!(s)))
	table = get(_MATH_TABLES, name, nothing)
	if name in ("array", "darray", "subarray", "alignedat", "alignat", "alignat*")
		_math_option!(s)
		columns = _math_name!(s)
		# `@{}` at an end of the columns takes the space there away.
		bare = count(end_ -> end_(columns, "@{}"), (startswith, endswith))
	else
		bare = 0
	end
	table === nothing && (table = _MATH_TABLES["matrix"])
	name in ("smallmatrix", "subarray") && return _math_in_style(() -> _math_table!(s, table, '\0'), s, 2)
	return _math_table!(s, table, '\0'; bare = bare)
end

# The rows up to `\end{…}` (or `stop`), centred on the axis.
function _math_table!(s::_MathSetter, table::_MathTable, stop::Char; bare::Int = 0)
	columns = Float64[]
	heights = descent = 0.0              # (of all rows, of the last one)
	rows = 0
	level, alphabet = s.level, s.alphabet
	table.display && (s.level = 0)
	x = _math_scale(s.level) / _math_scale(level)
	while true
		h, d = table.struts ? (0.75, 0.25) : (0.0, 0.0)
		cells = 0
		blank = true
		while true
			cells += 1
			cell = _math_row!(s, '\0'; led = table.display && iseven(cells))
			blank &= cell == _MATH_NOTHING
			h, d = max(h, cell.h), max(d, cell.d)
			cells > length(columns) ? push!(columns, cell.w) : (columns[cells] = max(columns[cells], cell.w))
			_math_peek(s) == '&' || break
			s.pos += 1
		end
		name = _math_peek_command(s)
		again = name in ("\\", "cr")
		again && _math_command_name!(s)
		# (a line break after the last row starts no new one)
		if again || rows == 0 || !blank
			heights += h + d + (rows > 0 ? table.rows : 0.0)
			descent = d
			rows += 1
		end
		if again
			spacing = _math_option!(s)
			spacing === nothing || (heights += _math_length(s, spacing))
			continue
		elseif name == "end"
			_math_command_name!(s)
			_math_name!(s)
		elseif stop != '\0' && _math_peek(s) == stop
			s.pos += 1
		end
		break
	end
	s.level, s.alphabet = level, alphabet
	w = sum(columns) + sum(i -> table.columns[isodd(i) ? 1 : 2], 1:(length(columns) - 1); init = 0.0) + (2 - bare) * table.padding[1]
	total = heights + 2 * table.padding[2]
	depth = x * total / 2 - _MATH_AXIS
	box = _MathBox(x * w, x * total / 2 + _MATH_AXIS, depth; last = rows > 1 ? depth - x * (descent + table.padding[2]) : 0.0)
	table.left == _MATH_NO_FENCE && return box
	return _math_fenced(s.font, table.left, box, table.right)
end

# ── Text and spaces ──────────────────────────────────────────────────────────

# A length after `\kern` and the like: in braces or as it stands.
function _math_dimension!(s::_MathSetter)
	_math_skip_spaces!(s)
	_math_peek(s) == '{' && return _math_length(s, _math_name!(s))
	stop = min(length(s.chars), s.pos + 24)
	m = match(r"^\s*[-+]?[0-9]*\.?[0-9]+\s*(?:em|ex|pt|pc|mu|px|in|cm|mm)", String(s.chars[s.pos:stop]))
	m === nothing && return 0.0
	s.pos += length(m.match)
	return _math_length(s, m.match)
end

function _math_kern!(s::_MathSetter, name::String)
	name == "rule" && _math_option!(s)
	w = _math_dimension!(s)
	name in ("rule", "Rule", "Space") || return _MathBox(w, 0.0, 0.0; class = _MATH_SPACE)
	h = _math_dimension!(s)
	return _MathBox(w, h, name == "rule" ? 0.0 : _math_dimension!(s))
end

# The character `\unicode{x41}`, `\U{41}` or `\char65` stands for.
function _math_codepoint!(s::_MathSetter, name::String)
	name == "unicode" && _math_option!(s)
	spec = if name == "char"
		_math_skip_spaces!(s)
		start = s.pos
		while isxdigit(_math_peek(s)) || (s.pos == start && _math_peek(s) in ('"', '\''))
			s.pos += 1
		end
		String(s.chars[start:(s.pos - 1)])
	else
		strip(_math_name!(s))
	end
	hexadecimal = name == "U" || startswith(spec, r"[xX\"]")
	code = tryparse(UInt32, name == "U" ? spec : lstrip(spec, ['x', 'X', '"']); base = hexadecimal ? 16 : 10)
	return code !== nothing && isvalid(Char, code) ? Char(code) : ' '
end

_math_unicode!(s::_MathSetter, name::String) = _math_text_box(s, [_math_codepoint!(s, name)], false, false)

# The box of a text run in one font.
function _math_text_box(s::_MathSetter, run::Vector{Char}, bold::Bool, italic::Bool)
	isempty(run) && return _MATH_NOTHING
	d = any(c -> c in "gjpqyQ,;()[]{}|/@\$", run) ? 0.22 : 0.0
	if s.family !== nothing
		box = _TextRunBox()
		foreach(c -> _text_run_add!(box, s.family, c, bold || s.bold, 1.0, italic), run)
		return _MathBox(_text_run_width(box) / s.k, 0.75, 0.2)
	end
	widths = s.font.text[bold ? 2 : italic ? 3 : 1]
	w = sum(c -> get(() -> _math_foreign_char(s, c, bold), widths, c), run)
	return _MathBox(w, 0.7, d)
end

# The argument of a text command, read as MathJax reads text: braces group,
# `\%` and its like stand for the character, `~` is a space, `%` starts a
# comment, quotes are typographic, `$…$` and `\(…\)` are math.
function _math_text!(s::_MathSetter, bold::Bool, italic::Bool)
	_math_skip_spaces!(s)
	parts = _MathBox[]
	run = Char[]
	depth = 0
	function flush_run()
		isempty(run) || push!(parts, _math_text_box(s, run, bold, italic))
		empty!(run)
		return nothing
	end
	while s.pos <= length(s.chars)
		c = s.chars[s.pos]
		if c == '\\'
			name = _math_command_name!(s)
			if name in ("%", "#", "&", "_", "{", "}", "\$", " ")
				push!(run, only(name))
			elseif name in ("unicode", "U", "char")
				push!(run, _math_codepoint!(s, name))
			else
				# (math, nested text, a space, an accent, a symbol)
				flush_run()
				push!(parts, name == "(" ? _math_in_text!(s, ")") : _math_command!(s, name))
			end
		elseif c == '%'
			s.pos = something(findnext(==('\n'), s.chars, s.pos), length(s.chars)) + 1
		else
			s.pos += 1
			if c == '$'
				flush_run()
				push!(parts, _math_in_text!(s, "\$"))
			elseif c == '{'
				depth += 1
			elseif c == '}'
				depth -= 1
			elseif isspace(c) || c == '~'
				(isempty(run) || run[end] != ' ' || c == '~') && push!(run, ' ')
			elseif c in ('\'', '`')
				double = _math_peek(s) == c
				double && (s.pos += 1)
				push!(run, c == '\'' ? (double ? '”' : '’') : (double ? '“' : '‘'))
			else
				push!(run, c)
			end
		end
		depth <= 0 && break
	end
	flush_run()
	isempty(parts) && return _MATH_NOTHING
	return _MathBox(sum(b -> b.w, parts), maximum(b -> b.h, parts), maximum(b -> b.d, parts))
end

# Math inside text up to `$` or `\)`.
function _math_in_text!(s::_MathSetter, close::String)
	start = s.pos
	while s.pos <= length(s.chars)
		c = s.chars[s.pos]
		if c == '\\'
			name = _math_command_name!(s)
			close == name && return _math_box(String(s.chars[start:(s.pos - 3)]), s.font, s.family, s.k, false; bold = s.bold)
			continue
		end
		s.pos += 1
		string(c) == close && return _math_box(String(s.chars[start:(s.pos - 2)]), s.font, s.family, s.k, false; bold = s.bold)
	end
	return _MATH_NOTHING
end
