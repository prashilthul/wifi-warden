use anyhow::Result;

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
        Some(other) => anyhow::bail!("unknown argument {other:?}; usage: wifiwarden [--json]"),
    }
}

fn print_json() -> Result<()> {
    let hotspot = wifiwarden::collect::snapshot()?;
    println!("{}", serde_json::to_string(&hotspot)?);
    Ok(())
}
