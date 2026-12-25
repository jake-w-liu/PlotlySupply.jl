# Writes src/sci/math_metrics.jl: the glyph metrics by which PlotlySupply sizes
# math labels before they are drawn (src/sci/mathbox.jl). Everything is read
# from MathJax itself, in the export window. Run it after MathJax or one of its
# fonts was updated in Artifacts.toml:
#
#     julia --project=. tools/math_metrics.jl

using PlotlySupply
const PS = PlotlySupply
const JSON = PS.PlotlyBase.JSON

const TARGET = joinpath(pkgdir(PlotlySupply), "src", "sci", "math_metrics.jl")
const LETTERS = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
const ALPHABETS = ("mathit", "mathrm", "mathbf", "boldsymbol", "mathcal", "mathscr", "mathbb", "mathfrak", "mathsf", "mathtt")
const MATH_CHARS = "!()*+,-./:;<=>?@[]|\"`"
const TEXT_CHARS = "!\"#\$%&'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_`abcdefghijklmnopqrstuvwxyz{|}~°±×÷µ·–—‘’“”…€£§©®™Å"
# MathJax's maps of commands that stand for one symbol; the function names and
# the symbols that are macros are listed one by one.
const SYMBOL_MAPS = ("lcGreek", "ucGreek", "mathchar0mi", "mathchar0mo", "mathchar7", "delimiter",
	"AMSsymbols-mathchar0mi", "AMSsymbols-mathchar0mo", "AMSsymbols-delimiter", "AMSmath-mathchar0mo", "AMSmath-delimiter")
const FUNCTIONS = split("""arcsin arccos arctan arg cos cosh cot coth csc deg det dim exp gcd hom inf ker lg lim liminf limsup ln log
	max min Pr sec sin sinh sup tan tanh injlim projlim varinjlim varprojlim varliminf varlimsup dots idotsint
	implies impliedby iff bmod TeX LaTeX""")
# Accents and lines, by what they are drawn on: one narrow letter, one wide
# letter and a word (some of them grow with the width).
const ACCENTS = split("""hat bar vec tilde dot ddot dddot ddddot check breve acute grave mathring widehat widetilde overline underline
	overbrace underbrace overparen underparen overrightarrow overleftarrow overleftrightarrow
	underrightarrow underleftarrow underleftrightarrow""")
const DELIMITERS = "([{|‖/⟨⌊⌈↑⇑√"
# Braces and arrows that stretch along their base come in a few widths, each
# of its own height, and are put together from pieces for a longer base.
const STRETCHED = ("overbrace" => '⏞', "underbrace" => '⏟', "overparen" => '⏜', "underparen" => '⏝',
	"overrightarrow" => '→', "overleftarrow" => '←', "overleftrightarrow" => '↔',
	"underrightarrow" => '→', "underleftarrow" => '←', "underleftrightarrow" => '↔')

