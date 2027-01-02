import Foundation

/// Steam's UI is a Vite bundle since client 1797451042 (2026-12-16): its modules can't be listed from a script the way webpack's could,
/// and some objects `steam/inject.js` needs aren't exported at all. DevTools can see both (docs/steam-internals.md Q21).
extension SteamConnection {
    /// Loads Steam's own module objects into `window.__sra_modules` and returns a function from each module.
    /// The chunks are already running, so `import` only hands back what they export. The one with the most exports, Steam's app, comes first.
    nonisolated static let listModules = """
        (async () => {
          const urls = new Set([...document.querySelectorAll('link[rel="modulepreload"], script[type="module"]')].map((n) => n.href || n.src).filter(Boolean));
          const loaded = await Promise.all([...urls].map((u) => import(u).then((m) => ({ ...m })).catch(() => ({}))));
          window.__sra_modules = loaded;
          return loaded.map((m) => Object.values(m)).sort((a, b) => b.length - a.length).map((m) => m.find((v) => typeof v === "function")).filter(Boolean);
        })()
        """

    /// Runs on a function's scope list: adds the achievements store, the overlay toolbar's table, React and its element factory to the modules when they're in there, and returns which were.
    nonisolated static let pickUnexported = """
        function () {
          const found = {};
          for (const scope of Array.from(this)) {
            const vars = scope?.object;
            if (!vars || vars === window) continue;
            for (const name of Object.getOwnPropertyNames(vars)) {
              try {
                const v = vars[name];
                if (!v || typeof v !== "object") continue;
                if (typeof v.m_mapMyAchievements?.has === "function") found.store = v;  // MobX's descriptor cache has the key too, without a map
                if (typeof v.Achievements?.buttonVisible === "function") found.toolbar = v;
                if (typeof v.jsx === "function" && typeof v.jsxs === "function") found.jsx ??= v;
                if (typeof v.createElement === "function" && typeof v.useState === "function") found.react ??= v;
              } catch (_) {}
            }
          }
          window.__sra_modules.push(found);
          return Object.keys(found);
        }
        """

    /// Without these the panel and buttons still draw, so a failure is only reported.
    func exposeModules() async {
        let group = "sra-\(UUID().uuidString)"
        do {
            let list = try await remote("Runtime.evaluate", ["expression": Self.listModules, "awaitPromise": true, "objectGroup": group])["objectId"] as? String ?? ""
            let functions = try await call("Runtime.getProperties", ["objectId": list, "ownProperties": true])["result"] as? [[String: Any]] ?? []
            let ids = functions.filter { Int($0["name"] as? String ?? "") != nil }.compactMap { ($0["value"] as? [String: Any])?["objectId"] as? String }
            var missing: Set = ["store", "toolbar", "jsx", "react"]
            for id in ids where !missing.isEmpty {
                let internals = try await call("Runtime.getProperties", ["objectId": id, "ownProperties": true])["internalProperties"] as? [[String: Any]] ?? []
                guard let scopes = internals.first(where: { $0["name"] as? String == "[[Scopes]]" })?["value"] as? [String: Any],
                      let scopesId = scopes["objectId"] as? String else { continue }
                let picked = try await remote("Runtime.callFunctionOn", ["objectId": scopesId, "functionDeclaration": Self.pickUnexported, "returnByValue": true])
                missing.subtract(picked["value"] as? [String] ?? [])
            }
            if !missing.isEmpty { onError?("Not found in Steam's modules: \(missing.sorted().joined(separator: ", "))") }
        } catch {
            onError?("Steam's modules not found: \(error)")
        }
        _ = try? await call("Runtime.releaseObjectGroup", ["objectGroup": group])
    }

    /// A call's remote object. A script that threw answers with its error as the object, so that has to be checked.
    private func remote(_ method: String, _ params: [String: Any]) async throws -> [String: Any] {
        let res = try await call(method, params)
        if let ex = res["exceptionDetails"] as? [String: Any] {
            throw SteamError.evaluation(((ex["exception"] as? [String: Any])?["description"] as? String) ?? "\(ex)")
        }
        return res["result"] as? [String: Any] ?? [:]
    }
}
