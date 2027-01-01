import Foundation
#if os(Windows)
import WinSDK
#endif

/// The empty file that makes Steam serve its DevTools port on 127.0.0.1.
public struct DebugMarker: Sendable {
    /// Steam's install folder: it reads the marker from there at launch. On Linux there can be several (native, Flatpak, Snap),
    /// and nothing tells which one the user starts, so every one that exists gets the marker.
    public static var defaultDirectories: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        #if os(macOS)
        return [home.appendingPathComponent("Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS")]
        #elseif os(Windows)
        let reg = runProcess("C:\\Windows\\System32\\reg.exe", ["query", "HKCU\\Software\\Valve\\Steam", "/v", "SteamPath"]).output
        let path = reg.components(separatedBy: "REG_SZ").dropFirst().first?.trimmingCharacters(in: .whitespacesAndNewlines)
        return [URL(fileURLWithPath: path.flatMap { $0.isEmpty ? nil : $0 } ?? "C:\\Program Files (x86)\\Steam")]
        #else
        return linuxDirectories(home: home)
        #endif
    }

    /// ~/.steam/steam links to the native install (in ~/.steam/debian-installation with Debian's package).
    public static func linuxDirectories(home: URL) -> [URL] {
        let candidates = [".steam/steam", ".local/share/Steam", ".steam/debian-installation", ".var/app/com.valvesoftware.Steam/.local/share/Steam",
                          "snap/steam/common/.local/share/Steam"].map(home.appendingPathComponent)
        var seen = Set<String>()
        let found = candidates.filter { FileManager.default.fileExists(atPath: $0.path) && seen.insert($0.resolvingSymlinksInPath().path).inserted }
        return found.isEmpty ? [candidates[0]] : found
    }

    public let urls: [URL]

    public init(directories: [URL] = DebugMarker.defaultDirectories) {
        urls = directories.map { $0.appendingPathComponent(".cef-enable-remote-debugging") }
    }

    public func exists() -> Bool { urls.allSatisfy { FileManager.default.fileExists(atPath: $0.path) } }

    /// Writes it everywhere it's missing; one folder that can't be written doesn't keep the others from getting it.
    public func ensure() throws {
        var failure: Error?
        for url in urls where !FileManager.default.fileExists(atPath: url.path) {
            do { try Data().write(to: url) } catch { failure = error }
        }
        if let failure { throw failure }
    }

    public func remove() throws {
        var failure: Error?
        for url in urls where FileManager.default.fileExists(atPath: url.path) {
            do { try FileManager.default.removeItem(at: url) } catch { failure = error }
        }
        if let failure { throw failure }
    }

    /// The first one's; any later ones belong to other Steam installs, and a port that answers settles it anyway.
    /// Falls back to the modification date where the file system keeps no creation date; the file is never written after creation.
    public var createdAt: Date? {
        let attrs = urls.lazy.compactMap { try? FileManager.default.attributesOfItem(atPath: $0.path) }.first
        return (attrs?[.creationDate] ?? attrs?[.modificationDate]) as? Date
    }
}

/// Runs a program to completion and returns its exit status and standard output; status -1 if it couldn't start.
@discardableResult
public func runProcess(_ exe: String, _ args: [String]) -> (status: Int32, output: String) {
    let (status, data) = runProcessData(exe, args)
    return (status, String(decoding: data, as: UTF8.self))
}