const PROBE_JS = raw"""
(async function (settings, input) {
  const BS = String.fromCharCode(92);
  if (!await window.__plotlysupplyLoadMathJax(settings)) throw new Error("MathJax did not load");
  const doc = MathJax.startup.document, jax = doc.outputJax, tex = doc.inputJax[0], font = jax.font;
  jax.options.linebreaks.inline = false;   // a broken expression is drawn as several boxes
  // Runs `action` again after each font file it asks MathJax to load.
  const loading = function (action) { return MathJax._.mathjax.mathjax.handleRetriesFor(action); };
  function boxOf(source, display) {
    return loading(function () { return measure(source, !!display); })
      .catch(function (error) { throw new Error(source + ": " + error.message); });
  }
  function measure(source, display) {
    const item = new doc.options.MathItem(source, tex, display);
    item.setMetrics(16, 8, 1e5, 1);
    item.compile(doc);
    let node = item.root;
    while (node.childNodes && node.childNodes.length === 1 && !node.isToken) node = node.childNodes[0];
    const texClass = node.texClass;   // (a binary operator on its own becomes an ordinary symbol below)
    item.root.setTeXclass(null);
    jax.setDocument(doc);
    jax.math = item;
    jax.nodeMap = new Map();
    const outer = jax.factory.wrap(item.root), box = outer.getOuterBBox();
    let core = outer;
    while (core.childNodes && core.childNodes.length === 1 && core.childNodes[0].node) core = core.childNodes[0];
    const em = function (value) { return Math.round(1000 * value); };
    const text = node.isToken && typeof node.getText === "function" ? node.getText() : "";
    const result = {
      w: em(box.w), h: em(box.h), d: em(box.d), ic: em(core.getOuterBBox().ic || 0),
      class: typeof texClass === "number" ? texClass : 0,
      limits: !!(node.attributes && node.attributes.get("movablelimits")),
      text: text, error: item.root.toString().indexOf("merror") >= 0
    };
    jax.nodeMap = null;
    return result;
  }
  async function all(sources, display) {
    const boxes = [];
    for (const source of sources) boxes.push(await boxOf(source, display));
    return boxes;
  }
  const handlers = tex.parseOptions.handlers, names = [];
  for (const kind of ["macro", "delimiter"]) {
    for (const entry of handlers.get(kind)._configuration) {
      const map = entry.item, label = map._name || map.name;
      if (input.maps.indexOf(label) < 0) continue;
      for (const key of map.map.keys()) {
        // The delimiter maps list commands with their backslash, and characters.
        if (label.indexOf("delimiter") >= 0 && key[0] !== BS) continue;
        const name = key[0] === BS ? key.slice(1) : key;
        if (names.indexOf(name) < 0) names.push(name);
      }
    }
  }
  for (const name of input.functions) if (names.indexOf(name) < 0) names.push(name);
  const command = function (name) { return BS + name + " "; };
  const letters = Array.from(input.letters), text = input.text;
  const alphabets = {math: await all(letters)};
  for (const name of input.alphabets) alphabets[name] = await all(letters.map(function (c) { return BS + name + "{" + c + "}"; }));
  const runs = {};
  for (const name of ["text", "textbf", "textit"]) {
    runs[name] = await all(text.map(function (c) { return BS + name + "{" + c + "}"; }));
    runs[name + "space"] = (await boxOf(BS + name + "{a b}")).w - (await boxOf(BS + name + "{ab}")).w;
  }
  const bases = await all(["x", "E", "abcdef"]), accents = {};
  for (const name of input.accents) accents[name] = await all(["{x}", "{E}", "{abcdef}"].map(function (base) { return BS + name + base; }));
  const delimiters = {};
  for (const c of Array.from(input.delimiters)) {
    delimiters[c] = await loading(function () {
      const delimiter = font.getDelimiter(c.codePointAt(0)), code = delimiter.c || c.codePointAt(0);
      return {
        sizes: (delimiter.sizes || []).map(function (size, i) {
          const glyph = delimiter.schar ? delimiter.schar[Math.min(i, delimiter.schar.length - 1)] || code : code;
          return [Math.round(1000 * size), Math.round(1000 * font.getChar(font.getSizeVariant(code, i), glyph)[2])];
        }),
        stretch: delimiter.stretch && delimiter.HDW ? Math.round(1000 * delimiter.HDW[2]) : 0
      };
    });
  }
  const stretched = {};
  for (const [name, c] of Object.entries(input.stretched)) {
    const sizes = (font.getDelimiter(c.codePointAt(0)).sizes || []).map(function (size) { return Math.round(1000 * size); });
    const added = await all(sizes.concat(2 * sizes[sizes.length - 1]).map(function (w) { return BS + name + "{" + BS + "rule{" + w / 1000 + "em}{1em}}"; }));
    stretched[name] = {sizes: sizes, added: added.map(function (box) { return name.indexOf("under") === 0 ? box.d : box.h - 1000; })};
  }
  const greek = [];
  for (const entry of handlers.get("macro")._configuration)
    if (/^[lu]cGreek$/.test(entry.item._name)) greek.push(...entry.item.map.keys());
  const symbols = await all(names.map(command));
  return JSON.stringify({
    version: MathJax.version, params: font.params, alphabets: alphabets, runs: runs, bases: bases, accents: accents,
    delimiters: delimiters, stretched: stretched, greek: greek,
    bold: await all(greek.map(function (name) { return BS + "boldsymbol{" + BS + name + "}"; })), chars: await all(Array.from(input.chars)), names: names, symbols: symbols,
    display: await all(names.map(command), true), prime: (await boxOf("x'")).w, primes: (await boxOf("x''")).w,
    radical: (await boxOf(BS + "sqrt{x}")).w
  });
})
"""

