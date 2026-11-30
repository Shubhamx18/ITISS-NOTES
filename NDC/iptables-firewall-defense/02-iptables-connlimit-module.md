# iptables `connlimit` Module: Limit Concurrent Connections per IP

> **One-line summary:** `connlimit` caps how many **simultaneous** connections one source IP may hold open. It is the classic defense against **Slowloris**.

---

## What You'll Learn
- What Slowloris is and why it hurts a single-threaded server
- How to cap concurrent connections per IP
- How to test and read the results

---

## Network Topology

| Role | IP | Notes |
|------|----|-------|
| Web Server | `192.168.125.15` | Python HTTP server on port `10000` |
| Firewall | `192.168.74.166` | Linux `iptables` (NAT + filtering) |
| Attacker (Kali) | `192.168.74.109` | Generates the attack traffic |

```
[Kali 192.168.74.109] --:80--> [Firewall 192.168.74.166] --:10000--> [Web Server 192.168.125.15]
                                  DNAT + filter rules
```

> Note: **Key idea:** DNAT happens in `PREROUTING`, *before* the `FORWARD` chain. So inside `FORWARD`, the packet's destination is already `192.168.125.15:10000`, and that is what our rules match.

---

## Step 1 — Base Setup (NAT & Forwarding)

**On the Web Server (`192.168.125.15`):**
```bash
python3 -m http.server 10000
```

**On the Firewall (`192.168.74.166`), as `root`:**
```bash
# Enable IP forwarding (required for NAT)
sysctl -w net.ipv4.ip_forward=1

# Flush old rules
iptables -F FORWARD
iptables -t nat -F PREROUTING
iptables -t nat -F POSTROUTING

# NAT: port 80 -> web server port 10000
iptables -t nat -A PREROUTING  -p tcp --dport 80 -j DNAT --to-destination 192.168.125.15:10000
iptables -t nat -A POSTROUTING -d 192.168.125.15 -p tcp --dport 10000 -j MASQUERADE

# Allow return traffic (CRITICAL - without this, replies are lost)
iptables -A FORWARD -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
```

**Check it works (from Kali):**
```bash
curl -I http://192.168.74.166
```
Expected: You should get `HTTP/1.0 200 OK`.

---

## Step 2 — Concept: Why Slowloris Works

A single-threaded Python server handles **one connection at a time**.

**Slowloris** opens connections and sends headers *very slowly*, never finishing. The server waits on each one, so real users are stuck behind them.

`connlimit` counts open connections per source IP and rejects new ones above your limit, so one attacker cannot hold the server hostage with dozens of sockets.

---

## Step 3 — Apply the Rule

```bash
iptables -A FORWARD -p tcp -d 192.168.125.15 --dport 10000 \
         -m connlimit --connlimit-above 2 --connlimit-mask 32 \
         -j REJECT --reject-with tcp-reset

# Let everything else through (needed if your FORWARD policy is DROP)
iptables -A FORWARD -p tcp -d 192.168.125.15 --dport 10000 -j ACCEPT
```

| Part | Meaning |
|------|---------|
| `--connlimit-above 2` | Match when the IP already has **more than 2** connections |
| `--connlimit-mask 32` | Count per single IP (`/32`). Use `24` to count per whole subnet |
| `-j REJECT --reject-with tcp-reset` | Immediately tell the client "no" (faster than a silent drop) |

> Warning: The established-traffic rule from Step 1 sits *above*, so only **new** connections are counted here.

---

## Step 4 — Test It

**From Kali (Slowloris-style):**
```bash
slowhttptest -c 50 -H -i 10 -r 10 -t GET -u http://192.168.74.166 -p 3
```
or hold several connections manually:
```bash
for i in 1 2 3 4 5; do (nc 192.168.74.166 80 &) ; done
```

**On the Firewall:**
```bash
conntrack -L | grep 192.168.74.109 | grep 10000      # how many connections?
iptables -L FORWARD -n -v --line-numbers             # REJECT counter rising?
```
Expected: Only **2** connections from Kali stay open; the rest are reset.

---

## Pros & Cons

| Pros | Cons |
|--------|--------|
| Per-IP, targets Slowloris directly | Doesn't limit connection **rate**, only concurrency |
| Simple, low overhead | Attackers behind NAT / many IPs can bypass it |
| Fair to other clients | Limit too low can block users sharing one IP (office, campus) |

> Note: **Honest note:** with a *single-threaded* server, even 1–2 slow connections can still stall it. `connlimit` reduces the damage; combine it with `hashlimit` or `recent`, and set a timeout on the server if possible.


## Combining connlimit with hashlimit

`connlimit` and `hashlimit` answer different questions, so they work well together:

| Module | Question | Key option |
|--------|----------|-----------|
| `connlimit` | How many connections are open **right now**? | `--connlimit-above N` |
| `hashlimit` | How fast are **new** connections arriving? | `--hashlimit-above RATE` |

The grouping options are also similar: `--connlimit-mask 24` groups by subnet, just like `--hashlimit-srcmask 24`.

```bash
# 1) Too many new connections per second from one IP? Drop.
iptables -A FORWARD -p tcp -d 192.168.125.15 --dport 10000 --syn \
         -m hashlimit --hashlimit-name ip_rate --hashlimit-mode srcip \
         --hashlimit-above 5/second --hashlimit-burst 10 -j DROP

# 2) Too many simultaneous connections from one IP? Reject.
iptables -A FORWARD -p tcp -d 192.168.125.15 --dport 10000 \
         -m connlimit --connlimit-above 2 --connlimit-mask 32 \
         -j REJECT --reject-with tcp-reset

# 3) Otherwise accept.
iptables -A FORWARD -p tcp -d 192.168.125.15 --dport 10000 -j ACCEPT
```

See `03-iptables-hashlimit-module.md` for every hashlimit option.

---

## Handy Commands

```bash
iptables -L FORWARD -n -v --line-numbers   # rules + packet counters
iptables -t nat -L -n -v                   # NAT rules
conntrack -L | grep 10000                  # live tracked connections
```

## Reset Everything

```bash
iptables -F FORWARD
iptables -t nat -F PREROUTING
iptables -t nat -F POSTROUTING
```
Then redo **Step 1** to restore plain forwarding.

## Troubleshooting

| Problem | Likely cause |
|---------|--------------|
| Nothing works at all | `ip_forward` is 0, or the `ESTABLISHED,RELATED` rule is missing |
| Page loads but is slow/broken | Web server not running on `10000`, or no MASQUERADE rule |
| Rule never triggers (counter = 0) | Rule is placed *after* an `ACCEPT` that matches first. Order matters! |
| You locked yourself out | Run the reset above from the firewall console |
