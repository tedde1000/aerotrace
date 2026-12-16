#pragma once

#include <string>

namespace aero {

/// What SU2's console output (solver.log, captured by the host) says about a run.
struct SolverLog {
    bool finished = false;     ///< "Exit Success (SU2_CFD)" (CDriver.cpp)
    /// "All convergence criteria satisfied." in the Solver Exit block
    /// (CSinglezoneDriver.cpp): SU2 stopped because its stop test passed, not at its
    /// iteration limit and not on a signal (8.6.0 prints another sentence for each; for a
    /// signal 8.1 to 8.5 print this one too, see `interrupted`).
    bool criteriaSatisfied = false;
    /// SU2's signal handler ran: "Interrupt signal (15) received, saving files and exiting."
    /// (COutput.cpp; SU2 8.6.0's exit sentence for a signal starts the same way). SU2 8.1 to
    /// 8.5 then print "All convergence criteria satisfied." whether or not their stop test
    /// passed, so the two together do not say that SU2 stopped at its target (D-036).
    bool interrupted = false;
    bool errorExit = false;    ///< SU2's error block (mpi_structure.cpp)
    std::string errorMessage;  ///< the text between its dashed line and "Error Exit"
};

/// solver.log of a run directory; everything false when the file does not exist.
SolverLog read_solver_log(const std::string& runDir);

} // namespace aero
