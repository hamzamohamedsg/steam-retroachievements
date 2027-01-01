import Foundation

/// Read-only parsers for Xbox 360 disc images (XDVDFS), executables (XEX2),
/// Microsoft LZX streams, and embedded XDBF ("SPA") achievement databases.
enum XboxGame {
    static let maxDecompressedSize = 128 << 20  // 128 MB
    private static let maxLocalImageSize = 2 << 20

    struct Achievement: Equatable, Sendable {
        var id: Int
        var title: String
        var description: String
        var unachieved: String
        var image: Data?
    }

    static func isImage(_ data: Data) -> Bool {
        data.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
            || data.starts(with: [0xFF, 0xD8, 0xFF])
    }

    /// XEX2 basefile decryption hook (encryption type 1).
    /// Intentionally returns nil without any key or AES code pending owner decision.
    static func decrypted(_ baseFile: Data) -> Data? {
        nil
    }

    static func achievements(inXEX url: URL) -> [Achievement]? {
        guard LocalFile.isRegularFile(url, followSymlinks: true),
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd(), size >= 24, size <= UInt64(maxDecompressedSize),
              (try? handle.seek(toOffset: 0)) != nil,
              let data = try? handle.read(upToCount: Int(size)), data.count == Int(size) else { return nil }
        return achievements(inXEX: data)
    }

    static func achievements(inISO url: URL) -> [Achievement]? {
        XDVDFS.achievements(in: url)
    }

