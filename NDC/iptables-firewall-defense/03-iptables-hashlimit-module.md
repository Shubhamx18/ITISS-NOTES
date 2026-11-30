# iptables `hashlimit` Module: Per-IP Rate Limiting

> **One-line summary:** `hashlimit` works like `limit`, but keeps a **separate bucket for every source IP**. One noisy client no longer affects everyone else.

---

## What You'll Learn
- The difference between `limit` and `hashlimit`
- How to rate-limit new connections per source IP
- How to inspect the hash table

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

## Step 2 — Concept: `limit` vs `hashlimit`

| | `limit` | `hashlimit` |
|--|---------|-------------|
| Bucket | **One** shared bucket | **One per** source IP (or other key) |
| Attacker impact | Hurts everyone | Hurts only the attacker |
| Best for | Quick global protection | Fair, targeted protection |

---

## Step 3 — Apply the Rules

```bash
# Drop NEW connections from an IP that exceeds 5/second (burst 10)
iptables -A FORWARD -p tcp -d 192.168.125.15 --dport 10000 --syn \
         -m hashlimit --hashlimit-name http_rate \
         --hashlimit-mode srcip \
         --hashlimit-above 5/second --hashlimit-burst 10 \
         -j DROP

# Everyone else is accepted
iptables -A FORWARD -p tcp -d 192.168.125.15 --dport 10000 -j ACCEPT
```

| Part | Meaning |
|------|---------|
| `--hashlimit-name http_rate` | Name of the table (visible in `/proc`) |
| `--hashlimit-mode srcip` | One bucket **per source IP** |
| `--hashlimit-above 5/second` | Match (and drop) when the IP goes **above** 5/s |
| `--hashlimit-burst 10` | Short bursts up to 10 are tolerated |

> Note: Other modes: `dstip`, `srcip,dstport`, … Use `srcip` for per-client limits.

---


## Step 3A - Every hashlimit Option Explained

### How hashlimit works internally

1. A packet matches the rest of the rule (`-p tcp`, `--dport 10000`, `--syn`, ...).
2. `hashlimit` builds a **key** from the packet using `--hashlimit-mode` (for example, the source IP).
3. It looks the key up in a **hash table**. A new key gets a fresh bucket that starts full (the burst).
4. Each packet takes one token. Tokens refill at the configured rate (for `5/second`, one token every 200 ms).
5. `--hashlimit-upto` or `--hashlimit-above` decides whether the rule **matches** based on that bucket.

So `hashlimit` = the `limit` token bucket, but one bucket per key instead of one shared bucket.

### Option reference

| Option | Required? | Default | What it does |
|--------|-----------|---------|--------------|
| `--hashlimit-name NAME` | Yes | none | Name of the hash table. Shows up as `/proc/net/ipt_hashlimit/NAME`. Use a unique name per rule. |
| `--hashlimit-mode MODES` | Yes | none | What defines a "client": `srcip`, `dstip`, `srcport`, `dstport`, or a comma-separated mix. |
| `--hashlimit-upto RATE` | One of upto/above | none | Rule **matches while the rate is at or below** RATE. |
| `--hashlimit-above RATE` | One of upto/above | none | Rule **matches once the rate goes above** RATE. |
| `--hashlimit-burst N` | No | 5 | Bucket size: how many packets may pass instantly before the rate applies. |
| `--hashlimit-srcmask N` | No | 32 | Group source IPs by prefix length. `24` = whole `/24` subnet shares one bucket. |
| `--hashlimit-dstmask N` | No | 32 | Same idea for destination IPs. |
| `--hashlimit-htable-size N` | No | kernel chooses | Number of hash buckets (lookup speed). |
| `--hashlimit-htable-max N` | No | kernel chooses | Maximum number of tracked keys (memory cap). |
| `--hashlimit-htable-expire MS` | No | 1000 | Remove a key after it has been idle this many milliseconds. |
| `--hashlimit-htable-gcinterval MS` | No | 1000 | How often (ms) expired keys are cleaned up. |

> Note: defaults can differ slightly between kernel and iptables versions. Check yours with `iptables -m hashlimit --help`.

