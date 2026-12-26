# Changelog

## 2.2.0 (2026-12-26)

### Math in labels

- Labels are typeset by MathJax 4.1.3 instead of MathJax 2.7.9. It is downloaded
  once, with the first math label, so windows and exports with math then work
  offline. Exported HTML files still load it from a CDN.
- Every alphabet has its own letters in every math font. `\mathit{...}` was
  upright and several script, bold and sans-serif letters were missing or wrong,
  because the glyph tables of the MathJax 2 fonts are incomplete.
- Text and math of one label have the same size, and a label with math stands on
  the same line, at the same distance from the axis, as a plain one. Tall math
  (fractions, sums, matrices, several lines) gets the room it needs.
- Text beside math prints as typed: `%`, `&`, `#`, `<`, quotes and backslashes no
  longer need TeX escapes.
- TeX that MathJax cannot read, an unknown macro included, is drawn as its
  source, and the export warns with the label and the reason. A window opens
  with the source, too, when MathJax itself cannot be loaded.
- Colorbars and axes accept math tick labels, fractions included, and the point
  labels of `plot_scatter(...; text = ...)` are typeset.
- Labels that cannot be typeset (3-D axes, bars, heatmap cells, slices, Sankey
  nodes, shapes) keep more of their meaning as Unicode: variables are italic,
  `\frac{a+b}{c}` is (a+b)/c, and accents and bold letters are right.
- Labels are typeset while plotly.js draws the figure, not afterwards. Math
  legends had moved the axes after the data was drawn.
- A macro defined in one label (`\renewcommand`, `\def`) holds for its own figure
  only. It had changed every later figure of the session.
- A fraction written without MathJax keeps its grouping: `$\frac{1}{2}mv^2$` is
  (1/2)mv² and no longer 1/2mv².
- The lines of a legend entry with math begin below each other.

### Layout

- The margins are solved with the rules plotly.js uses, for the titles, tick
  labels, legends and colorbars as they are drawn. Date labels, two-line labels,
  bold and italic text and the numbers of the journal fonts are counted at their
  real size. Labels no longer run off the page or into each other in cases where
  the old estimate was too small.
- `figsize!`, `xrange!`, `set_template!` and the other updaters settle panel
  sizes, colorbars, legends, panel labels and insets as if the figure had been
  built that way. On a crowded page the line breaks of titles and legends, and a
  few px of margin, can still depend on the order of the calls.
- An image has the layout of the figure in the window. Wrapped titles had
  widened the margins of the image only, which moved its plots by up to 10 px.
- Axis titles, panel titles, `row_titles` and the titles of colorbars are wrapped
  when they are longer than their side, with math and markup as well.
- Panel labels, titles, legends and insets of an equal-aspect cell stand at the
  plot that is drawn, not at an estimate of it.
- `shared_yaxes` and `shared_xaxes` line up the plots of a row or column that
  holds an equal-aspect field.
- `shared_colorbar!` works with filled contours and beside panels that do not use
  the bar, and places its title at any side.
- An `:outside_bottom` legend of a figure and a `caption!` keep clear of the axis
  titles and of a horizontal colorbar.
- An axis title without tick labels ("Intensity (arb. units)") stays on the page.
- `secondary_xaxis!` keeps the padding of the primary axis; the first and last
  markers were cut in half. It also works above an equal-aspect field.
- `yticks!(...; offset = :auto)` takes only as many ticks as fit, and the "×10⁶"
  keeps clear of panel labels and of a long axis title.
- An automatic legend moves when `xrange!` or `yrange!` changes the view, and it
  lists named curves only. It also keeps off a curve drawn over a heatmap,
  contour or image, off a `vline!` or `hline!` beyond the data, and off the data
  of an image saved at another size (`savefig(fig, file; width, height)`). It goes
  beside the plot when a new range leaves it no free place inside.
- The automatic legend also keeps off histograms, stacked areas, funnels, waterfalls,
  candlesticks and 2-D meshes. It had stayed at the top right of such figures.
- `copy` and `deepcopy` of a figure keep the place that `set_legend!` gave its legend.
- The tick labels of a short horizontal colorbar stay level where they fit, also with
  powers of ten. They had stood upright in the title of the next panel.
- The x labels of small equal-aspect fields are level when the page has room for it,
  and turned ones no longer touch the titles below them.
- A short linear x axis has as many numbers as fit side by side; plotly turns them by
  30° or 90° instead. `nticks` and ticks of your own stay as they are.
- The last x label of a cell keeps clear of the y title of a tall cell beside it.
- The "page too small" warning also covers panels that are crowded by their
  neighbours, and it names a size that is large enough.

### Fixes

- Histograms counted in Julia keep samples on the last automatic bin edge.
  Decimal bins also keep their boundaries when the data have a large offset.
  A 2-D histogram with a log axis skips incomplete and out-of-domain pairs
  before choosing either axis's bins.
- Zoomed tile maps ignore both coordinates of a point when either one is missing.
- `movetraces!(fig, 3, 1)` moves the two traces to the end in the order given.
- Bars with an explicit `base` stay out of the stack when the layout measures
  the data. The layout measures each stack once per axis for outside labels
  and skips building rectangles for a single series of ordinary sorted bars.
- `savefig` reports an incomplete write to a stream. PNG density updates and
  TIFF conversion check the PNG header, data chunks and checksums.
- The title of a shared colorbar has the size of the other titles. It was 1.2
  times too large in the journal styles. A math colorbar title matches a plain
  one in the default style as well, and `set_fonts!(fig; colorbar = ...)` sets it.
- `title!(sf, text; row, col)` draws a panel title in the size of the
  `subplot_titles`. It was smaller than the axis titles in the default style. A
  title that replaces another keeps its font.
- `column_titles` have a line of their own. They were printed over the panel
  titles and legends of the top row.
- Pies, Sankey diagrams, parallel coordinates and the other charts without axes
  get the same care in a grid as axes do: room for their titles, their legends
  and what they draw outside their area, such as the labels of small slices.
- The legend of a pie, a funnel area or a map stands beside or below the chart. It
  had covered part of the chart, and on a tile map in a journal style its markers
  could be taken for data. The legend of a ternary plot stands beside the top of the
  triangle, or outside where it does not fit there.
- An `:outside_bottom` legend of a polar or ternary plot stands below its labels, and
  a ternary plot in a journal style fills the page better.
- A legend stands clear of the bar that `colorbar!` gives coloured map points, and the
  bars of two such traces stand beside each other.
