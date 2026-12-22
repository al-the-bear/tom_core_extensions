#!/usr/bin/env bash
# Runs inside the container of tool/run_pkcs11_tests.sh: the source tree is
# mounted read-only at /src, so the package is copied out of it (its own
# .dart_tool and lock stay the host's), a SoftHSM2 token `acme` is made with the
# user PIN 1234, and the `pkcs11` suite runs against the module.
set -euo pipefail
mkdir -p /work/core_extension
cp -a /src/core_extension/tom_core_pkcs11 /work/core_extension/
rm -rf /work/core_extension/tom_core_pkcs11/.dart_tool \
  /work/core_extension/tom_core_pkcs11/pubspec.lock
ln -s /src/core /work/core
# The providers' key-import interface, which the importer implements.
ln -s /src/core_extension/tom_core_secrets_providers /work/core_extension/tom_core_secrets_providers
mkdir -p /tmp/softhsm/tokens
printf 'directories.tokendir = /tmp/softhsm/tokens\n' > /tmp/softhsm2.conf
export SOFTHSM2_CONF=/tmp/softhsm2.conf
softhsm2-util --init-token --free --label acme --so-pin 0000 --pin 1234 >/dev/null
module="$(find /usr/lib -name libsofthsm2.so | head -1)"
cd /work/core_extension/tom_core_pkcs11
dart pub get >/dev/null
TOM_PKCS11_MODULE="$module" dart test --tags pkcs11 --reporter expanded "$@"
