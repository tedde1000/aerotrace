# AEROTRACE — Third-party code and data

_Started 2026-12-02 (session 23) with the colour maps of the Results section. P15 (packaging) completes it with the
engines and libraries the app ships (Gmsh, SU2, VTK and their licence texts)._

## Colour-map data (`Source/App/Packages/AeroTraceKit/Sources/AeroModel/ColorMap.swift`)

| Map | Source | Licence | What is used |
|---|---|---|---|
| Cool to warm | K. Moreland, "Diverging Color Maps for Scientific Visualization" (2009) | an algorithm from a paper; no code copied | the paper's Msh interpolation, written by the app |
| Viridis | matplotlib's map (S. van der Walt, N. Smith, 2015) | CC0 1.0 (public domain dedication) | ten control points (R's `viridis(10)`) |
| Rainbow (Turbo) | A. Mikhailov, Google (2019); polynomial approximation by R. Du | Apache License 2.0 | the approximation's 18 coefficients |

Turbo's notice, as the approximation carries it:

```
Copyright 2019 Google LLC.
SPDX-License-Identifier: Apache-2.0
Polynomial approximation in GLSL for the Turbo colormap
Authors:
  Colormap Design: Anton Mikhailov (mikhailov@google.com)
  GLSL Approximation: Ruofei Du (ruofei@google.com)
```

The Apache License 2.0 text: https://www.apache.org/licenses/LICENSE-2.0 (P15 ships it with the app).
