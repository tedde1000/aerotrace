# P14 Part A — laminar flat plate against Blasius (report)

Written by `Validation/tools/p14_validation.py report` from SU2's own files; the rules are those of
`Documentation/reports/validation-p14.md` sections 3.5-3.7, registered before any run.

Blasius (own RK4 solve): f''(0) = 0.3320573362, beta = 1.72078766, Cf sqrt(Re_x) = 0.66411467, per-side CD sqrt(Re_L) = 1.32822934; f'(20) - 1 = 0.00e+00. Literature (Boyd 2008): 0.33205733621519630; nine digits agree: True.

Expected physical offset not in Blasius (section 3.3): +0.14 % to +0.39 % over the window (`Validation/tools/p14_displacement_estimate.py`).

## Runs

| Run | Level | Limiter | Domain x2 | Cells | Rows | Seconds | State | Core's state | CD | Cf RMS err | Cf max err (x) | Profile max |u err| |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| A-L1 | L1 | default | False | 15360 | 12342 | 218.1 | converged | maxIterations | 0.01420949 | 0.217 % | 0.3674 % (0.7529) | 0.005288 |
| A-L2 | L2 | default | False | 61440 | 40000 | 2628.7 | converged | maxIterations | 0.01445255 | 0.2669 % | 0.3774 % (0.7771) | 0.002814 |
| A-L3 | L3 | default | False | 245760 | 80000 | 17194.5 | converged | maxIterations | 0.01459633 | 0.3162 % | 0.4108 % (0.7894) | 0.002261 |
| D-L2 | L2 | default | True | 71482 | 40000 | 2998.4 | converged | maxIterations | 0.01444961 | 0.252 % | 0.3592 % (0.7771) | 0.002712 |
| N-L1 | L1 | none | False | 15360 | 4589 | 79.4 | converged | maxIterations | 0.01403139 | 0.2976 % | 0.4238 % (0.1021) | 0.004448 |
| N-L2 | L2 | none | False | 61440 | 40000 | 2445.9 | converged | maxIterations | 0.01438713 | 0.1927 % | 0.2854 % (0.7771) | 0.002903 |
| N-L3 | L3 | none | False | 245760 | 80000 | 16063.2 | converged | maxIterations | 0.01456848 | 0.3061 % | 0.3952 % (0.7894) | 0.002314 |

## Self-checks

- A-L1: sides {'upper_count': True, 'lower_count': True, 'cells_one_side': True, 'two_end_nodes': True} (pass); symmetry max 0 over 32 pairs (pass); Cf quadrature 0.0142094939 against history CD 0.014209494, rel 9.32e-10 (pass; nodes matched within 1.2e-07 m)
- A-L2: sides {'upper_count': True, 'lower_count': True, 'cells_one_side': True, 'two_end_nodes': True} (pass); symmetry max 0 over 64 pairs (pass); Cf quadrature 0.0144525525 against history CD 0.0144525524, rel 2.34e-10 (pass; nodes matched within 1.2e-07 m)
- A-L3: sides {'upper_count': True, 'lower_count': True, 'cells_one_side': True, 'two_end_nodes': True} (pass); symmetry max 0 over 129 pairs (pass); Cf quadrature 0.0145963305 against history CD 0.0145963305, rel 1.08e-09 (pass; nodes matched within 1.2e-07 m)
- D-L2: sides {'upper_count': True, 'lower_count': True, 'cells_one_side': True, 'two_end_nodes': True} (pass); symmetry max 0 over 64 pairs (pass); Cf quadrature 0.0144496135 against history CD 0.0144496135, rel 3.92e-09 (pass; nodes matched within 1.2e-07 m)
- N-L1: sides {'upper_count': True, 'lower_count': True, 'cells_one_side': True, 'two_end_nodes': True} (pass); symmetry max 0 over 32 pairs (pass); Cf quadrature 0.014031392 against history CD 0.014031392, rel 3.82e-09 (pass; nodes matched within 1.2e-07 m)
- N-L2: sides {'upper_count': True, 'lower_count': True, 'cells_one_side': True, 'two_end_nodes': True} (pass); symmetry max 0 over 64 pairs (pass); Cf quadrature 0.0143871316 against history CD 0.0143871316, rel 3.19e-09 (pass; nodes matched within 1.2e-07 m)
- N-L3: sides {'upper_count': True, 'lower_count': True, 'cells_one_side': True, 'two_end_nodes': True} (pass); symmetry max 0 over 129 pairs (pass); Cf quadrature 0.0145684822 against history CD 0.0145684822, rel 4.49e-11 (pass; nodes matched within 1.2e-07 m)

## Stations, limiter default

| Node | x (m) | Cf L1 | Cf L2 | Cf L3 | Blasius | order p | extrapolated | its error | GCI fine | L1-L3 spread |
|---|---|---|---|---|---|---|---|---|---|---|
| 49 | 0.15193 | 0.00539287 | 0.00539948 | 0.0054033 | 0.00538784 | 0.788 | 0.00540857 | 0.385 % | 0.122 % | 0.194 % |
| 60 | 0.30953 | 0.00378276 | 0.00378449 | 0.00378615 | 0.00377479 | 0.0539 | — | order 0.054 outside 0.5-4 | — | 0.0898 % |
| 68 | 0.51516 | 0.00293444 | 0.00293492 | 0.00293591 | 0.00292598 | -1.06 | — | order -1.057 outside 0.5-4 | — | 0.0503 % |
| 74 | 0.75295 | 0.00242914 | 0.00242921 | 0.00242993 | 0.00242025 | -3.48 | — | order -3.478 outside 0.5-4 | — | 0.0326 % |

