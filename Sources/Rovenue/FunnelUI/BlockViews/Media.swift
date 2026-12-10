//  Media.swift — image, video and gallery.
//
//  A URL that does not parse renders a placeholder rather than crashing: a
//  draft saves mid-edit, so a half-typed URL can reach a device.

import AVKit
import Combine
import SwiftUI

private enum MediaFormat {
    static let videoAspectRatio: CGFloat = 16.0 / 9.0
    static let noBleed: CGFloat = 0
    /// What an aspect-hugging picture shows before it loads: no size at
    /// all, so the box is zero wide until the art says how wide it is.
    static var unloaded: some View { Color.clear.frame(width: 0, height: 0) }
}

/// Sizes its one child — a resizable picture — at the child's natural
/// aspect for the proposed height (`width: fit` + a height). The width is
/// capped by a finite proposed width, where the aspect fill then crops
/// (the caller clips), as a web `max-width: 100%` image would.
@available(iOS 16.0, macOS 13.0, *)
struct FunnelIntrinsicAspect: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let natural = child.sizeThatFits(.unspecified)
        let height = proposal.height.flatMap { $0.isFinite ? $0 : nil } ?? natural.height
        guard natural.width > 0, natural.height > 0 else { return CGSize(width: 0, height: height) }
        var width = height * natural.width / natural.height
        if let cap = proposal.width, cap.isFinite { width = min(width, cap) }
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(
            at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: ProposedViewSize(bounds.size))
    }
}

/// The screen's resolved padding (`RenderScreen.padding`), installed by
/// `RovenueFunnelView` for the screen it draws — the sides a bleeding image
/// cancels. nil outside a funnel screen, where the look's page padding (the
/// resolver's own default for a page with none) stands in.
private struct FunnelPagePaddingKey: EnvironmentKey {
    static let defaultValue: RenderPadding? = nil
}

extension EnvironmentValues {
    var funnelPagePadding: RenderPadding? {
        get { self[FunnelPagePaddingKey.self] }
        set { self[FunnelPagePaddingKey.self] = newValue }
    }
}

struct FunnelImageView: View {
    let block: ImageBlock
    let look: RenderLook
    @Environment(\.funnelPagePadding) private var pagePadding
    @Environment(\.layoutDirection) private var layoutDirection

    init(block: ImageBlock, look: RenderLook) {
        self.block = block
        self.look = look
    }

    var body: some View {
        // A bleeding image cancels the screen's resolved side padding, its
        // physical `left` / `right` mapped to leading / trailing exactly as
        // the body pads them (a right-to-left screen swaps them).
        let padding = pagePadding ?? RenderPadding(look: look)
        let rtl = layoutDirection == .rightToLeft
        let leading = CGFloat(rtl ? padding.right : padding.left)
        let trailing = CGFloat(rtl ? padding.left : padding.right)
        picture
        // The overlay pill (spec F §6 F3) sits in the picture's own box —
        // a fit-width picture's too — and is clipped with it.
        .overlay(alignment: FunnelImageOverlay.alignment(block.overlay?.position)) {
            if let overlay = block.overlay { FunnelImageOverlay(overlay: overlay, look: look) }
        }
        // Full width; a radius in the style clips the corners.
        .frame(maxWidth: .infinity)
        .clipped()
        .accessibilityLabel(block.alt ?? "")
        .funnelStyle(block.style, look.bodyType)
        .padding(.leading, block.bleed ? -leading : MediaFormat.noBleed)
        .padding(.trailing, block.bleed ? -trailing : MediaFormat.noBleed)
        // An image has no action, so it never takes a touch (P86): a
        // decorative picture overlapping a control in a layered stack — the
        // WG04 fan over the pick area — must not swallow its tap. (This also
        // retires the overflowing aspect-fill photo's stolen taps, which the
        // `contentShape` box used to bound.)
        .allowsHitTesting(false)
    }

    /// With a fixed height the picture FILLS that box, cropping (aspect
    /// fill); without one it is aspect fit at full width — the rule the
    /// web and Android draw.
    ///
    /// The fill is an overlay on `Color.clear`, never the image itself in
    /// the layout: an aspect-filled image REPORTS the size that fills its
    /// proposal, which is wider than the proposal whenever the box is
    /// narrower than the art (Fern's 4:3 hero at 330 pt high reports 440 pt
    /// against a 402 pt screen), and `.frame(maxWidth: .infinity)` never
    /// shrinks below its child — so the whole column grew and the heading
    /// and CTA ran off the right edge (spec 2026-10-12-open-followups §3).
    /// `Color.clear` takes exactly the proposal; the overlay fills and is
    /// clipped to it. The page background and the question tiles already
    /// draw their fills this way.
    @ViewBuilder
    private var picture: some View {
        if hugsAspect {
            aspectHugging
        } else {
            boxed
        }
    }

