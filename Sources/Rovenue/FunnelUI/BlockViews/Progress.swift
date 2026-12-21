//  Progress.swift — the progress block: back control · bar · label.
//
//  Every number is the crate's (`look::progress_geometry`, carried on the
//  block): the bar's height and radius, the segmented gap, the dash, the
//  back control's hit target and glyph, the label's size and opacity, the
//  row's gap. None is chosen here. The web draws the same row from the
//  same fields (`funnel-renderer` progress block), Android too.

import SwiftUI

private enum ProgressFormat {
    /// `labelOpacity` is a percentage on the wire (65 = 0.65).
    static let opacityPercent = 100.0
    /// A one-page funnel is complete — the web's `total > 1 ? … : 1`.
    static let complete: CGFloat = 1
    static let empty: CGFloat = 0
    /// A segmented bar draws at least one cell.
    static let minimumCells = 1
    /// A funnel this long or shorter shows its bar full.
    static let singlePage = 1
    /// `current` is 1-based on the wire; a cell index is 0-based.
    static let oneBased = 1
    /// The back glyphs — `.backward` mirrors itself right to left.
    static let chevronSymbol = "chevron.backward"
    static let arrowSymbol = "arrow.backward"
    /// `pageMs` is in milliseconds; a dispatch deadline in seconds.
    static let millisecondsPerSecond = 1000.0
}

/// Where one bar's fill starts and how long it runs, asked of the
/// presentation's memory once — the first time the bar draws — and kept
/// for every redraw after.
final class FunnelProgressStart {
    private var claimed = false
    private var fill: FunnelProgressFill?

    func claim(_ memory: FunnelProgressMemory?, _ fraction: CGFloat, animates: Bool, tokens: RenderMotionTokens?) -> FunnelProgressFill? {
        if !claimed {
            claimed = true
            fill = memory?.arriveFill(fraction, animates: animates, tokens: tokens)
        }
        return fill
    }
}

