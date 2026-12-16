@echo off
setlocal DisableDelayedExpansion
set "oldcp="
for /f "tokens=2 delims=:" %%A in ('chcp') do for /f %%B in ("%%A") do set "oldcp=%%B"
chcp 65001 >nul
set "ps=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "ps=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
set "boot=%~dp0_app\Start-ArtCraftHidden.ps1"
if not exist "%ps%" goto :missingps
if not exist "%boot%" goto :missingfiles
if not exist "%~dp0_app\CadAsk.ps1" goto :missingfiles
rem Process-only setting. Never changes policy in the registry.
"%ps%" -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File "%boot%" -Target Check
if errorlevel 1 goto :blocked
start "" "%ps%" -NoLogo -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "%boot%" -Target App
if errorlevel 1 goto :launchfailed
set "rc=0"
goto :done

:missingps
echo Windows PowerShell 5.1을 찾지 못했어요. 설정 폴더의 처음 실행 안내.txt의 실행 환경을 확인해 주세요.
set "rc=2"
goto :failed

:missingfiles
echo 앱 파일이 빠졌어요. 압축 전체를 로컬 폴더에 푼 뒤 다시 실행해 주세요.
set "rc=3"
goto :failed

:blocked
echo.
echo PowerShell 사전 검사를 통과하지 못했어요. 위 오류와 설정 폴더의 처음 실행 안내.txt를 확인해 주세요.
echo 기관 PC에서 차단되면 담당자에게 문의하세요. PC의 실행 정책은 바꾸지 않았어요.
set "rc=4"
goto :failed

:launchfailed
echo 사전 검사는 통과했지만 앱 창을 열지 못했어요.
set "rc=5"
goto :failed

:failed
pause

:done
if defined oldcp chcp %oldcp% >nul
exit /b %rc%
