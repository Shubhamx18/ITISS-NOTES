# HTTPS Website Lab: Step by Step

**Goal:** open `https://www.abcd.com` with a padlock, using your own certificate chain:

`rootca → subca → www.abcd.com`

| Item | Value |
|---|---|
| Linux IP | `172.30.61.19` |
| Linux user | `shubham` |
| Domain | `www.abcd.com` |
| Linux certificate folder | `/home/pki/PKI` |

> If your values are different, change them everywhere. Never type the `< >` symbols.

---

## Requirements

**Machines**

- Windows with XCA installed.
- Linux server (Ubuntu or Debian) with internet access.
- Both on the same network, and `ping 172.30.61.19` works from Windows.

**Files**

- The script `setup_bind_apache.sh`.

**Certificates (already created in XCA)**

| Certificate | Requirement |
|---|---|
| `rootca` | Self-signed CA |
| `subca` | CA, signed by `rootca` |
| `serverca` | End entity, signed by `subca` |

The `serverca` certificate must have:

- commonName: `www.abcd.com`
- Subject alternative name:
  ```text
  DNS:www.abcd.com, DNS:abcd.com, IP:172.30.61.19
  ```

> **Important:** the commonName must be the domain (`www.abcd.com`), **not** `serverca`. The HTTPS_server template builds the Subject alternative name from the commonName, so a wrong commonName gives `DNS:serverca` and the browser shows "Not secure".
>
> If the name is wrong: in XCA delete `serverca`, create it again with the correct commonName and Subject alternative name, then export `serverca.crt` and `serverca.key` again (the key too, if you generated a new one) and copy them to Linux.

---

## Part 1: Export the files from XCA

Create a new empty folder on Windows (for example `C:\Users\shubham\Documents\pki`) and save all files there.

**1. Export the 3 certificates.** For each one: **Certificates** tab → select it → **Export** → format **PEM (*.crt)**.

| Select | Save as |
|---|---|
| `rootca` | `rootca.crt` |
| `subca` | `subca.crt` |
| `serverca` | `serverca.crt` |

**2. Export the private key.** **Private Keys** tab → select `serverca` → **Export** → format **Private Key PEM** → **encryption OFF** (leave "Export the private key encrypted" unchecked) → save as `serverca.key`.

**3. Add the script.** Copy `setup_bind_apache.sh` into the same folder.

The folder must contain exactly these 5 files:

```text
rootca.crt
subca.crt
serverca.crt
serverca.key
setup_bind_apache.sh
```

> In File Explorer, turn on **View → Show → File name extensions** and check that no file is named like `serverca.crt.crt` or `serverca.key.pem`.

---

## Part 2: Copy the files to Linux

Open PowerShell in your folder (File Explorer → click the address bar → type `powershell` → Enter), then run these 3 commands one by one.

**1. Create the folder on Linux** (it asks for your password twice and then closes, that is normal):

```powershell
ssh -t shubham@172.30.61.19 "sudo mkdir -p /home/pki/PKI && sudo chown -R shubham:shubham /home/pki/PKI"
```

**2. Copy the 5 files:**

```powershell
scp rootca.crt subca.crt serverca.crt serverca.key setup_bind_apache.sh shubham@172.30.61.19:/home/pki/PKI/
```

**3. Check they arrived:**

```powershell
ssh shubham@172.30.61.19 "ls -lh /home/pki/PKI"
```

**Expected:** 5 files listed, each larger than 0 bytes.

**4. Check the certificate name:**

```powershell
ssh shubham@172.30.61.19 "openssl x509 -in /home/pki/PKI/serverca.crt -noout -ext subjectAltName"
```

**Expected:**

```text
DNS:www.abcd.com, DNS:abcd.com, IP Address:172.30.61.19
```

If it shows `DNS:serverca` or any other name, stop. Fix `serverca` in XCA (see the Important note in Requirements), export, copy `serverca.crt` and `serverca.key` again, and repeat this check.

---

## Part 3: Run the script on Linux

**1. Log in to Linux** (from PowerShell):

```powershell
ssh shubham@172.30.61.19
```

**2. Run the script:**

```bash
cd /home/pki/PKI
sed -i 's/\r$//' setup_bind_apache.sh
chmod +x setup_bind_apache.sh
sudo ./setup_bind_apache.sh
```

**3. Answer the questions:**

| Question | What to do |
|---|---|
| Server IP address | Check it shows `172.30.61.19`, press Enter |
| Website domain | Type `www.abcd.com` |
| Folder and file names | Press Enter (defaults) |
| DNS forwarder | Press Enter (it is detected automatically) |
| Web page heading | Type plain text, for example `Hello Shubham` (no HTML tags) |
| Web page message | Type any text, or press Enter |
| `Continue?` | Type `Y` |

The script shows every command and its full output, and pauses after each stage. Take your screenshot, then press **Enter** to continue. To run without pauses: `sudo PAUSE=no ./setup_bind_apache.sh`.

**4. Success looks like:**

```text
[ok] DNS forward lookup
[ok] DNS reverse lookup
[ok] HTTPS responds 200
[ok] TLS chain verifies
Setup complete. All tests passed.
```

**5. Go back to Windows:**

```bash
exit
```

---

## Part 4: Trust the certificates on Windows (certmgr)

### 4.1 Import `rootca.crt`

1. Press `Windows + R`, type `certmgr.msc`, press Enter.
2. Expand **Trusted Root Certification Authorities** and right-click **Certificates**.
3. Click **All Tasks → Import** → **Next**.
4. Click **Browse**, change the file filter to **All Files**, select `rootca.crt`, then **Open → Next**.
5. Choose **Place all certificates in the following store**. It must show **Trusted Root Certification Authorities**. Click **Next → Finish**.
6. If Windows shows a security warning, click **Yes**.

### 4.2 Import `subca.crt`

1. In `certmgr.msc`, expand **Intermediate Certification Authorities** and right-click **Certificates**.
2. Click **All Tasks → Import** → **Next**.
3. Browse to `subca.crt` (filter: **All Files**) → **Open → Next**.
4. The store must show **Intermediate Certification Authorities**. Click **Next → Finish**.

---

## Part 5: Add the hosts entry (System32)

This file needs Administrator rights.

1. Click the Windows **Start** button and type `PowerShell`.
2. Right-click **Windows PowerShell** and choose **Run as administrator**. Click **Yes**.
3. Run:

```powershell
Add-Content -Path C:\Windows\System32\drivers\etc\hosts -Value "172.30.61.19  www.abcd.com abcd.com"
```

4. Clear the DNS cache:

```powershell
ipconfig /flushdns
```

5. Check the entry was added (it must be the last line):

```powershell
Get-Content C:\Windows\System32\drivers\etc\hosts
```

---

## Part 6: Test in the browser

1. **Close all browser windows**, then open the browser again.
2. Go to `https://www.abcd.com`.

**Expected:**

- A padlock, with no warning.
- Your page heading and message.
- Click the padlock → **Certificate** → **Certification Path** shows `rootca → subca → www.abcd.com`.

---

## Re-run or Undo (optional)

You can run the script again at any time. It is safe to repeat.

To go back to the original BIND and Apache settings:

```bash
sudo cp /etc/bind/named.conf.options.bak /etc/bind/named.conf.options
sudo cp /etc/bind/named.conf.local.bak /etc/bind/named.conf.local
sudo systemctl restart bind9
sudo a2dissite abcd-ssl && sudo systemctl reload apache2
```