- Hovering an empty cell of a heatmap or contour with `colornorm = :log` shows nothing.
  It showed the value 0.00.
- An `:outside_right` legend of a 3-D scene or a map no longer lies on the
  colorbar.
- An export warns about locations of a map that plotly.js does not know (names,
  ISO codes and GeoJSON ids). They were left out without a word.
- The nodes of a `plot_sankey` diagram without names have the colours of the other
  charts; they were black. Links to nodes beyond the names raise a warning: the
  indices start at 0.
- PNG, JPEG and TIFF images of noisy lines and areas with very many points are
  drawn fast. The time had grown with the square of the number of points: 200 000
  random values took 12 s and now take 0.6 s.
- The axis titles of a figure without tick labels stay on the page. In the journal
  styles the outer edge of their letters was cut off.
- `plot_candlestick` and `plot_ohlc` leave out plotly's range slider, which lay on
  the subplot below and pushed the x title off a small page.
  `update_xaxes!(fig; rangeslider_visible = true)` shows it.
- The labels of a 3-D scene seen almost straight along an axis stand beside the box.
  They could lie on the data. The title of the axis that points at the viewer is
  hidden together with its tick labels until the view changes.
- The texts of bars with error bars stand in the middle of the bar, or beyond the
  end of the error bar with `textposition = "outside"`. The two were drawn on top
  of each other.
- The value axis of a `plot_funnel` with an `xlabel` has no numbers unless ticks are
  given. They counted from the middle of the bars: a stage of 1200 ended at 600.
- Images show every entry of a long legend. plotly.js cuts a legend at the
  height of its plot and adds a scroll bar, which an image does not have.
- A cell whose traces are hidden and shown again keeps its legend. The legend
  had moved to a neighbouring cell.
- Exports warn when the page is too small for the legends, titles and labels
  around the plots, and say how much higher it must be.
- The end labels of a colorbar are always drawn. Under the narrow margins of the
  journal styles the "1" of a bar from 0 to 1 was missing.
- Bars added beside overlaid histograms, and a further histogram in such a
  subplot, are drawn; they were missing. Overlaid histograms in subplots with a
  shared x axis stand on their bins, at full width.
- Automatic text in heatmap cells keeps its size when it has superscripts or
  bold parts.
- Figures with a colorbar beside a legend use up to 10 px more of the page for
  the plot.
- `update_xaxes!`, `relayout!` and the other layout updaters keep titles and
  room settled when they act on a window. A window also gives back the room of a
  title, an axis, an outside legend or outside pie labels that are removed.
- The first Cartesian trace added to a window no longer erases its polar, ternary, Smith
  or map panels.
- `set_legend!(fig; ncols = 2)` leaves the legend of a pie as it is, as documented.
- `relayout!(fig; title = "...")` keeps the font, the position and the room of the
  title. In the journal styles the text was cut at the top of the page.
- An axis label emptied with `xlabel!(fig, "")` leaves no blank line.
- `movetraces!` puts the colorbars in the new order in a window as well, and a window
  whose axes become equal shows the plot at the place it has in the file.
- A `yaxis_range` written together with a new `yaxis_type` is always in the units of
  the new type.
- A script that ends with windows open always returns. In rare cases Julia had waited
  for itself without end.
- A figure shown twice in a notebook is drawn twice.
- `react!` and `purge!` on a window accept a `Layout` built from a `Dict`.
- An open window always shows its Julia figure. It had kept an old axis range,
  figure size, tick list or math title after some `relayout!` calls, and
  `extendtraces!` failed on long traces after an axis range had been set.
- A page that crashes is reported at once, its window is closed, and the next
  export works. The session had waited for the dead page without end.
- EPS files of `scattergl`, `splom`, `scatterpolargl` and parallel coordinates
  show the chart. They were black.
- EPS files keep the top right corner of the figure; a white box covered it.
- PDF and EPS files show every entry of a long legend.
- EPS files keep a tile map inside its panel, at the size it has in the other formats.
- Parallel coordinates in PDF and EPS files have no magenta mark at the foot of the
  axes.
- Tick labels that a window turned by 90° for lack of room turn back when there is
  room, so a window shows the labels of the export.
- A Sankey diagram is exported in its final state, not in the middle of its
  opening animation. Its links stay visible with `background = :transparent`.
- An annotation keeps its data value when its axis becomes logarithmic or linear.
  A value of 100 had moved to 10¹⁰⁰.
- `plot_polygons` with `values` draws the polygons in the order given. They were
  drawn in the order of their colours, so a background could hide what lay on it.
- Polygons of one colour no longer cut holes into each other when their vertices
  run in opposite directions.
- `plot_tripcolor(...; shading = :gouraud)` fills exactly the mesh. A mesh more
  than 267 times longer than wide was drawn as one flat strip outside itself.
  With `equalar = false` the image has `resolution` pixels along both sides.
- The arrow heads of `plot_quiver3d(...; style = :arrow)` are round for any axis
  units. On axes of different units they had blown up the shortest axis.
- The z axis of a small 3-D figure is numbered when its labels fit above each
  other; it could show a single "0". The numbers of two axes keep a small distance
  at their common corner.
- `plot_surface(...; edges = true)` accepts uniform `Float32` grids.
- Histograms with explicit `bins`, or on a log axis, that are added in separate
  calls stand side by side as the bar mode asks for. The second one had hidden
  the first. Their axis has the same space at both ends.
- A figure with `equalar = true` and nothing to draw keeps its axes.
- Exported streamlines are continuous behind their arrow heads.
- `annotate!` with an arrow draws the arrow head, in the colour of the text, and
  the error bars of bar charts are black in the journal styles; they were navy.
- A heatmap reaches its frame on all sides; a white hairline was visible at some
  sizes.
- `plot_vlines` and `plot_hlines` leave room at both ends of the axis, so the
  outer lines do not lie on the frame.
- Charts such as `plot_waterfall`, `plot_funnel` and `plot_ohlc` have no legend
  "trace 0", "trace 1" for series without names.
- `plot_image(...; equalar = false)` fills the plot. A later map call replaces the
  settings of an old `layout.mapbox`.
- The numbers of a bullet gauge stay on the page, and those of an angular gauge
  keep clear of the title.
- An empty string in a vector of colours stands for the default colour in pie, sunburst,
  treemap and funnel area charts, and is an `ArgumentError` in the others; it was drawn black.
- The labels of the first axis of `plot_parcoords` and the texts beside a pie stay on
  the page.
- The automatic legend of a figure that is made smaller and then larger again returns to
  its place inside the axes.