## Stations, limiter none

| Node | x (m) | Cf L1 | Cf L2 | Cf L3 | Blasius | order p | extrapolated | its error | GCI fine | L1-L3 spread |
|---|---|---|---|---|---|---|---|---|---|---|
| 49 | 0.15193 | 0.00536866 | 0.00539638 | 0.00540303 | 0.00538784 | 2.06 | 0.00540514 | 0.321 % | 0.0487 % | 0.638 % |
| 60 | 0.30953 | 0.00376427 | 0.00378153 | 0.00378571 | 0.00377479 | 2.05 | 0.00378705 | 0.325 % | 0.0441 % | 0.568 % |
| 68 | 0.51516 | 0.00291948 | 0.00293236 | 0.00293549 | 0.00292598 | 2.04 | 0.00293649 | 0.359 % | 0.0427 % | 0.547 % |
| 74 | 0.75295 | 0.00241646 | 0.00242699 | 0.00242956 | 0.00242025 | 2.04 | 0.00243038 | 0.419 % | 0.0426 % | 0.541 % |

## Verdict (A runs)

**⚠️** — {'L3_rms_le_1pct': True, 'L3_max_le_2pct': True, '3_of_4_stations_valid': False, 'valid_stations_within_1pct': True, 'L3_profile_le_0.01': True}

## The limiter default (3.7)

Per level: {'L1': {'A': 'converged', 'N': 'converged', 'P_K_pct': 0.4819454163238165, 'delta_K_pp': -0.08060790174541535, 'rms_A_pct': 0.21700654250143553, 'rms_N_pct': 0.2976144442468509}, 'L2': {'A': 'converged', 'N': 'converged', 'P_K_pct': 0.07455489442105093, 'delta_K_pp': 0.0741774821183082, 'rms_A_pct': 0.2668528180362634, 'rms_N_pct': 0.1926753359179552}, 'L3': {'A': 'converged', 'N': 'converged', 'P_K_pct': 0.010964736229820173, 'delta_K_pp': 0.010130075503649331, 'rms_A_pct': 0.31621482999424994, 'rms_N_pct': 0.3060847544906006}}

Rule: {'level': 'L3', 'P_K_pct': 0.010964736229820173, 'costs_accuracy': False, 'fading': True, 'ratios': {'L1/L2': 6.464302847805213, 'L2/L3': 6.799515543136204}}

## Profile and beyond the window (reported)

- A-L1: u/U at x = 0.51516 m, largest |u/U - f'| 0.00529 at eta 2.69 (18 nodes with eta <= 8); v sqrt(Re_x)/U near eta 8: 0.8624 against 0.8604; Cf/Cf_B - 1 over 0.8-2.0 m: mean 0.641 %
- A-L2: u/U at x = 0.51516 m, largest |u/U - f'| 0.00281 at eta 3.01 (36 nodes with eta <= 8); v sqrt(Re_x)/U near eta 8: 0.8593 against 0.8604; Cf/Cf_B - 1 over 0.8-2.0 m: mean 0.654 %
- A-L3: u/U at x = 0.51516 m, largest |u/U - f'| 0.00226 at eta 3.01 (72 nodes with eta <= 8); v sqrt(Re_x)/U near eta 8: 0.8587 against 0.8604; Cf/Cf_B - 1 over 0.8-2.0 m: mean 0.684 %
- D-L2: u/U at x = 0.51516 m, largest |u/U - f'| 0.00271 at eta 3.01 (36 nodes with eta <= 8); v sqrt(Re_x)/U near eta 8: 0.8594 against 0.8604; Cf/Cf_B - 1 over 0.8-2.0 m: mean 0.631 %
- N-L1: u/U at x = 0.51516 m, largest |u/U - f'| 0.00445 at eta 4.19 (18 nodes with eta <= 8); v sqrt(Re_x)/U near eta 8: 0.8624 against 0.8604; Cf/Cf_B - 1 over 0.8-2.0 m: mean 0.106 %
- N-L2: u/U at x = 0.51516 m, largest |u/U - f'| 0.0029 at eta 3.36 (36 nodes with eta <= 8); v sqrt(Re_x)/U near eta 8: 0.8593 against 0.8604; Cf/Cf_B - 1 over 0.8-2.0 m: mean 0.559 %
- N-L3: u/U at x = 0.51516 m, largest |u/U - f'| 0.00231 at eta 3.36 (72 nodes with eta <= 8); v sqrt(Re_x)/U near eta 8: 0.8587 against 0.8604; Cf/Cf_B - 1 over 0.8-2.0 m: mean 0.669 %

## Domain check (L2, distances doubled)

RMS of Cf(D-L2)/Cf(A-L2) - 1 over the window: 0.0149 % (64 nodes)

## Total drag (reported, not judged)

- A-L1: CD 0.01420949 against Blasius' both sides over 3 m, 0.01455002 (ratio 0.976596)
- A-L2: CD 0.01445255 against Blasius' both sides over 3 m, 0.01455002 (ratio 0.993301)
- A-L3: CD 0.01459633 against Blasius' both sides over 3 m, 0.01455002 (ratio 1.00318)
- D-L2: CD 0.01444961 against Blasius' both sides over 3 m, 0.01455002 (ratio 0.993099)
- N-L1: CD 0.01403139 against Blasius' both sides over 3 m, 0.01455002 (ratio 0.964355)
- N-L2: CD 0.01438713 against Blasius' both sides over 3 m, 0.01455002 (ratio 0.988805)
- N-L3: CD 0.01456848 against Blasius' both sides over 3 m, 0.01455002 (ratio 1.00127)
