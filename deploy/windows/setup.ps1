<#
  Sets up and starts uni-erp on a Windows server. Safe to run again: it only adds what is missing.

  Run in PowerShell as Administrator, from the cloned repo:
    powershell -ExecutionPolicy Bypass -File C:\apps\uni-erp\deploy\windows\setup.ps1 -Domain erp.example.com

  -Domain     the site's domain (its DNS A record must point at this server). Leave it out to serve plain http on the server's IP.
  -BackupDir  where nightly database backups go (default C:\backups\uni-erp)
  -ImportSql  path to the old MySQL dump; imported once, only on a brand-new database
#>
param(
  [string]$Domain = "",
  [string]$BackupDir = "C:\backups\uni-erp",
  [string]$ImportSql = ""
)

$ErrorActionPreference = "Stop"
$Repo = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$Backend = Join-Path $Repo "uni-erp-backend"
$Frontend = Join-Path $Repo "uni-erp-frontend"
$Tools = Join-Path $Repo "deploy\windows\bin"      # git-ignored: nssm.exe and caddy.exe are copied here
$Logs = Join-Path $Repo "logs"

function Step($text) { Write-Host ""; Write-Host "== $text" -ForegroundColor Cyan }
function Fail($text) { Write-Host ""; Write-Host "STOPPED: $text" -ForegroundColor Red; exit 1 }
function Run($exe, [string[]]$argList) {
  & $exe @argList
  if ($LASTEXITCODE -ne 0) { Fail "'$exe $($argList -join ' ')' failed (exit code $LASTEXITCODE)" }
}
function RefreshPath {
  $env:Path = [Environment]::GetEnvironmentVariable("Path", "Machine") + ";" + [Environment]::GetEnvironmentVariable("Path", "User")
}
# A real file path for a command (winget puts symlinks for portable apps in the user's profile, which a service cannot rely on)
function ExePath($name) {
  $c = Get-Command $name -ErrorAction SilentlyContinue
  if (-not $c) { return $null }
  $item = Get-Item $c.Source
  if ($item.LinkType -and $item.Target) { return [string]($item.Target | Select-Object -First 1) }
  return $c.Source
}

# ---------------------------------------------------------------------------------------------
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) { Fail "Run PowerShell as Administrator (right-click PowerShell > Run as administrator)." }

Step "1/9 Installing Node.js, MongoDB, NSSM and Caddy (skipped if already installed)"
$packages = @(
  @{ Cmd = "node";  Id = "OpenJS.NodeJS.LTS" },
  @{ Cmd = "nssm";  Id = "NSSM.NSSM" },
  @{ Cmd = "caddy"; Id = "CaddyServer.Caddy" }
)
$haveWinget = [bool](Get-Command winget -ErrorAction SilentlyContinue)
foreach ($p in $packages) {
  if (Get-Command $p.Cmd -ErrorAction SilentlyContinue) { Write-Host "  $($p.Cmd): already installed"; continue }
  if (-not $haveWinget) { Fail "$($p.Cmd) is not installed and winget is not available. Install it by hand (see deploy\windows\README.md), then run this again." }
  Write-Host "  installing $($p.Id)..."
  winget install --id $p.Id -e --silent --accept-package-agreements --accept-source-agreements --scope machine
  if ($LASTEXITCODE -ne 0) { winget install --id $p.Id -e --silent --accept-package-agreements --accept-source-agreements }
  RefreshPath
}
if (-not (Get-Service MongoDB -ErrorAction SilentlyContinue)) {
  if (-not $haveWinget) { Fail "MongoDB is not installed. Install MongoDB Community Server (.msi, 'Install as a Service'), then run this again." }
  Write-Host "  installing MongoDB.Server..."
  winget install --id MongoDB.Server -e --silent --accept-package-agreements --accept-source-agreements
}
$mongodump = Get-ChildItem "C:\Program Files\MongoDB\Tools" -Recurse -Filter mongodump.exe -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $mongodump -and $haveWinget) {
  Write-Host "  installing MongoDB.DatabaseTools (for backups)..."
  winget install --id MongoDB.DatabaseTools -e --silent --accept-package-agreements --accept-source-agreements
  $mongodump = Get-ChildItem "C:\Program Files\MongoDB\Tools" -Recurse -Filter mongodump.exe -ErrorAction SilentlyContinue | Select-Object -First 1
}
RefreshPath

