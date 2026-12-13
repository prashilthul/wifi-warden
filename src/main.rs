use anyhow::{bail, Result};

fn main() {
    if let Err(err) = run() {
        eprintln!("wifiwarden: {err}");
        std::process::exit(1);
    }
}

fn run() -> Result<()> {
    let args: Vec<String> = std::env::args().skip(1).collect();

    match args.first().map(String::as_str) {
        None | Some("--json") | Some("json") => print_json(),
        Some("kick") => {
            let mac = args.get(1).ok_or_else(|| anyhow::anyhow!("kick needs a MAC"))?;
            let hotspot = wifiwarden::collect::snapshot()?;
            let iface = hotspot
                .interface
                .ok_or_else(|| anyhow::anyhow!("no hotspot interface is up"))?;
            wifiwarden::kick::run(&iface, mac)
        }
        // Reachable only from pkexec, as root, with both arguments already
        // validated by the caller above.
        Some("_kick") => {
            let iface = args.get(1).ok_or_else(|| anyhow::anyhow!("_kick needs an interface"))?;
            let mac = args.get(2).ok_or_else(|| anyhow::anyhow!("_kick needs a MAC"))?;
            wifiwarden::kick::validate_iface(iface).map_err(anyhow::Error::msg)?;
            wifiwarden::kick::validate_mac(mac).map_err(anyhow::Error::msg)?;
            let status = std::process::Command::new("iw")
                .args(["dev", iface, "station", "del", mac])
                .status()?;
            std::process::exit(status.code().unwrap_or(1));
        }
        Some(other) => bail!("unknown argument {other:?}; usage: wifiwarden [--json | kick <mac>]"),
    }
}

fn print_json() -> Result<()> {
    let hotspot = wifiwarden::collect::snapshot()?;
    println!("{}", serde_json::to_string(&hotspot)?);
    Ok(())
}
