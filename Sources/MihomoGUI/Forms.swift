import SwiftUI

// Icon-only controls need a square label so thin symbols cannot collapse the button height.
func formActionIcon(_ symbol: String) -> some View {
    Image(systemName: symbol).font(.system(size: 12, weight: .medium))
        .frame(width: 14, height: 14)
}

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
