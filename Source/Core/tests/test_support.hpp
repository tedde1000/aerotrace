#pragma once

#include <cstdlib>
#include <string>

// Where tests may write and where they find their input files.
//
// The environment variables win over the compile-time defaults. They exist because
// macOS denies ad-hoc-signed programs (which freshly built test binaries are) access
// to files on external volumes, so Scripts/build-core.sh points both at a staging
// directory on the internal disk.

inline std::string test_tmp_dir() {
    const char* override_dir = std::getenv("AERO_TEST_TMP_DIR");
    return (override_dir != nullptr && *override_dir != '\0') ? override_dir : AERO_TEST_TMP_DIR;
}

inline std::string test_data_dir() {
    const char* override_dir = std::getenv("AERO_TEST_DATA_DIR");
    return (override_dir != nullptr && *override_dir != '\0') ? override_dir : AERO_TEST_DATA_DIR;
}
