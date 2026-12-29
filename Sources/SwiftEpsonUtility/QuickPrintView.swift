import AppKit
import SwiftESCP2Core
import SwiftEpsonUSB
import SwiftUI
import UniformTypeIdentifiers

struct QuickPrintView: View {
    @Bindable var appState: AppState
    @State private var isDropTargeted = false

    private var hasQueue: Bool {
        appState.selectedQueue != nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Quick Print")
                        .font(.title2.weight(.semibold))
                    Text("Drop a PDF or image to print directly with paper presets, ink-saver mode, and color tuning.")
                        .font(.callout)
                        .foregroundStyle(UtilityColors.secondaryLabel)
                }

                Divider()

                dropZoneSection

                if let error = appState.quickPrintError {
                    ActionBannerView(
                        banner: ActionBanner(kind: .error, title: "Could not load file", detail: error),
                        onDismiss: { appState.quickPrintError = nil }
                    )
                }

                if let doc = appState.loadedDocument {
                    Divider()
                    presetsSection
                    Divider()
                    printSettingsSection(for: doc)
                    Divider()
                    colorTuningSection
                    Divider()
                    actionButtonsSection
                }
            }
            .padding(24)
        }
        .navigationTitle("Quick Print")
    }

    private var dropZoneSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if appState.isLoadingDocument {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Reading document and rendering preview...")
                        .font(.callout)
                        .foregroundStyle(UtilityColors.secondaryLabel)
                }
                .frame(maxWidth: .infinity, minHeight: 120)
                .background(UtilityColors.controlBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(UtilityColors.separator, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 8))
            } else if let doc = appState.loadedDocument {
                HStack(alignment: .top, spacing: 16) {
                    if let pngData = doc.thumbnailPNG, let nsImage = NSImage(data: pngData) {
                        Image(nsImage: nsImage)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 110, height: 140)
                            .background(Color.white)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .strokeBorder(UtilityColors.separator, lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .accessibilityLabel("Preview of \(doc.fileName)")
                    } else {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(UtilityColors.controlBackground)
                            .frame(width: 110, height: 140)
                            .overlay(
                                Image(systemName: doc.kind == .pdf ? "doc.fill" : "photo")
                                    .font(.title2)
                                    .foregroundStyle(UtilityColors.secondaryLabel)
                            )
                            .accessibilityHidden(true)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text(doc.fileName)
                            .font(.headline)
                            .lineLimit(2)
                        Text("\(doc.kind.rawValue) | \(doc.pageCount) page(s) | \(Int(doc.widthPoints.rounded())) x \(Int(doc.heightPoints.rounded())) pt")
                            .font(.callout)
                            .foregroundStyle(UtilityColors.secondaryLabel)

                        HStack(spacing: 10) {
                            Button("Replace File...") {
                                Task { await appState.openDocumentPicker() }
                            }
                            Button("Clear File") {
                                appState.clearLoadedDocument()
                            }
                        }
                        .padding(.top, 6)
                    }
                    Spacer()
                }
                .padding(14)
                .background(UtilityColors.controlBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(isDropTargeted ? Color.accentColor : UtilityColors.separator, lineWidth: isDropTargeted ? 2 : 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: handleDrop(providers:))
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "arrow.down.doc")
                        .font(.system(size: 30, weight: .regular))
                        .foregroundStyle(isDropTargeted ? Color.accentColor : UtilityColors.secondaryLabel)
                        .accessibilityHidden(true)
                    Text("Drop a PDF, PNG, JPEG, TIFF, or HEIC file here")
                        .font(.callout.weight(.medium))
                    Text("Supports F4 / Folio (215x330mm), A4, A5, 4 x 6 in (4R), Letter, and Legal.")
                        .font(.caption)
                        .foregroundStyle(UtilityColors.secondaryLabel)
                    Button("Choose PDF or Image...") {
                        Task { await appState.openDocumentPicker() }
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, minHeight: 160)
                .padding(20)
                .background(UtilityColors.controlBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(
                            isDropTargeted ? Color.accentColor : UtilityColors.separator,
                            style: StrokeStyle(lineWidth: isDropTargeted ? 2 : 1, dash: [6, 4])
                        )
                )
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: handleDrop(providers:))
            }
        }
    }

    private var presetsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Print Preset")
                .font(.headline)
            HStack(spacing: 8) {
                ForEach(QuickPrintPreset.allCases) { preset in
                    if appState.quickPrintPreset == preset {
                        Button(preset.rawValue) {
                            appState.applyPreset(preset)
                        }
                        .buttonStyle(.borderedProminent)
                    } else {
                        Button(preset.rawValue) {
                            appState.applyPreset(preset)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
    }

    private func printSettingsSection(for doc: LoadedDocumentInfo) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Page & Quality Settings")
                .font(.headline)

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                GridRow {
                    Text("Paper Size")
                        .foregroundStyle(UtilityColors.secondaryLabel)
                    Picker("Paper Size", selection: $appState.quickPrintPaper) {
                        ForEach(PaperChoice.allCases) { paper in
                            Text(paper.rawValue).tag(paper)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 200)
                }

                GridRow {
                    Text("Resolution")
                        .foregroundStyle(UtilityColors.secondaryLabel)
                    Picker("Resolution", selection: $appState.quickPrintDPI) {
                        Text("360 x 360 dpi").tag(360)
                        Text("720 x 720 dpi").tag(720)
                    }
                    .labelsHidden()
                    .frame(width: 200)
                }

                GridRow {
                    Text("Color Mode")
                        .foregroundStyle(UtilityColors.secondaryLabel)
                    Picker("Color Mode", selection: $appState.quickPrintColorMode) {
                        Text("RGB (CMYK)").tag(ColorMode.rgb)
                        Text("Grayscale (K Only)").tag(ColorMode.gray)
                    }
                    .labelsHidden()
                    .frame(width: 200)
                }

                GridRow {
                    Text("Quality")
                        .foregroundStyle(UtilityColors.secondaryLabel)
                    Picker("Quality", selection: $appState.quickPrintQuality) {
                        Text("Draft").tag(PrintQuality.draft)
                        Text("Normal").tag(PrintQuality.normal)
                        Text("High").tag(PrintQuality.high)
                    }
                    .labelsHidden()
                    .frame(width: 200)
                }

                GridRow {
                    Text("Media Type")
                        .foregroundStyle(UtilityColors.secondaryLabel)
                    Picker("Media Type", selection: $appState.quickPrintMediaType) {
                        Text("Plain Paper").tag(MediaType.plain)
                        Text("Matte Paper").tag(MediaType.matte)
                        Text("Glossy Photo Paper").tag(MediaType.glossy)
                    }
                    .labelsHidden()
                    .frame(width: 200)
                }

                GridRow {
                    Text("Copies")
                        .foregroundStyle(UtilityColors.secondaryLabel)
                    Stepper(value: $appState.quickPrintCopies, in: 1...20) {
                        Text("\(appState.quickPrintCopies)")
                            .font(.callout.monospacedDigit())
                    }
                    .frame(width: 140, alignment: .leading)
                }

                if doc.kind == .pdf && doc.pageCount > 1 {
                    GridRow {
                        Text("Pages")
                            .foregroundStyle(UtilityColors.secondaryLabel)
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle("Print custom page range", isOn: $appState.quickPrintUsePageRange)
                            if appState.quickPrintUsePageRange {
                                HStack(spacing: 8) {
                                    Text("From")
                                    Stepper("\(appState.quickPrintFromPage)", value: $appState.quickPrintFromPage, in: 1...doc.pageCount)
                                        .frame(width: 105)
                                    Text("To")
                                    Stepper("\(appState.quickPrintToPage)", value: $appState.quickPrintToPage, in: appState.quickPrintFromPage...doc.pageCount)
                                        .frame(width: 105)
                                }
                                .font(.callout.monospacedDigit())
                            }
                        }
                    }
                }

                GridRow {
                    Text("Scaling")
                        .foregroundStyle(UtilityColors.secondaryLabel)
                    Toggle("Scale to fit printable area", isOn: $appState.quickPrintScaleToFit)
                }
            }
            .font(.callout)
        }
    }

    private var colorTuningSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Color & Ink Tuning")
                    .font(.headline)
                Spacer()
                Button("Reset Tuning") {
                    appState.resetQuickPrintTuning()
                }
                .controlSize(.small)
            }

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                GridRow {
                    Text("Brightness")
                        .foregroundStyle(UtilityColors.secondaryLabel)
                    Slider(value: $appState.quickPrintBrightness, in: -0.25...0.25, step: 0.01)
                        .frame(maxWidth: 260)
                    Text(String(format: "%+.0f%%", appState.quickPrintBrightness * 100))
                        .font(.callout.monospacedDigit())
                        .frame(width: 56, alignment: .trailing)
                }

                GridRow {
                    Text("Contrast")
                        .foregroundStyle(UtilityColors.secondaryLabel)
                    Slider(value: $appState.quickPrintContrast, in: 0.75...1.35, step: 0.02)
                        .frame(maxWidth: 260)
                    Text(String(format: "%.0f%%", appState.quickPrintContrast * 100))
                        .font(.callout.monospacedDigit())
                        .frame(width: 56, alignment: .trailing)
                }

                GridRow {
                    Text("Ink Density")
                        .foregroundStyle(UtilityColors.secondaryLabel)
                    Slider(value: $appState.quickPrintInkDensity, in: 0.65...1.25, step: 0.02)
                        .frame(maxWidth: 260)
                    Text(String(format: "%.0f%%", appState.quickPrintInkDensity * 100))
                        .font(.callout.monospacedDigit())
                        .frame(width: 56, alignment: .trailing)
                }
            }
            .font(.callout)
        }
    }

    private var actionButtonsSection: some View {
        HStack(spacing: 12) {
            Button("Print Document") {
                Task { await appState.printLoadedDocument() }
            }
            .buttonStyle(.borderedProminent)
            .disabled(!hasQueue || appState.isRunningAction)

            Button("Export .prn & Inspect") {
                Task { await appState.exportLoadedDocumentPRN() }
            }
            .disabled(appState.isRunningAction)

            if let queue = appState.selectedQueue {
                Spacer()
                Text("Queue: \(queue.name)")
                    .font(.caption.monospaced())
                    .foregroundStyle(UtilityColors.secondaryLabel)
            }
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url: URL?
            if let data = item as? Data {
                url = URL(dataRepresentation: data, relativeTo: nil)
            } else if let nsURL = item as? URL {
                url = nsURL
            } else {
                url = nil
            }
            guard let resolved = url else { return }
            Task { @MainActor in
                await appState.loadDocument(url: resolved)
            }
        }
        return true
    }
}
