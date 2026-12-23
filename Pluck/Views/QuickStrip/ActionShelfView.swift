import SwiftUI

/// The expanded second state: every eligible action in small labeled groups.
struct ActionShelfView: View {
    let groups: [ShelfGroup]
    let metrics: QuickStripMetrics
    let edge: QuickStripPlacement.Edge
    let highlight: QuickStripHighlight?
    let executingActionID: ActionID?
    let accent: Color
    let onPerform: (ResolvedAction) -> Void
    let onCollapse: () -> Void

    @State private var isCollapseHovered = false
    @Environment(\.pluckReducesMotion) private var reducesMotion

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 2), count: metrics.shelfColumns)
    }

    /// Index of each group's first action in the flattened keyboard order.
    private var groupOffsets: [Int] {
        var offsets: [Int] = []
        var running = 0
        for group in groups {
            offsets.append(running)
            running += group.actions.count
        }
        return offsets
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("Action Shelf")
                    .font(.system(size: metrics.labelFontSize - 1, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: onCollapse) {
                    Image(systemName: edge == .above ? "chevron.down" : "chevron.up")
                        .font(.system(size: metrics.labelFontSize - 2, weight: .semibold))
                        .frame(width: 26, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(StripControlStyle(cornerRadius: 7, isHighlighted: false, isHovered: isCollapseHovered, accent: accent))
                .onHover { isCollapseHovered = $0 }
                .help("Show Less")
                .accessibilityLabel("Show fewer actions")
            }
            .padding(.leading, 8)
            .frame(height: QuickStripLayout.shelfHeaderHeight)

            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(groups.enumerated()), id: \.element.id) { groupIndex, group in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(group.title)
                                    .font(.system(size: metrics.labelFontSize - 2, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.leading, 8)
                                    .frame(height: metrics.groupHeaderHeight, alignment: .bottomLeading)
                                    .accessibilityAddTraits(.isHeader)
                                LazyVGrid(columns: columns, alignment: .leading, spacing: 2) {
                                    ForEach(Array(group.actions.enumerated()), id: \.element.id) { index, action in
                                        let flatIndex = groupOffsets[groupIndex] + index
                                        ShelfItemButton(
                                            action: action,
                                            metrics: metrics,
                                            isHighlighted: highlight == .shelf(flatIndex),
                                            isBusy: executingActionID == action.id,
                                            accent: accent
                                        ) {
                                            onPerform(action)
                                        }
                                        .id(flatIndex)
                                    }
                                }
                            }
                            .accessibilityElement(children: .contain)
                            .accessibilityLabel(group.title)
                        }
                    }
                }
                .scrollIndicators(.automatic)
                .onChange(of: highlight) { _, newValue in
                    if case .shelf(let index) = newValue {
                        withAnimation(reducesMotion ? nil : PluckMotion.hover) { proxy.scrollTo(index) }
                    }
                }
            }
        }
        .padding(metrics.shelfPadding)
    }
}
