#!/bin/bash
# Drive the Parallels "Windows 11" VM from macOS (no SSH needed).
#   scripts/vm.sh run "<cmd line>" [timeout]   run in the logged-in user's session (sees \\Mac\QueBit, can open windows)
#   scripts/vm.sh sync                          mirror windows/ and the shared test fixtures to C:\src\QueBit
#   scripts/vm.sh build                         sync, run core tests, build the app (Release)
#   scripts/vm.sh bench [args]                  run the scripted stress test and print its summary
#   scripts/vm.sh shot <file.png>               screenshot of the VM screen
# Needs: the project folder shared as "QueBit" and the .NET 10 SDK in the VM. prlctl exec runs as SYSTEM, so
# user-session commands go through a one-off scheduled task.
set -euo pipefail
VM="${QUEBIT_VM:-Windows 11}"
USER_NAME="${QUEBIT_VM_USER:-$( (prlctl exec "$VM" cmd /c "query user" 2>/dev/null || true) | awk 'NR==2{print $1}' | tr -d '>')}"
DOTNET='"C:\Program Files\dotnet\dotnet.exe"'
EXE='C:\src\QueBit\windows\src\QueBit.App\bin\Release\net10.0-windows\QueBit.exe'

run() {
  local cmd="$1" timeout="${2:-600}" id
  # Unique files per run: an app started with `start` inherits the redirected output and keeps it open.
  id="$(date +%s)$RANDOM"
  local out="C:\\Users\\Public\\qb-$id.out" done="C:\\Users\\Public\\qb-$id.done" job="C:\\Users\\Public\\qb-$id.cmd"
  prlctl resume "$VM" >/dev/null 2>&1 || true
  local b64
  b64=$(printf '@echo off\r\n(%s) > %s 2>&1\r\necho %%errorlevel%% > %s\r\n' "$cmd" "$out" "$done" | base64)
  prlctl exec "$VM" powershell -NoProfile -Command "[IO.File]::WriteAllBytes('$job',[Convert]::FromBase64String('$b64'))" >/dev/null
  prlctl exec "$VM" cmd /c "schtasks /create /f /tn QBJob /sc once /st 23:59 /ru $USER_NAME /it /tr $job >nul && schtasks /run /tn QBJob >nul"
  for ((i = 0; i < timeout; i += 2)); do
    prlctl exec "$VM" cmd /c "if exist $done (exit 0) else (exit 1)" >/dev/null 2>&1 && break
    sleep 2
  done
  prlctl exec "$VM" cmd /c "type $out & del /q $job $done 2>nul & del /q $out 2>nul"
}

SYNC='robocopy \\Mac\QueBit\windows C:\src\QueBit\windows /MIR /XD bin obj .vs /NFL /NDL /NJH /NP >nul & robocopy \\Mac\QueBit\QueBitCore\Tests\QueBitCoreTests\Fixtures C:\src\QueBit\QueBitCore\Tests\QueBitCoreTests\Fixtures /MIR /NFL /NDL /NJH /NP >nul'

case "${1:-}" in
  run) run "$2" "${3:-600}" ;;
  sync) run "$SYNC" ;;
  build) run "$SYNC & cd /d C:\src\QueBit\windows & $DOTNET test tests\QueBit.Core.Tests -v q --nologo & $DOTNET build src\QueBit.App -c Release -v q --nologo" 900 ;;
  bench) shift; run "start \"\" /wait $EXE --bench --exit $* & type %LOCALAPPDATA%\QueBit\perf.log" 300 | sed -n '/SUMMARY/,$p' ;;
  shot) prlctl capture "$VM" --file "$2" ;;
  *) sed -n '2,10p' "$0"; exit 1 ;;
esac