    /// `width: fit` with a height: the picture at its intrinsic aspect for
    /// that height, as the web (`height` + `width: auto`) and the render
    /// tree draw it. The fill-overlay below takes the proposal, and a fit
    /// box proposes no width (`fixedSize`), so it collapsed to a sliver.
    private var hugsAspect: Bool {
        block.style.width == RenderStyle.widthFit && block.style.height != nil
    }

    @ViewBuilder
    private var aspectHugging: some View {
        if #available(iOS 16.0, macOS 13.0, *) {
            FunnelIntrinsicAspect {
                if let ref = block.photoRef {
                    FunnelLocalPhoto(ref: ref) { $0.resizable().scaledToFill() } placeholder: { MediaFormat.unloaded }
                } else {
                    FunnelAsyncImage(url: URL(string: block.url)) { $0.resizable().scaledToFill() } placeholder: {
                        MediaFormat.unloaded
                    }
                }
            }
        } else {
            // macOS 12 has no `Layout`; no funnel is drawn there outside the tests.
            boxed
        }
    }

    @ViewBuilder
    private var boxed: some View {
        // The visitor's photo (Spec B §6): from the SDK's photo store, never
        // a URL; a gone file draws nothing.
        if let ref = block.photoRef {
            if block.style.height != nil {
                Color.clear.overlay(
                    FunnelLocalPhoto(ref: ref) { $0.resizable().scaledToFill() } placeholder: { Color.clear })
            } else {
                FunnelLocalPhoto(ref: ref) { $0.resizable().scaledToFit() } placeholder: { Color.clear }
            }
        } else if block.style.height != nil {
            Color.clear.overlay(
                FunnelAsyncImage(url: URL(string: block.url)) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Color.clear
                }
            )
        } else {
            FunnelAsyncImage(url: URL(string: block.url)) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                Color.clear
            }
        }
    }
}

/// An image's overlay pill (spec F §6 F3/F3b, `overlay.tsx` on the web):
/// the tree's position, width, inset, colours, glass plate (the stack
/// glass, `FunnelGlassSurface`, fallbacks included) and icon. Only WHEN is
/// the host's: while the check its text binds runs, it reads the tree's
/// `checkingText` and — `activityCheck` naming that check — wears a
/// spinner in the overlay colour. It hides whenever its text is empty.
/// Metrics (P82): chip padding and gap, `badgeRadius`, muted text size at
/// the emphasis weight.
struct FunnelImageOverlay: View {
    let overlay: RenderOverlay
    let look: RenderLook

    @Environment(\.funnelRunningChecks) private var running
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.funnelFonts) private var funnelFonts

    private static let center = "center"
    private static let fill = "fill"
    private static let start = "start"
    private static let end = "end"

    /// The pill's corner of the picture; the corners are logical, so an
    /// RTL screen mirrors them.
    static func alignment(_ position: String?) -> Alignment {
        switch position {
        case "topStart": return .topLeading
        case "topEnd": return .topTrailing
        case "bottomEnd": return .bottomTrailing
        case center: return .center
        default: return .bottomLeading
        }
    }

    /// Spec F §7 G5 `start|center|end`, logical (mirrors in RTL).
    private var contentAlignment: Alignment {
        switch overlay.align {
        case Self.start: return .leading
        case Self.end: return .trailing
        default: return .center
        }
    }

    private var checking: Bool { overlay.check.map(running.contains) ?? false }
    private var spinning: Bool { overlay.activityCheck.map(running.contains) ?? false }
    private var text: String {
        if checking, let busy = overlay.checkingText { return busy }
        return overlay.text
    }

    var body: some View {
        if !text.isEmpty {
            let scale = FunnelTextScale(dynamicType: dynamicTypeSize, fonts: funnelFonts)
            let size = scale(CGFloat(look.mutedTextSize))
            let color = funnelColor(overlay.color) ?? .white
            let shape = RoundedRectangle(cornerRadius: CGFloat(look.badgeRadius))
            HStack(spacing: CGFloat(look.chipGap)) {
                if spinning {
                    FunnelInlineSpinner(size: size, color: color)
                } else if let icon = overlay.icon {
                    FunnelIconGlyph(icon: icon)
                }
                Text(text)
                    .funnelTextFont(size: CGFloat(look.mutedTextSize), weight: look.emphasisWeight, family: nil, scale: scale)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .foregroundColor(color)
            // Spec F §7 G5: the authored padding, else the chip's.
            .padding(.horizontal, CGFloat(overlay.paddingX ?? look.chipPaddingX))
            .padding(.vertical, CGFloat(overlay.paddingY ?? look.chipPaddingY))
            // `align` places the content inside a `fill` pill (absent: centred);
            // a hugging pill has no room to place it in.
            .frame(maxWidth: overlay.width == Self.fill ? .infinity : nil, alignment: contentAlignment)
            .background {
                if overlay.surface == nil, let plate = funnelColor(overlay.background) { shape.fill(plate) }
            }
            .modifier(FunnelGlassSurface(surface: overlay.surface, radius: look.badgeRadius))
            .clipShape(shape)
            .padding(CGFloat(overlay.inset))
            .accessibilityElement(children: .combine)
        }
    }
}

