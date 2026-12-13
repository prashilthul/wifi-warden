//! Parsing for the text `iw` prints. No I/O here, so every rule below is
//! testable against captured fixtures.

use crate::model::Client;

/// What `iw dev <if> info` tells us about one interface.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DevInfo {
    pub iface: String,
    pub iface_type: String,
    pub ssid: Option<String>,
    pub channel: Option<u32>,
}

/// Parse `iw dev <if> station dump`. A station starts at a `Station <mac>`
/// line; its attributes are the indented lines after it. Order is preserved
/// exactly as the kernel reports it, which is connect order.
pub fn parse_station_dump(text: &str) -> Vec<Client> {
    let mut clients: Vec<Client> = Vec::new();

    for line in text.lines() {
        if let Some(rest) = line.strip_prefix("Station ") {
            // "Station <mac> (on <if>)"
            if let Some(mac) = rest.split_whitespace().next() {
                clients.push(Client::new(mac.to_string()));
            }
            continue;
        }

        let Some(client) = clients.last_mut() else {
            continue;
        };
        if line.trim_start() == line {
            // A line at column 0 ends the station block.
            continue;
        }

        let Some((key, value)) = line.split_once(':') else {
            continue;
        };
        let key = key.trim();
        let value = value.trim();

        match key {
            "signal" => {
                // "-31 [-45, -31] dBm" -> -31
                let head = value.split('[').next().unwrap_or(value).trim();
                client.signal_dbm = head.split_whitespace().next().and_then(|n| n.parse().ok());
            }
            "rx bytes" => client.rx_bytes = value.parse().ok(),
            "tx bytes" => client.tx_bytes = value.parse().ok(),
            "connected time" => {
                // "22 seconds"
                client.connected_seconds =
                    value.split_whitespace().next().and_then(|n| n.parse().ok());
            }
            "inactive time" => {
                // "71 ms" -> whole seconds
                client.idle_seconds = value
                    .split_whitespace()
                    .next()
                    .and_then(|n| n.parse::<u64>().ok())
                    .map(|ms| ms / 1000);
            }
            _ => {}
        }
    }

    clients
}

/// Parse one `iw dev <if> info` block.
pub fn parse_dev_info(text: &str) -> DevInfo {
    let mut iface = String::new();
    let mut iface_type = String::from("unknown");
    let mut ssid = None;
    let mut channel = None;

    for line in text.lines() {
        // `iw` prints both `key value` (ssid, type) and `key: value`
        // (Interface), so accept either separator.
        // Only a `:` before any whitespace separates, so the later colons in
        // "channel 6 (2437 MHz), width: 20 MHz, center1: 2437 MHz" are left
        // alone.
        let colon = line
            .find(':')
            .filter(|&i| line.find(|c: char| c.is_whitespace()).is_some_and(|w| i < w));
        let (key, value) = match colon {
            Some(i) => (line[..i].trim(), line[i + 1..].trim()),
            None => {
                let mut parts = line.split_whitespace();
                match (parts.next(), parts.next()) {
                    (Some(k), Some(v)) => (k, v),
                    _ => continue,
                }
            }
        };
        match key {
            "Interface" => iface = value.to_string(),
            "type" => iface_type = value.to_string(),
            "ssid" => ssid = Some(value.to_string()),
            "channel" => {
                // "6 (2437 MHz), width: 20 MHz, ..."
                channel = value.split_whitespace().next().and_then(|n| n.parse().ok());
            }
            _ => {}
        }
    }

    if iface.is_empty() {
        iface = "unknown".to_string();
    }

    DevInfo {
        iface,
        iface_type,
        ssid,
        channel,
    }
}

/// The interface in AP mode, if there is one.
pub fn find_ap_interface(infos: &[DevInfo]) -> Option<&DevInfo> {
    infos.iter().find(|info| info.iface_type == "AP")
}
