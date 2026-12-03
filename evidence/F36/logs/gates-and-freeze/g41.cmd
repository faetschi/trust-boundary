@echo off
setlocal EnableDelayedExpansion
if exist F:\trust-boundary\.local\f36-devloop\gate\g41.out exit /b 3
wsl.exe -d tbound-dev --cd / --exec bash -s < F:\trust-boundary\.local\f36-devloop\gate\run-g41.sh > F:\trust-boundary\.local\f36-devloop\gate\g41.out 2>&1
echo EXIT=!errorlevel! >> F:\trust-boundary\.local\f36-devloop\gate\g41.out
echo done > F:\trust-boundary\.local\f36-devloop\gate\g41.done
