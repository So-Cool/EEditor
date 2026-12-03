import Foundation

/// Where a resource was found.
public enum ResourceLocation: Equatable, Sendable {
    /// A loose file in `override/` or `lang/<language>/override/`.
    case overrideFile(URL)
    /// A file in a DLC's `override/` folder.
    case dlcOverride(dlc: String, path: String)
    /// A BIF entry, via `chitin.key` or a DLC's `mod.key`.
    case bif(key: String, bif: String, locator: UInt32)
}

/// Read-only access to a game install's resources, with the engine's layering.
///
/// Lookup order (first hit wins):
/// 1. `override/`
/// 2. `lang/<language>/override/`
/// 3. each DLC's `override/`
/// 4. each DLC's `mod.key` (BIF paths resolve inside the DLC first, then the install root)
/// 5. `chitin.key`
///
/// See `docs/format-notes.md`: this order is our understanding of the EE engine, not IESDP spec.
/// Opening reads only KEYs, directory listings and BIF entry tables; data is read on request.
public final class ResourceManager: Sendable {
    public let installRoot: URL
    public let language: String
    /// DLC names (e.g. `sod-dlc`), highest priority first.
    public var dlcNames: [String] { dlcs.map(\.name) }
    /// Non-fatal problems found while opening (an unreadable DLC); shown to the user, never hidden.
    public let problems: [String]

    private let overrideFiles: [ResourceKey: URL]
    private let dlcs: [DLC]
    private let base: KeyLayer
    private let twoDACache = TwoDACache()

    public init(installRoot: URL, language: String = "en_US") throws {
        let resolver = PathResolver(root: installRoot)
        guard let chitin = resolver.resolve("chitin.key") else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: installRoot.appendingPathComponent("chitin.key").path])
        }
        self.installRoot = installRoot
        self.language = language

        // Root override wins over the language override.
        var overrides: [ResourceKey: URL] = [:]
        for folder in ["override", "lang/\(language)/override"] {
            for url in resolver.files(in: folder) {
                guard let key = Self.resourceKey(fileName: url.lastPathComponent), overrides[key] == nil else { continue }
                overrides[key] = url
            }
        }
        overrideFiles = overrides

        var dlcs: [DLC] = []
        var problems: [String] = []
        let dlcURLs = resolver.files(in: "dlc").filter { $0.pathExtension.lowercased() == "zip" }
            + Self.subdirectories(of: resolver.resolve("dlc"))
        for url in dlcURLs.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            do {
                if let dlc = try DLC.open(url: url, installResolver: resolver) { dlcs.append(dlc) }
            } catch {
                problems.append("DLC \(url.lastPathComponent) could not be read: \(error)")
            }
        }
        self.dlcs = dlcs
        self.problems = problems

        base = try KeyLayer(name: "chitin.key", key: KEY(bytes: Array(Data(contentsOf: chitin)))) { bifPath in
            try resolver.resolve(bifPath).map { try FileSource(url: $0) }
        }
    }

    public func location(_ name: String, _ type: ResourceType) -> ResourceLocation? {
        let key = ResourceKey(name, type)
        if let url = overrideFiles[key] { return .overrideFile(url) }
        for dlc in dlcs {
            if let path = dlc.overrideMembers[key] { return .dlcOverride(dlc: dlc.name, path: path) }
            if let layer = dlc.keyLayer, let location = layer.location(key) { return location }
        }
        return base.location(key)
    }

    public func contains(_ name: String, _ type: ResourceType) -> Bool { location(name, type) != nil }

    /// Every resource name of `type` across all layers (uppercased, sorted, no duplicates).
    public func names(of type: ResourceType) -> [String] {
        var names = Set(overrideFiles.keys.filter { $0.type == type }.map(\.name))
        for dlc in dlcs {
            names.formUnion(dlc.overrideMembers.keys.filter { $0.type == type }.map(\.name))
            if let layer = dlc.keyLayer { names.formUnion(layer.names(of: type)) }
        }
        names.formUnion(base.names(of: type))
        return names.sorted()
    }

    /// The resource's bytes, or nil if it doesn't exist. Throws if it exists but can't be read
    /// (e.g. its BIF is missing or corrupt).
    public func data(_ name: String, _ type: ResourceType) throws -> [UInt8]? {
        let key = ResourceKey(name, type)
        if let url = overrideFiles[key] { return Array(try Data(contentsOf: url)) }
        for dlc in dlcs {
            if let path = dlc.overrideMembers[key] { return try dlc.container.data(path) }
            if let layer = dlc.keyLayer, let data = try layer.data(key) { return data }
        }
        return try base.data(key)
    }

    /// A 2DA table, parsed once (game data doesn't change while the app runs; views ask for the
    /// same tables on every redraw).
    public func twoDA(_ name: String) throws -> TwoDA? {
        try twoDACache.table(name.uppercased()) { try data(name, .twoDA).map { try TwoDA(bytes: $0) } }
    }

    public func item(_ name: String) throws -> ITM? {
        try data(name, .itm).map { try ITM(bytes: $0) }
    }

    public func spell(_ name: String) throws -> SPL? {
        try data(name, .spl).map { try SPL(bytes: $0) }
    }

    /// `dialog.tlk` (or `dialogf.tlk`) for the language: a DLC's copy first, then the base game's.
    public func tlk(female: Bool = false) throws -> TLK? {
        let path = "lang/\(language)/\(female ? "dialogf.tlk" : "dialog.tlk")"
        for dlc in dlcs {
            if let bytes = try dlc.container.data(path) { return try TLK(bytes: bytes) }
        }
        guard let url = PathResolver(root: installRoot).resolve(path) else { return nil }
        return try TLK(contentsOf: url)
    }

    // MARK: Helpers

    static func resourceKey(fileName: String) -> ResourceKey? {
        guard let dot = fileName.lastIndex(of: "."),
              let type = ResourceType(extension: String(fileName[fileName.index(after: dot)...]))
        else { return nil }
        return ResourceKey(String(fileName[..<dot]), type)
    }

    private static func subdirectories(of url: URL?) -> [URL] {
        guard let url else { return [] }
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return contents.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
    }
}

