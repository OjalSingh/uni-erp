<#
  Sets up and starts uni-erp on a Windows server. Safe to run again: it only adds what is missing.

  Run in PowerShell as Administrator, from the cloned repo:
    powershell -ExecutionPolicy Bypass -File C:\apps\uni-erp\deploy\windows\setup.ps1 -Domain erp.example.com

  -Domain     the site's domain (its DNS A record must point at this server). Leave it out to use the server's IP.
  -Port       serve the site on this port instead of 80/443, as plain http (for example 8080: http://erp.example.com:8080).
              Automatic HTTPS needs ports 80 and 443, so leave this out when they are free.
  -AppPort    the internal port the app itself listens on (default 5000; never opened to the internet)
  -BackupDir  where nightly database backups go (default C:\backups\uni-erp)
  -ImportSql  path to the old MySQL dump; imported once, only on a brand-new database
#>
param(
  [string]$Domain = "",
  [int]$Port = 0,
  [int]$AppPort = 5000,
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
# Windows Server has no winget, so everything is downloaded straight from the official sites
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ProgressPreference = "SilentlyContinue"   # the progress bar makes downloads in Windows PowerShell very slow
New-Item -ItemType Directory -Force $Tools, $Logs | Out-Null
$Temp = Join-Path $env:TEMP "uni-erp-setup"
New-Item -ItemType Directory -Force $Temp | Out-Null
function Download($url, $file) {
  Write-Host "  downloading $url"
  try { Invoke-WebRequest $url -OutFile $file -UseBasicParsing } catch { Fail "Could not download $url ($($_.Exception.Message)). Check the server's internet connection." }
}
function InstallMsi($file, [string]$extra = "") {
  $p = Start-Process msiexec.exe -ArgumentList "/i `"$file`" /qn /norestart $extra" -Wait -PassThru
  if ($p.ExitCode -ne 0 -and $p.ExitCode -ne 3010) { Fail "Installing $file failed (msiexec exit code $($p.ExitCode))" }
}

# Node.js (latest LTS)
RefreshPath
if (-not (Get-Command node -ErrorAction SilentlyContinue)) {
  $lts = (Invoke-RestMethod "https://nodejs.org/dist/index.json" -UseBasicParsing) | Where-Object { $_.lts } | Select-Object -First 1
  $msi = Join-Path $Temp "node.msi"
  Download "https://nodejs.org/dist/$($lts.version)/node-$($lts.version)-x64.msi" $msi
  InstallMsi $msi
  RefreshPath
} else { Write-Host "  node: already installed" }

# MongoDB server, installed as the Windows service "MongoDB" (the .msi updates itself within the 8.0 series)
if (-not (Get-Service MongoDB -ErrorAction SilentlyContinue)) {
  $msi = Join-Path $Temp "mongodb.msi"
  Download "https://fastdl.mongodb.org/windows/mongodb-windows-x86_64-8.0.8-signed.msi" $msi
  InstallMsi $msi 'ADDLOCAL="ServerService" SHOULD_INSTALL_COMPASS="0"'
} else { Write-Host "  MongoDB: already installed" }

# mongodump, for the nightly backup
$mongodump = Get-ChildItem "C:\Program Files\MongoDB\Tools", $Tools -Recurse -Filter mongodump.exe -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $mongodump) {
  $zip = Join-Path $Temp "dbtools.zip"
  try {
    Invoke-WebRequest "https://fastdl.mongodb.org/tools/db/mongodb-database-tools-windows-x86_64-100.10.0.zip" -OutFile $zip -UseBasicParsing
    Expand-Archive $zip (Join-Path $Temp "dbtools") -Force
    Get-ChildItem (Join-Path $Temp "dbtools") -Recurse -Include mongodump.exe, mongorestore.exe | Copy-Item -Destination $Tools -Force
    $mongodump = Get-Item (Join-Path $Tools "mongodump.exe")
  } catch { Write-Host "  could not get mongodump; backups will be skipped" -ForegroundColor Yellow }
}

# NSSM (runs the app and Caddy as services)
$nssm = Join-Path $Tools "nssm.exe"
if (-not (Test-Path $nssm)) {
  $zip = Join-Path $Temp "nssm.zip"
  Download "https://nssm.cc/release/nssm-2.24.zip" $zip
  Expand-Archive $zip (Join-Path $Temp "nssm") -Force
  Copy-Item (Join-Path $Temp "nssm\nssm-2.24\win64\nssm.exe") $nssm
}

# Caddy (web server with automatic HTTPS)
$caddy = Join-Path $Tools "caddy.exe"
if (-not (Test-Path $caddy)) { Download "https://caddyserver.com/api/download?os=windows&arch=amd64" $caddy }

$node = ExePath "node"
if (-not $node -and (Test-Path "C:\Program Files\nodejs\node.exe")) { $node = "C:\Program Files\nodejs\node.exe" }
if (-not $node) { Fail "Node.js was not found after installing. Close PowerShell, open it again as Administrator and rerun." }
# The website build (Vite) needs Node 20.19+ or 22.12+; an older Node already on the server is not replaced automatically
$nodeVersion = [version]((& $node --version).TrimStart("v"))
if (($nodeVersion.Major -lt 20) -or ($nodeVersion.Major -eq 20 -and $nodeVersion.Minor -lt 19) -or ($nodeVersion.Major -eq 21) -or ($nodeVersion.Major -eq 22 -and $nodeVersion.Minor -lt 12)) {
  Fail "This server has Node.js v$nodeVersion, which is too old (22.12 or newer is needed). Uninstall Node.js in Settings > Apps, close and reopen PowerShell as Administrator, delete the node_modules folders in uni-erp-frontend and uni-erp-backend, and run this again: it then installs the current version."
}
$mongo = Get-Service MongoDB -ErrorAction SilentlyContinue
if (-not $mongo) { Fail "The MongoDB service was not found after installing. See $Temp and deploy\windows\README.md." }
if ($mongo.Status -ne "Running") { Start-Service MongoDB }
Set-Service MongoDB -StartupType Automatic
Write-Host "  node $(& $node --version), MongoDB service running, NSSM and Caddy ready"

Step "2/9 Installing packages and building the website"
$npm = Join-Path (Split-Path $node) "npm.cmd"
# npm install rather than npm ci: it also repairs a package-lock.json that has fallen behind package.json
Push-Location $Frontend; Run $npm @("install", "--no-audit", "--no-fund"); Run $npm @("run", "build"); Pop-Location
Push-Location $Backend;  Run $npm @("install", "--omit=dev", "--no-audit", "--no-fund"); Pop-Location

Step "3/9 Writing uni-erp-backend\.env (kept as it is if it already exists)"
$envFile = Join-Path $Backend ".env"
if (Test-Path $envFile) {
  Write-Host "  .env exists: not changed"
} else {
  $bytes = New-Object byte[] 48
  [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
  $secret = -join ($bytes | ForEach-Object { $_.ToString("x2") })
  if ($Port -gt 0) {
    if ($Domain) { $hostPart = $Domain } else { $hostPart = "localhost" }
    $origin = "http://${hostPart}:$Port"
  } elseif ($Domain) { $origin = "https://$Domain" } else { $origin = "http://localhost" }
  @(
    "PORT=$AppPort",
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
$appBusy = Get-NetTCPConnection -State Listen -LocalPort $AppPort -ErrorAction SilentlyContinue |
  Where-Object { (Get-Process -Id $_.OwningProcess -ErrorAction SilentlyContinue).ProcessName -ne "node" }
if ($appBusy) { Fail "Port $AppPort is already used by another program. Run again with a free one, for example -AppPort 5050 (if uni-erp-backend\.env already exists, also set PORT=5050 in it)." }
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
  try { $ok = (Invoke-WebRequest "http://127.0.0.1:$AppPort/api/test" -UseBasicParsing -TimeoutSec 3).StatusCode -eq 200 } catch { }
}
if (-not $ok) { Fail "The app did not start. Read $Logs\app.log for the reason." }
Write-Host "  app answering on http://127.0.0.1:$AppPort"

if ($Port -gt 0) { $webPorts = @($Port) } else { $webPorts = @(80, 443) }
Step "6/9 Web server (Caddy) on port(s) $($webPorts -join ', ')"
$busy = Get-NetTCPConnection -State Listen -LocalPort $webPorts -ErrorAction SilentlyContinue |
  Where-Object { (Get-Process -Id $_.OwningProcess -ErrorAction SilentlyContinue).ProcessName -ne "caddy" }
if ($busy) {
  $who = ($busy | ForEach-Object { (Get-Process -Id $_.OwningProcess -ErrorAction SilentlyContinue).ProcessName } | Sort-Object -Unique) -join ", "
  Fail "Port(s) $($webPorts -join ', ') already used by: $who (IIS shows up as 'System'). Choose a free port with -Port, or stop that program (for IIS: Stop-Service W3SVC; Set-Service W3SVC -StartupType Disabled), and run this again."
}
if ($Port -gt 0) { if ($Domain) { $site = "http://${Domain}:$Port" } else { $site = "http://:$Port" } }
elseif ($Domain) { $site = $Domain } else { $site = ":80" }
$caddyDir = Join-Path $Repo "deploy\windows\caddy"
New-Item -ItemType Directory -Force $caddyDir | Out-Null
$caddyfile = Join-Path $caddyDir "Caddyfile"
@(
  "$site {",
  "    request_body {",
  "        max_size 10MB",
  "    }",
  "    encode gzip",
  "    reverse_proxy 127.0.0.1:$AppPort",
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

Step "7/9 Firewall: opening port(s) $($webPorts -join ', ') only"
foreach ($port in $webPorts) {
  $name = "uni-erp web $port"
  if (-not (Get-NetFirewallRule -DisplayName $name -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -DisplayName $name -Direction Inbound -Protocol TCP -LocalPort $port -Action Allow | Out-Null
  }
}
Write-Host "  done (MongoDB 27017 and the app's $AppPort stay closed to the internet)"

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
$listening = Get-NetTCPConnection -State Listen -LocalPort $webPorts[0] -ErrorAction SilentlyContinue
if ((Get-Service caddy).Status -eq "Running" -and $listening) { Write-Host "  Caddy is running and listening on port $($webPorts[0])" }
else { Write-Host "  Caddy is not listening yet; read $Logs\caddy.log" -ForegroundColor Yellow }

Write-Host ""
Write-Host "Done." -ForegroundColor Green
if ($Port -gt 0) {
  if ($Domain) { Write-Host "  Site: http://${Domain}:$Port" } else { Write-Host "  Site: http://<this server's IP>:$Port" }
  Write-Host "  Plain http: logins are not encrypted. For HTTPS, ports 80 and 443 must be free; then rerun without -Port."
} elseif ($Domain) {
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
