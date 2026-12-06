import OriginLensCore
import OriginLensKnowledge
import SwiftUI

/// Asks before anything leaves this Mac.
///
/// The search is always user-initiated, the text is generic (no user name, no project names, no file
/// names), and it is shown — and can be edited — before the browser opens. Results are never used to
/// change a recommendation: they are for the person reading them.
struct CommunitySearchSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let request: CommunitySearchRequest
    @State private var query: String
    @State private var destination: CommunitySearchDestination

    init(request: CommunitySearchRequest) {
        self.request = request
        _query = State(initialValue: request.query)
        _destination = State(initialValue: request.destination)
    }

    private var current: CommunitySearchRequest {
        CommunitySearchRequest(
            originalPath: request.originalPath,
            genericPattern: request.genericPattern,
            query: query,
            redactions: request.redactions,
            destination: destination
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(String(localized: "Search community sources"), systemImage: "magnifyingglass")
                .font(.headline)

            Text(request.explanation)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                Text(String(localized: "What will be sent")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                TextField(String(localized: "Search text"), text: $query, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...3)
                    .accessibilityIdentifier("communitySearchQuery")
                Text(String(localized: "You can edit this text. Nothing is sent until you choose Open in Browser."))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(String(localized: "What was left out")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(request.redactionSummary, id: \.self) { line in
                    Label(line, systemImage: "eye.slash").font(.caption)
                }
                LabeledContent(String(localized: "Your path")) {
                    Text(request.originalPath)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                LabeledContent(String(localized: "Generic form")) {
                    Text(request.genericPattern).font(.caption.monospaced())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("communitySearchRedactions")

            Picker(String(localized: "Where to search"), selection: $destination) {
                ForEach(CommunitySearchDestination.allCases) { option in
                    Label(option.title, systemImage: option.symbolName).tag(option)
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("communitySearchDestination")

            Text(String(localized: "Whatever you find there is information, not a decision: OriginLens never changes a recommendation because of a search result."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button(String(localized: "Cancel"), role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(String(localized: "Open in Browser")) {
                    if let url = current.url {
                        model.openExternal(url)
                    }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(current.url == nil)
                .accessibilityIdentifier("communitySearchOpen")
            }
        }
        .padding(20)
        .frame(width: 520)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("communitySearchSheet")
    }
}

extension CommunitySearchRequest: @retroactive Identifiable {
    public var id: String { genericPattern + query + destination.rawValue }
}
