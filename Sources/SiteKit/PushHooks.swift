import Foundation

/// "Before push" processing: edits made to the chosen posts when the user commits and pushes in one step.
/// Like a pre-push hook in spirit, but it runs before the commit is made, so it can change the posts.
struct PushHooks: Codable, Equatable {
    /// Remove `draft: true` so the post is published
    var removeDraft = true
    /// Set `date` to the push time for posts published for the first time by this push
    var setPublishDate = true
}

struct PushHookAction: Equatable, Identifiable {
    let path: String
    let title: String
    var removesDraft: Bool
    var newDate: Date?

    var id: String { path }
    var isEmpty: Bool { !removesDraft && newDate == nil }
}

extension BlogWorkspace {
    /// What the hooks would do to each post in `paths`, at time `now`. Empty actions are left out.
    func plannedHookActions(posts paths: [String], hooks: PushHooks, now: Date) -> [PushHookAction] {
        paths.compactMap { path in
            guard let fm = try? frontMatter(of: path) else { return nil }
            let isDraft = fm.bool(profile.draftKey) == true
            let removesDraft = hooks.removeDraft && isDraft
            let publishedAfter = !isDraft || removesDraft
            let action = PushHookAction(
                path: path, title: fm.string("title") ?? path, removesDraft: removesDraft,
                newDate: hooks.setPublishDate && publishedAfter && !isPublishedOnServer(path) ? now : nil)
            return action.isEmpty ? nil : action
        }
    }

    func applyHookActions(_ actions: [PushHookAction]) throws {
        for action in actions {
            try updateFrontMatter(of: action.path) { fm in
                if action.removesDraft { fm.remove(profile.draftKey) }
                if let date = action.newDate { fm.setRaw("date", raw: PostDate.format(date)) }
            }
        }
    }

    /// Whether the server's branch (as last fetched) has this post and it is not a draft there.
    func isPublishedOnServer(_ path: String) -> Bool {
        guard let remoteHead, let entry = try? local.files(commit: remoteHead)[path], let data = local.blobData(entry.blob),
              let fm = try? FrontMatter(parsing: String(decoding: data, as: UTF8.self)) else { return false }
        return fm.bool(profile.draftKey) != true
    }
}