    static func achievements(inXEX data: Data) -> [Achievement]? {
        guard data.count >= 24,
              data.u32BE(0) == 0x5845_5832, // "XEX2"
              let headerSizeU = data.u32BE(8),
              let securityOffsetU = data.u32BE(16),
              let headerCountU = data.u32BE(20),
              let headerSize = Int(exactly: headerSizeU),
              let securityOffset = Int(exactly: securityOffsetU),
              let headerCount = Int(exactly: headerCountU),
              headerSize >= 24, headerSize <= data.count,
              headerCount <= 256,
              24 + headerCount * 8 <= headerSize,
              securityOffset <= headerSize - 0x114,
              let imageSizeU = data.u32BE(securityOffset + 4),
              let imageSize = Int(exactly: imageSizeU),
              let loadAddress = data.u32BE(securityOffset + 0x110) else { return nil }

        var resourceInfoOffset: Int?
        var fileFormatOffset: Int?
        var executionInfoOffset: Int?
        var baseAddress = loadAddress

        for i in 0..<headerCount {
            let p = 24 + i * 8
            guard let key = data.u32BE(p), let val = data.u32BE(p + 4) else { return nil }
            switch key {
            case 0x0000_02FF: resourceInfoOffset = Int(exactly: val)
            case 0x0000_03FF: fileFormatOffset = Int(exactly: val)
            case 0x0001_0201: baseAddress = val // low byte 0x01 stores value inline
            case 0x0004_0006: executionInfoOffset = Int(exactly: val)
            default: break
            }
        }

        guard let resOff = resourceInfoOffset,
              let fmtOff = fileFormatOffset,
              let execOff = executionInfoOffset,
              execOff <= headerSize - 24,
              let titleID = data.u32BE(execOff + 0x0C) else { return nil }

        let targetName = hex8(titleID)
        guard let resTableSizeU = data.u32BE(resOff),
              let resTableSize = Int(exactly: resTableSizeU),
              resTableSize >= 4, resOff <= headerSize - resTableSize else { return nil }
        let resCount = min((resTableSize - 4) / 16, 4096)

        var resourceRange: (offset: Int, size: Int)?
        for i in 0..<resCount {
            let p = resOff + 4 + i * 16
            guard let nameBytes = data.slice(p, 8),
                  let addr = data.u32BE(p + 8),
                  let sizeU = data.u32BE(p + 12),
                  let size = Int(exactly: sizeU) else { return nil }
            let name = String(decoding: nameBytes.prefix { $0 != 0 }, as: UTF8.self)
            if name.caseInsensitiveCompare(targetName) == .orderedSame {
                guard size > 0, size <= maxDecompressedSize, addr >= baseAddress,
                      let off = Int(exactly: addr - baseAddress),
                      off <= maxDecompressedSize - size else { return nil }
                resourceRange = (off, size)
                break
            }
        }
        guard let resource = resourceRange else { return nil }
        let resourceEnd = resource.offset + resource.size

        guard fmtOff <= headerSize - 8,
              let fmtSizeU = data.u32BE(fmtOff),
              let fmtSize = Int(exactly: fmtSizeU),
              fmtSize >= 8, fmtOff <= headerSize - fmtSize,
              let encryption = data.u16BE(fmtOff + 4),
              let compression = data.u16BE(fmtOff + 6),
              let rawBase = data.slice(headerSize, data.count - headerSize) else { return nil }

        let baseFile: Data
        switch encryption {
        case 0:
            baseFile = rawBase
        case 1:
            guard let plain = decrypted(rawBase) else { return nil }
            baseFile = plain
        default:
            return nil
        }

        let xdbfData: Data
        switch compression {
        case 0: // Raw
            guard baseFile.count <= maxDecompressedSize,
                  let slice = baseFile.slice(resource.offset, resource.size) else { return nil }
            xdbfData = slice

        case 1: // Basic (data + zero-fill blocks)
            guard (fmtSize - 8) % 8 == 0 else { return nil }
            let blockCount = (fmtSize - 8) / 8
            guard blockCount <= 65_536 else { return nil }
            var totalOut = 0
            var totalSrc = 0
            var blocks: [(data: Int, zero: Int)] = []
            blocks.reserveCapacity(blockCount)
            for i in 0..<blockCount {
                let p = fmtOff + 8 + i * 8
                guard let dU = data.u32BE(p), let zU = data.u32BE(p + 4),
                      let d = Int(exactly: dU), let z = Int(exactly: zU),
                      d <= baseFile.count - totalSrc,
                      d <= maxDecompressedSize - totalOut,
                      z <= maxDecompressedSize - totalOut - d else { return nil }
                totalSrc += d
                totalOut += d + z
                blocks.append((d, z))
            }
            guard resourceEnd <= totalOut else { return nil }
            // Extract only the resource span so large zero-filled binaries don't allocate tens of megabytes unnecessarily.
            var out = Data(count: resource.size)
            var srcPos = 0
            var outPos = 0
            for blk in blocks {
                let dataStart = outPos
                let dataEnd = outPos + blk.data
                let ovStart = max(dataStart, resource.offset)
                let ovEnd = min(dataEnd, resourceEnd)
                if ovStart < ovEnd {
                    guard let piece = baseFile.slice(srcPos + (ovStart - dataStart), ovEnd - ovStart) else { return nil }
                    out.replaceSubrange((ovStart - resource.offset)..<(ovEnd - resource.offset), with: piece)
                }
                srcPos += blk.data
                outPos = dataEnd + blk.zero
            }
            xdbfData = out

        case 2: // Normal (LZX)
            guard fmtSize >= 36,
                  let windowSize = data.u32BE(fmtOff + 8),
                  windowSize > 0,
                  let firstBlockU = data.u32BE(fmtOff + 12),
                  let firstBlock = Int(exactly: firstBlockU),
                  imageSize > 0, imageSize <= maxDecompressedSize,
                  resourceEnd <= imageSize else { return nil }
            let windowBits = windowSize.trailingZeroBitCount
            guard (15...21).contains(windowBits), windowSize == (UInt32(1) << windowBits) else { return nil }

            var compressed = Data()
            var pos = 0
            var blockSize = firstBlock
            var blockSteps = 0
            while blockSize > 0 {
                blockSteps += 1
                guard blockSteps <= 65_536,
                      blockSize >= 24, blockSize <= baseFile.count - pos,
                      let nextU = baseFile.u32BE(pos),
                      let nextSize = Int(exactly: nextU) else { return nil }
                let blockEnd = pos + blockSize
                var q = pos + 24
                while true {
                    guard q + 2 <= blockEnd, let chunkLenU = baseFile.u16BE(q) else { return nil }
                    q += 2
                    let chunkLen = Int(chunkLenU)
                    if chunkLen == 0 { break }
                    guard chunkLen <= blockEnd - q,
                          chunkLen <= maxDecompressedSize - compressed.count,
                          let chunk = baseFile.slice(q, chunkLen) else { return nil }
                    compressed.append(chunk)
                    q += chunkLen
                }
                pos = blockEnd
                blockSize = nextSize
            }
            guard let decompressed = LZX.decompress(compressed, windowBits: windowBits, outputSize: resourceEnd),
                  let slice = decompressed.slice(resource.offset, resource.size) else { return nil }
            xdbfData = slice

        default:
            return nil
        }

        return parseXDBF(xdbfData)
    }

