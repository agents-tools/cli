#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
mounts=(--volume "$root:/workspace")
if grep -Eq '^[[:space:]]*\.package\([[:space:]]*path:[[:space:]]*"\.\./kagome-core/?"' "$root/Package.swift"; then
  core="$root/../kagome-core"
  if [[ ! -f "$core/Package.swift" ]]; then
    printf 'Package.swift requires ../kagome-core. Expected a Kagome Core checkout at %s.\n' "$core" >&2
    exit 1
  fi
  mounts+=(--mount "type=bind,source=$core,target=/kagome-core,readonly")
fi

image=$(docker build --quiet \
  --file "$root/.github/ci/linux-tests.Dockerfile" \
  --build-arg "SWIFT_IMAGE=$1" \
  --build-arg "TEST_UID=$(id -u)" \
  --build-arg "TEST_GID=$(id -g)" \
  "$root/.github/ci")

docker run --rm --init "${mounts[@]}" \
  --env HOME=/tmp --env GIT_CONFIG_NOSYSTEM=1 --env GIT_CONFIG_GLOBAL=/dev/null \
  "$image" swift test --scratch-path .build/linux --jobs 2
