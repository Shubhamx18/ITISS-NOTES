# iptables Network Firewall: Port Forwarding (Web + SSH)

## Objective

- Firewall LAN (`ens224`): `192.168.125.10/24`
- Firewall WAN (`ens160`): Bridged, DHCP
- Client: `192.168.125.30`, website on port `7000`
- `WAN-IP:80` -> client website (7000)
- `WAN-IP:22` -> SSH to client

| Machine | Interface | Mode | IP |
|---|---|---|---|
| Firewall | `ens160` | Bridged | DHCP |
| Firewall | `ens224` | LAN Segment / Host-only | `192.168.125.10/24` |
| Client | `ens160` | Same LAN Segment as `ens224` | `192.168.125.30/24`, GW `192.168.125.10` |

---

## Step 1: Client (192.168.125.30)

### 1.1 Network

```bash
# static IP, gateway = firewall LAN IP
sudo nmcli con mod ens160 ipv4.method manual \
  ipv4.addresses 192.168.125.30/24 \
  ipv4.gateway 192.168.125.10 \
  ipv4.dns 8.8.8.8
sudo nmcli con up ens160
ip -br addr    # only 192.168.125.30/24 should show
```

### 1.2 Website on port 7000

```bash
mkdir -p /root/web1
echo "<h1> Assignment 2 Question 1 </h1>" > /root/web1/index.html
cd /root/web1
python3 -m http.server 7000    # listens on 0.0.0.0:7000
```

```bash
ss -tlnp | grep 7000    # must show 0.0.0.0:7000, not 127.0.0.1
```

### 1.3 SSH

```bash
sudo systemctl enable --now sshd
```

### 1.4 Disable client firewall

```bash
sudo systemctl disable --now firewalld 2>/dev/null
sudo nft flush ruleset 2>/dev/null    # clears leftover rules that block ping/ports
```

---

## Step 2: Firewall

### 2.1 Network

```bash
sudo nmcli con mod ens160 ipv4.method auto    # WAN = DHCP
sudo nmcli con mod ens224 ipv4.method manual ipv4.addresses 192.168.125.10/24 ipv4.never-default yes    # LAN, no default route
sudo nmcli con up ens160
sudo nmcli con up ens224
ip -br addr
```

### 2.2 Move firewall's own SSH to 2222

```bash
# port 22 on WAN is forwarded to the client, so the firewall needs another port
sudo sed -i 's/^#\?Port .*/Port 2222/' /etc/ssh/sshd_config
sudo semanage port -a -t ssh_port_t -p tcp 2222 2>/dev/null    # SELinux
sudo systemctl restart sshd    # keep the VM console open
```

### 2.3 Services and IP forwarding

```bash
sudo systemctl disable --now firewalld httpd 2>/dev/null    # httpd would answer on port 80 itself
sudo dnf install -y iptables-services
sudo systemctl enable --now iptables

echo "net.ipv4.ip_forward = 1" | sudo tee /etc/sysctl.d/99-forward.conf    # persistent forwarding
sudo sysctl --system
sysctl net.ipv4.ip_forward    # must be 1
```

### 2.4 iptables rules

```bash
# reset
sudo iptables -F
sudo iptables -t nat -F
sudo iptables -X
sudo iptables -P INPUT DROP
sudo iptables -P FORWARD DROP
sudo iptables -P OUTPUT ACCEPT

# INPUT: traffic to the firewall itself
sudo iptables -A INPUT -i lo -j ACCEPT
sudo iptables -A INPUT -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
sudo iptables -A INPUT -p icmp -j ACCEPT
sudo iptables -A INPUT -p tcp --dport 2222 -j ACCEPT    # firewall's own SSH

# FORWARD: stateful
sudo iptables -A FORWARD -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT    # replies
sudo iptables -A FORWARD -i ens224 -o ens160 -j ACCEPT    # LAN -> internet
# FORWARD sees the port AFTER DNAT, so use 7000 (not 80)
sudo iptables -A FORWARD -i ens160 -o ens224 -d 192.168.125.30 -p tcp --dport 7000 -m conntrack --ctstate NEW -j ACCEPT
sudo iptables -A FORWARD -i ens160 -o ens224 -d 192.168.125.30 -p tcp --dport 22 -m conntrack --ctstate NEW -j ACCEPT

# PREROUTING: port forwarding (-i ens160 so DHCP IP changes don't matter)
sudo iptables -t nat -A PREROUTING -i ens160 -p tcp --dport 80 -j DNAT --to-destination 192.168.125.30:7000
sudo iptables -t nat -A PREROUTING -i ens160 -p tcp --dport 22 -j DNAT --to-destination 192.168.125.30:22

# POSTROUTING: internet access for the LAN
sudo iptables -t nat -A POSTROUTING -o ens160 -j MASQUERADE

# save (survives reboot)
sudo service iptables save
```

---

## Step 3: Verify

### 3.1 Internal link

```bash
# client
ping -c 3 192.168.125.10

# firewall
ping -c 3 -I ens224 192.168.125.30
ip neigh show 192.168.125.30    # must show a MAC, not FAILED
# if FAILED: sudo ip neigh flush dev ens224
curl http://192.168.125.30:7000
```

### 3.2 Website from Kali

```bash
# on firewall: get the WAN IP
ip -br addr show ens160

# on Kali (not on the firewall: PREROUTING ignores local traffic)
curl http://<WAN-IP>    # shows "Assignment 2 Question 1"
```

Client log shows the requests arriving:

```
Serving HTTP on 0.0.0.0 port 7000 (http://0.0.0.0:7000/) ...
192.168.74.109 - - [01/Dec/2026 02:54:14] "GET / HTTP/1.1" 200 -
192.168.74.99  - - [01/Dec/2026 02:54:25] "GET / HTTP/1.1" 200 -
192.168.74.99  - - [01/Dec/2026 02:54:25] code 404, message File not found    # favicon.ico, harmless
192.168.74.99  - - [01/Dec/2026 02:54:25] "GET /favicon.ico HTTP/1.1" 404 -
```

### 3.3 SSH from Kali

```bash
ssh <client-user>@<WAN-IP>
hostname    # must print client1
ip -br addr    # must show 192.168.125.30

# if "host key changed" warning:
ssh-keygen -R <WAN-IP>

# firewall's own SSH (port 2222)
ssh -p 2222 <firewall-user>@<WAN-IP>
```

### 3.4 Counters

```bash
sudo iptables -t nat -L -n -v --line-numbers    # DNAT counters for 80 and 22 increase
sudo iptables -L FORWARD -n -v --line-numbers    # NEW rules for 7000 and 22 increase
sudo watch -n 1 'iptables -t nat -L PREROUTING -n -v; iptables -L FORWARD -n -v'
```
