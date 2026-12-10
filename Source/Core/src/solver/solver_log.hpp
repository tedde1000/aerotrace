#pragma once

#include <string>

namespace aero {

/// What SU2's console output (solver.log, captured by the host) says about a run.
struct SolverLog {
    bool finished = false;     ///< "Exit Success (SU2_CFD)" (CDriver.cpp)
    /// "All convergence criteria satisfied." in the Solver Exit block
    /// (CSinglezoneDriver.cpp): SU2 stopped because its stop test passed, not at its
    /// iteration limit and not on a signal (it prints another sentence for each).
    bool criteriaSatisfied = false;
    bool errorExit = false;    ///< SU2's error block (mpi_structure.cpp)
    std::string errorMessage;  ///< the text between its dashed line and "Error Exit"
};

/// solver.log of a run directory; everything false when the file does not exist.
SolverLog read_solver_log(const std::string& runDir);

} // namespace aero
