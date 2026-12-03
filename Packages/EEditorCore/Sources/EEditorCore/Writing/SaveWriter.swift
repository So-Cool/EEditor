import Darwin
import Foundation

/// Why a save couldn't be written. The original save is untouched in every case.
public enum SaveWriteError: Error, Equatable, LocalizedError {
    /// A folder with the copy's name appeared (never replaced).
    case nameTaken(String)
    /// A staged file didn't read back as written.
    case verificationFailed(file: String)
    /// A file-system call failed.
    case fileSystem(String)
    /// The save folder isn't there any more (moved or deleted since it was opened).
    case originalMissing(String)
    /// Writing the edits would drop part of this file (it couldn't be read, or members are missing).
    case wouldLoseData(String)

    public var errorDescription: String? {
        switch self {
        case let .nameTaken(name): String(localized: "A save named “\(name)” already exists.", bundle: .module)
        case let .verificationFailed(file): String(localized: "\(file) didn't read back correctly after writing.", bundle: .module)
        case let .fileSystem(message): message
        case let .originalMissing(name):
            String(localized: "The save “\(name)” is no longer where it was opened from (moved or deleted), so no copy could be made. Open it again from its new place.", bundle: .module)
        case let .wouldLoseData(file):
            String(localized: "\(file) in this save couldn't be read completely, so edits to containers and the save's own texts (biographies, names) can't be saved: the copy would lose part of it.", bundle: .module)
        }
    }
}

/// Saves edits as a new copy next to the original: `<slot>-<name> (edit N)`. EEditor never
/// overwrites a save, so there is deliberately no way to name the destination or write into an
/// existing folder. The copy is staged in a hidden sibling folder, verified byte-for-byte, then
/// renamed into place with `RENAME_EXCL`, which fails rather than replace anything. The original
/// folder is only read. See docs/format-notes.md ("Saving").
public enum SaveWriter {
    /// Writes the edited GAM (and SAV, if given) as a new copy of `save` and returns
    /// the new folder.
    public static func writeCopy(of save: SaveGame, gam: GAM, sav: SAV? = nil) throws -> URL {
        try writeCopy(of: save, gam: gam, sav: sav, beforeVerifying: nil)
    }

    /// The engine's own slots (auto, quick and chapter saves; the player's start at 27): a copy
    /// of one gets a regular slot of its own, so the engine's handling of those slots (rotating,
    /// replacing) never touches it.
    static let engineSlots = 0 ... 26

    /// The folder name the next copy of `folder` will get.
    public static func copyFolderName(for folder: URL) -> String {
        let (slot, name) = SaveGame.parseFolderName(folder.lastPathComponent)
        let base = baseName(name)
        let siblings = ((try? FileManager.default.contentsOfDirectory(atPath: folder.deletingLastPathComponent().path)) ?? [])
            .map(SaveGame.parseFolderName)
        let isEngineSlot = slot.map(engineSlots.contains) ?? false
        // As the file system compares names (macOS ignores case); absurd numbers are ignored. A
        // copy of an engine slot's save counts its base name's copies in every slot.
        let highest = siblings.compactMap { sibling -> Int? in
            guard isEngineSlot || sibling.slot == slot, let (siblingBase, number) = editNumber(sibling.name),
                  siblingBase.compare(base, options: .caseInsensitive) == .orderedSame, number < 1_000_000 else {
                return nil
            }
            return number
        }.max() ?? 0
        let copySlot = isEngineSlot
            ? max(siblings.compactMap(\.slot).filter { $0 < 999_999_999 }.max() ?? 0, engineSlots.upperBound) + 1
            : slot
        // Within the file system's 255 bytes: a long name loses characters from its end.
        var shortened = base
        func folderName() -> String {
            let copyName = "\(shortened) (edit \(highest + 1))"
            return copySlot.map { String(format: "%09d-%@", $0, copyName) } ?? copyName
        }
        while folderName().utf8.count > 255, !shortened.isEmpty { shortened.removeLast() }
        return folderName()
    }

