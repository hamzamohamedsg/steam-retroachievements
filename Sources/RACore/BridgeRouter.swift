import Foundation

public protocol BridgeHandling: Sendable {
    /// `params` and the result are JSON.
    func handle(method: String, params: Data) async throws -> Data
}

/// Turns a `__sra_send` payload into the JS that delivers the reply: `window.__sra.receive({id, result|error})`.
public struct BridgeRouter: Sendable {
    let handler: BridgeHandling
    public init(handler: BridgeHandling) { self.handler = handler }

    public func respond(to payload: String) async -> String? {
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: Any],
              let id = obj["id"] as? Int, let method = obj["method"] as? String,
              let arguments = (obj["params"] ?? [:]) as? [String: Any],
              let params = try? JSONSerialization.data(withJSONObject: arguments) else { return nil }
        do {
            let result = try await handler.handle(method: method, params: params)
            return "window.__sra.receive({\"id\":\(id),\"result\":\(String(decoding: result, as: UTF8.self))})"
        } catch {
            // Only our own error names reach the page; other errors' descriptions can carry URLs with the API key.
            let text = (error as? RAError).map { "\($0)" }
                ?? (error as? SteamGridDBError).map { "\($0)" }
                ?? (error as? CommunityAchievements.Failure).map { "community:\($0)" }
                ?? "internal error"
            let encoded = (try? JSONEncoder().encode(text)) ?? Data("\"internal error\"".utf8)
            let message = String(decoding: encoded, as: UTF8.self)
            return "window.__sra.receive({\"id\":\(id),\"error\":\(message)})"
        }
    }

    /// Links from the page may only open RetroAchievements itself, its guides on GitHub, RPCS3's site, forum and wiki, and RecompLauncher game pages (a trust boundary: the page is Steam's).
    public static func isAllowedExternalURL(_ s: String) -> Bool {
        let recomp = "https://recomplauncher.com/game/"
        if s.hasPrefix(recomp) { return !s.contains("..") && RecompLauncher.validID(String(s.dropFirst(recomp.count))) }
        guard let c = URLComponents(string: s) else { return false }
        guard c.scheme == "https", c.user == nil, c.password == nil, c.port == nil || c.port == 443 else { return false }
        return ["retroachievements.org", "rpcs3.net", "forums.rpcs3.net", "wiki.rpcs3.net"].contains(c.host)
            || (c.host == "github.com" && c.path.hasPrefix("/RetroAchievements/") && !c.path.contains(".."))
    }
}