- The "×10⁶" above a y axis stands clear of the numbers of an x axis on top, where
  "×10⁻⁵" and "0" read as "×10⁻⁵0", and stays on the page on the right. Beside a panel
  label it no longer takes a second row of room.
- `axis_off!` also removes the "×10⁶" text and the lines of `spines!`.
- Frame lines, reference lines, error bars and arrows in the default colour follow
  `set_template!` to a dark ground. `with_style(:ieee; template = "plotly_dark")` has
  light text; it was black on black.
- `plot_histogram(x; bins = [0, 10, 20])` throws an `ArgumentError`: `bins` is
  (start, stop, width). Three bin edges had been drawn as one bar.
- The end of a long 3-D axis title is no longer cut at the edge of the scene.
- Log axes of `Float32` data are numbered up to both ends.
- All numbers of a log axis with less than two decades have the size of the other
  tick labels and stand in one row. plotly.js draws the digits at 0.75 and the
  "10" at 1.25 times that size, lower than the digits. Where all digits do not
  fit, the axis is labelled at 1, 2 and 5 of every decade, not at one number.
- `xticks!`/`yticks!` with `offset = :auto` take the power of ten out of the labels
  from 10⁴ and 10⁻⁴ on, where plotly.js writes it at every tick (before: 10⁶, 10⁻⁵).
- The radial labels of a small polar panel no longer touch the "0°" label.
- The legend of a grid cell stays with its cell, with its title, font and place, when
  traces are deleted, moved or inserted. It had moved to another cell.
- Inserting a trace in one cell no longer moves the legends of the others.
- A scale change of one grid cell (`yscale = "log"`, `update_yaxes!(...; row, col)`)
  converts the one-sided limits and the annotations of that cell. A limit of 2000 had
  become 10²⁰⁰⁰, an annotation at 100 had moved to 10¹⁰⁰.
- A one-sided limit given as a keyword (`yrange = (1, nothing)`) counts all data of a
  grid cell and its equal aspect, as `yrange!` does.
- With `shared_xaxes = "all"` the lowest panel of every column has x tick labels, also
  above an empty cell; likewise the first panel of every row with `shared_yaxes = "all"`.
- Panels of a row with the same axis title break it into the same lines.
- The colours of a horizontal colour bar with its title in front fill the frame.
  They stuck out of it, or left a part of it empty.
- The last tick label of an axis is no longer cut at the page edge when the room
  for it changes the tick step.
- `plot_scattermap` and `plot_densitymap` with a `zoom` and no centre show the
  middle of their points, not the sea at 0°, 0°, also in a grid cell.
- The labels of small pie slices no longer lie on the title of a small figure.
- Images of parallel coordinates show every line. From 10 000 lines on, the later
  ones were missing.
- The `timeout` of `savefig` also ends a drawing that keeps the page busy, and the
  next export works.
- `yrange = (0, 3)` keeps an image, or a heatmap with `origin = :upper`, the right
  way up in a grid cell and in an inset, as in a single figure.
- A new scale (`update_yaxes!(fig; type = "log")`, `yscale = "log"`) converts the
  range and the one-sided limits in place. A range up to 3000 had become 10³⁰⁰⁰.
- `xticks!` and `yticks!` with `minor` or `format` on a log axis no longer freeze
  the automatic decades. After a change to a linear axis more than 1000 labels were
  drawn, after `yrange!` sometimes none.
- `dash` takes matplotlib's `"-"`, `"--"`, `":"` and `"-."` in every function.
- `plot_sankey` with flows that are all 0 throws an `ArgumentError`, and
  `plot_surface` says when `Z` looks transposed.
- `axis_equal!` and an explicit `equalar = true` throw an `ArgumentError` on axes of
  different types, such as a logarithmic and a linear one, where they had no effect.
- Autoscale and a double click in a window show all of an equal-aspect figure again.
  They emptied a quiver plot, and cut off half of a heatmap with arrows or markers.
- In a notebook, the labels, legends and insets of an equal-aspect plot stand at it on
  a wide page too. Such a figure keeps its own size there and does not fill the page.
- Every plot function accepts arrays whose indices do not start at 1. Heatmaps,
  contours and meshes had failed with a `BoundsError`.

### Dependencies

- plotly.js 4.4.0 instead of 2.35.2, PlotlyBase 0.11, ColorSchemes 3.32,
  Colors 0.13.4, JSON 1.4 or later.
- Smith charts (`scattersmith` traces, new in PlotlyBase 0.11) can be added to a
  grid cell made with `Spec(kind = "smith")`.
- plotly.js 4 has no Mapbox maps, `heatmapgl` or `pointcloud`. The `*mapbox`
  functions, `Spec(kind = "mapbox")` and `update_mapboxes!` still work and draw
  MapLibre maps; figures that hold the other two are drawn as `heatmap` and
  `scattergl`. Titles written as plain strings (`Layout(title = "T")`), the old
  flat title attributes (`titlefont`, `titleside`) and country spellings that
  plotly.js 4 dropped ("Korea, Rep.", "Czech Rep.") are still understood, in
  animation frames, buttons, slider steps and templates too.

### Changed behaviour

- The math fonts are `"Latin-Modern"` (default) and `"TeX"`, both drawn with New
  Computer Modern, `"STIX-Web"` (STIX Two Math) and `"Asana-Math"`.
  `"Gyre-Termes"`, `"Gyre-Pagella"` and `"Neo-Euler"`, which MathJax 4 lacks or draws
  wrongly, are replaced by STIX, Asana and the default font, with a warning.
- The plot functions and mutators store a title given as a string as
  `title = attr(text = "T")`, the only form plotly.js 4 reads, and
  `fig.layout[:title_text]` returns the string. A string in your own
  `Layout(title = "T")` or `relayout!` call is converted when the figure is drawn.
- TeX size switches have LaTeX's sizes: `\large` is 1.095 and `\Large` 1.2 times
  the normal size (1.2 and 1.44 before).
- The second y axis of a grid cell (`Spec(secondary_y = true)`) draws no grid
  lines, as in a single figure. They ran between the lines of the first axis;
  `update_yaxes!(sf; row, col, secondary_y = true, showgrid = true)` shows them.
- A legend placed beside the axes starts level with their top (it started 3 %
  lower). Give an `inset` or a position to move it.
- Geographic maps without `scope` are zoomed to their data, as plotly.js 4 does
  it. Pass `scope = "world"` for the whole world. A map with a `scope` shows all
  of it.
