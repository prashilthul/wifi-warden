//! Turning addresses into names. Every lookup here is best effort: a device
//! that announces nothing must cost one time budget, not a broken refresh.

use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

/// Run a command, returning its stdout if it finishes inside `budget_ms`.
/// The child is killed on expiry so a hanging lookup cannot pile up.
pub fn run_with_budget(program: &str, args: &[&str], budget_ms: u64) -> Option<String> {
    let mut child = Command::new(program)
        .args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .ok()?;

    let deadline = Instant::now() + Duration::from_millis(budget_ms);
    loop {
        match child.try_wait() {
            Ok(Some(status)) if status.success() => {
                let out = child.wait_with_output().ok()?;
                return Some(String::from_utf8_lossy(&out.stdout).to_string());
            }
            Ok(Some(_)) => return None,
            Ok(None) => {
                if Instant::now() >= deadline {
                    let _ = child.kill();
                    let _ = child.wait();
                    return None;
                }
                std::thread::sleep(Duration::from_millis(10));
            }
            Err(_) => return None,
        }
    }
}

/// `/proc/net/arp` row for `mac` on `iface`.
///
/// Columns: IP type flags HW-address mask device. The header row is skipped
/// because its first column is not an address.
pub fn ip_for_mac(arp_text: &str, iface: &str, mac: &str) -> Option<String> {
    for line in arp_text.lines() {
        let cols: Vec<&str> = line.split_whitespace().collect();
        if cols.len() < 6 {
            continue;
        }
        if cols[3].eq_ignore_ascii_case(mac) && cols[5] == iface {
            return Some(cols[0].to_string());
        }
    }
    None
}

/// A `getent hosts <ip>` answer. The name is the last token of the first line,
/// and only when it is not the address echoed back.
pub fn parse_getent(text: &str, ip: &str) -> Option<String> {
    let first = text.lines().next()?;
    let name = first.split_whitespace().last()?;
    if name == ip || name.is_empty() {
        return None;
    }
    Some(name.to_string())
}

/// Reverse lookup through avahi. This is milliseconds when it answers, and
/// the budget when it does not.
pub fn hostname_for_ip(ip: &str, budget_ms: u64) -> Option<String> {
    run_with_budget("getent", &["hosts", ip], budget_ms).and_then(|out| parse_getent(&out, ip))
}

/// The device model from an `_adb-tls-connect._tcp` TXT record, e.g.
/// `"api=" "name=CPH2413" "v=1"`.
pub fn parse_adb_txt(line: &str) -> Option<String> {
    let fields: Vec<&str> = line.split(';').collect();
    if fields.len() < 6 || fields[4] != "_adb-tls-connect._tcp" {
        return None;
    }
    let txt = fields[9.min(fields.len() - 1)];
    let start = txt.find("name=")? + "name=".len();
    let rest = &txt[start..];
    let end = rest.find('"').unwrap_or(rest.len());
    let name = &rest[..end];
    if name.is_empty() {
        None
    } else {
        Some(name.to_string())
    }
}

/// A resolved `avahi-browse` line:
/// `=;iface;proto;name;service;domain;host;addr;port;"txt"`.
/// Field 5 is the `local` domain, field 6 the hostname, field 7 the address.
pub fn parse_adb_record(line: &str) -> Option<(String, Option<String>)> {
    if !line.starts_with('=') {
        return None;
    }
    let fields: Vec<&str> = line.split(';').collect();
    if fields.len() < 8 || fields[4] != "_adb-tls-connect._tcp" {
        return None;
    }
    Some((fields[6].to_string(), parse_adb_txt(line)))
}

/// The model mDNS advertises for `ip`, if any. This costs about a second when
/// avahi answers, because it waits for the all-for-now packet.
pub fn model_for_ip(ip: &str, budget_ms: u64) -> Option<String> {
    let out = run_with_budget("avahi-browse", &["-rtp", "_adb-tls-connect._tcp"], budget_ms)?;
    out.lines()
        .filter(|line| line.starts_with('=') && line.split(';').nth(7) == Some(ip))
        .find_map(parse_adb_txt)
}

/// `(hostname, model)` for an address. The two lookups are independent, so they
/// run concurrently and the pair costs the slower one.
pub fn resolve(ip: &str, budget_ms: u64) -> (String, Option<String>) {
    let hostname = std::thread::scope(|s| {
        let host = s.spawn(|| hostname_for_ip(ip, budget_ms));
        let model = s.spawn(|| model_for_ip(ip, budget_ms));
        let host = host.join().ok().flatten();
        let model = model.join().ok().flatten();
        (host, model)
    });
    match hostname {
        (Some(host), model) => (host, model),
        (None, model) => (ip.to_string(), model),
    }
}