/// A small ring spinner sized to the copy beside it, in that copy's colour
/// — `InlineSpinner` on the web: a ¾ ring, stroke 14 % of its size, one
/// turn per 900 ms. Under Reduce Motion the ring stays drawn and does not
/// turn, as the look's activity ring does.
struct FunnelInlineSpinner: View {
    let size: CGFloat
    /// nil draws in the inherited foreground — the label colour of the
    /// button it stands in for.
    let color: Color?
    @State private var turning = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(size: CGFloat, color: Color? = nil) {
        self.size = size
        self.color = color
    }

    private static let strokeRatio: CGFloat = 0.14
    private static let arc: CGFloat = 0.75
    private static let turnSeconds = 0.9
    private static let fullTurn = 360.0

    var body: some View {
        Circle()
            .trim(from: 0, to: Self.arc)
            .stroke(
                color.map(AnyShapeStyle.init) ?? AnyShapeStyle(.foreground),
                lineWidth: max(1, (size * Self.strokeRatio).rounded()))
            .frame(width: size, height: size)
            .rotationEffect(.degrees(turning ? Self.fullTurn : 0))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.linear(duration: Self.turnSeconds).repeatForever(autoreverses: false)) { turning = true }
            }
            .accessibilityHidden(true)
    }
}

/// A funnel screen's video. Muted and looping by default: decoration, not
/// something someone came to watch — unless it carries an `onEnd` (spec
/// 2026-11-27-funnel-authoring-fidelity G): then it plays ONCE and its end
/// runs the chain (`FunnelElementsHost.videoEnded`).
///
/// Spec 2026-11-28 §1–§3: `fit` draws it in an `AVPlayerLayer`-backed box
/// (cover crops, contain letterboxes over the block's background) — an
/// absent `fit` keeps the fixed 16:9 box (R26); `controls: false` is the
/// bare layer, `true` the system player with its own accessibility, absent
/// today's `VideoPlayer` (R27); `muted: false` plays the sound, taking
/// `.playback` through `FunnelVideoSoundHold` while it plays (R28).
struct FunnelVideoView: View {
    let block: VideoBlock
    let look: RenderLook

