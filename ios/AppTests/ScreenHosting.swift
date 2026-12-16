import Foundation
import SwiftUI
import TercumanCore
import Testing
import UIKit
@testable import Tercuman

/// A screen hosted in a 402×874 window that is shown until `close()`, read and driven through what UIKit gives
/// VoiceOver (ruling I5: a view cannot be tapped by position in a unit test; the screen reader's elements can be
/// activated, and their custom actions performed).
@MainActor
final class ScreenHost<Content: View> {
    let window: UIWindow
    let host: UIHostingController<Content>

    init(_ view: Content) {
        turnOnAccessibility()
        host = UIHostingController(rootView: view)
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = host
        window.makeKeyAndVisible()
    }

    /// Lets SwiftUI take the change and lay the window out again.
    func settle() async {
        for _ in 0..<4 {
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            try? await Task.sleep(for: .milliseconds(80))
        }
    }

    /// Every element VoiceOver can reach, in its order.
    func elements() -> [ScreenElement] {
        ScreenElement.collect(host.view)
    }

    /// The element whose label is `label` exactly, if there is one.
    func element(_ label: String) -> ScreenElement? {
        elements().first { $0.label == label }
    }

    /// The button whose label is `label` exactly, if there is one.
    func button(_ label: String) -> ScreenElement? {
        elements().first { $0.isButton && $0.label == label }
    }

    func close() {
        window.isHidden = true
        window.rootViewController = nil
    }
}

/// SwiftUI builds its accessibility elements only while accessibility is on in the process, which it is not in a
/// unit-test host. This turns it on with the private switch the accessibility tools use
/// (`_AXSApplicationAccessibilitySetEnabled` of libAccessibility), as the conversation screen's tests do. Tests only;
/// nothing of it is in the app.
@MainActor private func turnOnAccessibility() {
    guard !accessibilityTurnedOn else { return }
    accessibilityTurnedOn = true
    guard let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW),
          let symbol = dlsym(library, "_AXSApplicationAccessibilitySetEnabled") else {
        Issue.record("libAccessibility's _AXSApplicationAccessibilitySetEnabled is not there")
        return
    }
    typealias SetEnabled = @convention(c) (Bool) -> Void
    unsafeBitCast(symbol, to: SetEnabled.self)(true)
}

@MainActor private var accessibilityTurnedOn = false

/// One element VoiceOver can reach: what it says, its traits and its custom actions.
struct ScreenElement: CustomStringConvertible {
    let object: NSObject
    let label: String
    let traits: UIAccessibilityTraits
    /// Where it is on the screen.
    let frame: CGRect

    var isButton: Bool { traits.contains(.button) }
    var isEnabled: Bool { !traits.contains(.notEnabled) }
    var isSelected: Bool { traits.contains(.selected) }
    var isHeader: Bool { traits.contains(.header) }

    /// The names of the custom actions VoiceOver offers on this element.
    @MainActor var actionNames: [String] {
        (object.accessibilityCustomActions ?? []).map(\.name)
    }

    /// Performs the custom action named `name`; false when there is none or it reports failure.
    @MainActor func perform(_ name: String) -> Bool {
        guard let action = object.accessibilityCustomActions?.first(where: { $0.name == name }) else { return false }
        if let handler = action.actionHandler { return handler(action) }
        guard let target = action.target as? NSObject else { return false }
        _ = target.perform(action.selector, with: action)
        return true
    }

    /// What a double tap with VoiceOver does.
    @MainActor func activate() -> Bool {
        object.accessibilityActivate()
    }

    var description: String { label }

    @MainActor static func collect(_ object: NSObject) -> [ScreenElement] {
        if object.accessibilityElementsHidden { return [] }
        if let view = object as? UIView, view.isHidden { return [] }
        if object.isAccessibilityElement {
            return [
                ScreenElement(
                    object: object, label: object.accessibilityLabel ?? "", traits: object.accessibilityTraits,
                    frame: object.accessibilityFrame)
            ]
        }
        return children(of: object).flatMap { collect($0) }
    }

    @MainActor private static func children(of object: NSObject) -> [NSObject] {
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
}

