use wifiwarden::names::{hostname_for_ip, ip_for_mac};

fn fixture_stdout(name: &str) -> String {
    let raw = std::fs::read_to_string(format!("tests/fixtures/{name}.json")).unwrap();
    serde_json::from_str::<serde_json::Value>(&raw).unwrap()["stdout"]
        .as_str()
        .unwrap()
        .to_string()
}

#[test]
fn arp_lookup_matches_interface_and_mac() {
    let arp = fixture_stdout("arp_wlan0");
    assert_eq!(
        ip_for_mac(&arp, "wlan0", "aa:bb:cc:dd:ee:01"),
        Some("10.42.0.59".into())
    );
    assert_eq!(ip_for_mac(&arp, "wlan0", "aa:aa:aa:aa:aa:aa"), None);
    // an entry on another interface must not match
    assert_eq!(ip_for_mac(&arp, "eno1", "aa:bb:cc:dd:ee:01"), None);
}

#[test]
fn hostname_lookup_respects_budget() {
    let start = std::time::Instant::now();
    let _ = hostname_for_ip("10.255.255.1", 300);
    assert!(start.elapsed().as_millis() < 600);
}

#[test]
fn hostname_lookup_reads_getent_output() {
    let text = "10.42.0.59      Android-2.local\n";
    assert_eq!(
        wifiwarden::names::parse_getent(text, "10.42.0.59"),
        Some("Android-2.local".to_string())
    );
    // an answer that is only the IP is not a name
    assert_eq!(wifiwarden::names::parse_getent("10.42.0.59\n", "10.42.0.59"), None);
}
