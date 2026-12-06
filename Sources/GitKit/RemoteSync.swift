import Foundation

/// Fetch and push between a `LocalRepository` and one remote, the way Letterpush uses them:
/// remote branches are kept as refs/remotes/origin/<branch>, and large blobs are left on the server.
struct RemoteSync {
    let local: LocalRepository
    let client: SmartHTTPClient
    /// Partial-clone filter for fetches; nil fetches everything
    var filter: String? = "blob:limit=100k"
    /// Receives one line per step (for the log on screen)
    var log: (String) -> Void = { _ in }

    static func remoteRef(_ branch: String) -> String { "refs/remotes/origin/\(branch)" }

    /// Brings `branches` (those that exist on the server) up to date. Returns their tips (branch → object ID).
    @discardableResult
    func fetch(branches: [String]) async throws -> [String: ObjectID] {
        let started = Date()
        let capabilities = try await client.uploadPackCapabilities()
        let fetchCapability = capabilities.first { $0.hasPrefix("fetch=") } ?? ""
        let canFilter = fetchCapability.split(separator: "=").last?.split(separator: " ").contains("filter") ?? false
        if filter != nil, !canFilter { log("The server does not support filters: fetching everything") }

        let refs = try await client.listRefs()
        var tips: [String: ObjectID] = [:]
        for branch in branches {
            if let tip = refs["refs/heads/\(branch)"] { tips[branch] = tip }
        }
        let wants = Array(Set(tips.values.filter { !local.hasObject($0) }))
        if wants.isEmpty {
            log("Already up to date (\(tips.keys.sorted().joined(separator: ", ")))")
        } else {
            let haves = local.referenceTargets(prefix: "refs/remotes/origin/")
            let result = try await client.fetch(wants: wants, haves: haves, filter: canFilter ? filter : nil)
            let count = try local.indexPack(result.pack)
            log(String(format: "Fetched %d objects, %.2f MB in %.1f s", count, Double(result.pack.count) / 1_000_000,
                       Date().timeIntervalSince(started)))
        }
        for (branch, tip) in tips {
            try local.setReference(Self.remoteRef(branch), to: tip)
        }
        return tips
    }

    /// Pushes commit `tip` to `branch`. `expectedOld` is the branch tip the commit was made on
    /// (zeroObjectID to create the branch); the push is refused if the server's branch has moved since.
    func push(tip: ObjectID, to branch: String, expectedOld: ObjectID) async throws {
        let started = Date()
        let (refs, _) = try await client.receivePackRefs()
        let ref = "refs/heads/\(branch)"
        let current = refs[ref] ?? zeroObjectID
        guard current == expectedOld else {
            throw GitError.remote("\(branch) moved on the server (\(current.prefix(7))). Fetch and commit again")
        }
        // Leave out every object the server already has through any of its branches
        let (pack, objectCount) = try local.packForPush(tip: tip, hiding: Array(refs.values))
        let result = try await client.push(ref: ref, old: current, new: tip, pack: pack)
        guard result.unpackOK, result.refStatus.allSatisfy({ $0.hasPrefix("ok ") }) else {
            throw GitError.remote((result.refStatus + result.progress).joined(separator: "\n"))
        }
        try local.setReference(Self.remoteRef(branch), to: tip)
        log(String(format: "Pushed %d objects, %.0f KB to %@ in %.1f s", objectCount, Double(pack.count) / 1000, branch,
                   Date().timeIntervalSince(started)))
    }
}
