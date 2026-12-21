//  FunnelVideoAudio.swift — the view layer's side of a video's sound
//  (spec 2026-11-28 §3, R28): the audio interruptions a video hears, and
//  the environment that hands a video its lease, its interruptions and the
//  page's release. The lease itself (`FunnelSounds.swift`) knows no SwiftUI.

import AVFoundation
import Combine
import SwiftUI

/// An audio-session interruption as a video sees it (a phone call, Siri):
/// `.began` pauses it; `.ended` resumes it only when the system says it
/// should (R28).
enum FunnelAudioInterruption: Equatable {
    case began
    case ended(shouldResume: Bool)

    /// The system's interruptions; none where there is no audio session.
    static var system: AnyPublisher<FunnelAudioInterruption, Never> {
        #if os(iOS)
            return NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
                .compactMap(FunnelAudioInterruption.init(notification:))
                .eraseToAnyPublisher()
        #else
            return Empty().eraseToAnyPublisher()
        #endif
    }

    #if os(iOS)
        init?(notification: Notification) {
            guard let info = notification.userInfo,
                let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                let type = AVAudioSession.InterruptionType(rawValue: raw)
            else { return nil }
            switch type {
            case .began:
                self = .began
            case .ended:
                let options = (info[AVAudioSessionInterruptionOptionKey] as? UInt).map(
                    AVAudioSession.InterruptionOptions.init(rawValue:)) ?? []
                self = .ended(shouldResume: options.contains(.shouldResume))
            @unknown default:
                return nil
            }
        }
    #endif
}

private struct FunnelAudioLeaseKey: EnvironmentKey {
    static let defaultValue = FunnelAudioCategoryLease.shared
}

private struct FunnelAudioInterruptionsKey: EnvironmentKey {
    static let defaultValue = FunnelAudioInterruption.system
}

private struct FunnelSoundReleasedKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The lease an unmuted video takes `.playback` through (tests inject one).
    var funnelAudioLease: FunnelAudioCategoryLease {
        get { self[FunnelAudioLeaseKey.self] }
        set { self[FunnelAudioLeaseKey.self] = newValue }
    }

    /// Where a video hears about audio interruptions (tests inject them).
    var funnelAudioInterruptions: AnyPublisher<FunnelAudioInterruption, Never> {
        get { self[FunnelAudioInterruptionsKey.self] }
        set { self[FunnelAudioInterruptionsKey.self] = newValue }
    }

    /// The page is being left, or the funnel finished and keeps its last
    /// page: an unmuted video on it stops and gives the category back.
    var funnelSoundReleased: Bool {
        get { self[FunnelSoundReleasedKey.self] }
        set { self[FunnelSoundReleasedKey.self] = newValue }
    }
}
