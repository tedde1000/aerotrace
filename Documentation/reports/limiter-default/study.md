# The limiter study: report

Written by `p13_naca0012.py study` from SU2's own files. The choice is `selection.md`'s; this report adds the
mesh studies, G3, the cost gates and, last, the CFL3D context, which never decides. Values only for runs
P13's criterion accepts.

## Runs

| Run | From | Frame | Level | α | K | Cap | Iterations | State | Set-up | CL | CD | CD pressure | CD friction | Axes | Wall Cp max | max Cp_t − 1 | Seconds |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| s1-L1-a10-b-K0.05 | study | b | L1 | 10 | 0.05 | 30000 | 30000 | pass | ok | 1.066851 | 0.0138999 | 0.007841 | 0.006059 | ok | 1.0061 | 0.0433 | 2986.5 |
| s1-L1-a10-b-K0.1 | study | b | L1 | 10 | 0.1 | 30000 | 30000 | pass | ok | 1.059291 | 0.0135453 | 0.007493 | 0.006053 | ok | 1.0065 | 0.0324 | 3329.0 |
| s1-L1-a10-b-K0.3 | study | b | L1 | 10 | 0.3 | 30000 | 30000 | pass | ok | 1.050942 | 0.0128361 | 0.006767 | 0.006069 | ok | 1.0005 | 0.0658 | 3151.3 |
| s1-L1-a10-b-K1.0 | study | b | L1 | 10 | 1.0 | 30000 | 30000 | pass | ok | 1.050315 | 0.0111888 | 0.005001 | 0.006188 | ok | 1.0007 | 0.0737 | 3254.6 |
| s1-L1-a10-q90-K0.05 | study | t90 | L1 | 10 | 0.05 | 30000 | 30000 | pass | ok | 1.066851 | 0.0138999 | 0.007841 | 0.006059 | ok | 1.0061 | 0.0433 | 3317.7 |
| s1-L1-a10-r-K0.05 | study | r | L1 | 10 | 0.05 | 30000 | 30000 | pass | ok | 1.022618 | 0.0083293 | 0.002274 | 0.006055 | ok | 1.0045 | 0.0484 | 3050.4 |
| s1-L1-a10-r-K0.1 | study | r | L1 | 10 | 0.1 | 30000 | 30000 | pass | ok | 1.015814 | 0.0074385 | 0.001367 | 0.006071 | ok | 1.0027 | 0.0292 | 3409.2 |
| s1-L1-a10-r-K0.3 | study | r | L1 | 10 | 0.3 | 30000 | 30000 | pass | ok | 1.031902 | 0.0100949 | 0.003991 | 0.006104 | ok | 1.0007 | 0.0657 | 3154.1 |
| s1-L1-a10-r-K1.0 | study | r | L1 | 10 | 1.0 | 30000 | 30000 | pass | ok | 1.046107 | 0.0106230 | 0.004467 | 0.006156 | ok | 1.0007 | 0.0740 | 3127.7 |
| s1-L1-a10-t45-K0.05 | study | t-35 | L1 | 10 | 0.05 | 30000 | 30000 | pass | ok | 1.079899 | 0.0191052 | 0.013040 | 0.006065 | ok | 1.0036 | 0.0556 | 3366.8 |
| s1-L1-a10-t45-K0.1 | study | t-35 | L1 | 10 | 0.1 | 30000 | 30000 | pass | ok | 1.080984 | 0.0200573 | 0.013992 | 0.006065 | ok | 1.0065 | 0.0503 | 3404.4 |
| s1-L1-a10-t45-K0.3 | study | t-35 | L1 | 10 | 0.3 | 30000 | 30000 | pass | ok | 1.055586 | 0.0171985 | 0.011053 | 0.006146 | ok | 1.0012 | 0.0669 | 3368.0 |
| s1-L1-a10-t45-K1.0 | study | t-35 | L1 | 10 | 1.0 | 30000 | 30000 | pass | ok | 1.037836 | 0.0168003 | 0.010494 | 0.006306 | ok | 1.0008 | 0.0705 | 3399.6 |
| s2-L1-a15-b-K0.05 | study | b | L1 | 15 | 0.05 | 60000 | 60000 | pass | ok | 1.481663 | 0.0326712 | 0.027882 | 0.004789 | ok | 1.0070 | 0.0850 | 3698.3 |
| s2-L2-a15-b-K0.05 | study | b | L2 | 15 | 0.05 | 60000 | 60000 | pass | ok | 1.504915 | 0.0253648 | 0.020251 | 0.005114 | ok | 1.0034 | 0.0381 | 7864.0 |
| s2-L3-a15-b-K0.05 | study | b | L3 | 15 | 0.05 | 120000 | 120000 | pass | ok | 1.514086 | 0.0226628 | 0.017415 | 0.005248 | ok | 1.0002 | 0.0471 | 35039.1 |
| L1-a10-xcheck | V-7 | b | L1 | 10 | 0.05 | 30000 | 30000 | pass | ok | 1.066851 | 0.0138999 | 0.007841 | 0.006059 | ok | 1.0061 | 0.0433 | 2613.8 |
| L2-a10-b | V-7 | b | L2 | 10 | 0.05 | 30000 | 30000 | pass | ok | 1.074310 | 0.0125884 | 0.006416 | 0.006173 | ok | 1.0051 | 0.0144 | 4810.4 |
| L3-a10-b | V-7 | b | L3 | 10 | 0.05 | 60000 | 60000 | pass | ok | 1.076004 | 0.0121228 | 0.005903 | 0.006220 | ok | 1.0005 | 0.0289 | 18228.5 |
| L2-a0 | V-7 | b | L2 | 0 | 0.05 | 30000 | 15888 | pass | not the registered mesh | -0.000005 | 0.0076137 | 0.000739 | 0.006874 | ok | 1.0033 | – | 2894.2 |
| L2-a15-b-60k | V-7 | b | L2 | 15 | 0.05 | 60000 | 60000 | pass | not the registered mesh | 1.504915 | 0.0253648 | 0.020251 | 0.005114 | ok | 1.0034 | 0.0381 | 8137.9 |

