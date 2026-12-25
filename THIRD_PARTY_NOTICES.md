# Third-party notices

PlotlySupply downloads the files below as lazy Julia artifacts, the first time
they are needed. None of them is part of the package itself.

## Plotly.js

The official `plotly.js-dist-min` 4.4.0 distribution draws the figures of the
desktop windows, the image exports and the exported HTML files.

Plotly.js is copyright 2016–2024 Plotly Technologies Inc. and is licensed under
the MIT License. The complete upstream license is retained in the downloaded
artifact at `package/LICENSE`, and in every exported HTML file.

Source: <https://github.com/plotly/plotly.js/tree/v4.4.0>

## MathJax

MathJax 4.1.3 (the npm packages `mathjax`, `@mathjax/mathjax-newcm-font`,
`@mathjax/mathjax-stix2-font` and `@mathjax/mathjax-asana-font`) typesets
`$...$` labels. Desktop windows and image exports load it from the artifacts;
exported HTML files and notebook output load the same version from the jsDelivr
CDN.

MathJax is copyright The MathJax Consortium and is licensed under the Apache
License 2.0. Source: <https://github.com/mathjax/MathJax/tree/4.1.3>

Its math fonts are made from

- New Computer Modern, copyright 2019–2021 Antonis Tsolomitis, GUST Font
  License;
- STIX Two Math, copyright 2001–2021 The STIX Fonts Project Authors, SIL Open
  Font License 1.1;
- Asana Math, copyright 2007–2025 Apostolos Syropoulos, 2000 Young Ryu, and
  1997, 1999 Claudio Beccari, SIL Open Font License 1.1.