    static func parseXDBF(_ data: Data) -> [Achievement]? {
        guard data.count >= 24,
              data.u32BE(0) == 0x5844_4246, // "XDBF"
              let entryCountU = data.u32BE(8),
              let entryUsedU = data.u32BE(12),
              let freeCountU = data.u32BE(16),
              let entryCount = Int(exactly: entryCountU),
              let entryUsed = Int(exactly: entryUsedU),
              let freeCount = Int(exactly: freeCountU),
              entryCount <= 65_536, entryUsed <= entryCount, freeCount <= 65_536 else { return nil }

        let contentOffset = 24 + entryCount * 18 + freeCount * 8
        guard contentOffset <= data.count else { return nil }
        let contentLen = data.count - contentOffset

        var xachBlock: Data?
        var xstcBlock: Data?
        var stringBlocks: [UInt64: Data] = [:]
        var imageBlocks: [UInt64: Data] = [:]

        for i in 0..<entryUsed {
            let p = 24 + i * 18
            guard let section = data.u16BE(p),
                  let id = data.u64BE(p + 2),
                  let offU = data.u32BE(p + 10),
                  let sizeU = data.u32BE(p + 14),
                  let off = Int(exactly: offU),
                  let size = Int(exactly: sizeU),
                  off <= contentLen, size <= contentLen - off,
                  let block = data.slice(contentOffset + off, size) else { return nil }
            switch section {
            case 1:
                if id == 0x5841_4348 { xachBlock = block }       // "XACH"
                else if id == 0x5853_5443 { xstcBlock = block }  // "XSTC"
            case 2:
                imageBlocks[id] = block
            case 3:
                stringBlocks[id] = block
            default:
                break
            }
        }

        guard let xach = xachBlock, xach.count >= 14,
              xach.u32BE(0) == 0x5841_4348,
              let achCountU = xach.u16BE(12) else { return nil }
        let achCount = Int(achCountU)
        guard achCount > 0, achCount <= 4096, 14 + achCount * 0x24 <= xach.count else { return nil }

        // Prefer English (1), then XSTC default language, then lowest language table present.
        var defaultLang: UInt64 = 1
        if let xstc = xstcBlock, xstc.count >= 16, xstc.u32BE(0) == 0x5853_5443, let lang = xstc.u32BE(12) {
            defaultLang = UInt64(lang)
        }
        let chosenStrings = stringBlocks[1] ?? stringBlocks[defaultLang] ?? stringBlocks.keys.sorted().first.flatMap { stringBlocks[$0] }
        let strings = chosenStrings.flatMap(parseXSTR) ?? [:]

        var out: [Achievement] = []
        out.reserveCapacity(achCount)
        for i in 0..<achCount {
            let p = 14 + i * 0x24
            guard let id = xach.u16BE(p),
                  let labelID = xach.u16BE(p + 2),
                  let descID = xach.u16BE(p + 4),
                  let unachID = xach.u16BE(p + 6),
                  let imageID = xach.u32BE(p + 8) else { return nil }
            let rawImage = imageBlocks[UInt64(imageID)]
            let validImage = rawImage.flatMap { $0.count <= maxLocalImageSize && isImage($0) ? $0 : nil }
            out.append(Achievement(
                id: Int(id),
                title: strings[labelID] ?? "",
                description: strings[descID] ?? "",
                unachieved: strings[unachID] ?? "",
                image: validImage
            ))
        }
        return out
    }

    private static func parseXSTR(_ block: Data) -> [UInt16: String]? {
        guard block.count >= 14, block.u32BE(0) == 0x5853_5452,
              let countU = block.u16BE(12) else { return nil }
        let count = Int(countU)
        guard count <= 16_384 else { return nil }
        var map: [UInt16: String] = [:]
        map.reserveCapacity(count)
        var p = 14
        for _ in 0..<count {
            guard let id = block.u16BE(p), let lenU = block.u16BE(p + 2) else { return nil }
            p += 4
            let len = Int(lenU)
            guard let bytes = block.slice(p, len) else { return nil }
            p += len
            map[id] = String(decoding: bytes, as: UTF8.self)
        }
        return map
    }

    private static func hex8(_ value: UInt32) -> String {
        let s = String(value, radix: 16, uppercase: true)
        return s.count >= 8 ? s : String(repeating: "0", count: 8 - s.count) + s
    }

    // MARK: - XDVDFS (.iso)

    enum XDVDFS {
        static let partitionOffsets: [UInt64] = [0, 0xFD90000, 0x2080000, 0x18300000]
        private static let magic = Data("MICROSOFT*XBOX*MEDIA".utf8)
        private static let sectorSize: UInt64 = 2048
        private static let maxDirectorySize = 8 << 20

