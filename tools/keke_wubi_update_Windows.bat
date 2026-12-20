@echo off
chcp 936 >nul 2>&1
title 可可五笔 - 配置更新

rem ============================================================
rem  Keke Wubi Rime - Windows auto updater
rem  Encoding: GBK (cp936). Comments: ASCII only.
rem  Why GBK: a UTF-8 batch file plus "chcp 65001" makes cmd.exe
rem  mis-read itself and run half of a comment line as a command.
rem  Why the TEMP relaunch: the copy sitting in Rime\tools gets
rem  deleted and overwritten during the update, and a batch file
rem  must never delete or rewrite itself while cmd.exe is reading it.
rem ============================================================
rem  2026-12-19: SHA-256 is now MANDATORY (plan A / release assets).
rem    - archive comes from releases/latest/download/Rime-KeKeWubi-main.zip
rem    - if KEKE_SHA256 is not set, fetch <url>.sha256 from the same release
rem    - still no expected hash ? abort at :ERR_NOHASH, never skip silently
rem    - the old silent skip-on-missing-hash path has been removed on purpose
rem ============================================================

set "RUNBAT=%TEMP%\keke_wubi_upd_run.bat"
if /i "%~1"=="__KEKERUN" goto :MAIN
copy /y "%~f0" "%RUNBAT%" >nul 2>&1
if not exist "%RUNBAT%" goto :MAIN
(
  call "%RUNBAT%" __KEKERUN
  del /f /q "%RUNBAT%" >nul 2>&1
  exit /b
)

:MAIN
setlocal
set "RIMENEW=%APPDATA%\Rime"
set "ZIP_TEMP=%TEMP%\KeKeWubi.zip"
set "TMP_DIR=%TEMP%\tmp_keke"
set "UA=Chrome/120.0.0.0 Windows/10.0"
set "STAMP="
set "BACKUP="
set "EXPECT=%KEKE_SHA256%"
set "LISTF=%TEMP%\keke_zip_list.txt"
set "GOT="
set "USED_URL="
set "SHA_TMP=%TEMP%\keke.sha256"

if not defined APPDATA goto :NO_APPDATA
if not exist "%RIMENEW%" md "%RIMENEW%" >nul 2>&1

echo ==============================================================
echo   可可五笔 Rime - Windows 全自动更新工具
echo ==============================================================
echo.
echo   依次做 7 步：
echo     1. 清理上次残留的临时文件
echo     2. 选下载通道（1 GitHub / 2 官网，5 秒不选默认 1），一个失败自动换另一个
echo     3. 校验并解压配置包，检查必需文件
echo     4. 把旧目录整个备份到 %APPDATA%\Rime-backup-时间
echo     5. 保留个人词库、自定义补丁与方案文件，新版另存为 .new
echo     6. 清空 %APPDATA%\Rime，复制新配置
echo     7. 清理临时文件
echo.
echo   装完还要你自己做：右键小狼毫托盘 → 重新部署
echo.
echo   三点注意：
echo     1) 个人词库 keke_wubi_XX_user.dict.yaml 自动复制到 Rime，不用备份！不用备份！不用备份！
echo     2) 如果你改过的 default.custom.yaml 和 keke_wubi_XX.schema.yaml 也会自动复制到 Rime，
echo        仓库里更新后的配置会保存为：default.custom.yaml.new 和 keke_wubi_XX.schema.yaml.new；
echo        非常熟悉 Rime 配置的用户若增加了 keke_wubi_XX.custom.yaml，也会自动复制。
echo        用户修改 XX.custom.yaml 才是最完美的方案，可可考虑到 Rime 配置复杂没有用这些文件；
echo     3) 改过「用户文件夹」位置的，装完要把文件手动复制过去。
echo.
echo   按任意键开始；直接关窗口就是取消。
echo.
pause >nul
echo.
echo   已确认，开始更新...
echo.

set "ZIP_GITHUB=https://github.com/KeKeWubi/Rime-KeKeWubi/releases/latest/download/Rime-KeKeWubi-main.zip"
set "ZIP_OFFICIAL=https://keke.kim/DownLoad/Rime-KeKeWubi-main.zip"

echo 1/7 清理系统缓存里的旧临时文件
rmdir /s /q "%TMP_DIR%" 2>nul
del /f /q "%ZIP_TEMP%" 2>nul
echo.

