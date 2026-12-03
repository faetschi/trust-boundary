@echo off
rem rw37-rounds.cmd: launch rw37-rounds.sh detached (Start-Process -WindowStyle Hidden); output appends to rw37-rounds.out; done marker holds the end time.
if exist F:\trust-boundary\.local\f37\rw.lock exit /b 3
if exist F:\trust-boundary\.local\f37\rw37-rounds.done exit /b 3
"C:\Program Files\Git\bin\bash.exe" -c "bash /f/trust-boundary/.local/f37/rw37-rounds.sh >> /f/trust-boundary/.local/f37/rw37-rounds.out 2>&1; echo EXIT=$? >> /f/trust-boundary/.local/f37/rw37-rounds.out; date -u +%%FT%%TZ > /f/trust-boundary/.local/f37/rw37-rounds.done"
