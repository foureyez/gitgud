#!/usr/bin/env bash
# Usage: build.sh [release] [extra odin flags...]
set -e

ODIN="${ODIN:-odin}"
ROOT="$(cd "$(dirname "$0")" && pwd)"
OUT_DIR="${ROOT}/build"
OUT="${OUT_DIR}/gitgud"

MODE="debug"
MODE_FLAGS=(-debug)
if [[ "${1:-}" == "release" ]]; then
    MODE="release"
    MODE_FLAGS=(-o:speed)
    shift
fi

mkdir -p "${OUT_DIR}"

"$ODIN" build "${ROOT}/src" \
    -out:"${OUT}" \
    -vet \
    "${MODE_FLAGS[@]}" \
    "$@"

echo "Built (${MODE}) → ${OUT}"