// MARK: - KEY layer

/// A KEY plus its BIFs. A BIF is opened on the first lookup into it (a game has up to 250, and
/// most lookups touch a few); one that can't be opened fails only the resources that live in it.
private struct KeyLayer: Sendable {
    enum Slot: Sendable {
        case opened(path: String, BIF)
        case failed(path: String, any Error)
    }

    let name: String
    let key: KEY
    private let bifs: LazyBIFs

    init(name: String, key: KEY, open: @escaping @Sendable (String) throws -> (any ByteSource)?) {
        self.name = name
        self.key = key
        bifs = LazyBIFs(paths: key.bifs.map(\.fileName), open: open)
    }

    func names(of type: ResourceType) -> [String] {
        key.resources.filter { $0.type == type }.map { $0.name.name.uppercased() }
    }

    func location(_ key: ResourceKey) -> ResourceLocation? {
        guard let resource = self.key.resource(key), bifs.paths.indices.contains(resource.locator.bifIndex) else { return nil }
        return .bif(key: name, bif: bifs.paths[resource.locator.bifIndex], locator: resource.locator.rawValue)
    }

    func data(_ key: ResourceKey) throws -> [UInt8]? {
        guard let resource = self.key.resource(key) else { return nil }
        let locator = resource.locator
        guard bifs.paths.indices.contains(locator.bifIndex) else {
            throw FormatError.missingEntry(format: name, entry: "BIF \(locator.bifIndex) for \(key)")
        }
        switch bifs.slot(locator.bifIndex) {
        case let .failed(_, error):
            throw error
        case let .opened(path, bif):
            let data = locator.isTileset ? try bif.data(tilesetIndex: locator.tilesetIndex)
                                         : try bif.data(fileIndex: locator.fileIndex)
            guard let data else { throw FormatError.missingEntry(format: path, entry: "\(key)") }
            return data
        }
    }
}

