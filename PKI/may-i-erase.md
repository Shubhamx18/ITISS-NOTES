# PKI Practical 2: Host HTTPS Website with XCA, BIND9 DNS, and Apache2

> **Subject:** Public Key Infrastructure | **Sessions:** 16 & 17
> **Goal:** Build a 3-level PKI (`root-ca` -> `sub-ca` -> site certificate) in **XCA**, combine the site certificate and `sub-ca` into `fullchain.crt`, configure **BIND9 DNS** and **Apache2 HTTPS** on Linux, and trust the certificates + map the host on **Windows**.

---

## 1. Concept in 60 seconds

  root-ca   (self-signed, trust anchor)
     | signs
     v
  sub-ca    (intermediate CA)
     | signs
     v
  site-cert (end-entity, CN & SAN = domain)
     |
     v  site-cert + sub-ca
 fullchain.crt --> Apache2 (:443 HTTPS) <-- BIND9 DNS (A record)

| Term | Meaning |
|------|---------|
| **Root CA** | Top of the trust chain. Signs itself (self-signed). |
| **Sub CA** | Intermediate CA signed by Root. Signs site certificates so the Root key stays safer. |
| **Site Certificate** | Leaf certificate for your website (`CN` and `SAN` match the domain name). |
| **Full Chain (`fullchain.crt`)** | Site certificate followed by the Sub CA certificate so clients can verify the full path. |
| **BIND9 Forward Zone** | Maps your domain name (such as `pki26.in` or `www.hello.com`) to your Linux server IP address. |
| **Apache2 SSL Virtual Host** | Serves your website over port `443` using `fullchain.crt` and the site private key. |

---

## 2. Requirements

- **XCA** installed for generating keys and certificates
- **Linux machine** (Ubuntu / WSL) with `sudo` access to install `apache2`, `bind9`, `dnsutils`, and `openssh-server`
- **Windows machine** (or WSL host) with Administrator access for `certmgr.msc` and `C:\Windows\System32\drivers\etc\hosts`
- Your **Server IP** and **Domain Name** (example below: `192.168.37.131` and `pki26.in`)

---

## 3. Step 1: Create the Root CA in XCA

1. Open **XCA** -> **File -> New Database** (set a database name and password).
2. Go to the **Certificates** tab -> click **New Certificate**.
3. **Source** tab:
   - Signing: **Create a self signed certificate**
   - Signature algorithm: **SHA256**
   - Template: **[default] CA**
   - Click **Apply all**
4. **Subject** tab:
   - Internal name: `root-ca`
   - countryName: `IN`
   - stateOrProvinceName: `MH`
   - localityName: `PUNE`
   - organizationName: `CDAC`
   - organizationalUnitName: `ACTS`
   - commonName: `root-ca`
   - Click **Generate a new key** -> name `root-ca`, type **RSA**, size **2048 bit** -> **Create**.
5. **Extensions** tab: Type = **Certification Authority**, Time range = **10 Years** -> click **Apply**.
6. Click **OK**, then select `root-ca` -> **Export** -> export as `root-ca.crt`.

---

## 4. Step 2: Create the Sub CA in XCA

1. In **XCA**, go to **Certificates** -> **New Certificate**.
2. **Source** tab:
   - Signing: **Use this Certificate for signing** -> choose **root-ca**
   - Template: **[default] CA** -> click **Apply all**
3. **Subject** tab: fill the details (Internal name and commonName = `sub-ca`, same `C`/`ST`/`L`/`O`/`OU`) -> **Generate a new key** (`sub-ca`, **RSA 2048 bit**) -> **Create**.
4. **Extensions** tab: Type = **Certification Authority**, Time range = **5 Years** -> click **Apply**.
5. Click **OK**, then select `sub-ca` -> **Export** -> export as `sub-ca.crt`.

> Keep the Sub CA validity shorter than the Root CA so a child certificate never outlives its issuer.

