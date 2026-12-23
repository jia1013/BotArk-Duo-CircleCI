import Foundation

// Run the actual coordinator and updateUIView with synchronous unmark callbacks.
@propertyWrapper final class Binding<T> {
    var projectedValue: Binding<T> { self }
    var writes = 0
    var wrappedValue: T { didSet { writes += 1 } }
    init(_ value: T) { wrappedValue = value }
}
protocol UITextViewDelegate: AnyObject { func textViewDidChange(_ view: UITextView) }
final class UITextView {
    var text: String! = "" { didSet { replacements += 1 } }
    var replacements = 0
    var markedTextRange: NSRange?
    var selectedRange = NSRange()
    var isEditable = true, isFirstResponder = true
    var accessibilityLabel: String?
    weak var delegate: UITextViewDelegate?
    func unmarkText() {
        markedTextRange = nil
        text = "候选"
        delegate?.textViewDidChange(self)
    }
    func setContentOffset(_ point: CGPoint, animated: Bool) {}
    func scrollRangeToVisible(_ range: NSRange) {}
    func invalidateIntrinsicContentSize() {}
}
struct ComposerFixture {
    struct Context { let coordinator: Coordinator }
    let editable = true, placeholder = ""
    @Binding var text: String
}

@main enum KeyboardRegression {
    static func composing() {
        let binding = Binding("")
        let composer = ComposerFixture(text: binding)
        let coordinator = ComposerFixture.Coordinator(binding)
        let view = UITextView()
        view.delegate = coordinator
        func update() { composer.updateUIView(view, context: .init(coordinator: coordinator)) }
        update()
        for external in ["", "@成员 🎉"] {
            view.markedTextRange = NSRange(location: 0, length: 2)
            view.text = "ni"
            coordinator.textViewDidChange(view)
            precondition(binding.wrappedValue == "ni")
            view.text = "nih" // UIKit can advance before its next delegate notification.
            let before = view.replacements
            update()
            precondition(view.replacements == before && view.markedTextRange != nil)
            binding.wrappedValue = external
            let writes = binding.writes
            coordinator.textViewDidChange(view)
            precondition(binding.writes == writes, "Late IME callback overwrote external draft")
            update()
            precondition(view.markedTextRange == nil && view.text == external)
            precondition(binding.writes == writes && view.selectedRange.location == external.utf16.count)
        }
        print("IME echoes, late callbacks, clear and mention replacement OK")
    }
    static func main() {
        composing()
        var policy = DuoTailPolicy()
        policy.measure(gap: 0, dragging: false)
        precondition(!policy.needsButton && policy.allowed)
        policy.measure(gap: 325, dragging: false)
        precondition(policy.allowed && policy.needsButton)
        policy.drag()
        policy.measure(gap: 492, dragging: false)
        precondition(!policy.allowed && policy.needsButton)
        policy.jump()
        precondition(policy.allowed && policy.needsButton)
        policy.measure(gap: 0, dragging: false)
        precondition(!policy.needsButton)
        policy.drag()
        precondition(!policy.allowed)
        // iOS 17: lifting a finger near the bottom may start a fling into history.
        precondition(policy.pendingReturn(gap: 3, dragging: true) == nil)
        let release = policy.pendingReturn(gap: 3, dragging: false)
        precondition(release == 3)
        precondition(policy.pendingReturn(gap: 11, dragging: false) != release)
        precondition(policy.pendingReturn(gap: 430, dragging: false) == nil)
        policy.measure(gap: 430, dragging: false)
        precondition(!policy.allowed && policy.needsButton)
        // Returning by momentum re-enables follow only once the near gap settles.
        precondition(policy.pendingReturn(gap: 13, dragging: false) == nil)
        let settled = policy.pendingReturn(gap: 12, dragging: false)
        precondition(settled == 12 && !policy.allowed)
        policy.measure(gap: settled!, dragging: false)
        precondition(policy.allowed && !policy.needsButton)
        policy.drag()
        precondition(policy.pendingReturn(gap: -30, dragging: false) == -30)
        policy.jump()
        precondition(policy.allowed && policy.pendingReturn(gap: -30, dragging: false) == nil)
        print("keyboard shrink, history, jump, drag, momentum and settled return OK")
    }
}
