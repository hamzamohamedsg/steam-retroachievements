import Foundation
import Testing
@testable import RACore
#if os(Windows)
import WinSDK
#endif

// MARK: - Synthetic image and binary builders

private func fakePNG(_ tag: UInt8) -> Data {
    Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, tag])
}

private func fakeJPEG(_ tag: UInt8) -> Data {
    Data([0xFF, 0xD8, 0xFF, 0xE0, tag])
}

private extension Data {
    mutating func appendBE16(_ v: UInt16) {
        append(UInt8((v >> 8) & 0xFF))
        append(UInt8(v & 0xFF))
    }
    mutating func appendBE32(_ v: UInt32) {
        append(UInt8((v >> 24) & 0xFF))
        append(UInt8((v >> 16) & 0xFF))
        append(UInt8((v >> 8) & 0xFF))
        append(UInt8(v & 0xFF))
    }
    mutating func appendBE64(_ v: UInt64) {
        appendBE32(UInt32((v >> 32) & 0xFFFF_FFFF))
        appendBE32(UInt32(v & 0xFFFF_FFFF))
    }
    mutating func appendLE16(_ v: UInt16) {
        append(UInt8(v & 0xFF))
        append(UInt8((v >> 8) & 0xFF))
    }
    mutating func appendLE32(_ v: UInt32) {
        append(UInt8(v & 0xFF))
        append(UInt8((v >> 8) & 0xFF))
        append(UInt8((v >> 16) & 0xFF))
        append(UInt8((v >> 24) & 0xFF))
    }
}

/// Builds a valid big-endian XDBF ("SPA") database with XACH, English XSTR, and PNG images.
private func buildXDBF(_ items: [(id: UInt16, title: String, desc: String, unachieved: String, imageID: UInt32, image: Data?)],
                       language: UInt64 = 1) -> Data {
    // Build XSTR
    var xstrEntries = Data()
    var nextStrID: UInt16 = 1
    var stringIDs: [(label: UInt16, desc: UInt16, unach: UInt16)] = []
    var strCount: UInt16 = 0
    func addStr(_ s: String) -> UInt16 {
        let id = nextStrID
        nextStrID += 1
        strCount += 1
        let bytes = Data(s.utf8)
        xstrEntries.appendBE16(id)
        xstrEntries.appendBE16(UInt16(bytes.count))
        xstrEntries.append(bytes)
        return id
    }
    for item in items {
        let l = addStr(item.title)
        let d = addStr(item.desc)
        let u = addStr(item.unachieved)
        stringIDs.append((l, d, u))
    }
    var xstr = Data("XSTR".utf8)
    xstr.appendBE32(1)
    xstr.appendBE32(UInt32(xstrEntries.count + 2))
    xstr.appendBE16(strCount)
    xstr.append(xstrEntries)

    // Build XACH
    var xach = Data("XACH".utf8)
    xach.appendBE32(1)
    xach.appendBE32(UInt32(items.count * 0x24 + 2))
    xach.appendBE16(UInt16(items.count))
    for (idx, item) in items.enumerated() {
        xach.appendBE16(item.id)
        xach.appendBE16(stringIDs[idx].label)
        xach.appendBE16(stringIDs[idx].desc)
        xach.appendBE16(stringIDs[idx].unach)
        xach.appendBE32(item.imageID)
        xach.append(Data(count: 24)) // gamerscore + flags + reserved
    }

    // Collect entries: XACH (ns 1), XSTR (ns 3), PNGs (ns 2)
    struct Rec { var section: UInt16; var id: UInt64; var body: Data }
    var records = [
        Rec(section: 1, id: 0x5841_4348, body: xach),
        Rec(section: 3, id: language, body: xstr),
    ]
    for item in items {
        if let img = item.image {
            records.append(Rec(section: 2, id: UInt64(item.imageID), body: img))
        }
    }

    var content = Data()
    var table = Data()
    for rec in records {
        table.appendBE16(rec.section)
        table.appendBE64(rec.id)
        table.appendBE32(UInt32(content.count))
        table.appendBE32(UInt32(rec.body.count))
        content.append(rec.body)
    }

    var out = Data("XDBF".utf8)
    out.appendBE32(0x0001_0000)
    out.appendBE32(UInt32(records.count))
    out.appendBE32(UInt32(records.count))
    out.appendBE32(0) // free_count
    out.appendBE32(0) // free_used
    out.append(table)
    out.append(content)
    return out
}

/// Bit writer for LZX 16-bit little-endian word streams (MSB-first within each 16-bit word).
private struct LZXBitWriter {
    var words: [UInt16] = []
    var current: UInt16 = 0
    var bitsInCurrent: Int = 0

    mutating func writeBits(_ value: UInt32, count: Int) {
        guard count > 0 else { return }
        for i in stride(from: count - 1, through: 0, by: -1) {
            let bit = UInt16((value >> i) & 1)
            current = (current << 1) | bit
            bitsInCurrent += 1
            if bitsInCurrent == 16 {
                words.append(current)
                current = 0
                bitsInCurrent = 0
            }
        }
    }

    /// Writes canonical Huffman pretree + delta-encoded code lengths for a flat-length table.
    mutating func writeUniformLengths(total: Int, usedCount: Int, length: Int) {
        // Pretree of 20 4-bit lengths: give symbols `0` (len 0) and `val = (17 - length) % 17` and `17`/`18` codes.
        // Simpler: assign all 20 pretree symbols length 5? No, 20 symbols with 5 bits would be under-subscribed.
        // Valid complete prefix code for 4 symbols (0, delta, 17, 18): lengths 2, 2, 2, 2!
        let delta = (17 - length) % 17
        var pre = [UInt32](repeating: 0, count: 20)
        // Use 4 distinct symbols for complete code (2 bits each).
        // Pick symbols: 0, delta (if delta == 0 pick 1), 17, 18.
        let sA = 0
        let sB = delta == 0 ? 1 : delta
        let sC = 17
        let sD = 18
        pre[sA] = 2; pre[sB] = 2; pre[sC] = 2; pre[sD] = 2
        for p in pre { writeBits(p, count: 4) }
        // Canonical codes in symbol order: sA -> 00, sB -> 01, sC -> 10, sD -> 11
        let codeMap: [Int: UInt32] = [sA: 0, sB: 1, sC: 2, sD: 3]
        for _ in 0..<usedCount {
            writeBits(codeMap[delta]!, count: 2)
        }
        var zeros = total - usedCount
        while zeros >= 20 {
            let run = min(zeros, 51)
            writeBits(codeMap[18]!, count: 2)
            writeBits(UInt32(run - 20), count: 5)
            zeros -= run
        }
        while zeros >= 4 {
            let run = min(zeros, 19)
            writeBits(codeMap[17]!, count: 2)
            writeBits(UInt32(run - 4), count: 4)
            zeros -= run
        }
        while zeros > 0 {
            writeBits(codeMap[0]!, count: 2)
            zeros -= 1
        }
    }

    mutating func writeCustomLengths(_ lengths: [Int]) {
        // Assign length 5 to 12 symbols and length 4 to 10? Simpler: we only ever need symbols 0..18.
        // Complete prefix code for 20 symbols: 12 symbols of length 4 + 8 symbols of length 5 -> 12/16 + 8/32 = 1.0!
        let pre = [Int](repeating: 4, count: 12) + [Int](repeating: 5, count: 8)
        for p in pre { writeBits(UInt32(p), count: 4) }
        // Canonical codes:
        // length 4: symbols 0..11 -> 0b0000 .. 0b1011 (0..11)
        // length 5: symbols 12..19 -> 0b11000 .. 0b11111 (24..31)
        func emitPre(_ sym: Int) {
            if sym < 12 { writeBits(UInt32(sym), count: 4) }
            else { writeBits(UInt32(24 + (sym - 12)), count: 5) }
        }
        for len in lengths {
            let delta = (17 - len) % 17
            emitPre(delta)
        }
    }

    mutating func alignForUncompressed() {
        // 1 to 16 bits of zero padding to reach next 16-bit boundary.
        let pad = 16 - bitsInCurrent
        writeBits(0, count: pad)
    }

    mutating func writeRawBytes(_ bytes: Data) {
        precondition(bitsInCurrent == 0)
        var i = 0
        while i + 1 < bytes.count {
            let w = UInt16(bytes[i]) | (UInt16(bytes[i + 1]) << 8)
            words.append(w)
            i += 2
        }
        if i < bytes.count {
            words.append(UInt16(bytes[i]))
        }
    }

    func finish() -> Data {
        var copy = self
        if copy.bitsInCurrent > 0 {
            copy.writeBits(0, count: 16 - copy.bitsInCurrent)
        }
        var out = Data(capacity: copy.words.count * 2)
        for w in copy.words { out.appendLE16(w) }
        return out
    }
}

/// Builds a synthetic LZX stream storing `payload` in one uncompressed block (supports arbitrary bytes).
private func lzxUncompressedStream(_ payload: Data, r0: UInt32 = 1, r1: UInt32 = 1, r2: UInt32 = 1) -> Data {
    var w = LZXBitWriter()
    w.writeBits(0, count: 1) // no E8 intel translation
    w.writeBits(3, count: 3) // uncompressed block
    let len = UInt32(payload.count)
    w.writeBits(len >> 8, count: 16)
    w.writeBits(len & 0xFF, count: 8)
    w.alignForUncompressed()
    var raw = Data()
    raw.appendLE32(r0)
    raw.appendLE32(r1)
    raw.appendLE32(r2)
    raw.append(payload)
    if payload.count & 1 == 1 { raw.append(0) }
    w.writeRawBytes(raw)
    return w.finish()
}

