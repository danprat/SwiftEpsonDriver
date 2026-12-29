import SwiftESCP2Core
import SwiftEpsonUSB
import SwiftUI

struct DriverSetupView: View {
    @Bindable var appState: AppState
    @State private var showInstallConfirm = false
    @State private var showUninstallConfirm = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Driver & Setup")
                        .font(.title2.weight(.semibold))
                    Text("Install or remove the side-by-side EPSON_L120_Swift CUPS queue. The existing EPSON_L120_Series queue is never modified.")
                        .font(.callout)
                        .foregroundStyle(UtilityColors.secondaryLabel)
                }

                Divider()
                installationStatusSection
                Divider()
                actionsSection
                if appState.installerOutput != nil || appState.installerError != nil {
                    outputSection
                }
                Divider()
                profilesSection
            }
            .padding(24)
        }
        .navigationTitle("Driver & Setup")
        .sheet(isPresented: $showInstallConfirm) {
            ConfirmationSheetView(
                title: "Install or Update SwiftEpson Queue?",
                message: "macOS will prompt for your administrator password to install filters and the PPD into /Library/Printers/SwiftEpson/ and register EPSON_L120_Swift. EPSON_L120_Series will be preserved.",
                confirmLabel: "Install SwiftEpson Queue",
                confirmRole: nil,
                onConfirm: {
                    showInstallConfirm = false
                    Task { await appState.runInstallDriver() }
                },
                onCancel: {
                    showInstallConfirm = false
                }
            )
        }
        .sheet(isPresented: $showUninstallConfirm) {
            ConfirmationSheetView(
                title: "Uninstall SwiftEpson Queue?",
                message: "macOS will prompt for your administrator password to remove EPSON_L120_Swift and /Library/Printers/SwiftEpson/. Your existing EPSON_L120_Series queue will remain intact.",
                confirmLabel: "Uninstall SwiftEpson Queue",
                confirmRole: .destructive,
                onConfirm: {
                    showUninstallConfirm = false
                    Task { await appState.runUninstallDriver() }
                },
                onCancel: {
                    showUninstallConfirm = false
                }
            )
        }
    }

    private var installationStatusSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Installation Status")
                .font(.headline)

            if let status = appState.driverStatus {
                statusRow(
                    title: "Raster Filter (rastertoescp-swift)",
                    installed: status.rasterFilterInstalled,
                    path: DriverInstallerBridge.rasterFilterPath
                )
                statusRow(
                    title: "Command Filter (commandtoescp-swift)",
                    installed: status.commandFilterInstalled,
                    path: DriverInstallerBridge.commandFilterPath
                )
                statusRow(
                    title: "PPD (SwiftEpson-L120.ppd)",
                    installed: status.ppdInstalled,
                    path: DriverInstallerBridge.ppdPath
                )
                statusRow(
                    title: "SwiftEpson Queue (EPSON_L120_Swift)",
                    installed: status.swiftQueueInstalled,
                    path: status.swiftQueueInstalled ? "Registered in CUPS" : "Not registered yet"
                )
                statusRow(
                    title: "Official Epson Queue (EPSON_L120_Series)",
                    installed: status.officialSeriesQueuePresent,
                    path: status.officialSeriesQueuePresent ? "Preserved alongside SwiftEpson" : "Not installed (running SwiftEpson standalone)",
                    presentLabel: "Preserved",
                    absentLabel: "Optional",
                    absentSymbol: "info.circle"
                )
            } else {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Checking driver installation state...")
                        .font(.callout)
                        .foregroundStyle(UtilityColors.secondaryLabel)
                }
            }
        }
    }

    private func statusRow(
        title: String,
        installed: Bool,
        path: String,
        presentLabel: String = "Installed",
        absentLabel: String = "Missing",
        absentSymbol: String = "circle.dashed"
    ) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: installed ? "checkmark.circle.fill" : absentSymbol)
                .foregroundStyle(installed ? Color(nsColor: .systemGreen) : UtilityColors.secondaryLabel)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.medium))
                Text(path)
                    .font(.caption.monospaced())
                    .foregroundStyle(UtilityColors.secondaryLabel)
                    .textSelection(.enabled)
            }

            Spacer()

            Text(installed ? presentLabel : absentLabel)
                .font(.caption.weight(.medium))
                .foregroundStyle(installed ? Color(nsColor: .systemGreen) : UtilityColors.secondaryLabel)
        }
        .padding(.vertical, 2)
    }

    private var actionsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Manage Driver")
                .font(.headline)

            let canInstall = appState.driverStatus?.canRunInstall ?? false
            let canUninstall = appState.driverStatus?.canRunUninstall ?? false

            HStack(spacing: 10) {
                Button("Install / Update SwiftEpson Queue") {
                    showInstallConfirm = true
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canInstall || appState.isRunningAction)

                Button("Uninstall SwiftEpson Queue", role: .destructive) {
                    showUninstallConfirm = true
                }
                .disabled(!canUninstall || appState.isRunningAction)
            }

            if appState.driverStatus != nil && !canInstall {
                Text("install.sh was not found in the app bundle or workspace. Run from the project repository or use the terminal command below.")
                    .font(.caption)
                    .foregroundStyle(Color(nsColor: .systemOrange))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Terminal install command")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(UtilityColors.secondaryLabel)
                HStack(spacing: 8) {
                    Text(appState.installCommandString)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .lineLimit(2)
                    Spacer()
                    Button(appState.didCopyInstallCommand ? "Copied" : "Copy Install Command") {
                        appState.copyInstallCommand()
                    }
                }
                .padding(10)
                .background(UtilityColors.controlBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(UtilityColors.separator, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private var outputSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Script Output")
                .font(.headline)
            ScrollView {
                Text(appState.installerError ?? appState.installerOutput ?? "")
                    .font(.caption.monospaced())
                    .foregroundStyle(appState.installerError != nil ? Color(nsColor: .systemRed) : UtilityColors.label)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(maxHeight: 160)
            .background(UtilityColors.controlBackground)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(UtilityColors.separator, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    private var profilesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Registered Printer Profiles")
                .font(.headline)

            ForEach(PrinterProfileRegistry.all, id: \.id) { profile in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(profile.displayName)
                            .font(.callout.weight(.semibold))
                        Spacer()
                        Text(profile.id)
                            .font(.caption.monospaced())
                            .foregroundStyle(UtilityColors.secondaryLabel)
                    }
                    let resList = profile.supportedResolutions.map { "\($0.x)x\($0.y)" }.joined(separator: ", ")
                    Text("Nozzles: \(profile.headGeometry.blackNozzles) K + \(profile.headGeometry.colorNozzlesPerChannel)x3 CMY at 1/\(profile.headGeometry.nozzlePitchDPI)\" pitch")
                        .font(.caption)
                        .foregroundStyle(UtilityColors.secondaryLabel)
                    Text("Resolutions: \(resList) dpi | Margins: \(String(format: "%.2f", profile.marginPoints)) pt | Commands: \(profile.ieee1284Commands.joined(separator: ", "))")
                        .font(.caption)
                        .foregroundStyle(UtilityColors.secondaryLabel)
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
    }
}
