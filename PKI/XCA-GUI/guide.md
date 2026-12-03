# PKI Practical: HTTPS Website with XCA, BIND9 and Apache2 (Script Method)

`setup_bind_apache.sh` builds the certificate chain, configures BIND9 DNS, and serves an HTTPS website with Apache2. You create the certificates in XCA, copy them to Linux, run the script, and then trust the root CA on Windows.

```text
rootca  ──signs──▶  subca  ──signs──▶  [www.example.com](https://www.example.com) (serverca)
```

## Lab Values

| Item | Value |
|---|---|
| Server (Linux) IP | `192.168.37.131` |
| Domain | `www.example.com` |
| DNS zone (derived by the script) | `example.com` |
| Certificate folder | `/home/pki/PKI` |
| Web root | `/var/www/html`[cite: 1, 2]

## Requirements

- Linux server (Ubuntu or Debian) and a Windows machine with XCA installed.
- Both machines on the same network (VMs: **Bridged** or **Host-only**), and `ping 192.168.37.131` from Windows replies.
- Certificates created in XCA: `rootca` signs `subca`, and `subca` signs `serverca`.
- The `serverca` certificate has Common Name `www.example.com` and SAN `DNS:www.example.com`, `DNS:example.com`, `IP:192.168.37.131`.[cite: 2]

## Part 1: Export from XCA and Copy to Linux

**Certificates** (Certificates tab → select → **Export** → format **PEM**):

| Certificate | Save as |
|---|---|
| `rootca` | `rootca.crt` |
| `subca` | `subca.crt` |
| `serverca` | `serverca.crt`[cite: 2]

**Private key** (Private Keys tab → select `serverca` → **Export**):

- Format: **Private Key PEM**, save as `serverca.key`
- **Export with encryption: OFF.** The script stops if the key is encrypted.[cite: 1, 2]

Create the folder and copy the four files:

```bash
ssh user@192.168.37.131 "sudo mkdir -p /home/pki/PKI && sudo chown -R \$USER:\$USER /home/pki/PKI"
scp rootca.crt subca.crt serverca.crt serverca.key user@192.168.37.131:/home/pki/PKI/
ssh user@192.168.37.131 "ls -lh /home/pki/PKI"
```

**Expected:** all four files are listed, each larger than 0 bytes.[cite: 1, 2]

## Part 2: Run the Script on Linux

Copy `setup_bind_apache.sh` to the server, then run it as root:

```bash
chmod +x setup_bind_apache.sh
sudo ./setup_bind_apache.sh
```

### Questions the script asks

Press **Enter** to accept the value in `[brackets]`.

| Question | Default | Meaning |
|---|---|---|
| Server IP address | auto-detected | IP that DNS and the website use |
| Website domain | `www.example.com` | Name of the site, also the certificate CN |
| Folder containing the certificates | `/home/pki/PKI` | Where the four files are |
| Root CA file | `rootca.crt` | Root CA certificate filename |
| Sub CA file | `subca.crt` | Intermediate CA certificate filename |
| Website certificate | `serverca.crt` | Website certificate filename |
| Website private key | `serverca.key` | Website private key filename |
| DNS forwarder (public DNS) | `8.8.8.8` | Resolver for names outside your zone |
| Web page heading | `Welcome to <domain>` | Page `<h1>` and `<title>` |
| Web page message | `Secured with my own PKI: rootca, subca, serverca.` | Page paragraph[cite: 1]

It then prints a **Summary** and asks `Continue? [Y/n]`.[cite: 1]

To skip questions, set them as environment variables:

```bash
sudo SERVER_IP=192.168.37.131 DOMAIN=[www.example.com](https://www.example.com) ./setup_bind_apache.sh
```

Variables you can preset: `SERVER_IP`, `DOMAIN`, `CERT_DIR`, `ROOT_CRT`, `SUB_CRT`, `SITE_CRT`, `SITE_KEY`, `FORWARDER`, `PAGE_TITLE`, `PAGE_TEXT`.[cite: 1]

