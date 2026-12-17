# Hosting uni-erp on a Windows server

`setup.ps1` turns a Windows server into a running site. It installs everything and builds the website. It sets up the
database, runs the app and web server as Windows services that start on boot, opens the firewall and schedules nightly
backups. It is safe to run again.

---

## Step 0. Decide the address

| | Address people type | Needs | HTTPS (padlock) |
|---|---|---|---|
| **A. Recommended** | `https://erp.yourdomain.com` | ports **80 and 443** free on the server | Yes, automatic and free |
| **B. Your own port** | `http://erp.yourdomain.com:8080` | any one free port (8080 is an example) | No: passwords travel unencrypted |

To see whether 80/443 are already used (for example by another website in IIS), run in PowerShell:

```powershell
Get-NetTCPConnection -State Listen -LocalPort 80,443 -ErrorAction SilentlyContinue
```

No output means they are free: use **A**. If something is listed and must stay, use **B**, or ask for help putting
uni-erp behind the existing web server so it can still have HTTPS.

---

## Step 1. What gets installed

| Software | Version | Installed by | Used for |
|---|---|---|---|
| Git for Windows | latest | **you** (step 4) | downloading and updating the code |
| Node.js | newest LTS from nodejs.org | setup script | running the app and building the website |
| MongoDB Community Server | 8.0.8 (the .msi updates itself within 8.0) | setup script | the database, as the Windows service `MongoDB` |
| MongoDB Database Tools | 100.10.0 | setup script | `mongodump` / `mongorestore` for backups |
| NSSM | 2.24 | setup script | running the app and Caddy as Windows services |
| Caddy | latest 2.x | setup script | web server; gets the HTTPS certificate in option A |

The server needs **Windows Server 2022 or 2025** (or Windows 11), because those are what MongoDB 8.0 supports. Run
`winver` to check. It also needs internet access during setup.

---

## Step 2. Files to bring that are not on GitHub

| File | Needed? | Where it goes on the server |
|---|---|---|
| `.env` (settings) | **Do not copy** your PC's `.env`. The setup creates a new one with a new random secret. | created at `C:\apps\uni-erp\uni-erp-backend\.env` |
| Old portal's MySQL dump (`.sql`) | Only if you are bringing over the old portal's data | `C:\apps\import\dump.sql` |
| Old portal's student photo folder | Only if you are bringing over old data with photos | `C:\apps\import\photos\` |
| Data already in MongoDB on your PC | Only if you already imported or entered real data on your PC and want **that** copy | see "Moving data from your PC" below |

Do one or the other: import the `.sql` on the server, **or** move the data from your PC. Do not do both.

Copy files to the server with Remote Desktop (copy on your PC, paste in the server's File Explorer), or with a USB
stick or a shared folder.

### Moving data from your PC (only if you choose that)

On **your PC**, with MongoDB Database Tools installed:

```powershell
mongodump --db uni-erp --gzip --archive=C:\temp\uni-erp.gz
```

Copy `C:\temp\uni-erp.gz` **and** your PC's `uni-erp-backend\uploads` folder (photos and templates) to the server's
`C:\apps\import\`. After the setup (step 6), on the **server**:

```powershell
C:\apps\uni-erp\deploy\windows\bin\mongorestore.exe --gzip --archive=C:\apps\import\uni-erp.gz --drop
Copy-Item C:\apps\import\uploads\* C:\apps\uni-erp\uni-erp-backend\uploads -Recurse -Force
Restart-Service uni-erp
```

Your PC's user accounts and passwords come along with the data.

---

## Step 3. Point your GoDaddy domain at the server

1. Find the server's **public IP**. Either look in your hosting provider's control panel, or run this on the server:
   `Invoke-RestMethod https://api.ipify.org`
2. Sign in at **godaddy.com**, open **My Products**, find your domain and click **DNS** (or *Manage DNS*).
3. Click **Add New Record** and fill it in:
   - **Type:** `A`
   - **Name:** `erp` for `erp.yourdomain.com`, or `@` to use the bare `yourdomain.com`
   - **Value:** the server's public IP
   - **TTL:** 1/2 hour (or the default)
4. Click **Save**. If an `A` record with the same name already exists, edit that one instead of adding a second.
5. Wait 5 to 30 minutes, then check from any PC. It should show your server's IP:
   `nslookup erp.yourdomain.com`

Also open the port(s) in your **hosting provider's** firewall or network settings if it has one (Azure, AWS, most VPS
panels): **80 and 443** for option A, or **your chosen port** for option B. The setup opens them in Windows itself.

