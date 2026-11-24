import SwiftUI
import AppKit
import MihomoGUICore

struct VisualField: View {
    let field: EditorField
    @Binding var value: ConfigValue?
    var labelWidth: CGFloat = 200
    var inputEnabled = true
    private var displayedValue: ConfigValue {
        value ?? field.initialValue ?? (field.kind == "boolean" || field.kind == "list" || field.kind == "map" || field.kind == "object" ? emptyValue(field) : .string(""))
    }
    var inputValue: Binding<ConfigValue> {
        Binding(get: { displayedValue }, set: {
            guard $0 != displayedValue else { return }
            value = $0
        })
    }
    var body: some View {
        HStack(alignment: field.kind == "list" || field.kind == "map" || field.kind == "object" ? .top : .center, spacing: 12) {
            FieldKeyLabel(title: field.title + (field.required ? " *" : ""), key: field.path,
                          description: field.description, hint: field.hint, kind: field.kind, unavailableReason: field.unavailableReason, helpDocument: field.document)
                .frame(width: labelWidth, alignment: .leading)
            VisualValue(field: field, value: inputValue).disabled(!inputEnabled)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
        .controlSize(.regular)
    }
}
