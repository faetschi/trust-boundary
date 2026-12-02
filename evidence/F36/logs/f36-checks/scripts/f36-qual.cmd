@echo off
rem f36-qual.cmd [START] [ATTEMPT]: launch f36-qual.sh detached (Start-Process -WindowStyle Hidden). Output appends to f36-qual.out; the done
rem marker holds the end time. Refuses while a driver holds qual.lock or a done marker exists: to resume, move f36-qual.done aside first.
if exist F:\trust-boundary\.local\f36-freeze\qual.lock exit /b 3
if exist F:\trust-boundary\.local\f36-freeze\f36-qual.done exit /b 3
"C:\Program Files\Git\bin\bash.exe" -c "START=%1 ATTEMPT=%2 bash /f/trust-boundary/.local/f36-freeze/f36-qual.sh >> /f/trust-boundary/.local/f36-freeze/f36-qual.out 2>&1; echo EXIT=$? >> /f/trust-boundary/.local/f36-freeze/f36-qual.out; date -u +%%FT%%TZ > /f/trust-boundary/.local/f36-freeze/f36-qual.done"
