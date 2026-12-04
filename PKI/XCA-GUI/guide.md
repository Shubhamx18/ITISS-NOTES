# HTTPS Website Lab (XCA + BIND9 + Apache2)

**Goal:** `rootca → subca → www.example.com`

## Your Values

- Linux IP: `172.30.61.19`
- Linux user: `shubham`
- Domain: `www.example.com`
- Folder: `/home/pki/PKI`

> If your IP or username is different, change it in every command below. Never type the `< >` symbols.

## Before You Start

- Linux (Ubuntu/Debian) and Windows with XCA, on the same network.
- `ping 172.30.61.19` works from Windows.
- In XCA: `rootca` signs `subca`, and `subca` signs `serverca`.
- `serverca` has CN `www.example.com` and SAN `DNS:www.example.com`, `DNS:example.com`, `IP:172.30.61.19`.

## Step 1: Export from XCA (Windows)

Export as **PEM**:

| From XCA | Save as |
|---|---|
| `rootca` certificate | `rootca.crt` |
| `subca` certificate | `subca.crt` |
| `serverca` certificate | `serverca.crt` |
| `serverca` private key | `serverca.key` (**encryption OFF**) |

Put these 4 files and `setup_bind_apache.sh` in one Windows folder.

## Step 2: Copy files to Linux (Windows PowerShell)

Open PowerShell **in that folder** and run:

```powershell
ssh -t shubham@172.30.61.19 "sudo mkdir -p /home/pki/PKI && sudo chown -R shubham:shubham /home/pki/PKI"
scp rootca.crt subca.crt serverca.crt serverca.key setup_bind_apache.sh shubham@172.30.61.19:/home/pki/PKI/
ssh shubham@172.30.61.19 "ls -lh /home/pki/PKI"
```

**Expected:** all 5 files are listed, each larger than 0 bytes.

> The first command only shows a password prompt and then closes. That is normal. It means the folder was created.

## Step 3: Run the script (Linux)

Log in to Linux from PowerShell:

```powershell
ssh shubham@172.30.61.19
```

Now you are on Linux. Run:

```bash
cd /home/pki/PKI
chmod +x setup_bind_apache.sh
sudo ./setup_bind_apache.sh
```

- Check that **Server IP address** shows `172.30.61.19`.
- Press **Enter** for every other default.
- Type `Y` at `Continue?`.

**Success looks like:**

```text
[ok] DNS forward lookup
[ok] DNS reverse lookup
[ok] HTTPS responds 200
[ok] TLS chain verifies
Setup complete. All tests passed.
```

Type `exit` to go back to Windows.

## Step 4: Set up Windows

1. Press `Windows + R`, type `certmgr.msc`, then import:
   - `rootca.crt` → **Trusted Root Certification Authorities → Certificates**
   - `subca.crt` → **Intermediate Certification Authorities → Certificates**
2. Open Notepad **as Administrator**, open `C:\Windows\System32\drivers\etc\hosts` (filter: All Files), and add at the bottom:

   ```text
   172.30.61.19  www.example.com example.com
   ```

3. Flush DNS:

   ```cmd
   ipconfig /flushdns
   ```

4. Close and reopen the browser, then visit `https://www.example.com`.

**Expected:** padlock shown, and the certificate path is `rootca → subca → www.example.com`.

## Quick Check on Linux (optional)

```bash
dig @127.0.0.1 www.example.com +short
dig @127.0.0.1 -x 172.30.61.19 +short
sudo apache2ctl configtest
```

Expected: `172.30.61.19`, `www.example.com.`, `Syntax OK`.

## Rollback

```bash
sudo cp /etc/bind/named.conf.options.bak /etc/bind/named.conf.options
sudo cp /etc/bind/named.conf.local.bak /etc/bind/named.conf.local
sudo systemctl restart bind9
sudo a2dissite example-ssl && sudo systemctl reload apache2
```

## Common Problems

| Message | Fix |
|---|---|
| `The '<' operator is reserved` | You typed `<user>` literally. Use `shubham` instead. |
| `Run as root` | Use `sudo ./setup_bind_apache.sh` |
| `Missing or empty file` | Export all four files from XCA and copy them again |
| `... is encrypted` | Re-export `serverca.key` with encryption OFF |
| `private key does not match` | Export the key and certificate both from `serverca` |
| `Certificate SAN does not contain DNS:...` | Recreate `serverca` with the correct SAN and export again |
| `Certificate chain verification failed` | Check `subca` is signed by `rootca`, and `serverca` by `subca` |
| `BIND9 failed to start` | Run `journalctl -u named -n 30` |
| `Apache failed to start` | Run `sudo tail -n 30 /var/log/apache2/error.log` |
