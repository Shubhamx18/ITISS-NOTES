# iptables `recent` Module: Track and Auto-Ban Attackers

> **One-line summary:** `recent` remembers source IPs in a list. You can record attempts, count them in a time window, and **automatically ban** repeat offenders.

---

## What You'll Learn
- How `--set`, `--rcheck`, `--update` and `--hitcount` work
- How to build a "10 attempts in 10 seconds = banned for 60 seconds" rule set
- How to view and clear the ban list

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

## Step 2 — Concept: The Flags

| Flag | What it does |
|------|--------------|
| `--set` | Add the source IP (with a timestamp) to the list |
| `--rcheck` | Check if the IP is in the list. **No** timestamp update |
| `--update` | Check **and** refresh the timestamp (extends the ban) |
| `--seconds N` | Only count entries newer than N seconds |
| `--hitcount N` | Only match if the IP has **at least N** entries |
| `--remove` | Delete the IP from the list |

**Our plan uses two lists:**
- `TRACK`: records every new connection attempt
- `BANNED`: IPs that went too fast

---

## Step 3 — Apply the Rules

Order is critical. Run these **in this order**:

```bash
# 1) Already banned in the last 60s? Drop immediately.
iptables -A FORWARD -p tcp -d 192.168.125.15 --dport 10000 --syn \
         -m recent --name BANNED --rcheck --seconds 60 -j DROP

# 2) 10+ attempts in the last 10s? Add to BANNED and drop.
iptables -A FORWARD -p tcp -d 192.168.125.15 --dport 10000 --syn \
         -m recent --name TRACK --rcheck --seconds 10 --hitcount 10 \
         -m recent --name BANNED --set -j DROP

# 3) Otherwise, record this attempt.
iptables -A FORWARD -p tcp -d 192.168.125.15 --dport 10000 --syn \
         -m recent --name TRACK --set

# 4) Accept the connection.
iptables -A FORWARD -p tcp -d 192.168.125.15 --dport 10000 -j ACCEPT
```

**Flow of one new connection:**
```
New SYN --> in BANNED? --yes--> DROP
              |no
              v
        10+ hits in 10s? --yes--> add to BANNED + DROP
              |no
              v
        record in TRACK --> ACCEPT
```

> Note: To make the ban *sticky* (every attempt during the ban resets the timer), change rule 1 from `--rcheck` to `--update`.

---

## Step 4 — Test It

**From Kali:**
```bash
for i in $(seq 1 30); do curl -s -o /dev/null -m 2 http://192.168.74.166; done
curl -m 5 http://192.168.74.166     # should now time out (banned)
```

**On the Firewall:**
```bash
cat /proc/net/xt_recent/TRACK        # recent attempts
cat /proc/net/xt_recent/BANNED       # banned IPs
```
Expected: After ~10 fast attempts, `192.168.74.109` appears in `BANNED` and requests time out. After 60 seconds without activity it works again.

**Manually unban an IP:**
```bash
echo -192.168.74.109 > /proc/net/xt_recent/BANNED
```
(note the `-` in front of the IP)

**Clear a list completely:**
```bash
echo / > /proc/net/xt_recent/BANNED
```

---

## Pros & Cons

| Pros | Cons |
|--------|--------|
| Automatic ban with a cool-down | Defaults: list holds ~100 IPs, 20 hits each (tunable via module params) |
| Stateful: remembers behaviour | Spoofed source IPs could get *innocent* IPs banned |
| Easy to inspect and unban via `/proc` | More rules, so order mistakes are easy |


## Using hashlimit instead of the TRACK list

In the rules above, the `TRACK` list counts attempts. `hashlimit` can do that counting for you, with a smoother token-bucket rate instead of a hard "N hits in M seconds" window. Keep `recent` only for the ban list:

```bash
# 1) Banned? Drop.
iptables -A FORWARD -p tcp -d 192.168.125.15 --dport 10000 --syn \
         -m recent --name BANNED --rcheck --seconds 60 -j DROP

# 2) Too fast? Add to BANNED and drop.
iptables -A FORWARD -p tcp -d 192.168.125.15 --dport 10000 --syn \
         -m hashlimit --hashlimit-name ip_rate --hashlimit-mode srcip \
         --hashlimit-above 5/second --hashlimit-burst 10 \
         -m recent --name BANNED --set -j DROP

# 3) Accept.
iptables -A FORWARD -p tcp -d 192.168.125.15 --dport 10000 -j ACCEPT
```

| | `recent` TRACK list | `hashlimit` |
|--|---------------------|-------------|
| Counting style | Hits inside a time window | Token bucket (rate plus burst) |
| Rules needed | 2 (check and set) | 1 |
| Memory of offenders | Yes (with the BANNED list) | No, so pair it with `recent` for bans |

See `03-iptables-hashlimit-module.md` for every hashlimit option.

---

## Putting It All Together

| Module | Answers the question | Scope |
|--------|---------------------|-------|
| `limit` | How fast overall? | Global |
| `hashlimit` | How fast **per IP**? | Per IP |
| `connlimit` | How many at once **per IP**? | Per IP |
| `recent` | Has this IP misbehaved **recently**? | Per IP, with memory |

A strong setup layers them: `recent` ban → `connlimit` → `hashlimit` → `ACCEPT`.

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
