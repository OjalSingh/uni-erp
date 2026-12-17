# Nightly backup: the database (mongodump) and the uploaded photos/templates. Keeps 14 days. Scheduled by setup.ps1.
param([Parameter(Mandatory)][string]$BackupDir, [Parameter(Mandatory)][string]$Mongodump)

$Repo = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$day = Get-Date -Format "yyyy-MM-dd"
New-Item -ItemType Directory -Force $BackupDir | Out-Null

& $Mongodump --uri "mongodb://127.0.0.1:27017/uni-erp" --gzip --archive="$BackupDir\db-$day.gz"
robocopy (Join-Path $Repo "uni-erp-backend\uploads") (Join-Path $BackupDir "uploads") /MIR /NFL /NDL /NJH /NJS | Out-Null

Get-ChildItem $BackupDir -Filter "db-*.gz" | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-14) } | Remove-Item -Force
