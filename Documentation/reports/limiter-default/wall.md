# Wall measures of the limiter study's runs (added 2026-12-09)

Written by `p13_naca0012.py wall`, as `report` computes them for V-7's runs: SU2's own files against TMR's.
Figures only for runs P13's criterion accepts. Self-checks: Cp integral and stagnation, Cf integral.

| Run | Level | α | P13 | Cp checks | Cf check | y+ mean / max | CL | CD | vs CFL3D | Seven codes | Cp upper RMS, largest (x/c) | Cp min, ours / CFL3D | Cp upper mean 0.05-0.9 | Cp lower RMS | Cf mean 0.05-0.9 vs CFL3D | Cf reversed from, ours / CFL3D | Ladson ΔCL | Ladson ΔCD (counts) |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| s2-L1-a15-b-K0.05 | L1 | 15 | pass | pass (max Cp 1.0070) | pass | 1.40 / 5.9 | 1.481663 | 0.0326712 | ΔCL -0.0644 (-4.17 %), ΔCD +114.3 counts | CL outside, CD outside | 0.420, 0.886 (0.000) | -10.31 / -11.16 | 0.059 | 0.134 | -5.43e-04 (-18.0 %) | 0.770 / 0.916 | -0.027 to -0.012 | +143.6 to +152.2 |
| s2-L2-a15-b-K0.05 | L2 | 15 | pass | pass (max Cp 1.0034) | pass | 0.95 / 4.0 | 1.504915 | 0.0253648 | ΔCL -0.0412 (-2.66 %), ΔCD +41.3 counts | CL outside, CD outside | 0.251, 0.561 (0.002) | -10.62 / -11.16 | 0.033 | 0.048 | -1.47e-04 (-4.9 %) | 0.858 / 0.916 | -0.003 to +0.011 | +70.5 to +79.2 |
| s2-L3-a15-b-K0.05 | L3 | 15 | pass | pass (max Cp 1.0002) | pass | 0.64 / 2.7 | 1.514086 | 0.0226628 | ΔCL -0.0320 (-2.07 %), ΔCD +14.3 counts | CL outside, CD outside | 0.186, 0.431 (0.002) | -10.75 / -11.16 | 0.021 | 0.024 | +2.06e-05 (+0.7 %) | 0.886 / 0.916 | +0.006 to +0.020 | +43.5 to +52.1 |
