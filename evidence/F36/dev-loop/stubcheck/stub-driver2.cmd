@echo off
if exist F:\trust-boundary\.local\f36-devloop\stubcheck\stub-driver.out exit /b 3
if exist F:\trust-boundary\.local\f36-devloop\stubcheck\stub-driver.done exit /b 3
"C:\Program Files\Git\bin\bash.exe" -c "START=1 ITER=16 bash /f/trust-boundary/.local/f36-devloop/stubcheck/stub-driver.sh > /f/trust-boundary/.local/f36-devloop/stubcheck/stub-driver.out 2>&1; echo EXIT=$? >> /f/trust-boundary/.local/f36-devloop/stubcheck/stub-driver.out; date -u +%%FT%%TZ > /f/trust-boundary/.local/f36-devloop/stubcheck/stub-driver.done"
