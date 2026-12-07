@echo off
setlocal EnableDelayedExpansion
echo ======================================================================
echo   COMMENSYS LOOPBACK RUNTIME SERVERS (WINDOWS - 127.0.0.1)
echo ======================================================================
echo   1. FastAPI Central Nervous System (API/WS) -> http://127.0.0.1:8000
echo   2. Commensys Client Surface (Flutter)      -> http://127.0.0.1:8080
echo ----------------------------------------------------------------------
echo   [CLI-GATED] Admin Web CAD Console          -> http://127.0.0.1:1880
echo     Initialize Admin Web separately via CLI:
echo       node tools/commencys_admin_cli.mjs install --backend http://127.0.0.1:8000 --port 1880
echo       node tools/commencys_admin_cli.mjs serve --port 1880
echo ======================================================================
echo.

if exist ".env.local" (
  for /f "usebackq tokens=1,* delims==" %%A in (".env.local") do (
    if not "%%A"=="" if not "%%A:~0,1%"=="#" set "%%A=%%B"
  )
)

set COMMENCYS_BIND_HOST=127.0.0.1
set PYTHONPYCACHEPREFIX=%~dp0.pycache\bytecode
if not exist "%PYTHONPYCACHEPREFIX%" mkdir "%PYTHONPYCACHEPREFIX%"
set PYTHON_BIN=python
if exist ".venv\Scripts\python.exe" (
  set PYTHON_BIN=.venv\Scripts\python.exe
)

start "Commensys FastAPI Backend [8000]" cmd /k "%PYTHON_BIN% -m uvicorn backend.app.main:app --host 127.0.0.1 --port 8000"

echo Waiting for http://127.0.0.1:8000/health readiness...
"%PYTHON_BIN%" -c "import time, urllib.request; deadline=time.time()+20; ok=False
while time.time()<deadline:
  try:
    with urllib.request.urlopen('http://127.0.0.1:8000/health', timeout=1) as r:
      if r.status==200: ok=True; break
  except Exception: time.sleep(0.5)
print('Backend ready.' if ok else 'Backend health wait timed out; continuing launch.')"

if exist "build\web\main.dart.js" (
  start "Commensys Client Flutter [8080]" cmd /k "%PYTHON_BIN% backend/scripts/serve_flutter_8080.py"
) else (
  start "Commensys Client Flutter [8080]" cmd /k "flutter run -d web-server --web-host=127.0.0.1 --web-port=8080"
)

echo.
echo Runtime loopback services started!
echo   - FastAPI Backend API/WS : http://127.0.0.1:8000
echo   - Flutter Client App     : http://127.0.0.1:8080
echo   - Admin CAD (via CLI)    : http://127.0.0.1:1880
echo.
pause