---

## 5. Step 3: Create the Site Certificate in XCA

1. In **XCA**, go to **Certificates** -> **New Certificate**.
2. **Source** tab:
   - Signing: **Use this Certificate for signing** -> choose **sub-ca**
   - Template: **[default] TLS_server** (or **[default] Empty template** with TLS server extensions) -> click **Apply all**
3. **Subject** tab:
   - Internal name: `site-cert`
   - countryName: `IN`
   - stateOrProvinceName: `MH`
   - localityName: `PUNE`
   - organizationName: `CDAC`
   - organizationalUnitName: `ACTS`
   - commonName: `pki26.in` (must match your exact site name)
   - Click **Generate a new key** (`site-key`, **RSA 2048 bit**) -> **Create**.
4. **Extensions** tab:
   - Type = **End Entity**, Time range = **365 Days**
   - Add **Subject Alternative Name (SAN)**: `DNS:pki26.in` (and `IP:192.168.37.131` if needed)
   - Ensure **TLS Web Server Authentication** (`serverAuth`) is enabled
   - Click **Apply**
5. Click **OK**.
6. Export the files to your Linux folder (for example, `/home/pki/PKI` or `~/PKI`):
   - Select `site-cert` -> **Export** -> `site.crt` (or `site.pem`)
   - Select `site-key` (under **Private Keys**) -> **Export** -> `site.key`

---

## 6. Step 4: Build Full Chain and Configure BIND9 DNS on Linux

1. Install packages on Linux:
   sudo apt update && sudo apt install -y apache2 bind9 dnsutils openssh-server

2. Build `fullchain.crt` from your XCA site certificate and `sub-ca.crt`:
   mkdir -p /home/pki/PKI
   cat /home/pki/PKI/site.crt /home/pki/PKI/sub-ca.crt > /home/pki/PKI/fullchain.crt
   openssl verify -CAfile /home/pki/PKI/root-ca.crt -untrusted /home/pki/PKI/sub-ca.crt /home/pki/PKI/site.crt

3. Edit `/etc/bind/named.conf.options` (`sudo nano /etc/bind/named.conf.options`):
   options {
       directory "/var/cache/bind";
       forwarders {
           8.8.8.8;
       };
       dnssec-validation auto;
       listen-on-v6 { any; };
       allow-query { any; };
   };

4. Edit `/etc/bind/named.conf.local` (`sudo nano /etc/bind/named.conf.local`):
   zone "pki26.in" {
       type master;
       file "/etc/bind/db.pki26.in";
   };

5. Create `/etc/bind/db.pki26.in` (`sudo nano /etc/bind/db.pki26.in`):
   $TTL    604800
   @       IN      SOA     ns.pki26.in. root.pki26.in. (
                                 2         ; Serial
                            604800         ; Refresh
                             86400         ; Retry
                           2419200         ; Expire
                            604800 )       ; Negative Cache TTL
   ;
   @       IN      NS      ns.pki26.in.
   @       IN      A       192.168.37.131
   ns      IN      A       192.168.37.131

6. Validate and restart BIND9:
   sudo named-checkconf
   sudo named-checkzone pki26.in /etc/bind/db.pki26.in
   sudo systemctl restart bind9.service
   dig @127.0.0.1 pki26.in +short

---

## 7. Step 5: Configure Apache2 HTTPS Virtual Host

1. Create your webpage at `/var/www/html/index.html` (`sudo nano /var/www/html/index.html`).

2. Create `/etc/apache2/sites-available/pki26-ssl.conf` (`sudo nano /etc/apache2/sites-available/pki26-ssl.conf`):
   <VirtualHost *:443>
       ServerName pki26.in
       DocumentRoot /var/www/html

       SSLEngine on
       SSLProtocol -all +TLSv1.2 +TLSv1.3
       SSLCertificateFile /home/pki/PKI/fullchain.crt
       SSLCertificateKeyFile /home/pki/PKI/site.key
   </VirtualHost>

