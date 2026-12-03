@echo off
setlocal EnableDelayedExpansion
if exist F:\trust-boundary\.local\f37\gate\g42b.out exit /b 3
wsl.exe -d tbound-dev --cd / --exec bash -s < F:\trust-boundary\.local\f37\gate\run-g42b.sh > F:\trust-boundary\.local\f37\gate\g42b.out 2>&1
echo EXIT=!errorlevel! >> F:\trust-boundary\.local\f37\gate\g42b.out
echo done > F:\trust-boundary\.local\f37\gate\g42b.done
