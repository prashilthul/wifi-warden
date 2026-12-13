use wifiwarden::model::{Client, Hotspot};

#[test]
fn contract_field_names_are_exact() {
    let mut client = Client::new("aa:bb:cc:dd:ee:01".to_string());
    client.ip = Some("10.42.0.59".into());
    client.name = Some("Android-2.local".into());
    client.model = Some("CPH2413".into());
    client.signal_dbm = Some(-31);
    client.rx_bytes = Some(348_450);
    client.tx_bytes = Some(7_124_788);
    client.connected_seconds = Some(22);
    client.idle_seconds = Some(0);

    let hotspot = Hotspot {
        interface: Some("wlan0".into()),
        ssid: Some("arch-hs".into()),
        address: Some("10.42.0.1/24".into()),
        channel: Some(6),
        clients: vec![client],
    };

    let json: serde_json::Value = serde_json::to_value(&hotspot).unwrap();
    let mut top: Vec<&str> = json.as_object().unwrap().keys().map(String::as_str).collect();
    top.sort_unstable();
    assert_eq!(top, ["address", "channel", "clients", "interface", "ssid"]);

    let mut keys: Vec<&str> = json["clients"][0]
        .as_object()
        .unwrap()
        .keys()
        .map(String::as_str)
        .collect();
    keys.sort_unstable();
    assert_eq!(
        keys,
        [
            "connected_seconds",
            "idle_seconds",
            "ip",
            "mac",
            "model",
            "name",
            "rx_bytes",
            "signal_dbm",
            "tx_bytes",
        ]
    );
}

#[test]
fn no_hotspot_serialises_as_null_interface_and_no_clients() {
    let json: serde_json::Value = serde_json::to_value(Hotspot::none()).unwrap();
    assert!(json["interface"].is_null());
    assert_eq!(json["clients"].as_array().unwrap().len(), 0);
}

#[test]
fn unknown_values_are_null_never_zero() {
    let json: serde_json::Value = serde_json::to_value(Client::new("aa:bb:cc:dd:ee:ff".into())).unwrap();
    for field in ["signal_dbm", "rx_bytes", "tx_bytes", "idle_seconds", "connected_seconds"] {
        assert!(json[field].is_null(), "{field} should be null, got {}", json[field]);
    }
}