struct FunnelProgressView: View {
    /// The text size (FunnelTextScale): read so this view redraws when it changes.
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.funnelFonts) private var funnelFonts
    let block: ProgressBlock
    let look: RenderLook
    let onBack: () -> Void
    @Environment(\.funnelCopy) private var copy

    init(block: ProgressBlock, look: RenderLook, onBack: @escaping () -> Void) {
        self.block = block
        self.look = look
        self.onBack = onBack
    }

    var body: some View {
        HStack(spacing: CGFloat(block.rowGap)) {
            if block.showBack {
                back
            } else if block.backPlaceholder == true {
                // The hidden back's slot, kept: the bar sits where later pages draw it.
                Color.clear.frame(width: CGFloat(block.backSize), height: CGFloat(block.backSize))
            }
            if block.showBar {
                FunnelProgressBar(block: block).frame(maxWidth: .infinity)
            } else {
                // Keeps the label at the row's end with no bar to push it.
                Spacer(minLength: ProgressFormat.empty)
            }
            if let label = block.labelText {
                Text(label)
                    .font(.system(size: FunnelTextScale(dynamicType: dynamicTypeSize, fonts: funnelFonts)(CGFloat(block.labelSize))).monospacedDigit())
                    .opacity(Double(block.labelOpacity) / ProgressFormat.opacityPercent)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .foregroundColor(look.textColor)
        .funnelStyle(block.style, look.bodyType)
    }

    /// The back control: a `backSize` square around a `backGlyphSize`
    /// glyph, drawn held (dimmed, no tap) on the first page. The glyph sits
    /// beside the row's label, so it grows with the text size; the square
    /// is the tree's hit target and grows only once the glyph outgrows it.
    private var back: some View {
        let glyph = funnelGlyphSide(
            CGFloat(block.backGlyphSize), .followsText, FunnelTextScale(dynamicType: dynamicTypeSize, fonts: funnelFonts))
        let side = max(CGFloat(block.backSize), glyph)
        return Button(action: onBack) {
            Image(
                systemName: block.backIcon == ProgressBlock.iconArrow
                    ? ProgressFormat.arrowSymbol : ProgressFormat.chevronSymbol
            )
            .font(.system(size: glyph))
            .frame(width: side, height: side)
            .contentShape(Rectangle())
        }
        // Dimmed once while busy: `.plain` would grey it on top of the dim.
        .buttonStyle(FunnelStorePlainButtonStyle())
        // Back is the one control a pending `wait` leaves live (spec
        // 2026-11-28 §8): going back cancels the wait, so the frozen
        // page's no-tap style must not reach it.
        .environment(\.funnelInputFrozen, false)
        .disabled(!block.backEnabled)
        .funnelHeld(block.backEnabled)
        // The screen's localized "Back"; with no copy installed the glyph
        // keeps SwiftUI's own name rather than an empty one.
        .ifLet(copy?.back) { $0.accessibilityLabel(Text($1)) }
    }
}

/// The bar, in its style: one track with a fill (`solid`, `rounded`), a
/// cell per page (`segmented`), or a dashed track under the fill
/// (`dashed`).
///
/// On a newly arrived page the fill starts from what the funnel's bar
/// shows (`FunnelProgressMemory`) and moves to this page's fraction over
/// `RenderMotionTokens.progressFill`; a bar redrawn mid-move (a lost
/// identity) starts from where that move stands and runs out its remaining
/// time, so it ends when the first would have. The first bar of a
/// presentation, and every bar under reduced motion or outside a funnel
/// screen, draws at rest. Once the move ends the bar is exactly the still one.
private struct FunnelProgressBar: View {
    let block: ProgressBlock
    @Environment(\.funnelProgressMemory) private var memory
    @Environment(\.funnelScreenMotion) private var motion
    /// Where this bar's fill starts, asked once per bar.
    @State private var start = FunnelProgressStart()
    /// Set on appear: the fill moves from its start to `fraction`.
    @State private var arrived = false
    /// Set when the move has ended: a segmented bar draws its still cells.
    @State private var settled = false

    var body: some View {
        let fill = start.claim(memory, fraction, animates: motion?.mode == .full, tokens: motion?.tokens)
        let shown = fill.map { arrived ? fraction : $0.from } ?? fraction
        bar(shown: shown, moving: fill != nil && !settled)
            .onAppear {
                guard let fill, let tokens = motion?.tokens else { return }
                withAnimation(tokens.progressFill(durationMs: fill.durationMs)) { arrived = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(fill.durationMs) / ProgressFormat.millisecondsPerSecond) {
                    settled = true
                }
            }
    }

    /// The bar with its fill at `shown`; `moving`, a segmented bar draws its
    /// filled cells as one region clipped to `shown` instead of by state.
    @ViewBuilder
    private func bar(shown: CGFloat, moving: Bool) -> some View {
        let active = funnelColor(block.activeColor) ?? .clear
        let gradient = activeGradient
        let track = funnelColor(block.trackColor) ?? .clear
        let height = CGFloat(block.barHeight)
        let radius = CGFloat(block.barRadius)
        switch block.barStyle {
        case ProgressBlock.styleSegmented where moving:
            cells(radius: radius, height: height) { _ in track }
                .overlay {
                    GeometryReader { proxy in
                        cells(radius: radius, height: height) { movingFill($0, active: active) }
                            .overlay { segmentedGradient(gradient, radius: radius, height: height, moving: true) }
                            .mask(alignment: .leading) {
                                Rectangle().frame(width: proxy.size.width * shown)
                            }
                    }
                }
        case ProgressBlock.styleSegmented:
            HStack(spacing: block.segmentGap.map(CGFloat.init) ?? ProgressFormat.empty) {
                ForEach(0..<max(ProgressFormat.minimumCells, block.total), id: \.self) { cell in
                    RoundedRectangle(cornerRadius: radius)
                        .fill(fill(cell, active: active, track: track))
                        .frame(height: height)
                }
            }
            // The gradient spans the whole bar; only the filled cells show it.
            .overlay { segmentedGradient(gradient, radius: radius, height: height, moving: false) }
        case ProgressBlock.styleDashed:
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Path { path in
                        path.move(to: CGPoint(x: ProgressFormat.empty, y: height / FunnelGeometry.halves))
                        path.addLine(to: CGPoint(x: proxy.size.width, y: height / FunnelGeometry.halves))
                    }
                    .stroke(
                        track,
                        style: StrokeStyle(
                            lineWidth: height,
                            dash: [block.dashLength, block.dashGap].map { $0.map(CGFloat.init) ?? ProgressFormat.empty }))
                    RoundedRectangle(cornerRadius: radius)
                        .fill(gradient.map { AnyShapeStyle($0) } ?? AnyShapeStyle(active))
                        .frame(width: proxy.size.width * shown)
                }
            }
            .frame(height: height)
        default:
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: radius).fill(track)
                    RoundedRectangle(cornerRadius: radius)
                        .fill(gradient.map { AnyShapeStyle($0) } ?? AnyShapeStyle(active))
                        .frame(width: proxy.size.width * shown)
                }
            }
            .frame(height: height)
        }
    }

    /// `activeGradient` as a leading-to-trailing gradient (it mirrors right to
    /// left), or nil when the author set none (spec K).
    private var activeGradient: LinearGradient? {
        guard let from = funnelColor(block.activeGradientFrom), let to = funnelColor(block.activeGradientTo) else { return nil }
        return LinearGradient(colors: [from, to], startPoint: .leading, endPoint: .trailing)
    }

    /// The segmented cells that wear `active` (done, and the current one without a
    /// `currentColor`), painted with the bar-wide gradient.
    @ViewBuilder
    private func segmentedGradient(_ gradient: LinearGradient?, radius: CGFloat, height: CGFloat, moving: Bool) -> some View {
        if let gradient {
            let currentCell = block.current - ProgressFormat.oneBased
            let cells = max(ProgressFormat.minimumCells, block.total)
            gradient.mask {
                HStack(spacing: block.segmentGap.map(CGFloat.init) ?? ProgressFormat.empty) {
                    ForEach(0..<cells, id: \.self) { cell in
                        // Moving, every cell but a `currentColor` one is part of the fill.
                        let wears = (moving || cell < currentCell) && cell != currentCell
                            || (cell == currentCell && block.currentColor == nil)
                        RoundedRectangle(cornerRadius: radius)
                            .fill(wears ? Color.black : Color.clear)
                            .frame(height: height)
                    }
                }
            }
        }
    }

    /// One cell per page, `segmentGap` apart, each in `color(cell)`.
    private func cells(radius: CGFloat, height: CGFloat, color: @escaping (Int) -> Color) -> some View {
        HStack(spacing: block.segmentGap.map(CGFloat.init) ?? ProgressFormat.empty) {
            ForEach(0..<max(ProgressFormat.minimumCells, block.total), id: \.self) { cell in
                RoundedRectangle(cornerRadius: radius)
                    .fill(color(cell))
                    .frame(height: height)
            }
        }
    }

    /// A moving segmented fill's cell colour: the current cell in
    /// `currentColor` (falling back to `active`), every other in `active` —
    /// the clip to the fill's fraction decides which show.
    private func movingFill(_ cell: Int, active: Color) -> Color {
        cell == block.current - ProgressFormat.oneBased ? funnelColor(block.currentColor) ?? active : active
    }

    /// A segmented cell's state colour (spec E §5): done cells (before the
    /// current one) in `active`, the current cell (`current − 1`, 0-based)
    /// in `currentColor` — falling back to `active` — and upcoming cells in
    /// `track`.
    private func fill(_ cell: Int, active: Color, track: Color) -> Color {
        let currentCell = block.current - ProgressFormat.oneBased
        if cell < currentCell { return active }
        if cell == currentCell { return funnelColor(block.currentColor) ?? active }
        return track
    }

    /// How much of the bar is filled: this page of `total`.
    private var fraction: CGFloat {
        guard block.total > ProgressFormat.singlePage else { return ProgressFormat.complete }
        return min(ProgressFormat.complete, CGFloat(block.current) / CGFloat(block.total))
    }
}