#if os(Windows)
/// Foundation's Process gives a console program (tasklist, reg, tar) a console window of its own when the parent has none,
/// as this windowless app hasn't: every Steam check flashed one. CREATE_NO_WINDOW runs it hidden.
public func runProcessData(_ exe: String, _ args: [String], directory: URL? = nil) -> (status: Int32, output: Data) {
    var readEnd: HANDLE?, writeEnd: HANDLE?, pi = PROCESS_INFORMATION()
    let cwd = directory.flatMap { $0.withUnsafeFileSystemRepresentation { $0.map { String(cString: $0) } } }
    let started: Bool = {
        guard CreatePipe(&readEnd, &writeEnd, nil, 0) else { return false }
        defer { CloseHandle(writeEnd) }
        SetHandleInformation(writeEnd, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT)
        // The child gets that end alone. By default it inherits every inheritable handle here, Foundation opens files
        // inheritable, and a child holding an atomic write's temp file makes the rename fail (error 32), which callers `try?` away.
        // The list also keeps another launch's child from holding this pipe open.
        var size: SIZE_T = 0
        InitializeProcThreadAttributeList(nil, 1, 0, &size)
        guard size > 0 else { return false }
        let memory = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
        defer { memory.deallocate() }
        let list = OpaquePointer(memory)
        guard InitializeProcThreadAttributeList(list, 1, 0, &size) else { return false }
        defer { DeleteProcThreadAttributeList(list) }
        let inherited = UnsafeMutablePointer<HANDLE?>.allocate(capacity: 1)  // the list points at it until CreateProcessW
        inherited.initialize(to: writeEnd)
        defer {
            inherited.deinitialize(count: 1)
            inherited.deallocate()
        }
        let handleList: DWORD_PTR = 0x0002_0002  // PROC_THREAD_ATTRIBUTE_HANDLE_LIST, a macro Swift doesn't import
        guard UpdateProcThreadAttribute(list, 0, handleList, inherited, SIZE_T(MemoryLayout<HANDLE?>.size), nil, nil) else { return false }
        var si = STARTUPINFOEXW()
        si.StartupInfo.cb = DWORD(MemoryLayout<STARTUPINFOEXW>.size)
        si.StartupInfo.dwFlags = STARTF_USESTDHANDLES
        si.StartupInfo.hStdOutput = writeEnd  // no stdin or stderr: these programs read nothing, and their errors aren't needed
        si.lpAttributeList = list
        let flags = DWORD(CREATE_NO_WINDOW) | DWORD(EXTENDED_STARTUPINFO_PRESENT)
        var commandLine = Array(windowsCommandLine([exe] + args).utf16) + [0]
        return withUnsafeMutablePointer(to: &si) { $0.withMemoryRebound(to: STARTUPINFOW.self, capacity: 1) { startup in
            commandLine.withUnsafeMutableBufferPointer { line in
                withWide(cwd) { CreateProcessW(nil, line.baseAddress, nil, nil, true, flags, nil, $0, startup, &pi) }
            }
        } }
    }()
    defer { if let readEnd { CloseHandle(readEnd) } }
    guard started else { return (-1, Data()) }
    defer { CloseHandle(pi.hProcess); CloseHandle(pi.hThread) }
    var out = Data(), buffer = [UInt8](repeating: 0, count: 65_536), count: DWORD = 0
    while ReadFile(readEnd, &buffer, DWORD(buffer.count), &count, nil), count > 0 { out.append(contentsOf: buffer[..<Int(count)]) }
    WaitForSingleObject(pi.hProcess, WinSDK.INFINITE)
    var code: DWORD = 0
    GetExitCodeProcess(pi.hProcess, &code)
    return (Int32(bitPattern: code), out)
}

private func withWide<R>(_ s: String?, _ body: (UnsafePointer<WCHAR>?) -> R) -> R {
    guard let s else { return body(nil) }
    return s.withCString(encodedAs: UTF16.self, body)
}
#else
public func runProcessData(_ exe: String, _ args: [String], directory: URL? = nil) -> (status: Int32, output: Data) {
    let p = Process(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: exe)
    p.arguments = args
    p.currentDirectoryURL = directory
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch {
        try? out.fileHandleForReading.close()
        try? out.fileHandleForWriting.close()
        return (-1, Data())
    }
    defer { try? out.fileHandleForReading.close() }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, data)
}
#endif

/// The Run value that starts a program at login. Foundation gives paths with forward slashes, and Windows skips such a value without a word.
public func windowsRunCommand(_ executable: String) -> String {
    "\"\(executable.replacingOccurrences(of: "/", with: "\\"))\""
}

/// One command line from arguments, quoted so a Windows program splits it back the same way (CommandLineToArgvW's rules).
func windowsCommandLine(_ args: [String]) -> String {
    args.map { arg in
        guard arg.isEmpty || arg.contains(where: { $0 == " " || $0 == "\t" || $0 == "\"" }) else { return arg }
        var out = "\"", backslashes = 0
        for ch in arg {
            if ch == "\\" { backslashes += 1; continue }
            // Backslashes count only before a quote: doubled there, plus one to escape the quote.
            out += String(repeating: "\\", count: ch == "\"" ? backslashes * 2 + 1 : backslashes) + String(ch)
            backslashes = 0
        }
        return out + String(repeating: "\\", count: backslashes * 2) + "\""
    }.joined(separator: " ")
}
