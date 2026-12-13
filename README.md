# wifiwarden

A DankMaterialShell bar widget that lists the devices connected to your Linux hotspot and lets you disconnect them.

NetworkManager's hotspot mode has no client list, so you can't tell who is on your Wi-Fi. The kernel already knows, and wifiwarden puts that in your bar.

![Popout](docs/preview.png)

Click the icon in the bar to open the popout. Each device shows its name, model, signal strength, current download and upload speed, total data and time connected. The IP and MAC are one click away from your clipboard.

The bar icon turns blue with a count while someone is connected. When a new device joins, you get a normal desktop notification.

![Join notification](docs/notification.png)

## Install

You need DankMaterialShell, `iw`, `pkexec` (polkit) and a Rust toolchain. Your Wi-Fi driver must expose station info, and `iw dev wlan0 station dump` will tell you if it does.

```
./install.sh
dms ipc call plugins reload wifiwarden
```

Then add "Hotspot Clients" to your bar in DMS settings. The script builds the binary, copies it to `/usr/bin/wifiwarden` (the only step that asks for sudo) and copies the plugin into `~/.config/dms/plugins/wifiwarden`. To remove it, delete those two paths.

## How it works

The widget runs `wifiwarden --json` every two seconds. The binary reads `iw dev <iface> station dump`, `/proc/net/arp` and mDNS, prints one JSON object and exits. It needs no root, keeps no state and writes nothing to disk. Speeds are the difference between two polls.

Disconnect runs `pkexec wifiwarden _kick <iface> <mac>`, which calls `iw dev <iface> station del <mac>`. DMS shows its own password prompt and asks every time. This is the only thing wifiwarden does as root.

## Limits

Disconnecting is not a ban. The phone can rejoin right away, and Android usually does.

Totals and connection time reset when a device reconnects, because the kernel counts per connection. Device names come from mDNS, so a device that doesn't answer shows its IP instead.

## Development

```
cargo test
```

The tests parse captured `iw` output from `tests/fixtures`, so they run without a hotspot.
