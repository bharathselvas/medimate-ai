$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot

if (-not (Test-Path ".venv\Scripts\python.exe")) {
    python -m venv .venv
}

.\.venv\Scripts\python.exe -m pip install -r backend\requirements.txt

if (-not (Test-Path "backend\.env")) {
    .\.venv\Scripts\python.exe -c "import secrets, pathlib; src=pathlib.Path('backend/.env.example').read_text(); pathlib.Path('backend/.env').write_text(src.replace('replace-with-a-long-random-secret', secrets.token_hex(32)))"
}

Push-Location frontend
try {
    npm ci
    npm run build
} finally {
    Pop-Location
}

Set-Location backend
& "..\.venv\Scripts\uvicorn.exe" app.main:app --host 127.0.0.1 --port 8000
