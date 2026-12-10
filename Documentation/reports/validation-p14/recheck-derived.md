# P14 Part A: independent recheck of report.json's derived figures

Written by `Validation/tools/p14_recheck_a.py derived` from the tracked `report.json` alone: every figure that the report's own tabulated values determine is recomputed with code written from the specification (sections 3.3-3.7), not from the tool. P_K is carried from the report into the rule's arithmetic (its inputs are not in report.json). The figures that need SU2's files wait for `evidence` on the T7.

Blasius here: Toepfer scaling, Taylor series order 30, step 0.02 in xi, to xi 30; f''(0) = 0.33205733621519679 (literature 0.33205733621519629, difference 5.0e-16; step halved: 1.1e-16); beta = 1.72078765752; momentum integral minus 2 f''(0): -1.1e-14.

Verdict recomputed: **⚠️** (stations counted: [49]); limiter rule: level L3, costs accuracy False, fading True.

Found on 2026-12-10: the specification (3.6 item 2) does not say what a station's L1-L3 spread is relative to. The report divides by Blasius' Cf; this recheck first divided by L3's Cf, and the eight spreads then differed by about 0.3 % of themselves. Both are kept (`spread_L1_L3_rel_blasius`, `spread_L1_L3_rel_to_L3`) and the report's is compared with the first. No rule reads the spread.

**289 of 289 compared figures agree** within their tolerances.

## Every comparison