3. Enable `ssl` and the virtual host, test configuration, and reload Apache2:
   sudo a2enmod ssl
   sudo a2ensite pki26-ssl
   sudo apache2ctl configtest
   sudo systemctl reload apache2

---

## 8. Step 6: Configure Windows Trust Store and `hosts` File

1. Press **Windows + R**, type `certmgr.msc`, and press **Enter**.
2. Import the certificates (**All Tasks -> Import...**):
   - `root-ca.crt` -> **Trusted Root Certification Authorities -> Certificates**
   - `sub-ca.crt` -> **Intermediate Certification Authorities -> Certificates**
   - `site.crt` -> **Personal -> Certificates** (optional for client testing)
3. Open **Notepad** as **Administrator**, open `C:\Windows\System32\drivers\etc\hosts`, and add:
   192.168.37.131  pki26.in
4. Save `hosts` and flush DNS in PowerShell or Command Prompt:
   ipconfig /flushdns

> WSL Tip: If copying from WSL to your current Windows profile dynamically, use `WIN_DIR="$(wslpath -u "$(cmd.exe /c 'echo %USERPROFILE%' 2>/dev/null | tr -d '\r\n')")/pki"` and `mkdir -p "$WIN_DIR"` rather than hardcoding a username.

---

## 9. Step 7: Test It

1. On Linux, verify the certificate chain and HTTPS response:
   openssl verify -CAfile /home/pki/PKI/root-ca.crt -untrusted /home/pki/PKI/sub-ca.crt /home/pki/PKI/site.crt
   curl -i --cacert /home/pki/PKI/root-ca.crt --resolve pki26.in:443:127.0.0.1 https://pki26.in/

2. Close and reopen your browser on Windows, then open `https://pki26.in`.
3. Check the address bar / certificate viewer:
   - Secure HTTPS connection
   - Valid certificate chain (`root-ca` -> `sub-ca` -> `pki26.in`)
   - Expected webpage content displayed

---

## 10. Quick Troubleshooting

| Problem | Fix |
|---------|-----|
| `named-checkzone` reports error | Check trailing dots in the SOA/NS records and verify `/etc/bind/named.conf.local` points to `/etc/bind/db.pki26.in`. |
| `apache2ctl configtest` fails | Check `/home/pki/PKI/fullchain.crt` and `/home/pki/PKI/site.key` paths and ensure `sudo a2enmod ssl` was run. |
| Browser shows certificate warning | Confirm `CN` and `SAN` match `pki26.in`, `root-ca.crt` is in **Trusted Root Certification Authorities**, and `sub-ca.crt` is in **Intermediate Certification Authorities**. |
| Domain does not resolve on Windows | Check `C:\Windows\System32\drivers\etc\hosts` was saved as Administrator and run `ipconfig /flushdns`. |
| WSL copy gives `Permission denied` | Resolve your active Windows profile via `cmd.exe /c "echo %USERPROFILE%"` and `wslpath -u` instead of a hardcoded path. |

---

## 11. Viva / Exam Points

- **Why build `fullchain.crt` (`site.crt` + `sub-ca.crt`)?** So Apache sends both the server certificate and the intermediate CA certificate during the TLS handshake, allowing clients that only trust `root-ca` to complete the chain.
- **Why include SAN (`DNS:...`) in the site certificate?** Modern browsers validate `Subject Alternative Name` rather than relying on `Common Name (CN)` alone.
- **Why keep `site.key` private on Linux?** If an attacker obtains the private key, they can impersonate the HTTPS server; only public certificates (`root-ca.crt`, `sub-ca.crt`, `site.crt`) are shared with clients.
- **Why separate `root-ca`, `sub-ca`, and `site-cert`?** Isolating the Root CA limits blast radius and enables key rotation or intermediate revocation without rebuilding the entire trust anchor.
