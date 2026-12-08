// CountlySessionReplaySwiftUI.swift
//
// This code is provided under the MIT License.
//
// Please visit www.count.ly for more information.

#if os(iOS)
import SwiftUI
import UIKit
#if canImport(CountlySessionReplay)
import CountlySessionReplay
#endif

public extension View {
    /// This is an experimental feature and it can have breaking changes.
    /// Masks this view in Session Replay recordings: the texts where it is become placeholders.
    /// - Parameter isEnabled: Whether the view is masked, so that it can follow the app's state. Masked by default.
    func countlyMask(_ isEnabled: Bool = true) -> some View {
        overlay(CountlySessionReplayMarker(mode: .mask, isEnabled: isEnabled))
    }

    /// This is an experimental feature and it can have breaking changes.
    /// Blocks this view in Session Replay recordings: it becomes an empty box, and nothing in it is recorded.
    /// - Parameter isEnabled: Whether the view is blocked, so that it can follow the app's state. Blocked by default.
    func countlyBlock(_ isEnabled: Bool = true) -> some View {
        overlay(CountlySessionReplayMarker(mode: .block, isEnabled: isEnabled))
    }
}

/// The invisible marker the modifiers lay over their content. The recorder finds it by where it is on the screen, since
/// SwiftUI content has no views of its own to mark.
struct CountlySessionReplayMarker: View {
    let mode: CountlySessionReplayMarkerMode
    let isEnabled: Bool

    /// The marker, which takes no touches and is hidden from accessibility.
    var body: some View {
        CountlySessionReplayMarkerRepresentable(mode: mode, isEnabled: isEnabled)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The marker view in SwiftUI.
struct CountlySessionReplayMarkerRepresentable: UIViewRepresentable {
    let mode: CountlySessionReplayMarkerMode
    let isEnabled: Bool

    /// Makes the marker view.
    func makeUIView(context: Context) -> CountlySessionReplayMarkerView {
        let marker = CountlySessionReplayMarkerView()
        updateUIView(marker, context: context)
        return marker
    }

    /// Keeps the marker view in step with the modifier.
    func updateUIView(_ marker: CountlySessionReplayMarkerView, context: Context) {
        marker.mode = mode
        marker.isActive = isEnabled
    }
}
#endif
