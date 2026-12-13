# wifiwarden

A DankMaterialShell plugin that shows who is connected to your hotspot and lets
you disconnect them.

NetworkManager's hotspot mode has no client list. The kernel knows everything —
`iw dev wlan0 station dump` prints every associated station with its signal and
byte counters — but nothing shows it to you. wifiwarden is that view, living in
your bar and your dashboard, styled like the rest of DMS.

```
  bar:        ... │ 📶 2 │ 14:32 │ 🔋 82% │ ...
  dashboard:  a "Hotspot" tab with one card per connected device
```

**Status: built, one install step left.** The binary and the plugin exist and
the plugin loads in DMS. Installing the binary to `/usr/bin` (so `pkexec` can
re-run it) needs your password: run `./install.sh`.

---

## What you get

| | |
|---|---|
| **Bar pill** | Appears only while clients are connected. Icon plus count. |
| **Popout** | Click the pill: every client, with a Disconnect button each. |
| **Dashboard tab** | A full tab in the DMS dash: one card per device with signal, current rate, total data and connection time. |
| **Disconnect** | One password prompt through DMS's own polkit modal, then the device is dropped. |

## What it does not do

- **No bandwidth limits.** Enforcing a cap needs a background daemon and
  firewall rules that outlive the app. Different product.
- **No history.** Nothing is written to disk. Totals are what the device has
  moved during this association, read from the kernel's counters; close DMS and
  the numbers are gone.
- **No standalone TUI or window.** The only interface is DMS.
- **No captive portal, DHCP control or firewall rules.**

---

## How it works

The plugin is QML. It runs one small binary and renders what comes back.

```
DMS plugin (QML) ── every 2 s ──> wifiwarden --json ──> iw dev wlan0 station dump
                                                                  │
                                                                  ▼
                                                          JSON: clients[]
Disconnect button ──> wifiwarden kick <mac> ──> pkexec ──> iw dev wlan0 station del <mac>
                                                  └─ DMS shows its polkit modal
```

| Piece | What it is | Privilege |
|---|---|---|
| `plugin/` | QML plugin, installed to `~/.config/dms/plugins/wifiwarden/` | none |
| `wifiwarden --json` | Reads the kernel, prints one JSON object | none |
| `wifiwarden kick <mac>` | Runs `pkexec` for the one privileged command | none |
| `wifiwarden _kick` | Hidden. Runs `iw … station del`. | root, via pkexec |

The JSON step is the whole interface between the two halves. The plugin has no
build step beyond copying files, and the binary has no knowledge of DMS.

### Read-only, with one exception

Every source the tool reads works as your normal user. Verified on the
reference machine:

| Source | Access |
|---|---|
| `iw dev wlan0 station dump` | works as a normal user, exit 0 |
| `iw dev wlan0 info` | works as a normal user |
| `/proc/net/arp`, `ip neigh` | readable |
| `getent hosts <ip>`, `avahi-browse` | readable; resolved `Android-2.local` in 2 ms |
| `nft list tables` | **denied** — not used |
| `/proc/net/nf_conntrack` | **denied** — not used |
| `/var/lib/NetworkManager/*.leases` | **denied** — not used; names come from mDNS |
| `wpa_cli status` | **denied** — not used |

The tool never reads DHCP leases or conntrack, so it needs no root to see
anything. The only privileged action is `iw … station del`, reached through
`pkexec`. Details in [`docs/privilege.md`](docs/privilege.md).

---

## What each device shows

Everything below comes from one `station dump` line plus one name lookup. No
extra process, no extra privilege, no state kept between refreshes.

| Field | Source | Cost |
|---|---|---|
| Name | mDNS hostname (`getent hosts`), else IP, else MAC | one lookup per new device, cached in memory |
| IP | `/proc/net/arp` for the AP interface | free |
| Signal | `signal:` line, in dBm | free |
| Current rate | byte-counter delta between refreshes | free |
| Total data | `rx bytes:` / `tx bytes:` — kernel counters for this association | free |
| Connected for | `connected time:` | free |
| Idle for | `inactive time:` | free |
| MAC | station line | free |

