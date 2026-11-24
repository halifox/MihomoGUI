import SwiftUI
import AppKit
import MihomoGUICore

struct VisualValue: View {
    let field: EditorField
    @Binding var value: ConfigValue
    var compact = false
    @Environment(\.configurationSuggestions) private var suggestions
    var body: some View { input }
    private var displayedText: String {
        if field.kind == "choice", value.text.isEmpty,
           let defaultValue = field.defaultHint, (field.choices ?? []).contains(defaultValue) {
            return defaultValue
        }
        return value.text
    }
    private var text: Binding<String> {
        Binding(get: { displayedText }, set: {
            guard $0 != displayedText else { return }
            if field.kind == "integer", let integer = Int($0) { value = .integer(integer) }
            else if field.kind == "number", let number = Double($0) { value = .number(number) }
            else { value = .string($0) }
        })
    }
    private var input: AnyView {
        switch field.kind {
        case "boolean":
            return AnyView(Toggle(compact ? "" : value == .boolean(true) ? "开启" : "关闭", isOn: Binding(get: { value == .boolean(true) }, set: { value = .boolean($0) })))
        case "choice":
            return AnyView(Picker("", selection: text) {
                if field.defaultHint == nil || !(field.choices ?? []).contains(field.defaultHint ?? "") {
                    Text(field.required ? "请选择（Select）" : "空（Empty）").tag("")
                }
                if !value.text.isEmpty, !(field.choices ?? []).contains(value.text) { Text(optionLabel(value.text)).tag(value.text) }
                ForEach(field.choices ?? [], id: \.self) { Text(optionLabel($0)).tag($0) }
            }.labelsHidden())
        case "target", "provider", "rule-provider", "sub-rule":
            return AnyView(HStack {
                TextField(field.title, text: text).textFieldStyle(.roundedBorder)
                Menu {
                    ForEach(suggestions[field.kind] ?? [], id: \.self) { name in Button(name) { text.wrappedValue = name } }
                } label: { Image(systemName: "chevron.down") }
                    .menuStyle(.borderlessButton).fixedSize().help("从配置中选择，或直接输入原生名称")
            })
        case "network":
            return AnyView(Picker("", selection: text) {
                Text(optionLabel("tcp")).tag("tcp")
                Text(optionLabel("udp")).tag("udp")
                if !value.text.isEmpty, !["tcp", "udp"].contains(value.text) { Text(optionLabel(value.text)).tag(value.text) }
            }.labelsHidden())
        case "secret": return AnyView(SecretField(field.title, text: text))
        case "list": return AnyView(ValueList(field: field, value: $value, compact: compact))
        case "map": return AnyView(ValueMap(field: field, value: $value, compact: compact))
        case "object":
            if field.children == nil { return AnyView(GenericValueEditor(value: $value)) }
            return AnyView(VStack(alignment: .leading) {
                ForEach(field.children ?? []) { child in
                    VisualField(field: child, value: Binding(get: { typedPath(child.path, in: value.object) }, set: {
                        var object = value.object; setTypedPath(child.path, value: $0, in: &object); value = .object(object)
                    }), compact: compact)
                }
            })
        default: return AnyView(TextField(field.defaultHint ?? "", text: text).textFieldStyle(.roundedBorder))
        }
    }
}

// Shared by schema-defined credentials and subscription URLs; visibility belongs to this field.
struct SecretField: View {
    let title: String
    @Binding var text: String
    @StateObject private var revealed = ViewState(false)

    init(_ title: String, text: Binding<String>) {
        self.title = title
        _text = text
    }

    var body: some View {
        HStack {
            Group {
                if revealed.value { TextField(title, text: $text) }
                else { SecureField(title, text: $text) }
            }.textFieldStyle(.roundedBorder)
                .privacySensitive(!revealed.value)
            Button { revealed.value.toggle() } label: {
                Image(systemName: revealed.value ? "eye.slash" : "eye")
            }
            .buttonStyle(.borderless)
            .help(revealed.value ? "隐藏" + title : "显示" + title)
            .accessibilityLabel(revealed.value ? "隐藏" + title : "显示" + title)
        }
        .onDisappear { revealed.value = false }
    }
}
