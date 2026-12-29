import AppKit
import SwiftESCP2Core
import SwiftUI

enum UtilityColors {
    static let windowBackground = Color(nsColor: .windowBackgroundColor)
    static let controlBackground = Color(nsColor: .controlBackgroundColor)
    static let separator = Color(nsColor: .separatorColor)
    static let label = Color(nsColor: .labelColor)
    static let secondaryLabel = Color(nsColor: .secondaryLabelColor)

    /// Functional CMYK channel colors used only for C/M/Y/K indicators and inspector bars.
    static func cmyk(_ plane: ESCP2ColorPlane) -> Color {
        switch plane {
        case .cyan:
            return Color(red: 0.0, green: 0.624, blue: 0.890) // #009FE3
        case .magenta:
            return Color(red: 0.902, green: 0.0, blue: 0.494) // #E6007E
        case .yellow:
            return Color(nsColor: NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.darkAqua, .vibrantDark]) != nil
                if isDark {
                    return NSColor(red: 1.0, green: 0.816, blue: 0.157, alpha: 1.0) // #FFD028
                } else {
                    return NSColor(red: 0.784, green: 0.608, blue: 0.0, alpha: 1.0) // #C89B00
                }
            })
        case .black:
            return Color(nsColor: .labelColor)
        }
    }

    static func severityColor(_ kind: ActionBanner.Kind) -> Color {
        switch kind {
        case .success:
            return Color(nsColor: .systemGreen)
        case .warning:
            return Color(nsColor: .systemOrange)
        case .error:
            return Color(nsColor: .systemRed)
        case .info:
            return Color(nsColor: .secondaryLabelColor)
        }
    }
}

struct ActionBanner: Equatable, Sendable {
    enum Kind: Sendable {
        case info
        case success
        case warning
        case error
    }

    let kind: Kind
    let title: String
    let detail: String?

    var symbolName: String {
        switch kind {
        case .info: return "info.circle.fill"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }
}

struct ActionBannerView: View {
    let banner: ActionBanner
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: banner.symbolName)
                .foregroundStyle(UtilityColors.severityColor(banner.kind))
                .font(.body)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(banner.title)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(UtilityColors.label)
                if let detail = banner.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(UtilityColors.secondaryLabel)
                        .textSelection(.enabled)
                }
            }

            Spacer(minLength: 8)

            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(UtilityColors.secondaryLabel)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss message")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(UtilityColors.controlBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(UtilityColors.separator, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

struct StatusPill: View {
    let symbolName: String
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbolName)
                .font(.caption.weight(.semibold))
                .accessibilityHidden(true)
            Text(text)
                .font(.caption.weight(.semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(color.opacity(0.12))
        .clipShape(Capsule())
    }
}
