@echo off
setlocal
cd /d "%~dp0"

rem ============================================================
rem  One-click release for wPlayer (zhiyinge)
rem  Double-click to run, or pass args from a terminal:
rem
rem  (no args) ......... patch bump: 1.0.0 -> 1.0.1, build +1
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

powershell -NoProfile -ExecutionPolicy Bypass -File "tool\release.ps1" %*
if errorlevel 1 echo [FAILED] Build failed, check the messages above.
if not errorlevel 1 echo [OK] Artifacts ready in "updates". Push tag v^<version^> to publish via GitHub Actions.
if not defined RELEASE_NOPAUSE pause