function probe(font)
	set_default_mathtext!(; font = font)
	input = Dict("maps" => SYMBOL_MAPS, "functions" => FUNCTIONS, "letters" => LETTERS, "alphabets" => ALPHABETS, "text" => PS._mathtext_escape.(collect(TEXT_CHARS)),
		"accents" => ACCENTS, "delimiters" => DELIMITERS, "stretched" => Dict(STRETCHED), "chars" => MATH_CHARS)
	js = string(PROBE_JS, "(", PS._mathjax_local_settings_js(), ", ", PS._json_js(input), ")")
	data = JSON.parse(PS._with_export_window((ec, app, win, divid) -> PS._ec_run(ec, win, js)))
	failed = [name for (name, box) in zip(data["names"], data["symbols"]) if box["error"]]
	isempty(failed) || error("$(font): MathJax reports an error for ", join(failed, ", "))
	return data
end

# `values` as rows of an Int16 vector literal.
function ints(io, name, values; indent = "\t\t")
	print(io, indent, name, " = Int16[")
	line = 0
	for v in values
		text = string(v, ",")
		line + length(text) > 150 && (print(io, "\n", indent, "\t"); line = 0)
		print(io, text)
		line += length(text)
	end
	println(io, "],")
end

function write_font(io, font, data)
	em(x) = round(Int, 1000 * x)
	params = data["params"]
	field(boxes, key) = [box[key] for box in boxes]
	println(io, "\t", repr(font), " => (")
	println(io, "\t\tx_height = ", em(params["x_height"]), ", rule = ", em(params["rule_thickness"]), ", surd_gap = ", em(params["surd_height"]),
		", accent_gap = ", em(params["rule_thickness"] * params["separation_factor"]), ",")
	x = data["alphabets"]["math"][findfirst('x', LETTERS)]["w"]
	script = 1 / sqrt(2)
	# x' = x, the gap before a script (0.033 em), the prime at script size, the space after a script (0.05 em)
	primes = [round(Int, (data[key] - x - 83) / script) for key in ("prime", "primes")]
	root = first(first(data["delimiters"]["√"]["sizes"]))
	surd = data["radical"] - x - last(first(data["delimiters"]["√"]["sizes"]))
	println(io, "\t\tprime = ", primes[1], ", primes = ", primes[2], ", surd_overhang = ", surd, ",")
	println(io, "\t\tspace = (text = ", data["runs"]["textspace"], ", textbf = ", data["runs"]["textbfspace"], ", textit = ", data["runs"]["textitspace"], "),")
	for key in ("h", "d")
		ints(io, "letter_" * key, field(data["alphabets"]["math"], key))
	end
	println(io, "\t\tletter_ic = (")
	for name in ("math", ALPHABETS...)
		slanted = [(c, b["ic"]) for (c, b) in zip(LETTERS, data["alphabets"][name]) if b["ic"] != 0]
		println(io, "\t\t\t", name, " = Dict{Char, Int}(", join(("$(repr(c)) => $(ic)" for (c, ic) in slanted), ", "), "),")
	end
	println(io, "\t\t),")
	println(io, "\t\talphabets = (")
	for name in ("math", ALPHABETS...)
		ints(io, name, field(data["alphabets"][name], "w"); indent = "\t\t\t")
	end
	println(io, "\t\t),\n\t\ttext = (")
	for name in ("text", "textbf", "textit")
		ints(io, name, field(data["runs"][name], "w"); indent = "\t\t\t")
	end
	println(io, "\t\t),")
	for (name, boxes) in (("char", data["chars"]), ("symbol", data["symbols"])), key in ("w", "h", "d")
		ints(io, name * "_" * key, field(boxes, key))
	end
	corrected = [(n, b["ic"]) for (n, b) in zip(data["names"], data["symbols"]) if b["ic"] != 0]
	println(io, "\t\tsymbol_ic = Dict(", join(("$(repr(n)) => $(ic)" for (n, ic) in corrected), ", "), "),")
	println(io, "\t\tbold_greek = Dict(", join(("$(repr(n)) => $(b["w"])" for (n, b) in zip(data["greek"], data["bold"])), ", "), "),")
	grown = [(n, b) for (n, b, a) in zip(data["names"], data["display"], data["symbols"]) if (b["w"], b["h"], b["d"]) != (a["w"], a["h"], a["d"])]
	println(io, "\t\tdisplay = Dict(\n\t\t\t", join(("$(repr(n)) => ($(b["w"]), $(b["h"]), $(b["d"]), $(b["ic"]))" for (n, b) in grown), ", "), "),")
	# What an accent adds to the height (or a line below to the depth) of a narrow, a wide and a long base, and the least width of the whole.
	accents = map(ACCENTS) do name
		boxes = data["accents"][name]
		key = startswith(name, "under") ? "d" : "h"
		added = [b[key] - a[key] for (b, a) in zip(boxes, data["bases"])]
		"$(repr(String(name))) => ($(join(added, ", ")), $(boxes[1]["w"] > x ? boxes[1]["w"] : 0))"
	end
	println(io, "\t\taccents = Dict(\n\t\t\t", join(accents, ", "), "),")
	println(io, "\t\tstretched = Dict(", join(("$(repr(n)) => ($(repr(Int.(data["stretched"][n]["sizes"]))), $(repr(Int.(data["stretched"][n]["added"]))))" for (n, _) in STRETCHED), ", "), "),")
	println(io, "\t\tdelimiters = Dict(")
	for c in DELIMITERS
		entry = data["delimiters"][string(c)]
		sizes = join(("($(size[1]), $(size[2]))" for size in entry["sizes"]), ", ")
		println(io, "\t\t\t", repr(c), " => ([", sizes, "], ", entry["stretch"], "),")
	end
	println(io, "\t\t),\n\t),")
	return nothing