**Rate format:** `N/second`, `N/minute`, `N/hour`, `N/day`. Newer iptables versions also accept byte rates such as `500kb/s` or `1mb/s` (burst is then counted in bytes).

### upto vs above: two ways to write the same policy

**Pattern A: allow what is under the limit (`upto`), drop the rest**
```bash
iptables -A FORWARD -p tcp -d 192.168.125.15 --dport 10000 --syn \
         -m hashlimit --hashlimit-name ip_rate --hashlimit-mode srcip \
         --hashlimit-upto 5/second --hashlimit-burst 10 -j ACCEPT
iptables -A FORWARD -p tcp -d 192.168.125.15 --dport 10000 --syn -j DROP
```

**Pattern B: drop what is over the limit (`above`), allow the rest**
```bash
iptables -A FORWARD -p tcp -d 192.168.125.15 --dport 10000 --syn \
         -m hashlimit --hashlimit-name ip_rate --hashlimit-mode srcip \
         --hashlimit-above 5/second --hashlimit-burst 10 -j DROP
iptables -A FORWARD -p tcp -d 192.168.125.15 --dport 10000 -j ACCEPT
```

Both give the same result. Pattern B is shorter and is the one used in this lab.

### Worked example: rate 5/second, burst 10

- A client's first 10 new connections pass instantly (the full bucket).
- After that, only one new connection per 200 ms passes (5 per second).
- If the client stops for 2 seconds, the bucket refills and it can burst again.

### Choosing `--hashlimit-mode`

| Mode | One bucket per... | Typical use |
|------|-------------------|-------------|
| `srcip` | client IP | Stop one client flooding (this lab) |
| `srcip,dstport` | client IP and target port | Separate limits for each service per client |
| `dstip` | destination IP | Cap total load on one server, no matter who sends |
| `dstport` | target port | Cap total load on one service |
| `srcip` + `--hashlimit-srcmask 24` | whole /24 subnet | Treat a subnet as one client |

### More examples

**Per subnet (a /24 shares one budget):**
```bash
iptables -A FORWARD -p tcp -d 192.168.125.15 --dport 10000 --syn \
         -m hashlimit --hashlimit-name subnet_rate --hashlimit-mode srcip \
         --hashlimit-srcmask 24 --hashlimit-above 20/second -j DROP
```

**Per client, per port:**
```bash
iptables -A FORWARD -p tcp -d 192.168.125.15 --syn \
         -m hashlimit --hashlimit-name ip_port_rate --hashlimit-mode srcip,dstport \
         --hashlimit-above 5/second --hashlimit-burst 10 -j DROP
```

**Bandwidth cap per client (newer iptables):**
```bash
iptables -A FORWARD -d 192.168.125.15 -p tcp --dport 10000 \
         -m hashlimit --hashlimit-name bw --hashlimit-mode srcip \
         --hashlimit-above 500kb/s --hashlimit-burst 1mb -j DROP
```

**Tuning the table for many clients:**
```bash
iptables -A FORWARD -p tcp -d 192.168.125.15 --dport 10000 --syn \
         -m hashlimit --hashlimit-name ip_rate --hashlimit-mode srcip \
         --hashlimit-above 5/second --hashlimit-burst 10 \
         --hashlimit-htable-size 2048 --hashlimit-htable-max 16384 \
         --hashlimit-htable-expire 60000 -j DROP
```
A longer `htable-expire` makes the firewall remember a client for longer between requests.

### Inspecting the table

```bash
cat /proc/net/ipt_hashlimit/ip_rate
```
Each line is one tracked key (for example, one source IP) with its expiry time and remaining credit. If the file is empty, no matching traffic has been seen yet.

---

## Step 4 — Test It

**From Kali (fast requests):**
```bash
ab -n 500 -c 20 http://192.168.74.166/
```
or:
```bash
for i in $(seq 1 100); do curl -s -o /dev/null -w "%{http_code}\n" http://192.168.74.166; done
```

**From another machine (normal user):** `curl http://192.168.74.166` should keep working. 