    @State private var player: AVPlayer?
    /// The player's own state (`timeControlStatus`): what the playback word
    /// says — a 404, a video still buffering or one paused reads "paused".
    @State private var playing = false
    /// Whether playback may run: `autoplay`, or the visitor's tap.
    @State private var started: Bool
    /// A play-once video reached its end: nothing resumes it.
    @State private var ended = false
    /// Played fraction, 0...1, for the `showProgress` track.
    @State private var progress: Double = 0
    @State private var endObservers: [NSObjectProtocol] = []
    /// The item's status, watched for `.failed` (`FunnelVideoEnd.ends`).
    @State private var statusWatch: AnyCancellable?
    /// Ruling R21: an `onEnd` video not playing 10 s after it was asked to has ended.
    @State private var stallWatch = FunnelVideoStallWatch()
    @State private var timeObserver: Any?
    /// The clip's own size once the item knows it (a `fit` box without a height).
    @State private var videoSize: CGSize?
    /// An unmuted video's hold on `.playback` (R28).
    @State private var soundHold: FunnelVideoSoundHold?
    /// Between an audio interruption's `.began` and its `.ended`.
    @State private var interrupted = false
    /// Whether playback had been asked for when the interruption began.
    @State private var requestedBeforeInterruption = false
    /// An interruption ended without `.shouldResume`: paused until a tap.
    @State private var awaitingTap = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Still entering: the first frame moves, playback waits (spec
    /// 2026-10-19-funnel-motion "Element animations").
    @Environment(\.funnelPlaybackHeld) private var playbackHeld
    @Environment(\.funnelElements) private var host
    @Environment(\.funnelAudioLease) private var audioLease
    @Environment(\.funnelAudioInterruptions) private var interruptions
    @Environment(\.funnelSoundReleased) private var soundReleased
    @Environment(\.funnelVideoStallSchedule) private var stallSchedule

    /// The `showProgress` track's thickness, pt — the same on every drawer.
    static let progressTrackHeight: CGFloat = 3
    /// The unplayed part of the track: the colour at this opacity.
    static let progressTrackOpacity = 0.25
    /// How often the track follows playback, seconds.
    static let progressInterval = 0.1
    static let fitCover = "cover"
    /// The paused-by-an-interruption glyph: its circle and symbol, pt.
    static let playGlyphSize: CGFloat = 44
    static let playGlyphSymbolSize: CGFloat = 18
    static let playGlyphPlateOpacity = 0.4
    /// A growing video's least height, pt (spec 2026-11-28 §19 A,
    /// `schema::VIDEO_GROW_MIN_HEIGHT`).
    static let growMinHeight: CGFloat = 120

    init(block: VideoBlock, look: RenderLook) {
        self.block = block
        self.look = look
        _started = State(initialValue: block.autoplay)
    }

    /// Reduce Motion or Low Power Mode: the poster stands in for the loop.
    /// A play-once video still plays — it is no loop, and its end is how
    /// the page moves on.
    private var stillOnly: Bool {
        !block.onEnd && (reduceMotion || ProcessInfo.processInfo.isLowPowerModeEnabled)
    }

    /// `controls: true`: the system's controls are the whole interface —
    /// no tap-to-play and no single-element collapse, so VoiceOver reaches them.
    private var systemControlsOnly: Bool { block.controls == true }

    /// The poster, drawn with the video's fit.
    private var posterURL: URL? { block.poster.flatMap(URL.init(string:)) }

    /// Paused, and only a tap restarts it: the interruption or the page's
    /// leave stopped the sound.
    private var silenced: Bool { !block.muted && (interrupted || soundReleased) }

    var body: some View {
        Group {
            if stillOnly, let poster = posterURL {
                if block.fit == nil {
                    FunnelAsyncImage(url: poster) { $0.resizable().scaledToFit() } placeholder: { Color.clear }
                } else {
                    fitBox { posterPicture(poster) }
                }
            } else if let player {
                playerSurface(player)
                    .overlay(alignment: .bottom) { progressTrack }
                    .overlay { if awaitingTap && block.controls == false { playGlyph } }
                    .modifier(TapToPlay(enabled: !systemControlsOnly && (!block.autoplay || awaitingTap), toggle: togglePlayback))
            } else if block.fit != nil {
                fitBox { posterURL.map(posterPicture) }
            } else {
                Color.clear
            }
        }
        .onAppear(perform: startPlayer)
        .onChange(of: playbackHeld) { held in
            resumeIfAllowed()
            // An off-screen carousel slide or a page still entering does not
            // play: its watchdog waits, and restarts when it may play again.
            if held {
                stallWatch.cancel()
            } else if FunnelVideoStallWatch.runs(onEnd: block.onEnd, requested: started, held: pausedForSound, ended: ended) {
                stallWatch.arm(onStall: reportEnd)
            }
        }
        .onChange(of: soundReleased) { released in
            // The page is being left, or the funnel finished and keeps its
            // last page: an unmuted video stops and gives `.playback` back.
            guard !block.muted else { return }
            if released {
                stallWatch.cancel()
                soundHold?.silence()
                player?.pause()
            } else if let player {
                // Released no more: a fresh hold, so the next unmuted play
                // takes `.playback` again (a stopped hold never does).
                soundHold = FunnelVideoSoundHold(player: player, lease: audioLease)
            }
        }
        .onReceive(interruptions, perform: interruption)
        .onReceive(host.videoReplays.filter { [blockId = block.blockId] in $0 == blockId }) { _ in replay() }
        .onReceive(playingStatus) { now in
            playing = now
            if now { stallWatch.began() }
        }
        .onReceive(presentationSize) { size in
            if size.width > 0, size.height > 0 { videoSize = size }
        }
        .onDisappear(perform: stopPlayer)
        .modifier(
            FunnelVideoAccessibility(collapsed: !systemControlsOnly, playing: playing, toggle: togglePlayback))
        .funnelStyle(block.style, look.bodyType)
    }

    /// The player's surface. Without a `fit`, exactly today's box: 16:9,
    /// the picture fitted inside it (R26).
    @ViewBuilder
    private func playerSurface(_ player: AVPlayer) -> some View {
        if block.fit == nil {
            if block.controls == false {
                FunnelPlayerLayerView(player: player, gravity: .resizeAspect)
                    .aspectRatio(MediaFormat.videoAspectRatio, contentMode: .fit)
            } else {
                VideoPlayer(player: player)
                    .aspectRatio(MediaFormat.videoAspectRatio, contentMode: .fit)
            }
        } else {
            fitBox {
                if let poster = posterURL { posterPicture(poster) }
                if block.controls == false {
                    FunnelPlayerLayerView(player: player, gravity: gravity)
                } else {
                    FunnelSystemPlayerView(player: player, gravity: gravity)
                }
            }
        }
    }

    private var gravity: AVLayerVideoGravity {
        block.fit == Self.fitCover ? .resizeAspectFill : .resizeAspect
    }

    /// The poster in the video's fit, so the swap to the first frame does
    /// not jump.
    private func posterPicture(_ url: URL) -> some View {
        FunnelAsyncImage(url: url) { image in
            image.resizable().aspectRatio(contentMode: block.fit == Self.fitCover ? .fill : .fit)
        } placeholder: {
            MediaFormat.unloaded
        }
    }

    /// The `fit` box (§1): the block's width by its height; without a
    /// height, full width at the clip's own aspect — the poster's before
    /// the clip has a size, 16:9 with neither. The layers fill it; the
    /// letterbox shows the block's background (`funnelStyle`), else nothing.
    ///
    /// `grow` (§19 A): the box is as tall as its arrangement offers — the
    /// page body's remaining height, the column handing it the free space
    /// (`FunnelChildPlacement.grows`) — and never under `growMinHeight`,
    /// its ideal when nothing is offered. The resolver dropped any height.
    @ViewBuilder
    private func fitBox<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if block.grow {
            Color.clear
                .overlay(ZStack { content() })
                .frame(
                    maxWidth: .infinity, minHeight: Self.growMinHeight, idealHeight: Self.growMinHeight,
                    maxHeight: .infinity
                )
                .clipped()
        } else if block.style.height != nil {
            Color.clear
                .overlay(ZStack { content() })
                .frame(maxWidth: .infinity)
                .clipped()
        } else if #available(iOS 16.0, macOS 13.0, *) {
            FunnelVideoNaturalBox(videoAspect: videoSize.map { $0.width / $0.height }) {
                ZStack { content() }
                if let poster = posterURL {
                    // Sizing only: the poster's natural aspect before the clip's.
                    FunnelAsyncImage(url: poster) { $0.resizable().scaledToFit() } placeholder: { MediaFormat.unloaded }
                        .hidden()
                }
            }
            .clipped()
        } else {
            ZStack { content() }
                .aspectRatio(videoSize.map { $0.width / $0.height } ?? MediaFormat.videoAspectRatio, contentMode: .fit)
                .clipped()
        }
    }

    /// Paused by an interruption with no `.shouldResume`: a play glyph on
    /// the bare layer says a tap plays it (the system controls show it
    /// themselves).
    private var playGlyph: some View {
        Image(systemName: "play.fill")
            .font(.system(size: Self.playGlyphSymbolSize, weight: .bold))
            .foregroundColor(.white)
            .frame(width: Self.playGlyphSize, height: Self.playGlyphSize)
            .background(Circle().fill(Color.black.opacity(Self.playGlyphPlateOpacity)))
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }

    /// `showProgress`: a thin bar along the bottom edge, filled to the
    /// playback position.
    @ViewBuilder private var progressTrack: some View {
        if let color = funnelColor(block.progressColor) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(color.opacity(Self.progressTrackOpacity))
                    Rectangle().fill(color).frame(width: geo.size.width * progress)
                }
            }
            .frame(height: Self.progressTrackHeight)
            .accessibilityHidden(true)
        }
    }

    private func startPlayer() {
        guard !stillOnly else { return }
        guard !FunnelVideoEnd.endsBeforePlaying(url: block.url), let url = URL(string: block.url) else {
            // Ruling R19: a source that can never play is its end, or the
            // page it holds could never be left.
            if block.onEnd { DispatchQueue.main.async(execute: reportEnd) }
            return
        }
        stallWatch = FunnelVideoStallWatch(schedule: stallSchedule)
        let player = AVPlayer(url: url)
        player.isMuted = block.muted
        player.actionAtItemEnd = block.onEnd ? .pause : .none
        if !block.muted { soundHold = FunnelVideoSoundHold(player: player, lease: audioLease) }
        endObservers = FunnelVideoEnd.notifications.map { name in
            NotificationCenter.default.addObserver(
                forName: name,
                object: player.currentItem,
                queue: .main
            ) { [onEnd = block.onEnd] _ in
                guard onEnd else {
                    // A loop: start over (a failed loop stays on its frame).
                    if name == .AVPlayerItemDidPlayToEndTime {
                        player.seek(to: .zero)
                        player.play()
                    }
                    return
                }
                reportEnd()
            }
        }
        if block.onEnd, let item = player.currentItem {
            statusWatch = item.publisher(for: \.status)
                .receive(on: DispatchQueue.main)
                .sink { status in if FunnelVideoEnd.ends(status) { reportEnd() } }
        }
        if block.progressColor != nil {
            timeObserver = player.addPeriodicTimeObserver(
                forInterval: CMTime(seconds: Self.progressInterval, preferredTimescale: 600),
                queue: .main
            ) { [weak player] time in
                guard let duration = player?.currentItem?.duration.seconds,
                    duration.isFinite, duration > 0
                else { return }
                progress = min(1, max(0, time.seconds / duration))
            }
        }
        self.player = player
        if FunnelVideoStallWatch.runs(onEnd: block.onEnd, requested: started, held: playbackHeld, ended: ended) {
            stallWatch.arm(onStall: reportEnd)
        }
        resumeIfAllowed()
    }

    /// `replayVideo` (spec 2026-11-28 §19 B): the clip starts over from 0
    /// with its own settings — muted or not, controls as they are — and
    /// plays (a tap-to-play video included: the replay is the request).
    /// Its end is cleared, so the next end is told to the session again
    /// (the session has already cleared it and holds the page again); the
    /// R21 watchdog is armed afresh, and an unmuted clip takes `.playback`
    /// again through its hold. Elements the last end revealed stay. A
    /// failed item cannot seek: the player is built again.
    private func replay() {
        guard !stillOnly else { return }
        ended = false
        progress = 0
        started = true
        awaitingTap = false
        interrupted = false
        guard let player, player.currentItem?.status != .failed else {
            stopPlayer()
            startPlayer()
            return
        }
        stallWatch.cancel()
        stallWatch = FunnelVideoStallWatch(schedule: stallSchedule)
        if !block.muted, soundHold == nil, !soundReleased {
            soundHold = FunnelVideoSoundHold(player: player, lease: audioLease)
        }
        if FunnelVideoStallWatch.runs(
            onEnd: block.onEnd, requested: true, held: playbackHeld || pausedForSound, ended: false)
        {
            stallWatch.arm(onStall: reportEnd)
        }
        player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { _ in
            DispatchQueue.main.async(execute: resumeIfAllowed)
        }
    }

    /// A play-once video ended — played through, or failed to (R19) — once
    /// per appearance: the session also refuses a second end.
    private func reportEnd() {
        stallWatch.cancel()
        guard block.onEnd, !ended else { return }
        ended = true
        progress = 1
        host.videoEnded(block.blockId)
    }

    private func stopPlayer() {
        stallWatch.cancel()
        endObservers.forEach(NotificationCenter.default.removeObserver)
        statusWatch = nil
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        endObservers = []
        timeObserver = nil
        // Leaving the page (or the funnel) gives `.playback` back at once.
        soundHold?.stop()
        soundHold = nil
        player?.pause()
        player = nil
    }

    /// Paused for the sound's sake: an interruption, the page's leave, or
    /// an interruption that ended without `.shouldResume` (until a tap).
    private var pausedForSound: Bool { silenced || awaitingTap }

    /// Plays unless held by the entrance, waiting for a tap, done, or
    /// stopped for the sound's sake.
    private func resumeIfAllowed() {
        guard let player else { return }
        if playbackHeld || !started || ended || pausedForSound { player.pause() } else { player.play() }
    }

    /// An audio interruption (R28) — a phone call, Siri. `.began` pauses an
    /// unmuted video, and is no stall: the R21 watchdog is disarmed, as for
    /// `playbackHeld`. `.ended` resumes only with `.shouldResume`; without
    /// it the video waits for the visitor's tap.
    private func interruption(_ event: FunnelAudioInterruption) {
        guard !block.muted, player != nil, !ended else { return }
        switch event {
        case .began:
            requestedBeforeInterruption = started && !awaitingTap
            interrupted = true
            stallWatch.cancel()
            soundHold?.release()
            resumeIfAllowed()
        case .ended(let shouldResume):
            guard interrupted else { return }
            interrupted = false
            if shouldResume || !requestedBeforeInterruption {
                if FunnelVideoStallWatch.runs(
                    onEnd: block.onEnd, requested: started, held: playbackHeld || pausedForSound, ended: ended)
                {
                    stallWatch.arm(onStall: reportEnd)
                }
                resumeIfAllowed()
            } else {
                awaitingTap = true
                resumeIfAllowed()
            }
        }
    }

    /// `playing` as the player reports it (its initial value included), on
    /// the main queue; `false` with no player.
    private var playingStatus: AnyPublisher<Bool, Never> {
        guard let player else { return Just(false).eraseToAnyPublisher() }
        return player.publisher(for: \.timeControlStatus)
            .map { $0 == .playing }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .eraseToAnyPublisher()
    }

    /// The clip's size, once its item knows it; zero before.
    private var presentationSize: AnyPublisher<CGSize, Never> {
        guard let item = player?.currentItem else { return Just(.zero).eraseToAnyPublisher() }
        return item.publisher(for: \.presentationSize)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .eraseToAnyPublisher()
    }

    /// A tap (a non-autoplay video, or one an interruption left paused) or
    /// VoiceOver's activate: pause a playing video, resume a paused one. A
    /// play-once video that ended stays ended.
    private func togglePlayback() {
        guard let player, !ended else { return }
        if player.timeControlStatus == .paused {
            // A tap-to-play video's watchdog runs from the tap that asked it
            // to play — and again from the tap after an interruption.
            if !started || awaitingTap,
                FunnelVideoStallWatch.runs(onEnd: block.onEnd, requested: true, held: playbackHeld, ended: ended)
            {
                stallWatch.arm(onStall: reportEnd)
            }
            started = true
            awaitingTap = false
            interrupted = false
            if soundReleased, !block.muted { return }
            player.play()
        } else {
            player.pause()
        }
    }
}

