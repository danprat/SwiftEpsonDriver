import AppKit
import SwiftESCP2Core
import SwiftEpsonUSB
import SwiftUI

struct OverviewView: View {
    @Bindable var appState: AppState
    @State private var showClearJobsConfirmation = false
    @State private var showCUPSLogSheet = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerSection

                Divider()

                if !appState.hasCompletedInitialLoad && appState.isRefreshing {
                    HStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Checking USB devices and CUPS print queues...")
                            .foregroundStyle(UtilityColors.secondaryLabel)
                    }
                    .padding(.vertical, 12)
                } else {
                    if let error = appState.lastRefreshError {
                        ActionBannerView(
                            banner: ActionBanner(
                                kind: .error,
                                title: "Status refresh failed",
                                detail: error
                            ),
                            onDismiss: { appState.lastRefreshError = nil }
                        )
                    }

                    if appState.antiClogStatus.isOverdue {
                        antiClogOverdueBanner
                    }

                    alertsSection
                    hardwareSection
                    Divider()
                    queueSection
                    Divider()
                    jobsSection
                }
            }
            .padding(24)
        }
        .navigationTitle("Printer & Queue")
        .sheet(isPresented: $showClearJobsConfirmation) {
            ConfirmationSheetView(
                title: "Clear all queued jobs?",
                message: "This cancels all pending print jobs on \(appState.selectedQueue?.name ?? "the selected queue"). Active ink on paper cannot be undone.",
                confirmLabel: "Clear All Jobs",
                confirmRole: .destructive,
                onConfirm: {
                    showClearJobsConfirmation = false
                    Task { await appState.clearAllJobsOnSelectedQueue() }
                },
                onCancel: {
                    showClearJobsConfirmation = false
                }
            )
        }
        .sheet(isPresented: $showCUPSLogSheet) {
            CUPSLogSheetView(appState: appState) {
                showCUPSLogSheet = false
            }
        }
    }

    private var antiClogOverdueBanner: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "drop.triangle.fill")
                .foregroundStyle(Color(nsColor: .systemOrange))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Nozzle anti-clog check due")
                    .font(.callout.weight(.medium))
                if let days = appState.antiClogStatus.daysSinceLastPrint {
                    Text("Last print was \(days) day(s) ago (interval: \(appState.antiClogStatus.intervalDays) days). Print a thin 4-color strip to keep nozzles clear.")
                        .font(.caption)
                        .foregroundStyle(UtilityColors.secondaryLabel)
                }
            }
            Spacer()
            Button("Print Anti-Clog Strip") {
                Task { await appState.printAntiClogStrip() }
            }
            .buttonStyle(.borderedProminent)
            .disabled(appState.selectedQueue == nil || appState.isRunningAction)
        }
        .padding(12)
        .background(UtilityColors.controlBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color(nsColor: .systemOrange).opacity(0.6), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var headerSection: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: headerSymbol)
                .font(.system(size: 28, weight: .regular))
                .foregroundStyle(headerColor)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(headerTitle)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(UtilityColors.label)
                Text(headerSubtitle)
                    .font(.callout)
                    .foregroundStyle(UtilityColors.secondaryLabel)
            }

            Spacer()

            StatusPill(
                symbolName: statusPillSymbol,
                text: statusPillText,
                color: headerColor
            )
        }
    }

    private var headerSymbol: String {
        if !appState.isUSBConnected {
            return "printer.dotmatrix.filled.and.paper"
        }
        if let queue = appState.selectedQueue {
            switch queue.state {
            case .idle: return "printer.filled.and.paper"
            case .printing: return "printer.fill"
            case .stopped: return "exclamationmark.triangle.fill"
            case .unknown: return "questionmark.circle"
            }
        }
        return "printer"
    }

    private var headerColor: Color {
        if !appState.isUSBConnected {
            return Color(nsColor: .systemOrange)
        }
        guard let queue = appState.selectedQueue else {
            return UtilityColors.secondaryLabel
        }
        switch queue.state {
        case .idle: return Color(nsColor: .systemGreen)
        case .printing: return Color.accentColor
        case .stopped: return Color(nsColor: .systemRed)
        case .unknown: return UtilityColors.secondaryLabel
        }
    }

    private var headerTitle: String {
        if let device = appState.primaryUSBDevice {
            return device.displayName
        }
        return "Epson L120 Series"
    }

    private var headerSubtitle: String {
        if let queue = appState.selectedQueue {
            let driverKind = queue.isSwiftEpsonQueue ? "SwiftEpson native queue" : "Existing CUPS queue"
            return "Active queue: \(queue.name) (\(driverKind))"
        }
        if appState.isUSBConnected {
            return "USB printer detected. No matching CUPS queue found yet."
        }
        return "No Epson USB printer detected. Check cable and power switch."
    }

    private var statusPillSymbol: String {
        if !appState.isUSBConnected { return "cable.connector.slash" }
        guard let queue = appState.selectedQueue else { return "exclamationmark.circle" }
        switch queue.state {
        case .idle: return "checkmark.circle.fill"
        case .printing: return "arrow.down.doc.fill"
        case .stopped: return "pause.circle.fill"
        case .unknown: return "questionmark.circle.fill"
        }
    }

    private var statusPillText: String {
        if !appState.isUSBConnected { return "Disconnected" }
        guard let queue = appState.selectedQueue else { return "No Queue" }
        switch queue.state {
        case .idle: return "Ready"
        case .printing: return "Printing"
        case .stopped: return "Stopped"
        case .unknown: return "Unknown"
        }
    }

    @ViewBuilder
    private var alertsSection: some View {
        let alerts = appState.snapshot?.alerts ?? []
        if !alerts.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Printer Alerts")
                    .font(.headline)
                ForEach(alerts) { alert in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: alertSymbol(for: alert.severity))
                            .foregroundStyle(alertColor(for: alert.severity))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(alert.title)
                                .font(.callout.weight(.medium))
                            Text(alert.detail)
                                .font(.caption)
                                .foregroundStyle(UtilityColors.secondaryLabel)
                        }
                        Spacer()
                        Text(alert.reasonCode)
                            .font(.caption.monospaced())
                            .foregroundStyle(UtilityColors.secondaryLabel)
                    }
                    .padding(.vertical, 4)
                }
            }
            Divider()
        }
    }

    private func alertSymbol(for severity: PrinterAlertSeverity) -> String {
        switch severity {
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .critical: return "xmark.octagon.fill"
        }
    }

    private func alertColor(for severity: PrinterAlertSeverity) -> Color {
        switch severity {
        case .info: return UtilityColors.secondaryLabel
        case .warning: return Color(nsColor: .systemOrange)
        case .critical: return Color(nsColor: .systemRed)
        }
    }

    private var hardwareSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("USB Hardware")
                .font(.headline)

            if let device = appState.primaryUSBDevice {
                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
                    GridRow {
                        Text("Model")
                            .foregroundStyle(UtilityColors.secondaryLabel)
                        Text(device.displayName)
                    }
                    GridRow {
                        Text("Vendor / Product ID")
                            .foregroundStyle(UtilityColors.secondaryLabel)
                        Text(String(format: "0x%04X / 0x%04X", device.vendorID, device.productID))
                            .font(.body.monospaced())
                    }
                    GridRow {
                        Text("Serial Number")
                            .foregroundStyle(UtilityColors.secondaryLabel)
                        Text(device.serialNumber ?? "Not reported")
                            .font(.body.monospaced())
                            .textSelection(.enabled)
                    }
                    GridRow {
                        Text("USB Device URI")
                            .foregroundStyle(UtilityColors.secondaryLabel)
                        Text(device.usbDeviceURI)
                            .font(.callout.monospaced())
                            .textSelection(.enabled)
                    }
                }
                .font(.callout)
            } else {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "cable.connector.slash")
                        .foregroundStyle(Color(nsColor: .systemOrange))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Epson L120 is not connected over USB")
                            .font(.callout.weight(.medium))
                        Text("Plug in the USB cable, turn the printer on, and select Refresh. You can still generate and inspect .prn files offline in Maintenance and ESC/P2 Inspector.")
                            .font(.caption)
                            .foregroundStyle(UtilityColors.secondaryLabel)
                    }
                }
            }

            hardwareProbeSection

            // Honest visual EcoTank note (no fake ink percentages)
            HStack(alignment: .top, spacing: 10) {
                HStack(spacing: 4) {
                    ForEach([ESCP2ColorPlane.cyan, .magenta, .yellow, .black], id: \.rawValue) { plane in
                        Circle()
                            .fill(UtilityColors.cmyk(plane))
                            .frame(width: 8, height: 8)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.top, 4)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Visual EcoTank ink check required")
                        .font(.callout.weight(.medium))
                    Text("The Epson L120 does not include electronic ink-level sensors. Ink percentages are intentionally not displayed here. Inspect the four external CMYK tanks directly on the printer before large print runs.")
                        .font(.caption)
                        .foregroundStyle(UtilityColors.secondaryLabel)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(UtilityColors.controlBackground)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(UtilityColors.separator, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    private var queueSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("CUPS Print Queue")
                .font(.headline)

            let queues = appState.snapshot?.queues ?? []
            if queues.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No Epson CUPS queues found")
                        .font(.callout.weight(.medium))
                    Text("Open Driver & Setup to install the side-by-side EPSON_L120_Swift queue, or verify your printer appears in System Settings > Printers & Scanners.")
                        .font(.caption)
                        .foregroundStyle(UtilityColors.secondaryLabel)
                    Button("Open Driver & Setup") {
                        appState.selectedSection = .setup
                    }
                    .padding(.top, 2)
                }
            } else {
                Picker("Selected Queue", selection: Binding(
                    get: { appState.selectedQueue?.name ?? "" },
                    set: { appState.selectedQueueName = $0 }
                )) {
                    ForEach(queues) { queue in
                        Text("\(queue.name) (\(queue.state.rawValue.capitalized))")
                            .tag(queue.name)
                    }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: 420)

                if let queue = appState.selectedQueue {
                    Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 6) {
                        GridRow {
                            Text("Display Name")
                                .foregroundStyle(UtilityColors.secondaryLabel)
                            Text(queue.displayName)
                        }
                        GridRow {
                            Text("Queue URI")
                                .foregroundStyle(UtilityColors.secondaryLabel)
                            Text(queue.deviceURI)
                                .font(.callout.monospaced())
                                .textSelection(.enabled)
                        }
                        GridRow {
                            Text("Model")
                                .foregroundStyle(UtilityColors.secondaryLabel)
                            Text(queue.model.isEmpty ? "Not reported" : queue.model)
                        }
                        GridRow {
                            Text("Accepting Jobs")
                                .foregroundStyle(UtilityColors.secondaryLabel)
                            Text(queue.isAcceptingJobs ? "Yes" : "No")
                        }
                        if !queue.stateReasons.isEmpty {
                            GridRow {
                                Text("State Reasons")
                                    .foregroundStyle(UtilityColors.secondaryLabel)
                                Text(queue.stateReasons.joined(separator: ", "))
                                    .font(.callout.monospaced())
                            }
                        }
                    }
                    .font(.callout)

                    HStack(spacing: 10) {
                        if queue.state == .stopped {
                            Button("Resume Queue") {
                                Task { await appState.resumeSelectedQueue() }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(appState.isRunningAction)
                        } else {
                            Button("Pause Queue") {
                                Task { await appState.pauseSelectedQueue() }
                            }
                            .disabled(appState.isRunningAction)
                        }

                        Button("Clear All Jobs", role: .destructive) {
                            showClearJobsConfirmation = true
                        }
                        .disabled(queue.activeJobs.isEmpty || appState.isRunningAction)

                        Button("View CUPS Log...") {
                            showCUPSLogSheet = true
                            Task { await appState.loadCUPSLogs() }
                        }
                    }
                    .padding(.top, 4)
                }
            }
        }
    }

    private var hardwareProbeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button(appState.isProbingHardware ? "Probing Hardware..." : "Probe Hardware Status") {
                    Task { await appState.probeHardwareStatus() }
                }
                .disabled(appState.isProbingHardware || !appState.isUSBConnected)

                if appState.isProbingHardware {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            if let result = appState.hardwareProbeResult {
                switch result {
                case .available(let status):
                    VStack(alignment: .leading, spacing: 4) {
                        if let flags = status.portStatus {
                            Text("Port Flags: \(flags.isOnlineSelected ? "Online" : "Offline"), \(flags.isPaperEmpty ? "Paper Empty" : "Paper OK"), \(flags.hasHardwareError ? "Error Flag Set" : "No Error") (0x\(String(format: "%02X", flags.rawByte)))")
                                .font(.caption.monospaced())
                        }
                        if let idStr = status.ieee1284DeviceID {
                            Text("IEEE-1284 ID: \(idStr)")
                                .font(.caption.monospaced())
                                .foregroundStyle(UtilityColors.secondaryLabel)
                                .textSelection(.enabled)
                        }
                        ForEach(status.notes, id: \.self) { note in
                            Text(note)
                                .font(.caption)
                                .foregroundStyle(UtilityColors.secondaryLabel)
                        }
                    }
                case .skippedBusy(let message):
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(Color(nsColor: .systemOrange))
                case .disconnected:
                    Text("Printer disconnected during probe.")
                        .font(.caption)
                        .foregroundStyle(Color(nsColor: .systemOrange))
                case .unavailable(let reason):
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(UtilityColors.secondaryLabel)
                }
            }
        }
    }

    private var jobsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Active Print Jobs")
                    .font(.headline)
                Spacer()
                if let last = appState.snapshot?.timestamp {
                    Text("Updated \(last, style: .time)")
                        .font(.caption)
                        .foregroundStyle(UtilityColors.secondaryLabel)
                }
            }

            let jobs = appState.selectedQueue?.activeJobs ?? []
            if jobs.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "tray")
                        .foregroundStyle(UtilityColors.secondaryLabel)
                        .accessibilityHidden(true)
                    Text("No active print jobs in the selected queue.")
                        .font(.callout)
                        .foregroundStyle(UtilityColors.secondaryLabel)
                }
                .padding(.vertical, 6)
            } else {
                ForEach(jobs) { job in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("#\(job.id) \(job.title)")
                                .font(.callout.weight(.medium))
                            Text("\(job.user) | \(appState.formatBytes(job.sizeBytes)) | \(job.stateDescription)")
                                .font(.caption)
                                .foregroundStyle(UtilityColors.secondaryLabel)
                        }
                        Spacer()
                        Button("Cancel", role: .destructive) {
                            Task { await appState.cancelJob(job) }
                        }
                        .disabled(appState.isRunningAction)
                    }
                    .padding(.vertical, 4)
                    if job.id != jobs.last?.id {
                        Divider()
                    }
                }
            }
        }
    }
}

