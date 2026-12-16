# The limiter study: selection (no reference values)

Written by `p13_naca0012.py select`: the registered rule (sections 5-6, amendments A and B) applied to the
runs as they are. Nothing here compares with CFL3D or any other reference.

## Frame differences on L1 at 10°

| K | Evaluated | FD_CL | FD_CD | Removed | S | Qualifies | Runs or why not |
|---|---|---|---|---|---|---|---|
| 0.05 | yes | 5.369 % | 77.53 % | no | nan | – | (b) s1-L1-a10-b-K0.05; (r) s1-L1-a10-r-K0.05; (t-35) s1-L1-a10-t45-K0.05 |
| 0.1 | yes | 6.152 % | 93.16 % | no | 1.202 | no | (b) s1-L1-a10-b-K0.1; (r) s1-L1-a10-r-K0.1; (t-35) s1-L1-a10-t45-K0.1 |
| 0.3 | no | | | | | | (b) s1-L1-a10-b-K0.3: C1 pass, C2 FAIL (max Cp_t - 1 0.0658 (limit 0.0867); above 1.05 124 (limit 38)); (r) s1-L1-a10-r-K0.3: C1 pass, C2 FAIL (max Cp_t - 1 0.0657 (limit 0.0968); above 1.05 127 (limit 38)); (t-35) s1-L1-a10-t45-K0.3: C1 pass, C2 FAIL (max Cp_t - 1 0.0669 (limit 0.1112); above 1.05 133 (limit 38)) |
| 1.0 | no | | | | | | (b) s1-L1-a10-b-K1.0: C1 pass, C2 FAIL (max Cp_t - 1 0.0737 (limit 0.0867); above 1.05 183 (limit 38)); (r) s1-L1-a10-r-K1.0: C1 pass, C2 FAIL (max Cp_t - 1 0.0740 (limit 0.0968); above 1.05 184 (limit 38)); (t-35) s1-L1-a10-t45-K1.0: C1 pass, C2 FAIL (max Cp_t - 1 0.0705 (limit 0.1112); above 1.05 164 (limit 38)) |

## Decision

`{"decision": "keep 0.05", "why": "no candidate qualifies (rule 3)", "next": "stage2.sh 0.05 15 (the 15-deg mesh study at 0.05)"}`

## Checks

- **q90:** {"evaluated": true, "run": "s1-L1-a10-q90-K0.05", "dcl": 0.0, "dcd": 0.0, "d_rms_p": -1.000000082740371e-09, "d_rms_u_vs_v": -1.000000082740371e-09, "d_rms_v_vs_u": 0.0, "history": {"identical": false, "rows": [30000, 30000], "common_rows_identical": false, "first_different_row": 0}, "pass": true}
- **b K 0.05 against L1-a10-xcheck:** {"identical": true, "rows": [30000, 30000], "common_rows_identical": true, "first_different_row": null}
- **r K 0.05 against D4:** {"identical": true, "rows": [30000, 30000], "common_rows_identical": true, "first_different_row": null}

## Runs and their state

| Run | From | Frame | Level | α | K | Cap | State | Set-up |
|---|---|---|---|---|---|---|---|---|
| s1-L1-a10-b-K0.05 | study | b | L1 | 10 | 0.05 | 30000 | pass | ok |
| s1-L1-a10-b-K0.1 | study | b | L1 | 10 | 0.1 | 30000 | pass | ok |
| s1-L1-a10-b-K0.3 | study | b | L1 | 10 | 0.3 | 30000 | pass | ok |
| s1-L1-a10-b-K1.0 | study | b | L1 | 10 | 1.0 | 30000 | pass | ok |
| s1-L1-a10-q90-K0.05 | study | t90 | L1 | 10 | 0.05 | 30000 | pass | ok |
| s1-L1-a10-r-K0.05 | study | r | L1 | 10 | 0.05 | 30000 | pass | ok |
| s1-L1-a10-r-K0.1 | study | r | L1 | 10 | 0.1 | 30000 | pass | ok |
| s1-L1-a10-r-K0.3 | study | r | L1 | 10 | 0.3 | 30000 | pass | ok |
| s1-L1-a10-r-K1.0 | study | r | L1 | 10 | 1.0 | 30000 | pass | ok |
| s1-L1-a10-t45-K0.05 | study | t-35 | L1 | 10 | 0.05 | 30000 | pass | ok |
| s1-L1-a10-t45-K0.1 | study | t-35 | L1 | 10 | 0.1 | 30000 | pass | ok |
| s1-L1-a10-t45-K0.3 | study | t-35 | L1 | 10 | 0.3 | 30000 | pass | ok |
| s1-L1-a10-t45-K1.0 | study | t-35 | L1 | 10 | 1.0 | 30000 | pass | ok |
| L1-a10-xcheck | V-7 | b | L1 | 10 | 0.05 | 30000 | pass | ok |
| L2-a10-b | V-7 | b | L2 | 10 | 0.05 | 30000 | pass | ok |
| L3-a10-b | V-7 | b | L3 | 10 | 0.05 | 60000 | pass | ok |
| L2-a0 | V-7 | b | L2 | 0 | 0.05 | 30000 | pass | not the registered mesh |
| L2-a15-b-60k | V-7 | b | L2 | 15 | 0.05 | 60000 | pass | not the registered mesh |
