@echo off
setlocal EnableDelayedExpansion
wsl.exe -d tbound-dev --cd / --exec bash -s < F:\trust-boundary\.local\f36-devloop\f3605\run-f3605-freeze.sh > F:\trust-boundary\.local\f36-devloop\f3605\run-f3605-freeze.out 2>&1
echo EXIT=!errorlevel! >> F:\trust-boundary\.local\f36-devloop\f3605\run-f3605-freeze.out
echo done > F:\trust-boundary\.local\f36-devloop\f3605\run-f3605-freeze.done