- `trace = attr(...)` of the map functions refuses the attributes plotly.js 4
  dropped (`transforms`, `stream` and the names ending in `src`).

## 2.1.0 (2026-12-15)

### Fields and shared colour scales

- Contours and meshes can share a colour axis with heatmaps and fields in
  other subplot cells. Shared logarithmic scales label the full data range.
  Rectilinear heatmaps and Gouraud meshes can share the automatic count range
  of a 2D histogram. For a contour, polygon fill or binned vector field,
  supply `crange` when sharing an automatically binned histogram. These
  colours are assigned when the figure is constructed.
- Streamline spacing follows the occupancy grid on coarse field grids, and the
  integration step suits any grid. Speed
  colours use the nodal range, and integration stops at gaps near a grid edge.
  Scene fitting uses visible traces and preserves the aspect mode and camera
  direction when the view changes.

### Layout and updates

- Keep Cartesian data aligned with its axes when a typeset legend changes
  the margins after layout; curves had been drawn up to 17 px off their axes.
  Static exports check the final alignment. Desktop windows and saved HTML repeat the
  alignment after redraws and resizes.
- Account for font family, adjacent tick labels and rotation when placing
  axis titles, bottom colourbars and subplot labels. Logarithmic tick labels
  respect shared axes, one-sided limits and explicit formatting.
- Typed and string-keyed dictionaries work in whole-figure and per-cell
  updates. Explicit 3D ranges take effect after autoranging. Symbolic and
  string log-axis settings give the same ranges and annotation positions.
  One-sided 3D date and category limits use the visible data.
- Preserve a merged legend entry when its listed trace is deleted, respect
  hidden entries and inherit the active style when creating a subplot grid.
  Large grids reuse shared-axis calculations and trace style defaults.

### Rendering and export

- Preserve transparency and narrow colour intervals in PDF and EPS
  colourbars, including gradients whose opacity varies. Encode TIFF strips
  directly into the output buffer to reduce temporary memory for RGB and RGBA.
- Render rational data as numbers, accept colour names and `Colorant`
  backgrounds consistently, and preserve literal dollar signs in SVG labels
  (such tick labels had made every export of the figure time out).
  Plot windows load MathJax on demand and can retry a failed load.
- Per-cell `update_mapboxes!` merges into `bounds` and `center`, so setting
  one bound keeps the other three.
- Other fixes: window measurements and `toggle_devtools` pair each reply with
  its request; print exports remove their Ghostscript scratch files; stems keep
  their colour on dark templates; default legends suit date axes and wide
  legends; colourbar tick thinning settles and short bars keep their labels;
  equal-aspect insets, secondary-y offset labels and parcoords and gauge
  margins get the room they need; user settings such as `dtick` with minor
  ticks, `autorangeoptions.include` and title standoff are kept; `<br>` inside
  math breaks the line; decade ticks are removed when a log axis turns linear.

### Changed behaviour

- Input that was drawn wrongly or ignored now raises an `ArgumentError`:
  figure sizes below 10 px in the constructors, font sizes below 1 px, `show`,
  `inset` and `secondary_y` in SubplotFigure cell updates, `add_hrect!` and
  `add_vrect!` bound vectors of different lengths, a `Bool` count in
  `colormap_colors`, an export `background` that CSS does not know (such as
  `"hsv(...)"`), Sankey, parcoords and indicator traces added to figures of
  another kind, and colours sampled in Julia on an automatically ranged 2D
  histogram colour axis without `crange` (contours, polygon fills, quiver
  arrows, streamlines and `shared_colorbar!` carriers). A per-cell `fontsize`
  is ignored with a warning because the setting applies to the whole figure.
- Exports raise an error instead of writing a figure whose subplot data still
  misses its axes.
- `relayout!`, `restyle!`, `update!` and `react!` on a window settle the
  figure as the PlotlySupply mutators do, so they can raise the layout
  engine's errors, and `react!(sp, data, layout)` commits a settled copy of
  the data and layout, not the caller's objects.
- A window whose figure may contain math waits for MathJax and fails to open
  when MathJax does not load within `timeout_s`; exports warn when they draw
  math as TeX source.
- Each package-owned Electron application uses its own temporary profile,
  deleted at exit, so Julia sessions no longer share its disk and GPU caches.
- Automatic 90-degree category labels that would run off the page are drawn
  at an intermediate angle with a narrower plot area, in windows, saved HTML
  and exports.

## 2.0.1 (2026-12-02)

- Use the requested content dimensions for Electron windows across platforms.
- Refit field geometry and shared colorbars when a subplot grid is resized.
  Keep legend ownership local to each plot and commit it with renderer changes.
- Preserve finite mesh averages, streamline speeds and KDE values at extreme
  scales. Validate histogram grids, ternary compositions, filled-area gaps
  and MapLibre update keys before mutating figures.
- Size bars in the effective axis units for date and twin axes, including
  axes established by an earlier typed date trace.
- Resolve aliased export destinations before writing files, validate raster
  DPI before rendering, and bound Ghostscript cleanup. Return and write
  prepared export bytes directly.
- Validate merged map layouts once per transaction.

## 2.0.0 (2026-12-02)

2.0 turns PlotlySupply into a toolkit for scientific and publication figures:
journal presets with exact column widths, fonts in points and embedded fonts,
TIFF/PDF/EPS export at exact sizes, tight field plots, automatic layout
for colorbars, legends and titles, and a faster first figure. The release
keeps every name exported by 1.9.4. See "Migrating from 1.x" for before and
after examples of breaking changes.

It includes the fixes of 1.9.4 (listed at the end).

### What is new in 2.0

- **Journal presets and physical sizes.** `with_style(:ieee)` (also `:aps`,
  `:nature`, `:elsevier`, `:springer`, `:aip`) sets the journal's fonts in
  points, line widths, ticks, a colour-blind- and greyscale-safe cycle and the
  column width; `figsize!(fig, :nature; columns = 2)` and `journal_width` give
  exact sizes. A figure carries its style.
- **A layout engine.** The figure allocates space for colorbars, outside
  legends, titles, panel labels and wrapped axis titles. Legends can use a
  free corner or move outside the plot. Fields fit their axes, and `figsize!`
  recomputes the layout.
- **Fields and overlays.** Heatmaps, images, contours, `pcolormesh`, triangle
  meshes and polygons with shared colorbars, quiver and streamlines on a field,
  equal-aspect panels, annotated heatmaps and deformed meshes.