### Values the script works out for you

| Value | Rule | Result for the lab |
|---|---|---|
| DNS zone | Domain without a leading `www.` (or the parent domain for 3+ labels, otherwise the domain itself) | `example.com` |
| Host record | `www` when the domain starts with `www.`, none when the domain is the zone | `www` |
| Apache alias | Zone name, only when the domain starts with `www.` | `example.com` |
| Reverse zone | First three octets of the IP, reversed | `37.168.192.in-addr.arpa` |
| Recursion subnet | IP's `/24` network | `192.168.37.0/24` |
| Zone serial | Today's date + `01` | `2026120401` |
| Site name | First label of the zone | `example`[cite: 1]

### What the script does

| Stage | Action |
|---|---|
| `1/6` Checking certificate files | Confirms the four files exist and are not empty. Stops if the key is encrypted or does not match the certificate. Warns if the certificate SAN lacks `DNS:<domain>`. |
| `2/6` Installing packages | `apache2`, `bind9`, `dnsutils`, `openssl`, `curl`, `ca-certificates` |
| `3/6` Building the certificate chain | Creates `fullchain.crt` (`serverca.crt` + `subca.crt`), sets permissions (`644` chain, `600` key) and runs `openssl verify` against `rootca.crt`. |
| `4/6` Configuring BIND9 | Writes the options file, adds the forward and reverse zones, writes both zone files, runs `named-checkconf` and `named-checkzone`, then restarts BIND. |
| `5/6` Configuring Apache2 | Writes the web page and the site configuration, enables `ssl`, runs `apache2ctl configtest`, then restarts Apache. Opens ports `80`, `443` and `53` if UFW is active. |
| `6/6` Testing | Runs DNS forward and reverse lookups, an HTTPS request and a TLS chain check, then reports pass or fail.[cite: 1]

### Files the script creates or changes

| File | Purpose |
|---|---|
| `/home/pki/PKI/fullchain.crt` | Website certificate + Sub CA |
| `/etc/bind/named.conf.options` | Listening, recursion and forwarder settings (original saved as `.bak`) |
| `/etc/bind/named.conf.local` | Forward and reverse zone declarations (original saved as `.bak`) |
| `/etc/bind/db.example.com` | Forward zone file |
| `/etc/bind/db.192.168.37` | Reverse zone file |
| `/var/www/html/index.html` | Web page (original saved as `.bak`) |
| `/etc/apache2/sites-available/example-ssl.conf` | HTTP redirect and HTTPS virtual host |
| `/etc/apache2/conf-available/servername.conf` | Global `ServerName`[cite: 1]

### Expected result of the lab values

Forward zone `/etc/bind/db.example.com`:

```text
$TTL    604800
@   IN  SOA ns.example.com. root.example.com. (
            2026120401  ; Serial (YYYYMMDDNN)
            604800      ; Refresh
            86400       ; Retry
            2419200     ; Expire
            604800 )    ; Negative Cache TTL
;
@       IN  NS     ns.example.com.
ns      IN  A      192.168.37.131
@       IN  A      192.168.37.131
www     IN  A      192.168.37.131
```

Reverse zone `/etc/bind/db.192.168.37`:

```text
@       IN  NS   ns.example.com.
131     IN  PTR  [www.example.com](https://www.example.com).
```

Apache site `/etc/apache2/sites-available/example-ssl.conf`:

```apache
<VirtualHost *:80>
    ServerName [www.example.com](https://www.example.com)
    ServerAlias example.com
    Redirect permanent / [https://www.example.com/](https://www.example.com/)
</VirtualHost>

<VirtualHost *:443>
    ServerName [www.example.com](https://www.example.com)
    ServerAlias example.com
    DocumentRoot /var/www/html

    SSLEngine on
    SSLProtocol -all +TLSv1.2 +TLSv1.3
    SSLCertificateFile    /home/pki/PKI/fullchain.crt
    SSLCertificateKeyFile /home/pki/PKI/serverca.key

    ErrorLog  ${APACHE_LOG_DIR}/example-error.log
    CustomLog ${APACHE_LOG_DIR}/example-access.log combined
</VirtualHost>
```[cite: 1, 2]

