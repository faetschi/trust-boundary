#!/bin/sh
set -eu
[ $# -ge 5 ] || { echo "usage: fuzz-run.sh BINARY SEEDS_DIR WORK_DIR TARGET FUZZTIME [WORKERS]; build BINARY with go test -c -tags fuzz -fuzz=<target>" >&2; exit 2; }
binary=$1 seeds=$2 work=$3 target=$4 fuzztime=$5 workers=${6:-2}
mkdir -p "$work/cache"
cd "$work"
TBOUND_FUZZ_SEEDS=$seeds GOMAXPROCS=$workers exec nice -n 19 "$binary" \
  -test.run "^${target}\$" -test.fuzz "^${target}\$" -test.fuzztime "$fuzztime" \
  -test.parallel "$workers" -test.fuzzcachedir "$work/cache"