end

function main()
	fonts = unique(last, PS._MATHJAX_FONTS)
	data = [probe(first(font)) for font in fonts]
	names = data[1]["names"]
	all(d -> d["names"] == names, data) || error("the fonts define different commands")
	key(b) = (b["class"], b["limits"], b["text"])
	all(d -> key.(d["symbols"]) == key.(data[1]["symbols"]), data) || error("a command has different classes in different fonts")
	symbols = data[1]["symbols"]
	open(TARGET, "w") do io
		println(io, "# Glyph metrics of MathJax ", data[1]["version"], "'s fonts in thousandths of an em: widths (w), heights above (h)")
		println(io, "# and depths below (d) the baseline, italic corrections (ic).")
		println(io, "# Written by tools/math_metrics.jl; do not edit.\n")
		println(io, "const _MATH_LETTERS = ", repr(LETTERS))
		println(io, "const _MATH_CHARS = ", repr(MATH_CHARS))
		println(io, "const _MATH_TEXT_CHARS = ", repr(TEXT_CHARS))
		println(io, "# Commands that stand for one symbol, in the order of the `symbol_*` vectors.")
		print(io, "const _MATH_SYMBOLS = split(raw\"\"\"")
		line = 0
		for name in names
			line + length(name) > 150 && (println(io); line = 0)
			print(io, name, " ")
			line += length(name) + 1
		end
		println(io, "\"\"\")")
		println(io, "# Their TeX classes (0 ordinary, 1 operator, 2 binary, 3 relation, 4 opening, 5 closing, 6 punctuation, 7 inner).")
		println(io, "const _MATH_SYMBOL_CLASSES = ", repr(join(clamp(s["class"], 0, 7) for s in symbols)))
		println(io, "const _MATH_CHAR_CLASSES = ", repr(join(clamp(s["class"], 0, 7) for s in data[1]["chars"])))
		println(io, "# Operators whose scripts go above and below them in display style.")
		println(io, "const _MATH_LIMIT_OPERATORS = split(\"", join((n for (n, s) in zip(names, symbols) if s["limits"]), " "), "\")")
		println(io, "# The symbols that can also be typed as a character.")
		typed = [(only(s["text"]), n) for (n, s) in zip(names, symbols) if length(s["text"]) == 1 && !isascii(only(s["text"]))]
		println(io, "const _MATH_TYPED_SYMBOLS = Dict(", join(("$(repr(c)) => $(repr(n))" for (c, n) in unique(first, typed)), ", "), ")\n")
		println(io, "const _MATH_METRICS = Dict(")
		foreach((font, d) -> write_font(io, first(font), d), fonts, data)
		println(io, ")")
	end
	set_default_mathtext!()
	println("wrote ", TARGET, " (", filesize(TARGET), " bytes, ", length(names), " symbols)")
end

main()
