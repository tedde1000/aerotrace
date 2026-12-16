#pragma once

#include "common/json_util.hpp"
#include "model/case.hpp"
#include "results/results_data.hpp"

namespace aero {

/// Independent integration of the wall's pressure coefficient (F4: CF = -(1/S) sum Cp_i A_i,
/// CM = -(1/(S L)) sum (x_i - origin) x Cp_i A_i) and, when SU2 wrote it, its skin-friction
/// coefficient (CF = (1/S) sum Cf_i |A_i|), with the run's own flow state and reference
/// values (case.snapshot.json). `caller` only decides the "differs" note. Layout of
/// aero_results_integrate_forces_json. Errors: AERO_ERR_NOT_FOUND (no wall file or no
/// pressure coefficient), AERO_ERR_UNSUPPORTED (wall not closed).
json integrate_forces_json(const ResultsData& data, const Case& caller);

} // namespace aero
