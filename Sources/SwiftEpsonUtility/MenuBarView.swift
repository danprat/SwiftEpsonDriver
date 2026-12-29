import AppKit
import SwiftESCP2Core
import SwiftEpsonUSB
import SwiftUI

struct MenuBarView: View {
    @Bindable var appState: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: appState.isUSBConnected ? "printer.filled.and.paper" : "cable.connector.slash")
                    .foregroundStyle(appState.isUSBConnected ? Color(nsColor: .systemGreen) : Color(nsColor: .systemOrange))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(appState.primaryUSBDevice?.displayName ?? "Epson L120 Series")
                        .font(.callout.weight(.semibold))
                    Text(appState.selectedQueue?.name ?? "No queue selected")
                        .font(.caption.monospaced())
                        .foregroundStyle(UtilityColors.secondaryLabel)
                }
                Spacer()
            }

            Text(appState.isUSBConnected ? "USB Connected" : "USB Offline")
                .font(.caption)
                .foregroundStyle(UtilityColors.secondaryLabel)

            if appState.antiClogStatus.isOverdue {
                Text("Anti-clog check due")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color(nsColor: .systemOrange))
            }

            Divider()

            if appState.selectedQueue?.state == .stopped {
                Button {
                    Task { await appState.resumeSelectedQueue() }
                } label: {
                    Label("Resume Queue", systemImage: "play.circle")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .disabled(appState.isRunningAction)
            }

            Button {
                Task { await appState.printAntiClogStrip() }
            } label: {
                Label("Print Anti-Clog Strip", systemImage: "line.3.horizontal")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .disabled(appState.selectedQueue == nil || appState.isRunningAction)

            Button {
                Task { await appState.runMaintenance(.nozzleCheck) }
            } label: {
                Label("Print Nozzle Check", systemImage: "doc.plaintext")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .disabled(appState.selectedQueue == nil || appState.isRunningAction)

            Button {
                Task { await appState.runMaintenance(.headCleaning(.all)) }
            } label: {
                Label("Run Head Cleaning (All)", systemImage: "drop")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .disabled(appState.selectedQueue == nil || appState.isRunningAction)

            Button {
                Task { await appState.refreshStatus() }
            } label: {
                Label("Refresh Status", systemImage: "arrow.clockwise")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .disabled(appState.isRefreshing)

            Divider()

            Button {
                openWindow(id: "main")
                NSApplication.shared.setActivationPolicy(.regular)
                NSApplication.shared.activate(ignoringOtherApps: true)
            } label: {
                Label("Open SwiftEpson Utility", systemImage: "macwindow")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Label("Quit SwiftEpson", systemImage: "power")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .frame(width: 260)
    }
}