struct CUPSLogSheetView: View {
    @Bindable var appState: AppState
    let onClose: () -> Void
    @State private var didCopy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("CUPS Error Log")
                    .font(.headline)
                Spacer()
                Button("Refresh") {
                    Task { await appState.loadCUPSLogs() }
                }
                Button(didCopy ? "Copied" : "Copy Log") {
                    let text = (appState.cupsLogSnapshot?.lines ?? []).joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    didCopy = true
                }
                .disabled(appState.cupsLogSnapshot?.lines.isEmpty ?? true)
            }

            if let snapshot = appState.cupsLogSnapshot {
                if let note = snapshot.note {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(UtilityColors.secondaryLabel)
                }
                if snapshot.lines.isEmpty {
                    Text("No log lines available at \(snapshot.logPath).")
                        .font(.callout)
                        .foregroundStyle(UtilityColors.secondaryLabel)
                        .frame(maxWidth: .infinity, minHeight: 200, alignment: .center)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(snapshot.lines.enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(.caption.monospaced())
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(10)
                    }
                    .frame(maxWidth: .infinity, minHeight: 260, maxHeight: 360)
                    .background(UtilityColors.controlBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(UtilityColors.separator, lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Reading /var/log/cups/error_log...")
                        .font(.callout)
                        .foregroundStyle(UtilityColors.secondaryLabel)
                }
                .frame(maxWidth: .infinity, minHeight: 200)
            }

            HStack {
                Spacer()
                Button("Close", role: .cancel) {
                    onClose()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 680)
    }
}
