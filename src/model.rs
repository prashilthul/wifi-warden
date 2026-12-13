use serde::Serialize;

/// One associated station, as reported by `iw dev <if> station dump`.
///
/// Every field except `mac` is optional: drivers expose different subsets of
/// the station dump, and an absent value must never be rendered as zero.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Client {
    pub mac: String,
    pub ip: Option<String>,
    pub name: Option<String>,
    pub model: Option<String>,
    pub signal_dbm: Option<i32>,
    pub rx_bytes: Option<u64>,
    pub tx_bytes: Option<u64>,
    pub connected_seconds: Option<u64>,
    pub idle_seconds: Option<u64>,
}

impl Client {
    pub fn new(mac: String) -> Self {
        Self {
            mac,
            ip: None,
            name: None,
            model: None,
            signal_dbm: None,
            rx_bytes: None,
            tx_bytes: None,
            connected_seconds: None,
            idle_seconds: None,
        }
    }
}

/// The hotspot interface and its clients. `interface` is `None` when no
/// interface is in AP mode, which is a normal state, not an error.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Hotspot {
    pub interface: Option<String>,
    pub ssid: Option<String>,
    pub address: Option<String>,
    pub channel: Option<u32>,
    pub clients: Vec<Client>,
}

impl Hotspot {
    pub fn none() -> Self {
        Self {
            interface: None,
            ssid: None,
            address: None,
            channel: None,
            clients: Vec::new(),
        }
    }
}
