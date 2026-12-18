<#
  Pulls the latest code from GitHub, rebuilds and restarts the site. Never touches the database or .env.
  Run in PowerShell as Administrator:
    powershell -ExecutionPolicy Bypass -File C:\apps\uni-erp\deploy\windows\update.ps1
#>
$ErrorActionPreference = "Stop"
$Repo = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$envLine = Get-Content (Join-Path $Repo "uni-erp-backend\.env") | Where-Object { $_ -match '^PORT=' } | Select-Object -First 1
if ($envLine) { $AppPort = $envLine.Split("=")[1].Trim() } else { $AppPort = "5000" }
$npm = Join-Path (Split-Path (Get-Command node).Source) "npm.cmd"
function Run($exe, [string[]]$argList) {
  & $exe @argList
  if ($LASTEXITCODE -ne 0) { Write-Host "STOPPED: '$exe $($argList -join ' ')' failed" -ForegroundColor Red; exit 1 }
}

# npm install may have rewritten the lock files on this server; drop those local edits so the pull is clean
Push-Location $Repo
Run "git" @("checkout", "--", "uni-erp-frontend/package-lock.json", "uni-erp-backend/package-lock.json")
Run "git" @("pull", "--ff-only")
Pop-Location
Push-Location (Join-Path $Repo "uni-erp-frontend"); Run $npm @("install", "--no-audit", "--no-fund"); Run $npm @("run", "build"); Pop-Location
Push-Location (Join-Path $Repo "uni-erp-backend"); Run $npm @("install", "--omit=dev", "--no-audit", "--no-fund"); Run $npm @("run", "seed-templates"); Pop-Location
Restart-Service uni-erp

$ok = $false
for ($i = 0; $i -lt 30 -and -not $ok; $i++) {
  Start-Sleep -Seconds 2
  try { $ok = (Invoke-WebRequest "http://127.0.0.1:$AppPort/api/test" -UseBasicParsing -TimeoutSec 3).StatusCode -eq 200 } catch { }
}
if ($ok) { Write-Host "Updated and running." -ForegroundColor Green }
else { Write-Host "The app did not come back up. Read $Repo\logs\app.log" -ForegroundColor Red; exit 1 }
