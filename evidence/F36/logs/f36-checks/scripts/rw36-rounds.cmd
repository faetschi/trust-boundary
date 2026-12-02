@echo off
rem rw36-rounds.cmd: launch rw36-rounds.sh detached (Start-Process -WindowStyle Hidden); output appends to rw36-rounds.out; done marker holds the end time.
if exist F:\trust-boundary\.local\f36-freeze\rw.lock exit /b 3
if exist F:\trust-boundary\.local\f36-freeze\rw36-rounds.done exit /b 3
"C:\Program Files\Git\bin\bash.exe" -c "bash /f/trust-boundary/.local/f36-freeze/rw36-rounds.sh >> /f/trust-boundary/.local/f36-freeze/rw36-rounds.out 2>&1; echo EXIT=$? >> /f/trust-boundary/.local/f36-freeze/rw36-rounds.out; date -u +%%FT%%TZ > /f/trust-boundary/.local/f36-freeze/rw36-rounds.done"
