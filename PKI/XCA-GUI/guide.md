# HTTPS Website Lab (XCA + BIND9 + Apache2)

**Goal:** a website at `https://www.abcd.com` with this certificate chain: `rootca → subca → www.abcd.com`

| Item | Value |
|---|---|
| Linux IP | `172.30.61.19` |
| Linux user | `shubham` |
| Domain | `www.abcd.com` |

> If your values are different, change them in every command. Never type the `< >` symbols.

## Step 1: Create certificates in XCA (Windows)

1. Create `rootca` (self-signed CA).
2. Create `subca`, signed by `rootca`.
3. Create `serverca`, signed by `subca`, template **HTTPS_server**:
   - **Subject** → commonName: `www.abcd.com`
   - **Extensions** → Subject alternative name:
     ```text
     DNS:www.abcd.com
     DNS:abcd.com
     IP:172.30.61.19
     ```

## Step 2: Export from XCA

Export as **PEM**:

| From XCA | Save as |
|---|---|
| `rootca` certificate | `rootca.crt` |
| `subca` certificate | `subca.crt` |
| `serverca` certificate | `serverca.crt` |
| `serverca` private key | `serverca.key` (**encryption OFF**) |

Put these 4 files and `setup_bind_apache.sh` in one Windows folder.

## Step 3: Copy files to Linux

Open PowerShell in that folder:

```powershell
ssh -t shubham@172.30.61.19 "sudo mkdir -p /home/pki/PKI && sudo chown -R shubham:shubham /home/pki/PKI"
scp rootca.crt subca.crt serverca.crt serverca.key setup_bind_apache.sh shubham@172.30.61.19:/home/pki/PKI/
ssh shubham@172.30.61.19 "ls -lh /home/pki/PKI"
```

The first command asks for passwords and closes. That is normal. The last command should list 5 files.

## Step 4: Run the script on Linux

```powershell
ssh shubham@172.30.61.19
```

```bash
cd /home/pki/PKI
sed -i 's/\r$//' setup_bind_apache.sh
chmod +x setup_bind_apache.sh
sudo ./setup_bind_apache.sh
```

Answers:

- **Server IP address:** check it shows `172.30.61.19`, press Enter.
- **Website domain:** `www.abcd.com`
- **Everything else:** press Enter.
- **Web page heading:** plain text only (for example `Hello Shubham`), no HTML tags.
- **Continue?** `Y`

The script pauses after each stage. Take your screenshot, then press **Enter**. For no pauses, run `sudo PAUSE=no ./setup_bind_apache.sh`.

**Success:**

```text
[ok] DNS forward lookup
[ok] DNS reverse lookup
[ok] HTTPS responds 200
[ok] TLS chain verifies
Setup complete. All tests passed.
```

Type `exit` to go back to Windows.

## Step 5: Set up Windows

**1. Import certificates:** press `Windows + R`, type `certmgr.msc`.

| File | Import into |
|---|---|
| `rootca.crt` | Trusted Root Certification Authorities → Certificates |
| `subca.crt` | Intermediate Certification Authorities → Certificates |

**2. Add the hosts entry.** Open **PowerShell as Administrator** (right-click → Run as administrator) and run:

```powershell
Add-Content -Path C:\Windows\System32\drivers\etc\hosts -Value "172.30.61.19  www.abcd.com abcd.com"
ipconfig /flushdns
```

**3. Open the site.** Close all browser windows, reopen, and go to `https://www.abcd.com`.

**Expected:** a padlock, and the certificate path `rootca → subca → www.abcd.com`.

## If Something Goes Wrong

| Problem | Fix |
|---|---|
| `The '<' operator is reserved` | You typed `<user>`. Use `shubham`. |
| `bad interpreter` or `\r` error | Run `sed -i 's/\r$//' setup_bind_apache.sh` |
| `Missing or empty file` | Export the 4 files again and copy them to Linux |
| `... is encrypted` | Re-export `serverca.key` with encryption OFF |
| `private key does not match` | Export the key and certificate both from `serverca` |
| `Certificate SAN does not contain DNS:...` | Recreate `serverca` with the SAN from Step 1, export, copy again |
| `[warn] HTTPS responds 200` or browser "Not secure" | Same SAN problem. Check with: `openssl x509 -in /home/pki/PKI/serverca.crt -noout -ext subjectAltName` (must show `DNS:www.abcd.com`). Also check both certificates are imported in Step 5, then restart the browser. |
| Hosts file "no permission to save" | Use PowerShell as Administrator |
| `BIND9 failed to start` | `journalctl -u named -n 30` |
| `Apache failed to start` | `sudo tail -n 30 /var/log/apache2/error.log` |

## Undo (optional)

```bash
sudo cp /etc/bind/named.conf.options.bak /etc/bind/named.conf.options
sudo cp /etc/bind/named.conf.local.bak /etc/bind/named.conf.local
sudo systemctl restart bind9
sudo a2dissite abcd-ssl && sudo systemctl reload apache2
```
