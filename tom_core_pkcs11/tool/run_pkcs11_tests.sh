#!/usr/bin/env bash
# Runs the `pkcs11` suite against SoftHSM2 in a Linux container: builds the
# image of tool/Dockerfile.softhsm (a Dart SDK and SoftHSM2), mounts tom_ai
# read-only, and runs tool/pkcs11_in_container.sh in it. A run in which every
# test skipped (no module found) is a failure, not a pass. The image is only
# for this run: it is removed by name when the run ends, passed or failed (the
# build cache keeps its layers, so the next build is quick).
set -euo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../basics/tom_test_support/tool/docker_check.sh"
tom_docker_check || exit 1
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
tom_ai="$(cd "$here/../../.." && pwd)"
image=tom-core-pkcs11-softhsm
docker build -q -t "$image" -f "$here/Dockerfile.softhsm" "$here" >/dev/null
trap 'docker rmi "$image" >/dev/null 2>&1 || true' EXIT
output="$(docker run --rm -v "$tom_ai:/src:ro" "$image" \
  bash /src/core_extension/tom_core_pkcs11/tool/pkcs11_in_container.sh "$@" 2>&1)" ||
  { printf '%s\n' "$output"; exit 1; }
printf '%s\n' "$output"
if printf '%s' "$output" | grep -q 'All tests skipped'; then
  echo "Every pkcs11 test skipped: no PKCS #11 module — treating as failure." >&2
  exit 1
fi
