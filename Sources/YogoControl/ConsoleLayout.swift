import SwiftUI

// MARK: - Page scaffold

struct ConsoleScrollOffsetPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Shared scroll container for every console section: centred readable column
/// (max 1080pt) and consistent 22pt gutters. Reports scroll depth so the detail
/// toolbar can smoothly reveal a frosted backdrop when content scrolls underneath.
struct ConsolePage<Content: View>: View {
    var spacing: CGFloat = 16
    @ViewBuilder let content: () -> Content
    @State private var scrollDepth: CGFloat = 0

    static var maxReadableWidth: CGFloat { 1080 }

    init(spacing: CGFloat = 16, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        scrollContainer
            .preference(key: ConsoleScrollOffsetPreferenceKey.self, value: scrollDepth)
    }

    @ViewBuilder
    private var scrollContainer: some View {
        let baseScroll = ScrollView {
            VStack(alignment: .leading, spacing: spacing) {
                content()
            }
            .frame(maxWidth: Self.maxReadableWidth, alignment: .leading)
            .padding(.horizontal, 22)
            .padding(.top, 16)
            .padding(.bottom, 26)
            .frame(maxWidth: .infinity)
            .background {
                if #unavailable(macOS 15.0) {
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: ConsoleScrollOffsetPreferenceKey.self,
                            value: max(0, -proxy.frame(in: .named("ConsolePageScroll")).minY)
                        )
                    }
                }
            }
        }
        .coordinateSpace(name: "ConsolePageScroll")
        .scrollIndicators(.automatic)

        if #available(macOS 26.0, *) {
            baseScroll
                .scrollEdgeEffectStyle(.soft, for: .top)
                .onScrollGeometryChange(for: CGFloat.self) { geo in
                    max(0, geo.contentOffset.y + geo.contentInsets.top)
                } action: { _, newOffset in
                    scrollDepth = newOffset
                }
        } else if #available(macOS 15.0, *) {
            baseScroll
                .onScrollGeometryChange(for: CGFloat.self) { geo in
                    max(0, geo.contentOffset.y + geo.contentInsets.top)
                } action: { _, newOffset in
                    scrollDepth = newOffset
                }
        } else {
            baseScroll
        }
    }
}

// MARK: - Section card

/// Liquid Glass card with a uniform header row. Fills the height offered by
/// `AdaptiveColumnsLayout`, so cards in the same row always share one height.
struct SectionCard<Content: View, Trailing: View>: View {
    let title: String
    let systemImage: String
    var tint: Color? = nil
    @ViewBuilder let trailing: () -> Trailing
    @ViewBuilder let content: () -> Content

    init(
        _ title: String,
        systemImage: String,
        tint: Color? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.systemImage = systemImage
        self.tint = tint
        self.trailing = trailing
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Label {
                    Text(title)
                        .font(.headline)
                        .lineLimit(1)
                } icon: {
                    Image(systemName: systemImage)
                        .foregroundStyle(tint ?? Color.accentColor)
                }
                .layoutPriority(1)
                Spacer(minLength: 8)
                trailing()
            }
            .frame(minHeight: 22)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .liquidGlassCard(cornerRadius: 14)
    }
}

extension SectionCard where Trailing == EmptyView {
    init(_ title: String, systemImage: String, tint: Color? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.init(title, systemImage: systemImage, tint: tint, trailing: { EmptyView() }, content: content)
    }
}

/// Label/value row used inside cards; value is trailing-aligned and truncates instead of wrapping.
struct InfoRow: View {
    let label: String
    let value: String
    var valueColor: Color = .primary
    var monospaced = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 8)
            Text(value)
                .font(monospaced ? .callout.monospaced() : .callout)
                .foregroundStyle(valueColor)
                .lineLimit(1)
                .truncationMode(.middle)
                .multilineTextAlignment(.trailing)
        }
        .font(.callout)
    }
}

