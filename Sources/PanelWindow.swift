import AppKit

final class PanelWindow: NSPanel {
    override var canBecomeKey: Bool { true }

    /** Grow from the status item without changing window geometry or the layout underneath. */
    func reveal(from itemX: CGFloat) {
        guard !isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let view = contentView, let layer = view.layer else { return }

        let origin = CGPoint(x: itemX - frame.minX, y: view.isFlipped ? 0 : view.bounds.height)
        let scale = CABasicAnimation(keyPath: "transform")
        let inset = CGFloat(0.06)
        let dx = (origin.x - layer.anchorPoint.x * view.bounds.width) * inset
        let dy = (origin.y - layer.anchorPoint.y * view.bounds.height) * inset
        scale.fromValue = CATransform3DMakeAffineTransform(
            CGAffineTransform(a: 1 - inset, b: 0, c: 0, d: 1 - inset, tx: dx, ty: dy))
        scale.toValue = CATransform3DIdentity
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        let reveal = CAAnimationGroup()
        scale.duration = 0.18
        fade.duration = 0.14
        reveal.animations = [scale, fade]
        reveal.duration = scale.duration
        reveal.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(reveal, forKey: "reveal")
    }
}
