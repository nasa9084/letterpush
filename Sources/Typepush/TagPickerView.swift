import SwiftUI

/// Chooses a post's tags from the tags used across the site, or adds new ones.
struct TagPickerView: View {
    @Environment(AppModel.self) private var model
    let path: String
    @State private var search = ""
    @State private var allTags: [(tag: String, count: Int)] = []

    var body: some View {
        List {
            if !selected.isEmpty {
                Section("付いているタグ") {
                    ForEach(selected, id: \.self) { tag in
                        HStack {
                            Text(tag)
                            Spacer()
                            Button { toggle(tag) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("\(tag) を外す")
                        }
                    }
                }
            }
            Section {
                if let newTag {
                    Button {
                        toggle(newTag)
                        search = ""
                    } label: {
                        VStack(alignment: .leading) {
                            Label("『\(newTag)』を新しいタグとして追加", systemImage: "plus")
                            if let similar = caseVariant(of: newTag) {
                                Text("（\(similar) と表記違い）").font(.caption).foregroundStyle(.orange)
                            }
                        }
                    }
                    .accessibilityIdentifier("tag-add-new")
                }
                ForEach(matching, id: \.tag) { item in
                    Button { toggle(item.tag) } label: {
                        HStack {
                            Text(item.tag).foregroundStyle(.primary)
                            Spacer()
                            Text(verbatim: "\(item.count)").font(.caption).foregroundStyle(.secondary)
                            if selected.contains(item.tag) { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                    }
                }
            } header: {
                Text("タグ")
            }
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "探す・新しく追加")
        .textInputAutocapitalization(.never)
        .navigationTitle("タグ")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { allTags = (try? model.workspace?.tagCounts()) ?? [] }
    }

    private var selected: [String] {
        let tags = model.post(path)?.tags ?? []
        return tags.filter { $0 != model.config?.profile.placeholderTag }
    }

    /// Existing tags matching the search (case-insensitive), case variants of the search first
    private var matching: [(tag: String, count: Int)] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return allTags }
        let hits = allTags.filter { $0.tag.localizedCaseInsensitiveContains(query) }
        return hits.filter { $0.tag.caseInsensitiveCompare(query) == .orderedSame } + hits.filter { $0.tag.caseInsensitiveCompare(query) != .orderedSame }
    }

    /// The search text, when no existing tag is exactly it
    private var newTag: String? {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty, !allTags.contains(where: { $0.tag == query }), !selected.contains(query) else { return nil }
        return query
    }

    private func caseVariant(of tag: String) -> String? {
        allTags.first { $0.tag != tag && $0.tag.caseInsensitiveCompare(tag) == .orderedSame }?.tag
    }

    private func toggle(_ tag: String) {
        var tags = selected
        if let index = tags.firstIndex(of: tag) { tags.remove(at: index) } else { tags.append(tag) }
        let placeholder = model.config?.profile.placeholderTag
        model.perform { workspace in
            try workspace.setTags(tags.isEmpty ? placeholder.map { [$0] } ?? [] : tags, of: path)
        }
    }
}