**"Connected for" is the kernel's number, not ours.** It resets when the device
reconnects, exactly like the device's own view of the session. There is nothing
to maintain and nothing that can drift.

**Totals are per association, not per day.** A phone that reconnects at
midnight starts again from zero. That is the honest number: the kernel does not
keep per-device history, and inventing one means writing to disk, which this
tool does not do.

---

## The bar pill

- **Hidden at zero.** No clients, no pill. The bar shows nothing.
- **Visible with clients:** an icon plus the count, e.g. `📶 2`.
- Clicking opens the popout.

The pill appearing and disappearing shifts the bar by its width. Accepted: a
permanent empty pill costs space every hour of every day, and the shift only
happens when someone joins or leaves.

## The popout

```
┌──────────────────────────────────────┐
│  arch-hs · 2 devices                 │
│                                      │
│  Android-2.local            10.42.0.59 │
│  ▂▄▆█ -31 dBm   ↓ 1.2 MB/s  ↑ 40 KB/s│
│                           [Disconnect]│
│                                      │
│  192.168.1.44             10.42.0.61 │
│  ▂▄▆_ -62 dBm   ↓ 0 B/s     ↑ 0 B/s  │
│                           [Disconnect]│
└──────────────────────────────────────┘
```

The popout is for acting, not reading: name, IP, signal, live rate, and the
button. No confirmation dialog — the password prompt is the confirmation.

## The dashboard tab

The same data, with room to breathe. One card per device:

```
┌─────────────────────────────┐  ┌─────────────────────────────┐
│ Android-2.local               │  │ 192.168.1.44                │
│ OnePlus CPH2413             │  │                             │
│ 10.42.0.59                  │  │ 10.42.0.61                  │
│                             │  │                             │
│ ▂▄▆█ -31 dBm                │  │ ▂▄▆_ -62 dBm                │
│ ↓ 9.8 MB   ↑ 186 MB         │  │ ↓ 0 B      ↑ 0 B            │
│ connected 1h 01m · idle 1s  │  │ connected 12m · idle 4m 20s │
│                             │  │                             │
│              [ Disconnect ] │  │              [ Disconnect ] │
└─────────────────────────────┘  └─────────────────────────────┘
```

---

## Install

```
./install.sh
```

then restart DMS and enable "Hotspot Clients" in Settings → Plugins. The script
does exactly this:

```
source tree                     everything lives in this one directory
├── src/                        the Rust binary
├── plugin/                     plugin.json + QML
├── tests/fixtures/*.json       captured `iw` output, used by the tests
└── install.sh

/usr/bin/wifiwarden             the binary, installed (pkexec refuses a binary
                                users can replace, so not ~/.local/bin)
~/.config/dms/plugins/wifiwarden/   copied from plugin/
```

No systemd service, no daemon user, no polkit policy file, no sudoers entry,
no firewall changes.

---

## Requirements

- Linux with a WiFi adapter that supports AP mode (reference: `wlan0`, `iw`
  6.17, NetworkManager hotspot at `10.42.0.1/24`)
- `iw`
- `pkexec` and polkit with an authentication agent in the session (DMS provides
  one)
- DankMaterialShell 2.1 or later
- Optional: `avahi` for mDNS hostnames. Without it, devices show as IP and MAC.

---

## Documentation

| File | Contents |
|---|---|
| [`docs/superpowers/specs/2026-12-13-wifiwarden-design.md`](docs/superpowers/specs/2026-12-13-wifiwarden-design.md) | The design, as approved: verified facts, JSON contract, surfaces, privileges, risks. |
| [`docs/superpowers/plans/2026-12-13-wifiwarden-v1.md`](docs/superpowers/plans/2026-12-13-wifiwarden-v1.md) | The implementation plan: nine tasks, each with its failing test first. |
| [`PLAN.md`](PLAN.md) | The roadmap: milestones and what "done" means for each. |
| [`docs/plugin.md`](docs/plugin.md) | DMS plugin structure: manifest, pill, popout, dash tab, data contract. |
| [`docs/privilege.md`](docs/privilege.md) | The one privileged action, and why `pkexec` is enough. |
| [`docs/rejected-daemon.md`](docs/rejected-daemon.md) | The D-Bus daemon we considered and did not take. |
