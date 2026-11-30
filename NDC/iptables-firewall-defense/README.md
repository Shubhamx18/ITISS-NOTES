# iptables Firewall Defense

Hands-on lab notes on defending a web server against DoS and Slowloris attacks using Linux `iptables`. Each note covers one iptables module with the same layout, so you can read them in any order.

---

## Folder Structure

```
iptables-firewall-defense/
├── README.md                          <- you are here (start here)
├── 01-iptables-limit-module.md        <- global rate limit
├── 02-iptables-connlimit-module.md    <- max connections per IP
├── 03-iptables-hashlimit-module.md    <- rate limit per IP (full option reference)
└── 04-iptables-recent-module.md       <- track and auto-ban attackers
```

The number in each file name is the suggested reading order.

---

## What Each File Covers

| File | Module | Question it answers | Scope |
|------|--------|---------------------|-------|
| `01-iptables-limit-module.md` | `limit` | How fast overall? | All clients combined |
| `02-iptables-connlimit-module.md` | `connlimit` | How many connections open at once? | Per source IP |
| `03-iptables-hashlimit-module.md` | `hashlimit` | How fast does each client send? | Per source IP |
| `04-iptables-recent-module.md` | `recent` | Has this IP misbehaved recently? | Per source IP, with memory |

---

## Lab Topology

| Role | IP | Notes |
|------|----|-------|
| Web Server | `192.168.125.15` | Python HTTP server on port `10000` |
| Firewall | `192.168.74.166` | `iptables` (NAT + filtering) |
| Attacker (Kali) | `192.168.74.109` | Generates attack traffic |

```
Kali (192.168.74.109) --:80--> Firewall (192.168.74.166) --:10000--> Web Server (192.168.125.15)
```

Port 80 on the firewall is forwarded (DNAT) to port 10000 on the web server.

---

## How Every Note Is Organized

Every file follows the same steps:

1. **Topology** - the three machines above
2. **Step 1: Base setup** - IP forwarding, NAT, and the return-traffic rule
3. **Step 2: Concept** - how the module works
4. **Step 3: Apply the rules** - commands with a part-by-part table
5. **Step 4: Test it** - attack from Kali, verify on the firewall
6. **Scenarios** - step-by-step walkthroughs of what happens in different situations (normal user, attacker, both at once)
7. **Pros and cons** - when to use it, and its limits
8. **Handy commands, reset and troubleshooting**

---

## Suggested Reading Order

1. Start with `01` to learn the basic idea of rate limiting.
2. Read `02` to see how Slowloris is stopped.
3. Read `03` for the per-IP version of `01`, plus every hashlimit option explained.
4. Finish with `04` to add automatic bans on top.

A strong setup layers them: `recent` ban, then `connlimit`, then `hashlimit`, then `ACCEPT`.

---

## Quick Start

On the web server:
```bash
python3 -m http.server 10000
```

On the firewall (as `root`), run the **Step 1: Base setup** block from any note, then apply the rules from the module you want to try. Test from Kali:
```bash
curl -I http://192.168.74.166
```

To start over, use the **Reset Everything** section at the bottom of any note.

---

## Requirements

- Linux firewall machine with `iptables` and root access
- `conntrack` tools (optional, for viewing connections)
- Kali (or any machine) with `curl`, `ab`, `hping3` or `slowhttptest` for testing

> Note: run these labs only on machines and networks you own or are authorized to test.