/// Builds a synthetic XEX2 file embedding `xdbf` as the resource named after `titleID`.
private func buildXEX2(titleID: UInt32 = 0x4D53_0AA4,
                       baseAddress: UInt32 = 0x8200_0000,
                       resourceOffset: UInt32 = 0x100,
                       xdbf: Data,
                       compression: UInt16 = 0, // 0=raw, 1=basic, 2=normal(LZX)
                       encryption: UInt16 = 0) -> Data {
    // Uncompressed image: prefix zeros + xdbf
    var image = Data(count: Int(resourceOffset))
    image.append(xdbf)

    let nameHex = String(titleID, radix: 16, uppercase: true)
    let resName = String(repeating: "0", count: max(0, 8 - nameHex.count)) + nameHex

    // Build optional header bodies:
    // 1. Resource info (0x000002FF): size(4) + name(8) + address(4) + size(4) = 20 bytes
    var resInfo = Data()
    resInfo.appendBE32(20)
    resInfo.append(Data(resName.utf8))
    resInfo.appendBE32(baseAddress + resourceOffset)
    resInfo.appendBE32(UInt32(xdbf.count))

    // 2. Execution info (0x00040006): 24 bytes, title_id at +0x0C
    var execInfo = Data(count: 24)
    execInfo[12] = UInt8((titleID >> 24) & 0xFF)
    execInfo[13] = UInt8((titleID >> 16) & 0xFF)
    execInfo[14] = UInt8((titleID >> 8) & 0xFF)
    execInfo[15] = UInt8(titleID & 0xFF)

    // 3. File format info (0x000003FF) + encoded basefile
    var fmtInfo = Data()
    var basefile = Data()
    switch compression {
    case 0: // raw
        fmtInfo.appendBE32(8)
        fmtInfo.appendBE16(encryption)
        fmtInfo.appendBE16(0)
        basefile = image
    case 1: // basic: split into 16-byte prefix + zero gap + xdbf + trailing zero gap
        let data1 = Data(count: 16)
        let zero1 = UInt32(Int(resourceOffset) - 16)
        let data2 = xdbf
        let zero2: UInt32 = 32
        fmtInfo.appendBE32(8 + 16)
        fmtInfo.appendBE16(encryption)
        fmtInfo.appendBE16(1)
        fmtInfo.appendBE32(UInt32(data1.count))
        fmtInfo.appendBE32(zero1)
        fmtInfo.appendBE32(UInt32(data2.count))
        fmtInfo.appendBE32(zero2)
        basefile.append(data1)
        basefile.append(data2)
    case 2: // normal (LZX)
        let lzxStream = lzxUncompressedStream(image)
        // Wrap in XEX2 de-blocking format: 24-byte next-block info (0 = last) + [u16 chunk_size + chunk]... + u16(0)
        var block = Data()
        block.appendBE32(0) // next block size = 0
        block.append(Data(count: 20)) // next block hash
        var offset = 0
        while offset < lzxStream.count {
            let chunkLen = min(0x4000, lzxStream.count - offset)
            block.appendBE16(UInt16(chunkLen))
            block.append(lzxStream[offset..<(offset + chunkLen)])
            offset += chunkLen
        }
        block.appendBE16(0) // end of chunks
        basefile = block

        fmtInfo.appendBE32(36)
        fmtInfo.appendBE16(encryption)
        fmtInfo.appendBE16(2)
        fmtInfo.appendBE32(0x8000) // window_size = 32 KB (windowBits = 15)
        fmtInfo.appendBE32(UInt32(block.count))
        fmtInfo.append(Data(count: 20)) // first block hash
    default:
        fatalError("unsupported test compression")
    }

    // Layout:
    // 0x00: xex2_header (24 bytes)
    // 0x18: 4 optional header entries (32 bytes) -> 0x38
    // 0x38: resInfo
    // ... : execInfo
    // ... : fmtInfo
    // ... : security_info (0x184 bytes)
    let optCount: UInt32 = 4
    let resOff = UInt32(24 + Int(optCount) * 8)
    let execOff = resOff + UInt32(resInfo.count)
    let fmtOff = execOff + UInt32(execInfo.count)
    let secOff = fmtOff + UInt32(fmtInfo.count)
    let secSize: UInt32 = 0x184
    let headerSize = secOff + secSize

    var sec = Data(count: Int(secSize))
    // sec.header_size at 0, sec.image_size at 4, sec.load_address at 0x110
    func putBE32(_ d: inout Data, _ at: Int, _ v: UInt32) {
        d[at] = UInt8((v >> 24) & 0xFF)
        d[at + 1] = UInt8((v >> 16) & 0xFF)
        d[at + 2] = UInt8((v >> 8) & 0xFF)
        d[at + 3] = UInt8(v & 0xFF)
    }
    putBE32(&sec, 0, secSize)
    putBE32(&sec, 4, UInt32(image.count))
    putBE32(&sec, 0x110, baseAddress)

    var out = Data("XEX2".utf8)
    out.appendBE32(1) // module_flags
    out.appendBE32(headerSize)
    out.appendBE32(0) // reserved
    out.appendBE32(secOff)
    out.appendBE32(optCount)
    // Optional header entries
    out.appendBE32(0x0000_02FF); out.appendBE32(resOff)
    out.appendBE32(0x0004_0006); out.appendBE32(execOff)
    out.appendBE32(0x0000_03FF); out.appendBE32(fmtOff)
    out.appendBE32(0x0001_0201); out.appendBE32(baseAddress) // direct value (low byte 0x01)
    out.append(resInfo)
    out.append(execInfo)
    out.append(fmtInfo)
    out.append(sec)
    out.append(basefile)
    return out
}

/// Builds a synthetic XDVDFS image (optionally at a non-zero partition offset as a sparse file).
private func writeXDVDFS(to url: URL, partitionOffset: UInt64 = 0, files: [(name: String, data: Data)]) throws {
    let fm = FileManager.default
    try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    fm.createFile(atPath: url.path, contents: nil)
    let fh = try FileHandle(forWritingTo: url)
    defer { try? fh.close() }

    // Sector 32: volume descriptor
    // Sector 33: root directory table (1 sector)
    // Sector 34+: files
    var nextSector: UInt32 = 34
    struct EntryMeta { var name: String; var sector: UInt32; var size: UInt32; var data: Data }
    var metas: [EntryMeta] = []
    for f in files {
        metas.append(EntryMeta(name: f.name, sector: nextSector, size: UInt32(f.data.count), data: f.data))
        let sectors = max(1, (UInt32(f.data.count) + 2047) / 2048)
        nextSector += sectors
    }

    // Build BST directory entries laid out sequentially, 4-byte aligned, linked as right-skewed or balanced tree.
    var offsets: [Int] = []
    var cursor = 0
    for m in metas {
        offsets.append(cursor)
        let entryLen = (14 + m.name.utf8.count + 3) & ~3
        cursor += entryLen
    }
    var dirTable = Data()
    for (idx, m) in metas.enumerated() {
        let left: UInt16 = 0
        let right: UInt16 = idx + 1 < metas.count ? UInt16(offsets[idx + 1] / 4) : 0
        dirTable.appendLE16(left)
        dirTable.appendLE16(right)
        dirTable.appendLE32(m.sector)
        dirTable.appendLE32(m.size)
        dirTable.append(0x20) // regular file
        dirTable.append(UInt8(m.name.utf8.count))
        dirTable.append(Data(m.name.utf8))
        while dirTable.count % 4 != 0 { dirTable.append(0xFF) }
    }

    var vol = Data(count: 2048)
    let magic = Data("MICROSOFT*XBOX*MEDIA".utf8)
    vol.replaceSubrange(0..<20, with: magic)
    vol.replaceSubrange(20..<24, with: withUnsafeBytes(of: UInt32(33).littleEndian) { Data($0) })
    vol.replaceSubrange(24..<28, with: withUnsafeBytes(of: UInt32(dirTable.count).littleEndian) { Data($0) })
    vol.replaceSubrange(0x7EC..<0x800, with: magic)

    try fh.seek(toOffset: partitionOffset + 32 * 2048)
    try fh.write(contentsOf: vol)
    try fh.seek(toOffset: partitionOffset + 33 * 2048)
    try fh.write(contentsOf: dirTable)
    for m in metas {
        try fh.seek(toOffset: partitionOffset + UInt64(m.sector) * 2048)
        try fh.write(contentsOf: m.data)
    }
}

