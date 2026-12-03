import Foundation

/// A portrait as found: BMPs are left to the platform to decode, BAMs (PST:EE) are decoded here.
public enum Portrait: Sendable, Equatable {
    case bitmap([UInt8])
    case image(RGBAImage)
}

/// Decoded PVRZ pages, shared by every BAM V2 frame that uses them.
final class PVRZPageCache: @unchecked Sendable {
    private let lock = NSLock()
    private var pages: [Int: RGBAImage] = [:]

    func page(_ number: Int, load: () throws -> RGBAImage?) rethrows -> RGBAImage? {
        lock.lock()
        if let cached = pages[number] { lock.unlock(); return cached }
        lock.unlock()
        // Decode outside the lock; a duplicate decode under contention is harmless.
        guard let image = try load() else { return nil }
        lock.lock()
        pages[number] = image
        lock.unlock()
        return image
    }
}

extension GameText {
    /// An item's inventory icon (ITM 0x3A): the first frame of cycle 0.
    public func itemIcon(_ ref: ResRef) throws -> RGBAImage? {
        try icon(ref)
    }

    /// A spell's icon (SPL 0x3A). If the resref as given doesn't exist, its last character is
    /// swapped for 'C' and then 'B', as the engine does for its icon variants.
    public func spellIcon(_ ref: ResRef) throws -> RGBAImage? {
        if let image = try icon(ref) { return image }
        let name = ref.name
        guard name.count > 1 else { return nil }
        for suffix in ["C", "B"] {
            if let image = try icon(ResRef(String(name.dropLast()) + suffix)) { return image }
        }
        return nil
    }

    /// First frame of cycle 0 of a BAM; nil if the resref is empty or the BAM doesn't exist.
    public func icon(_ ref: ResRef) throws -> RGBAImage? {
        guard !ref.isEmpty, let bytes = try resources.data(ref.name, .bam) else { return nil }
        return try BAM(bytes: bytes).image(cycle: 0) { try self.pvrzPage($0) }
    }

    /// A character portrait (CRE 0x34 small / 0x3C large): a BMP or BAM from the game data, or a
    /// custom BMP in `~/Documents/<Game>/portraits/`. Nil if it can't be found.
    public func portrait(_ ref: ResRef) throws -> Portrait? {
        guard !ref.isEmpty else { return nil }
        if let bmp = try resources.data(ref.name, .bmp) { return .bitmap(bmp) }
        if let bam = try resources.data(ref.name, .bam),
           let image = try BAM(bytes: bam).image(cycle: 0, page: { try self.pvrzPage($0) }) {
            return .image(image)
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        for folder in game.documentsFolderNames {
            let dir = home.appendingPathComponent("Documents/\(folder)/portraits", isDirectory: true)
            let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            if let match = files.first(where: { $0.lastPathComponent.uppercased() == "\(ref.name.uppercased()).BMP" }) {
                return .bitmap(Array(try Data(contentsOf: match)))
            }
        }
        return nil
    }

    /// `MOSnnnn.PVRZ`, decoded once.
    func pvrzPage(_ number: Int) throws -> RGBAImage? {
        try pageCache.page(number) {
            try resources.data(String(format: "MOS%04d", number), .pvrz).map { try PVRZ.decode($0) }
        }
    }
}
