import Foundation
import CoreFoundation

// Only serialize configuration values; subscription parsing stays with mihomo.
// Single-quoted strings preserve regex backslashes, URLs, emoji and apostrophes.
public func yamlData(_ object: [String: Any], keyOrder: [String] = []) throws -> Data {
    func scalar(_ value: Any) throws -> String {
        if let string = value as? String {
            let reserved: Set<String> = ["true", "false", "yes", "no", "on", "off", "y", "n", "null"]
            if string.range(of: "^[A-Za-z_][A-Za-z0-9_.-]*$", options: .regularExpression) != nil,
               !reserved.contains(string.lowercased()) { return string }
            if string.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
                let data = try JSONSerialization.data(withJSONObject: string, options: [.fragmentsAllowed, .withoutEscapingSlashes])
                return String(decoding: data, as: UTF8.self)
            }
            return "'" + string.replacingOccurrences(of: "'", with: "''") + "'"
        }
        if let number = value as? NSNumber {
            guard number.doubleValue.isFinite else { throw MihomoGUIError("配置不支持非有限数字") }
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "true" : "false" }
            return number.stringValue
        }
        if value is NSNull { return "null" }
        if let array = value as? [Any], array.isEmpty { return "[]" }
        if let dictionary = value as? [String: Any], dictionary.isEmpty { return "{}" }
        throw MihomoGUIError("配置包含不支持的 YAML 值")
    }
    func isBlock(_ value: Any) -> Bool {
        if let dictionary = value as? [String: Any] { return !dictionary.isEmpty }
        if let array = value as? [Any] { return !array.isEmpty }
        return false
    }
    func lines(_ value: Any, indent: Int, order: [String] = []) throws -> [String] {
        let padding = String(repeating: " ", count: indent)
        if let dictionary = value as? [String: Any] {
            let ordered = order.filter { dictionary[$0] != nil } + dictionary.keys.filter { !order.contains($0) }.sorted()
            return try ordered.flatMap { key -> [String] in
                let value = dictionary[key]!
                let label = try scalar(key)
                if isBlock(value) { return [padding + label + ":"] + (try lines(value, indent: indent + 2)) }
                return [padding + label + ": " + (try scalar(value))]
            }
        }
        if let array = value as? [Any] {
            return try array.flatMap { item -> [String] in
                if isBlock(item) {
                    var nested = try lines(item, indent: indent + 2, order: ["name", "type"])
                    nested[0] = padding + "- " + nested[0].dropFirst(indent + 2)
                    return nested
                }
                return [padding + "- " + (try scalar(item))]
            }
        }
        return [padding + (try scalar(value))]
    }
    return Data((try lines(object, indent: 0, order: keyOrder).joined(separator: "\n") + "\n").utf8)
}

// Psych is the system YAML parser. Keep all I/O private and never echo YAML contents in errors.
public func parseConfiguration(_ text: String) throws -> [String: ConfigValue] {
    let maximum = 32 * 1024 * 1024
    let input = Data(text.utf8)
    guard input.count <= maximum else { throw MihomoGUIError("配置文件超过 32 MiB") }
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("MihomoGUI-yaml-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: directory) }
    let source = directory.appendingPathComponent("source.yaml")
    let output = directory.appendingPathComponent("result.json")
    try input.write(to: source)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: source.path)
    FileManager.default.createFile(atPath: output.path, contents: nil, attributes: [.posixPermissions: 0o600])
    let handle = try FileHandle(forWritingTo: output)
    defer { try? handle.close() }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
    process.arguments = ["-ryaml", "-rjson", "-e", #"""
    begin
      source = File.read(ARGV[0])
      stream = Psych.parse_stream(source)
      raise ArgumentError unless stream.children.length <= 1
      def inspect_node(node, depth=0)
        raise ArgumentError if depth > 64
        if node.is_a?(Psych::Nodes::Mapping)
          keys = node.children.each_slice(2).map { |key, _| raise ArgumentError unless key.is_a?(Psych::Nodes::Scalar); key.value }
          raise ArgumentError if keys.uniq.length != keys.length
        end
        (node.children || []).each { |child| inspect_node(child, depth+1) }
      end
      inspect_node(stream)
      value = YAML.safe_load(source, [], [], true)
      value = {} if value.nil? && source.strip.empty?
      raise ArgumentError unless value.is_a?(Hash)
      @nodes = 0
      @budget = 33554432
      def check_value(value, depth=0)
        @nodes += 1
        raise ArgumentError if depth > 64 || @nodes > 200000
        @budget -= 2
        raise ArgumentError if @budget < 0
        case value
        when Hash
          raise ArgumentError unless value.keys.all? { |key| key.is_a?(String) }
          value.each do |key, child|
            @budget -= JSON.generate(key).bytesize + 2
            check_value(child, depth+1)
          end
        when Array
          value.each { |child| check_value(child, depth+1) }
        when Float
          raise ArgumentError unless value.finite?
          @budget -= JSON.generate(value).bytesize
        else
          @budget -= JSON.generate(value).bytesize
        end
        raise ArgumentError if @budget < 0
      end
      check_value(value)
      encoded = JSON.generate(value)
      raise ArgumentError if encoded.bytesize > 33554432
      STDOUT.write(encoded)
    rescue Psych::SyntaxError => error
      STDOUT.write(JSON.generate({"error_line" => error.line, "error_column" => error.column}))
      exit 2
    rescue StandardError, SystemStackError
      exit 3
    end
    """#, source.path]
    process.standardOutput = handle; process.standardError = FileHandle.nullDevice
    try process.run()
    let deadline = ProcessDeadline(process: process, timeout: 15)
    defer { deadline.invalidate() }
    process.waitUntilExit()
    try deadline.check()
    if process.terminationStatus == 2,
       let error = try? JSONSerialization.jsonObject(with: Data(contentsOf: output)) as? [String: Int] {
        throw MihomoGUIError("YAML 语法错误：第 \(error["error_line"] ?? 1) 行，第 \(error["error_column"] ?? 1) 列")
    }
    guard process.terminationStatus == 0 else { throw MihomoGUIError("YAML 须为单个配置对象，不能含重复键、非文本键、循环引用或不支持的标签") }
    return try JSONDecoder().decode([String: ConfigValue].self, from: Data(contentsOf: output))
}
