import Foundation
import SwiftUI
import Testing
import UIKit

// The harness of the hosted tests: a view hosted in a window, and its accessibility elements as VoiceOver gets them,
// read, activated and their custom actions performed (ruling I5: a view cannot be tapped by position in a unit test).
// Shared by every screen's hosted tests.

/// A view hosted in a window (402×874 unless `size` says otherwise) that is shown until `close()`. With `scene`, the window belongs to that window
/// scene (so that what is set on the scene, such as its appearance, reaches it); otherwise to none.
@MainActor
final class Hosted<Content: View> {
    let window: UIWindow
    let host: UIHostingController<Content>

    init(_ view: Content, size: CGSize = CGSize(width: 402, height: 874), scene: UIWindowScene? = nil) {
        enableAccessibilityForTests()
        host = UIHostingController(rootView: view)
        if let scene {
            window = UIWindow(windowScene: scene)
            window.frame = CGRect(origin: .zero, size: size)
        } else {
            window = UIWindow(frame: CGRect(origin: .zero, size: size))
        }
        window.rootViewController = host
        window.makeKeyAndVisible()
    }

    var safeArea: UIEdgeInsets { host.view.safeAreaInsets }
    var size: CGSize { window.bounds.size }

    /// Lets SwiftUI take the change and lay the window out again.
    func settle() async {
        for _ in 0..<4 {
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            try? await Task.sleep(for: .milliseconds(80))
        }
    }

    func tree() -> [A11yElement] {
        A11yElement.children(of: host.view).flatMap { A11yElement.collect($0) }
    }

    /// Every element of the tree, those inside containers too, without the containers.
    func elements() -> [A11yElement] {
        var seen = Set<ObjectIdentifier>()
        return tree().flatMap { [$0] + $0.descendants }.filter { element in
            !element.isContainer && seen.insert(ObjectIdentifier(element.object)).inserted
        }
    }

    /// The button labelled `label`, anywhere in the tree.
    func button(_ label: String) -> A11yElement? {
        elements().first { $0.isButton && $0.label == label }
    }

    /// The element labelled `label` exactly, anywhere in the tree.
    func element(_ label: String) -> A11yElement? {
        elements().first { $0.label == label }
    }

    func close() {
        window.isHidden = true
        window.rootViewController = nil
    }
}

/// SwiftUI builds its accessibility elements only while accessibility is on in the process, which it is not in a
/// unit-test host. This turns it on with the private switch that VoiceOver and the accessibility tools use
/// (`_AXSApplicationAccessibilitySetEnabled` of libAccessibility), as Cash App's AccessibilitySnapshot does. Tests only;
/// nothing of it is in the app. Once on, it stays on for the rest of the test process (every later test, hosted or
/// snapshot, runs with accessibility on); the snapshots are drawn the same either way.
@MainActor private func enableAccessibilityForTests() {
    guard !accessibilityEnabled else { return }
    accessibilityEnabled = true
    guard let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW),
          let symbol = dlsym(library, "_AXSApplicationAccessibilitySetEnabled") else {
        Issue.record("libAccessibility's _AXSApplicationAccessibilitySetEnabled is not there")
        return
    }
    typealias SetEnabled = @convention(c) (Bool) -> Void
    unsafeBitCast(symbol, to: SetEnabled.self)(true)
}

@MainActor private var accessibilityEnabled = false

/// An accessibility element or container as UIKit gives it to VoiceOver.
struct A11yElement: CustomStringConvertible {
    let object: NSObject
    let isContainer: Bool
    let label: String
    let identifier: String?
    let traits: UIAccessibilityTraits
    let frame: CGRect
    /// For a container: the elements and containers inside it, depth first.
    let descendants: [A11yElement]

    var isButton: Bool { traits.contains(.button) }
    var isEnabled: Bool { !traits.contains(.notEnabled) }
    var isSelected: Bool { traits.contains(.selected) }
    var isHeader: Bool { traits.contains(.header) }

