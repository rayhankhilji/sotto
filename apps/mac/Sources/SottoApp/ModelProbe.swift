import ApplicationServices
import Foundation
import SottoKit

/// Reads the chat's model picker in the frontmost app through Accessibility (`ModelPicker`), and on a coding
/// agent's session page the repo button beside it, off the main thread, within about 30 ms. Reads only labels of
/// buttons near the composer; never reads text fields' values.
enum ModelProbe {
    static let budget: Duration = .milliseconds(30)

    /// The picker's label in app `pid`'s focused window and, with `repo`, the "owner/repo" a button there shows.
    /// Each is nil when there's no such button, its label doesn't read as one, or the budget runs out.
    static func read(pid: Int32, repo: Bool = false) -> ModelPicker.Reading {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.05)
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: budget)
        let expired = { clock.now >= deadline }
        guard let window = Element.attribute(app, "AXFocusedWindow") else { return ModelPicker.Reading() }
        guard let focused = Element.attribute(app, "AXFocusedUIElement") else {
            return ModelPicker.read(path: [Element(window)], limits: .fromWindow, repo: repo, expired: expired)
        }
        if Element.string(focused, "AXSubrole") == "AXSecureTextField" { return ModelPicker.Reading() }
        var path = [Element(focused)]
        var node = focused
        while path.count < ModelPicker.Limits().ancestors, let parent = Element.attribute(node, "AXParent") {
            path.append(Element(parent))
            if Element.string(parent, "AXRole") == "AXWindow" { break }
            node = parent
        }
        return ModelPicker.read(path: path, repo: repo, expired: expired)
    }

    /// A live element for `ModelPicker`: attributes read when asked, children capped so one huge list (a long
    /// chat history) can't spend the budget alone.
    struct Element: AXNode {
        let element: AXUIElement

        init(_ element: AXUIElement) { self.element = element }

        static func == (a: Element, b: Element) -> Bool { CFEqual(a.element, b.element) }

        var role: String? { Self.string(element, "AXRole") }

        var labels: [String] {
            ["AXTitle", "AXValue", "AXDescription"].compactMap { Self.string(element, $0) }.filter { !$0.isEmpty }
        }

        var children: [Element] {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, "AXChildren" as CFString, &value) == .success,
                  let list = value as? [AXUIElement] else { return [] }
            return list.prefix(60).map(Element.init)
        }

        static func attribute(_ el: AXUIElement, _ name: String) -> AXUIElement? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(el, name as CFString, &value) == .success, let value,
                  CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
            // Type checked above.
            return (value as! AXUIElement)
        }

        static func string(_ el: AXUIElement, _ name: String) -> String? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(el, name as CFString, &value) == .success else { return nil }
            return value as? String
        }
    }
}
