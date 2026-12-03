import Foundation

/// Resolves relative paths like `data/AR02XX.BIF` case-insensitively, so lookups work on
/// case-sensitive volumes too. Directory listings are cached per resolver.
final class PathResolver: @unchecked Sendable {
    let root: URL
    private let lock = NSLock()
    private var listings: [String: [String: String]] = [:] // dir path → (uppercased name → actual name)

    init(root: URL) {
        self.root = root
    }

    /// The existing file or folder for `relative` (`/` or `\` separators), or nil.
    func resolve(_ relative: String) -> URL? {
        let components = relative.replacingOccurrences(of: "\\", with: "/").split(separator: "/").map(String.init)
        var url = root
        for component in components {
            if FileManager.default.fileExists(atPath: url.appendingPathComponent(component).path) {
                url.appendPathComponent(component)
            } else if let actual = listing(of: url)[component.uppercased()] {
                url.appendPathComponent(actual)
            } else {
                return nil
            }
        }
        return url
    }

    /// Regular files directly inside `relative`, or empty if it doesn't exist.
    func files(in relative: String) -> [URL] {
        guard let dir = resolve(relative) else { return [] }
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])) ?? []
        return contents.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
    }

    private func listing(of dir: URL) -> [String: String] {
        lock.lock()
        defer { lock.unlock() }
        if let cached = listings[dir.path] { return cached }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        let map = Dictionary(names.map { ($0.uppercased(), $0) }, uniquingKeysWith: { first, _ in first })
        listings[dir.path] = map
        return map
    }
}