/// Builds a synthetic PS3 TROPHY.TRP archive with XML and PNGs. As in a real one, TROPCONF.SFM has no names.
private func buildTRP(_ trophies: [(id: Int, name: String, detail: String, png: Data)]) -> Data {
    var xml = "<trophyconf><npcommid>NPWR99999_00</npcommid>"
    for t in trophies {
        xml += "<trophy id=\"\(String(format: "%03d", t.id))\" hidden=\"no\" ttype=\"B\"><name>\(t.name)</name><detail>\(t.detail)</detail></trophy>"
    }
    xml += "</trophyconf>"
    var files: [(String, Data)] = [("TROPCONF.SFM", Data(xml.replacingOccurrences(of: "<name>.*?</detail>", with: "", options: .regularExpression).utf8)), ("TROP.SFM", Data(xml.utf8))]
    for t in trophies {
        files.append((String(format: "TROP%03d.PNG", t.id), t.png))
    }
    let headerSize = 64
    let entrySize = 64
    var offset = headerSize + files.count * entrySize
    var header = Data(count: headerSize)
    func putBE(_ d: inout Data, _ pos: Int, _ v: UInt32) {
        d[pos] = UInt8((v >> 24) & 0xFF); d[pos + 1] = UInt8((v >> 16) & 0xFF)
        d[pos + 2] = UInt8((v >> 8) & 0xFF); d[pos + 3] = UInt8(v & 0xFF)
    }
    putBE(&header, 0, 0xDCA2_4D00)
    putBE(&header, 4, 1)
    putBE(&header, 16, UInt32(files.count))
    putBE(&header, 20, UInt32(entrySize))

    var table = Data()
    var body = Data()
    for (name, data) in files {
        var entry = Data(count: entrySize)
        let nameBytes = Data(name.utf8.prefix(32))
        entry.replaceSubrange(0..<nameBytes.count, with: nameBytes)
        entry.replaceSubrange(32..<40, with: withUnsafeBytes(of: UInt64(offset).bigEndian) { Data($0) })
        entry.replaceSubrange(40..<48, with: withUnsafeBytes(of: UInt64(data.count).bigEndian) { Data($0) })
        table.append(entry)
        body.append(data)
        offset += data.count
    }
    return header + table + body
}

private func writeFile(_ data: Data, _ root: URL, _ rel: String) throws {
    let url = root.appendingPathComponent(rel)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url)
}

private final class MockPicturesRA: RAProviding, @unchecked Sendable {
    let lists: [Int: [RAGameListEntry]]
    let progresses: [Int: RAGameProgress]
    let failWith: RAError?
    private let lock = NSLock()
    var requestedConsoles: [Int] = []

    init(lists: [Int: [RAGameListEntry]] = [:], progresses: [Int: RAGameProgress] = [:], failWith: RAError? = nil) {
        self.lists = lists; self.progresses = progresses; self.failWith = failWith
    }

    func gameList(consoleId: Int) async throws -> [RAGameListEntry] {
        lock.withLock { requestedConsoles.append(consoleId) }
        if let failWith { throw failWith }
        return lists[consoleId] ?? []
    }

    func gameProgress(gameId: Int) async throws -> RAGameProgress {
        if let failWith { throw failWith }
        guard let p = progresses[gameId] else { throw RAError.http(404) }
        return p
    }

    func recentlyPlayed(offset: Int) async throws -> [RARecentGame] { [] }
    func recentUnlocks(minutes: Int) async throws -> [RAUnlock] { [] }
}

private final class SlowTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    var currentConcurrent = 0
    var maxConcurrent = 0
    let respond: @Sendable (URL) async throws -> (Data, Int)

    init(_ respond: @escaping @Sendable (URL) async throws -> (Data, Int)) {
        self.respond = respond
    }

    func get(_ url: URL, headers: [String: String]) async throws -> (Data, Int) {
        lock.withLock {
            currentConcurrent += 1
            if currentConcurrent > maxConcurrent { maxConcurrent = currentConcurrent }
        }
        defer { lock.withLock { currentConcurrent -= 1 } }
        return try await respond(url)
    }
}

// MARK: - 1. LZX Tests (Verbatim, Aligned, Uncompressed, Corrupt)

