import AppKit
import OriginLensCore
import SwiftUI

/// Visual language: calm neutral surfaces, category *families* share a hue, and risk is always shown with a
/// symbol and text in addition to color.
enum Theme {
    static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua]) != nil ? dark : light
        })
    }

    static func hsb(_ hue: Double, _ saturation: Double, _ brightness: Double) -> NSColor {
        NSColor(hue: hue / 360, saturation: saturation, brightness: brightness, alpha: 1)
    }

    /// Base hue per category family; members of a family vary slightly in lightness.
    static func color(for category: FileCategory) -> Color {
        let (hue, saturation, shift): (Double, Double, Double) = switch category {
        case .caches: (186, 0.55, 0)
        case .temporaryFiles: (186, 0.45, 0.06)
        case .logs: (170, 0.45, 0)
        case .crashReports: (170, 0.40, 0.07)
        case .browserData: (212, 0.55, 0)
        case .developerArtifacts: (258, 0.45, 0)
        case .buildOutputs: (258, 0.38, 0.07)
        case .packageManagerCaches: (272, 0.40, 0.04)
        case .downloads: (32, 0.62, 0)
        case .oldInstallers: (32, 0.52, 0.06)
        case .archives: (44, 0.55, 0.02)
        case .applications: (222, 0.25, 0)
        case .applicationSupport: (222, 0.20, 0.06)
        case .largeMedia: (338, 0.45, 0)
        case .documents: (350, 0.38, 0.05)
        case .userData: (330, 0.32, 0.03)
        case .virtualMachines: (20, 0.40, -0.04)
        case .duplicates: (52, 0.60, 0.02)
        case .systemData: (220, 0.06, 0)
        case .trash: (120, 0.10, 0)
        case .unknown: (220, 0.03, 0.04)
        }
        return dynamic(
            light: hsb(hue, saturation, 0.80 + shift),
            dark: hsb(hue, max(0, saturation - 0.05), 0.62 + shift)
        )
    }

    static func safetyColor(_ level: SafetyLevel) -> Color {
        switch level {
        case .safe: dynamic(light: hsb(142, 0.70, 0.55), dark: hsb(142, 0.55, 0.78))
        case .lowRisk: dynamic(light: hsb(170, 0.75, 0.50), dark: hsb(170, 0.55, 0.78))
        case .reviewRequired: dynamic(light: hsb(40, 0.90, 0.62), dark: hsb(40, 0.70, 0.90))
        case .unknown: dynamic(light: hsb(220, 0.08, 0.45), dark: hsb(220, 0.08, 0.72))
        case .highRisk: dynamic(light: hsb(18, 0.85, 0.72), dark: hsb(18, 0.65, 0.95))
        case .protected: dynamic(light: hsb(250, 0.45, 0.55), dark: hsb(250, 0.35, 0.85))
        }
    }

    static let cardBackground = dynamic(light: NSColor.white.withAlphaComponent(0.72), dark: NSColor.white.withAlphaComponent(0.06))
    static let cardStroke = dynamic(light: NSColor.black.withAlphaComponent(0.07), dark: NSColor.white.withAlphaComponent(0.09))
    static let canvasBackground = dynamic(light: hsb(220, 0.03, 0.965), dark: hsb(222, 0.12, 0.13))
}

struct CardModifier: ViewModifier {
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.cardStroke))
    }
}

extension View {
    func card(padding: CGFloat = 16) -> some View {
        modifier(CardModifier(padding: padding))
    }
}

/// Safety level as symbol + text + color (never color alone).
struct SafetyBadge: View {
    let level: SafetyLevel
    var compact = false

