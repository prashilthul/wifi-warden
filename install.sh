#!/usr/bin/env bash
# Install wifiwarden: the binary to /usr/bin, the plugin to DMS's plugin dir.
# Only these two paths are touched. Nothing else on the system changes.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
plugin_dir="${XDG_CONFIG_HOME:-$HOME/.config}/dms/plugins/wifiwarden"

echo "building"
cargo build --release --manifest-path "$here/Cargo.toml"

echo "installing the binary to /usr/bin/wifiwarden"
# pkexec refuses to run a program the calling user could have replaced, so the
# binary cannot live in ~/.local/bin.
sudo install -Dm755 "$here/target/release/wifiwarden" /usr/bin/wifiwarden

echo "installing the plugin to $plugin_dir"
mkdir -p "$plugin_dir"
install -m644 "$here"/plugin/* "$plugin_dir"/

echo
echo "done. reload DMS to pick it up:"
echo "  dms ipc call plugins reload"
echo "  then enable 'Hotspot Clients' in Settings -> Plugins"
