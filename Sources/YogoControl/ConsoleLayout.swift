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
        }
        .scrollIndicators(.automatic)
        .onScrollGeometryChange(for: CGFloat.self) { geo in
            let raw = max(0, geo.contentOffset.y + geo.contentInsets.top)
            return min(18, (raw / 2).rounded() * 2)
        } action: { _, newOffset in
            if scrollDepth != newOffset {
                scrollDepth = newOffset
            }
        }

        if #available(macOS 26.0, *) {
            baseScroll.scrollEdgeEffectStyle(.soft, for: .top)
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

// MARK: - Unified Capsule Segmented Control

struct CapsuleSegmentOption<Value: Hashable>: Identifiable {
    let value: Value
    let label: String
    var systemImage: String? = nil

    var id: Value { value }
}

enum CapsuleSegmentStyle {
    /// Prominent accent-tinted pill navigation for primary page/mode switching.
    case primaryNav
    /// Standard elevated Liquid Glass segmented control for in-card presets and modes.
    case regular
    /// Compact inline segmented pill for secondary toggles (e.g. 画板 / 实景, 线性 / 阶跃).
    case compact

    var height: CGFloat {
        switch self {
        case .primaryNav: 30
        case .regular: 26
        case .compact: 22
        }
    }

    var fontSize: CGFloat {
        switch self {
        case .primaryNav: 12
        case .regular: 11.5
        case .compact: 11
        }
    }

    var horizontalPadding: CGFloat {
        switch self {
        case .primaryNav: 12
        case .regular: 10
        case .compact: 9
        }
    }

    var trackPadding: CGFloat {
        switch self {
        case .primaryNav: 3
        case .regular: 2.5
        case .compact: 2
        }
    }

    var iconSize: CGFloat {
        switch self {
        case .primaryNav: 11.5
        case .regular: 10.5
        case .compact: 10
        }
    }

    var itemSpacing: CGFloat {
        switch self {
        case .primaryNav: 5
        case .regular: 4
        case .compact: 3.5
        }
    }
}

/// Pure-SwiftUI Liquid Glass capsule segmented control with sliding `matchedGeometryEffect` thumb.
/// Supports three hierarchical sizes (`.primaryNav`, `.regular`, `.compact`) and light/dark adaptation.
struct CapsuleSegmentedControl<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [CapsuleSegmentOption<Value>]
    var style: CapsuleSegmentStyle = .regular
    var expandsToFill = false

    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var thumbNamespace

    var body: some View {
        let isDark = (colorScheme == .dark)
        HStack(spacing: 2) {
            ForEach(options) { option in
                segmentButton(option: option, isDark: isDark)
            }
        }
        .padding(style.trackPadding)
        .frame(maxWidth: expandsToFill ? .infinity : nil)
        .background(trackBackground(isDark: isDark))
    }

    private func segmentButton(option: CapsuleSegmentOption<Value>, isDark: Bool) -> some View {
        let isSelected = (selection == option.value)
        let activeColor: Color = {
            switch style {
            case .primaryNav:
                return Color.accentColor
            case .regular, .compact:
                return Color.primary
            }
        }()

        return Button {
            guard selection != option.value else { return }
            withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                selection = option.value
            }
        } label: {
            HStack(spacing: style.itemSpacing) {
                if let systemImage = option.systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: style.iconSize, weight: isSelected ? .semibold : .medium))
                }
                Text(option.label)
                    .font(.system(size: style.fontSize, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: !expandsToFill, vertical: false)
            }
            .foregroundStyle(isSelected ? activeColor : Color.secondary)
            .padding(.horizontal, style.horizontalPadding)
            .frame(maxWidth: expandsToFill ? .infinity : nil)
            .frame(height: style.height - style.trackPadding * 2)
            .contentShape(Capsule())
            .background {
                if isSelected {
                    thumbBackground(isDark: isDark)
                        .matchedGeometryEffect(id: "capsule-thumb", in: thumbNamespace)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private func trackBackground(isDark: Bool) -> some View {
        Capsule()
            .fill(isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.055))
            .overlay(
                Capsule()
                    .strokeBorder(isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.07), lineWidth: 0.75)
            )
    }

    @ViewBuilder
    private func thumbBackground(isDark: Bool) -> some View {
        switch style {
        case .primaryNav:
            Capsule()
                .fill(Color.accentColor.opacity(isDark ? 0.26 : 0.16))
                .overlay(
                    Capsule()
                        .strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 0.85)
                )
        case .regular, .compact:
            Capsule()
                .fill(isDark ? Color.white.opacity(0.16) : Color.white.opacity(0.95))
                .overlay(
                    Capsule()
                        .strokeBorder(isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.08), lineWidth: 0.6)
                )
                .shadow(
                    color: Color.black.opacity(isDark ? 0.22 : 0.08),
                    radius: isDark ? 2 : 3,
                    y: 1
                )
        }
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