/// The video's single accessibility element — its true playback state, read
/// from the player itself (spec 2026-11-11-funnel-followups §2.2). It is the
/// LABEL, not the value: inside a carousel the pager's position value ("2 of
/// 5") reaches every exposed element and wins over one set here. A media
/// element (`.isImage`): the pager's adjustable action reaches it too, and
/// with no role of its own it would read as a slider. One element, so the
/// player's own controls are out of VoiceOver's reach: its default action
/// pauses and resumes the loop instead (WCAG 2.2.2). `controls: true` (spec
/// 2026-11-28 §2) leaves the system controls reachable instead.
private struct FunnelVideoAccessibility: ViewModifier {
    let collapsed: Bool
    let playing: Bool
    let toggle: () -> Void

    func body(content: Content) -> some View {
        if collapsed {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isImage)
                .accessibilityLabel(FunnelPlaybackA11y.value(playing: playing))
                .accessibilityIdentifier(FunnelPlaybackA11y.identifier)
                .accessibilityAction { toggle() }
        } else {
            content
        }
    }
}

/// An unmuted video's hold on `.playback` (R28): taken while its player
/// plays (or buffers to play) with the sound on, given back the moment it
/// pauses — at its end, a tap, the system controls, an interruption — or
/// is muted, and when the view lets it go (page leave, funnel close).
/// Watches the player itself, so every way it stops is covered.
final class FunnelVideoSoundHold {
    private let lease: FunnelAudioCategoryLease
    private weak var player: AVPlayer?
    private var watch: AnyCancellable?
    private var holding = false