    /// `beforeVerifying` lets tests tamper with the staged copy.
    static func writeCopy(of save: SaveGame, gam: GAM, sav: SAV?,
                          beforeVerifying: ((URL) throws -> Void)?) throws -> URL {
        let fm = FileManager.default
        let original = save.folder
        var isFolder: ObjCBool = false
        guard fm.fileExists(atPath: original.path, isDirectory: &isFolder), isFolder.boolValue else {
            throw SaveWriteError.originalMissing(original.lastPathComponent)
        }
        let parent = original.deletingLastPathComponent()
        let finalName = copyFolderName(for: original)
        let destination = parent.appendingPathComponent(finalName, isDirectory: true)
        guard !fm.fileExists(atPath: destination.path) else { throw SaveWriteError.nameTaken(finalName) }

        // The intended content of every file: the save as it was opened (not as it is on disk now;
        // see `SaveGame.files`), with edited files replaced.
        var contents = save.files
        // The names the save was read under (a case-sensitive volume may hold another spelling).
        let gamName = save.gamFileName
        contents[gamName] = try gam.serialize()
        var writtenSAV: String?
        if let sav {
            let savName = save.savURL?.lastPathComponent ?? "BALDUR.SAV"
            // A new SAV replaces the original's only when that one was read, and keeps every member
            // it had (edits replace or add members, never drop them): an unreadable or partial
            // BALDUR.SAV must not turn into a copy without the save's areas.
            if let original = contents[savName] {
                guard let originalSAV = try? SAV(bytes: original) else {
                    throw SaveWriteError.wouldLoseData(savName)
                }
                let kept = Set(sav.entries.map { $0.name.uppercased() })
                guard originalSAV.entries.allSatisfy({ kept.contains($0.name.uppercased()) }) else {
                    throw SaveWriteError.wouldLoseData(savName)
                }
            }
            contents[savName] = sav.serialize()
            writtenSAV = savName
        }

        // Stage on the same volume (the rename into place needs that) but outside the game's save
        // folder: the system's folder for items being replaced, which it cleans up itself, so an
        // interrupted save leaves nothing among the saves. Else a hidden sibling folder.
        let temporary = try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: parent, create: true)
        defer { if let temporary { try? fm.removeItem(at: temporary) } }
        let staging = (temporary ?? parent).appendingPathComponent(".EEditor-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        } catch {
            throw SaveWriteError.fileSystem(String(localized: "Couldn't create a folder next to the save: \(error.localizedDescription)", bundle: .module))
        }
        do {
            for (name, bytes) in contents {
                try Data(bytes).write(to: staging.appendingPathComponent(name))
            }
            try beforeVerifying?(staging)
            try verify(staging, contents: contents, gamName: gamName, savName: writtenSAV)
            // On disk before the copy appears under a save's name, so a power cut can't leave a
            // listed save with empty files.
            for name in contents.keys { try flush(staging.appendingPathComponent(name)) }
            try flush(staging, isFolder: true)
            try publish(staging, as: destination)
            try? flush(parent)
        } catch {
            try? fm.removeItem(at: staging)
            if error is SaveWriteError { throw error }
            throw SaveWriteError.fileSystem(error.localizedDescription)
        }
        return destination
    }

    /// Every staged file reads back exactly as intended, and the GAM parses back to something that
    /// writes the same bytes again. (Not compared with the model itself: after an edit that
    /// changes sizes, the model still holds the old section offsets that writing recomputes.)
    /// The SAV is checked member by member only when EEditor wrote it: one copied unchanged is the
    /// original's bytes (compared above), damaged members and all.
    private static func verify(_ staging: URL, contents: [String: [UInt8]], gamName: String, savName: String?) throws {
        let staged = try FileManager.default.contentsOfDirectory(atPath: staging.path)
        guard Set(staged) == Set(contents.keys) else {
            let odd = Set(staged).symmetricDifference(contents.keys).sorted().first ?? "?"
            throw SaveWriteError.verificationFailed(file: odd)
        }
        for (name, bytes) in contents {
            guard Array(try Data(contentsOf: staging.appendingPathComponent(name))) == bytes else {
                throw SaveWriteError.verificationFailed(file: name)
            }
        }
        guard let reparsed = try? GAM(bytes: contents[gamName]!), (try? reparsed.serialize()) == contents[gamName] else {
            throw SaveWriteError.verificationFailed(file: gamName)
        }
        if let savName {
            // Every member decompresses, and the archive writes back the same bytes.
            guard let sav = try? SAV(bytes: contents[savName]!), sav.serialize() == contents[savName],
                  sav.entries.allSatisfy({ (try? $0.data()) != nil }) else {
                throw SaveWriteError.verificationFailed(file: savName)
            }
        }
    }

    /// Forces a file's or folder's data to permanent storage (`F_FULLFSYNC`; plain `fsync` only
    /// reaches the drive's cache).
    /// Some network volumes don't flush folders (`ENOTSUP`, `EINVAL`); that isn't an error.
    private static func flush(_ url: URL, isFolder: Bool = false) throws {
        let fd = open(url.path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { throw SaveWriteError.fileSystem(String(cString: strerror(errno))) }
        defer { close(fd) }
        if fcntl(fd, F_FULLFSYNC) != 0, fsync(fd) != 0 {
            if isFolder, errno == ENOTSUP || errno == EINVAL { return }
            throw SaveWriteError.fileSystem(String(cString: strerror(errno)))
        }
    }

    /// Atomic rename that fails if the destination exists.
    private static func publish(_ staging: URL, as destination: URL) throws {
        guard renamex_np(staging.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            if errno == EEXIST { throw SaveWriteError.nameTaken(destination.lastPathComponent) }
            throw SaveWriteError.fileSystem(String(cString: strerror(errno)))
        }
    }

    /// "My Save (edit 2)" → ("My Save", 2).
    static func editNumber(_ name: String) -> (base: String, number: Int)? {
        guard name.hasSuffix(")"), let open = name.range(of: " (edit ", options: .backwards) else { return nil }
        let digits = name[open.upperBound ..< name.index(before: name.endIndex)]
        guard !digits.isEmpty, digits.allSatisfy(\.isASCIIDigit), let number = Int(digits) else { return nil }
        return (String(name[..<open.lowerBound]), number)
    }

    /// The name without an "(edit N)" suffix.
    static func baseName(_ name: String) -> String {
        editNumber(name)?.base ?? name
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
