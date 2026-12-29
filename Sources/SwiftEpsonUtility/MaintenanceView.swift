import SwiftESCP2Core
import SwiftEpsonUSB
import SwiftUI

struct MaintenanceView: View {
    @Bindable var appState: AppState
    @State private var showCleanConfirmation = false
    @State private var showAlignmentConfirmation = false

    private var hasQueue: Bool {
        appState.selectedQueue != nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Maintenance")
                        .font(.title2.weight(.semibold))
                    if let queue = appState.selectedQueue {
                        Text("Target queue: \(queue.name)")
                            .font(.callout)
                            .foregroundStyle(UtilityColors.secondaryLabel)
                    } else {
                        Text("No CUPS queue selected. Print actions are disabled, but Dry-Run & Inspect and Export .prn work offline.")
                            .font(.callout)
                            .foregroundStyle(Color(nsColor: .systemOrange))
                    }
                }

                Divider()

                guidedNozzleFixSection
                Divider()
                antiClogSection
                Divider()
                nozzleCheckSection
                Divider()
                headCleaningSection
                Divider()
                alignmentSection
                Divider()
                quickTestPrintSection
                Divider()
                safetyNote
            }
            .padding(24)
        }
        .navigationTitle("Maintenance")
        .sheet(isPresented: $showCleanConfirmation) {
            ConfirmationSheetView(
                title: "Run Head Cleaning?",
                message: "Channel: \(cleaningChannelLabel(appState.cleaningChannel)). Head cleaning consumes ink from the selected nozzles and discharges a small amount into the waste ink pad. After cleaning finishes, wait 2 minutes before printing a nozzle check so ink settles.",
                confirmLabel: "Run Head Cleaning",
                confirmRole: nil,
                onConfirm: {
                    showCleanConfirmation = false
                    let channel = appState.cleaningChannel
                    Task { await appState.runMaintenance(.headCleaning(channel)) }
                },
                onCancel: {
                    showCleanConfirmation = false
                }
            )
        }
        .sheet(isPresented: $showAlignmentConfirmation) {
            ConfirmationSheetView(
                title: "Print Alignment Sheet?",
                message: "This sends a Remote Mode alignment test pattern (LD + AT) to \(appState.selectedQueue?.name ?? "the selected queue"). Load a plain A4 sheet in the rear tray before continuing.",
                confirmLabel: "Print Alignment Sheet",
                confirmRole: nil,
                onConfirm: {
                    showAlignmentConfirmation = false
                    Task { await appState.runMaintenance(.alignmentPattern) }
                },
                onCancel: {
                    showAlignmentConfirmation = false
                }
            )
        }
    }

    private var guidedNozzleFixSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Guided Nozzle Fix")
                    .font(.headline)
                Spacer()
                if appState.guidedFixStep != .idle {
                    Button("Reset") {
                        appState.resetGuidedFix()
                    }
                    .controlSize(.small)
                }
            }
            Text("Fix banded prints with minimal ink: print a nozzle check first, clean only the affected channel, then wait 2 minutes before rechecking.")
                .font(.callout)
                .foregroundStyle(UtilityColors.secondaryLabel)

            switch appState.guidedFixStep {
            case .idle:
                Button("Step 1: Print Nozzle Check") {
                    Task { await appState.guidedPrintNozzleCheck() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!hasQueue || appState.isRunningAction)

            case .checkPrinted:
                VStack(alignment: .leading, spacing: 8) {
                    Text("Step 2: Inspect the printed pattern and select what you see.")
                        .font(.callout.weight(.medium))
                    Picker("Pattern Result", selection: $appState.guidedIssueChoice) {
                        ForEach(GuidedIssueChoice.allCases) { choice in
                            Text(choice.rawValue).tag(choice)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 520)

                    Button(appState.guidedIssueChoice == .allClear ? "Confirm Nozzles Clear" : "Step 3: Clean Selected Channel") {
                        Task { await appState.guidedRunTargetedCleaning() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!hasQueue || appState.isRunningAction)
                }

            case .settling(let remainingSeconds):
                HStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.small)
                    Text(String(format: "Waiting for ink to settle: %d:%02d", remainingSeconds / 60, remainingSeconds % 60))
                        .font(.callout.monospacedDigit().weight(.medium))
                    Button("Skip Timer") {
                        appState.skipSettleTimer()
                    }
                    .controlSize(.small)
                }

            case .readyToRecheck:
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color(nsColor: .systemGreen))
                        .accessibilityHidden(true)
                    Text("Ready to verify the result.")
                        .font(.callout.weight(.medium))
                    Button("Print Recheck Pattern") {
                        Task { await appState.guidedPrintNozzleCheck() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!hasQueue || appState.isRunningAction)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(UtilityColors.controlBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(UtilityColors.separator, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var antiClogSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Anti-Clog Protection")
                .font(.headline)
            Text("Tracks your last print date and reminds you to print a tiny 4-color maintenance strip so nozzles stay moist without running a full head cleaning.")
                .font(.callout)
                .foregroundStyle(UtilityColors.secondaryLabel)

            HStack(spacing: 16) {
                Toggle("Enable reminder", isOn: Binding(
                    get: { appState.antiClogStatus.reminderEnabled },
                    set: { appState.setAntiClogEnabled($0) }
                ))
                Picker("Interval", selection: Binding(
                    get: { appState.antiClogStatus.intervalDays },
                    set: { appState.setAntiClogIntervalDays($0) }
                )) {
                    ForEach(MaintenanceScheduleStore.allowedIntervals, id: \.self) { days in
                        Text("Every \(days) days").tag(days)
                    }
                }
                .frame(width: 190)
                .disabled(!appState.antiClogStatus.reminderEnabled)
            }
            .font(.callout)

            if let days = appState.antiClogStatus.daysSinceLastPrint,
               let date = appState.antiClogStatus.lastPrintDate {
                Text("Last print: \(date, style: .date) (\(days) day(s) ago, source: \(appState.antiClogStatus.sourceDescription)).")
                    .font(.caption)
                    .foregroundStyle(appState.antiClogStatus.isOverdue ? Color(nsColor: .systemOrange) : UtilityColors.secondaryLabel)
            } else {
                Text("No print activity recorded yet.")
                    .font(.caption)
                    .foregroundStyle(UtilityColors.secondaryLabel)
            }

            HStack(spacing: 10) {
                Button("Print Anti-Clog Strip") {
                    Task { await appState.printAntiClogStrip() }
                }
                .disabled(!hasQueue || appState.isRunningAction)

                Button("Dry-Run & Inspect") {
                    Task { await appState.dryRunAntiClogStrip() }
                }
                .disabled(appState.isRunningAction)
            }
        }
    }

    private var nozzleCheckSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Nozzle Check")
                .font(.headline)
            Text("Prints a low-ink test pattern using the Remote Mode NC command so you can spot missing or deflected nozzles.")
                .font(.callout)
                .foregroundStyle(UtilityColors.secondaryLabel)

            HStack(spacing: 10) {
                Button("Print Nozzle Check") {
                    Task { await appState.runMaintenance(.nozzleCheck) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!hasQueue || appState.isRunningAction)

                Button("Dry-Run & Inspect") {
                    Task { await appState.dryRunAndInspect(.nozzleCheck) }
                }
                .disabled(appState.isRunningAction)
            }
        }
    }

    private var headCleaningSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Head Cleaning")
                .font(.headline)
            Text("Clears clogged nozzles with the Remote Mode CH command. Avoid repeated cycles back to back.")
                .font(.callout)
                .foregroundStyle(UtilityColors.secondaryLabel)

            Picker("Cleaning Channel", selection: $appState.cleaningChannel) {
                Text("All Colors").tag(ESCP2RemoteMode.CleaningChannel.all)
                Text("Black Only").tag(ESCP2RemoteMode.CleaningChannel.black)
                Text("Color Only").tag(ESCP2RemoteMode.CleaningChannel.color)
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 360)

            HStack(spacing: 10) {
                Button("Run Head Cleaning") {
                    showCleanConfirmation = true
                }
                .disabled(!hasQueue || appState.isRunningAction)

                Button("Dry-Run & Inspect") {
                    Task { await appState.dryRunAndInspect(.headCleaning(appState.cleaningChannel)) }
                }
                .disabled(appState.isRunningAction)
            }
        }
    }

    private var alignmentSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Print Head Alignment")
                .font(.headline)
            Text("Prints a calibration sheet using Remote Mode LD + AT to inspect horizontal printhead alignment.")
                .font(.callout)
                .foregroundStyle(UtilityColors.secondaryLabel)

            HStack(spacing: 10) {
                Button("Print Alignment Sheet") {
                    showAlignmentConfirmation = true
                }
                .disabled(!hasQueue || appState.isRunningAction)

                Button("Dry-Run & Inspect") {
                    Task { await appState.dryRunAndInspect(.alignmentPattern) }
                }
                .disabled(appState.isRunningAction)
            }
        }
    }

    private var quickTestPrintSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Quick Test Print")
                .font(.headline)
            Text("Renders a synthetic CMYK color bar, grayscale ramp, and alignment grid through ESCP2Encoder.")
                .font(.callout)
                .foregroundStyle(UtilityColors.secondaryLabel)

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                GridRow {
                    Text("Resolution")
                        .foregroundStyle(UtilityColors.secondaryLabel)
                    Picker("Resolution", selection: $appState.testDPI) {
                        Text("360 x 360 dpi").tag(360)
                        Text("720 x 720 dpi").tag(720)
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }

                GridRow {
                    Text("Color Mode")
                        .foregroundStyle(UtilityColors.secondaryLabel)
                    Picker("Color Mode", selection: $appState.testColorMode) {
                        Text("RGB (CMYK)").tag(ColorMode.rgb)
                        Text("Grayscale (K Only)").tag(ColorMode.gray)
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }

                GridRow {
                    Text("Print Quality")
                        .foregroundStyle(UtilityColors.secondaryLabel)
                    Picker("Print Quality", selection: $appState.testQuality) {
                        Text("Draft").tag(PrintQuality.draft)
                        Text("Normal").tag(PrintQuality.normal)
                        Text("High").tag(PrintQuality.high)
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }

                GridRow {
                    Text("Media Type")
                        .foregroundStyle(UtilityColors.secondaryLabel)
                    Picker("Media Type", selection: $appState.testMediaType) {
                        Text("Plain").tag(MediaType.plain)
                        Text("Matte").tag(MediaType.matte)
                        Text("Glossy").tag(MediaType.glossy)
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }

                GridRow {
                    Text("Paper Size")
                        .foregroundStyle(UtilityColors.secondaryLabel)
                    Picker("Paper Size", selection: $appState.testPaper) {
                        ForEach(PaperChoice.allCases) { paper in
                            Text(paper.rawValue).tag(paper)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }
            }
            .font(.callout)

            HStack(spacing: 10) {
                Button("Send Test Page") {
                    Task { await appState.sendTestPage() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!hasQueue || appState.isRunningAction)

                Button("Export .prn...") {
                    Task { await appState.exportTestPagePRN() }
                }
                .disabled(appState.isRunningAction)
            }
            .padding(.top, 4)
        }
    }

    private var safetyNote: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "shield.lefthalf.filled")
                .foregroundStyle(UtilityColors.secondaryLabel)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Safety note: Power Ink Flushing omitted")
                    .font(.callout.weight(.medium))
                Text("High-volume power ink flushing is intentionally excluded from SwiftEpson Utility to protect the Epson L120 waste ink pad from premature saturation and avoid excessive ink drain.")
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

    private func cleaningChannelLabel(_ channel: ESCP2RemoteMode.CleaningChannel) -> String {
        switch channel {
        case .all: return "All Colors"
        case .black: return "Black Only"
        case .color: return "Color Only"
        }
    }
}

struct ConfirmationSheetView: View {
    let title: String
    let message: String
    let confirmLabel: String
    let confirmRole: ButtonRole?
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.headline)

            Text(message)
                .font(.callout)
                .foregroundStyle(UtilityColors.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Button(confirmLabel, role: confirmRole) {
                    onConfirm()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}
