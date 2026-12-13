use wifiwarden::names::{model_for_ip, parse_adb_record, parse_adb_txt, resolve};

fn fixture_stdout(name: &str) -> String {
    let raw = std::fs::read_to_string(format!("tests/fixtures/{name}.json")).unwrap();
    serde_json::from_str::<serde_json::Value>(&raw).unwrap()["stdout"]
        .as_str()
        .unwrap()
        .to_string()
}

#[test]
fn extracts_model_from_avahi_txt() {
    let line = r#"=;wlan0;IPv4;adb-555F4A1C-xyz;_adb-tls-connect._tcp;local;Android-2.local;10.42.0.59;37123;"name=CPH2413""#;
    assert_eq!(parse_adb_txt(line), Some("CPH2413".to_string()));
}

#[test]
fn ignores_lines_without_name_txt() {
    let line = r#"=;wlan0;IPv4;x;_kdeconnect._udp;local;bazzite.local;10.42.0.2;1716;"id=x" "type=desktop""#;
    assert_eq!(parse_adb_txt(line), None);
}

#[test]
fn parses_captured_adb_record() {
    let fixture = fixture_stdout("avahi_adb");
    let resolved = fixture.lines().find(|l| l.starts_with('=')).unwrap();
    assert_eq!(
        parse_adb_record(resolved),
        Some(("Android-2.local".to_string(), Some("CPH2413".to_string())))
    );
    // an unresolved `+` line carries no address yet
    let announced = fixture.lines().find(|l| l.starts_with('+')).unwrap();
    assert_eq!(parse_adb_record(announced), None);
}

#[test]
fn live_lookup_against_the_machine() {
    // No device: must return promptly instead of hanging on avahi.
    let start = std::time::Instant::now();
    let (name, model) = resolve("10.255.255.255", 1500);
    assert_eq!(name, "10.255.255.255");
    assert_eq!(model, None);
    assert!(start.elapsed().as_millis() < 2500);
    assert_eq!(model_for_ip("10.255.255.255", 1500), None);
}
