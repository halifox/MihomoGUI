import SwiftUI

// Icon-only controls need a square label so thin symbols cannot collapse the button height.
func formActionIcon(_ symbol: String) -> some View {
    Image(systemName: symbol).font(.system(size: 12, weight: .medium))
        .frame(width: 14, height: 14)
}

func formRow<Content: View>(_ title: String, help: String = "", labelWidth: CGFloat = 200, @ViewBuilder content: () -> Content) -> some View {
    HStack(alignment: .center, spacing: 12) {
        FieldKeyLabel(title: title, key: title.replacingOccurrences(of: " *", with: ""), description: help)
            .frame(width: labelWidth, alignment: .leading)
        content().frame(maxWidth: .infinity, alignment: .leading)
    }.padding(.vertical, 3)
}

let editorSheetWidth: CGFloat = 760
let editorSheetHeight: CGFloat = 560
let editorLabelWidth: CGFloat = 180

private struct FormHelpDocumentKey: EnvironmentKey { static let defaultValue = "" }
extension EnvironmentValues {
    var formHelpDocument: String {
        get { self[FormHelpDocumentKey.self] }
        set { self[FormHelpDocumentKey.self] = newValue }
    }
}

func toolbarIcon(_ title: String, systemImage: String) -> some View {
    Image(systemName: systemImage)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityLabel(title)
        .help(title)
}

private struct ConfigurationSuggestionsKey: EnvironmentKey { static let defaultValue: [String: [String]] = [:] }
extension EnvironmentValues {
    var configurationSuggestions: [String: [String]] {
        get { self[ConfigurationSuggestionsKey.self] }
        set { self[ConfigurationSuggestionsKey.self] = newValue }
    }
}
