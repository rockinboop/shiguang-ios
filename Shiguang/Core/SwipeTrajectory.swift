import Foundation

/// Horizontal swipes rise into an arch, while a vertical deletion follows the finger.
enum SwipeTrajectory {
    static func offset(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) -> CGSize {
        let distance = max(width * 1.2, 1)
        let progress = min(abs(x) / distance, 1)
        let lift = min(height * 0.15, 100)
        let arc = -4 * lift * progress * (1 - progress)
        // Ease between gesture directions rather than jumping when crossing a diagonal.
        let horizontal = min(max((abs(x) / max(abs(y), 1) - 0.8) / 0.4, 0), 1)
        return CGSize(width: x, height: y * (1 - horizontal * 0.8) + arc * horizontal)
    }
}
