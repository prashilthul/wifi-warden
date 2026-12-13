import QtQuick
import Quickshell.Io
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
        // Material Symbols glyph, the same way the shell's own bar icons render.
        // Tinted primary while someone is connected, so a glance is enough.
        Item {
            implicitWidth: root.iconSize
            implicitHeight: root.iconSize

            StyledText {
                anchors.centerIn: parent
                text: "wifi_tethering"
                font.family: "Material Symbols Rounded"
                font.pixelSize: root.iconSize
                color: root.visibleClients.length > 0 ? Theme.primary : Theme.widgetIconColor

                Behavior on color {
                    ColorAnimation { duration: Theme.shortDuration }
                }
            }
        }
    }

    verticalBarPill: horizontalBarPill

    // ---- popout ------------------------------------------------------------

    popoutWidth: 440
    popoutHeight: Math.min(560, 120 + Math.max(1, root.visibleClients.length) * 84)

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

                    // One device row, built like the shell's CcListRow: a
                    // tinted leading icon box, title + supporting line, and
                    // one trailing action.
                    StyledRect {
                        id: row
                        required property var modelData

                        readonly property var rate: root.rates[modelData.mac] || {}
                        readonly property bool isPhone: /android|iphone|ipad|pixel|galaxy|cph|phone|oneplus|mi |redmi/i.test((modelData.name || "") + " " + (modelData.model || ""))
                        readonly property bool hasError: (root.errors[modelData.mac] || "") !== ""

                        width: parent.width
                        height: 68
                        radius: Theme.cornerRadius
                        color: rowArea.containsMouse ? Theme.surfaceHover : Theme.chipSurface

                        Behavior on color {
                            ColorAnimation { duration: Theme.shortDuration }
                        }

                        Rectangle {
                            id: iconBox
                            anchors.left: parent.left
                            anchors.leftMargin: Theme.spacingM
                            anchors.verticalCenter: parent.verticalCenter
                            width: 38
                            height: 38
                            radius: Theme.fullRadius(width, height)
                            color: Theme.withAlpha(Theme.primary, Theme.tonalTintAlpha)

                            StyledText {
                                anchors.centerIn: parent
                                text: row.isPhone ? "smartphone" : "computer"
                                font.family: "Material Symbols Rounded"
                                font.pixelSize: 21
                                color: Theme.primary
                            }
                        }

                        Column {
                            anchors.left: iconBox.right
                            anchors.right: kickButton.left
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: Theme.spacingM
                            anchors.rightMargin: Theme.spacingM
                            spacing: 2

                            StyledText {
                                text: root.displayName(row.modelData)
                                color: Theme.onSurface
                                font.pixelSize: Theme.fontSizeMedium
                                font.weight: Font.Medium
                                elide: Text.ElideRight
                                width: parent.width
                            }

                            Row {
                                spacing: Theme.spacingXS

                                StyledText {
                                    text: row.modelData.ip || "no ip"
                                    color: Theme.onSurfaceVariant
                                    font.pixelSize: Theme.fontSizeSmall
                                }

                                StyledText {
                                    text: "·"
                                    color: Theme.outlineVariant
                                    font.pixelSize: Theme.fontSizeSmall
                                }

                                StyledText {
                                    text: (row.modelData.signal_dbm != null ? row.modelData.signal_dbm + " dBm" : "no signal")
                                    color: Theme.onSurfaceVariant
                                    font.pixelSize: Theme.fontSizeSmall
                                }

                                StyledText {
                                    text: "·"
                                    color: Theme.outlineVariant
                                    font.pixelSize: Theme.fontSizeSmall
                                }

                                StyledText {
                                    text: "\u2193 " + root.formatRate(row.rate.down)
                                    color: Theme.onSurfaceVariant
                                    font.pixelSize: Theme.fontSizeSmall
                                }

                                StyledText {
                                    text: "\u2191 " + root.formatRate(row.rate.up)
                                    color: Theme.onSurfaceVariant
                                    font.pixelSize: Theme.fontSizeSmall
                                }
                            }

                            StyledText {
                                visible: row.hasError
                                text: root.errors[row.modelData.mac] || ""
                                color: Theme.error
                                font.pixelSize: Theme.fontSizeSmall
                                elide: Text.ElideRight
                                width: parent.width
                            }
                        }

                        Rectangle {
                            id: kickButton
                            anchors.right: parent.right
                            anchors.rightMargin: Theme.spacingM
                            anchors.verticalCenter: parent.verticalCenter
                            width: 32
                            height: 32
                            radius: Theme.fullRadius(width, height)
                            color: kickArea.containsMouse ? Theme.withAlpha(Theme.error, Theme.tonalTintAlpha) : "transparent"

                            Behavior on color {
                                ColorAnimation { duration: Theme.shortDuration }
                            }

                            StyledText {
                                anchors.centerIn: parent
                                text: "link_off"
                                font.family: "Material Symbols Rounded"
                                font.pixelSize: 18
                                color: kickArea.containsMouse ? Theme.error : Theme.onSurfaceVariant

                                Behavior on color {
                                    ColorAnimation { duration: Theme.shortDuration }
                                }
                            }

                            MouseArea {
                                id: kickArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.kick(row.modelData.mac)
                            }
                        }

                        MouseArea {
                            id: rowArea
                            anchors.fill: parent
                            hoverEnabled: true
                            acceptedButtons: Qt.NoButton
                            cursorShape: Qt.ArrowCursor
                        }
                    }
                }

                Item {
                    visible: root.visibleClients.length === 0
                    width: parent.width
                    height: 72

                    Column {
                        anchors.centerIn: parent
                        spacing: Theme.spacingXS

                        StyledText {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: root.iface ? "wifi_tethering_off" : "wifi_off"
                            font.family: "Material Symbols Rounded"
                            font.pixelSize: 28
                            color: Theme.outlineVariant
                        }

                        StyledText {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: root.iface ? "Nobody is connected." : "No interface is in AP mode."
                            color: Theme.onSurfaceVariant
                            font.pixelSize: Theme.fontSizeSmall
                        }
                    }
                }
            }
        }
    }
}
