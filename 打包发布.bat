@echo off
setlocal
cd /d "%~dp0"

rem ============================================================
rem  One-click release for wPlayer (zhiyinge)
rem  Double-click to run: choose local build or publish to GitHub.
rem
rem  Optional args from a terminal:
rem
rem  (no args) ......... interactive menu: local build or GitHub publish
rem  -Publish .......... commit version bump, tag v<version>, push to GitHub
rem  -Bump minor ....... 1.0.0 -> 1.1.0, build +1
rem  -Bump major ....... 1.0.0 -> 2.0.0, build +1
rem  -Bump none ........ keep version name, build +1 (re-release)
rem  -Version 1.2.0 .... explicit version name, build +1
rem  -Notes "text" ..... release notes written to updates\version.json
rem  -Force ............ mark the update as forced
rem  -DryRun ........... preview the version change only, no build
rem
rem  Artifacts: updates\wplayer-<version>.apk + updates\version.json
rem  Publish: commit the version bump, tag v<version>, push tag to GitHub;
rem           the Release workflow builds and uploads both files to GitHub Releases.
rem ============================================================

if "%~1"=="" (
  powershell -NoProfile -ExecutionPolicy Bypass -File "tool\release.ps1" -Interactive
) else (
  powershell -NoProfile -ExecutionPolicy Bypass -File "tool\release.ps1" %*
)
set "RELEASE_EXIT=%ERRORLEVEL%"
if not "%RELEASE_EXIT%"=="0" echo [FAILED] Release failed, check the messages above.
if "%RELEASE_EXIT%"=="0" echo [OK] Done. Artifacts are in "updates".
if not defined RELEASE_NOPAUSE pause
exit /b %RELEASE_EXIT%