echo 2/7 选择下载通道
echo      1. GitHub（首选，需要能连 github.com）
echo      2. 可可五笔官网 keke.kim（国内通常更快）
echo      5 秒内不选，自动走 1 GitHub
set "CHAN=1"
set "HAS_CHOICE="
where choice >nul 2>&1 && set "HAS_CHOICE=1"
if not defined HAS_CHOICE goto :CHAN_DONE
choice /c 12 /n /t 5 /d 1 /m "      请输入 1 或 2： "
if errorlevel 2 set "CHAN=2"
if errorlevel 1 if not errorlevel 2 set "CHAN=1"
:CHAN_DONE
set "TRY1=%ZIP_GITHUB%"
set "TRY2=%ZIP_OFFICIAL%"
if "%CHAN%"=="2" (
  set "TRY1=%ZIP_OFFICIAL%"
  set "TRY2=%ZIP_GITHUB%"
)
echo      本次优先通道：%TRY1%
echo.
curl -fsSL --proto "=https" --tlsv1.2 --retry 2 --connect-timeout 15 --max-time 600 -A "%UA%" -o "%ZIP_TEMP%" "%TRY1%"
if errorlevel 1 goto :DL_TRY2
if not exist "%ZIP_TEMP%" goto :DL_TRY2
set "USED_URL=%TRY1%"
echo      下载成功
goto :CHECK_ZIP

:DL_TRY2
echo      警告：这个通道下载失败，自动切换另一个通道...
del /f /q "%ZIP_TEMP%" 2>nul
curl -fsSL --proto "=https" --tlsv1.2 --retry 2 --connect-timeout 15 --max-time 600 -A "%UA%" -o "%ZIP_TEMP%" "%TRY2%"
if not exist "%ZIP_TEMP%" goto :ERR_DOWNLOAD
for %%f in ("%ZIP_TEMP%") do if %%~zf gtr 0 goto :DL_OK2
goto :ERR_DOWNLOAD
:DL_OK2
set "USED_URL=%TRY2%"
echo      备用通道下载成功

:CHECK_ZIP
if not exist "%ZIP_TEMP%" goto :ERR_DOWNLOAD
set "ZSIZE=0"
for %%f in ("%ZIP_TEMP%") do set "ZSIZE=%%~zf"
if "%ZSIZE%"=="0" goto :ERR_EMPTY

for /f "usebackq delims=" %%h in (`powershell -NoProfile -ExecutionPolicy Bypass -Command "(Get-FileHash -Algorithm SHA256 -LiteralPath '%ZIP_TEMP%').Hash" 2^>nul`) do if not defined GOT set "GOT=%%h"
if not defined GOT goto :ERR_NOHASH
echo      SHA-256: %GOT%
if not "%EXPECT%"=="" goto :HASH_CMP
rem no KEKE_SHA256 given: fetch the .sha256 published next to the archive
if "%USED_URL%"=="" goto :ERR_NOHASH_NOURL
del /f /q "%SHA_TMP%" >nul 2>&1
curl -fsSL --proto "=https" --tlsv1.2 --retry 2 --retry-delay 1 --max-time 60 -A "%UA%" -o "%SHA_TMP%" "%USED_URL%.sha256" >nul 2>&1
if errorlevel 1 goto :ERR_NOHASH_CURL
if not exist "%SHA_TMP%" goto :ERR_NOHASH_CURL
for /f "usebackq tokens=1" %%h in ("%SHA_TMP%") do if not defined EXPECT set "EXPECT=%%h"
del /f /q "%SHA_TMP%" >nul 2>&1
if "%EXPECT%"=="" goto :ERR_NOHASH_EMPTY
:HASH_CMP
if /i "%GOT%"=="%EXPECT%" goto :HASH_GOOD
goto :ERR_HASH
:HASH_GOOD
echo      SHA-256 matched the expected value

where tar >nul 2>&1
if errorlevel 1 goto :LIST_SKIP
tar -tf "%ZIP_TEMP%" > "%LISTF%" 2>nul
if errorlevel 1 goto :ERR_ZIPLIST
findstr /i /r /c:"[.]exe$" /c:"[.]dll$" /c:"[.]scr$" /c:"[.]com$" /c:"[.]msi$" /c:"[.]vbs$" /c:"[.]js$" /c:"[.]hta$" /c:"[.]lnk$" /c:"[.]jar$" /c:"[.]cpl$" /c:"[.]reg$" "%LISTF%" >nul && goto :ERR_EXE
findstr /i /c:"keke_wubi_86.schema.yaml" "%LISTF%" >nul || goto :ERR_CONTENT
findstr /i /c:"keke_wubi_98.schema.yaml" "%LISTF%" >nul || goto :ERR_CONTENT
findstr /i /c:"keke_wubi_dict/keke_wubi_86_common.dict.yaml" "%LISTF%" >nul || goto :ERR_CONTENT
del /f /q "%LISTF%" >nul 2>&1
echo      archive content check passed
:LIST_SKIP
echo.

