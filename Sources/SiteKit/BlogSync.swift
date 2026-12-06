import Foundation

/// Pull and push for a `BlogWorkspace`: fetch the branch, bring it into the local branch, and send local commits.
struct BlogSync {
    let workspace: BlogWorkspace
    let remote: RemoteSync

    /// Fetches the branch and integrates it (fast-forward or replaying local commits).
    func pull(resolutions: [String: BlogWorkspace.Resolution] = [:]) async throws -> BlogWorkspace.IntegrationResult {
        let fetched = try await remote.fetch(branches: [workspace.branch])
        return try workspace.integrate(remoteTip: fetched.tips[workspace.branch], resolutions: resolutions)
    }

    enum PushOutcome: Equatable {
        /// Number of commits pushed (0: nothing to push)
        case pushed(commits: Int)
        /// The server's branch has changes that conflict; nothing was pushed
        case conflicts([BlogWorkspace.Conflict])
    }

    /// Pulls first (so local commits sit on top of the server's branch), then pushes. If the server's branch moves
    /// between the two, pulls and pushes once more.
    func push(resolutions: [String: BlogWorkspace.Resolution] = [:]) async throws -> PushOutcome {
        for attempt in 0..<2 {
            if case let .conflicts(conflicts) = try await pull(resolutions: resolutions) { return .conflicts(conflicts) }
            guard let head = workspace.head, head != workspace.remoteHead else { return .pushed(commits: 0) }
            let count = try workspace.unpushedCommits().count
            do {
                try await remote.push(tip: head, to: workspace.branch, expectedOld: workspace.remoteHead ?? zeroObjectID)
                return .pushed(commits: count)
            } catch RemoteSync.PushError.remoteMoved where attempt == 0 {
                continue
            }
        }
        throw RemoteSync.PushError.rejected("The branch on the server keeps changing. Try again.")
    }
}