## Selection

`{"decision": "keep 0.05", "why": "no candidate qualifies (rule 3)", "next": "stage2.sh 0.05 15 (the 15-deg mesh study at 0.05)"}` (details in `selection.md`)

## Frame check on L2 at 15° ((b) against (r))

- **K=0.05:** {"K": 0.05, "runs": {"b": "s2-L2-a15-b-K0.05"}, "evaluated": false, "why": ["(r) no run"]}
- **K=0.1:** {"K": 0.1, "runs": {}, "evaluated": false, "why": ["(b) no run", "(r) no run"]}
- **K=0.3:** {"K": 0.3, "runs": {}, "evaluated": false, "why": ["(b) no run", "(r) no run"]}
- **K=1.0:** {"K": 1.0, "runs": {}, "evaluated": false, "why": ["(b) no run", "(r) no run"]}

## Mesh studies, variant (b)

- **K=0.05 alpha=10:** s1-L1-a10-b-K0.05, L2-a10-b (V-7), L3-a10-b (V-7).
  - CL: L1 1.0668510, L2 1.0743098, L3 1.0760041; spread 0.0091530; monotone; observed order 3.66, Richardson 1.0765021
  - CD: L1 0.0138999, L2 0.0125884, L3 0.0121228; spread 0.0017770; monotone; observed order 2.55, Richardson 0.0118665
- **K=0.05 alpha=15:** s2-L1-a15-b-K0.05, s2-L2-a15-b-K0.05, s2-L3-a15-b-K0.05.
  - CL: L1 1.4816633, L2 1.5049154, L3 1.5140864; spread 0.0324230; monotone; observed order 2.29, Richardson 1.5200594
  - CD: L1 0.0326712, L2 0.0253648, L3 0.0226628; spread 0.0100084; monotone; observed order 2.45, Richardson 0.0210772