@Suite struct RecompPicturesTests {

@Test func lzxDecodesVerbatimBlockWithLiteralsMatchesAndLengthTree() throws {
    // Build a verbatim block (windowBits = 15, mainElements = 256 + 8*30 = 496):
    // Emit "ABC" literals, then match offset 3 len 3 ("ABC"), then match R0 len 10 ("ABCABCABCA") using lengthTree!
    // Expected output: "ABCABCABCABCABCA" (16 bytes)
    var w = LZXBitWriter()
    w.writeBits(0, count: 1) // no E8
    w.writeBits(1, count: 3) // verbatim
    w.writeBits(0, count: 16)
    w.writeBits(16, count: 8) // block length = 16

    // Main tree: 256 literals + 240 match symbols.
    // Assign code length 3 (8 symbols -> complete!) to:
    //   'A'(65), 'B'(66), 'C'(67), 'D'(68), 'E'(69), 'F'(70)
    //   sym 256 + 4*8 + 1 = 289 (posSlot=4 -> base=4, extraBits=1; lengthHeader=1 -> len=3)
    //   sym 256 + 0*8 + 7 = 263 (posSlot=0 -> R0; lengthHeader=7 -> extended length)
    var mainLens = [Int](repeating: 0, count: 496)
    for s in [65, 66, 67, 68, 69, 70, 263, 289] { mainLens[s] = 3 }
    // Canonical 3-bit codes in symbol order:
    // 65:000, 66:001, 67:010, 68:011, 69:100, 70:101, 263:110, 289:111
    w.writeCustomLengths(Array(mainLens[0..<256]))
    w.writeCustomLengths(Array(mainLens[256..<496]))

    // Length tree (249 symbols): assign length 1 to symbols 0 and 1 (complete: 0->0, 1->1).
    // Extra len symbol 1 => total match len = 2 + 7 + 1 = 10!
    var lenLens = [Int](repeating: 0, count: 249)
    lenLens[0] = 1; lenLens[1] = 1
    w.writeCustomLengths(lenLens)

    // Emit 'A', 'B', 'C'
    w.writeBits(0b000, count: 3)
    w.writeBits(0b001, count: 3)
    w.writeBits(0b010, count: 3)
    // Emit sym 289 (posSlot=4, len=3): formattedOffset = base(4) + extraBit(1) = 5 -> matchOffset = 5 - 2 = 3!
    w.writeBits(0b111, count: 3)
    w.writeBits(1, count: 1)
    // Now R0 = 3, output so far = "ABCABC" (6 bytes).
    // Emit sym 263 (posSlot=0 -> R0=3, extended len) + lengthTree sym 1 (10 bytes) -> "ABCABCABCA"
    w.writeBits(0b110, count: 3)
    w.writeBits(1, count: 1)

    let decoded = try #require(XboxGame.LZX.decompress(w.finish(), windowBits: 15, outputSize: 16))
    #expect(String(decoding: decoded, as: UTF8.self) == "ABCABCABCABCABCA")
}

@Test func lzxDecodesAlignedBlock() throws {
    // Build an aligned block (type 2, windowBits = 15):
    // Emit 16 literal bytes "0123456789ABCDEF", then a match at offset 16 (posSlot=8: base=16, extraBits=3;
    // formattedOffset = 18 = 16 + 0<<3 + aligned(2) => matchOffset = 18 - 2 = 16) of length 4 -> "0123"!
    var w = LZXBitWriter()
    w.writeBits(0, count: 1) // no E8
    w.writeBits(2, count: 3) // aligned offset block
    w.writeBits(0, count: 16)
    w.writeBits(20, count: 8) // block length = 20

    // Aligned tree: 8 symbols, all length 3 (codes 0..7 = 000..111)
    for _ in 0..<8 { w.writeBits(3, count: 3) }

    // Main tree: 16 literals ('0'..'9', 'A'..'F') plus 1 match symbol -> 17 symbols!
    // Complete code: 15 symbols of length 4 + 2 symbols of length 5 = 15/16 + 2/32 = 1.0!
    // Match symbol: posSlot=8, lengthHeader=2 (len=4) => 256 + 8*8 + 2 = 322.
    let lits = Array("0123456789ABCDEF".utf8).map(Int.init)
    var mainLens = [Int](repeating: 0, count: 496)
    for (i, s) in lits.enumerated() { mainLens[s] = i < 15 ? 4 : 5 }
    mainLens[322] = 5
    w.writeCustomLengths(Array(mainLens[0..<256]))
    w.writeCustomLengths(Array(mainLens[256..<496]))

    // Length tree: unused (all zeros)
    w.writeCustomLengths([Int](repeating: 0, count: 249))

    // Canonical codes for lits (in sorted byte order: '0'(48)..'9'(57) then 'A'(65)..'F'(70)):
    // First 15 get 4-bit codes 0..14; 'F'(70) gets 5-bit 0b11110 (30); sym 322 gets 5-bit 0b11111 (31).
    for i in 0..<15 { w.writeBits(UInt32(i), count: 4) }
    w.writeBits(0b11110, count: 5) // 'F'
    // Emit sym 322 (posSlot=8 -> extraBits=3 -> verbatimBits = 0 bits, alignedBits = 3-bit code for 2 -> 0b010)
    w.writeBits(0b11111, count: 5)
    w.writeBits(0b010, count: 3)

    let decoded = try #require(XboxGame.LZX.decompress(w.finish(), windowBits: 15, outputSize: 20))
    #expect(String(decoding: decoded, as: UTF8.self) == "0123456789ABCDEF0123")
}

@Test func lzxDecodesUncompressedOddBlockFollowedByVerbatimReusingR0() throws {
    // Block 1: uncompressed odd length 5 ("HELLO"), setting R0 = 5, R1 = 1, R2 = 1.
    // Block 2: verbatim length 5, copying R0 (offset 5) len 5 -> "HELLO".
    // Total: "HELLOHELLO" (10 bytes).
    var w = LZXBitWriter()
    w.writeBits(0, count: 1) // no E8
    // Block 1: uncompressed, len 5
    w.writeBits(3, count: 3)
    w.writeBits(0, count: 16)
    w.writeBits(5, count: 8)
    w.alignForUncompressed()
    var raw = Data()
    raw.appendLE32(5); raw.appendLE32(1); raw.appendLE32(1)
    raw.append(Data("HELLO".utf8))
    raw.append(0) // odd-length pad byte
    w.writeRawBytes(raw)

    // Block 2: verbatim, len 5
    w.writeBits(1, count: 3)
    w.writeBits(0, count: 16)
    w.writeBits(5, count: 8)
    // Main tree: 2 symbols of length 1: sym 0 (unused literal) and sym 256 + 0*8 + 3 = 259 (R0, len 5).
    var mainLens = [Int](repeating: 0, count: 496)
    mainLens[0] = 1; mainLens[259] = 1
    w.writeCustomLengths(Array(mainLens[0..<256]))
    w.writeCustomLengths(Array(mainLens[256..<496]))
    w.writeCustomLengths([Int](repeating: 0, count: 249))
    w.writeBits(1, count: 1) // sym 259

    let decoded = try #require(XboxGame.LZX.decompress(w.finish(), windowBits: 15, outputSize: 10))
    #expect(String(decoding: decoded, as: UTF8.self) == "HELLOHELLO")
}

@Test func lzxRejectsInvalidAndTruncatedStreams() {
    #expect(XboxGame.LZX.decompress(Data(), windowBits: 15, outputSize: 10) == nil)
    #expect(XboxGame.LZX.decompress(Data([0, 0, 0, 0]), windowBits: 14, outputSize: 10) == nil) // windowBits < 15
    #expect(XboxGame.LZX.decompress(Data([0, 0, 0, 0]), windowBits: 22, outputSize: 10) == nil) // windowBits > 21
    #expect(XboxGame.LZX.decompress(Data([0, 0, 0, 0]), windowBits: 15, outputSize: XboxGame.maxDecompressedSize + 1) == nil)
    // Block type 0 (invalid)
    var w = LZXBitWriter()
    w.writeBits(0, count: 1); w.writeBits(0, count: 3); w.writeBits(10, count: 24)
    #expect(XboxGame.LZX.decompress(w.finish(), windowBits: 15, outputSize: 10) == nil)
    // Truncated uncompressed block
    let valid = lzxUncompressedStream(Data("0123456789".utf8))
    #expect(XboxGame.LZX.decompress(valid.prefix(valid.count - 4), windowBits: 15, outputSize: 10) == nil)
}

// MARK: - 2. XEX2, XDBF, XDVDFS Tests

@Test(arguments: [UInt16(0), UInt16(1), UInt16(2)])
func xex2ReadsRawBasicAndNormalLZXCompressedXDBF(compression: UInt16) throws {
    let xdbf = buildXDBF([
        (1, "First Drive", "Complete the intro", "Finish intro", 101, fakePNG(1)),
        (2, "Speed Demon", "Hit 200 mph", "Drive fast", 102, fakePNG(2)),
        (3, "Horizon Champion", "Win the final", "Win final", 103, fakePNG(3)),
    ])
    let xex = buildXEX2(xdbf: xdbf, compression: compression)
    let list = try #require(XboxGame.achievements(inXEX: xex))
    #expect(list.count == 3)
    #expect(list[0].id == 1 && list[0].title == "First Drive" && list[0].image == fakePNG(1))
    #expect(list[1].id == 2 && list[1].title == "Speed Demon" && list[1].image == fakePNG(2))
    #expect(list[2].id == 3 && list[2].title == "Horizon Champion" && list[2].image == fakePNG(3))
}

@Test func xex2EncryptedStopsAtDecryptedAndReturnsNil() {
    let xdbf = buildXDBF([(1, "A", "Desc", "Unach", 10, fakePNG(1))])
    let encryptedXEX = buildXEX2(xdbf: xdbf, compression: 0, encryption: 1)
    #expect(XboxGame.decrypted(Data([1, 2, 3, 4])) == nil)
    #expect(XboxGame.achievements(inXEX: encryptedXEX) == nil)
}

@Test func xex2AndXdbfRejectTruncatedAndLyingHeaders() {
    #expect(XboxGame.achievements(inXEX: Data("XEX2".utf8)) == nil)
    #expect(XboxGame.achievements(inXEX: Data("NOPE".utf8) + Data(count: 100)) == nil)
    #expect(XboxGame.parseXDBF(Data("XDBF".utf8)) == nil)

    // Lying XDBF with huge entryCount
    var lyingXDBF = Data("XDBF".utf8)
    lyingXDBF.appendBE32(0x0001_0000)
    lyingXDBF.appendBE32(0x7FFF_FFFF) // entry_count
    lyingXDBF.appendBE32(1)
    lyingXDBF.appendBE32(0)
    lyingXDBF.appendBE32(0)
    #expect(XboxGame.parseXDBF(lyingXDBF) == nil)

    // Lying basic XEX2 claiming > 128 MB zero fill
    let xdbf = buildXDBF([(1, "A", "D", "U", 10, fakePNG(1))])
    var badBasic = buildXEX2(xdbf: xdbf, compression: 1)
    // Corrupt the header_size to exceed file length
    let truncated = badBasic.prefix(40)
    #expect(XboxGame.achievements(inXEX: Data(truncated)) == nil)
    // Patch zero_size in basic compression to 0x2000_0000 (512 MB > 128 MB cap)
    // Find file format header offset from optional header table (3rd entry at 24 + 16 + 4 = 44)
    let fmtOff = Int(UInt32(badBasic[44]) << 24 | UInt32(badBasic[45]) << 16 | UInt32(badBasic[46]) << 8 | UInt32(badBasic[47]))
    badBasic[fmtOff + 12] = 0x20; badBasic[fmtOff + 13] = 0; badBasic[fmtOff + 14] = 0; badBasic[fmtOff + 15] = 0
    #expect(XboxGame.achievements(inXEX: badBasic) == nil)
}

@Test(arguments: [UInt64(0), UInt64(0x2080000)])
func xdvdfsReadsDefaultXexFromDiscImage(partitionOffset: UInt64) throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let xdbf = buildXDBF([
        (1, "Alpha", "D1", "U1", 10, fakePNG(1)),
        (2, "Beta", "D2", "U2", 11, fakePNG(2)),
        (3, "Gamma", "D3", "U3", 12, fakePNG(3)),
    ])
    let xex = buildXEX2(xdbf: xdbf, compression: 0)
    let isoURL = dir.appendingPathComponent("Forza Horizon 2.iso")
    try writeXDVDFS(to: isoURL, partitionOffset: partitionOffset, files: [
        ("readme.txt", Data("hello".utf8)),
        ("default.xex", xex),
    ])

    let list = try #require(XboxGame.achievements(inISO: isoURL))
    #expect(list.count == 3)
    #expect(list.map(\.title) == ["Alpha", "Beta", "Gamma"])
    #expect(list[2].image == fakePNG(3))
}

@Test func xdvdfsRejectsCyclicAndTruncatedImages() throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    // Cyclic directory entry pointing to itself (left=0, right=0? wait offset 0 -> create two entries pointing to each other!)
    let cyclic = dir.appendingPathComponent("cyclic.iso")
    var dirTable = Data()
    // Entry 0 (offset 0): right = 5 (offset 20)
    dirTable.appendLE16(0); dirTable.appendLE16(5); dirTable.appendLE32(34); dirTable.appendLE32(10)
    dirTable.append(0x20); dirTable.append(4); dirTable.append(Data("a.tx".utf8))
    while dirTable.count < 20 { dirTable.append(0xFF) }
    // Entry 1 (offset 20): left = 5 (points to itself!)
    dirTable.appendLE16(5); dirTable.appendLE16(0); dirTable.appendLE32(34); dirTable.appendLE32(10)
    dirTable.append(0x20); dirTable.append(4); dirTable.append(Data("b.tx".utf8))

    var image = Data(count: 34 * 2048)
    let magic = Data("MICROSOFT*XBOX*MEDIA".utf8)
    image.replaceSubrange(32 * 2048 ..< 32 * 2048 + 20, with: magic)
    image.replaceSubrange(32 * 2048 + 20 ..< 32 * 2048 + 24, with: withUnsafeBytes(of: UInt32(33).littleEndian) { Data($0) })
    image.replaceSubrange(32 * 2048 + 24 ..< 32 * 2048 + 28, with: withUnsafeBytes(of: UInt32(dirTable.count).littleEndian) { Data($0) })
    image.replaceSubrange(33 * 2048 ..< 33 * 2048 + dirTable.count, with: dirTable)
    try image.write(to: cyclic)
    #expect(XboxGame.achievements(inISO: cyclic) == nil)

    let tiny = dir.appendingPathComponent("tiny.iso")
    try Data("MICROSOFT*XBOX*MEDIA".utf8).write(to: tiny)
    #expect(XboxGame.achievements(inISO: tiny) == nil)
}

// MARK: - 3. RecompPictures Sources & Matching Tests