echo 3/7 解压并检查配置包
if not exist "%TMP_DIR%" md "%TMP_DIR%" >nul 2>&1
powershell -NoProfile -ExecutionPolicy Bypass -Command "Expand-Archive -LiteralPath '%ZIP_TEMP%' -DestinationPath '%TMP_DIR%' -Force" 2>nul
if exist "%TMP_DIR%\Rime-KeKeWubi-main" goto :UNZIPPED
echo      PowerShell 解压未成功，改用系统 tar 重试...
tar -xf "%ZIP_TEMP%" -C "%TMP_DIR%" 2>nul
if not exist "%TMP_DIR%\Rime-KeKeWubi-main" goto :ERR_UNZIP

:UNZIPPED
if not exist "%TMP_DIR%\Rime-KeKeWubi-main\keke_wubi_86.schema.yaml" goto :ERR_UNZIP
if not exist "%TMP_DIR%\Rime-KeKeWubi-main\keke_wubi_dict\keke_wubi_86_common.dict.yaml" goto :ERR_UNZIP
echo      解压并检查通过
echo.

echo 4/7 备份整个旧目录
for /f "usebackq delims=" %%t in (`powershell -NoProfile -Command "Get-Date -Format yyyyMMdd-HHmmss" 2^>nul`) do if not defined STAMP set "STAMP=%%t"
if not defined STAMP set "STAMP=backup"
set "BACKUP=%APPDATA%\Rime-backup-%STAMP%"
dir /b "%RIMENEW%" >nul 2>&1
if errorlevel 1 goto :BACKUP_SKIP
rem Backup is best-effort: Rime locks its own *.userdb while running, just skip them.
rem A backup problem must never abort the update (real word lists are kept in step 5).
robocopy "%RIMENEW%" "%BACKUP%" /e /nfl /ndl /njh /njs /r:0 /w:0 /xd "*.userdb" >nul
if errorlevel 8 echo      警告：有文件正被占用（多为 Rime 自己生成的 *.userdb），已跳过，继续更新
if exist "%BACKUP%" echo      已备份到：%BACKUP%
if not exist "%BACKUP%" echo      警告：备份目录没能建立，已跳过备份，继续更新
:BACKUP_SKIP
echo.

echo 5/7 保留个人词库、自定义补丁与方案文件
if not exist "%TMP_DIR%\upstream" md "%TMP_DIR%\upstream" >nul 2>&1
if not exist "%TMP_DIR%\Rime-KeKeWubi-main\keke_wubi_dict" md "%TMP_DIR%\Rime-KeKeWubi-main\keke_wubi_dict" >nul 2>&1
for %%v in (86 98 nc) do (
  if exist "%RIMENEW%\keke_wubi_dict\keke_wubi_%%v_user.dict.yaml" (
    copy /y "%RIMENEW%\keke_wubi_dict\keke_wubi_%%v_user.dict.yaml" "%TMP_DIR%\Rime-KeKeWubi-main\keke_wubi_dict\keke_wubi_%%v_user.dict.yaml" >nul
    echo       保留 keke_wubi_%%v_user.dict.yaml
  )
)
for %%f in ("%RIMENEW%\*.custom.yaml") do if exist "%%~ff" call :KEEP_FILE "%%~ff"
for %%f in ("%RIMENEW%\keke_wubi_*.schema.yaml") do if exist "%%~ff" call :KEEP_FILE "%%~ff"
echo.

attrib -h -s -r "%RIMENEW%\*.*" >nul 2>&1
for /d %%d in ("%RIMENEW%\*") do rmdir /s /q "%%~fd" 2>nul
for %%f in ("%RIMENEW%\*") do del /f /q /a "%%~ff" 2>nul
echo      旧文件清理完成
echo.
echo 6/7 清空旧目录并把新配置复制进去
xcopy "%TMP_DIR%\Rime-KeKeWubi-main\*" "%RIMENEW%" /e /h /y /r
if errorlevel 1 goto :ERR_COPY
if exist "%TMP_DIR%\upstream\*.custom.yaml" (
  for %%f in ("%TMP_DIR%\upstream\*.custom.yaml") do if exist "%%~ff" copy /y "%%~ff" "%RIMENEW%\%%~nxf.new" >nul
)
if exist "%TMP_DIR%\upstream\keke_wubi_*.schema.yaml" (
  for %%f in ("%TMP_DIR%\upstream\keke_wubi_*.schema.yaml") do if exist "%%~ff" copy /y "%%~ff" "%RIMENEW%\%%~nxf.new" >nul
)
if exist "%TMP_DIR%\upstream\*.*" (
  echo.
  echo      注意：你改过的 *.custom.yaml 与 keke_wubi_XX.schema.yaml 保留原样，新版已另存为 同名.new
  echo      想换成新版，就对比合并后删掉原来的文件、把 .new 改回原名，再重新部署
)
echo.

echo 7/7 清理临时文件
rmdir /s /q "%TMP_DIR%" 2>nul
del /f /q "%ZIP_TEMP%" 2>nul
echo.

