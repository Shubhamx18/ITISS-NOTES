# HTTPS Website Lab (XCA + BIND9 + Apache2)

**Goal:** `rootca → subca → www.example.com`

## Values

- Linux IP: `192.168.37.131`
- Domain: `www.example.com`
- Folder: `/home/pki/PKI`

## Before You Start

- Linux (Ubuntu/Debian) and Windows with XCA, on the same network.
- `ping 192.168.37.131` works from Windows.
- In XCA: `rootca` signs `subca`, and `subca` signs `serverca`.
- `serverca` has CN `www.example.com` and SAN `DNS:www.example.com`, `DNS:example.com`, `IP:192.168.37.131`.

## Step 1: Export from XCA (Windows)

Export as **PEM**:

| From XCA | Save as |
|---|---|
| `rootca` certificate | `rootca.crt` |
| `subca` certificate | `subca.crt` |
| `serverca` certificate | `serverca.crt` |
| `serverca` private key | `serverca.key` (**encryption OFF**) |

## Step 2: Copy files to Linux

Open PowerShell in the folder with your files. Replace `<user>` with your Linux username.

```powershell
ssh -t <user>@192.168.37.131 "sudo mkdir -p /home/pki/PKI && sudo chown -R <user>:<user> /home/pki/PKI"
scp rootca.crt subca.crt serverca.crt serverca.key setup_bind_apache.sh <user>@192.168.37.131:/home/pki/PKI/
```

## Step 3: Run the script (Linux)

```bash
cd /home/pki/PKI
chmod +x setup_bind_apache.sh
sudo ./setup_bind_apache.sh
```

Press **Enter** to accept every default, then type `Y` at `Continue?`.

**Success looks like:**

```text
[ok] DNS forward lookup
[ok] DNS reverse lookup
[ok] HTTPS responds 200
[ok] TLS chain verifies
Setup complete. All tests passed.
```

## Step 4: Set up Windows

1. Press `Windows + R`, type `certmgr.msc`, then import:
   - `rootca.crt` → **Trusted Root Certification Authorities → Certificates**
   - `subca.crt` → **Intermediate Certification Authorities → Certificates**
2. Open Notepad **as Administrator**, open `C:\Windows\System32\drivers\etc\hosts`, and add at the bottom:

   ```text
   192.168.37.131  www.example.com example.com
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
dig @127.0.0.1 -x 192.168.37.131 +short
sudo apache2ctl configtest
```

Expected: `192.168.37.131`, `www.example.com.`, `Syntax OK`.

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
| `Run as root` | Use `sudo ./setup_bind_apache.sh` |
| `Missing or empty file` | Export all four files from XCA and copy them again |
| `... is encrypted` | Re-export `serverca.key` with encryption OFF |
| `private key does not match` | Export the key and certificate both from `serverca` |
| `Certificate SAN does not contain DNS:...` | Recreate `serverca` with the correct SAN and export again |
| `Certificate chain verification failed` | Check `subca` is signed by `rootca`, and `serverca` by `subca` |
| `BIND9 failed to start` | Run `journalctl -u named -n 30` |
| `Apache failed to start` | Run `sudo tail -n 30 /var/log/apache2/error.log` |
