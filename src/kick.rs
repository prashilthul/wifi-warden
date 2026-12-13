//! The one privileged action. Everything else in this program is a read.
//!
//! pkexec refuses to run a program the calling user could have replaced, so the
//! binary lives in `/usr/bin` and the re-exec target is that absolute path.

use anyhow::{bail, Result};
use std::process::Command;

/// Exit codes pkexec uses to say "you said no" and "you are not allowed".
const EXIT_CANCELLED: i32 = 126;
const EXIT_NOT_AUTHORIZED: i32 = 127;

const INSTALLED_BINARY: &str = "/usr/bin/wifiwarden";

/// `aa:bb:cc:dd:ee:ff`, lowercase, exactly 17 bytes.
pub fn validate_mac(mac: &str) -> Result<(), String> {
    if mac.len() != 17 {
        return Err(format!("{mac:?} is not a MAC address"));
    }
    for (i, ch) in mac.char_indices() {
        let ok = if i % 3 == 2 {
            ch == ':'
        } else {
            ch.is_ascii_hexdigit() && !ch.is_ascii_uppercase()
        };
        if !ok {
            return Err(format!("{mac:?} is not a MAC address"));
        }
    }
    Ok(())
}

/// An interface name `iw` will accept on a command line, and nothing else.
pub fn validate_iface(iface: &str) -> Result<(), String> {
    let ok = (1..=15).contains(&iface.len())
        && iface
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-');
    if ok {
        Ok(())
    } else {
        Err(format!("{iface:?} is not an interface name"))
    }
}

/// The exact argv handed to the kernel. No shell, no string building.
pub fn pkexec_argv(iface: &str, mac: &str) -> Vec<String> {
    vec![
        "pkexec".to_string(),
        INSTALLED_BINARY.to_string(),
        "_kick".to_string(),
        iface.to_string(),
        mac.to_string(),
    ]
}

/// Disconnect one client. Returns an error whose text is safe to show the user.
pub fn run(iface: &str, mac: &str) -> Result<()> {
    validate_iface(iface).map_err(anyhow::Error::msg)?;
    validate_mac(mac).map_err(anyhow::Error::msg)?;

    let argv = pkexec_argv(iface, mac);
    let status = Command::new(&argv[0])
        .args(&argv[1..])
        .status()
        .map_err(|err| {
            anyhow::anyhow!(
                "could not run pkexec ({err}); it needs wifiwarden installed at {INSTALLED_BINARY}"
            )
        })?;

    match status.code() {
        Some(0) => Ok(()),
        Some(EXIT_CANCELLED) => bail!("authentication cancelled"),
        Some(EXIT_NOT_AUTHORIZED) => bail!("not authorized"),
        Some(code) => bail!("kick failed (iw exit {code})"),
        None => bail!("pkexec was killed"),
    }
}
