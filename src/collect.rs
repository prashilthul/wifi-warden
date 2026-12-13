//! The one function that touches the machine. Everything above it is pure so
//! the rules can be tested without a hotspot.

use anyhow::{Context, Result};

use crate::iw::{find_ap_interface, parse_dev_info, parse_station_dump, DevInfo};
use crate::model::Hotspot;
use crate::names::{ip_for_mac, resolve};

/// Run a command and return its stdout, or an error naming it.
fn run(program: &str, args: &[&str]) -> Result<String> {
    let out = std::process::Command::new(program)
        .args(args)
        .stderr(std::process::Stdio::piped())
        .output()
        .with_context(|| format!("running {program}"))?;
    if !out.status.success() {
        anyhow::bail!(
            "{program} {} failed: {}",
            args.join(" "),
            String::from_utf8_lossy(&out.stderr).trim()
        );
    }
    Ok(String::from_utf8_lossy(&out.stdout).to_string())
}

/// Read one interface's `iw dev <if> info`.
fn read_dev_info(iface: &str) -> Result<DevInfo> {
    Ok(parse_dev_info(&run("iw", &["dev", iface, "info"])?))
}

/// The AP interface's `a.b.c.d/prefix`, if it has an address.
fn address_of(iface: &str) -> Option<String> {
    let out = run("ip", &["-o", "-4", "addr", "show", "dev", iface]).ok()?;
    let inet = out.split_whitespace().skip_while(|t| *t != "inet").nth(1)?;
    Some(inet.to_string())
}

/// Every client of the hotspot, with names where mDNS knows them.
pub fn snapshot() -> Result<Hotspot> {
    let devs = run("iw", &["dev"])
        .context("iw is required to read the hotspot")?;
    let mut infos = Vec::new();
    for block in devs.split("\nInterface ").map(|b| b.trim_start_matches("Interface ").to_string()) {
        if block.trim().is_empty() {
            continue;
        }
        let info = parse_dev_info(&block);
        if info.iface != "unknown" {
            infos.push(info);
        }
    }

    let Some(ap) = find_ap_interface(&infos) else {
        return Ok(Hotspot::none());
    };
    let iface = ap.iface.clone();
    let ssid = ap.ssid.clone();
    let channel = ap.channel;

    // These are cheap and local, so they are the ground truth for what the
    // interface currently is.
    let live = read_dev_info(&iface).unwrap_or_else(|_| ap.clone());
    let dump = run("iw", &["dev", &iface, "station", "dump"])?;
    let mut clients = parse_station_dump(&dump);

    let arp = std::fs::read_to_string("/proc/net/arp").unwrap_or_default();
    for client in &mut clients {
        client.ip = ip_for_mac(&arp, &iface, &client.mac);
    }

    // One budget for all clients, not one each: every lookup runs on its own
    // thread and the scope waits for the slowest, not the sum.
    let names: std::collections::HashMap<String, (String, Option<String>)> =
        std::thread::scope(|scope| {
            let handles: Vec<_> = clients
                .iter()
                .map(|client| {
                    let ip = client.ip.clone();
                    scope.spawn(move || ip.map(|ip| (ip.clone(), resolve(&ip, 1500))))
                })
                .collect();
            handles
                .into_iter()
                .filter_map(|h| h.join().ok().flatten())
                .collect()
        });

    for client in &mut clients {
        let Some(ip) = client.ip.as_deref() else {
            continue;
        };
        if let Some((name, model)) = names.get(ip) {
            client.name = Some(name.clone());
            client.model = model.clone();
        }
    }

    Ok(Hotspot {
        interface: Some(iface.clone()),
        ssid: live.ssid.or(ssid),
        address: address_of(&iface),
        channel: live.channel.or(channel),
        clients,
    })
}
