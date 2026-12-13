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
