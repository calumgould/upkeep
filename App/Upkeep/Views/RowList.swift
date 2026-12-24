import SwiftUI

struct RowList<Item: Identifiable, Content: View>: View {
    let items: [Item]
    @ViewBuilder let content: (Item) -> Content

    var body: some View {
        VStack(spacing: 0) {
            ForEach(items) { item in
                if item.id != items.first?.id {
                    Divider().padding(.horizontal, Dimens.Spacing.row)
                }

                content(item)
            }
        }
        .padding(Dimens.Spacing.compact)
        .card()
    }
}
