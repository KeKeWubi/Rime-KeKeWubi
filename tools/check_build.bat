@echo off
chcp 65001 >nul
cd /d "%~dp0.."
where python >nul 2>nul
if errorlevel 1 (
  echo 没找到 python，请先安装 Python 3，或手动检查 build 目录里有没有 keke_wubi_pinyin.table.bin
  pause
  exit /b 1
)
python "tools\check_build.py"
pause
