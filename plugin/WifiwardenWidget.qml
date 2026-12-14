import QtQuick
import Quickshell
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
    property var channel: null
    property var rates: ({})
    property var prevCounters: ({})
    property double lastPollAt: 0
    property var errors: ({})
    property bool warnedMissing: false
    property bool polling: false
    property int failures: 0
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
        if (root.reloadPending || root.polling)
            return;
        root.polling = true;
        // A run takes ~1s (mDNS wait), so the timeout leaves room for a busy machine.
        Proc.runCommand("wifiwarden.poll", ["wifiwarden", "--json"], (stdout, exitCode) => {
            root.polling = false;
            if (exitCode !== 0) {
                // Keep the last good list. Only a binary that has never run is "not installed".
                root.failures++;
                if (root.lastPollAt === 0 && root.failures >= 3)
                    root.noteMissingOnce();
                return;
            }
            root.failures = 0;
            let data;
            try {
                data = JSON.parse(stdout);
            } catch (e) {
                console.error("wifiwarden: unparseable output:", e);
                return;
            }
            root.apply(data);
        }, 5000);
    }

    function noteMissingOnce() {
        if (root.warnedMissing)
            return;
        root.warnedMissing = true;
        root.notify("wifiwarden is not installed", "Install the binary to /usr/bin/wifiwarden", "critical");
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

        if (root.lastPollAt > 0) {
            const known = new Set(root.clients.map(c => c.mac));
            for (const client of data.clients || []) {
                if (!known.has(client.mac))
                    root.notify(root.displayName(client) + " joined your hotspot", (client.ip || "") + (client.model ? " · " + client.model : ""), "normal");
            }
        }

        root.rates = nextRates;
        root.prevCounters = nextCounters;
        root.clients = data.clients || [];
        root.iface = data.interface || "";
        root.ssid = data.ssid || "";
        root.channel = data.channel;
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

    // Real desktop notification, so it lands in DMS's popup stack and history like any other.
    function notify(title, body, urgency) {
        Proc.runCommand("wifiwarden.notify." + Date.now(), ["notify-send", "-a", "Wifiwarden", "-i", "network-wireless-hotspot", "-u", urgency, title, body], () => {}, 0);
    }

    function copy(value) {
        Quickshell.clipboardText = value;
    }

    function signalIcon(dbm) {
        if (dbm == null)
            return "signal_wifi_off";
        if (dbm >= -50)
            return "wifi";
        if (dbm >= -60)
            return "network_wifi_3_bar";
        if (dbm >= -70)
            return "network_wifi_2_bar";
        return "network_wifi_1_bar";
    }

    readonly property real totalDown: root.visibleClients.reduce((s, c) => s + ((root.rates[c.mac] || {}).down || 0), 0)
    readonly property real totalUp: root.visibleClients.reduce((s, c) => s + ((root.rates[c.mac] || {}).up || 0), 0)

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
            root.notify("Could not disconnect " + mac, message, "critical");
        }, 0);
    }

    // ---- bar pill ----------------------------------------------------------

    horizontalBarPill: Component {
        // Material Symbols glyph, the same way the shell's own bar icons render.
        // Tinted primary while someone is connected, so a glance is enough.
        Row {
            spacing: 2

            StyledText {
                anchors.verticalCenter: parent.verticalCenter
                text: "wifi_tethering"
                font.family: "Material Symbols Rounded"
                font.pixelSize: root.iconSize
                color: root.visibleClients.length > 0 ? Theme.primary : Theme.widgetIconColor

                Behavior on color {
                    ColorAnimation { duration: Theme.shortDuration }
                }
            }

            StyledText {
                anchors.verticalCenter: parent.verticalCenter
                visible: root.visibleClients.length > 0
                text: root.visibleClients.length
                font.pixelSize: Theme.fontSizeSmall
                font.weight: Font.Medium
                color: Theme.primary
            }
        }
    }

    verticalBarPill: horizontalBarPill

    // ---- popout ------------------------------------------------------------

    popoutWidth: 460
    popoutHeight: Math.min(620, 110 + Math.max(1, root.visibleClients.length) * 190)

    popoutContent: Component {
        PopoutComponent {
            id: popout

            property string copiedValue: ""

            Timer {
                id: copiedTimer
                interval: 1400
                onTriggered: popout.copiedValue = ""
            }

            Column {
                width: parent.width
                spacing: Theme.spacingM

                // ---- header ----
                Row {
                    width: parent.width
                    spacing: Theme.spacingM

                    Rectangle {
                        id: headIcon
                        width: 44
                        height: 44
                        radius: width / 2
                        color: Theme.withAlpha(Theme.primary, Theme.tonalTintAlpha)

                        StyledText {
                            anchors.centerIn: parent
                            text: root.iface ? "wifi_tethering" : "wifi_tethering_off"
                            font.family: "Material Symbols Rounded"
                            font.pixelSize: 24
                            color: Theme.primary
                        }
                    }

                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - headIcon.width - headTotals.width - 2 * Theme.spacingM
                        spacing: 2

                        StyledText {
                            text: root.iface ? (root.ssid || root.iface) : "Hotspot is off"
                            color: Theme.onSurface
                            font.pixelSize: Theme.fontSizeLarge
                            font.weight: Font.Bold
                            elide: Text.ElideRight
                            width: parent.width
                        }

                        StyledText {
                            text: root.iface ? root.visibleClients.length + (root.visibleClients.length === 1 ? " device" : " devices") + (root.channel != null ? " · channel " + root.channel : "") : "No interface is in AP mode"
                            color: Theme.onSurfaceVariant
                            font.pixelSize: Theme.fontSizeSmall
                        }
                    }

                    Column {
                        id: headTotals
                        anchors.verticalCenter: parent.verticalCenter
                        visible: root.visibleClients.length > 0
                        spacing: 2

                        StyledText {
                            anchors.right: parent.right
                            text: "\u2193 " + root.formatRate(root.totalDown)
                            color: Theme.onSurface
                            font.pixelSize: Theme.fontSizeSmall
                            font.weight: Font.Medium
                        }

                        StyledText {
                            anchors.right: parent.right
                            text: "\u2191 " + root.formatRate(root.totalUp)
                            color: Theme.onSurface
                            font.pixelSize: Theme.fontSizeSmall
                            font.weight: Font.Medium
                        }
                    }
                }

                // ---- device cards ----
                Repeater {
                    model: root.visibleClients

                    StyledRect {
                        id: card
                        required property var modelData

                        readonly property var rate: root.rates[modelData.mac] || {}
                        readonly property bool isPhone: /android|iphone|ipad|pixel|galaxy|cph|phone|oneplus|mi |redmi/i.test((modelData.name || "") + " " + (modelData.model || ""))
                        readonly property bool weak: modelData.signal_dbm != null && modelData.signal_dbm < -70
                        readonly property string error: root.errors[modelData.mac] || ""

                        width: parent.width
                        height: body.implicitHeight + 2 * Theme.spacingM
                        radius: Theme.cornerRadius
                        color: Theme.chipSurface

                        Column {
                            id: body
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: Theme.spacingM
                            spacing: Theme.spacingM

                            // identity + signal
                            Row {
                                width: parent.width
                                spacing: Theme.spacingM

                                Rectangle {
                                    id: avatar
                                    width: 40
                                    height: 40
                                    radius: width / 2
                                    color: Theme.withAlpha(Theme.primary, Theme.tonalTintAlpha)

                                    StyledText {
                                        anchors.centerIn: parent
                                        text: card.isPhone ? "smartphone" : "computer"
                                        font.family: "Material Symbols Rounded"
                                        font.pixelSize: 22
                                        color: Theme.primary
                                    }
                                }

                                Column {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width - avatar.width - sigBadge.width - 2 * Theme.spacingM
                                    spacing: 2

                                    StyledText {
                                        text: root.displayName(card.modelData)
                                        color: Theme.onSurface
                                        font.pixelSize: Theme.fontSizeMedium
                                        font.weight: Font.Medium
                                        elide: Text.ElideRight
                                        width: parent.width
                                    }

                                    StyledText {
                                        text: card.modelData.model || card.modelData.ip || ""
                                        color: Theme.onSurfaceVariant
                                        font.pixelSize: Theme.fontSizeSmall
                                        elide: Text.ElideRight
                                        width: parent.width
                                    }
                                }

                                Rectangle {
                                    id: sigBadge
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: sigRow.implicitWidth + 2 * Theme.spacingS
                                    height: 26
                                    radius: height / 2
                                    color: Theme.withAlpha(card.weak ? Theme.error : Theme.primary, 0.14)

                                    Row {
                                        id: sigRow
                                        anchors.centerIn: parent
                                        spacing: 4

                                        StyledText {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: root.signalIcon(card.modelData.signal_dbm)
                                            font.family: "Material Symbols Rounded"
                                            font.pixelSize: 16
                                            color: card.weak ? Theme.error : Theme.primary
                                        }

                                        StyledText {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: card.modelData.signal_dbm != null ? card.modelData.signal_dbm + " dBm" : "—"
                                            font.pixelSize: Theme.fontSizeSmall
                                            font.weight: Font.Medium
                                            color: card.weak ? Theme.error : Theme.primary
                                        }
                                    }
                                }
                            }

                            // stats
                            Row {
                                width: parent.width
                                spacing: Theme.spacingS

                                Repeater {
                                    model: [
                                        { label: "DOWNLOAD", main: root.formatRate(card.rate.down), sub: root.formatBytes(card.modelData.rx_bytes) + " total" },
                                        { label: "UPLOAD", main: root.formatRate(card.rate.up), sub: root.formatBytes(card.modelData.tx_bytes) + " total" },
                                        { label: "CONNECTED", main: root.formatDuration(card.modelData.connected_seconds), sub: "this session" }
                                    ]

                                    Rectangle {
                                        id: cell
                                        required property var modelData
                                        width: (parent.width - 2 * Theme.spacingS) / 3
                                        height: cellCol.implicitHeight + 2 * Theme.spacingS
                                        radius: Theme.cornerRadius / 1.5
                                        color: Theme.withAlpha(Theme.onSurface, 0.05)

                                        Column {
                                            id: cellCol
                                            anchors.fill: parent
                                            anchors.margins: Theme.spacingS
                                            spacing: 1

                                            StyledText {
                                                text: cell.modelData.label
                                                color: Theme.onSurfaceVariant
                                                font.pixelSize: 10
                                                font.letterSpacing: 0.8
                                            }

                                            StyledText {
                                                text: cell.modelData.main
                                                color: Theme.onSurface
                                                font.pixelSize: Theme.fontSizeMedium
                                                font.weight: Font.Medium
                                            }

                                            StyledText {
                                                text: cell.modelData.sub
                                                color: Theme.onSurfaceVariant
                                                font.pixelSize: Theme.fontSizeSmall - 1
                                            }
                                        }
                                    }
                                }
                            }

                            // copy chips + disconnect
                            Item {
                                width: parent.width
                                height: 28

                                Row {
                                  spacing: Theme.spacingS
                                  anchors.verticalCenter: parent.verticalCenter

                                Repeater {
                                    model: [
                                        { value: card.modelData.ip || "" },
                                        { value: card.modelData.mac }
                                    ]

                                    Rectangle {
                                        id: chip
                                        required property var modelData
                                        readonly property bool done: popout.copiedValue === modelData.value
                                        visible: modelData.value !== ""
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: chipRow.implicitWidth + 2 * Theme.spacingS
                                        height: 28
                                        radius: height / 2
                                        color: chipArea.containsMouse ? Theme.withAlpha(Theme.primary, 0.16) : Theme.withAlpha(Theme.onSurface, 0.06)

                                        Behavior on color {
                                            ColorAnimation { duration: Theme.shortDuration }
                                        }

                                        Row {
                                            id: chipRow
                                            anchors.centerIn: parent
                                            spacing: 4

                                            StyledText {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: chip.modelData.value
                                                color: Theme.onSurfaceVariant
                                                font.pixelSize: Theme.fontSizeSmall - 1
                                            }

                                            StyledText {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: chip.done ? "check" : "content_copy"
                                                font.family: "Material Symbols Rounded"
                                                font.pixelSize: 13
                                                color: chip.done ? Theme.primary : Theme.onSurfaceVariant
                                            }
                                        }

                                        MouseArea {
                                            id: chipArea
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                root.copy(chip.modelData.value);
                                                popout.copiedValue = chip.modelData.value;
                                                copiedTimer.restart();
                                            }
                                        }
                                    }
                                }
                                }

                                Rectangle {
                                    id: kickButton
                                    anchors.right: parent.right
                                    anchors.rightMargin: Theme.spacingM
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 112
                                    height: 28
                                    radius: height / 2
                                    color: kickArea.containsMouse ? Theme.withAlpha(Theme.error, 0.28) : Theme.withAlpha(Theme.error, 0.12)
                                    scale: kickArea.pressed ? 0.95 : 1

                                    Behavior on color {
                                        ColorAnimation { duration: Theme.shortDuration }
                                    }

                                    Behavior on scale {
                                        NumberAnimation { duration: 80 }
                                    }

                                    Row {
                                        anchors.centerIn: parent
                                        spacing: 4

                                        StyledText {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: "link_off"
                                            font.family: "Material Symbols Rounded"
                                            font.pixelSize: 16
                                            color: Theme.error
                                        }

                                        StyledText {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: "Disconnect"
                                            font.pixelSize: Theme.fontSizeSmall
                                            font.weight: Font.Medium
                                            color: Theme.error
                                        }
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

                            StyledText {
                                visible: card.error !== ""
                                text: card.error
                                color: Theme.error
                                font.pixelSize: Theme.fontSizeSmall
                                elide: Text.ElideRight
                                width: parent.width
                            }
                        }

                    }
                }

                Item {
                    visible: root.visibleClients.length === 0
                    width: parent.width
                    height: 72

                    StyledText {
                        anchors.centerIn: parent
                        text: root.iface ? "Nobody is connected." : "Turn on the hotspot to see devices."
                        color: Theme.onSurfaceVariant
                        font.pixelSize: Theme.fontSizeSmall
                    }
                }
            }
        }
    }
}