@Test func source1aReadsReXGlueAchievementsToml() async throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let toml = """
    # ReXGlue achievements metadata
    [[achievements]]
    id = 1
    name = "Café Racer™"
    image_id = 100

    [[achievements]]
    id = 2
    label = "Drift King®"
    icon_path = "custom/drift.png"

    [[achievements]]
    id = 3
    name = "Escaper"
    icon_path = "../outside.png"
    """
    try writeFile(Data(toml.utf8), dir, "game/achievements.toml")
    try writeFile(fakePNG(10), dir, "game/icons/100.png")
    try writeFile(fakePNG(20), dir, "game/custom/drift.png")
    try writeFile(fakePNG(30), dir, "outside.png") // must NOT be read via path traversal

    let req = RecompPictures.Request(
        gameID: "rex-game",
        titles: ["Horizon"],
        console: "x360",
        entries: [
            .init(id: 1, title: "Cafe Racer", description: ""),
            .init(id: 2, title: "Drift King!", description: ""),
            .init(id: 3, title: "Escaper", description: ""),
        ],
        folders: [dir.appendingPathComponent("game")]
    )
    let got = await RecompPictures.find(req, cache: nil, transport: ThrowingTransport(), ra: nil, rpcs3Trophies: nil)
    #expect(got == [1: fakePNG(10), 2: fakePNG(20)]) // entry 3 traversal rejected
}

@Test func source1bSkipsISOOfAnotherGameAndOpensMatchingISO() async throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let xdbf = buildXDBF([
        (1, "Start", "Begin", "Begin", 1, fakePNG(1)),
        (2, "Middle", "Continue", "Continue", 2, fakePNG(2)),
        (3, "Finish", "End", "End", 3, fakePNG(3)),
    ])
    let xex = buildXEX2(xdbf: xdbf, compression: 0)

    // An ISO of ANOTHER game whose contents would match if opened — must NOT be opened!
    let otherISO = dir.appendingPathComponent("roms/Completely Different Game (USA).iso")
    try writeXDVDFS(to: otherISO, files: [("default.xex", xex)])

    let entries: [RecompPictures.Entry] = [
        .init(id: 1, title: "Start", description: "Begin"),
        .init(id: 2, title: "Middle", description: "Continue"),
        .init(id: 3, title: "Finish", description: "End"),
    ]
    let reqOther = RecompPictures.Request(
        gameID: "fh2", titles: ["Forza Horizon 2"], console: "x360",
        entries: entries, folders: [dir.appendingPathComponent("roms")]
    )
    let skipped = await RecompPictures.find(reqOther, cache: nil, transport: ThrowingTransport(), ra: nil, rpcs3Trophies: nil)
    #expect(skipped.isEmpty)

    // Matching via parent folder name ("Forza Horizon 2/disc1.iso") IS opened!
    let matchingISO = dir.appendingPathComponent("roms/Forza Horizon 2/disc1.iso")
    try writeXDVDFS(to: matchingISO, files: [("default.xex", xex)])
    // Match the size from #29 without writing gigabytes of padding.
    let disc = try FileHandle(forWritingTo: matchingISO)
    #if os(Windows)
    var returned: DWORD = 0
    let sparse = DeviceIoControl(disc._handle, 0x000900C4 /* FSCTL_SET_SPARSE */, nil, 0, nil, 0, &returned, nil)
    try #require(sparse)
    #endif
    try disc.truncate(atOffset: 0xA864_DE00)
    try disc.close()
    let matched = await RecompPictures.find(reqOther, cache: nil, transport: ThrowingTransport(), ra: nil, rpcs3Trophies: nil)
    #expect(matched == [1: fakePNG(1), 2: fakePNG(2), 3: fakePNG(3)])
}

@Test func source1cAndSource2ReadPS3TrophiesEvenWhenConsoleIsMarkedX360() async throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let trpData = buildTRP([
        (0, "inFamous 2 Platinum", "Collect all trophies", fakePNG(1)),
        (1, "Behind the Curtain", "Collect 50% of Dead Drops", fakePNG(2)),
        (2, "A Streetcar Named Boom!", "Complete the mission", fakePNG(3)),
    ])
    try writeFile(trpData, dir, "install/PS3_GAME/TROPDIR/NPWR01234_00/TROPHY.TRP")

    let entries: [RecompPictures.Entry] = [
        .init(id: 0, title: "inFamous 2 Platinum", description: "Collect all trophies"),
        .init(id: 1, title: "Behind the Curtain", description: "Collect 50% of Dead Drops"),
        .init(id: 2, title: "A Streetcar Named Boom", description: "Complete the mission"),
    ]
    // Console is WRONG ("x360") — must still find TROPHY.TRP!
    let req1 = RecompPictures.Request(
        gameID: "infamous2", titles: ["inFamous 2"], console: "x360",
        entries: entries, folders: [dir.appendingPathComponent("install")]
    )
    let fromTRP = await RecompPictures.find(req1, cache: nil, transport: ThrowingTransport(), ra: nil, rpcs3Trophies: nil)
    #expect(fromTRP == [0: fakePNG(1), 1: fakePNG(2), 2: fakePNG(3)])

    // The same file inside the game's disc image. Another game's image isn't opened.
    try writeFile(iso(["PS3_GAME/TROPDIR/NPWR01234_00/TROPHY.TRP": trpData]), dir, "roms/inFAMOUS 2 (USA).iso")
    try writeFile(iso(["PS3_GAME/TROPDIR/NPWR01234_00/TROPHY.TRP": trpData]), dir, "other/Another Game (USA).iso")
    for (folder, expected) in [("roms", fromTRP), ("other", [:])] {
        var image = req1
        image.folders = [dir.appendingPathComponent(folder)]
        #expect(await RecompPictures.find(image, cache: nil, transport: ThrowingTransport(), ra: nil, rpcs3Trophies: nil) == expected)
    }

    // Source 2: rpcs3Trophies installed folder (with a wrong set alongside the right set)
    let wrongXML = "<trophyconf><npcommid>NPWR00001_00</npcommid><trophy id=\"000\" hidden=\"no\" ttype=\"B\"><name>Wrong</name><detail>No</detail></trophy></trophyconf>"
    try writeFile(Data(wrongXML.utf8), dir, "rpcs3/NPWR00001_00/TROPCONF.SFM")
    try writeFile(fakePNG(99), dir, "rpcs3/NPWR00001_00/TROP000.PNG")

    let rightXML = """
    <trophyconf><npcommid>NPWR01234_00</npcommid>
    <trophy id="000" hidden="no" ttype="P"><name>inFamous 2 Platinum</name><detail>Collect all trophies</detail></trophy>
    <trophy id="001" hidden="no" ttype="B"><name>Behind the Curtain</name><detail>Collect 50% of Dead Drops</detail></trophy>
    <trophy id="002" hidden="no" ttype="B"><name>A Streetcar Named Boom!</name><detail>Complete the mission</detail></trophy>
    </trophyconf>
    """
    try writeFile(Data(rightXML.utf8), dir, "rpcs3/NPWR01234_00/TROPCONF.SFM")
    try writeFile(fakePNG(11), dir, "rpcs3/NPWR01234_00/TROP000.PNG")
    try writeFile(fakePNG(12), dir, "rpcs3/NPWR01234_00/TROP001.PNG")
    try writeFile(fakePNG(13), dir, "rpcs3/NPWR01234_00/TROP002.PNG")

    let req2 = RecompPictures.Request(
        gameID: "infamous2-rpcs3", titles: ["inFamous 2"], console: "x360",
        entries: entries, folders: []
    )
    let fromRPCS3 = await RecompPictures.find(req2, cache: nil, transport: ThrowingTransport(), ra: nil, rpcs3Trophies: dir.appendingPathComponent("rpcs3"))
    #expect(fromRPCS3 == [0: fakePNG(11), 1: fakePNG(12), 2: fakePNG(13)])
}

@Test func diskWalkSkipsHiddenSymlinksAndExcessiveDepth() async throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let xdbf = buildXDBF([
        (1, "One", "D1", "U1", 1, fakePNG(1)),
        (2, "Two", "D2", "U2", 2, fakePNG(2)),
        (3, "Three", "D3", "U3", 3, fakePNG(3)),
    ])
    let xex = buildXEX2(xdbf: xdbf)

    // Hidden folder
    try writeFile(xex, dir, "scan/.hidden/default.xex")
    // Depth 6 folder (too deep: root=0, a=1, b=2, c=3, d=4, e=5, f=6)
    try writeFile(xex, dir, "scan/a/b/c/d/e/f/default.xex")
    // Symlink to external folder with default.xex
    try writeFile(xex, dir, "external/default.xex")
    try FileManager.default.createSymbolicLink(
        at: dir.appendingPathComponent("scan/link"),
        withDestinationURL: dir.appendingPathComponent("external")
    )

    let req = RecompPictures.Request(
        gameID: "walk", titles: ["Walk"], console: "x360",
        entries: [
            .init(id: 1, title: "One", description: "D1"),
            .init(id: 2, title: "Two", description: "D2"),
            .init(id: 3, title: "Three", description: "D3"),
        ],
        folders: [dir.appendingPathComponent("scan")]
    )
    #expect(await RecompPictures.find(req, cache: nil, transport: ThrowingTransport(), ra: nil, rpcs3Trophies: nil).isEmpty)

    // Depth 5 (a/b/c/d/e/default.xex -> file is inside depth-5 folder? Wait: 5 folder levels = root/a/b/c/d/default.xex)
    try writeFile(xex, dir, "scan/a/b/c/d/default.xex")
    let found = await RecompPictures.find(req, cache: nil, transport: ThrowingTransport(), ra: nil, rpcs3Trophies: nil)
    #expect(found.count == 3)
}

