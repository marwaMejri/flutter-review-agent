#!/usr/bin/env bash
# Prints the hash of the sources that the built agent is made of: its Dart
# code and the versions of its packages. The build (.github/workflows/
# build.yml) and the Action (action.yml) compute it the same way, so that a
# review only uses a build of its own sources.
#
# usage: bash tool/source_hash.sh [folder of the agent]
set -euo pipefail
cd "${1:-.}"
{ find bin lib -type f -name '*.dart'; echo pubspec.lock; } |
  LC_ALL=C sort | xargs sha256sum | sha256sum | cut -c1-16
