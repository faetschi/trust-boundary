@echo off
if exist F:\trust-boundary\.local\f36-devloop\stubcheck\retry34b.out exit /b 3
"C:\Program Files\Git\bin\bash.exe" -c "bash /f/trust-boundary/.local/f36-devloop/stubcheck/retry34b.sh > /f/trust-boundary/.local/f36-devloop/stubcheck/retry34b.out 2>&1; echo EXIT=$? >> /f/trust-boundary/.local/f36-devloop/stubcheck/retry34b.out; date -u +%%FT%%TZ > /f/trust-boundary/.local/f36-devloop/stubcheck/retry34b.done"
