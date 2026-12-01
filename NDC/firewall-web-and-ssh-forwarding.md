# iptables Network Firewall: Port Forwarding (Web + SSH)

- Firewall LAN (`ens224`): `192.168.125.10/24`
- Firewall WAN (`ens160`): Bridged, DHCP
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
sudo iptables -P INPUT DROP
sudo iptables -P FORWARD DROP
sudo iptables -P OUTPUT ACCEPT

# INPUT
sudo iptables -A INPUT -i lo -j ACCEPT
sudo iptables -A INPUT -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
sudo iptables -A INPUT -p icmp -j ACCEPT

# FORWARD (stateful replies + LAN to internet)
sudo iptables -A FORWARD -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
sudo iptables -A FORWARD -i ens224 -o ens160 -j ACCEPT

# POSTROUTING (internet access for LAN)
sudo iptables -t nat -A POSTROUTING -o ens160 -j MASQUERADE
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
# FORWARD: port after DNAT, so 7000
sudo iptables -A FORWARD -i ens160 -o ens224 -d 192.168.125.30 -p tcp --dport 7000 -m conntrack --ctstate NEW -j ACCEPT

# PREROUTING: port forwarding
sudo iptables -t nat -A PREROUTING -i ens160 -p tcp --dport 80 -j DNAT --to-destination 192.168.125.30:7000

sudo service iptables save
```

### 2.3 Test web

```bash
# on firewall: get WAN IP
ip -br addr show ens160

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
sudo iptables -A FORWARD -i ens160 -o ens224 -d 192.168.125.30 -p tcp --dport 22 -m conntrack --ctstate NEW -j ACCEPT

# PREROUTING: port forwarding
sudo iptables -t nat -A PREROUTING -i ens160 -p tcp --dport 22 -j DNAT --to-destination 192.168.125.30:22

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
