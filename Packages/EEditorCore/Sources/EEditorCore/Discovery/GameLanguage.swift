import Foundation

/// The language a game is played in: the game writes the player's choice to `Baldur.lua` in its
/// documents folder (next to `save/`) as `SetPrivateProfileString('Language','Text','de_DE')`.
public enum GameLanguage {
    public static let english = "en_US"

    /// The `Language`/`Text` setting in `<documents>/Baldur.lua`; nil when the file or the line is
    /// missing or the value isn't a language code (`xx_XX`). The last such line wins, as in game.
    public static func played(documentsFolder: URL) -> String? {
        guard let data = FileManager.default.contents(atPath: documentsFolder.appendingPathComponent("Baldur.lua").path)
        else { return nil }
        return played(lua: String(decoding: data, as: UTF8.self))
    }

    static func played(lua: String) -> String? {
        var language: String?
        for line in lua.split(whereSeparator: \.isNewline) {
            let code = line.trimmingCharacters(in: .whitespaces)
            guard code.hasPrefix("SetPrivateProfileString("),
                  let arguments = quotedArguments(code.dropFirst("SetPrivateProfileString(".count)),
                  arguments.count == 3,
                  arguments[0].caseInsensitiveCompare("Language") == .orderedSame,
                  arguments[1].caseInsensitiveCompare("Text") == .orderedSame,
                  isLanguageCode(arguments[2])
            else { continue }
            language = arguments[2]
        }
        return language
    }

    /// The language to read the game's text in: `preferred` (a setting) or `played`, whichever
    /// comes first and is installed; else English.
    public static func text(preferred: String?, played: String?, installed: [String]) -> String {
        [preferred, played].compactMap { $0 }.first(where: installed.contains) ?? english
    }

    /// The strings quoted with ' or " in `'a', "b", 'c')`, or nil if a quote isn't closed.
    private static func quotedArguments(_ text: Substring) -> [String]? {
        var arguments: [String] = []
        var rest = text[...]
        while let open = rest.firstIndex(where: { $0 == "'" || $0 == "\"" }) {
            guard rest[..<open].allSatisfy({ $0 == "," || $0 == " " || $0 == "\t" }) else { break }
            let quote = rest[open]
            let afterOpen = rest.index(after: open)
            guard let close = rest[afterOpen...].firstIndex(of: quote) else { return nil }
            arguments.append(String(rest[afterOpen ..< close]))
            rest = rest[rest.index(after: close)...]
        }
        return arguments
    }

    private static func isLanguageCode(_ text: String) -> Bool {
        let parts = text.split(separator: "_", omittingEmptySubsequences: false)
        return parts.count == 2 && parts[0].count == 2 && parts[1].count == 2
            && parts[0].allSatisfy { $0.isASCII && $0.isLowercase } && parts[1].allSatisfy { $0.isASCII && $0.isUppercase }
    }
}