        private struct Candidate {
            var isRootDefault: Bool
            var isDefault: Bool
            var depth: Int
            var name: String
            var sector: UInt32
            var size: Int
        }

        static func achievements(in url: URL) -> [Achievement]? {
            guard LocalFile.isRegularFile(url, followSymlinks: true),
                  let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }
            guard let fileSize = try? handle.seekToEnd(), fileSize >= 33 * sectorSize else { return nil }

            for base in partitionOffsets {
                guard let vol = read(handle, fileSize: fileSize, offset: base + 32 * sectorSize, count: Int(sectorSize)),
                      vol.prefix(20) == magic,
                      let rootSector = vol.u32LE(20),
                      let rootSizeU = vol.u32LE(24),
                      let rootSize = Int(exactly: rootSizeU),
                      rootSize > 0, rootSize <= maxDirectorySize else { continue }

                var candidates: [Candidate] = []
                var dirQueue: [(sector: UInt32, size: Int, depth: Int)] = [(rootSector, rootSize, 0)]
                var visitedDirs = Set<UInt32>()
                var totalEntries = 0

                while !dirQueue.isEmpty && totalEntries < 16_384 {
                    let dir = dirQueue.removeFirst()
                    guard visitedDirs.insert(dir.sector).inserted,
                          let table = read(handle, fileSize: fileSize, offset: base + UInt64(dir.sector) * sectorSize, count: dir.size) else {
                        continue
                    }
                    var stack = [0]
                    var visitedNodes = Set<Int>()
                    while let off = stack.popLast(), totalEntries < 16_384 {
                        guard off >= 0, off <= table.count - 14,
                              visitedNodes.insert(off).inserted,
                              let left = table.u16LE(off),
                              let right = table.u16LE(off + 2),
                              let sector = table.u32LE(off + 4),
                              let sizeU = table.u32LE(off + 8) else { continue }
                        let attr = table[table.startIndex + off + 12]
                        let nameLen = Int(table[table.startIndex + off + 13])
                        guard nameLen > 0, off + 14 + nameLen <= table.count,
                              let nameBytes = table.slice(off + 14, nameLen) else { continue }
                        totalEntries += 1

                        if left != 0 && left != 0xFFFF { stack.append(Int(left) * 4) }
                        if right != 0 && right != 0xFFFF { stack.append(Int(right) * 4) }

                        let name = String(decoding: nameBytes, as: UTF8.self)
                        if (attr & 0x10) != 0 {
                            if dir.depth < 6, let subSize = Int(exactly: sizeU), subSize > 0, subSize <= maxDirectorySize {
                                dirQueue.append((sector, subSize, dir.depth + 1))
                            }
                        } else if name.lowercased().hasSuffix(".xex"),
                                  let fileLen = Int(exactly: sizeU),
                                  fileLen >= 24, fileLen <= XboxGame.maxDecompressedSize {
                            let isDef = name.lowercased() == "default.xex"
                            candidates.append(Candidate(
                                isRootDefault: dir.depth == 0 && isDef,
                                isDefault: isDef,
                                depth: dir.depth,
                                name: name,
                                sector: sector,
                                size: fileLen
                            ))
                        }
                    }
                }

                candidates.sort { a, b in
                    if a.isRootDefault != b.isRootDefault { return a.isRootDefault }
                    if a.isDefault != b.isDefault { return a.isDefault }
                    if a.depth != b.depth { return a.depth < b.depth }
                    return a.name.localizedStandardCompare(b.name) == .orderedAscending
                }
                for cand in candidates {
                    guard let xex = read(handle, fileSize: fileSize, offset: base + UInt64(cand.sector) * sectorSize, count: cand.size) else { continue }
                    if let list = XboxGame.achievements(inXEX: xex), !list.isEmpty {
                        return list
                    }
                }
                return nil
            }
            return nil
        }

