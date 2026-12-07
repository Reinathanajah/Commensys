@echo off
setlocal
cd /d "%~dp0.."

set "PYTHONPYCACHEPREFIX=%CD%\.pycache\bytecode"
if not exist "%PYTHONPYCACHEPREFIX%" mkdir "%PYTHONPYCACHEPREFIX%"

set "PYTHON_BIN=python"
if exist ".venv\Scripts\python.exe" set "PYTHON_BIN=.venv\Scripts\python.exe"

"%PYTHON_BIN%" -B A_B_Testing\run_ab_sandbox.py %*
endlocal
