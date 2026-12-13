use wifiwarden::iw::{find_ap_interface, parse_dev_info, parse_station_dump};

fn fixture(name: &str) -> String {
    let raw = std::fs::read_to_string(format!("tests/fixtures/{name}.json")).unwrap();
    serde_json::from_str::<serde_json::Value>(&raw).unwrap()["stdout"]
        .as_str()
        .unwrap()
        .to_string()
}

#[test]
fn parses_one_full_station() {
    let clients = parse_station_dump(&fixture("station_dump_one"));
    assert_eq!(clients.len(), 1);
    let c = &clients[0];
    assert_eq!(c.mac, "aa:bb:cc:dd:ee:01");
    assert_eq!(c.signal_dbm, Some(-31));
    assert_eq!(c.rx_bytes, Some(348_450));
    assert_eq!(c.tx_bytes, Some(7_124_788));
    assert_eq!(c.connected_seconds, Some(22));
    assert_eq!(c.idle_seconds, Some(0));
}

#[test]
fn parses_two_stations_in_order() {
    let clients = parse_station_dump(&fixture("station_dump_two"));
    assert_eq!(clients.len(), 2);
    assert_eq!(clients[1].mac, "92:1e:3a:55:0c:71");
    assert_eq!(clients[1].signal_dbm, Some(-62));
    assert_eq!(clients[1].idle_seconds, Some(264));
}

#[test]
fn empty_dump_is_empty_list() {
    assert!(parse_station_dump(&fixture("station_dump_empty")).is_empty());
}

#[test]
fn missing_fields_are_none_not_zero() {
    let clients = parse_station_dump(&fixture("station_dump_sparse"));
    let c = &clients[0];
    assert_eq!(c.mac, "aa:bb:cc:dd:ee:ff");
    assert_eq!(c.signal_dbm, Some(-71));
    assert_eq!(c.rx_bytes, None);
    assert_eq!(c.tx_bytes, None);
    assert_eq!(c.idle_seconds, None);
    assert_eq!(c.connected_seconds, Some(42));
}

#[test]
fn finds_ap_interface_and_ignores_station() {
    let infos = vec![
        parse_dev_info(&fixture("iw_dev_info_station")),
        parse_dev_info(&fixture("iw_dev_info_ap")),
    ];
    let ap = find_ap_interface(&infos).unwrap();
    assert_eq!(ap.iface, "wlan0");
    assert_eq!(ap.ssid.as_deref(), Some("arch-hs"));
    assert_eq!(ap.channel, Some(6));
}

#[test]
fn no_ap_interface_is_none() {
    let infos = vec![
        parse_dev_info(&fixture("iw_dev_info_station")),
        parse_dev_info("garbage output\n"),
    ];
    assert!(find_ap_interface(&infos).is_none());
}
