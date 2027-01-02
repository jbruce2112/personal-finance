import SwiftUI

/// One column of a table.
struct Column<Row> {
    let title: String
    /// Nil to take the room the others leave.
    var width: CGFloat? = nil
    var isNumber = false
    let key: (Row) -> SortKey
    let cell: (Row) -> AnyView

    init(_ title: String, width: CGFloat? = nil, isNumber: Bool = false, key: @escaping (Row) -> SortKey, @ViewBuilder cell: @escaping (Row) -> some View) {
        self.title = title
        self.width = width
        self.isNumber = isNumber
        self.key = key
        self.cell = { AnyView(cell($0)) }
    }
}

/// A table that is as tall as its rows, so it scrolls with the page it's on. A click on a heading sorts by it.
struct Rows<Row: Identifiable>: View {
    let columns: [Column<Row>]
    let rows: [Row]
    var onPick: ((Row) -> Void)? = nil
    /// A cell has a button of its own.
    var hasButtons = false
    @State private var sort = ColumnSort()

    var body: some View {
        let sorted = sort.sorted(rows, by: Dictionary(columns.map { ($0.title, $0.key) }) { a, _ in a })
        LazyVStack(spacing: 0) {
            line { c in
                Button { sort.pick(c.title, startsAscending: !c.isNumber) } label: {
                    HStack(spacing: 3) {
                        Text(c.title)
                        if sort.column == c.title { Image(systemName: sort.ascending ? "chevron.up" : "chevron.down").imageScale(.small) }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityHint("Sorts by \(c.title.lowercased())")
            }
            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Divider()
            ForEach(Array(sorted.enumerated()), id: \.element.id) { i, row in
                let cells = line { $0.cell(row) }
                    .background(i % 2 == 1 ? AnyShapeStyle(.quaternary.opacity(0.4)) : AnyShapeStyle(.clear))
                    .contentShape(Rectangle())
                if let onPick {
                    Button { onPick(row) } label: { cells }.buttonStyle(.plain)
                } else {
                    cells.accessibilityElement(children: hasButtons ? .contain : .combine)
                }
            }
        }
    }

    private func line(@ViewBuilder _ cell: @escaping (Column<Row>) -> some View) -> some View {
        HStack(spacing: 12) {
            ForEach(columns.indices, id: \.self) { i in
                let c = columns[i], side: Alignment = c.isNumber ? .trailing : .leading
                // An empty cell still takes its place.
                let held = ZStack(alignment: side) { Color.clear.frame(height: 0); cell(c) }
                if let width = c.width { held.frame(width: width, alignment: side) } else { held.frame(maxWidth: .infinity, alignment: side) }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
    }
}
