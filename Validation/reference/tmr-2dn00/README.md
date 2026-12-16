# TMR 2DN00 reference data: NACA 0012, 2-D, SA (P13)

Downloaded 2026-12-07 with the user's approval (P13 decision B). Used by
`Documentation/reports/validation-naca0012.md` and VALIDATION.md V-7.

**Source.** NASA's Turbulence Modeling Resource (TMR), case 2DN00. NASA's own host, `turbmodels.larc.nasa.gov`, served a
certificate for other hosts on 2026-12-07, so nothing could be read there. The files come from the mirror of the AIAA
Turbulence Model Benchmarking Working Group, `https://tmbwg.github.io/turbmodels/NACA0012_validation/<file>`. Checks of
the mirror:
- The text of the two pages read (`naca0012_val.html`, `naca0012_val_sa.html`) matches the Internet Archive's capture
  of NASA's own pages (2025-12-19) except for NASA's header and footer.
- `n0012clcd_cfl3d_sa.dat` matches the SA page's CFL3D row in every digit shown.

| File | Bytes | SHA-256 | Content (from its header) |
|---|---|---|---|
| `n0012clcd_cfl3d_sa.dat` | 354 | `b07afec6ce3ae4bf2f2d1a1d53785fde0a5ca68481a0d4186aa92754d811944e` | CFL3D, SA, 897x257 grid, freestream nu-tilde 3: CL and CD at 0, 10, 15° |
| `n0012cp_cfl3d_sa.dat` | 48082 | `2f1231eba6a7da0e988a6954ac34f2f420ff59a5e24fca331110f980cd881dd2` | the same run: Cp(x) at 0, 10, 15° |
| `n0012cf_cfl3d_sa.dat` | 37903 | `e7372151e535d3f89c2eb8b8260a1e69e6b6681bb33aacdd677967ad5403ba5e` | the same run: Cf(x) at 0, 10, 15° |
| `CLCD_Ladson_expdata.dat` | 1343 | `78cd2f6aa4968e80f44cbf6c96f699bd9c6e45681d958ec528a10cf72ed23357` | Ladson, NASA TM 4074 (1988): Re 6 million, M 0.15, transition tripped |
| `CP_Gregory_expdata.dat` | 1608 | `38d8474bc67661c3cef5e4cd9eeddb95d4a436d06abc1f58a8518066f510647c` | Gregory & O'Reilly, R&M 3726 (1970): Re 2.88 million, upper surface, digitized (approximate) |
| `CP_Ladson.dat` | 6331 | `547e022634a360cd7697813543348cd447ee0038cdbc8f00a5296c7822ec7af8` | Ladson, Hill and Johnson, NASA TM 100526 (1987): Cp |

**Notes the files and pages state.**
- CFL3D's lifting results have the point-vortex far-field correction on.
- CFL3D results very near the trailing edge have high numerical error.
- TMR presents the seven codes' SA results as "representative, but not truth".
- The data are kept byte for byte as downloaded; never edit them.
