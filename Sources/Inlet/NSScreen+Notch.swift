import AppKit

extension NSScreen {
    var hasNotch: Bool { safeAreaInsets.top > 0 }

    /// Size of the hardware notch, or a synthetic notch-sized pill on screens without one.
    var notchSize: CGSize {
        if hasNotch, let left = auxiliaryTopLeftArea, let right = auxiliaryTopRightArea {
            return CGSize(width: frame.width - left.width - right.width, height: safeAreaInsets.top)
        }
        let menuBarHeight = frame.maxY - visibleFrame.maxY
        return CGSize(width: 190, height: max(menuBarHeight, 24))
    }
}