echo ==============================================================
echo   更新完成，配置文件已经放到 %APPDATA%\Rime
echo ==============================================================
echo.
echo   接下来还要做两步：
echo     1. 按任意键，会打开这个文件夹
echo     2. 右键任务栏的小狼毫托盘图标，选「重新部署」，等它跑完再打字
echo.
echo   如果你把「用户文件夹」改到了别的位置，请把上面这个目录里的
echo   全部文件手动复制到你自定义的目录，再执行重新部署。
echo.
if defined BACKUP if exist "%BACKUP%" echo   旧配置已备份：%BACKUP%
echo   个人词库、自定义补丁与方案文件已在更新时保留，不需要再去备份里捞。
del /f /q "%LISTF%" >nul 2>&1
pause
if exist "%RIMENEW%" start "" explorer.exe "%RIMENEW%"
endlocal
exit /b 0

:ERR_DOWNLOAD
echo.
echo 错误：下载失败，压缩包不存在或为空。
echo 请检查网络后重试，或手动下载压缩包替换：
echo   https://github.com/KeKeWubi/Rime-KeKeWubi
goto :FAIL

:ERR_EMPTY
del /f /q "%ZIP_TEMP%" 2>nul
echo.
echo 错误：下载到的是空文件，网络中断，请重试。
goto :FAIL

:ERR_UNZIP
del /f /q "%ZIP_TEMP%" 2>nul
rmdir /s /q "%TMP_DIR%" 2>nul
echo.
echo 错误：压缩包解压失败，文件可能已损坏，请重试。
goto :FAIL

:ERR_HASH
echo      SHA-256 mismatch: the archive may be tampered or corrupted. Aborted, nothing changed.
goto :FAIL

:ERR_ZIPLIST
echo      Cannot list the archive / archive is corrupt. Aborted, nothing changed.
goto :FAIL

:ERR_EXE
echo      The archive contains executable files (.exe/.dll/.scr...). Aborted, nothing changed.
goto :FAIL

:ERR_CONTENT
echo      The archive is missing required files. Aborted, nothing changed.
goto :FAIL

:ERR_COPY
echo      Copy failed, rolling back from backup...
rd /s /q "%RIMENEW%" 2>nul
if exist "%BACKUP%" robocopy "%BACKUP%" "%RIMENEW%" /e /nfl /ndl /njh /njs /r:1 /w:1 >nul
goto :FAIL
:ERR_NOHASH
echo.
echo      Cannot compute SHA-256 of the archive (PowerShell Get-FileHash failed).
echo      Aborted for safety, nothing changed.
goto :FAIL

:ERR_NOHASH_NOURL
echo.
echo      Internal error: no download URL was recorded, cannot fetch the checksum.
echo      Please report this. Nothing changed.
goto :FAIL

:ERR_NOHASH_CURL
echo.
echo      Could not download the checksum file:
echo          %USED_URL%.sha256
echo      Network blocked, or the release asset is missing.
echo      Nothing changed. Retry later, or pass the hash from the release page:
echo          set KEKE_SHA256=the64charhexfromthereleasepage
echo          (then run this script again in the same window)
goto :FAIL

:ERR_NOHASH_EMPTY
echo.
echo      The checksum file was downloaded but contains no usable hash:
echo          %USED_URL%.sha256
echo      Nothing changed. Retry later, or pass KEKE_SHA256 manually.
goto :FAIL

:NO_APPDATA
echo 错误：读不到 APPDATA 环境变量，无法确定 Rime 目录，脚本退出。
goto :FAIL

:FAIL
del /f /q "%LISTF%" >nul 2>&1
echo.
echo 本次更新没有完成。按任意键关闭窗口。
pause >nul
endlocal
exit /b 1
:KEEP_FILE
set "KF=%~1"
set "KN=%~nx1"
rem keke_wubi_pinyin.schema.yaml 是独立方案，不在保护范围，强制跟随新版
if /i "%KN%"=="keke_wubi_pinyin.schema.yaml" goto :eof
if exist "%TMP_DIR%\Rime-KeKeWubi-main\%KN%" (
  fc /b "%KF%" "%TMP_DIR%\Rime-KeKeWubi-main\%KN%" >nul 2>&1
  if errorlevel 1 (
    copy /y "%TMP_DIR%\Rime-KeKeWubi-main\%KN%" "%TMP_DIR%\upstream\%KN%" >nul
    copy /y "%KF%" "%TMP_DIR%\Rime-KeKeWubi-main\%KN%" >nul
    echo       保留 %KN% ，你改过的版本，新版另存为 %KN%.new
  ) else (
    echo       %KN% 与新版一致，直接用新版
  )
) else (
  copy /y "%KF%" "%TMP_DIR%\Rime-KeKeWubi-main\%KN%" >nul
  echo       保留 %KN%
)
goto :eof
