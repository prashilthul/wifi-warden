import QtQuick
import Quickshell
import Quickshell.Widgets
import qs.Common
import qs.Services
import qs.Modules.Plugins
import qs.Modules.DDash
import qs.Modules.DDash.Overview
import qs.Widgets

// The dashboard tab. Room for the numbers the popout cannot hold: totals,
// how long the device has been connected, how long it has been idle.
DashTabComponent {
    id: root

    property var clients: []
    property string iface: ""
    property string ssid: ""
    property var rates: ({})
    property var prevCounters: ({})
    property double lastPollAt: 0

    focusTarget: content
    implicitHeight: Math.max(DashMetrics.tabMinHeight, content.implicitHeight + Theme.spacingL * 2)

    // Only while this tab is the current one and the dash is visible: a closed
    // dashboard costs nothing.
    Timer {
        interval: 2000
        running: root.live
        repeat: true
        triggeredOnStart: true
        onTriggered: root.poll()
    }

    onLiveChanged: {
        if (root.live)
            root.poll();
    }

    function poll() {
        Proc.runCommand("wifiwarden.tab.poll", ["wifiwarden", "--json"], (stdout, exitCode) => {
            if (exitCode !== 0)
                return;
            let data;
            try {
                data = JSON.parse(stdout);
            } catch (e) {
                console.error("wifiwarden: unparseable output:", e);
                return;
            }
            const now = Date.now();
            const elapsed = root.lastPollAt > 0 ? Math.max(0.001, (now - root.lastPollAt) / 1000) : 0;
            const nextRates = {};
            const nextCounters = {};

            for (const client of data.clients || []) {
                nextCounters[client.mac] = { rx: client.rx_bytes, tx: client.tx_bytes };
                const prev = root.prevCounters[client.mac];
                if (prev && elapsed > 0 && client.rx_bytes != null && prev.rx != null) {
                    nextRates[client.mac] = {
                        down: Math.max(0, (client.rx_bytes - prev.rx) / elapsed),
                        up: client.tx_bytes != null ? Math.max(0, (client.tx_bytes - prev.tx) / elapsed) : null
                    };
                } else {
                    nextRates[client.mac] = { down: null, up: null };
                }
            }

            root.rates = nextRates;
            root.prevCounters = nextCounters;
            root.clients = data.clients || [];
            root.iface = data.interface || "";
            root.ssid = data.ssid || "";
            root.lastPollAt = now;
        }, 1500);
    }

    function kick(mac) {
        Proc.runCommand("wifiwarden.tab.kick." + mac, ["wifiwarden", "kick", mac], (stdout, exitCode) => {
            if (exitCode !== 0 && exitCode !== 1) {
                ToastService.showError("Could not disconnect " + mac, (stdout || "").trim());
            }
        }, 0);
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

    function formatRate(bps) {
        if (bps == null)
            return "—";
        return formatBytes(bps) + "/s";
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
        return Math.floor(m / 60) + "h " + String(m % 60).padStart(2, "0") + "m";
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

    Column {
        id: content
        width: parent.width
        spacing: Theme.spacingM

        StyledText {
            text: root.iface ? (root.ssid || root.iface) + " · " + root.clients.length + (root.clients.length === 1 ? " device" : " devices") : "Hotspot is off"
            color: Theme.onSurface
            font.pixelSize: Theme.fontSizeLarge
            font.weight: Font.Medium
        }

        StyledText {
            visible: root.iface === ""
            text: "Turn the hotspot on to see who is connected."
            color: Theme.onSurfaceVariant
            font.pixelSize: Theme.fontSizeSmall
        }

        Flow {
            width: parent.width
            spacing: Theme.spacingM

            Repeater {
                model: root.clients

                Card {
                    id: card
                    required property var modelData
                    width: Math.max(280, (content.width - Theme.spacingM * 3) / 2)
                    height: 200

                    Column {
                        anchors.fill: parent
                        anchors.margins: Theme.spacingM
                        spacing: Theme.spacingXS

                        StyledText {
                            width: parent.width
                            text: root.displayName(card.modelData)
                            color: Theme.onSurface
                            font.pixelSize: Theme.fontSizeMedium
                            font.weight: Font.Medium
                            elide: Text.ElideRight
                        }

                        StyledText {
                            width: parent.width
                            text: card.modelData.model || card.modelData.mac
                            color: Theme.onSurfaceVariant
                            font.pixelSize: Theme.fontSizeSmall
                            elide: Text.ElideRight
                        }

                        StyledText {
                            text: card.modelData.ip || "—"
                            color: Theme.onSurfaceVariant
                            font.pixelSize: Theme.fontSizeSmall
                        }

                        Row {
                            spacing: Theme.spacingS

                            StyledText {
                                text: root.signalBars(card.modelData.signal_dbm)
                                color: Theme.primary
                                font.pixelSize: Theme.fontSizeSmall
                            }

                            StyledText {
                                text: card.modelData.signal_dbm != null ? card.modelData.signal_dbm + " dBm" : "— dBm"
                                color: Theme.onSurfaceVariant
                                font.pixelSize: Theme.fontSizeSmall
                            }

                            StyledText {
                                readonly property var rate: root.rates[card.modelData.mac] || {}
                                text: "↓ " + root.formatRate(rate.down) + "  ↑ " + root.formatRate(rate.up)
                                color: Theme.primary
                                font.pixelSize: Theme.fontSizeSmall
                            }
                        }

                        StyledText {
                            text: "↓ " + root.formatBytes(card.modelData.rx_bytes) + "   ↑ " + root.formatBytes(card.modelData.tx_bytes)
                            color: Theme.onSurface
                            font.pixelSize: Theme.fontSizeSmall
                        }

                        StyledText {
                            text: "connected " + root.formatDuration(card.modelData.connected_seconds) + " · idle " + root.formatDuration(card.modelData.idle_seconds)
                            color: Theme.onSurfaceVariant
                            font.pixelSize: Theme.fontSizeSmall
                        }

                        StyledRect {
                            width: kickLabel.implicitWidth + Theme.spacingM * 2
                            height: 30
                            radius: Theme.cornerRadiusS
                            color: kickArea.containsMouse ? Theme.withAlpha(Theme.error, 0.2) : Theme.chipSurfaceNested

                            StyledText {
                                id: kickLabel
                                anchors.centerIn: parent
                                text: "Disconnect"
                                color: Theme.error
                                font.pixelSize: Theme.fontSizeSmall
                                font.weight: Font.Medium
                            }

                            MouseArea {
                                id: kickArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.kick(card.modelData.mac)
                            }
                        }
                    }
                }
            }
        }
    }
}
