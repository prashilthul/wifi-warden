use wifiwarden::kick::{pkexec_argv, validate_iface, validate_mac};

#[test]
fn rejects_bad_macs_before_running_anything() {
    for bad in [
        "",
        "aa:bb:cc:dd:ee",
        "AA:BB:CC:DD:EE:01",
        "4e-c4-5e-b8-db-60",
        "zz:bb:cc:dd:ee:01",
        "aa:bb:cc:dd:ee:01;rm -rf /",
        "aa:bb:cc:dd:ee:01 ",
    ] {
        assert!(validate_mac(bad).is_err(), "accepted {bad:?}");
    }
    assert!(validate_mac("aa:bb:cc:dd:ee:01").is_ok());
}

#[test]
fn rejects_bad_interfaces() {
    for bad in ["", "wlan0 ", "eth0;", "../../etc", "this-interface-name-is-too-long"] {
        assert!(validate_iface(bad).is_err(), "accepted {bad:?}");
    }
    assert!(validate_iface("wlan0").is_ok());
    assert!(validate_iface("wlan-0_1").is_ok());
}

#[test]
fn builds_exact_pkexec_argv() {
    assert_eq!(
        pkexec_argv("wlan0", "aa:bb:cc:dd:ee:01"),
        vec!["pkexec", "/usr/bin/wifiwarden", "_kick", "wlan0", "aa:bb:cc:dd:ee:01"]
    );
}

#[test]
fn never_spawns_for_bad_input() {
    // Validation runs before anything is executed, so a bad MAC cannot reach
    // pkexec or iw.
    assert!(wifiwarden::kick::run("wlan0", "not-a-mac").is_err());
    assert!(wifiwarden::kick::run("bad iface", "aa:bb:cc:dd:ee:01").is_err());
}