    init(player: AVPlayer, lease: FunnelAudioCategoryLease) {
        self.lease = lease
        self.player = player
        watch = player.publisher(for: \.timeControlStatus)
            .combineLatest(player.publisher(for: \.isMuted))
            .map { status, muted in status != .paused && !muted }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] audible in self?.hold(audible) }
    }

    /// Gives the category back now; the player's next audible play takes it again.
    func release() { hold(false) }

    /// Gives the category back for good.
    func stop() {
        watch = nil
        hold(false)
    }

    /// The page is being left or the funnel finished: the video stops and
    /// the category comes back for good (a new hold takes it again).
    func silence() {
        stop()
        player?.pause()
    }

    private func hold(_ audible: Bool) {
        guard audible != holding else { return }
        holding = audible
        if audible { lease.acquireVideo() } else { lease.releaseVideo() }
    }

    deinit {
        if holding { lease.releaseVideo() }
    }
}

/// A `fit` box with no height (spec 2026-11-28 §1): full proposed width at
/// the clip's aspect, else the poster's (the second child, drawn hidden for
/// its natural size), else 16:9. Every child fills the box.
@available(iOS 16.0, macOS 13.0, *)
private struct FunnelVideoNaturalBox: Layout {
    let videoAspect: CGFloat?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 0
        var aspect = MediaFormat.videoAspectRatio
        if let videoAspect, videoAspect > 0 {
            aspect = videoAspect
        } else if subviews.count > 1 {
            let poster = subviews[1].sizeThatFits(.unspecified)
            if poster.width > 0, poster.height > 0 { aspect = poster.width / poster.height }
        }
        return CGSize(width: width, height: width / aspect)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(
                at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: ProposedViewSize(bounds.size))
        }
    }
}

