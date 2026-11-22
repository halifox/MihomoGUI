import SwiftUI
import AppKit
import MihomoGUICore

struct FieldKeyLabel: View {
    let title: String
    let key: String
    var description = ""
    var hint = ""
    var kind = ""
    var unavailableReason: String?
    var helpDocument: String?
    var translate = true
    @StateObject private var platformPresented = ViewState(false)
    @Environment(\.formHelpDocument) private var context
    var displayTitle: String {
        guard translate else { return title }
        let required = title.hasSuffix(" *")
        let plainTitle = required ? String(title.dropLast(2)) : title
        let translated = configFieldTitle(key, document: context.isEmpty ? "general.md" : context)
        let base = (translated == key && plainTitle != key && !plainTitle.isEmpty) ? plainTitle : translated
        return base + (required ? " *" : "")
    }
    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(displayTitle).textSelection(.enabled)
                if !displayTitle.hasPrefix(key) {
                    Text(key)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .accessibilityLabel("原生字段 " + key)
                }
            }
            .help(key)
            FieldHelpButton(key: key, description: description, hint: hint, kind: kind)
                .environment(\.formHelpDocument, helpDocument ?? context)
            if let reason = unavailableReason {
                Button { platformPresented.value.toggle() } label: {
                    Image(systemName: "exclamationmark.circle").font(.system(size: 12)).foregroundStyle(.orange)
                }
                .buttonStyle(.borderless).help("查看平台说明").accessibilityLabel(key + " 平台说明")
                .popover(isPresented: platformPresented.binding, arrowEdge: .top) {
                    Text(reason).fixedSize(horizontal: false, vertical: true)
                        .padding(14).frame(width: 280, alignment: .leading)
                }
            }
            Spacer(minLength: 0)
        }
    }
}
