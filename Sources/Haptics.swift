import UIKit

/// Small wrapper around the iPhone's Taptic Engine.
final class Haptics {
    static let shared = Haptics()

    private let soft = UIImpactFeedbackGenerator(style: .soft)
    private let light = UIImpactFeedbackGenerator(style: .light)
    private let medium = UIImpactFeedbackGenerator(style: .medium)
    private let heavy = UIImpactFeedbackGenerator(style: .heavy)
    private let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private let selection = UISelectionFeedbackGenerator()
    private let notify = UINotificationFeedbackGenerator()

    private init() {
        [soft, light, medium, heavy, rigid].forEach { $0.prepare() }
        selection.prepare()
        notify.prepare()
    }

    var enabled: Bool { UserDefaults.standard.object(forKey: "haptics") as? Bool ?? true }

    /// A crisp click; intensity 0...1
    func tick(_ intensity: Double = 0.6) {
        guard enabled else { return }
        rigid.impactOccurred(intensity: CGFloat(clamp(intensity, 0.05, 1)))
        rigid.prepare()
    }
    func tap() { guard enabled else { return }; light.impactOccurred(); light.prepare() }
    func softTap() { guard enabled else { return }; soft.impactOccurred(); soft.prepare() }
    func pop() { guard enabled else { return }; medium.impactOccurred(intensity: 1); medium.prepare() }
    func thud() { guard enabled else { return }; heavy.impactOccurred(intensity: 1); heavy.prepare() }
    func select() { guard enabled else { return }; selection.selectionChanged(); selection.prepare() }
    func success() { guard enabled else { return }; notify.notificationOccurred(.success); notify.prepare() }
}
