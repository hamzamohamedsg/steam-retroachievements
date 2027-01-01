import Foundation

/// Asks GitHub for the latest release. Never throws: no network, rate limits and odd replies all mean "no update".
public enum UpdateChecker {
    /// Keep in step with CFBundleShortVersionString in Resources/Info.plist (UpdateCheckerTests checks).
    public static let currentVersion = "0.1.21"

    /// The release page when a newer version than `current` is out, otherwise nil.
    public static func newerRelease(current: String = currentVersion, transport: HTTPTransport = URLSessionTransport()) async -> (version: String, page: URL)? {
        guard let release = await latest(transport: transport),
              let page = URL(string: release.html_url), page.host == "github.com", Updater.isAllowedDownload(page),
              page.path.hasPrefix("/hamzamohamedsg/steam-retroachievements/"),
              isNewer(release.tag_name, than: current) else { return nil }
        return (release.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV")), page)
    }

    static func latest(transport: HTTPTransport) async -> Release? {
        let api = URL(string: "https://api.github.com/repos/hamzamohamedsg/steam-retroachievements/releases/latest")!
        guard let (data, status) = try? await transport.get(api), status == 200 else { return nil }
        return try? JSONDecoder().decode(Release.self, from: data)
    }

    // Asset fields are optional so an odd asset can't lose the update notice.
    struct Asset: Decodable { let name: String?; let browser_download_url: String?; let digest: String? }
    struct Release: Decodable { let tag_name: String; let html_url: String; let assets: [Asset]? }

    /// Compares dotted numbers ("v0.1.10" > "0.1.9"). A tag that isn't numbers counts as not newer.
    static func isNewer(_ tag: String, than current: String) -> Bool {
        func parts(_ s: String) -> [Int]? {
            let version = s.dropFirst(s.first == "v" || s.first == "V" ? 1 : 0)
            let fields = version.split(separator: ".", omittingEmptySubsequences: false)
            var result: [Int] = []
            for field in fields {
                guard field.allSatisfy({ $0.isASCII && $0.isNumber }), let number = Int(field) else { return nil }
                result.append(number)
            }
            return result.isEmpty ? nil : result
        }
        guard let a = parts(tag), let b = parts(current) else { return false }
        for i in 0..<max(a.count, b.count) {
            let (x, y) = (i < a.count ? a[i] : 0, i < b.count ? b[i] : 0)
            if x != y { return x > y }
        }
        return false
    }
}