### Script output to expect

At the end the script prints four `[ok]` lines and a closing banner:

```text
[ok] DNS forward lookup
[ok] DNS reverse lookup
[ok] HTTPS responds 200
[ok] TLS chain verifies
  Setup complete. All tests passed.
```[cite: 1]

## Part 3: Windows Setup and Browser Test

**1. Import certificates.** Press `Windows + R`, type `certmgr.msc`, right-click the target folder, and select **All Tasks → Import**.

| File | Import into |
|---|---|
| `rootca.crt` | Trusted Root Certification Authorities → Certificates |
| `subca.crt` | Intermediate Certification Authorities → Certificates[cite: 2]

**2. Edit the hosts file.** Open Notepad **as Administrator** → open `C:\Windows\System32\drivers\etc\hosts` (filter: All Files) → add at the bottom:

```text
192.168.37.131  [www.example.com](https://www.example.com) example.com
```[cite: 2]

**3. Flush DNS.**

```cmd
ipconfig /flushdns
```[cite: 2]

**4. Test DNS from Windows (optional).**

```cmd
nslookup [www.example.com](https://www.example.com) 192.168.37.131
```[cite: 2]

**5. Open the site.** Close and reopen the browser, then visit `https://www.example.com`.

**Expected:** the page loads with a padlock, and the certificate path shows `rootca → subca → www.example.com`.[cite: 2]

## Manual Verification on Linux

```bash
dig @127.0.0.1 [www.example.com](https://www.example.com) +short
dig @127.0.0.1 -x 192.168.37.131 +short
sudo apache2ctl configtest
curl -I --cacert /home/pki/PKI/rootca.crt --resolve [www.example.com:443](https://www.example.com:443):127.0.0.1 [https://www.example.com/](https://www.example.com/)
```

| Command | Expected |
|---|---|
| `dig ... www.example.com` | `192.168.37.131` |
| `dig ... -x 192.168.37.131` | `www.example.com.` |
| `apache2ctl configtest` | `Syntax OK` |
| `curl -I ...` | `HTTP/1.1 200 OK`[cite: 2]

## Re-running and Rollback

- The script can be run again. Existing zone declarations are not duplicated, and the zone files, site configuration and web page are rewritten.
- To go back, restore the saved originals:

```bash
sudo cp /etc/bind/named.conf.options.bak /etc/bind/named.conf.options
sudo cp /etc/bind/named.conf.local.bak /etc/bind/named.conf.local
sudo systemctl restart bind9
sudo a2dissite example-ssl && sudo systemctl reload apache2
```[cite: 1]

## Script Messages and Fixes

| Message | Fix |
|---|---|
| `Run as root` | Start it with `sudo ./setup_bind_apache.sh`. |
| `Missing or empty file` | Export the four files from XCA and copy them to the certificate folder you entered. |
| `... is encrypted` | Re-export `serverca.key` from XCA with encryption OFF. |
| `private key does not match` | The key and certificate come from different XCA entries. Export both from `serverca`. |
| `Certificate SAN does not contain DNS:...` | Recreate `serverca` in XCA with the correct SAN, then export again. |
| `Certificate chain verification failed` | Check that `subca` was signed by `rootca` and `serverca` by `subca`. |
| `BIND9 failed to start` | Run `journalctl -u named -n 30` (or `-u bind9`) and fix the line it reports. |
| `Apache failed to start` | Run `sudo tail -n 30 /var/log/apache2/error.log`. |
| A test prints `[warn]` | Run the matching command from **Manual Verification** and read its output.[cite: 1, 2]