        private static func read(_ handle: FileHandle, fileSize: UInt64, offset: UInt64, count: Int) -> Data? {
            guard count > 0, offset <= fileSize, UInt64(count) <= fileSize - offset,
                  (try? handle.seek(toOffset: offset)) != nil,
                  let data = try? handle.read(upToCount: count), data.count == count else { return nil }
            return data
        }
    }

    // MARK: - Clean-room Microsoft LZX Decompressor

    /// Implements the public Microsoft LZX specification (MS-CAB / MS-PATCH):
    /// 16-bit little-endian MSB-first bitstream, verbatim/aligned/uncompressed blocks,
    /// sliding windows 32 KB..2 MB, and Intel E8 reverse translation.
    enum LZX {
        private static let frameSize = 32_768
        private static let lengthElements = 249
        private static let alignedElements = 8
        private static let pretreeElements = 20

        private static let slotCounts: [Int: Int] = [
            15: 30, 16: 32, 17: 34, 18: 36, 19: 38, 20: 42, 21: 50
        ]

        private static let extraBits: [Int] = {
            var out = [Int](repeating: 0, count: 51)
            for i in 4..<36 { out[i] = (i / 2) - 1 }
            for i in 36..<51 { out[i] = 17 }
            return out
        }()

        private static let positionBase: [Int] = {
            var out = [Int](repeating: 0, count: 51)
            var base = 0
            for i in 0..<51 {
                out[i] = base
                base += 1 << extraBits[i]
            }
            return out
        }()

        static func decompress(_ input: Data, windowBits: Int, outputSize: Int) -> Data? {
            guard let numSlots = slotCounts[windowBits],
                  outputSize >= 0, outputSize <= XboxGame.maxDecompressedSize else { return nil }
            if outputSize == 0 { return Data() }

            let windowSize = 1 << windowBits
            let windowMask = windowSize - 1
            let mainElements = 256 + 8 * numSlots

            var reader = BitReader(Array(input))
            var window = [UInt8](repeating: 0, count: windowSize)
            var windowPos = 0

            var r0 = 1, r1 = 1, r2 = 1
            var mainLens = [UInt8](repeating: 0, count: mainElements)
            var lengthLens = [UInt8](repeating: 0, count: lengthElements)
            var mainTree = HuffmanTable.empty
            var lengthTree = HuffmanTable.empty
            var alignedTree = HuffmanTable.empty

            guard let intelFlag = reader.readBits(1) else { return nil }
            var intelFileSize: Int32 = 0
            if intelFlag == 1 {
                guard let hi = reader.readBits(16), let lo = reader.readBits(16) else { return nil }
                intelFileSize = Int32(bitPattern: (hi << 16) | lo)
            }
            var intelStarted = false
            var framesRead = 0

            var blockType = 0
            var blockRemaining = 0
            var uncompressedOdd = false

            var output = Data()
            output.reserveCapacity(outputSize)

            while output.count < outputSize {
                let frameLen = min(frameSize, outputSize - output.count)
                let frameStart = windowPos
                var frameRemaining = frameLen

                while frameRemaining > 0 {
                    if blockRemaining == 0 {
                        guard let bt = reader.readBits(3),
                              let hi = reader.readBits(16),
                              let lo = reader.readBits(8) else { return nil }
                        let blen = Int((hi << 8) | lo)
                        guard (1...3).contains(bt), blen > 0 else { return nil }
                        blockType = Int(bt)
                        blockRemaining = blen
                        uncompressedOdd = (blen & 1) != 0

                        switch blockType {
                        case 2: // Aligned offset
                            var alignedLens = [UInt8](repeating: 0, count: alignedElements)
                            for i in 0..<alignedElements {
                                guard let v = reader.readBits(3) else { return nil }
                                alignedLens[i] = UInt8(v)
                            }
                            guard let t = HuffmanTable.build(lengths: alignedLens, maxBits: 7) else { return nil }
                            alignedTree = t
                            fallthrough
                        case 1: // Verbatim (and rest of Aligned)
                            guard readLengths(&reader, into: &mainLens, range: 0..<256),
                                  readLengths(&reader, into: &mainLens, range: 256..<mainElements),
                                  let mt = HuffmanTable.build(lengths: mainLens, maxBits: 16),
                                  readLengths(&reader, into: &lengthLens, range: 0..<lengthElements),
                                  let lt = HuffmanTable.build(lengths: lengthLens, maxBits: 16) else { return nil }
                            mainTree = mt
                            lengthTree = lt
                            if mainLens[0xE8] != 0 { intelStarted = true }
                        case 3: // Uncompressed
                            intelStarted = true
                            guard reader.alignForUncompressed(),
                                  let nr0 = reader.readLE32(),
                                  let nr1 = reader.readLE32(),
                                  let nr2 = reader.readLE32() else { return nil }
                            r0 = Int(nr0)
                            r1 = Int(nr1)
                            r2 = Int(nr2)
                        default:
                            return nil
                        }
                    }

                    var run = min(frameRemaining, blockRemaining)
                    if blockType == 3 {
                        guard reader.copyRawBytes(count: run, into: &window, at: windowPos) else { return nil }
                        windowPos += run
                        blockRemaining -= run
                        frameRemaining -= run
                        if blockRemaining == 0 && uncompressedOdd {
                            guard reader.skipRawByte() else { return nil }
                        }
                    } else {
                        while run > 0 {
                            guard let sym = mainTree.decode(&reader) else { return nil }
                            if sym < 256 {
                                window[windowPos] = UInt8(sym)
                                windowPos += 1
                                run -= 1
                                blockRemaining -= 1
                                frameRemaining -= 1
                            } else {
                                let m = sym - 256
                                var matchLen = (m & 7) + 2
                                let posSlot = m >> 3
                                guard posSlot < numSlots else { return nil }
                                if matchLen == 9 {
                                    guard let extra = lengthTree.decode(&reader) else { return nil }
                                    matchLen += extra
                                }
                                let matchOffset: Int
                                if posSlot == 0 {
                                    matchOffset = r0
                                } else if posSlot == 1 {
                                    matchOffset = r1
                                    r1 = r0
                                    r0 = matchOffset
                                } else if posSlot == 2 {
                                    matchOffset = r2
                                    r2 = r0
                                    r0 = matchOffset
                                } else {
                                    let eb = extraBits[posSlot]
                                    let base = positionBase[posSlot]
                                    let formatted: Int
                                    if blockType == 2 && eb >= 3 {
                                        let vBits = eb - 3
                                        let vVal: Int
                                        if vBits > 0 {
                                            guard let v = reader.readBits(vBits) else { return nil }
                                            vVal = Int(v) << 3
                                        } else {
                                            vVal = 0
                                        }
                                        guard let aVal = alignedTree.decode(&reader) else { return nil }
                                        formatted = base + vVal + aVal
                                    } else if eb > 0 {
                                        guard let v = reader.readBits(eb) else { return nil }
                                        formatted = base + Int(v)
                                    } else {
                                        formatted = base
                                    }
                                    matchOffset = formatted - 2
                                    r2 = r1
                                    r1 = r0
                                    r0 = matchOffset
                                }

                                guard matchOffset >= 1, matchOffset <= windowSize, matchLen <= run else { return nil }
                                var src = (windowPos - matchOffset) & windowMask
                                for _ in 0..<matchLen {
                                    window[windowPos] = window[src]
                                    windowPos += 1
                                    src = (src + 1) & windowMask
                                }
                                run -= matchLen
                                blockRemaining -= matchLen
                                frameRemaining -= matchLen
                            }
                        }
                    }
                }

                // Emit this 32 KB (or final) frame, reversing Intel E8 call translation when active.
                var frameBytes = Array(window[frameStart..<(frameStart + frameLen)])
                if framesRead < 32_768 && intelStarted && intelFileSize > 0 && frameLen > 10 {
                    let curPos = framesRead * frameSize
                    let limit = frameLen - 10
                    var i = 0
                    while i < limit {
                        if frameBytes[i] == 0xE8 {
                            let absOff = Int32(bitPattern:
                                UInt32(frameBytes[i + 1])
                                | (UInt32(frameBytes[i + 2]) << 8)
                                | (UInt32(frameBytes[i + 3]) << 16)
                                | (UInt32(frameBytes[i + 4]) << 24)
                            )
                            let cur = Int32(truncatingIfNeeded: curPos + i)
                            if absOff >= -cur && absOff < intelFileSize {
                                let rel = absOff >= 0 ? (absOff &- cur) : (absOff &+ intelFileSize)
                                let u = UInt32(bitPattern: rel)
                                frameBytes[i + 1] = UInt8(u & 0xFF)
                                frameBytes[i + 2] = UInt8((u >> 8) & 0xFF)
                                frameBytes[i + 3] = UInt8((u >> 16) & 0xFF)
                                frameBytes[i + 4] = UInt8((u >> 24) & 0xFF)
                            }
                            i += 5
                        } else {
                            i += 1
                        }
                    }
                }
                output.append(contentsOf: frameBytes)
                // Microsoft LZX pads each 32 KB frame to a 16-bit word boundary.
                if frameLen == frameSize {
                    let rem = reader.bitsLeft % 16
                    if rem != 0 { reader.drop(rem) }
                }
                framesRead += 1
                windowPos &= windowMask
            }

            return output
        }

        private static func readLengths(_ reader: inout BitReader, into lengths: inout [UInt8], range: Range<Int>) -> Bool {
            var preLens = [UInt8](repeating: 0, count: pretreeElements)
            for i in 0..<pretreeElements {
                guard let v = reader.readBits(4) else { return false }
                preLens[i] = UInt8(v)
            }
            guard let preTree = HuffmanTable.build(lengths: preLens, maxBits: 16) else { return false }
            var x = range.lowerBound
            while x < range.upperBound {
                guard let z = preTree.decode(&reader) else { return false }
                switch z {
                case 17:
                    guard let extra = reader.readBits(4) else { return false }
                    let run = Int(extra) + 4
                    guard x + run <= range.upperBound else { return false }
                    for i in x..<(x + run) { lengths[i] = 0 }
                    x += run
                case 18:
                    guard let extra = reader.readBits(5) else { return false }
                    let run = Int(extra) + 20
                    guard x + run <= range.upperBound else { return false }
                    for i in x..<(x + run) { lengths[i] = 0 }
                    x += run
                case 19:
                    guard let extra = reader.readBits(1),
                          let z2 = preTree.decode(&reader), z2 <= 16 else { return false }
                    let run = Int(extra) + 4
                    guard x + run <= range.upperBound else { return false }
                    let val = UInt8((Int(lengths[x]) - z2 + 17) % 17)
                    for i in x..<(x + run) { lengths[i] = val }
                    x += run
                case 0...16:
                    lengths[x] = UInt8((Int(lengths[x]) - z + 17) % 17)
                    x += 1
                default:
                    return false
                }
            }
            return true
        }

        private struct BitReader {
            let bytes: [UInt8]
            var pos = 0
            var bitBuf: UInt64 = 0
            var bitsLeft = 0

            init(_ bytes: [UInt8]) { self.bytes = bytes }

            @discardableResult
            mutating func fill(_ needed: Int) -> Bool {
                while bitsLeft < needed {
                    guard pos < bytes.count else { return false }
                    let word: UInt64
                    if pos + 1 < bytes.count {
                        word = UInt64(bytes[pos]) | (UInt64(bytes[pos + 1]) << 8)
                        pos += 2
                    } else {
                        word = UInt64(bytes[pos])
                        pos += 1
                    }
                    bitBuf |= word << (48 - bitsLeft)
                    bitsLeft += 16
                }
                return true
            }

            func peek(_ count: Int) -> Int {
                Int(bitBuf >> (64 - count))
            }

            mutating func drop(_ count: Int) {
                bitBuf <<= count
                bitsLeft -= count
            }

            mutating func readBits(_ count: Int) -> UInt32? {
                if count == 0 { return 0 }
                guard fill(count) else { return nil }
                let value = UInt32(bitBuf >> (64 - count))
                bitBuf <<= count
                bitsLeft -= count
                return value
            }

            /// Realigns from bit mode to byte mode for an uncompressed block (1..16 padding bits).
            mutating func alignForUncompressed() -> Bool {
                let fullWords = bitsLeft / 16
                let rem = bitsLeft % 16
                guard pos >= fullWords * 2 else { return false }
                pos -= fullWords * 2
                bitBuf = 0
                bitsLeft = 0
                if rem == 0 {
                    // Already on a 16-bit boundary: LZX inserts a 16-bit zero pad word.
                    guard pos + 2 <= bytes.count else { return false }
                    pos += 2
                }
                return true
            }

            mutating func readLE32() -> UInt32? {
                guard bitsLeft == 0, pos + 4 <= bytes.count else { return nil }
                let v = UInt32(bytes[pos])
                    | (UInt32(bytes[pos + 1]) << 8)
                    | (UInt32(bytes[pos + 2]) << 16)
                    | (UInt32(bytes[pos + 3]) << 24)
                pos += 4
                return v
            }

            mutating func copyRawBytes(count: Int, into dest: inout [UInt8], at destOffset: Int) -> Bool {
                guard bitsLeft == 0, pos + count <= bytes.count, destOffset + count <= dest.count else { return false }
                for i in 0..<count { dest[destOffset + i] = bytes[pos + i] }
                pos += count
                return true
            }

            mutating func skipRawByte() -> Bool {
                guard bitsLeft == 0, pos < bytes.count else { return false }
                pos += 1
                return true
            }
        }

        private struct HuffmanTable {
            static let fastBits = 11
            static let empty = HuffmanTable(maxBits: 0, fast: [], counts: [], firstCode: [], firstIndex: [], symbols: [])

            let maxBits: Int
            let fast: [UInt32]       // (symbol << 5) | bitLength; 0 means fallback to slow path
            let counts: [Int]
            let firstCode: [Int]
            let firstIndex: [Int]
            let symbols: [Int]

            static func build(lengths: [UInt8], maxBits: Int) -> HuffmanTable? {
                var counts = [Int](repeating: 0, count: maxBits + 1)
                var maxLen = 0
                for l in lengths {
                    let len = Int(l)
                    guard len <= maxBits else { return nil }
                    if len > 0 {
                        counts[len] += 1
                        if len > maxLen { maxLen = len }
                    }
                }
                if maxLen == 0 { return .empty }

                var left = 1
                for len in 1...maxLen {
                    left <<= 1
                    left -= counts[len]
                    if left < 0 { return nil } // over-subscribed code space
                }

                var firstCode = [Int](repeating: 0, count: maxLen + 1)
                var firstIndex = [Int](repeating: 0, count: maxLen + 1)
                var code = 0
                var index = 0
                for len in 1...maxLen {
                    firstCode[len] = code
                    firstIndex[len] = index
                    code = (code + counts[len]) << 1
                    index += counts[len]
                }

                var nextIndex = firstIndex
                var symbols = [Int](repeating: 0, count: index)
                for (sym, l) in lengths.enumerated() where l > 0 {
                    let len = Int(l)
                    symbols[nextIndex[len]] = sym
                    nextIndex[len] += 1
                }

                let tableBits = min(fastBits, maxLen)
                var fast = [UInt32](repeating: 0, count: 1 << tableBits)
                var c = 0
                var idx = 0
                for len in 1...min(tableBits, maxLen) {
                    let shift = tableBits - len
                    let fillCount = 1 << shift
                    for _ in 0..<counts[len] {
                        let entry = (UInt32(symbols[idx]) << 5) | UInt32(len)
                        let base = c << shift
                        for k in 0..<fillCount { fast[base + k] = entry }
                        c += 1
                        idx += 1
                    }
                    c <<= 1
                }

                return HuffmanTable(maxBits: maxLen, fast: fast, counts: counts, firstCode: firstCode, firstIndex: firstIndex, symbols: symbols)
            }

            func decode(_ reader: inout BitReader) -> Int? {
                guard maxBits > 0 else { return nil }
                let tableBits = min(Self.fastBits, maxBits)
                if reader.bitsLeft >= tableBits || reader.fill(tableBits) {
                    let entry = fast[reader.peek(tableBits)]
                    if entry != 0 {
                        reader.drop(Int(entry & 0x1F))
                        return Int(entry >> 5)
                    }
                }
                var code = 0
                for len in 1...maxBits {
                    guard let bit = reader.readBits(1) else { return nil }
                    code = (code << 1) | Int(bit)
                    let diff = code - firstCode[len]
                    if diff >= 0 && diff < counts[len] {
                        return symbols[firstIndex[len] + diff]
                    }
                }
                return nil
            }
        }
    }
}

