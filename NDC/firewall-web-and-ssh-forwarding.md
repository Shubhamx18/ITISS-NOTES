# iptables Network Firewall: Port Forwarding (Web + SSH)

- Firewall LAN IP: `192.168.125.10`
- Firewall WAN: Bridged, DHCP
- Client: `192.168.125.30`, website on port `7000`

---

## Step 1: Client (192.168.125.30)

### 1.1 Create website on port 7000

```bash
mkdir -p /root/web1
echo "<h1> Assignment 2 Question 1 </h1>" > /root/web1/index.html
cd /root/web1
python3 -m http.server 7000    # keep this running, use another terminal for other commands
```

### 1.2 Start SSH

```bash
sudo systemctl enable --now sshd
```

---

## Step 2: Firewall base setup

### 2.1 Enable IP forwarding

```bash
echo "net.ipv4.ip_forward = 1" | sudo tee /etc/sysctl.d/99-forward.conf
sudo sysctl --system
sysctl net.ipv4.ip_forward    # must be 1
```

### 2.2 Install iptables service

```bash
sudo dnf install -y iptables-services
sudo systemctl enable --now iptables
```

### 2.3 Clear old rules

```bash
sudo iptables -F
sudo iptables -t nat -F
sudo iptables -X
```

### 2.4 Add base rules

```bash
# allow reply traffic (stateful)
sudo iptables -A FORWARD -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT

# allow LAN to internet
sudo iptables -A FORWARD -s 192.168.125.0/24 -j ACCEPT
sudo iptables -t nat -A POSTROUTING -s 192.168.125.0/24 -j MASQUERADE
```

---

## Step 3: Web forwarding (WAN-IP:80 -> client:7000)

### 3.1 Add rules on firewall

```bash
# FORWARD sees the port after DNAT, so use 7000
sudo iptables -A FORWARD -p tcp -d 192.168.125.30 --dport 7000 -m conntrack --ctstate NEW -j ACCEPT

sudo iptables -t nat -A PREROUTING -p tcp --dport 80 -j DNAT --to-destination 192.168.125.30:7000
```

### 3.2 Test

```bash
# on firewall: get WAN IP
ip -br addr

# on Kali (not on the firewall)
curl http://<WAN-IP>    # must show: Assignment 2 Question 1
```

---

## Step 4: SSH forwarding (WAN-IP:22 -> client:22)

### 4.1 Add rules on firewall

```bash
sudo iptables -A FORWARD -p tcp -d 192.168.125.30 --dport 22 -m conntrack --ctstate NEW -j ACCEPT

sudo iptables -t nat -A PREROUTING -p tcp --dport 22 -j DNAT --to-destination 192.168.125.30:22
```

### 4.2 Test

```bash
# on Kali
ssh <client-user>@<WAN-IP>
hostname    # must show client1
```

---

## Step 5: Save and verify

```bash
# on firewall
sudo service iptables save

sudo iptables -t nat -L -n -v    # DNAT counters for 80 and 22 should increase
sudo iptables -L FORWARD -n -v    # NEW rules for 7000 and 22 should increase
```
