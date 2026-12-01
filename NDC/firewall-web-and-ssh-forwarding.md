# iptables Network Firewall: Port Forwarding (Web + SSH)

- Firewall LAN IP: `192.168.125.10`
- Firewall WAN: Bridged, DHCP
- Client: `192.168.125.30`, website on port `7000`

---

## Step 1: Firewall base setup

### 1.1 Enable IP forwarding

```bash
echo "net.ipv4.ip_forward = 1" | sudo tee /etc/sysctl.d/99-forward.conf
sudo sysctl --system
sysctl net.ipv4.ip_forward    # must be 1
```

### 1.2 Install iptables service

```bash
sudo dnf install -y iptables-services
sudo systemctl enable --now iptables
```

### 1.3 Add base rules

```bash
# clear old rules
sudo iptables -F
sudo iptables -t nat -F
sudo iptables -X

# INPUT
sudo iptables -A INPUT -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
sudo iptables -A INPUT -p icmp -j ACCEPT

# FORWARD (replies + LAN to internet)
sudo iptables -A FORWARD -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
sudo iptables -A FORWARD -s 192.168.125.0/24 -j ACCEPT

# POSTROUTING (internet access for LAN)
sudo iptables -t nat -A POSTROUTING -s 192.168.125.0/24 -j MASQUERADE
```

---

## Step 2: Web forwarding (WAN-IP:80 -> client:7000)

### 2.1 Client: create website on port 7000

```bash
mkdir -p /root/web1
echo "<h1> Assignment 2 Question 1 </h1>" > /root/web1/index.html
cd /root/web1
python3 -m http.server 7000
```

### 2.2 Firewall: add web rules

```bash
# FORWARD (port after DNAT, so 7000)
sudo iptables -A FORWARD -p tcp -d 192.168.125.30 --dport 7000 -j ACCEPT

# PREROUTING
sudo iptables -t nat -A PREROUTING -p tcp --dport 80 -j DNAT --to-destination 192.168.125.30:7000

sudo service iptables save
```

### 2.3 Test web

```bash
# on firewall: get WAN IP
ip -br addr

# on Kali
curl http://<WAN-IP>    # must show: Assignment 2 Question 1
```

---

## Step 3: SSH forwarding (WAN-IP:22 -> client:22)

### 3.1 Client: start SSH

```bash
sudo systemctl enable --now sshd
```

### 3.2 Firewall: add SSH rules

```bash
# FORWARD
sudo iptables -A FORWARD -p tcp -d 192.168.125.30 --dport 22 -j ACCEPT

# PREROUTING
sudo iptables -t nat -A PREROUTING -p tcp --dport 22 -j DNAT --to-destination 192.168.125.30:22

sudo service iptables save
```

### 3.3 Test SSH

```bash
# on Kali
ssh <client-user>@<WAN-IP>
hostname    # must show client1
```

---

## Check counters

```bash
# on firewall
sudo iptables -t nat -L -n -v
sudo iptables -L FORWARD -n -v
```