    var body: some View {
        Label {
            if !compact {
                Text(level.title)
                    .lineLimit(1)
            }
        } icon: {
            Image(systemName: level.symbolName)
                .symbolRenderingMode(.hierarchical)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(Theme.safetyColor(level))
        .padding(.horizontal, compact ? 5 : 8)
        .padding(.vertical, 3)
        .background(Theme.safetyColor(level).opacity(0.13), in: Capsule())
        .help(level.summary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(level.title)
        .accessibilityHint(level.summary)
    }
}

struct CategoryIcon: View {
    let category: FileCategory
    var size: CGFloat = 28

    var body: some View {
        Image(systemName: category.symbolName)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Theme.color(for: category).gradient, in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// The icon Finder shows for an application bundle.
struct ApplicationIcon: View {
    let url: URL
    var size: CGFloat = 24

    var body: some View {
        Image(nsImage: ApplicationIconCache.icon(for: url))
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// Icons are looked up once per bundle: the uninstaller's list redraws its rows often.
@MainActor
enum ApplicationIconCache {
    private static let cache = NSCache<NSString, NSImage>()

    static func icon(for url: URL) -> NSImage {
        let key = url.path as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        cache.setObject(image, forKey: key)
        return image
    }
}

struct StatTile: View {
    let title: String
    let value: String
    var detail: String?
    var symbolName: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if let symbolName {
                    Image(systemName: symbolName).foregroundStyle(.secondary)
                }
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.title2.weight(.semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct EmptyStateView: View {
    let title: String
    let message: String
    let symbolName: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbolName)
        } description: {
            Text(message)
        } actions: {
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }
        }
    }
}

/// Optional support prompt. Never blocking; wording avoids anything transactional.
struct SupportCard: View {
    @Environment(AppModel.self) private var model
    var dismissible = false

    var body: some View {
        if model.links.isAvailable(.support) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "heart.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(.pink.gradient)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(SupportCopy.message)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 12) {
                        Button {
                            model.links.open(.support)
                        } label: {
                            Label(SupportCopy.title, systemImage: "arrow.up.right.square")
                        }
                        .accessibilityIdentifier("supportDevelopmentButton")
                        Text(SupportCopy.footnote)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                if dismissible {
                    Button {
                        model.links.supportCardDismissed = true
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.borderless)
                    .help(String(localized: "Hide for now"))
                    .accessibilityLabel(String(localized: "Hide support message"))
                }
            }
            .card(padding: 14)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("supportCard")
        }
    }
}

struct BannerOverlay: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let banner = model.banners.current {
            Label(banner.message, systemImage: banner.symbolName)
                .font(.callout.weight(.medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.cardStroke))
                .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                .transition(.move(edge: .top).combined(with: .opacity))
                .padding(.top, 10)
                .accessibilityIdentifier("banner")
        }
    }
}

extension Text {
    func fixedSize() -> some View {
        fixedSize(horizontal: false, vertical: true)
    }
}

extension Date {
    var relativeDescription: String {
        formatted(.relative(presentation: .named))
    }
}

extension Int64 {
    var bytesText: String { ByteFormatting.string(self) }
}

/// Count phrases with correct singular and plural forms.
enum Plural {
    static func items(_ count: Int) -> String {
        count == 1 ? String(localized: "1 item") : String(localized: "\(count.formatted()) items")
    }

    static func files(_ count: Int) -> String {
        count == 1 ? String(localized: "1 file") : String(localized: "\(count.formatted()) files")
    }

    static func copies(_ count: Int) -> String {
        count == 1 ? String(localized: "1 copy") : String(localized: "\(count.formatted()) copies")
    }

    static func sources(_ count: Int) -> String {
        count == 1 ? String(localized: "1 independent source") : String(localized: "\(count) independent sources")
    }

    static func unreadable(_ count: Int) -> String {
        count == 1 ? String(localized: "1 item could not be read") : String(localized: "\(count.formatted()) items could not be read")
    }
}

/// A card whose header is the control that opens it.
///
/// SwiftUI's `DisclosureGroup` puts the hit target on a 16-point triangle; here the whole header row
/// toggles, which is easier to hit, reads as one button to VoiceOver, and is what the UI tests drive.
struct DisclosureCard<Content: View>: View {
    let title: String
    let symbolName: String
    @Binding var isExpanded: Bool
    var identifier: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                isExpanded.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: symbolName).foregroundStyle(.secondary)
                    Text(title).font(.headline)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(isExpanded ? String(localized: "Open") : String(localized: "Closed"))
            .accessibilityIdentifier(identifier ?? title)
            if isExpanded {
                content
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 12)
    }
}
