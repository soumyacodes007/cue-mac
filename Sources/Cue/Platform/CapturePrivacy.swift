import AppKit

/// Keeps Cue's windows out of screenshots, recordings and screen sharing (`sharingType = .none`).
///
/// macOS 26 ignores `.none` on a window that was switched from `.none` to `.readOnly` earlier in its
/// life, so after hiding again Cue checks what the window server reports and, if the window is still
/// capturable, swaps in a fresh window.
enum CapturePrivacy {
    static func sharingType(hidden: Bool) -> NSWindow.SharingType { hidden ? .none : .readOnly }

    /// What the window server will hand to screen capture for this window.
    static func isCapturable(_ window: NSWindow) -> Bool {
        guard window.windowNumber > 0,
              let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(window.windowNumber)) as? [[String: Any]],
              let state = info.first?[kCGWindowSharingState as String] as? Int else { return false }
        return state != Int(NSWindow.SharingType.none.rawValue)
    }

    /// Applies the setting; returns true when the window must be rebuilt to really be hidden.
    @discardableResult
    static func apply(hidden: Bool, to window: NSWindow) -> Bool {
        window.sharingType = sharingType(hidden: hidden)
        return hidden && window.isVisible && isCapturable(window)
    }
}
