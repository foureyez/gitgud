#!/usr/bin/env bash
# Usage: build.sh [debug|release|profile|bench] [extra odin flags...]
#
#   debug    (default) ./build/gitgud with debug info
#   release  ./build/gitgud optimised (-o:speed)
#   profile  ./build/gitgud optimised + Spall tracing → build/gitgud.spall on exit
#   bench    builds and runs ./build/bench (headless frame benchmark)
#
# Add -define:PROFILE=true to `bench` for build/bench.spall, and
# -define:PROFILE_AUTO=true to `profile`/`bench` to trace every procedure.
set -e

ODIN="${ODIN:-odin}"
ROOT="$(cd "$(dirname "$0")" && pwd)"
OUT_DIR="${ROOT}/build"

MODE="debug"
case "${1:-}" in
    debug|release|profile|bench) MODE="$1"; shift ;;
esac

PKG="${ROOT}/src"
NAME="gitgud"
case "$MODE" in
    debug)   FLAGS=(-debug) ;;
    release) FLAGS=(-o:speed) ;;
    profile) FLAGS=(-o:speed -debug -define:PROFILE=true -define:PROFILE_FILE="${OUT_DIR}/gitgud.spall") ;;
    bench)   FLAGS=(-o:speed -debug -define:PROFILE_FILE="${OUT_DIR}/bench.spall")
             PKG="${ROOT}/src/bench"
             NAME="bench" ;;
esac
# GITGUD_VERSION (e.g. a release tag) is shown in the status bar; unset = development version.
if [[ -n "${GITGUD_VERSION:-}" ]]; then FLAGS+=(-define:GITGUD_VERSION="${GITGUD_VERSION}"); fi
OUT="${OUT_DIR}/${NAME}"

mkdir -p "${OUT_DIR}"

"$ODIN" build "${PKG}" \
    -out:"${OUT}" \
    -vet \
    "${FLAGS[@]}" \
    "$@"

echo "Built (${MODE}) → ${OUT}"

if [[ "$MODE" == "bench" ]]; then
    "${OUT}"
fi
