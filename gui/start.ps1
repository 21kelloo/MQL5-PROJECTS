# Convenience launcher: starts the FastAPI backend and the Vite dev
# server in two separate windows. Run from anywhere; paths below are
# resolved relative to this script's own location.
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = Split-Path -Parent $root

Start-Process powershell -ArgumentList "-NoExit", "-Command", "cd '$repoRoot'; python -m uvicorn gui.backend.app:app --port 8000"
Start-Process powershell -ArgumentList "-NoExit", "-Command", "cd '$root\frontend'; npm run dev"

Write-Host "Backend starting on http://127.0.0.1:8000"
Write-Host "Frontend starting on http://localhost:5173"