/// A KEY's BIFs, each opened once on first use.
private final class LazyBIFs: @unchecked Sendable {
    let paths: [String]
    private let open: @Sendable (String) throws -> (any ByteSource)?
    private let lock = NSLock()
    private var slots: [KeyLayer.Slot?]

    init(paths: [String], open: @escaping @Sendable (String) throws -> (any ByteSource)?) {
        self.paths = paths
        self.open = open
        slots = Array(repeating: nil, count: paths.count)
    }

    func slot(_ index: Int) -> KeyLayer.Slot {
        lock.lock()
        defer { lock.unlock() }
        if let slot = slots[index] { return slot }
        let path = paths[index]
        let slot: KeyLayer.Slot
        do {
            guard let source = try open(path) else {
                throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: path])
            }
            slot = .opened(path: path, try BIF(source: source))
        } catch {
            slot = .failed(path: path, error)
        }
        slots[index] = slot
        return slot
    }
}

// MARK: - DLC

private struct DLC: Sendable {
    enum Container: Sendable {
        case zip(StoredZip)
        case directory(PathResolver)

        func source(for path: String) throws -> (any ByteSource)? {
            switch self {
            case let .zip(zip): try zip.source(for: path)
            case let .directory(resolver): try resolver.resolve(path).map { try FileSource(url: $0) }
            }
        }

        func data(_ path: String) throws -> [UInt8]? {
            guard let source = try source(for: path) else { return nil }
            return try source.read(offset: 0, count: source.size)
        }

        func overridePaths() -> [String] {
            switch self {
            case let .zip(zip):
                return zip.paths(in: "override")
            case let .directory(resolver):
                return resolver.files(in: "override").map { "override/\($0.lastPathComponent)" }
            }
        }
    }

    let name: String
    let container: Container
    let overrideMembers: [ResourceKey: String]
    let keyLayer: KeyLayer?

    /// Opens a DLC zip or folder; nil if it has no `mod.key` (not a DLC).
    static func open(url: URL, installResolver: PathResolver) throws -> DLC? {
        let container: Container
        if url.pathExtension.lowercased() == "zip" {
            container = .zip(try StoredZip(source: FileSource(url: url)))
        } else {
            container = .directory(PathResolver(root: url))
        }
        guard let keyBytes = try container.data("mod.key") else { return nil }
        let name = url.deletingPathExtension().lastPathComponent

        var overrides: [ResourceKey: String] = [:]
        for path in container.overridePaths() {
            let fileName = String(path.split(separator: "/").last ?? "")
            guard let key = ResourceManager.resourceKey(fileName: fileName), overrides[key] == nil else { continue }
            overrides[key] = path
        }
        let layer = KeyLayer(name: "\(name)/mod.key", key: try KEY(bytes: keyBytes)) { bifPath in
            try container.source(for: bifPath) ?? installResolver.resolve(bifPath).map { try FileSource(url: $0) }
        }
        return DLC(name: name, container: container, overrideMembers: overrides, keyLayer: layer)
    }
}

/// Parsed 2DA tables by name, including the ones that don't exist. Errors aren't cached.
private final class TwoDACache: @unchecked Sendable {
    private let lock = NSLock()
    private var tables: [String: TwoDA?] = [:]

    func table(_ name: String, load: () throws -> TwoDA?) rethrows -> TwoDA? {
        lock.lock()
        if let cached = tables[name] { lock.unlock(); return cached }
        lock.unlock()
        // Parse outside the lock; a duplicate parse under contention is harmless.
        let table = try load()
        lock.lock()
        tables[name] = .some(table)
        lock.unlock()
        return table
    }
}