---

## Step 4. Install Git

On the server, open **PowerShell as Administrator** (right-click PowerShell, then *Run as administrator*) and paste
this. It downloads the latest Git for Windows from GitHub; Windows Server has no `winget`.

```powershell
[Net.ServicePointManager]::SecurityProtocol = 'Tls12'; $ProgressPreference = 'SilentlyContinue'
$git = (Invoke-RestMethod https://api.github.com/repos/git-for-windows/git/releases/latest).assets | Where-Object name -like 'Git-*-64-bit.exe'
Invoke-WebRequest $git.browser_download_url -OutFile "$env:TEMP\git-setup.exe" -UseBasicParsing
Start-Process "$env:TEMP\git-setup.exe" '/VERYSILENT /NORESTART' -Wait
```

It finishes silently after a minute or two. **Close PowerShell and open it again as Administrator.**

## Step 5. Download the code

```powershell
mkdir C:\apps -Force; cd C:\apps
git clone https://github.com/OjalSingh/uni-erp
```

Put any files from step 2 in `C:\apps\import\` now.

## Step 6. Run the setup

Choose the line that matches your choice in step 0, and add `-ImportSql C:\apps\import\dump.sql` if you are importing the
old portal's data.

**Option A** (HTTPS on 80/443):

```powershell
powershell -ExecutionPolicy Bypass -File C:\apps\uni-erp\deploy\windows\setup.ps1 -Domain erp.yourdomain.com
```

**Option B** (your own port, for example 8080):

```powershell
powershell -ExecutionPolicy Bypass -File C:\apps\uni-erp\deploy\windows\setup.ps1 -Domain erp.yourdomain.com -Port 8080
```

The setup takes 5 to 15 minutes and prints each of its 9 steps.

- If it stops saying Node.js was not found, close PowerShell, open it again as Administrator and run the same line again.
- If it says the app's port 5000 is in use, add `-AppPort 5050` (or another free port).

## Step 7. Old photos (only if you imported the `.sql`)

```powershell
cd C:\apps\uni-erp\uni-erp-backend
npm run import-photos -- "C:\apps\import\photos"            # shows how many photos match, changes nothing
npm run import-photos -- "C:\apps\import\photos" --apply    # copies and links them
```

## Step 8. Secure it straight away

1. Open the site and sign in as **admin / admin@12345**. Change that password at once.
2. Delete or disable the demo login **center1001** (password `center@12345`) and any test logins the setup printed that
   you do not need.
3. If you imported the `.sql`: hand out the passwords in `C:\apps\uni-erp\uni-erp-backend\import-output\new-passwords.csv`,
   then delete that file.
4. Never run `npm run seed` on this server again: it resets the admin password to `admin@12345`.

## Step 9. Test from outside

On your phone, using **mobile data rather than the office Wi-Fi**, open the address from step 0. In option A, the first
visit can take up to a minute while the HTTPS certificate is fetched.

---

## Updating to the latest code

After changes are merged on GitHub:

```powershell
powershell -ExecutionPolicy Bypass -File C:\apps\uni-erp\deploy\windows\update.ps1
```

This never touches the database, uploads or `.env`.

## Day to day

| What | Where or how |
|---|---|
| App log | `C:\apps\uni-erp\logs\app.log` |
| Web server log | `C:\apps\uni-erp\logs\caddy.log` |
| Settings | `C:\apps\uni-erp\uni-erp-backend\.env` (run `Restart-Service uni-erp` after editing) |
| Services | `uni-erp`, `caddy` and `MongoDB` in *services.msc* |
| Backups | `C:\backups\uni-erp` every night at 02:00, kept 14 days. Copy them off the server regularly. |
| Restore a backup | `C:\apps\uni-erp\deploy\windows\bin\mongorestore.exe --gzip --archive=C:\backups\uni-erp\db-YYYY-MM-DD.gz --drop` |

## If something goes wrong

- **"Port(s) ... already used by: System"**: IIS or another web server is using that port. Pick another one with
  `-Port`, or stop IIS if nothing needs it: `Stop-Service W3SVC; Set-Service W3SVC -StartupType Disabled`.
- **The site works on the server but not from outside**: check the GoDaddy A record (`nslookup`), the hosting
  provider's firewall, and `logs\caddy.log`.
- **No padlock / certificate error in option A**: DNS must point here and ports 80 and 443 must be reachable from the
  internet. Read `logs\caddy.log`.
- **The app did not start**: read `logs\app.log`. The most common cause is MongoDB not running (`Start-Service MongoDB`).
