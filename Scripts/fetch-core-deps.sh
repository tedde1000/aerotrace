#!/bin/bash
# Fetches the two header-only libraries vendored into Source/Core/third_party.
# They are committed to the repository; this script only matters when they are
# missing or being upgraded. Both are MIT-licensed.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/env.sh

TP="$AEROTRACE_SOURCE/Core/third_party"
JSON_VERSION="v3.12.0"
DOCTEST_VERSION="v2.4.12"

fetch() {
  local url="$1" out="$2"
  mkdir -p "$(dirname "$out")"
  if [ -s "$out" ]; then return 0; fi
  echo "fetching $url"
  curl -fsSL --retry 3 -o "$out.part" "$url"
  mv "$out.part" "$out"
}

fetch "https://github.com/nlohmann/json/releases/download/$JSON_VERSION/json.hpp" "$TP/nlohmann/json.hpp"
fetch "https://raw.githubusercontent.com/nlohmann/json/$JSON_VERSION/LICENSE.MIT" "$TP/nlohmann/LICENSE.MIT"
fetch "https://raw.githubusercontent.com/doctest/doctest/$DOCTEST_VERSION/doctest/doctest.h" "$TP/doctest/doctest.h"
fetch "https://raw.githubusercontent.com/doctest/doctest/$DOCTEST_VERSION/LICENSE.txt" "$TP/doctest/LICENSE.txt"

printf '%s\n' "nlohmann/json $JSON_VERSION" "doctest $DOCTEST_VERSION" > "$TP/VERSIONS.txt"
echo "third-party headers present in $TP"