@Test func matchingHandlesWrongGamePartialRepeatedMissingAndNativeID() async throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    // 1. Wrong game rejection: same native IDs 1, 2, 3 but DIFFERENT names -> MUST reject!
    let wrongXEX = buildXEX2(xdbf: buildXDBF([
        (1, "Totally Different", "Desc", "Desc", 1, fakePNG(1)),
        (2, "Another One", "Desc 2", "Desc 2", 2, fakePNG(2)),
        (3, "Third Wrong", "Desc 3", "Desc 3", 3, fakePNG(3)),
    ]))
    try writeFile(wrongXEX, dir, "wrong/default.xex")
    let baseEntries: [RecompPictures.Entry] = [
        .init(id: 1, title: "Alpha", description: "Desc"),
        .init(id: 2, title: "Beta", description: "Desc 2"),
        .init(id: 3, title: "Gamma", description: "Desc 3"),
    ]
    let wrongReq = RecompPictures.Request(gameID: "wrong", titles: ["Game"], console: "x360",
                                          entries: baseEntries, folders: [dir.appendingPathComponent("wrong")])
    #expect(await RecompPictures.find(wrongReq, cache: nil, transport: ThrowingTransport(), ra: nil, rpcs3Trophies: nil).isEmpty)

    // 2. Partial match: 3 of 5 match (half and >= 3) -> accepted, unmatched 2 stay out!
    //    2 of 5 match -> rejected!
    let partialXEX = buildXEX2(xdbf: buildXDBF([
        (10, "Alpha", "D1", "U1", 1, fakePNG(1)),
        (20, "Beta", "D2", "U2", 2, fakePNG(2)),
        (30, "Gamma", "D3", "U3", 3, fakePNG(3)),
    ]))
    try writeFile(partialXEX, dir, "partial/default.xex")
    let fiveEntries: [RecompPictures.Entry] = [
        .init(id: 1, title: "Alpha", description: ""),
        .init(id: 2, title: "Beta", description: ""),
        .init(id: 3, title: "Gamma", description: ""),
        .init(id: 4, title: "Delta", description: ""),
        .init(id: 5, title: "Epsilon", description: ""),
    ]
    let partialReq = RecompPictures.Request(gameID: "part", titles: ["Game"], console: "x360",
                                            entries: fiveEntries, folders: [dir.appendingPathComponent("partial")])
    let partialGot = await RecompPictures.find(partialReq, cache: nil, transport: ThrowingTransport(), ra: nil, rpcs3Trophies: nil)
    #expect(partialGot == [1: fakePNG(1), 2: fakePNG(2), 3: fakePNG(3)])

    // 3 of 7 (< half: 3 < 3.5) -> rejected!
    let sevenEntries = fiveEntries + [.init(id: 6, title: "Zeta", description: ""), .init(id: 7, title: "Eta", description: "")]
    let tooFewReq = RecompPictures.Request(gameID: "few", titles: ["Game"], console: "x360",
                                           entries: sevenEntries, folders: [dir.appendingPathComponent("partial")])
    #expect(await RecompPictures.find(tooFewReq, cache: nil, transport: ThrowingTransport(), ra: nil, rpcs3Trophies: nil).isEmpty)

    // 3. Repeated names disambiguated by description & missing name matched by description;
    //    ambiguous repeated name with identical description stays out!
    let repXEX = buildXEX2(xdbf: buildXDBF([
        (100, "Champion", "Win 1 race", "Win 1 race", 1, fakePNG(1)),
        (101, "Champion", "Win 10 races", "Win 10 races", 2, fakePNG(2)),
        (102, "Mystery", "Find the secret island", "Find the secret island", 3, fakePNG(3)),
        (103, "Duplicate", "Same text", "Same text", 4, fakePNG(4)),
        (104, "Duplicate", "Same text", "Same text", 5, fakePNG(5)),
    ]))
    try writeFile(repXEX, dir, "rep/default.xex")
    let repEntries: [RecompPictures.Entry] = [
        .init(id: 1, title: "Champion", description: "Win 10 races"),
        .init(id: 2, title: "Champion", description: "Win 1 race"),
        .init(id: 3, title: "", description: "Find the secret island"), // missing title -> paired by desc
        .init(id: 4, title: "Duplicate", description: "Same text"),
        .init(id: 5, title: "Duplicate", description: "Same text"),
    ]
    let repReq = RecompPictures.Request(gameID: "rep", titles: ["Game"], console: "x360",
                                        entries: repEntries, folders: [dir.appendingPathComponent("rep")])
    let repGot = await RecompPictures.find(repReq, cache: nil, transport: ThrowingTransport(), ra: nil, rpcs3Trophies: nil)
    #expect(repGot == [1: fakePNG(2), 2: fakePNG(1), 3: fakePNG(3)]) // 4 and 5 stay out (ambiguous)
}