/// The bare player layer (`controls: false`, or a `fit` without chrome):
/// `AVPlayerLayer` with the fit's gravity and a clear background, so the
/// letterbox shows the block's own. It takes no touch: a tap reaches the
/// SwiftUI tap-to-play above it.
#if canImport(UIKit)
    struct FunnelPlayerLayerView: UIViewRepresentable {
        let player: AVPlayer
        let gravity: AVLayerVideoGravity

        final class LayerView: UIView {
            override class var layerClass: AnyClass { AVPlayerLayer.self }
            var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        }

        func makeUIView(context: Context) -> LayerView {
            let view = LayerView()
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
            updateUIView(view, context: context)
            return view
        }

        func updateUIView(_ view: LayerView, context: Context) {
            if view.playerLayer.player !== player { view.playerLayer.player = player }
            view.playerLayer.videoGravity = gravity
        }
    }

    /// The system player with its controls (`controls` true or absent)
    /// when a `fit` is set: `AVPlayerViewController` with the fit's gravity.
    struct FunnelSystemPlayerView: UIViewControllerRepresentable {
        let player: AVPlayer
        let gravity: AVLayerVideoGravity

        func makeUIViewController(context: Context) -> AVPlayerViewController {
            let controller = AVPlayerViewController()
            controller.showsPlaybackControls = true
            controller.view.backgroundColor = .clear
            updateUIViewController(controller, context: context)
            return controller
        }

        func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
            if controller.player !== player { controller.player = player }
            controller.videoGravity = gravity
        }
    }
