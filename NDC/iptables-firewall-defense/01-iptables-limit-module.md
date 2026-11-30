# iptables `limit` Module: Global Rate Limiting

> **One-line summary:** `limit` caps how many matching packets are allowed per second **in total** (all clients combined). It is the simplest defense, and the least precise.

---

## What You'll Learn
- How the token-bucket (`--limit` / `--limit-burst`) works
- How to protect the web server from a SYN flood
- Why `limit` alone is *not* per-IP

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

## Step 2 — Concept: The Token Bucket

Imagine a bucket that holds tokens:
- `--limit-burst 20` → bucket holds **20 tokens** (the burst allowance)
- `--limit 10/second` → **10 new tokens** are added every second
- Each matching packet **uses 1 token**. No tokens left → the rule stops matching.

So the firewall allows a short burst of 20, then settles to a steady 10 per second.

---

## Step 3 — Apply the Rules

```bash
# Accept NEW connection attempts (SYN) only while tokens remain
iptables -A FORWARD -p tcp -d 192.168.125.15 --dport 10000 --syn \
         -m limit --limit 10/second --limit-burst 20 -j ACCEPT

# Everything over the limit is dropped
iptables -A FORWARD -p tcp -d 192.168.125.15 --dport 10000 --syn -j DROP
```

| Part | Meaning |
|------|---------|
| `--syn` | Match only the first packet of a TCP connection |
| `-m limit` | Load the rate-limit module |
| `-j ACCEPT` | Packets *within* the limit are accepted |
| 2nd rule `-j DROP` | Packets that exceeded the limit land here |

> Warning: **Order matters.** The `ACCEPT` rule must come *before* the `DROP` rule.

---

## Step 4 — Test It

**From Kali (flood):**
```bash
hping3 -S -p 80 --faster 192.168.74.166
```
or a simple loop:
```bash
for i in $(seq 1 200); do curl -s -o /dev/null http://192.168.74.166 & done; wait
```

**On the Firewall (watch the counters):**
```bash
watch -n1 'iptables -L FORWARD -n -v --line-numbers'
```
Expected: The `DROP` rule's packet counter should rise during the flood.

---

## Scenarios: What Happens Step by Step

Analogy used in every scenario: a **ticket box**. Each new connection (SYN) needs 1 ticket to reach the web server. The box holds 20 tickets (`--limit-burst 20`) and a machine adds 10 tickets per second (`--limit 10/second`). One box is shared by **everyone**.

### Scenario 1: A normal user visits the site

| Step | What happens |
|------|--------------|
| 1 | The user's browser sends 1 SYN. |
| 2 | The box has 20 tickets. The SYN takes 1 and passes (ACCEPT). |
| 3 | The machine refills the box almost immediately. |

Result: the user is never affected, because normal traffic uses far fewer than 10 tickets per second.

### Scenario 2: The attacker floods 1000 SYN per second

| Time | Box before | Attacker sends | Passed | Dropped | Box after |
|------|-----------|----------------|--------|---------|-----------|
| Second 0 | 20 | 1000 | 20 | 980 | 0 |
| Second 1 | 10 (refilled) | 1000 | 10 | 990 | 0 |
| Second 2 | 10 (refilled) | 1000 | 10 | 990 | 0 |

Result: the web server receives about 10 new connections per second, no matter how hard the attacker sends.

### Scenario 3: The attacker and a real user at the same time (the weakness)

| Step | What happens |
|------|--------------|
| 1 | The attacker's thousands of SYN packets empty the shared box every second. |
| 2 | A real user's SYN arrives. The box is empty (the attacker took the tickets). |
| 3 | The real user's SYN is DROPPED, exactly like the attacker's. |

Result: the server survives, but real users are blocked too. `limit` cannot tell who is who. This is why `hashlimit` (one box **per IP**) exists.

### Scenario 4: The attack stops

| Time after the attack ends | Box |
|---------------------------|-----|
| 0 s | 0 tickets |
| 1 s | 10 tickets |
| 2 s | 20 tickets (full, the maximum) |

Result: after about 2 seconds the box is full again and everything returns to normal.

### Scenario 5: Reading your `watch` output

| Counter | What it tells you |
|---------|-------------------|
| ACCEPT (limit) rule packets | How many SYN got a ticket |
| DROP rule packets | How many SYN found the box empty |
| DROP much larger than ACCEPT | You are being flooded and the limit is working |

---

## Pros & Cons

| Pros | Cons |
|--------|--------|
| Very simple, one rule | **Global**: one attacker can use up the whole budget |
| Stops basic SYN floods | Legitimate users get dropped too during an attack |
| No extra setup | No memory of who the attacker is |

Next: Need per-IP control? Use **`hashlimit`** or **`connlimit`**.


## Per-IP version using hashlimit

`limit` shares one budget across all clients. To make the **same policy per client**, swap `-m limit` for `-m hashlimit` and choose `srcip` as the key:

```bash
iptables -A FORWARD -p tcp -d 192.168.125.15 --dport 10000 --syn \
         -m hashlimit --hashlimit-name syn_per_ip --hashlimit-mode srcip \
         --hashlimit-upto 10/second --hashlimit-burst 20 -j ACCEPT
iptables -A FORWARD -p tcp -d 192.168.125.15 --dport 10000 --syn -j DROP
```

| `limit` option | `hashlimit` equivalent |
|----------------|------------------------|
| `--limit 10/second` | `--hashlimit-upto 10/second` |
| `--limit-burst 20` | `--hashlimit-burst 20` |
| (none, always global) | `--hashlimit-mode srcip` plus `--hashlimit-name` |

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