@Test func source3UsesRetroAchievementsForSupportedConsolesOnly() async throws {
    let ra = MockPicturesRA(
        lists: [2: [RAGameListEntry(id: 101, title: "Super Mario 64", consoleId: 2, consoleName: "Nintendo 64", imageIcon: "", numAchievements: 3, hashes: [])]],
        progresses: [101: RAGameProgress(id: 101, title: "Super Mario 64", consoleId: 2, consoleName: "Nintendo 64", imageIcon: "",
                                         publisher: nil, developer: nil, genre: nil, released: nil, numDistinctPlayers: 10, achievements: [
            RAAchievement(id: 10, title: "Bob-omb Battlefield", description: "Beat King Bob-omb", points: 5, badgeName: "12345", displayOrder: 1, numAwarded: 0, numAwardedHardcore: 0, dateEarned: nil, dateEarnedHardcore: nil),
            RAAchievement(id: 11, title: "Whomp's Fortress", description: "Beat Whomp King", points: 5, badgeName: "12346", displayOrder: 2, numAwarded: 0, numAwardedHardcore: 0, dateEarned: nil, dateEarnedHardcore: nil),
            RAAchievement(id: 12, title: "Jolly Roger Bay", description: "Plunder sunken ship", points: 5, badgeName: "12347", displayOrder: 3, numAwarded: 0, numAwardedHardcore: 0, dateEarned: nil, dateEarnedHardcore: nil),
        ])]
    )
    let transport = FakeTransport { url in
        if url.absoluteString == "https://media.retroachievements.org/Badge/12345.png" { return (fakePNG(1), 200) }
        if url.absoluteString == "https://media.retroachievements.org/Badge/12346.png" { return (fakePNG(2), 200) }
        if url.absoluteString == "https://media.retroachievements.org/Badge/12347.png" { return (fakePNG(3), 200) }
        return (Data(), 404)
    }
    let req = RecompPictures.Request(
        gameID: "sm64", titles: ["Super Mario 64"], console: "n64",
        entries: [
            .init(id: 1, title: "Bob-omb Battlefield", description: ""),
            .init(id: 2, title: "Whomp's Fortress", description: ""),
            .init(id: 3, title: "Jolly Roger Bay", description: ""),
        ],
        folders: []
    )
    let got = await RecompPictures.find(req, cache: nil, transport: transport, ra: ra, rpcs3Trophies: nil)
    #expect(got == [1: fakePNG(1), 2: fakePNG(2), 3: fakePNG(3)])
    #expect(ra.requestedConsoles == [2])

    // Console RA doesn't have (x360) must not ask RA
    let ra2 = MockPicturesRA()
    let emptySteam = FakeTransport { _ in (Data(#"{"total":0,"items":[]}"#.utf8), 200) }
    let reqX360 = RecompPictures.Request(gameID: "x", titles: ["Forza Horizon 2"], console: "x360", entries: req.entries, folders: [])
    _ = await RecompPictures.find(reqX360, cache: nil, transport: emptySteam, ra: ra2, rpcs3Trophies: nil)
    #expect(ra2.requestedConsoles.isEmpty)
}

@Test func source4SteamMatchesTitleAndEditionsLimitsConcurrencySizeAndMagic() async throws {
    let searchJSON = """
    {"total":3,"items":[
        {"type":"app","id":1174180,"name":"Red Dead Redemption 2"},
        {"type":"app","id":2668510,"name":"Red Dead Redemption: Definitive Edition"},
        {"type":"app","id":9999999,"name":"Red Dead Redemption - Undead Nightmare"}
    ]}
    """
    var achItems: [String] = []
    var entries: [RecompPictures.Entry] = []
    for i in 1...10 {
        achItems.append(#"{"localized_name":"Ach \#(i)","localized_desc":"Desc \#(i)","icon":"icon\#(i).jpg"}"#)
        entries.append(.init(id: i, title: "Ach \(i)", description: "Desc \(i)"))
    }
    let achJSON = #"{"response":{"achievements":[\#(achItems.joined(separator: ","))]}}"#

    let transport = SlowTransport { url in
        if url.host == "store.steampowered.com" { return (Data(searchJSON.utf8), 200) }
        if url.host == "api.steampowered.com" {
            #expect(url.absoluteString.contains("appid=2668510"))
            return (Data(achJSON.utf8), 200)
        }
        try? await Task.sleep(nanoseconds: 25_000_000)
        if url.lastPathComponent == "icon9.jpg" {
            return (Data("<html>not an image</html>".utf8), 200) // bad magic
        }
        if url.lastPathComponent == "icon10.jpg" {
            return (fakeJPEG(10) + Data(count: 512 * 1024), 200) // > 512 KB
        }
        let num = UInt8(url.lastPathComponent.replacingOccurrences(of: "icon", with: "").replacingOccurrences(of: ".jpg", with: "")) ?? 0
        return (fakeJPEG(num), 200)
    }

    let req = RecompPictures.Request(gameID: "rdr", titles: ["Red Dead Redemption"], console: "x360", entries: entries, folders: [])
    let got = await RecompPictures.find(req, cache: nil, transport: transport, ra: nil, rpcs3Trophies: nil)
    #expect(got.count == 8) // 1..8 valid, 9 bad magic, 10 > 512 KB
    #expect(got[1] == fakeJPEG(1))
    #expect(got[9] == nil && got[10] == nil)
    #expect(transport.maxConcurrent <= 6)
}

@Test func cacheSavesHitsForGoodTiedToTitlesNothingForAWeekAndNeverOnNetworkFailure() async throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let cache = DiskCache(directory: dir)
    let entries: [RecompPictures.Entry] = [
        .init(id: 1, title: "One", description: ""),
        .init(id: 2, title: "Two", description: ""),
        .init(id: 3, title: "Three", description: ""),
    ]
    let req = RecompPictures.Request(gameID: "cache-test", titles: ["Test Game"], console: "x360", entries: entries, folders: [])

    // 1. Network failure (429 / 403 / throwing) -> returns empty AND writes nothing to cache
    for failing in [FakeTransport { _ in (Data(), 429) }, FakeTransport { _ in (Data(), 403) }] {
        let got = await RecompPictures.find(req, cache: cache, transport: failing, ra: nil, rpcs3Trophies: nil)
        #expect(got.isEmpty)
        #expect(RecompPictures.saved(req, cache: cache).isEmpty)
    }
    let throwingGot = await RecompPictures.find(req, cache: cache, transport: ThrowingTransport(), ra: nil, rpcs3Trophies: nil)
    #expect(throwingGot.isEmpty)

    // 2. Genuine "found nothing" -> cached for 7 days
    let day0 = Date(timeIntervalSince1970: 1_700_000_000)
    let emptyTransport = FakeTransport { _ in (Data(#"{"total":0,"items":[]}"#.utf8), 200) }
    let miss1 = await RecompPictures.find(req, cache: cache, transport: emptyTransport, ra: nil, rpcs3Trophies: nil, networkTimeout: 5, now: { day0 })
    #expect(miss1.isEmpty && emptyTransport.urls.count == 1)
    // Day 6: still cached, does not hit network
    let miss2 = await RecompPictures.find(req, cache: cache, transport: emptyTransport, ra: nil, rpcs3Trophies: nil, networkTimeout: 5, now: { day0.addingTimeInterval(6 * 86_400) })
    #expect(miss2.isEmpty && emptyTransport.urls.count == 1)
    // Day 8: expired, asks network again!
    let searchHit = #"{"total":1,"items":[{"type":"app","id":42,"name":"Test Game"}]}"#
    let achHit = #"{"response":{"achievements":[{"localized_name":"One","localized_desc":"","icon":"1.png"},{"localized_name":"Two","localized_desc":"","icon":"2.png"},{"localized_name":"Three","localized_desc":"","icon":"3.png"}]}}"#
    let hitTransport = FakeTransport { url in
        if url.host == "store.steampowered.com" { return (Data(searchHit.utf8), 200) }
        if url.host == "api.steampowered.com" { return (Data(achHit.utf8), 200) }
        let tag = UInt8(url.lastPathComponent.prefix(1)) ?? 0
        return (fakePNG(tag), 200)
    }
    let hit = await RecompPictures.find(req, cache: cache, transport: hitTransport, ra: nil, rpcs3Trophies: nil, networkTimeout: 5, now: { day0.addingTimeInterval(8 * 86_400) })
    #expect(hit == [1: fakePNG(1), 2: fakePNG(2), 3: fakePNG(3)])

    // 3. Hit is cached for good (even 100 days later!) and returned by saved() without network
    #expect(RecompPictures.saved(req, cache: cache) == hit)
    let hitLater = await RecompPictures.find(req, cache: cache, transport: ThrowingTransport(), ra: nil, rpcs3Trophies: nil, networkTimeout: 5, now: { day0.addingTimeInterval(100 * 86_400) })
    #expect(hitLater == hit)

    // 4. Changing entry titles invalidates the cached hit -> looks again!
    var changedReq = req
    changedReq.entries[2].title = "Three Renamed"
    #expect(RecompPictures.saved(changedReq, cache: cache).isEmpty)
    let rechecked = await RecompPictures.find(changedReq, cache: cache, transport: emptyTransport, ra: nil, rpcs3Trophies: nil, networkTimeout: 5, now: { day0.addingTimeInterval(100 * 86_400) })
    #expect(rechecked.isEmpty && emptyTransport.urls.count == 2)
}

@Test func theUsersOwnFilesAreLookedAtEveryTimeEvenAfterNothingWasFound() async throws {
    let dir = tempDir(), day0 = Date(timeIntervalSince1970: 1_700_000_000)
    defer { try? FileManager.default.removeItem(at: dir) }
    let trp = buildTRP([(0, "One", "", fakePNG(7)), (1, "Two", "", fakePNG(8)), (2, "Three", "", fakePNG(9))])
    for place in ["games", "rpcs3"] {
        let cache = DiskCache(directory: dir.appendingPathComponent("cache-\(place)")), trophies = dir.appendingPathComponent("rpcs3")
        let entries = ["One", "Two", "Three"].enumerated().map { RecompPictures.Entry(id: $0.offset, title: $0.element, description: "") }
        let request = RecompPictures.Request(gameID: "g", titles: ["Test Game"], console: "x360", entries: entries, folders: [dir.appendingPathComponent("games")])
        let web = FakeTransport { _ in (Data(#"{"total":0,"items":[]}"#.utf8), 200) }
        func find(_ day: Double) async -> [Int: Data] {
            await RecompPictures.find(request, cache: cache, transport: web, ra: nil, rpcs3Trophies: trophies, networkTimeout: 5, now: { day0.addingTimeInterval(day * 86_400) })
        }
        #expect(await find(0).isEmpty && web.urls.count == 1)
        // The next day the game is there, as files or played in RPCS3.
        if place == "games" {
            try writeFile(trp, dir, "games/PS3_GAME/TROPDIR/NPWR01234_00/TROPHY.TRP")
        } else {
            let rows = entries.map { "<trophy id=\"\($0.id)\" hidden=\"no\" ttype=\"B\"><name>\($0.title)</name><detail></detail></trophy>" }.joined()
            try writeFile(Data("<trophyconf>\(rows)</trophyconf>".utf8), dir, "rpcs3/NPWR01234_00/TROPCONF.SFM")
            for i in 0..<3 { try writeFile(fakePNG(UInt8(7 + i)), dir, "rpcs3/NPWR01234_00/TROP00\(i).PNG") }
        }
        #expect(await find(1) == [0: fakePNG(7), 1: fakePNG(8), 2: fakePNG(9)] && web.urls.count == 1)
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("games"))
    }
}

@Test func networkTimeoutKeepsWhatArrivedAndDoesNotCacheNothing() async throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let cache = DiskCache(directory: dir)
    let searchJSON = #"{"total":1,"items":[{"type":"app","id":77,"name":"Slow Game"}]}"#
    let achJSON = #"{"response":{"achievements":[{"localized_name":"Fast 1","localized_desc":"","icon":"fast1.png"},{"localized_name":"Fast 2","localized_desc":"","icon":"fast2.png"},{"localized_name":"Slow 3","localized_desc":"","icon":"slow3.png"}]}}"#

    let transport = SlowTransport { url in
        if url.host == "store.steampowered.com" { return (Data(searchJSON.utf8), 200) }
        if url.host == "api.steampowered.com" { return (Data(achJSON.utf8), 200) }
        if url.lastPathComponent == "slow3.png" {
            try await Task.sleep(nanoseconds: 60_000_000_000) // hangs beyond every timeout
            return (fakePNG(3), 200)
        }
        return (fakePNG(url.lastPathComponent == "fast1.png" ? 1 : 2), 200)
    }

    let req = RecompPictures.Request(
        gameID: "slow", titles: ["Slow Game"], console: "x360",
        entries: [
            .init(id: 1, title: "Fast 1", description: ""),
            .init(id: 2, title: "Fast 2", description: ""),
            .init(id: 3, title: "Slow 3", description: ""),
        ],
        folders: []
    )
    // A busy machine may need longer for the fast ones, which also shows that running out of time isn't saved as "no pictures".
    var got: [Int: Data] = [:]
    for limit in [0.25, 2, 10] where got.count < 2 {
        got = await RecompPictures.find(req, cache: cache, transport: transport, ra: nil, rpcs3Trophies: nil, networkTimeout: limit, now: { Date() })
    }
    #expect(got == [1: fakePNG(1), 2: fakePNG(2)])
}

@Test func nativeIDConfirmsRepeatedNamesAndThresholdsHoldForSmallSets() async throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    // Two achievements with identical name and empty descriptions, confirmed by native ID + equal name.
    let xex = buildXEX2(xdbf: buildXDBF([
        (10, "Secret", "", "", 1, fakePNG(1)),
        (20, "Secret", "", "", 2, fakePNG(2)),
    ]))
    try writeFile(xex, dir, "small/default.xex")
    let req2 = RecompPictures.Request(
        gameID: "small2", titles: ["Game"], console: "x360",
        entries: [.init(id: 10, title: "Secret", description: ""), .init(id: 20, title: "Secret", description: "")],
        folders: [dir.appendingPathComponent("small")]
    )
    let got2 = await RecompPictures.find(req2, cache: nil, transport: ThrowingTransport(), ra: nil, rpcs3Trophies: nil)
    #expect(got2 == [10: fakePNG(1), 20: fakePNG(2)])

    // When < 3 entries exist, ALL must pair: 1 of 2 is rejected!
    let req1of2 = RecompPictures.Request(
        gameID: "small1of2", titles: ["Game"], console: "x360",
        entries: [.init(id: 10, title: "Secret", description: ""), .init(id: 99, title: "Other", description: "")],
        folders: [dir.appendingPathComponent("small")]
    )
    #expect(await RecompPictures.find(req1of2, cache: nil, transport: ThrowingTransport(), ra: nil, rpcs3Trophies: nil).isEmpty)
}

@Test func lzxDecodesMultiFrameStreamWith16BitFrameAlignment() throws {
    // Frame 1 (32768 bytes) + Frame 2 (10 bytes), one verbatim block spanning both frames,
    // using an odd bit count in Frame 1 so the 32 KB frame boundary must discard padding bits!
    var w = LZXBitWriter()
    w.writeBits(0, count: 1) // no E8
    w.writeBits(1, count: 3) // verbatim
    let total = 32_778
    w.writeBits(UInt32(total >> 8), count: 16)
    w.writeBits(UInt32(total & 0xFF), count: 8)
    // Main tree: 'A'(65) length 1, sym 256 + 0*8 + 7 = 263 (R0=1, extended len) length 1!
    var mainLens = [Int](repeating: 0, count: 496)
    mainLens[65] = 1; mainLens[263] = 1
    w.writeCustomLengths(Array(mainLens[0..<256]))
    w.writeCustomLengths(Array(mainLens[256..<496]))
    // Length tree: sym 247 (total match len = 2 + 7 + 247 = 256) length 1, sym 0 (len = 9) length 1!
    var lenLens = [Int](repeating: 0, count: 249)
    lenLens[0] = 1; lenLens[247] = 1
    w.writeCustomLengths(lenLens)

    // Frame 1 (32768 bytes): 1 literal 'A' (1 bit: 0), 127 matches of 256 bytes (127 * 2 bits: 1,1),
    // then 28 matches of 9 bytes (252 bytes) + 3 literals 'A' => 1 + 32512 + 252 + 3 = 32768 bytes!
    w.writeBits(0, count: 1) // 'A'
    for _ in 0..<127 { w.writeBits(1, count: 1); w.writeBits(1, count: 1) } // 127 * 256 = 32512
    for _ in 0..<28 { w.writeBits(1, count: 1); w.writeBits(0, count: 1) }  // 28 * 9 = 252
    for _ in 0..<3 { w.writeBits(0, count: 1) }                            // 3 * 1 = 3 -> 32768 total
    // Pad Frame 1 to 16-bit word boundary (as Microsoft LZX does at every 32 KB frame end).
    if w.bitsInCurrent != 0 { w.writeBits(0, count: 16 - w.bitsInCurrent) }
    // Frame 2 (10 bytes): 1 match of 9 bytes + 1 literal 'A'
    w.writeBits(1, count: 1); w.writeBits(0, count: 1)
    w.writeBits(0, count: 1)

    let decoded = try #require(XboxGame.LZX.decompress(w.finish(), windowBits: 15, outputSize: total))
    #expect(decoded.count == total)
    #expect(decoded.allSatisfy { $0 == UInt8(ascii: "A") })
}

@Test func sourcePriorityPrefersLocalOverRPCS3AndNetwork() async throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    let xex = buildXEX2(xdbf: buildXDBF([
        (1, "One", "D1", "U1", 1, fakePNG(1)),
        (2, "Two", "D2", "U2", 2, fakePNG(2)),
        (3, "Three", "D3", "U3", 3, fakePNG(3)),
    ]))
    try writeFile(xex, dir, "install/default.xex")

    let rpcs3XML = """
    <trophyconf><npcommid>NPWR11111_00</npcommid>
    <trophy id="000" hidden="no" ttype="B"><name>One</name><detail>D1</detail></trophy>
    <trophy id="001" hidden="no" ttype="B"><name>Two</name><detail>D2</detail></trophy>
    <trophy id="002" hidden="no" ttype="B"><name>Three</name><detail>D3</detail></trophy>
    </trophyconf>
    """
    try writeFile(Data(rpcs3XML.utf8), dir, "rpcs3/NPWR11111_00/TROPCONF.SFM")
    try writeFile(fakePNG(91), dir, "rpcs3/NPWR11111_00/TROP000.PNG")
    try writeFile(fakePNG(92), dir, "rpcs3/NPWR11111_00/TROP001.PNG")
    try writeFile(fakePNG(93), dir, "rpcs3/NPWR11111_00/TROP002.PNG")

    let ra = MockPicturesRA()
    let transport = FakeTransport { _ in (Data(), 500) }
    let req = RecompPictures.Request(
        gameID: "prio", titles: ["Game"], console: "n64",
        entries: [
            .init(id: 1, title: "One", description: "D1"),
            .init(id: 2, title: "Two", description: "D2"),
            .init(id: 3, title: "Three", description: "D3"),
        ],
        folders: [dir.appendingPathComponent("install")]
    )
    let got = await RecompPictures.find(req, cache: nil, transport: transport, ra: ra, rpcs3Trophies: dir.appendingPathComponent("rpcs3"))
    #expect(got == [1: fakePNG(1), 2: fakePNG(2), 3: fakePNG(3)])
    #expect(ra.requestedConsoles.isEmpty && transport.urls.isEmpty)
}

}

#if !os(Windows)
@Test(.timeLimit(.minutes(1))) func aNamedPipeAmongTheIconsIsSkipped() async throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let names = ["One", "Two", "Three", "Four"]
    try writeFile(Data(names.enumerated().map { "[[achievements]]\nid = \($0.offset + 1)\nname = \"\($0.element)\"\nimage_id = \($0.offset + 1)\n" }.joined().utf8), dir, "achievements.toml")
    for i in 1...3 { try writeFile(fakePNG(UInt8(i)), dir, "icons/\(i).png") }
    try #require(mkfifo(dir.appendingPathComponent("icons/4.png").path, 0o600) == 0)
    let request = RecompPictures.Request(gameID: "pipe", titles: ["Pipe"], console: "", entries: names.enumerated().map { .init(id: $0.offset + 1, title: $0.element, description: "") }, folders: [dir])
    #expect(await RecompPictures.find(request, cache: nil, transport: ThrowingTransport(), ra: nil, rpcs3Trophies: nil).keys.sorted() == [1, 2, 3])
}
#endif

@Test func oneGamesPicturesHaveALimitTogether() async throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let count = 40
    try writeFile(Data((1...count).map { "[[achievements]]\nid = \($0)\nname = \"Name \($0)\"\nicon_path = \"big.png\"\n" }.joined().utf8), dir, "achievements.toml")
    try writeFile(fakePNG(1) + Data(count: 1 << 20), dir, "big.png")
    let request = RecompPictures.Request(gameID: "big", titles: ["Big"], console: "", entries: (1...count).map { .init(id: $0, title: "Name \($0)", description: "") }, folders: [dir])
    let found = await RecompPictures.find(request, cache: nil, transport: ThrowingTransport(), ra: nil, rpcs3Trophies: nil)
    #expect(!found.isEmpty && found.values.reduce(0) { $0 + $1.count } <= 16 << 20)
}

@Test func theOriginalNumberTellsAchievementsWithOneNameApart() async throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    try writeFile(Data([(1, "Winner"), (2, "Winner"), (3, "Other")].map { "[[achievements]]\nid = \($0.0)\nname = \"\($0.1)\"\nimage_id = \($0.0)\n" }.joined().utf8), dir, "achievements.toml")
    for i in 1...3 { try writeFile(fakePNG(UInt8(i)), dir, "icons/\(i).png") }
    let request = RecompPictures.Request(gameID: "twins", titles: ["Twins"], console: "", entries: [
        .init(id: 1, title: "Winner", description: "", native: 2), .init(id: 2, title: "Winner", description: "", native: 1), .init(id: 3, title: "Other", description: "")], folders: [dir])
    #expect(await RecompPictures.find(request, cache: nil, transport: ThrowingTransport(), ra: nil, rpcs3Trophies: nil) == [1: fakePNG(2), 2: fakePNG(1), 3: fakePNG(3)])
}