- **Annotations and schematics.** `annotate!` in data, axes, paper and figure
  coordinates, shapes and arrows, `slope_guide!`, reference lines and bands.
- **3-D that fits its cell.** Scenes are framed to fill their cell, with
  compact tick and axis-title offsets, equal across a row of scenes.
- **Export for publishers.** PDF and EPS at exact page sizes with embedded
  TrueType fonts, SVG, PNG, JPEG and TIFF with the resolution recorded,
  deterministic files, several files from one render, HTML and JSON.
- **Statistics and more chart types.** Violin, box, ECDF, KDE, bands, stems,
  grouped and stacked bars, maps, polar and ternary plots.
- **A gallery** of 44 scripts that each produce one figure from synthetic
  data (see [Gallery](https://jake-w-liu.github.io/PlotlySupply.jl/dev/gallery/)).
- **Fast.** The first figure of a session takes about a third of a second
  instead of 15 seconds, and constructors keep your arrays instead of copying
  them.
- **Migration.** Colour scales follow matplotlib's orientation, ranges on log
  axes are data values, and a few defaults changed; "Migrating from 1.x" lists
  each change with before and after code.

### Breaking changes

Colours

- Named colour scales follow matplotlib's orientation, in every function that
  takes a `colorscale`, including 3-D, hierarchy and map plots. **`"Greys"`,
  `"Blues"`, `"Greens"`, `"YlGnBu"`, `"YlOrRd"` and `"RdBu"` run the other way
  round than in 1.x** (plotly.js's `"Greys"` was black to white, now it is
  white to black; `"RdBu"` ran blue to red, now red to blue). Use the name with
  `_r` (`"Greys_r"`, `"RdBu_r"`) for the 1.x direction. Traces store the
  resolved colour stops instead of the name. Unknown names raise an
  `ArgumentError` (1.x fell back to `"RdBu"`).

Axes and ranges

- Ranges on logarithmic axes are data values in `xrange!`, `yrange!` and the
  `xrange`/`yrange` keywords of constructors and mutators (1.x: exponents).
- `[0, 0]`, `(0, 0)` and `nothing` restore automatic ranging.
- Explicit ranges are written with `autorange = false`.
- Equal bounds, `Bool` bounds and strings on numeric axes raise an
  `ArgumentError`. One-sided limits `(lo, nothing)` and `(nothing, hi)` are
  accepted (see "Added").
- The automatic sentinels keep a reversed axis reversed.
- On shared subplot axes, a range applies to the whole shared group.
- Mutators change only the primary axes.
- `grid = nothing` (the mutator default) keeps the grid.
- `tick0` is no longer written.
- Logarithmic axes label ticks as powers of ten.
- A full range with bounds that are neither numbers nor dates on an
  automatically typed axis (`yrange = ("a", "b")`) raises an `ArgumentError`.
- Axis titles that would run off the figure are wrapped between words by the
  layout engine, with a bare `<br>` at each break it writes (your own `<br>`
  stay as you wrote them; `xlabel!(...; wrap = false)` keeps one line).
- Changing an axis scale converts an explicit range.

Labels and titles

- Labels go through `mathtext`: text and `$...$` math mix in one label, and an
  odd number of unescaped `$` raises an `ArgumentError`
  (`set_default_mathtext!(false)` turns this off).
- Titles are stored as `title.text`, and empty titles are not written.
- `annotate!` takes data values on logarithmic axes.

Legends

- Traces without a name are hidden from the legend.
- Outside legend positions are anchored to the figure edge, and top and
  bottom legends are horizontal.
- `set_legend!(fig)` keeps the current placement.
- `set_legend!` merges duplicate entries (`dedupe = true`).
- `subplot_legends!` keywords lost their `legend_` prefix (old names are
  deprecated).
- The default legend of line plots moves to the first free corner or edge
  (the matplotlib "best" placement; never the centre automatically) and goes
  outside the plot (right, or below a narrow plot) when none is free.
- Legend boxes follow the template.
- Cell legends of a `SubplotFigure` at the default `:topright` move to the
  first free position when traces are appended, below the cell when none is
  free and its entries fit in one row (`set_legend!(sf; position = :topright)`
  restores the 1.x corner); a legend placed by you stays.

Subplots

- `subplots(...; sync = false)` writes no figure title. The window title is
  the `window_title` keyword.
- `subplots` writes no figure size by default (`width = 0`, `height = 0`:
  automatic); 1.x wrote 960 x 720 px into the layout. Pass `width`/`height`
  for that size.
- `update_xaxes!` and the other `update_*!` functions with `row`/`col` change
  only that cell.
- Colorbars sit next to their cell.
- Only an explicit `barmode` applies to the whole figure.
- Cells give up room for colorbars, outside legends, panel titles and labels
  (their plot area shrinks, never a neighbour's); bottom colorbars sit below
  the tick labels; a vertical colorbar is at least three tick-label lines
  tall. Domains you set are kept.
- On shared axes a call on any cell acts on the whole group (type, ticks,
  tick font, range); a title set on a hidden-label cell goes to the labelled
  one; styling-only calls never move a title.
- Grid titles (`subplot_titles`, `column_titles`, `row_titles`, `x_title`,
  `y_title`) go through mathtext, are named annotations and follow the style's
  title size.
- Whole-figure verbs (`relayout!`, `restyle!`, `update!`, ...) reject cell
  keywords; `add_hline!` and the other `add_*` helpers reject `show`,
  `secondary_y`, `inset`, `xref`, `yref` on a `Plot` and take `row`/`col` on a
  `SubplotFigure`.
- Arguments are validated.
- `to_image` on a `sync = false` grid raises an `ArgumentError`.
- `subplot_legends!(sf; row, col)` raises an `ArgumentError` (1.x: a
  `MethodError`); the `update_*!` functions on a
  `Plot` or `SyncPlot` raise an `ArgumentError` for `row`, `col`, `secondary_y`,
  `inset` and `show` (they wrote them into the layout).

Plot functions

- `plot_stem` draws two traces per series.
- `plot_area(...; stack = true)` stacks a single series.
- `plot_bar(y; orientation = "h")` puts positions on the y axis.
- The series of one `plot_histogram` call share bins and are overlaid.
  Histograms on log axes are counted in Julia and drawn as bars.
- Box and violin series are grouped only when their positions collide.
- Field functions require `U[ix, iy]`; a transposed matrix raises an
  `ArgumentError`.
- `Bool` matrices are drawn as 0/1, and complex data raises an
  `ArgumentError`.
- `plot_quiver` separates arrows with `null`, anchors equal aspect on the y
  axis and hides unnamed arrows from the legend. `plot_quiver!` and
  `plot_image!` apply equal aspect by default.
- `plot_bar` with one series: a `color` vector with one entry per bar sets
  each bar (1.x used the first entry only).
- Axes that carry a field fit it exactly, also under `plot_quiver!` arrows
  (their anchor points count, not their length).
- 3-D colours with an alpha channel are drawn opaque, blended over the
  background.
- `plot_quiver3d` cones use `sizemode = "scaled"`: the largest cone is sized
  relative to the point spacing (a uniform rescaling of the field does not
  change the picture); each cone is still proportional to its vector's length.
- 3-D scenes get an explicit camera at a fitted distance, and tick labels and
  axis titles sit closer to the box (compact pads written to
  `layout.meta["plotlysupply:gl3d"]`, read by the patched plotly.js of the
  windows, exports and HTML files; a plain PlotlyBase display draws plotly's own
  pads and can clip labels). When the three axis titles cannot be kept apart
  they are drawn as annotations named
  `plotlysupply:scene3d:<scene>:title:<x|y|z>` (the scene's own title then
  holds a blank), one end tick at a corner shared by two axes is dropped, and
  scenes whose axes are under four ticks long (small figures) get explicit
  tick counts. A camera set before the first framing keeps plotly's own pads;
  a `distance` given to `view!` later moves only the camera.
- Scenes with explicit ranges use `aspectmode = "manual"`.
- `plot_scatter3d` and nested `mode = ""` series draw lines.
- `plot_indicator` shows only the number unless `reference` or
  `gauge_range` is given.
- `plot_sunburst` and `plot_treemap` require `ids` when labels repeat.
- `plot_funnel` uses the package's axis style.
- New polar plots put radial labels at 22.5° with at most 6 ticks.

Validation and errors

- Mismatched lengths, matrices, complex data, empty data and invalid
  keyword values raise an `ArgumentError` whose message starts with the
  function name.
- Unknown keywords in every function (constructors, mutators, 3-D, mesh and
  map functions) and `show` on mutators raise an `ArgumentError` instead of a
  `MethodError`.
- Map functions reject keywords that are not plotly.js attributes of the
  trace, reject empty data, and pass titles and legend names through
  `mathtext`. Raw plotly.js attributes go in `trace = attr(...)`; bare
  keywords such as `hovertemplate` raise an `ArgumentError`.
- `legend` of `plot_choropleth` and the density maps is the trace's legend
  name (with `showlegend = true`).

Styles and layout

- The default legend of a `Plot` goes outside the plot when no inside position
  is free, and quiver and streamline figures follow the same rule.
- A colorbar shows at least two tick labels, and `len` is never longer than the
  fitted plot box of an equal-aspect cell. Cells that share a coloraxis give up
  the same room.
- Layout-only `update_*` verbs on a `SyncPlot` (`update_xaxes!`, `update_yaxes!`,
  `update_polars!`, `update_geos!`, `update_mapboxes!`, `update_scenes!`,
  `update_ternaries!`, `update_annotations!`, `update_shapes!`, `update_images!`,
  `add_hline!`, `add_vline!`, `add_hrect!`, `add_vrect!`, `add_shape!`,
  `add_layout_image!`, `add_recession_bands!`) send `Plotly.relayout` with the
  changed leaves instead of `Plotly.react` of the whole figure; the model result
  is identical.
- Regular grids keep equal, aligned panels: in a grid of equal cells
  every panel has the same plot-area width and height, and the room a decoration
  needs is taken per column and row gap (the largest need along it) instead of
  from the neighbouring cell only; `column_widths`/`row_heights` ratios,
  narrowed domains, equal-aspect boxes, spanning cells and insets are exempt.
  1.x kept PlotlyBase's fixed domains, which give a decoration no room.
- Rows and columns of fixed-aspect cells are compressed (no bands of
  white between and around equal-aspect maps; the page shrinks to the content
  when its size is free); `subplots(...; compress = false)` keeps the
  slots.
- The style cycle restarts in every subplot cell (colour, dash and
  marker; the colour is written on the trace). 1.x grids that relied on
  figure-wide colours (cell 2 continuing the colours of cell 1) change; give
  `color` explicitly to keep them.
- Tick labels never use SI prefixes: every template sets
  `exponentformat = "power"` on Cartesian, colorbar, polar, ternary and scene
  axes ("2x10^-4", not "200μ"; "5x10^3", not "5k"). Ask for the old labels with
  `exponentformat = "SI"` (or `"B"`).

Export, windows and templates

- `savefig` uses the figure's `layout.width`/`layout.height` when no size is
  given (1.x: always 700 x 500 px).
- Exports use fixed element IDs and omit creation dates by default. WebGL
  antialiasing can vary between renders of 3-D scenes.
- PDF with `fonts = :auto`: text of a page with Type 3 fonts is outlined by
  Ghostscript (TrueType figures are unchanged).
- `.tif`/`.tiff` are a format; an unwritable destination raises an
  `ArgumentError` before rendering.
- HTML export embeds plotly.js (about 4.5 MB per file). HTML and JSON
  documents have un-panned 3-D cameras (they orbit the middle of the scene).
- `savefig` sends dense numeric arrays of 50 000 elements or more (`x`, `y`,
  `z`, `r`, `theta`, `lat`, `lon`) to the export window as plotly.js typed
  arrays; the picture is byte-identical and a 2000 x 2000 heatmap exports
  about twice as fast.
- `redraw!` rebuilds the page from the Julia figure.
- At exit, Julia waits for the Electron processes it started.
- Dark templates use light axis lines and ticks.
- `savefig` with an unsupported format, or with an invalid
  `PLOTLYSUPPLY_MATHJAX_SVG_FONT`, raises an `ArgumentError` (1.x:
  `ErrorException`). HTML export keeps the figure's `div` id, so the bytes are
  deterministic.
- Static exports (PDF, SVG, PNG, JPEG, and the new EPS and TIFF) draw every
  vertex of a line (`line.simplify = false`); windows and HTML keep plotly.js'
  simplification, and `simplify = true`/`false` on a scatter constructor sets
  it for a trace.
- Polar and ternary figures keep a margin of at least one tick-label height.
- An unknown legend position name raises an `ArgumentError` listing the valid
  names in every function that takes one (1.x warned and used `:topright`).
- `set_template!` replaces colours derived from the previous template.
- `get_default_template` may return a `Template`.
- `PLOTLYSUPPLY_MATHJAX_SVG_FONT` accepts only the MathJax 2.7 SVG fonts.

### Added

Plot types

- `plot_band`, `plot_segments`, `plot_vlines`, `plot_hlines`,
  `plot_complex`.
- `plot_ecdf`, `plot_kde`.
- `plot_matrix`, `plot_pcolormesh`, `plot_polygons`, `plot_tripcolor`,
  `plot_triplot`, `plot_tricontour`, `plot_streamlines`.
- `plot_wireframe`, `plot_segments3d`, `plot_polygons3d`.
- The `!` form of each of these.

Plot keywords

- Line plots: `markevery`, `marker_line_width`, open markers with
  `marker_color = "none"`, `line_shape`.
- Bars: `hatch`, `text`, `textposition`. Histograms: `bins`.
- Fields: `levels` (non-uniform levels draw one contour trace per level),
  `cmid`, `colornorm = :log`, `text`, `origin`, `tight`;
  `plot_image(interpolation = :bilinear)` (a smoothed PNG source).
  Fields fit their axes exactly and keep the colorbar as tall as the field
  under `equalar = true`.
  `plot_pcolormesh` keeps matplotlib's automatic aspect (`equalar = false`);
  pass `equalar = true` for a mesh that draws physical space.
- Contours: `showlabels` (labelled contour lines).
  Labels next to `NaN` or `missing` gaps of the field are drawn whole, on a
  drawn part of their line, and the line is broken under each label.
- 3-D: `view`, `edges`, `lighting`, `style = :arrow` for `plot_quiver3d`;
  `color` for a one-colour `plot_surface` (no colorbar); `plot_scatter3d`
  `marker_color` (a face colour with a 1.5 px outline in the series colour),
  `marker_line_color`, `marker_line_width`, `markevery`, hollow markers and
  the matplotlib marker codes.
- `plot_quiver`: `style = :triangle`, `pivot`, `scale = :uniform`, `headwidth`,
  `colorby` (with the colour and colorbar keywords), `edgecolor`, `edgewidth`,
  `opacity`.
- Bars: `barwidth`, per-bar `color`/`hatch` vectors, `bargap`/`bargroupgap`
  on subplots; `secondary_y` on `plot_bar!`, `plot_histogram!`, `plot_box!`,
  `plot_violin!`, `plot_histogram2d!`.
- Maps: `trace = attr(...)`; `colorscale` on scatter maps; `legend` on
  choropleth and density maps.
- Polar plots: `rlabel_angle`.
- `plot_scatterpolar(rrange = (nothing, b))` and `(a, nothing)` are one-sided
  radial limits; `trange` stays two-sided.

Axes and ticks

- One-sided limits: `xrange`, `yrange` and `zrange` (keywords and `xrange!`,
  `yrange!`, `zrange!`) take `(lo, nothing)` and `(nothing, hi)`.
- `spines!` keywords `bottom`, `top`, `left`, `right` (also over a data
  interval) and `ticks = :mirror | :primary | :none`; `xticks!(offset = ...)`
  and `direction = :none`; `inset!(coords = :data, fontsize = ...)`.
- Tick keywords (`xticks`, `yticks`, `xticklabels`, ...) on `plot_matrix`,
  `plot_pcolormesh`, `plot_polygons`, `plot_tripcolor`, `plot_triplot`,
  `plot_tricontour`, `plot_funnel`, `plot_waterfall`, `plot_candlestick`,
  `plot_ohlc`.
- `xticks!`, `yticks!` (values, labels, d3 formats, `subs`, minor ticks,
  `:decades`).
- `log_ticks`, `axis_equal!`, `axis_off!`, `grid!`, `spines!`.
- `zlabel!`, `zrange!`, `view!`, `scene!`.
- `secondary_xaxis!`.
- Date ranges in `xrange!`.

Subplots

- `inset!`, `remove_inset!`, `shared_colorbar!`, `colorbar!`,
  `panel_labels!`, `title!`.
- `height_ratios` and `width_ratios`.
- Per-cell `row`/`col`/`inset` in the axis helpers.
- `inset = k` in the mutators, including `plot_funnel!`, `plot_waterfall!`,
  `plot_candlestick!` and `plot_ohlc!` on a `SubplotFigure`.

Annotations and shapes

- `hline!`, `vline!`, `hspan!`, `vspan!`.
  On an autoranged axis the range includes a reference line with the data's
  padding, so a line at the edge of the data is not drawn on the frame.
  A line at a sticky edge of the data (the baseline of bars, a filled area's
  base) adds no padding beyond it, so `hline!(fig, 0)` on positive bars keeps
  the bars on the axis.
- `slope_guide!`, `slope_triangle!`.
- `circle!`, `ellipse!`, `rectangle!`, `polygon!`, `arc!`, `arrow!`.
- `legend_entry!`; `set_legend!(...; ncols = k)` (columns laid out as legend
  groups sized by their labels; a click toggles one entry).
- `annotate!` with `coords` (`:data`, `:axes`, `:paper`, `:figure`: fractions
  of the whole figure), `offset`, `anchor`, `background`, `fit`/`wrap` and
  `xytext`; the 3-D form `annotate!(fig, x, y, z, text)`.

Text and colours

- `mathtext`, `set_default_mathtext!`, `get_default_mathtext`, `set_fonts!`.
- `COLORMAPS`, `colormap`, `colormap_colors`, `discrete_colormap`,
  `lighten`.

Styles and export

- `PlotStyle`, `set_default_style!`, `get_default_style`, `with_style`,
  `register_style!`, with the built-in styles `:default` and `:publication`.
- Journal presets `:ieee`, `:aps`, `:nature`, `:elsevier`, `:springer`, `:aip`
  (fonts in points, 1 pt lines, journal ticks, Okabe-Ito colours, greyscale-safe
  `:dash_symbol` cycle, single-column width), `journal_width`, and
  `figsize!(fig, :ieee; columns = 2, aspect = 0.4)` (a taller figure than the
  journal's maximum is an error). Optica is not included: its widths could not
  be confirmed.
- A figure carries the style it was built under (`layout.meta.plotlysupply.style`,
  the fields that differ from `PlotStyle()`); mutators, the layout engine and
  `savefig` read it, not the active style. A `with_style(:x)` around a mutator
  does not restyle a figure built under another style; a figure built under
  `:default` that a mutator changes inside `with_style(:x)` adopts `:x` from
  then on. A figure without a size is laid out and exported at the size of
  the style it carries (a journal preset sets one), else 700 x 500 px; a
  figure that carries no style exports at 700 x 500 px also inside
  `with_style`.
- Under a preset (a style with a physical width) PNG and JPEG default to
  300 dpi like TIFF when neither `dpi` nor `scale` is given (`:default` and
  `:publication`: scale 1).
- `PlotStyle` fields `width`, `aspect`, `axis_linewidth`, `tick_length`,
  `mirror_ticks`, `errorbar_width`, `reference_linewidth`, `log_ticks`
  (`:decades` under `:publication` and the presets: a logarithmic axis that
  shows two decade ticks or more and has no tick setting of its own labels
  decades only) and `title_gap` (`:auto`: under a style with a width, every
  preset, the axis title sits 0.5 em of its font from the tick labels;
  `:default` and `:publication` keep plotly's placement). `PlotStyle(...)`
  given positional arguments takes `log_ticks` and `title_gap` last.
  `COLOR_CYCLES`
  (`:okabe_ito`, `:tol_bright`, `:tol_vibrant`, `:tol_muted`,
  `:tol_high_contrast`); greyscale-safe and uniform colormaps are tabulated in
  the `COLORMAPS` docstring; grey levels such as `"0.35"` are accepted as
  colours.
- `figsize!`, `tight_layout!`.
- `savefig` options:
  - EPS output (through Ghostscript; text outlined unless `fonts = :embed`,
    translucent colours blended over their background);
  - TIFF output (`.tif`/`.tiff`, LZW, resolution tags);
  - the `fonts` keyword (`:auto`, `:embed`, `:outline`) for PDF and EPS;
  - exact PDF/EPS page sizes in points;
  - physical `units`, `dpi`, `background`, `tight`, `deterministic` and
    `timeout`;
  - several files from one render.
- A precompile workload: the first figure of a session takes about a third
  of a second instead of 15 seconds (low machine load, `benchmark/RESULTS.md`);
  the one-time precompilation takes minutes longer and the package image grows
  by about 105 MB (about 5 MB to about 110 MB). Opt out with the
  `precompile_workload` preference. A benchmark suite lives in `benchmark/`.
- The test suite checks behaviour, one file per feature in `test/` (api,
  mutators, layout, text and legends, MathJax, axes and styles, colour, plot
  types, 3-D, maps, export, window lifecycle, docs). The gallery dry run in
  `test/docs.jl` runs only with `PLOTLYSUPPLY_TEST_GALLERY=1`, which CI sets.

### Fixed

Export

- HTML and JSON export no longer fails on `NaN` or `Inf` data (including every
  `plot_quiver` figure); the values are written as `null`.
- Text in titles and labels can no longer break out of the script of an
  exported HTML page.
- Exports no longer depend on the figure exported before them (stale
  colorbars and layout in PDF and subplot exports).
- `savefig` keeps the permissions of an overwritten file.
- `savefig` accepts a `timeout` for large figures.

Subplots

- Equal-aspect plots in cells other than (1, 1) are no longer tied to the
  first cell's y axis.
- Colorbars of different cells no longer stack at the figure edge.
- `xrange!`/`yrange!` work on shared axes.
- `shared_xaxes = "all"` hides the tick labels of the right cells.
- `update_xaxes!(sf; row, col)` no longer changes every cell.
- `subplots(...; per_subplot_legends = false)` honours the legend position
  and shows a single named trace.
- `annotate!`, `set_template!` and `set_legend!(sf; showlegend)` work on
  `sync = false` grids.
- `plot_surface!(sf; shared_coloraxis = true)` also binds surfaces that are
  already there.

Legends

- Unnamed traces, including the stems of `plot_stem`, no longer leave blank
  legend entries.
- Outside bottom and left legends no longer cover tick labels and axis
  titles.

Plot functions

- Transposed or wrongly sized field matrices are reported instead of being
  drawn wrongly, and the documentation examples build `U[ix, iy]`.
- Series collected in an untyped vector (`ys = []; push!(ys, v)`) are drawn
  as separate series.
- Mismatched `x`/`y` lengths are reported instead of points being dropped.
- `plot_bar(y; orientation = "h")` draws bars of length `y`.
- Overlaid histograms are translucent and share bins.
- Histograms on log axes are no longer empty.
- Boxes and violins stay centred on their labels.
- `plot_stem` builds two traces instead of one per point.
- `plot_image` keeps the alpha channel of RGBA data and rejects arrays it
  cannot show.
- `Bool` matrices draw as 0/1 instead of an empty plot.
- `plot_quiver3d` cone size no longer depends on the field's units.
- Invalid 3-D input is reported instead of dropping cones.
- `plot_isosurface` and `plot_volume` accept 3-D arrays.
- `plot_surface` accepts `perspective`.
- `plot_indicator` honours `reference` and `gauge_shape`, and rejects
  `gauge_range = 0:100`.
- `plot_sunburst`/`plot_treemap` no longer merge repeated labels silently.
- `plot_choropleth` with `geojson` draws its regions.
- Mapbox plots and mapbox subplot cells get a token-free style.
- `plot_scattergeo` and the mapbox functions check that per-point colours and
  sizes match the data length.

Labels, templates and windows

- `LaTeXString` and `SubString` labels are accepted.
- Titles can be changed with `relayout!(fig; title_x = ...)` and the other
  `title_*` attributes.
- Axis lines and ticks are visible on dark templates.
- Unknown colour scale names are reported instead of falling back to RdBu.
- `plot(trace; layout = ...)` keeps the layout.
- `subplots(...; sync = false)` no longer writes "PlotlySupply" as the figure
  title.

Layout

- The layout accounts for the space occupied by colorbars, outside legends,
  panel titles and panel labels. Fields fit their axes without a white border.
- The axis title of a shared-axis grid keeps its text when fonts are
  restyled.
- On an autoranged equal-aspect plot (`plot_complex`, `equalar = true`)
  `annotate!(...; coords = :axes)` and automatic inside legends use the drawn
  plot box in the bundled renderer.

### Removed

- No exported names were removed.
- The internal helper `_safe_tick0` was removed, and `tick0` is no longer
  written to axes.
- 1.x behaviour that 2.0 replaces is listed under "Breaking changes".

## 1.9.4 (2026-11-18)

Patch release on the 1.x line, included in 2.0.0.

- Math legend entries are sized to their text and no longer clipped
  (plotly.js is patched at load time to give math text groups an explicit font
  family and size); SVG output keeps its quotes.
- Asset hashing is linear on Julia 1.12 (it was quadratic).