private extension Data {
    func u16BE(_ offset: Int) -> UInt16? {
        guard offset >= 0, count - offset >= 2 else { return nil }
        let i = startIndex + offset
        return (UInt16(self[i]) << 8) | UInt16(self[i + 1])
    }

    func u32BE(_ offset: Int) -> UInt32? {
        guard offset >= 0, count - offset >= 4 else { return nil }
        let i = startIndex + offset
        return (UInt32(self[i]) << 24) | (UInt32(self[i + 1]) << 16)
            | (UInt32(self[i + 2]) << 8) | UInt32(self[i + 3])
    }

    func u64BE(_ offset: Int) -> UInt64? {
        guard let hi = u32BE(offset), let lo = u32BE(offset + 4) else { return nil }
        return (UInt64(hi) << 32) | UInt64(lo)
    }

    func u16LE(_ offset: Int) -> UInt16? {
        guard offset >= 0, count - offset >= 2 else { return nil }
        let i = startIndex + offset
        return UInt16(self[i]) | (UInt16(self[i + 1]) << 8)
    }

    func u32LE(_ offset: Int) -> UInt32? {
        guard offset >= 0, count - offset >= 4 else { return nil }
        let i = startIndex + offset
        return UInt32(self[i]) | (UInt32(self[i + 1]) << 8)
            | (UInt32(self[i + 2]) << 16) | (UInt32(self[i + 3]) << 24)
    }

    func slice(_ offset: Int, _ length: Int) -> Data? {
        guard offset >= 0, length >= 0, length <= count - offset else { return nil }
        let start = startIndex + offset
        return self[start..<(start + length)]
    }
}