- **K=0.1 alpha=10:** not evaluated: L2: no run; L3: no run
- **K=0.1 alpha=15:** not evaluated: L1: no run; L2: no run; L3: no run
- **K=0.3 alpha=10:** not evaluated: L2: no run; L3: no run
- **K=0.3 alpha=15:** not evaluated: L1: no run; L2: no run; L3: no run
- **K=1.0 alpha=10:** not evaluated: L2: no run; L3: no run
- **K=1.0 alpha=15:** not evaluated: L1: no run; L2: no run; L3: no run

## G3 (amendment A7)

- **K=0.1:** {"evaluated": false, "why": ["L2: no run", "L3: no run"]}
- **K=0.3:** {"evaluated": false, "why": ["L2: no run", "L3: no run"]}
- **K=1.0:** {"evaluated": false, "why": ["L2: no run", "L3: no run"]}

## Cost gates C1 and C2 (A6, B1)

- s1-L1-a10-b-K0.05: {"C1": true, "C2": true, "note": "max Cp_t - 1 0.0433 (limit 0.0867); above 1.05 0 (limit 38)", "cp_max_wall": 1.00608229637146}
- s1-L1-a10-b-K0.1: {"C1": true, "C2": true, "note": "max Cp_t - 1 0.0324 (limit 0.0867); above 1.05 0 (limit 38)", "cp_max_wall": 1.0065165758132935}
- s1-L1-a10-b-K0.3: {"C1": true, "C2": false, "note": "max Cp_t - 1 0.0658 (limit 0.0867); above 1.05 124 (limit 38)", "cp_max_wall": 1.0005079507827759}
- s1-L1-a10-b-K1.0: {"C1": true, "C2": false, "note": "max Cp_t - 1 0.0737 (limit 0.0867); above 1.05 183 (limit 38)", "cp_max_wall": 1.0007307529449463}
- s1-L1-a10-q90-K0.05: {"C1": true, "C2": true, "note": "max Cp_t - 1 0.0433 (limit 0.0867); above 1.05 0 (limit 38)", "cp_max_wall": 1.00608229637146}
- s1-L1-a10-r-K0.05: {"C1": true, "C2": true, "note": "max Cp_t - 1 0.0484 (limit 0.0968); above 1.05 0 (limit 38)", "cp_max_wall": 1.0045440196990967}
- s1-L1-a10-r-K0.1: {"C1": true, "C2": true, "note": "max Cp_t - 1 0.0292 (limit 0.0968); above 1.05 0 (limit 38)", "cp_max_wall": 1.0026874542236328}
- s1-L1-a10-r-K0.3: {"C1": true, "C2": false, "note": "max Cp_t - 1 0.0657 (limit 0.0968); above 1.05 127 (limit 38)", "cp_max_wall": 1.0007132291793823}
- s1-L1-a10-r-K1.0: {"C1": true, "C2": false, "note": "max Cp_t - 1 0.0740 (limit 0.0968); above 1.05 184 (limit 38)", "cp_max_wall": 1.0007240772247314}
- s1-L1-a10-t45-K0.05: {"C1": true, "C2": true, "note": "max Cp_t - 1 0.0556 (limit 0.1112); above 1.05 7 (limit 38)", "cp_max_wall": 1.003581166267395}
- s1-L1-a10-t45-K0.1: {"C1": true, "C2": true, "note": "max Cp_t - 1 0.0503 (limit 0.1112); above 1.05 1 (limit 38)", "cp_max_wall": 1.0064502954483032}
- s1-L1-a10-t45-K0.3: {"C1": true, "C2": false, "note": "max Cp_t - 1 0.0669 (limit 0.1112); above 1.05 133 (limit 38)", "cp_max_wall": 1.0011576414108276}
- s1-L1-a10-t45-K1.0: {"C1": true, "C2": false, "note": "max Cp_t - 1 0.0705 (limit 0.1112); above 1.05 164 (limit 38)", "cp_max_wall": 1.0008445978164673}
- s2-L1-a15-b-K0.05: {"C1": true, "C2": true, "note": "max Cp_t - 1 0.0850 (limit 0.1699); above 1.05 8 (limit 38)", "cp_max_wall": 1.0069777965545654}
- s2-L2-a15-b-K0.05: {"C1": true, "C2": true, "note": "max Cp_t - 1 0.0381 (limit 0.0763); above 1.05 0 (limit 85)", "cp_max_wall": 1.0033529996871948}
- s2-L3-a15-b-K0.05: {"C1": true, "C2": true, "note": "max Cp_t - 1 0.0471 (limit 0.0943); above 1.05 0 (limit 190)", "cp_max_wall": 1.0002082586288452}
- L1-a10-xcheck: {"C1": true, "C2": true, "note": "max Cp_t - 1 0.0433 (limit 0.0867); above 1.05 0 (limit 38)", "cp_max_wall": 1.00608229637146}
- L2-a10-b: {"C1": true, "C2": true, "note": "max Cp_t - 1 0.0144 (limit 0.0500); above 1.05 0 (limit 85)", "cp_max_wall": 1.0050736665725708}
- L3-a10-b: {"C1": true, "C2": true, "note": "max Cp_t - 1 0.0289 (limit 0.0577); above 1.05 0 (limit 190)", "cp_max_wall": 1.0004591941833496}
- L2-a0: {"C1": true, "C2": null, "note": "no volume file", "cp_max_wall": 1.00334894657135}
- L2-a15-b-60k: {"C1": true, "C2": true, "note": "max Cp_t - 1 0.0381 (limit 0.0763); above 1.05 0 (limit 85)", "cp_max_wall": 1.0033529996871948}

