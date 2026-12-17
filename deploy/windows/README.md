# Hosting uni-erp on a Windows server

`setup.ps1` turns a Windows server into a running site. It installs what is needed and builds the website. It sets up the
database, runs the app and the web server as Windows services that start on boot, gets an HTTPS certificate, opens the
firewall and schedules nightly backups. It is safe to run again.

## What you need

- A Windows server (Windows Server 2022/2025 or Windows 11, which MongoDB 8.0 supports) where you can sign in as
  Administrator. The setup downloads Node.js, MongoDB, NSSM and Caddy itself, so the server needs internet access.
- A domain or subdomain for the site, such as `erp.yourdomain.com`. In your domain's DNS settings, add an **A record**
  that points to the server's public IP. You can start without a domain and add it later.
- Ports **80 and 443** open to the internet. If the server is with a cloud provider (Azure, AWS, a VPS host), also open
  them in that provider's firewall or network settings.

## 1. Install Git and download the code

Open **PowerShell as Administrator** (right-click PowerShell, then *Run as administrator*) and install Git with this
(it downloads the latest Git for Windows from GitHub; Windows Server has no `winget`):

```powershell
[Net.ServicePointManager]::SecurityProtocol = 'Tls12'; $ProgressPreference = 'SilentlyContinue'
$git = (Invoke-RestMethod https://api.github.com/repos/git-for-windows/git/releases/latest).assets | Where-Object name -like 'Git-*-64-bit.exe'
Invoke-WebRequest $git.browser_download_url -OutFile "$env:TEMP\git-setup.exe" -UseBasicParsing
Start-Process "$env:TEMP\git-setup.exe" '/VERYSILENT /NORESTART' -Wait
```

**Close PowerShell and open it again as Administrator**, then run:

```powershell
mkdir C:\apps -Force
cd C:\apps
git clone https://github.com/OjalSingh/uni-erp
```

## 2. Run the setup

With a domain:

```powershell
powershell -ExecutionPolicy Bypass -File C:\apps\uni-erp\deploy\windows\setup.ps1 -Domain erp.yourdomain.com
```

With no domain yet (plain http on the server's IP):

```powershell
powershell -ExecutionPolicy Bypass -File C:\apps\uni-erp\deploy\windows\setup.ps1
```

To bring over the old MySQL data at the same time, add `-ImportSql C:\path\to\dump.sql`. This works only on the first
run, while the database is still empty.

If the script stops saying Node.js was not found, close PowerShell, open it again as Administrator and run the same command
again. Windows sometimes needs a fresh window to see newly installed programs.

## 3. Secure it straight away

1. Open the site and sign in as **admin / admin@12345**. Change that password at once.
2. Delete or disable the demo login **center1001** (password `center@12345`) and any test logins the setup printed that
   you do not need.
3. If you imported old data, hand out the passwords in `uni-erp-backend\import-output\new-passwords.csv`, then delete
   that file.

Never run `npm run seed` on the live server again: it resets the admin password to `admin@12345`.

## Updating to the latest code

After changes are merged on GitHub:

```powershell
powershell -ExecutionPolicy Bypass -File C:\apps\uni-erp\deploy\windows\update.ps1
```

## Day to day

| What | Where or how |
|---|---|
| App log | `C:\apps\uni-erp\logs\app.log` |
| Web server log | `C:\apps\uni-erp\logs\caddy.log` |
| Settings | `C:\apps\uni-erp\uni-erp-backend\.env` (restart the app after editing) |
| Restart the app | `Restart-Service uni-erp` |
| Services | `uni-erp`, `caddy` and `MongoDB` in *services.msc* |
| Backups | `C:\backups\uni-erp` every night at 02:00, kept 14 days. Copy them off the server regularly. |
| Restore a backup | `mongorestore --gzip --archive=C:\backups\uni-erp\db-YYYY-MM-DD.gz --drop` |

## If something goes wrong

- **"Port 80 or 443 is already used by: System"**: IIS is running. If nothing else on the server needs IIS, run
  `Stop-Service W3SVC; Set-Service W3SVC -StartupType Disabled` and run the setup again.
- **The site does not open from outside**: check the DNS A record, the provider's firewall (ports 80/443) and
  `logs\caddy.log`.
- **The app did not start**: read `logs\app.log`. The most common cause is MongoDB not running (`Start-Service MongoDB`).