/// Small capsule status chip.
struct StatusChip: View {
    let text: String
    var systemImage: String? = nil
    var color: Color = .secondary
    var filled = false

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 10, weight: .semibold))
            }
            Text(text)
                .font(.caption.weight(.medium))
                .lineLimit(1)
        }
        .foregroundStyle(filled ? color : (color == .secondary ? Color.secondary : color))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(color.opacity(filled ? 0.16 : 0.08)))
    }
}

// MARK: - Adaptive equal-height columns

/// Responsive grid: chooses as many columns as fit `minColumnWidth`, gives every cell
/// the same width, and stretches all cells in a row to the tallest one (equal height).
/// Never squeezes below the minimum — it wraps into fewer columns instead.
struct AdaptiveColumnsLayout: Layout {
    var minColumnWidth: CGFloat = 300
    var maxColumns: Int = 3
    var spacing: CGFloat = 16

    private func columnCount(for width: CGFloat, count: Int) -> Int {
        guard count > 0 else { return 1 }
        let fit = Int(((width + spacing) / (minColumnWidth + spacing)).rounded(.down))
        return max(1, min(fit, maxColumns, count))
    }

    private func rows(width: CGFloat, subviews: Subviews) -> (columns: Int, columnWidth: CGFloat, heights: [CGFloat]) {
        let columns = columnCount(for: width, count: subviews.count)
        let columnWidth = (width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
        var heights: [CGFloat] = []
        var index = 0
        while index < subviews.count {
            let row = subviews[index..<min(index + columns, subviews.count)]
            heights.append(row.map { $0.sizeThatFits(ProposedViewSize(width: columnWidth, height: nil)).height }.max() ?? 0)
            index += columns
        }
        return (columns, columnWidth, heights)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        var width = proposal.width ?? (minColumnWidth * CGFloat(min(maxColumns, max(1, subviews.count))))
        if !width.isFinite { width = minColumnWidth * CGFloat(min(maxColumns, max(1, subviews.count))) }
        guard width > 0 else { return .zero }
        let layout = rows(width: width, subviews: subviews)
        let height = layout.heights.reduce(0, +) + spacing * CGFloat(max(0, layout.heights.count - 1))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let layout = rows(width: bounds.width, subviews: subviews)
        let columns = layout.columns
        let columnWidth = layout.columnWidth
        var y = bounds.minY
        for (rowIndex, rowHeight) in layout.heights.enumerated() {
            for col in 0..<columns {
                let i = rowIndex * columns + col
                guard i < subviews.count else { break }
                let x = bounds.minX + CGFloat(col) * (columnWidth + spacing)
                subviews[i].place(
                    at: CGPoint(x: x, y: y),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: columnWidth, height: rowHeight)
                )
            }
            y += rowHeight + spacing
        }
    }
}

// MARK: - Wrapping flow

/// Left-aligned wrapping row for toolbars and chip groups: items keep their ideal size and
/// move to the next line instead of being compressed or truncated.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                y += lineHeight + lineSpacing
                x = 0
                lineHeight = 0
            }
            x += size.width + spacing
            widest = max(widest, x - spacing)
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: proposal.width ?? widest, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0
        // First pass to know each line's height for vertical centring.
        var lines: [[(LayoutSubview, CGSize)]] = [[]]
        var lineHeights: [CGFloat] = [0]
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                lines.append([])
                lineHeights.append(0)
                x = bounds.minX
            }
            lines[lines.count - 1].append((view, size))
            lineHeights[lineHeights.count - 1] = max(lineHeights[lineHeights.count - 1], size.height)
            x += size.width + spacing
        }
        for (i, line) in lines.enumerated() {
            x = bounds.minX
            lineHeight = lineHeights[i]
            for (view, size) in line {
                view.place(
                    at: CGPoint(x: x, y: y + (lineHeight - size.height) / 2),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(size)
                )
                x += size.width + spacing
            }
            y += lineHeight + lineSpacing
        }
    }
}
