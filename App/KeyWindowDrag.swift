// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics

/// Dragging a key window on the Combination page: grab the left end to move the bottom key, the right end to move the top key, or
/// the middle to slide the whole window. The bar spans the 128 keys, so each key is `width / 128` wide. Pure, so it is tested without a screen.
struct KeyWindowDrag: Equatable {
    enum Zone: Equatable { case bottom, top, move }

    let zone: Zone
    let startLow: Int
    let startHigh: Int
    /// The key under the pointer at the start, and (for an end) how far that was from the end itself, so the end does not jump.
    let startKey: Int
    let grabOffset: Int

    static let keys = 128
    /// How close to an end, in points, still counts as grabbing it.
    static let edgeReach: CGFloat = 8

    static func key(atX x: CGFloat, width: CGFloat) -> Int {
        guard width > 0 else { return 0 }
        return min(max(Int((x / width * CGFloat(keys)).rounded(.down)), 0), keys - 1)
    }

    /// Starts a drag at `x` on a bar `width` points wide whose window is `low ... high`.
    init(startX x: CGFloat, width: CGFloat, low rawLow: Int, high rawHigh: Int) {
        let low = min(rawLow, rawHigh), high = max(rawLow, rawHigh) // an upside-down window is straightened by the first drag
        let step = width / CGFloat(Self.keys)
        let lowX = CGFloat(low) * step, highX = CGFloat(high + 1) * step
        startLow = low
        startHigh = high
        startKey = Self.key(atX: x, width: width)
        if x < lowX - Self.edgeReach / 2 {
            zone = .bottom // outside, to the left: pull the bottom end to here
        } else if x > highX + Self.edgeReach / 2 {
            zone = .top
        } else if abs(x - lowX) <= Self.edgeReach, abs(x - highX) <= Self.edgeReach {
            zone = x < (lowX + highX) / 2 ? .bottom : .top // a window narrower than both reaches: the nearer end
        } else if abs(x - lowX) <= Self.edgeReach {
            zone = .bottom
        } else if abs(x - highX) <= Self.edgeReach {
            zone = .top
        } else {
            zone = .move
        }
        switch zone {
        case .bottom: grabOffset = (x < lowX - Self.edgeReach / 2) ? 0 : startKey - low
        case .top: grabOffset = (x > highX + Self.edgeReach / 2) ? 0 : startKey - high
        case .move: grabOffset = 0
        }
    }

    /// The window after the pointer has moved to `x`. A window never turns upside down and stays inside C-1 … G9.
    func window(atX x: CGFloat, width: CGFloat) -> (low: Int, high: Int) {
        let key = Self.key(atX: x, width: width)
        switch zone {
        case .bottom:
            return (min(max(key - grabOffset, 0), startHigh), startHigh)
        case .top:
            return (startLow, max(min(key - grabOffset, Self.keys - 1), startLow))
        case .move:
            let size = startHigh - startLow
            let low = min(max(startLow + key - startKey, 0), Self.keys - 1 - size)
            return (low, low + size)
        }
    }
}