$node = ExePath "node"; $nssmSrc = ExePath "nssm"; $caddySrc = ExePath "caddy"
if (-not $node) { Fail "Node.js was not found after installing. Close PowerShell, open it again as Administrator and rerun." }
if (-not $nssmSrc) { Fail "NSSM was not found after installing. Close PowerShell, open it again as Administrator and rerun." }
if (-not $caddySrc) { Fail "Caddy was not found after installing. Close PowerShell, open it again as Administrator and rerun." }
$mongo = Get-Service MongoDB -ErrorAction SilentlyContinue
if (-not $mongo) { Fail "The MongoDB service was not found. Install MongoDB Community Server with 'Install MongoD as a Service' ticked." }
if ($mongo.Status -ne "Running") { Start-Service MongoDB }
Set-Service MongoDB -StartupType Automatic
Write-Host "  node $(& $node --version), MongoDB service running"

New-Item -ItemType Directory -Force $Tools, $Logs | Out-Null
$nssm = Join-Path $Tools "nssm.exe"; $caddy = Join-Path $Tools "caddy.exe"
if (-not (Test-Path $nssm)) { Copy-Item $nssmSrc $nssm }
if (-not (Test-Path $caddy)) { Copy-Item $caddySrc $caddy }

Step "2/9 Installing packages and building the website"
$npm = Join-Path (Split-Path $node) "npm.cmd"
Push-Location $Frontend; Run $npm @("ci"); Run $npm @("run", "build"); Pop-Location
Push-Location $Backend;  Run $npm @("ci", "--omit=dev"); Pop-Location

