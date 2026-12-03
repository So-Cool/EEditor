import Foundation
@testable import EEditorCore

/// Builders for tiny KEY, BIF and zip files, so archive code is tested without game data.
enum Synthetic {
    struct KEYResource {
        var name: String
        var type: ResourceType
        var bif: Int
        var file: Int = 0
        var tileset: Int = 0

        var locator: UInt32 { UInt32(bif) << 20 | UInt32(tileset) << 14 | UInt32(file) }
    }

    static func key(bifs: [String], resources: [KEYResource]) -> [UInt8] {
        let bifTable = KEY.headerSize
        let names = bifTable + bifs.count * KEY.bifEntrySize
        var nameBlob: [UInt8] = []
        var nameOffsets: [Int] = []
        for bif in bifs {
            nameOffsets.append(names + nameBlob.count)
            nameBlob += Array(bif.utf8) + [0]
        }
        let resourceTable = names + nameBlob.count

        var w = ByteWriter()
        w.bytes(Array("KEY V1  ".utf8))
        w.u32(UInt32(bifs.count))
        w.u32(UInt32(resources.count))
        w.u32(UInt32(bifTable))
        w.u32(UInt32(resourceTable))
        for (i, bif) in bifs.enumerated() {
            w.u32(0)
            w.u32(UInt32(nameOffsets[i]))
            w.u16(UInt16(bif.utf8.count + 1))
            w.u16(1)
        }
        w.bytes(nameBlob)
        for r in resources {
            w.resRef(ResRef(r.name))
            w.u16(r.type.rawValue)
            w.u32(r.locator)
        }
        return w.bytes
    }

    struct BIFFile {
        var index: Int
        var type: ResourceType
        var data: [UInt8]
    }

    struct BIFTileset {
        var index: Int
        var tileCount: Int
        var tileSize: Int
        var data: [UInt8]
    }

    static func bif(files: [BIFFile], tilesets: [BIFTileset] = [], signature: String = "BIFFV1  ") -> [UInt8] {
        let tablesStart = BIF.headerSize
        var dataOffset = tablesStart + files.count * BIF.fileEntrySize + tilesets.count * BIF.tilesetEntrySize
        var w = ByteWriter()
        w.bytes(Array(signature.utf8))
        w.u32(UInt32(files.count))
        w.u32(UInt32(tilesets.count))
        w.u32(UInt32(tablesStart))
        var blob: [UInt8] = []
        for f in files {
            w.u32(UInt32(f.index))
            w.u32(UInt32(dataOffset))
            w.u32(UInt32(f.data.count))
            w.u16(f.type.rawValue)
            w.u16(0)
            blob += f.data
            dataOffset += f.data.count
        }
        for t in tilesets {
            w.u32(UInt32(t.index) << 14)
            w.u32(UInt32(dataOffset))
            w.u32(UInt32(t.tileCount))
            w.u32(UInt32(t.tileSize))
            w.u16(ResourceType.tis.rawValue)
            w.u16(0)
            blob += t.data
            dataOffset += t.data.count
        }
        w.bytes(blob)
        return w.bytes
    }

    /// A zip with stored (or, for error tests, flagged-as-deflated) members.
    static func zip(_ members: [(path: String, data: [UInt8])], method: UInt16 = 0) -> [UInt8] {
        var w = ByteWriter()
        var central = ByteWriter()
        for m in members {
            let localOffset = w.count
            let name = Array(m.path.utf8)
            w.u32(0x0403_4B50)
            w.u16(20); w.u16(0); w.u16(method); w.u16(0); w.u16(0)
            w.u32(0) // CRC is not checked by the reader
            w.u32(UInt32(m.data.count)); w.u32(UInt32(m.data.count))
            w.u16(UInt16(name.count)); w.u16(0)
            w.bytes(name)
            w.bytes(m.data)

            central.u32(0x0201_4B50)
            central.u16(20); central.u16(20); central.u16(0); central.u16(method)
            central.u16(0); central.u16(0)
            central.u32(0)
            central.u32(UInt32(m.data.count)); central.u32(UInt32(m.data.count))
            central.u16(UInt16(name.count)); central.u16(0); central.u16(0)
            central.u16(0); central.u16(0); central.u32(0)
            central.u32(UInt32(localOffset))
            central.bytes(name)
        }
        let centralOffset = w.count
        w.bytes(central.bytes)
        w.u32(0x0605_4B50)
        w.u16(0); w.u16(0)
        w.u16(UInt16(members.count)); w.u16(UInt16(members.count))
        w.u32(UInt32(central.count))
        w.u32(UInt32(centralOffset))
        w.u16(0)
        return w.bytes
    }

    static func tempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("EEditorCoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func write(_ bytes: [UInt8], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(bytes).write(to: url)
    }
}
