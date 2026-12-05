import UIKit

/// The Earthshine mark shown while the console opens. Its satellite circles
/// the cut ring once every 2.4 seconds; with Reduce Motion it stays still.
final class LaunchMarkView: UIImageView {
    static let orbitKey = "launch.orbit"

    init() {
        super.init(image: UIImage(resource: .launchMark))
        contentMode = .scaleAspectFit
        tintColor = .label
        isAccessibilityElement = true
        accessibilityIdentifier = "launch.mark"
        accessibilityLabel = String(localized: "Opening Earthshine…")
        NotificationCenter.default.addObserver(self, selector: #selector(updateMotion),
            name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var isHidden: Bool {
        didSet { updateMotion() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateMotion()
    }

    @objc private func updateMotion() {
        let key = Self.orbitKey
        guard window != nil, !isHidden, !UIAccessibility.isReduceMotionEnabled else {
            layer.removeAnimation(forKey: key)
            return
        }
        guard layer.animation(forKey: key) == nil else { return }
        let orbit = CABasicAnimation(keyPath: "transform.rotation.z")
        orbit.fromValue = 0
        orbit.toValue = 2 * Double.pi
        orbit.duration = 2.4
        orbit.timingFunction = CAMediaTimingFunction(name: .linear)
        orbit.repeatCount = .infinity
        layer.add(orbit, forKey: key)
    }
}
