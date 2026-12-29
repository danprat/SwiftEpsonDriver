import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
}

@main
struct SwiftEpsonUtilityApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var appState = AppState()

    var body: some Scene {
        Window("SwiftEpson Utility", id: "main") {
            MainContentView(appState: appState)
                .frame(minWidth: 760, minHeight: 520)
        }
        .defaultSize(width: 920, height: 640)

        MenuBarExtra("SwiftEpson", systemImage: "printer.filled.and.paper") {
            MenuBarView(appState: appState)
        }
        .menuBarExtraStyle(.window)
    }
}

struct MainContentView: View {
    @Bindable var appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationSplitView {
            List(AppSection.allCases, selection: $appState.selectedSection) { section in
                Label(section.title, systemImage: section.systemImage)
                    .tag(section)
            }
            .navigationSplitViewColumnWidth(min: 185, ideal: 205, max: 240)
            .listStyle(.sidebar)
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 6) {
                    Image(systemName: appState.isUSBConnected ? "cable.connector" : "cable.connector.slash")
                        .font(.caption)
                        .foregroundStyle(appState.isUSBConnected ? Color(nsColor: .systemGreen) : UtilityColors.secondaryLabel)
                        .accessibilityHidden(true)
                    Text(appState.isUSBConnected ? "USB Connected" : "USB Offline")
                        .font(.caption)
                        .foregroundStyle(UtilityColors.secondaryLabel)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        } detail: {
            VStack(spacing: 0) {
                if let message = appState.actionProgressMessage {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(UtilityColors.secondaryLabel)
                        Spacer()
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .background(UtilityColors.controlBackground)
                    Divider()
                }

                if let banner = appState.lastActionBanner {
                    ActionBannerView(banner: banner) {
                        if reduceMotion {
                            appState.lastActionBanner = nil
                        } else {
                            withAnimation(.easeOut(duration: 0.16)) {
                                appState.lastActionBanner = nil
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 14)
                }

                Group {
                    switch appState.selectedSection {
                    case .overview:
                        OverviewView(appState: appState)
                    case .quickPrint:
                        QuickPrintView(appState: appState)
                    case .maintenance:
                        MaintenanceView(appState: appState)
                    case .inspector:
                        InspectorView(appState: appState)
                    case .setup:
                        DriverSetupView(appState: appState)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .background(UtilityColors.windowBackground)
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Button {
                        Task { await appState.refreshStatus() }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .help("Refresh USB and CUPS queue status")
                    .disabled(appState.isRefreshing)
                }
            }
        }
        .onAppear {
            NSApplication.shared.setActivationPolicy(.regular)
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
    }
}
