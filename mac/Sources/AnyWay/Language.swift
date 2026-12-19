import Foundation

/// Load once on launch. Keep wire data, device names and user input out of lookups.
enum AppLanguage {
    static func resolve(_ choice: String?, system: String) -> String {
        if choice == "en" || choice == "zh" { return choice! }
        return system.lowercased().hasPrefix("zh") ? "zh" : "en"
    }

    static let code = resolve(UserDefaults.standard.string(forKey: "language"),
                              system: Locale.preferredLanguages.first ?? "en")
    static let locale = Locale(identifier: code == "zh" ? "zh_CN" : "en_US")

    static let english: [String: String] = {
        var file = Bundle.main.url(forResource: "Localizations", withExtension: "json")
        #if SWIFT_PACKAGE
        if file == nil { file = Bundle.module.url(forResource: "Localizations", withExtension: "json") }
        #endif
        guard let file, let data = try? Data(contentsOf: file),
              let values = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return values
    }()

    private static let token = try! NSRegularExpression(pattern: #"\{(\d+)\}|\[(\d+)\|([^|\]]+)\|([^\]]+)\]"#)

    static func text(_ key: String, _ arguments: [String], language: String) -> String {
        let format = language == "en" ? (english[key] ?? key) : key
        guard !arguments.isEmpty else { return format }
        let original = format as NSString
        let result = NSMutableString(string: format)
        for match in token.matches(in: format, range: NSRange(location: 0, length: original.length)).reversed() {
            let plural = match.range(at: 2).location != NSNotFound
            guard let index = Int(original.substring(with: match.range(at: plural ? 2 : 1))),
                  arguments.indices.contains(index) else { continue }
            let value = arguments[index]
            let replacement = plural ? original.substring(with: match.range(at: value == "1" ? 3 : 4)) : value
            result.replaceCharacters(in: match.range, with: replacement)
        }
        return result as String
    }
}

func L(_ key: String, _ values: String...) -> String {
    AppLanguage.text(key, values, language: AppLanguage.code)
}
