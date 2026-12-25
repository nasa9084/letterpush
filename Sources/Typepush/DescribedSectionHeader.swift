import SwiftUI

/// The header of a form section with its explanation right under the title, before the rows.
/// Sections without a title keep their explanation in the footer, and so do errors
struct DescribedSectionHeader: View {
    let title: Text
    let description: Text

    init(_ title: Text, description: Text) {
        self.title = title
        self.description = description
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            title
            description
                .font(.footnote)
                .fontWeight(.regular)
        }
        // Before iOS 26, headers show Latin letters in capitals
        .textCase(nil)
    }
}
