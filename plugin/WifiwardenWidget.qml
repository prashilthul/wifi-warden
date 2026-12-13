import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import qs.Common
import qs.Services
import qs.Modules.Plugins
import qs.Widgets

// The bar pill, the popout, and the only code that talks to the binary.
// Every number shown here comes from `wifiwarden --json`; rates are derived
// from two consecutive polls, because the binary is stateless.
PluginComponent {
    id: root

    readonly property int pollIntervalMs: Math.max(1000, Math.min(10000, (pluginData.pollInterval ?? 2) * 1000))
    readonly property bool showMac: pluginData.showMac ?? false
    readonly property int hideIdleMinutes: parseInt(pluginData.hideIdleMinutes ?? "0") || 0

    property var clients: []
    property string iface: ""
    property string ssid: ""
    property var rates: ({})
    property var prevCounters: ({})
    property double lastPollAt: 0
    property var errors: ({})
    property bool warnedMissing: false
    property bool reloadPending: false

    readonly property var visibleClients: {
        let list = clients;
        if (hideIdleMinutes > 0) {
            list = list.filter(c => (c.idle_seconds ?? 0) <= hideIdleMinutes * 60);
        }
        return list;
    }

    // ---- polling -----------------------------------------------------------

    Timer {
        interval: root.pollIntervalMs
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: root.poll()
    }

    function poll() {
        if (root.reloadPending)
            return;
        Proc.runCommand("wifiwarden.poll", ["wifiwarden", "--json"], (stdout, exitCode) => {
            if (exitCode !== 0) {
                // Keep the last good list: a transient failure must not blank the pill.
                root.noteMissingOnce(stdout);
                return;
            }
            let data;
            try {
                data = JSON.parse(stdout);
            } catch (e) {
                console.error("wifiwarden: unparseable output:", e);
                return;
            }
            root.apply(data);
        }, 1500);
    }

    function noteMissingOnce(stderr) {
        if (root.warnedMissing)
            return;
        root.warnedMissing = true;
        ToastService.showError("wifiwarden is not installed", stderr || "Install the binary to /usr/bin/wifiwarden");
    }

    function apply(data) {
        const now = Date.now();
        const elapsed = root.lastPollAt > 0 ? Math.max(0.001, (now - root.lastPollAt) / 1000) : 0;
        const nextRates = {};
        const nextCounters = {};

        for (const client of data.clients || []) {
            nextCounters[client.mac] = { rx: client.rx_bytes, tx: client.tx_bytes, at: now };
            const prev = root.prevCounters[client.mac];
            if (prev && elapsed > 0) {
                const down = client.rx_bytes != null && prev.rx != null ? Math.max(0, (client.rx_bytes - prev.rx) / elapsed) : null;
                const up = client.tx_bytes != null && prev.tx != null ? Math.max(0, (client.tx_bytes - prev.tx) / elapsed) : null;
                nextRates[client.mac] = { down: down, up: up };
            } else {
                // First sight of this device: no rate yet, and 0 would be a lie.
                nextRates[client.mac] = { down: null, up: null };
            }
        }

        root.rates = nextRates;
        root.prevCounters = nextCounters;
        root.clients = data.clients || [];
        root.iface = data.interface || "";
        root.ssid = data.ssid || "";
        root.lastPollAt = now;
        root.warnedMissing = false;
    }

    // ---- formatting --------------------------------------------------------

    function formatRate(bps) {
        if (bps == null)
            return "—";
        if (bps < 1000)
            return Math.round(bps) + " B/s";
        if (bps < 1000 * 1000)
            return (bps / 1000).toFixed(1) + " KB/s";
        return (bps / (1000 * 1000)).toFixed(1) + " MB/s";
    }

    function formatBytes(bytes) {
        if (bytes == null)
            return "—";
        const units = ["B", "KB", "MB", "GB"];
        let value = bytes;
        let unit = 0;
        while (value >= 1000 && unit < units.length - 1) {
            value /= 1000;
            unit++;
        }
        return (unit === 0 ? Math.round(value) : value.toFixed(1)) + " " + units[unit];
    }

    function formatDuration(seconds) {
        if (seconds == null)
            return "—";
        const s = Math.max(0, Math.round(seconds));
        if (s < 60)
            return s + "s";
        const m = Math.floor(s / 60);
        if (m < 60)
            return m + "m";
        const h = Math.floor(m / 60);
        return h + "h " + String(m % 60).padStart(2, "0") + "m";
    }

    function displayName(client) {
        return client.name || client.ip || client.mac;
    }

    function signalBars(dbm) {
        if (dbm == null)
            return "▁▁▁▁";
        if (dbm >= -50)
            return "▂▄▆█";
        if (dbm >= -60)
            return "▂▄▆_";
        if (dbm >= -70)
            return "▂▄__";
        return "▂___";
    }

    // ---- kick --------------------------------------------------------------

    function kick(mac) {
        root.errors = Object.assign({}, root.errors, { [mac]: "" });
        Proc.runCommand("wifiwarden.kick." + mac, ["wifiwarden", "kick", mac], (stdout, exitCode) => {
            if (exitCode === 0) {
                // The row disappears on the next poll; no need to fake it.
                return;
            }
            if (exitCode === 1 && /cancelled/i.test(stdout + ""))
                return;
            const message = (stdout || "").trim().split("\n").pop() || "kick failed";
            root.errors = Object.assign({}, root.errors, { [mac]: message });
            ToastService.showError("Could not disconnect " + mac, message);
        }, 0);
    }

    // ---- bar pill ----------------------------------------------------------

    horizontalBarPill: Component {
        Row {
            id: pill
            spacing: Theme.spacingXS
            // Hidden at zero: no clients, no pill, nothing in the bar.
            visible: root.clients.length > 0
            height: parent.widgetThickness

            IconImage {
                id: pillIcon
                source: Quickshell.iconPath("network-wireless-symbolic", "wifi")
                implicitSize: root.iconSize
                anchors.verticalCenter: parent.verticalCenter
            }

            StyledText {
                text: root.clients.length
                color: Theme.onSurface
                font.pixelSize: Theme.fontSizeMedium
                font.weight: Font.Medium
                anchors.verticalCenter: parent.verticalCenter
            }
        }
    }

    verticalBarPill: Component {
        Column {
            spacing: Theme.spacingXS
            visible: root.clients.length > 0

            IconImage {
                source: Quickshell.iconPath("network-wireless-symbolic", "wifi")
                implicitSize: root.iconSize
            }

            StyledText {
                text: root.clients.length
                color: Theme.onSurface
                font.pixelSize: Theme.fontSizeSmall
                font.weight: Font.Medium
            }
        }
    }

    // ---- popout ------------------------------------------------------------

    popoutWidth: 420
    popoutHeight: Math.min(560, 140 + Math.max(1, root.visibleClients.length) * 92)

    popoutContent: Component {
        PopoutComponent {
            id: popout
            headerText: root.iface ? (root.ssid || root.iface) + " · " + root.visibleClients.length + (root.visibleClients.length === 1 ? " device" : " devices") : "Hotspot off"
            detailsText: root.iface ? "" : "No interface is in AP mode."

            Column {
                width: parent.width
                spacing: Theme.spacingS

                Repeater {
                    model: root.visibleClients

                    StyledRect {
                        id: row
                        required property var modelData
                        width: parent.width
                        height: 84
                        radius: Theme.cornerRadius
                        color: Theme.chipSurface

                        Column {
                            anchors.left: parent.left
                            anchors.right: disconnectButton.left
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: Theme.spacingM
                            anchors.rightMargin: Theme.spacingM
                            spacing: Theme.spacingXS

                            StyledText {
                                text: root.displayName(row.modelData)
                                color: Theme.onSurface
                                font.pixelSize: Theme.fontSizeMedium
                                font.weight: Font.Medium
                                elide: Text.ElideRight
                                width: parent.width
                            }

                            StyledText {
                                visible: root.showMac
                                text: row.modelData.mac
                                color: Theme.onSurfaceVariant
                                font.pixelSize: Theme.fontSizeSmall
                            }

                            Row {
                                spacing: Theme.spacingS

                                StyledText {
                                    text: row.modelData.ip || "—"
                                    color: Theme.onSurfaceVariant
                                    font.pixelSize: Theme.fontSizeSmall
                                }

                                StyledText {
                                    text: root.signalBars(row.modelData.signal_dbm) + " " + (row.modelData.signal_dbm != null ? row.modelData.signal_dbm + " dBm" : "—")
                                    color: Theme.onSurfaceVariant
                                    font.pixelSize: Theme.fontSizeSmall
                                }

                                StyledText {
                                    readonly property var rate: root.rates[row.modelData.mac] || {}
                                    text: "↓ " + root.formatRate(rate.down) + "  ↑ " + root.formatRate(rate.up)
                                    color: Theme.primary
                                    font.pixelSize: Theme.fontSizeSmall
                                }
                            }

                            StyledText {
                                visible: (root.errors[row.modelData.mac] || "") !== ""
                                text: root.errors[row.modelData.mac] || ""
                                color: Theme.error
                                font.pixelSize: Theme.fontSizeSmall
                                elide: Text.ElideRight
                                width: parent.width
                            }
                        }

                        StyledRect {
                            id: disconnectButton
                            anchors.right: parent.right
                            anchors.rightMargin: Theme.spacingM
                            anchors.verticalCenter: parent.verticalCenter
                            width: disconnectLabel.implicitWidth + Theme.spacingM * 2
                            height: 32
                            radius: Theme.cornerRadiusS
                            color: disconnectArea.containsMouse ? Theme.withAlpha(Theme.error, 0.2) : Theme.chipSurfaceNested

                            StyledText {
                                id: disconnectLabel
                                anchors.centerIn: parent
                                text: "Disconnect"
                                color: Theme.error
                                font.pixelSize: Theme.fontSizeSmall
                                font.weight: Font.Medium
                            }

                            MouseArea {
                                id: disconnectArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.kick(row.modelData.mac)
                            }
                        }
                    }
                }

                StyledText {
                    visible: root.visibleClients.length === 0
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: root.iface ? "Nobody is connected." : "No interface is in AP mode."
                    color: Theme.onSurfaceVariant
                    font.pixelSize: Theme.fontSizeSmall
                }
            }
        }
    }
}
