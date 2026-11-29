#!/bin/sh
# Run one Go fuzz target from a prebuilt, instrumented test binary at low priority.
# Usage: fuzz-run.sh BINARY SEEDS_DIR WORK_DIR TARGET FUZZTIME [WORKERS]
# Build the binary with: go test -c -tags fuzz -fuzz=<any target> ./cmd/tbound (GOOS=linux to cross-compile).
# A failing input lands in WORK_DIR/testdata/fuzz/TARGET; the corpus grown so far stays in WORK_DIR/cache.
set -eu
binary=$1 seeds=$2 work=$3 target=$4 fuzztime=$5 workers=${6:-2}
mkdir -p "$work/cache"
cd "$work"
TBOUND_FUZZ_SEEDS=$seeds GOMAXPROCS=$workers exec nice -n 19 "$binary" \
  -test.run "^${target}\$" -test.fuzz "^${target}\$" -test.fuzztime "$fuzztime" \
  -test.parallel "$workers" -test.fuzzcachedir "$work/cache"
