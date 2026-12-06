import AppKit
import OriginLensCore
import SwiftUI

struct AboutView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
                .accessibilityHidden(true)
            Text(model.environment.configuration.productName)
                .font(.largeTitle.weight(.semibold))
            Text(model.environment.configuration.versionDescription)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("aboutVersion")
            if !model.environment.configuration.placeholderLinks.isEmpty {
                Label(String(localized: "This build still uses placeholder links (example.com). Configure the ORIGINLENS_* build settings before distributing it."), systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(String(localized: "Understand your Mac before you delete anything."))
                .font(.title3)
            Text(String(localized: "Free to use, with no account, no ads and no locked features."))
                .font(.callout)
                .foregroundStyle(.secondary)
            PrivacySummaryView()
                .card()
            HStack(spacing: 12) {
                ForEach([LinkController.Destination.website, .privacy, .releaseNotes, .contact].filter(model.links.isAvailable)) { destination in
                    Button {
                        model.links.open(destination)
                    } label: {
                        Label(destination.title, systemImage: destination.symbolName)
                    }
                    .accessibilityIdentifier("aboutLink.\(destination.rawValue)")
                }
            }
            SupportCard()
            if model.environment.options.isUITestMode {
                Text(model.links.lastOpenedURL?.absoluteString ?? "none")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .accessibilityIdentifier("aboutLastOpenedURL")
            }
        }
        .padding(28)
        .frame(width: 540)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("aboutWindow")
    }
}
