#!/usr/bin/env bash
set -e

ODIN="${ODIN:-odin}"
ROOT="$(cd "$(dirname "$0")" && pwd)"
OUT="${ROOT}/gitgud"

"$ODIN" build "${ROOT}/src" \
    -collection:src="${ROOT}/src" \
    -out:"${OUT}" \
    -vet \
    "$@"

echo "Built → ${OUT}"
