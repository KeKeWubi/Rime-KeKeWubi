@echo off
rem ---------------------------------------------------------------
rem  Keke Wubi Rime - deploy self-check launcher (Windows)
rem
rem  ASCII only + CRLF on purpose. Do NOT re-save this file as
rem  UTF-8 and do NOT add "chcp 65001": a UTF-8 batch file plus a
rem  UTF-8 code page makes cmd.exe mis-read itself and execute half
rem  of a line as a command. Symptoms look like:
rem      'rlevel' is not recognized as an internal or external command
rem      '<garbled text>Python' is not recognized ...
rem  Same rule as keke_wubi_update_Windows.bat.
rem ---------------------------------------------------------------
setlocal
cd /d "%~dp0.."

if not exist "tools\check_build.py" (
    echo [ERROR] tools\check_build.py not found next to this .bat
    pause
    exit /b 1
)

set "PY="
where py >nul 2>nul
if not errorlevel 1 set "PY=py -3"
if defined PY goto :RUN
where python >nul 2>nul
if not errorlevel 1 set "PY=python"
if defined PY goto :RUN
where python3 >nul 2>nul
if not errorlevel 1 set "PY=python3"
if not defined PY goto :NOPY

:RUN
echo Using: %PY%
echo.
%PY% "tools\check_build.py"
set "RC=%ERRORLEVEL%"
echo.
if not "%RC%"=="0" echo [FAIL] check_build.py reported problems - read the FAIL lines above.
if "%RC%"=="0" echo [ OK ] all checks passed.
pause
exit /b %RC%

:NOPY
echo [ERROR] Python 3 not found on PATH.
echo Install Python 3 from https://www.python.org/downloads/ and tick
echo "Add python.exe to PATH", then run this file again.
echo.
echo Manual alternative: eyeball the build folder yourself -
echo   build\keke_wubi_86.table.bin / .prism.bin
echo   build\keke_wubi_pinyin.table.bin / .prism.bin
pause
exit /b 1