#elseif canImport(AppKit)
    struct FunnelPlayerLayerView: NSViewRepresentable {
        let player: AVPlayer
        let gravity: AVLayerVideoGravity

        final class LayerView: NSView {
            let playerLayer = AVPlayerLayer()
            override init(frame: NSRect) {
                super.init(frame: frame)
                wantsLayer = true
                layer = playerLayer
                playerLayer.backgroundColor = .clear
            }
            required init?(coder: NSCoder) { nil }
            override func hitTest(_ point: NSPoint) -> NSView? { nil }
        }

        func makeNSView(context: Context) -> LayerView {
            let view = LayerView()
            updateNSView(view, context: context)
            return view
        }

        func updateNSView(_ view: LayerView, context: Context) {
            if view.playerLayer.player !== player { view.playerLayer.player = player }
            view.playerLayer.videoGravity = gravity
        }
    }

    struct FunnelSystemPlayerView: NSViewRepresentable {
        let player: AVPlayer
        let gravity: AVLayerVideoGravity

        func makeNSView(context: Context) -> AVPlayerView {
            let view = AVPlayerView()
            view.controlsStyle = .inline
            updateNSView(view, context: context)
            return view
        }

        func updateNSView(_ view: AVPlayerView, context: Context) {
            if view.player !== player { view.player = player }
            view.videoGravity = gravity
        }
    }
#endif

/// Ruling R19: what ends a play-once video (`onEnd`) for the session. A
/// video with an `onEnd` holds its page's Continue until it ends, so a
/// playback error — a dead link, an unsupported source — must count as its
/// end, or the visitor could never leave the page.
enum FunnelVideoEnd {
    /// Reaching the end, or failing to.
    static let notifications: [Notification.Name] = [
        .AVPlayerItemDidPlayToEndTime,
        .AVPlayerItemFailedToPlayToEndTime,
    ]

    /// Whether the item's status ends it: a `.failed` item never plays.
    static func ends(_ status: AVPlayerItem.Status) -> Bool { status == .failed }

    /// Whether the source ends it before any player exists: a URL that
    /// does not parse.
    static func endsBeforePlaying(url: String) -> Bool { URL(string: url) == nil }
}

/// Ruling R21: an `onEnd` video that has not begun playing `seconds` after
/// it was asked to play is treated as ended — a stall, like a playback
/// error (R19) — so a clip that hangs (a server that never answers, a
/// stream that never buffers) cannot hold its page. Armed when playback is
/// requested and not held; cancelled when playback begins, when it is held
/// (a carousel slide no longer current) and when the video leaves the
/// screen. `schedule` is the main queue, injectable for tests.
final class FunnelVideoStallWatch {
    static let seconds: TimeInterval = 10

    /// Whether the watch runs: a play-once video asked to play (autoplay, or
    /// tapped), not held — an off-screen carousel slide or a page still
    /// entering never plays — and not ended.
    static func runs(onEnd: Bool, requested: Bool, held: Bool, ended: Bool) -> Bool {
        onEnd && requested && !held && !ended
    }
    private let schedule: (TimeInterval, DispatchWorkItem) -> Void
    private var pending: DispatchWorkItem?
    private var begun = false

    init(schedule: @escaping (TimeInterval, DispatchWorkItem) -> Void = { delay, item in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }) {
        self.schedule = schedule
    }

    func arm(onStall: @escaping () -> Void) {
        guard !begun else { return }
        pending?.cancel()
        let item = DispatchWorkItem(block: onStall)
        pending = item
        schedule(Self.seconds, item)
    }

    func began() {
        begun = true
        cancel()
    }

    func cancel() {
        pending?.cancel()
        pending = nil
    }
}

private struct FunnelVideoStallScheduleKey: EnvironmentKey {
    static let defaultValue: (TimeInterval, DispatchWorkItem) -> Void = { delay, item in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }
}

extension EnvironmentValues {
    /// The R21 watchdog's clock (the main queue; tests inject one).
    var funnelVideoStallSchedule: (TimeInterval, DispatchWorkItem) -> Void {
        get { self[FunnelVideoStallScheduleKey.self] }
        set { self[FunnelVideoStallScheduleKey.self] = newValue }
    }
}

/// A video that waits for a tap takes one; any other video's hit-testing
/// stays exactly as before.
private struct TapToPlay: ViewModifier {
    let enabled: Bool
    let toggle: () -> Void

    func body(content: Content) -> some View {
        if enabled {
            content.contentShape(Rectangle()).onTapGesture(perform: toggle)
        } else {
            content
        }
    }
}

struct FunnelGalleryView: View {
    let block: GalleryBlock
    let look: RenderLook

    init(block: GalleryBlock, look: RenderLook) {
        self.block = block
        self.look = look
    }

    /// `columns` is always filled by the resolver, so no default is
    /// invented here; the tiles sit `look.galleryGap` apart.
    private var columns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: CGFloat(look.galleryGap)),
            count: max(1, block.columns))
    }

    /// A tile's drawn width, at most: the screen split into the columns.
    @MainActor
    private var galleryTileWidth: CGFloat {
        funnelScreenMetrics().width / CGFloat(max(1, block.columns))
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: CGFloat(look.galleryGap)) {
            ForEach(block.urls, id: \.self) { url in
                FunnelAsyncImage(url: URL(string: url), targetWidth: galleryTileWidth) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Color.clear
                }
                .clipped()
                // As an image's: the hit area is the tile, not the overflow.
                .contentShape(Rectangle())
            }
        }
        .funnelStyle(block.style, look.bodyType)
    }
}