## Context, not used to choose: against CFL3D

| Run | K | Frame | Level | α | ΔCL | ΔCD (counts) |
|---|---|---|---|---|---|---|
| s1-L1-a10-b-K0.05 | 0.05 | b | L1 | 10 | -2.21 % | +15.89 |
| s1-L1-a10-b-K0.1 | 0.1 | b | L1 | 10 | -2.90 % | +12.35 |
| s1-L1-a10-b-K0.3 | 0.3 | b | L1 | 10 | -3.66 % | +5.26 |
| s1-L1-a10-b-K1.0 | 1.0 | b | L1 | 10 | -3.72 % | -11.22 |
| s1-L1-a10-q90-K0.05 | 0.05 | t90 | L1 | 10 | -2.21 % | +15.89 |
| s1-L1-a10-r-K0.05 | 0.05 | r | L1 | 10 | -6.26 % | -39.81 |
| s1-L1-a10-r-K0.1 | 0.1 | r | L1 | 10 | -6.88 % | -48.72 |
| s1-L1-a10-r-K0.3 | 0.3 | r | L1 | 10 | -5.41 % | -22.16 |
| s1-L1-a10-r-K1.0 | 1.0 | r | L1 | 10 | -4.11 % | -16.88 |
| s1-L1-a10-t45-K0.05 | 0.05 | t-35 | L1 | 10 | -1.01 % | +67.95 |
| s1-L1-a10-t45-K0.1 | 0.1 | t-35 | L1 | 10 | -0.91 % | +77.47 |
| s1-L1-a10-t45-K0.3 | 0.3 | t-35 | L1 | 10 | -3.24 % | +48.88 |
| s1-L1-a10-t45-K1.0 | 1.0 | t-35 | L1 | 10 | -4.87 % | +44.90 |
| s2-L1-a15-b-K0.05 | 0.05 | b | L1 | 15 | -4.17 % | +114.35 |
| s2-L2-a15-b-K0.05 | 0.05 | b | L2 | 15 | -2.66 % | +41.28 |
| s2-L3-a15-b-K0.05 | 0.05 | b | L3 | 15 | -2.07 % | +14.26 |
| L1-a10-xcheck | 0.05 | b | L1 | 10 | -2.21 % | +15.89 |
| L2-a10-b | 0.05 | b | L2 | 10 | -1.52 % | +2.78 |
| L3-a10-b | 0.05 | b | L3 | 10 | -1.37 % | -1.88 |
