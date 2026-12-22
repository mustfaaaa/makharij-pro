@echo off
rem Runs MakharijPro on this laptop: the FastAPI backend on port 8000 and the
rem Flutter web app on port 5173, then opens the app in the browser.
rem Double-click this file, or run it from a terminal in the repository folder.
rem Close the two windows it opens to stop everything.

setlocal
cd /d "%~dp0"
set "PY=%~dp0backend\.venv\Scripts\python.exe"

if not exist "%PY%" (
  echo The backend's Python environment is missing. Create it once with:
  echo   cd backend
  echo   python -m venv .venv
  echo   .venv\Scripts\pip install -r requirements.txt
  pause
  exit /b 1
)

if not exist "backend\serviceAccountKey.json" (
  echo NOTE: backend\serviceAccountKey.json is missing.
  echo       Qaida, Tajweed lookup and Qari audio work without it, but recitation
  echo       checking, history and progress need it. See README.md, Quick start.
  echo.
)

if not exist "frontend\build\web\index.html" (
  echo Building the web app once. This takes a few minutes...
  pushd frontend
  call flutter build web --release
  popd
  git checkout -- frontend/analysis_options.yaml 2>nul
)

rem A server that already answers is left as it is, so running this file twice is safe.
rem To restart the backend (after adding a key), close its window first.
rem 0.0.0.0 lets a phone on the same Wi-Fi reach it, as well as this laptop.
curl -s -o nul http://127.0.0.1:8000/health
if errorlevel 1 (
  start "MakharijPro backend" cmd /k ""%PY%" -m uvicorn app.main:app --app-dir backend --host 0.0.0.0 --port 8000"
) else (
  echo The backend is already running.
)
curl -s -o nul http://127.0.0.1:5173/
if errorlevel 1 (
  start "MakharijPro app" cmd /k ""%PY%" -m http.server 5173 --directory frontend\build\web --bind 127.0.0.1"
) else (
  echo The app server is already running.
)

echo Waiting for the backend to load its models...
for /l %%i in (1,1,60) do (
  curl -s -o nul http://127.0.0.1:8000/health && goto ready
  timeout /t 2 /nobreak >nul
)
echo The backend did not answer within two minutes. Check the "MakharijPro backend" window.
pause
exit /b 1

:ready
echo Backend is ready. Opening the app...
start "" http://localhost:5173
endlocal
