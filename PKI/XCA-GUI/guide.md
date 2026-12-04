# HTTPS Website Lab (XCA + BIND9 + Apache2)

**Goal:** `rootca → subca → www.abcd.com`

You need only two things: this guide and the script `setup_bind_apache.sh`.

## Your Values

| Item | Value |
|---|---|
| Linux IP | `172.30.61.19` |
| Linux user | `shubham` |
| Domain | `www.abcd.com` |
| Certificate folder | `/home/pki/PKI` |

> Using a different IP, user or domain? Change it in every command below. Never type the `< >` symbols.

## Before You Start

- Linux (Ubuntu or Debian) and Windows with XCA, on the same network.
- `ping 172.30.61.19` works from Windows.

## Step 1: Create the certificates in XCA (Windows)

1. Create `rootca` (self-signed CA).
2. Create `subca`, signed by `rootca` (CA certificate).
3. Create `serverca`, signed by `subca`, using template **[default] HTTPS_server**:
   - **Subject** tab: commonName = `www.abcd.com`
   - **Extensions** tab → Subject alternative name:
     ```text
     DNS:www.abcd.com
     DNS:abcd.com
     IP:172.30.61.19
     ```

> The SAN must contain the real domain name. If it only says `DNS:serverca`, the browser shows "Not secure".

## Step 2: Export from XCA

Export as **PEM**:

| From XCA | Save as |
|---|---|
| `rootca` certificate | `rootca.crt` |
| `subca` certificate | `subca.crt` |
| `serverca` certificate | `serverca.crt` |
| `serverca` private key | `serverca.key` (**encryption OFF**) |

Put these 4 files and `setup_bind_apache.sh` in one Windows folder.

## Step 3: Copy files to Linux (Windows PowerShell)

Open PowerShell **in that folder** and run:

```powershell
ssh -t shubham@172.30.61.19 "sudo mkdir -p /home/pki/PKI && sudo chown -R shubham:shubham /home/pki/PKI"
scp rootca.crt subca.crt serverca.crt serverca.key setup_bind_apache.sh shubham@172.30.61.19:/home/pki/PKI/
ssh shubham@172.30.61.19 "ls -lh /home/pki/PKI"
```

**Expected:** all 5 files are listed, each larger than 0 bytes.

> The first command only asks for passwords and then closes. That is normal. It means the folder was created.

## Step 4: Run the script (Linux)

Log in to Linux:

```powershell
ssh shubham@172.30.61.19
```

Then run:

```bash
cd /home/pki/PKI
sed -i 's/\r$//' setup_bind_apache.sh
chmod +x setup_bind_apache.sh
sudo ./setup_bind_apache.sh
```

Answer the questions:

| Question | What to enter |
|---|---|
| Server IP address | Check it shows `172.30.61.19`, then press Enter |
| Website domain | `www.abcd.com` |
| Certificate folder and file names | Press Enter (defaults) |
| DNS forwarder | Press Enter (`8.8.8.8`) |
| Web page heading | Plain text only, for example `Hello Shubham`. No HTML tags. |
| Web page message | Any text, or press Enter |
| `Continue?` | `Y` |

**Screenshots:** the script shows every command with its full output and pauses after each stage. Take your screenshot, then press **Enter**. To run without pauses, use `sudo PAUSE=no ./setup_bind_apache.sh`.

| Stage | What it shows |
|---|---|
| 0/6 | System information |
| 1/6 | Certificate checks (subject, issuer, SAN, key match) |
| 2/6 | `apt-get update` and `apt-get install` |
| 3/6 | Certificate chain (`fullchain.crt`) |
| 4/6 | BIND9 config, zone files, `named-checkzone`, service status |
| 5/6 | Apache2 site, web page, `configtest`, service status |
| 6/6 | `dig`, `curl -v`, TLS chain, final results |

**Success looks like:**

```text
[ok] DNS forward lookup
[ok] DNS reverse lookup
[ok] HTTPS responds 200
[ok] TLS chain verifies
Setup complete. All tests passed.
```

Type `exit` to go back to Windows.

## Step 5: Set up Windows

**1. Import the certificates.** Press `Windows + R`, type `certmgr.msc`, then import:

| File | Import into |
|---|---|
| `rootca.crt` | Trusted Root Certification Authorities → Certificates |
| `subca.crt` | Intermediate Certification Authorities → Certificates |

**2. Edit the hosts file.** This needs Administrator rights, otherwise you get "You don't have permission to save".

*Option A: PowerShell as Administrator* (right-click Windows PowerShell → Run as administrator):

```powershell
Add-Content -Path C:\Windows\System32\drivers\etc\hosts -Value "172.30.61.19  www.abcd.com abcd.com"
ipconfig /flushdns
Get-Content C:\Windows\System32\drivers\etc\hosts
```

*Option B: Notepad as Administrator* (right-click Notepad → Run as administrator). Open `C:\Windows\System32\drivers\etc\hosts` (file type: All Files), add this line at the bottom, then save:

```text
172.30.61.19  www.abcd.com abcd.com
```

Then run `ipconfig /flushdns`.

**3. Open the site.** Close **all** browser windows, reopen, and visit `https://www.abcd.com`.

**Expected:** padlock shown, and the certificate path is `rootca → subca → www.abcd.com`.

## Quick Check on Linux (optional)

```bash
dig @127.0.0.1 www.abcd.com +short
dig @127.0.0.1 -x 172.30.61.19 +short
sudo apache2ctl configtest
```

Expected: `172.30.61.19`, `www.abcd.com.`, `Syntax OK`.

Check the certificate name:

```bash
openssl x509 -in /home/pki/PKI/serverca.crt -noout -ext subjectAltName
```

Expected: `DNS:www.abcd.com, DNS:abcd.com, IP Address:172.30.61.19`.

## Re-running and Rollback

You can run the script again. To go back to the original files:

```bash
sudo cp /etc/bind/named.conf.options.bak /etc/bind/named.conf.options
sudo cp /etc/bind/named.conf.local.bak /etc/bind/named.conf.local
sudo systemctl restart bind9
sudo a2dissite abcd-ssl && sudo systemctl reload apache2
```

## Common Problems

| Problem | Fix |
|---|---|
| `The '<' operator is reserved` | You typed `<user>` literally. Use `shubham`. |
| `bad interpreter` or `\r` error | Run `sed -i 's/\r$//' setup_bind_apache.sh` |
| `Run as root` | Use `sudo ./setup_bind_apache.sh` |
| `Missing or empty file` | Export all four files from XCA and copy them again |
| `... is encrypted` | Re-export `serverca.key` with encryption OFF |
| `private key does not match` | Export the key and certificate both from `serverca` |
| `Certificate SAN does not contain DNS:...` | Recreate `serverca` with the correct SAN (Step 1) and export again |
| `Certificate chain verification failed` | Check `subca` is signed by `rootca`, and `serverca` by `subca` |
| `[warn] HTTPS responds 200` | Usually the SAN problem above. Check the certificate name. |
| Browser: "Not secure" or Privacy error | Check the SAN, import `rootca.crt` and `subca.crt` (Step 5), then close all browser windows and reopen |
| Page heading shows `<h1>` text | Enter plain text for the heading, with no HTML tags |
| Hosts file: "no permission to save" | Open PowerShell or Notepad as Administrator |
| `BIND9 failed to start` | Run `journalctl -u named -n 30`. Also check port 53 with `sudo ss -tulpn \| grep :53` |
| `Apache failed to start` | Run `sudo tail -n 30 /var/log/apache2/error.log` |
