import SwiftESCP2Core
import SwiftUI

struct InspectorView: View {
    @Bindable var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            toolbarHeader
            Divider()

            if let error = appState.inspectedError {
                ActionBannerView(
                    banner: ActionBanner(kind: .error, title: "Inspection failed", detail: error),
                    onDismiss: { appState.inspectedError = nil }
                )
                .padding(20)
            }

            if let report = appState.inspectedReport {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        verdictSection(report)
                        Divider()
                        planeStatsSection(report)
                        if !report.errors.isEmpty || !report.warnings.isEmpty {
                            Divider()
                            diagnosticsSection(report)
                        }
                        Divider()
                        commandStreamSection(report)
                    }
                    .padding(24)
                }
            } else {
                emptyState
            }
        }
        .navigationTitle("ESC/P2 Inspector")
    }

    private var toolbarHeader: some View {
        HStack(spacing: 10) {
            Button("Open .prn File...") {
                Task { await appState.openPRNFile() }
            }
            .buttonStyle(.borderedProminent)

            Button("Load Last Generated") {
                Task { await appState.loadLastGeneratedPRN() }
            }
            .disabled(appState.lastGeneratedPRN == nil)

            Spacer()

            if let source = appState.inspectedSourceName {
                Text(source)
                    .font(.caption.monospaced())
                    .foregroundStyle(UtilityColors.secondaryLabel)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(UtilityColors.controlBackground)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 36))
                .foregroundStyle(UtilityColors.secondaryLabel)
                .accessibilityHidden(true)
            Text("No ESC/P2 stream loaded")
                .font(.headline)
            Text("Open a .prn file, or run Dry-Run & Inspect / Export .prn from Maintenance to verify headers, CMYK dot counts, and command framing.")
                .font(.callout)
                .foregroundStyle(UtilityColors.secondaryLabel)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            HStack(spacing: 10) {
                Button("Open .prn File...") {
                    Task { await appState.openPRNFile() }
                }
                .buttonStyle(.borderedProminent)

                Button("Go to Maintenance") {
                    appState.selectedSection = .maintenance
                }
            }
            .padding(.top, 4)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private func verdictSection(_ report: InspectionReport) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                StatusPill(
                    symbolName: report.isValid ? "checkmark.seal.fill" : "xmark.seal.fill",
                    text: report.isValid ? "PASS" : "FAIL",
                    color: report.isValid ? Color(nsColor: .systemGreen) : Color(nsColor: .systemRed)
                )

                Text(report.isValid ? "Valid ESC/P2 stream" : "Stream contains validation errors")
                    .font(.headline)

                Spacer()

                Text(appState.formatBytes(report.totalBytes))
                    .font(.callout.monospaced())
                    .foregroundStyle(UtilityColors.secondaryLabel)
            }

            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
                GridRow {
                    Text("Total Bytes")
                        .foregroundStyle(UtilityColors.secondaryLabel)
                    Text("\(report.totalBytes)")
                        .font(.callout.monospaced())
                    Text("Pages (FF)")
                        .foregroundStyle(UtilityColors.secondaryLabel)
                    Text("\(report.pageCount)")
                        .font(.callout.monospaced())
                }
                GridRow {
                    Text("EJL 1284.4 Header")
                        .foregroundStyle(UtilityColors.secondaryLabel)
                    Text(report.hasEJLHeader ? "Present" : "Missing")
                    Text("ESC @ Reset")
                        .foregroundStyle(UtilityColors.secondaryLabel)
                    Text(report.hasReset ? "Present" : "Missing")
                }
                GridRow {
                    Text("Graphics Mode")
                        .foregroundStyle(UtilityColors.secondaryLabel)
                    Text(report.hasGraphicsMode ? "Present" : "None")
                    Text("Job End Reset")
                        .foregroundStyle(UtilityColors.secondaryLabel)
                    Text(report.hasJobEnd ? "Present" : "Missing")
                }
                GridRow {
                    Text("Resolution")
                        .foregroundStyle(UtilityColors.secondaryLabel)
                    if let dx = report.dpiX, let dy = report.dpiY {
                        Text("\(dx) x \(dy) dpi")
                            .font(.callout.monospaced())
                    } else {
                        Text("Not set")
                    }
                    Text("Color Mode")
                        .foregroundStyle(UtilityColors.secondaryLabel)
                    if let mono = report.isMonochromeMode {
                        Text(mono ? "Monochrome (K Only)" : "Color (CMYK)")
                    } else {
                        Text("Not set")
                    }
                }
                if !report.remoteCommands.isEmpty {
                    GridRow {
                        Text("Remote Commands")
                            .foregroundStyle(UtilityColors.secondaryLabel)
                        Text(report.remoteCommands.joined(separator: ", "))
                            .font(.callout.monospaced())
                            .gridCellColumns(3)
                    }
                }
            }
            .font(.callout)
        }
    }

    private func planeStatsSection(_ report: InspectionReport) -> some View {
        let maxDots = max(1, ESCP2ColorPlane.allCases.map { report.totalDots(for: $0) }.max() ?? 1)
        let orderedPlanes: [ESCP2ColorPlane] = [.cyan, .magenta, .yellow, .black]

        return VStack(alignment: .leading, spacing: 10) {
            Text("Ink Plane Breakdown")
                .font(.headline)

            ForEach(orderedPlanes, id: \.rawValue) { plane in
                let stat = report.planeStats[plane]
                let dots = stat?.dots ?? 0
                let ratio = Double(dots) / Double(maxDots)
                let compRatio: String = {
                    guard let s = stat, s.rawBytes > 0 else { return "0%" }
                    let pct = Int((Double(s.compressedBytes) / Double(s.rawBytes) * 100.0).rounded())
                    return "\(pct)%"
                }()

                HStack(spacing: 12) {
                    Text(plane.name)
                        .font(.callout.weight(.medium))
                        .frame(width: 68, alignment: .leading)

                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(UtilityColors.separator.opacity(0.35))
                            RoundedRectangle(cornerRadius: 4)
                                .fill(UtilityColors.cmyk(plane))
                                .frame(width: dots == 0 ? 0 : max(4, proxy.size.width * ratio))
                        }
                    }
                    .frame(height: 12)
                    .accessibilityLabel("\(plane.name) dots")
                    .accessibilityValue("\(dots)")

                    Text("\(dots.formatted()) dots")
                        .font(.caption.monospaced())
                        .frame(width: 112, alignment: .trailing)

                    Text("RLE \(compRatio)")
                        .font(.caption.monospaced())
                        .foregroundStyle(UtilityColors.secondaryLabel)
                        .frame(width: 68, alignment: .trailing)
                }
            }
        }
    }

    private func diagnosticsSection(_ report: InspectionReport) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Validation Messages")
                .font(.headline)

            ForEach(report.errors, id: \.self) { error in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "xmark.octagon.fill")
                        .foregroundStyle(Color(nsColor: .systemRed))
                        .accessibilityHidden(true)
                    Text(error)
                        .font(.callout)
                        .textSelection(.enabled)
                }
            }

            ForEach(report.warnings, id: \.self) { warning in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color(nsColor: .systemOrange))
                        .accessibilityHidden(true)
                    Text(warning)
                        .font(.callout)
                        .textSelection(.enabled)
                }
            }
        }
    }

    private func commandStreamSection(_ report: InspectionReport) -> some View {
        let filtered = appState.filteredCommands

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Command Stream (\(filtered.count) of \(report.commands.count))")
                    .font(.headline)
                Spacer()
                TextField("Filter commands...", text: $appState.commandSearchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
            }

            if filtered.isEmpty {
                Text("No commands match \"\(appState.commandSearchText)\".")
                    .font(.callout)
                    .foregroundStyle(UtilityColors.secondaryLabel)
                    .padding(.vertical, 8)
            } else {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(filtered.prefix(300).enumerated()), id: \.offset) { index, cmd in
                        HStack(spacing: 10) {
                            Text(String(format: "%4d", index + 1))
                                .font(.caption.monospaced())
                                .foregroundStyle(UtilityColors.secondaryLabel)
                                .frame(width: 38, alignment: .trailing)
                            Text(cmd)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                        }
                        .padding(.vertical, 1)
                    }
                    if filtered.count > 300 {
                        Text("Showing first 300 of \(filtered.count) matching commands. Refine the filter to narrow results.")
                            .font(.caption)
                            .foregroundStyle(UtilityColors.secondaryLabel)
                            .padding(.top, 6)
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
    }
}