**On the Firewall:**
```bash
cat /proc/net/ipt_hashlimit/http_rate        # per-IP entries
iptables -L FORWARD -n -v --line-numbers     # DROP counter rising?
```

---

## Scenarios: What Happens Step by Step

Analogy used in every scenario: **every client gets their own ticket box**. Settings: `--hashlimit-above 5/second` and `--hashlimit-burst 10`, so each box holds 10 tickets and is refilled at 5 per second (1 ticket every 0.2 s). The firewall finds the right box using the client's source IP (`--hashlimit-mode srcip`). With `-j DROP`, a SYN is dropped only when **its own box** is empty.

### Scenario 1: A normal user visits the site

| Step | What happens |
|------|--------------|
| 1 | The user's SYN arrives. The firewall looks up the box for that IP. It is new, so it starts full (10 tickets). |
| 2 | The SYN takes 1 ticket. The rate is not above 5/second, so the rule does not match. |
| 3 | The next rule ACCEPTs it. |

Result: normal users never run out of tickets.

### Scenario 2: The attacker floods 1000 SYN per second

| Time | Attacker's box before | Sent | Passed | Dropped | Box after |
|------|----------------------|------|--------|---------|-----------|
| Second 0 | 10 | 1000 | 10 | 990 | 0 |
| Second 1 | 5 (refilled) | 1000 | 5 | 995 | 0 |
| Second 2 | 5 (refilled) | 1000 | 5 | 995 | 0 |

Result: the attacker is held to about 5 new connections per second.

### Scenario 3: The attacker and a real user at the same time

| Step | What happens |
|------|--------------|
| 1 | The attacker empties **the attacker's** box. |
| 2 | A real user's SYN arrives. The firewall looks up **the real user's** box. It is full. |
| 3 | The real user's SYN is ACCEPTED. |

Result: this is the main advantage over `limit`. The attacker only hurts themselves.

### Scenario 4: Two attackers

| Step | What happens |
|------|--------------|
| 1 | Attacker A and Attacker B each have their own box. |
| 2 | Each is limited to about 5 per second. |
| 3 | The server receives about 5 + 5 = 10 per second. |

Result: the total load grows with the number of attacker IPs. For a distributed attack, add a global `limit` rule or a `dstip` mode rule (see the mode table above).

### Scenario 5: A client pauses, then returns

| Pause | The client's box |
|-------|------------------|
| 0 s | 0 tickets |
| 1 s | 5 tickets |
| 2 s | 10 tickets (full) |

Result: after a 2 second pause the client can burst 10 connections again.

### Scenario 6: A client goes quiet for a long time

| Step | What happens |
|------|--------------|
| 1 | The client sends nothing for longer than `--hashlimit-htable-expire` (default 1000 ms). |
| 2 | The firewall deletes that client's table entry to save memory. |
| 3 | The next SYN creates a new box that starts full. |

Result: a short expiry means clients are forgotten quickly. A longer expiry (for example `60000` ms) remembers them longer.

### Scenario 7: A subnet shares one box

| Setting | What happens |
|---------|--------------|
| `--hashlimit-mode srcip` | One box per IP. |
| `--hashlimit-mode srcip --hashlimit-srcmask 24` | All IPs in the same /24 share one box. One noisy host can use up the budget for its neighbors. |

### Scenario 8: What hashlimit does not catch

| Step | What happens |
|------|--------------|
| 1 | Slowloris opens only a few connections per second, below 5/second. |
| 2 | Each connection stays open for a long time. |
| 3 | `hashlimit` sees a low rate, so every connection is ACCEPTED. |

Result: `hashlimit` limits **speed**, not **how many stay open**. Add `connlimit` for that.

---

## Pros & Cons

| Pros | Cons |
|--------|--------|
| Per-IP fairness | Limits **rate**, not concurrent open connections (Slowloris slips through) |
| Fine-grained modes and masks | Slightly more complex syntax |
| Great against floods | Many spoofed/distributed IPs can still add up |

Next: Pair it with **`connlimit`** for full coverage: `hashlimit` = *how fast*, `connlimit` = *how many at once*.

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