| Quantity | report.json | recheck | agrees |
|---|---|---|---|
| Blasius kappa | 0.3320573362 | 0.3320573362 | yes |
| Blasius beta | 1.720787658 | 1.720787658 | yes |
| Blasius cf_coeff | 0.6641146724 | 0.6641146724 | yes |
| Blasius cd_side_coeff | 1.328229345 | 1.328229345 | yes |
| Blasius agrees with the literature to 9 digits | True | True | yes |
| A-L1 station 49 x | 0.1519345267 | 0.1519345267 | yes |
| A-L1 station 49 node x (Float32) near x | True | True | yes |
| A-L1 station 49 Blasius Cf | 0.005387841816 | 0.005387841816 | yes |
| A-L1 station 49 error | 0.0009339255778 | 0.0009339255778 | yes |
| A-L1 station 60 x | 0.309528662 | 0.309528662 | yes |
| A-L1 station 60 node x (Float32) near x | True | True | yes |
| A-L1 station 60 Blasius Cf | 0.003774788646 | 0.003774788646 | yes |
| A-L1 station 60 error | 0.002112568512 | 0.002112568512 | yes |
| A-L1 station 68 x | 0.5151625341 | 0.5151625341 | yes |
| A-L1 station 68 node x (Float32) near x | True | True | yes |
| A-L1 station 68 Blasius Cf | 0.002925977215 | 0.002925977215 | yes |
| A-L1 station 68 error | 0.002891670294 | 0.002891670294 | yes |
| A-L1 station 74 x | 0.7529489046 | 0.7529489046 | yes |
| A-L1 station 74 node x (Float32) near x | True | True | yes |
| A-L1 station 74 Blasius Cf | 0.002420250522 | 0.002420250522 | yes |
| A-L1 station 74 error | 0.003673933673 | 0.003673933673 | yes |
| A-L1 total drag reference | 0.01455002347 | 0.01455002347 | yes |
| A-L1 total drag ratio | 0.9765959474 | 0.9765959474 | yes |
| A-L1 CD in the table equals the history's | 0.01420949396 | 0.01420949396 | yes |
| A-L1 window nodes | 32 | 32 | yes |
| A-L1 beyond-window nodes | 15 | 15 | yes |
| A-L1 symmetry pairs | 32 | 32 | yes |
| A-L1 quadrature rel | 9.320578768e-10 | 9.320578768e-10 | yes |
| A-L1 plate nodes on the level | 97 | 97 | yes |
| A-L2 station 49 x | 0.1519345267 | 0.1519345267 | yes |
| A-L2 station 49 node x (Float32) near x | True | True | yes |
| A-L2 station 49 Blasius Cf | 0.005387841816 | 0.005387841816 | yes |
| A-L2 station 49 error | 0.002159649829 | 0.002159649829 | yes |
| A-L2 station 60 x | 0.309528662 | 0.309528662 | yes |
| A-L2 station 60 node x (Float32) near x | True | True | yes |
| A-L2 station 60 Blasius Cf | 0.003774788646 | 0.003774788646 | yes |
| A-L2 station 60 error | 0.002569805651 | 0.002569805651 | yes |
| A-L2 station 68 x | 0.5151625341 | 0.5151625341 | yes |
| A-L2 station 68 node x (Float32) near x | True | True | yes |
| A-L2 station 68 Blasius Cf | 0.002925977215 | 0.002925977215 | yes |
| A-L2 station 68 error | 0.003055034967 | 0.003055034967 | yes |
| A-L2 station 74 x | 0.7529489046 | 0.7529489046 | yes |
| A-L2 station 74 node x (Float32) near x | True | True | yes |
| A-L2 station 74 Blasius Cf | 0.002420250522 | 0.002420250522 | yes |
| A-L2 station 74 error | 0.003700773766 | 0.003700773766 | yes |
| A-L2 total drag reference | 0.01455002347 | 0.01455002347 | yes |
| A-L2 total drag ratio | 0.9933009713 | 0.9933009713 | yes |
| A-L2 CD in the table equals the history's | 0.01445255245 | 0.01445255245 | yes |
| A-L2 window nodes | 64 | 64 | yes |
| A-L2 beyond-window nodes | 30 | 30 | yes |
| A-L2 symmetry pairs | 64 | 64 | yes |
| A-L2 quadrature rel | 2.337589765e-10 | 2.337589765e-10 | yes |
| A-L2 plate nodes on the level | 193 | 193 | yes |
| A-L3 station 49 x | 0.1519345267 | 0.1519345267 | yes |
| A-L3 station 49 node x (Float32) near x | True | True | yes |
| A-L3 station 49 Blasius Cf | 0.005387841816 | 0.005387841816 | yes |
| A-L3 station 49 error | 0.002869743642 | 0.002869743642 | yes |
| A-L3 station 60 x | 0.309528662 | 0.309528662 | yes |
| A-L3 station 60 node x (Float32) near x | True | True | yes |
| A-L3 station 60 Blasius Cf | 0.003774788646 | 0.003774788646 | yes |
| A-L3 station 60 error | 0.003010265709 | 0.003010265709 | yes |
| A-L3 station 68 x | 0.5151625341 | 0.5151625341 | yes |
| A-L3 station 68 node x (Float32) near x | True | True | yes |
| A-L3 station 68 Blasius Cf | 0.002925977215 | 0.002925977215 | yes |
| A-L3 station 68 error | 0.003394814389 | 0.003394814389 | yes |
| A-L3 station 74 x | 0.7529489046 | 0.7529489046 | yes |
| A-L3 station 74 node x (Float32) near x | True | True | yes |
| A-L3 station 74 Blasius Cf | 0.002420250522 | 0.002420250522 | yes |
| A-L3 station 74 error | 0.003999862833 | 0.003999862833 | yes |
| A-L3 total drag reference | 0.01455002347 | 0.01455002347 | yes |
| A-L3 total drag ratio | 1.003182607 | 1.003182607 | yes |
| A-L3 CD in the table equals the history's | 0.01459633048 | 0.01459633048 | yes |
| A-L3 window nodes | 129 | 129 | yes |
| A-L3 beyond-window nodes | 59 | 59 | yes |
| A-L3 symmetry pairs | 129 | 129 | yes |
| A-L3 quadrature rel | 1.078525877e-09 | 1.078525877e-09 | yes |
| A-L3 plate nodes on the level | 385 | 385 | yes |
| D-L2 station 49 x | 0.1519345267 | 0.1519345267 | yes |
| D-L2 station 49 node x (Float32) near x | True | True | yes |
| D-L2 station 49 Blasius Cf | 0.005387841816 | 0.005387841816 | yes |
| D-L2 station 49 error | 0.002024389749 | 0.002024389749 | yes |
| D-L2 station 60 x | 0.309528662 | 0.309528662 | yes |
| D-L2 station 60 node x (Float32) near x | True | True | yes |
| D-L2 station 60 Blasius Cf | 0.003774788646 | 0.003774788646 | yes |
| D-L2 station 60 error | 0.002423191233 | 0.002423191233 | yes |
| D-L2 station 68 x | 0.5151625341 | 0.5151625341 | yes |
| D-L2 station 68 node x (Float32) near x | True | True | yes |
| D-L2 station 68 Blasius Cf | 0.002925977215 | 0.002925977215 | yes |
| D-L2 station 68 error | 0.002893182193 | 0.002893182193 | yes |
| D-L2 station 74 x | 0.7529489046 | 0.7529489046 | yes |
| D-L2 station 74 node x (Float32) near x | True | True | yes |
| D-L2 station 74 Blasius Cf | 0.002420250522 | 0.002420250522 | yes |
| D-L2 station 74 error | 0.003520589197 | 0.003520589197 | yes |
| D-L2 total drag reference | 0.01455002347 | 0.01455002347 | yes |
| D-L2 total drag ratio | 0.9930989847 | 0.9930989847 | yes |
| D-L2 CD in the table equals the history's | 0.01444961354 | 0.01444961354 | yes |
| D-L2 window nodes | 64 | 64 | yes |
| D-L2 beyond-window nodes | 30 | 30 | yes |
| D-L2 symmetry pairs | 64 | 64 | yes |
| D-L2 quadrature rel | 3.92066935e-09 | 3.92066935e-09 | yes |
| D-L2 plate nodes on the level | 193 | 193 | yes |
| N-L1 station 49 x | 0.1519345267 | 0.1519345267 | yes |
| N-L1 station 49 node x (Float32) near x | True | True | yes |
| N-L1 station 49 Blasius Cf | 0.005387841816 | 0.005387841816 | yes |
| N-L1 station 49 error | -0.003560857627 | -0.003560857627 | yes |
| N-L1 station 60 x | 0.309528662 | 0.309528662 | yes |
| N-L1 station 60 node x (Float32) near x | True | True | yes |
| N-L1 station 60 Blasius Cf | 0.003774788646 | 0.003774788646 | yes |
| N-L1 station 60 error | -0.002785845712 | -0.002785845712 | yes |
| N-L1 station 68 x | 0.5151625341 | 0.5151625341 | yes |
| N-L1 station 68 node x (Float32) near x | True | True | yes |
| N-L1 station 68 Blasius Cf | 0.002925977215 | 0.002925977215 | yes |
| N-L1 station 68 error | -0.002221811081 | -0.002221811081 | yes |
| N-L1 station 74 x | 0.7529489046 | 0.7529489046 | yes |
| N-L1 station 74 node x (Float32) near x | True | True | yes |
| N-L1 station 74 Blasius Cf | 0.002420250522 | 0.002420250522 | yes |
| N-L1 station 74 error | -0.001564983158 | -0.001564983158 | yes |
| N-L1 total drag reference | 0.01455002347 | 0.01455002347 | yes |
| N-L1 total drag ratio | 0.9643552854 | 0.9643552854 | yes |
| N-L1 CD in the table equals the history's | 0.01403139204 | 0.01403139204 | yes |
| N-L1 window nodes | 32 | 32 | yes |
| N-L1 beyond-window nodes | 15 | 15 | yes |
| N-L1 symmetry pairs | 32 | 32 | yes |
| N-L1 quadrature rel | 3.818015859e-09 | 3.818015859e-09 | yes |
| N-L1 plate nodes on the level | 97 | 97 | yes |
| N-L2 station 49 x | 0.1519345267 | 0.1519345267 | yes |
| N-L2 station 49 node x (Float32) near x | True | True | yes |
| N-L2 station 49 Blasius Cf | 0.005387841816 | 0.005387841816 | yes |
| N-L2 station 49 error | 0.001583951815 | 0.001583951815 | yes |
| N-L2 station 60 x | 0.309528662 | 0.309528662 | yes |
| N-L2 station 60 node x (Float32) near x | True | True | yes |
| N-L2 station 60 Blasius Cf | 0.003774788646 | 0.003774788646 | yes |
| N-L2 station 60 error | 0.001785600473 | 0.001785600473 | yes |
| N-L2 station 68 x | 0.5151625341 | 0.5151625341 | yes |
| N-L2 station 68 node x (Float32) near x | True | True | yes |
| N-L2 station 68 Blasius Cf | 0.002925977215 | 0.002925977215 | yes |
| N-L2 station 68 error | 0.00218171432 | 0.00218171432 | yes |
| N-L2 station 74 x | 0.7529489046 | 0.7529489046 | yes |
| N-L2 station 74 node x (Float32) near x | True | True | yes |
| N-L2 station 74 Blasius Cf | 0.002420250522 | 0.002420250522 | yes |
| N-L2 station 74 error | 0.002783977751 | 0.002783977751 | yes |
| N-L2 total drag reference | 0.01455002347 | 0.01455002347 | yes |
| N-L2 total drag ratio | 0.9888046975 | 0.9888046975 | yes |
| N-L2 CD in the table equals the history's | 0.01438713156 | 0.01438713156 | yes |
| N-L2 window nodes | 64 | 64 | yes |
| N-L2 beyond-window nodes | 30 | 30 | yes |
| N-L2 symmetry pairs | 64 | 64 | yes |
| N-L2 quadrature rel | 3.188536559e-09 | 3.188536559e-09 | yes |
| N-L2 plate nodes on the level | 193 | 193 | yes |
| N-L3 station 49 x | 0.1519345267 | 0.1519345267 | yes |
| N-L3 station 49 node x (Float32) near x | True | True | yes |
| N-L3 station 49 Blasius Cf | 0.005387841816 | 0.005387841816 | yes |
| N-L3 station 49 error | 0.00281987459 | 0.00281987459 | yes |
| N-L3 station 60 x | 0.309528662 | 0.309528662 | yes |
| N-L3 station 60 node x (Float32) near x | True | True | yes |
| N-L3 station 60 Blasius Cf | 0.003774788646 | 0.003774788646 | yes |
| N-L3 station 60 error | 0.002893196224 | 0.002893196224 | yes |
| N-L3 station 68 x | 0.5151625341 | 0.5151625341 | yes |
| N-L3 station 68 node x (Float32) near x | True | True | yes |
| N-L3 station 68 Blasius Cf | 0.002925977215 | 0.002925977215 | yes |
| N-L3 station 68 error | 0.003251104404 | 0.003251104404 | yes |
| N-L3 station 74 x | 0.7529489046 | 0.7529489046 | yes |
| N-L3 station 74 node x (Float32) near x | True | True | yes |
| N-L3 station 74 Blasius Cf | 0.002420250522 | 0.002420250522 | yes |
| N-L3 station 74 error | 0.003844594337 | 0.003844594337 | yes |
| N-L3 total drag reference | 0.01455002347 | 0.01455002347 | yes |
| N-L3 total drag ratio | 1.00126864 | 1.00126864 | yes |
| N-L3 CD in the table equals the history's | 0.01456848222 | 0.01456848222 | yes |
| N-L3 window nodes | 129 | 129 | yes |
| N-L3 beyond-window nodes | 59 | 59 | yes |
| N-L3 symmetry pairs | 129 | 129 | yes |
| N-L3 quadrature rel | 4.49479505e-11 | 4.49479505e-11 | yes |
| N-L3 plate nodes on the level | 385 | 385 | yes |
| default station 49 x | 0.1519345267 | 0.1519345267 | yes |
| default station 49 Blasius Cf | 0.005387841816 | 0.005387841816 | yes |
| default station 49 Cf L1 | 0.00539287366 | 0.00539287366 | yes |
| default station 49 Cf L2 | 0.005399477668 | 0.005399477668 | yes |
| default station 49 Cf L3 | 0.005403303541 | 0.005403303541 | yes |
| default station 49 order p | 0.7875529145 | 0.7875529145 | yes |
| default station 49 valid | True | True | yes |
| default station 49 L1-L3 spread (relative to Blasius) | 0.001935818064 | 0.001935818064 | yes |
| default station 49 extrapolated | 0.005408572293 | 0.005408572293 | yes |
| default station 49 GCI fine | 0.001218872824 | 0.001218872824 | yes |
| default station 49 error of the extrapolated value | 0.003847640183 | 0.003847640183 | yes |
| default station 49 mesh-converged | False | False | yes |
| default station 60 x | 0.309528662 | 0.309528662 | yes |
| default station 60 Blasius Cf | 0.003774788646 | 0.003774788646 | yes |
| default station 60 Cf L1 | 0.003782763146 | 0.003782763146 | yes |
| default station 60 Cf L2 | 0.003784489119 | 0.003784489119 | yes |
| default station 60 Cf L3 | 0.003786151763 | 0.003786151763 | yes |
| default station 60 order p | 0.05393139315 | 0.05393139315 | yes |
| default station 60 valid | False | False | yes |
| default station 60 L1-L3 spread (relative to Blasius) | 0.0008976971972 | 0.0008976971972 | yes |
| default station 68 x | 0.5151625341 | 0.5151625341 | yes |
| default station 68 Blasius Cf | 0.002925977215 | 0.002925977215 | yes |
| default station 68 Cf L1 | 0.002934438176 | 0.002934438176 | yes |
| default station 68 Cf L2 | 0.002934916178 | 0.002934916178 | yes |
| default station 68 Cf L3 | 0.002935910365 | 0.002935910365 | yes |
| default station 68 order p | -1.056502442 | -1.056502442 | yes |
| default station 68 valid | False | False | yes |
| default station 68 L1-L3 spread (relative to Blasius) | 0.0005031440957 | 0.0005031440957 | yes |
| default station 74 x | 0.7529489046 | 0.7529489046 | yes |
| default station 74 Blasius Cf | 0.002420250522 | 0.002420250522 | yes |
| default station 74 Cf L1 | 0.002429142362 | 0.002429142362 | yes |
| default station 74 Cf L2 | 0.002429207321 | 0.002429207321 | yes |
| default station 74 Cf L3 | 0.002429931192 | 0.002429931192 | yes |
| default station 74 order p | -3.47811359 | -3.47811359 | yes |
| default station 74 valid | False | False | yes |
| default station 74 L1-L3 spread (relative to Blasius) | 0.0003259291605 | 0.0003259291605 | yes |
| none station 49 x | 0.1519345267 | 0.1519345267 | yes |
| none station 49 Blasius Cf | 0.005387841816 | 0.005387841816 | yes |
| none station 49 Cf L1 | 0.005368656479 | 0.005368656479 | yes |
| none station 49 Cf L2 | 0.005396375898 | 0.005396375898 | yes |
| none station 49 Cf L3 | 0.005403034855 | 0.005403034855 | yes |
| none station 49 order p | 2.057529041 | 2.057529041 | yes |
| none station 49 valid | True | True | yes |
| none station 49 L1-L3 spread (relative to Blasius) | 0.006380732217 | 0.006380732217 | yes |
| none station 49 extrapolated | 0.005405140302 | 0.005405140302 | yes |
| none station 49 GCI fine | 0.0004870983654 | 0.0004870983654 | yes |
| none station 49 error of the extrapolated value | 0.003210652127 | 0.003210652127 | yes |
| none station 49 mesh-converged | False | False | yes |
| none station 60 x | 0.309528662 | 0.309528662 | yes |
| none station 60 Blasius Cf | 0.003774788646 | 0.003774788646 | yes |
| none station 60 Cf L1 | 0.003764272667 | 0.003764272667 | yes |
| none station 60 Cf L2 | 0.003781528911 | 0.003781528911 | yes |
| none station 60 Cf L3 | 0.00378570985 | 0.00378570985 | yes |
| none station 60 order p | 2.045219211 | 2.045219211 | yes |
| none station 60 valid | True | True | yes |
| none station 60 L1-L3 spread (relative to Blasius) | 0.005679041936 | 0.005679041936 | yes |
| none station 60 extrapolated | 0.003787046742 | 0.003787046742 | yes |
| none station 60 GCI fine | 0.0004414268639 | 0.0004414268639 | yes |
| none station 60 error of the extrapolated value | 0.003247359423 | 0.003247359423 | yes |
| none station 60 mesh-converged | False | False | yes |
| none station 68 x | 0.5151625341 | 0.5151625341 | yes |
| none station 68 Blasius Cf | 0.002925977215 | 0.002925977215 | yes |
| none station 68 Cf L1 | 0.002919476246 | 0.002919476246 | yes |
| none station 68 Cf L2 | 0.002932360861 | 0.002932360861 | yes |
| none station 68 Cf L3 | 0.002935489872 | 0.002935489872 | yes |
| none station 68 order p | 2.041870783 | 2.041870783 | yes |
| none station 68 valid | True | True | yes |
| none station 68 L1-L3 spread (relative to Blasius) | 0.005472915485 | 0.005472915485 | yes |
| none station 68 extrapolated | 0.002936493471 | 0.002936493471 | yes |
| none station 68 GCI fine | 0.0004273556502 | 0.0004273556502 | yes |
| none station 68 error of the extrapolated value | 0.003594100427 | 0.003594100427 | yes |
| none station 68 mesh-converged | False | False | yes |
| none station 74 x | 0.7529489046 | 0.7529489046 | yes |
| none station 74 Blasius Cf | 0.002420250522 | 0.002420250522 | yes |
| none station 74 Cf L1 | 0.00241646287 | 0.00241646287 | yes |
| none station 74 Cf L2 | 0.002426988445 | 0.002426988445 | yes |
| none station 74 Cf L3 | 0.002429555403 | 0.002429555403 | yes |
| none station 74 order p | 2.035767526 | 2.035767526 | yes |
| none station 74 valid | True | True | yes |
| none station 74 L1-L3 spread (relative to Blasius) | 0.005409577495 | 0.005409577495 | yes |
| none station 74 extrapolated | 0.002430383345 | 0.002430383345 | yes |
| none station 74 GCI fine | 0.0004259739795 | 0.0004259739795 | yes |
| none station 74 error of the extrapolated value | 0.004186683678 | 0.004186683678 | yes |
| none station 74 mesh-converged | False | False | yes |
| default RMS by level equals the runs' | [0.0021700654250143554, 0.002668528180362634, 0.0031621482999424993] | [0.0021700654250143554, 0.002668528180362634, 0.0031621482999424993] | yes |
| none RMS by level equals the runs' | [0.002976144442468509, 0.001926753359179552, 0.003060847544906006] | [0.002976144442468509, 0.001926753359179552, 0.003060847544906006] | yes |
| verdict | ⚠️ | ⚠️ | yes |
| verdict condition L3_rms_le_1pct | True | True | yes |
| verdict condition L3_max_le_2pct | True | True | yes |
| verdict condition 3_of_4_stations_valid | False | False | yes |
| verdict condition valid_stations_within_1pct | True | True | yes |
| verdict condition L3_profile_le_0.01 | True | True | yes |
| limiter L1 A state | converged | converged | yes |
| limiter L1 N state | converged | converged | yes |
| limiter L1 P_K_pct | 0.4819454163 | 0.4819454163 | yes |
| limiter L1 delta_K_pp | -0.08060790175 | -0.08060790175 | yes |
| limiter L1 rms_A_pct | 0.2170065425 | 0.2170065425 | yes |
| limiter L1 rms_N_pct | 0.2976144442 | 0.2976144442 | yes |
| limiter L2 A state | converged | converged | yes |
| limiter L2 N state | converged | converged | yes |
| limiter L2 P_K_pct | 0.07455489442 | 0.07455489442 | yes |
| limiter L2 delta_K_pp | 0.07417748212 | 0.07417748212 | yes |
| limiter L2 rms_A_pct | 0.266852818 | 0.266852818 | yes |
| limiter L2 rms_N_pct | 0.1926753359 | 0.1926753359 | yes |
| limiter L3 A state | converged | converged | yes |
| limiter L3 N state | converged | converged | yes |
| limiter L3 P_K_pct | 0.01096473623 | 0.01096473623 | yes |
| limiter L3 delta_K_pp | 0.0101300755 | 0.0101300755 | yes |
| limiter L3 rms_A_pct | 0.31621483 | 0.31621483 | yes |
| limiter L3 rms_N_pct | 0.3060847545 | 0.3060847545 | yes |
| limiter rule level | L3 | L3 | yes |
| limiter rule P_K % | 0.01096473623 | 0.01096473623 | yes |
| limiter costs accuracy | False | False | yes |
| limiter fading | True | True | yes |
| limiter ratio L1/L2 | 6.464302848 | 6.464302848 | yes |
| limiter ratio L2/L3 | 6.799515543 | 6.799515543 | yes |