Step "3/9 Writing uni-erp-backend\.env (kept as it is if it already exists)"
$envFile = Join-Path $Backend ".env"
if (Test-Path $envFile) {
  Write-Host "  .env exists: not changed"
} else {
  $bytes = New-Object byte[] 48
  [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
  $secret = -join ($bytes | ForEach-Object { $_.ToString("x2") })
  if ($Domain) { $origin = "https://$Domain" } else { $origin = "http://localhost" }
  @(
    "PORT=5000",
    "MONGO_URI=mongodb://127.0.0.1:27017/uni-erp",
    "JWT_SECRET=$secret",
    "JWT_EXPIRES_IN=8h",
    "CLIENT_ORIGIN=$origin",
    "RESULT_REQUIRE_DOB=true",
    "NODE_ENV=production",
    "TRUST_PROXY=1"
  ) | Set-Content -Encoding ASCII $envFile
  Write-Host "  created with a new random JWT_SECRET"
}

Step "4/9 Preparing the database"
Push-Location $Backend
$users = & $node "src/is-seeded.js" | Select-Object -Last 1
if ($LASTEXITCODE -ne 0) { Pop-Location; Fail "Could not reach MongoDB at the MONGO_URI in .env" }
$fresh = ([int]$users -eq 0)
if ($fresh) {
  # The seed resets the admin password to the demo one, so it only ever runs on an empty database
  Run $npm @("run", "seed")
  if ($ImportSql) {
    if (-not (Test-Path $ImportSql)) { Pop-Location; Fail "SQL dump not found: $ImportSql" }
    Run $npm @("run", "import-sql", "--", $ImportSql, "--apply")
    Write-Host "  New passwords for imported users are in uni-erp-backend\import-output\new-passwords.csv. Hand them out, then delete the file." -ForegroundColor Yellow
  }
} else {
  Write-Host "  database already has $users users: seed skipped (it would reset the admin password)"
  if ($ImportSql) { Write-Host "  -ImportSql ignored: the database is not empty. See README 'Importing the old database' to re-import with --replace." -ForegroundColor Yellow }
}
Run $npm @("run", "seed-templates")
Pop-Location

Step "5/9 Running the app as the Windows service 'uni-erp'"
if (-not (Get-Service uni-erp -ErrorAction SilentlyContinue)) {
  Run $nssm @("install", "uni-erp", $node, "app.js")
}
Run $nssm @("set", "uni-erp", "AppDirectory", $Backend)
Run $nssm @("set", "uni-erp", "AppStdout", (Join-Path $Logs "app.log"))
Run $nssm @("set", "uni-erp", "AppStderr", (Join-Path $Logs "app.log"))
Run $nssm @("set", "uni-erp", "AppRotateFiles", "1")
Run $nssm @("set", "uni-erp", "AppRotateBytes", "10485760")
Run $nssm @("set", "uni-erp", "Start", "SERVICE_AUTO_START")
Run $nssm @("set", "uni-erp", "DependOnService", "MongoDB")
Restart-Service uni-erp -ErrorAction SilentlyContinue
if ((Get-Service uni-erp).Status -ne "Running") { Start-Service uni-erp }

$ok = $false
for ($i = 0; $i -lt 30 -and -not $ok; $i++) {
  Start-Sleep -Seconds 2
  try { $ok = (Invoke-WebRequest "http://127.0.0.1:5000/api/test" -UseBasicParsing -TimeoutSec 3).StatusCode -eq 200 } catch { }
}
if (-not $ok) { Fail "The app did not start. Read $Logs\app.log for the reason." }
Write-Host "  app answering on http://127.0.0.1:5000"

Step "6/9 Web server (Caddy) on ports 80/443"
$busy = Get-NetTCPConnection -State Listen -LocalPort 80, 443 -ErrorAction SilentlyContinue |
  Where-Object { (Get-Process -Id $_.OwningProcess -ErrorAction SilentlyContinue).ProcessName -ne "caddy" }
if ($busy) {
  $who = ($busy | ForEach-Object { (Get-Process -Id $_.OwningProcess -ErrorAction SilentlyContinue).ProcessName } | Sort-Object -Unique) -join ", "
  Fail "Port 80 or 443 is already used by: $who (IIS shows up as 'System'). Stop it (for IIS: Stop-Service W3SVC; Set-Service W3SVC -StartupType Disabled) and run this again."
}
if ($Domain) { $site = $Domain } else { $site = ":80" }
$caddyDir = Join-Path $Repo "deploy\windows\caddy"
New-Item -ItemType Directory -Force $caddyDir | Out-Null
$caddyfile = Join-Path $caddyDir "Caddyfile"
@(
  "$site {",
  "    request_body {",
  "        max_size 10MB",
  "    }",
  "    encode gzip",
  "    reverse_proxy 127.0.0.1:5000",
  "}"
) | Set-Content -Encoding ASCII $caddyfile
if (-not (Get-Service caddy -ErrorAction SilentlyContinue)) {
  Run $nssm @("install", "caddy", $caddy, "run", "--config", $caddyfile, "--adapter", "caddyfile")
}
Run $nssm @("set", "caddy", "AppDirectory", $caddyDir)
Run $nssm @("set", "caddy", "AppEnvironmentExtra", "XDG_DATA_HOME=$caddyDir\data", "XDG_CONFIG_HOME=$caddyDir\config")
Run $nssm @("set", "caddy", "AppStdout", (Join-Path $Logs "caddy.log"))
Run $nssm @("set", "caddy", "AppStderr", (Join-Path $Logs "caddy.log"))
Run $nssm @("set", "caddy", "Start", "SERVICE_AUTO_START")
Restart-Service caddy -ErrorAction SilentlyContinue
if ((Get-Service caddy).Status -ne "Running") { Start-Service caddy }

Step "7/9 Firewall: opening 80 and 443 only"
foreach ($port in 80, 443) {
  $name = "uni-erp web $port"
  if (-not (Get-NetFirewallRule -DisplayName $name -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -DisplayName $name -Direction Inbound -Protocol TCP -LocalPort $port -Action Allow | Out-Null
  }
}
Write-Host "  done (MongoDB 27017 and the app's 5000 stay closed to the internet)"

Step "8/9 Nightly backup at 02:00 to $BackupDir"
New-Item -ItemType Directory -Force $BackupDir | Out-Null
if ($mongodump) {
  $backupScript = Join-Path $Repo "deploy\windows\backup.ps1"
  $action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$backupScript`" -BackupDir `"$BackupDir`" -Mongodump `"$($mongodump.FullName)`""
  $trigger = New-ScheduledTaskTrigger -Daily -At 2am
  Register-ScheduledTask -TaskName "uni-erp backup" -Action $action -Trigger $trigger -User "SYSTEM" -RunLevel Highest -Force | Out-Null
  Write-Host "  scheduled (keeps the last 14 days)"
} else {
  Write-Host "  mongodump not found, so no backup was scheduled. Install MongoDB Database Tools and run this again." -ForegroundColor Yellow
}

Step "9/9 Checking the site"
Start-Sleep -Seconds 3
$listening = Get-NetTCPConnection -State Listen -LocalPort 80 -ErrorAction SilentlyContinue
if ((Get-Service caddy).Status -eq "Running" -and $listening) { Write-Host "  Caddy is running and listening on port 80" }
else { Write-Host "  Caddy is not listening yet; read $Logs\caddy.log" -ForegroundColor Yellow }

Write-Host ""
Write-Host "Done." -ForegroundColor Green
if ($Domain) {
  Write-Host "  Site: https://$Domain  (the HTTPS certificate is fetched on the first visit; this needs the domain's DNS pointing here and ports 80/443 open)"
} else {
  Write-Host "  Site: http://<this server's IP>  (plain http; rerun with -Domain once you have a domain to get HTTPS)"
}
if ($fresh) {
  Write-Host ""
  Write-Host "  NOW: sign in as admin / admin@12345 and change that password, then delete or disable the demo login center1001." -ForegroundColor Yellow
  Write-Host "  The seed also printed one-time test logins above; disable the ones you do not need." -ForegroundColor Yellow
}
Write-Host "  Logs: $Logs    Update later: deploy\windows\update.ps1"