    /// The button labelled `label` inside this container.
    func button(_ label: String) -> A11yElement? {
        descendants.first { !$0.isContainer && $0.isButton && $0.label == label }
    }

    /// The line of this half whose text is `text` (its label is the speaker, a comma, then the text).
    func line(saying text: String) -> A11yElement? {
        descendants.first { !$0.isContainer && $0.label.hasSuffix(", \(text)") }
    }

    /// The lines of this half: the elements whose label begins with one of `speakers` and a comma.
    func lines(_ speakers: [String]) -> [A11yElement] {
        descendants.filter { element in
            !element.isContainer && speakers.contains { element.label.hasPrefix("\($0), ") }
        }
    }

    @MainActor var customActions: [(name: String, perform: () -> Bool)] {
        (object.accessibilityCustomActions ?? []).map { action in
            (name: action.name, perform: { Self.run(action) })
        }
    }

    /// The names of the custom actions VoiceOver offers on this element.
    @MainActor var actionNames: [String] {
        (object.accessibilityCustomActions ?? []).map(\.name)
    }

    /// Performs the custom action named `name`; false when there is none or it reports failure.
    @MainActor func perform(_ name: String) -> Bool {
        guard let action = object.accessibilityCustomActions?.first(where: { $0.name == name }) else { return false }
        return Self.run(action)
    }

    /// Runs `action` as VoiceOver does: its handler, or else its target's selector.
    @MainActor private static func run(_ action: UIAccessibilityCustomAction) -> Bool {
        if let handler = action.actionHandler { return handler(action) }
        guard let target = action.target as? NSObject else { return false }
        _ = target.perform(action.selector, with: action)
        return true
    }

    @MainActor func activate() -> Bool {
        object.accessibilityActivate()
    }

    var description: String {
        isContainer
            ? "[\(label): \(descendants.filter { !$0.isContainer }.map(\.description).joined(separator: ", "))]"
            : "\(label)\(identifier.map { " #\($0)" } ?? "")"
    }

    /// The element, or the container with what is inside it, followed by the containers inside it. Hidden views (a
    /// list's cells kept for reuse) are not reached, as VoiceOver does not reach them.
    @MainActor static func collect(_ object: NSObject) -> [A11yElement] {
        if object.accessibilityElementsHidden { return [] }
        if let view = object as? UIView, view.isHidden { return [] }
        if object.isAccessibilityElement { return [element(object, descendants: [])] }
        let inside = children(of: object).flatMap { collect($0) }
        let label = object.accessibilityLabel ?? ""
        let named = identifier(of: object) ?? ""
        if (label.isEmpty && named.isEmpty) || object is UIView { return inside }
        let container = element(object, descendants: inside.flatMap { [$0] + $0.descendants })
        return [container] + inside.filter(\.isContainer)
    }

    @MainActor static func children(of object: NSObject) -> [NSObject] {
        if let elements = object.accessibilityElements, !elements.isEmpty {
            return elements.compactMap { $0 as? NSObject }
        }
        let count = object.accessibilityElementCount()
        if count != NSNotFound, count > 0 {
            return (0..<count).compactMap { object.accessibilityElement(at: $0) as? NSObject }
        }
        if let view = object as? UIView { return view.subviews }
        return []
    }

    /// The accessibility identifier of `object`. SwiftUI's elements answer `accessibilityIdentifier` without being
    /// `UIAccessibilityIdentification` to Swift, so it is asked for by name.
    @MainActor private static func identifier(of object: NSObject) -> String? {
        guard object.responds(to: NSSelectorFromString("accessibilityIdentifier")) else { return nil }
        let value = object.value(forKey: "accessibilityIdentifier") as? String
        return value?.isEmpty == false ? value : nil
    }

    @MainActor private static func element(_ object: NSObject, descendants: [A11yElement]) -> A11yElement {
        A11yElement(
            object: object,
            isContainer: !object.isAccessibilityElement,
            label: object.accessibilityLabel ?? "",
            identifier: identifier(of: object),
            traits: object.accessibilityTraits,
            frame: object.accessibilityFrame,
            descendants: descendants
        )
    }
}
