import SwiftUI

/// One of the 25 icons of design/icons/, by its file name there without `.svg` ("chevron-down"). The asset
/// catalogue holds each as a template vector image of the same name, so the icon takes the foreground style.
/// Decorative: the control that holds it carries the label.
struct Icon: View {
    private let name: String
    private let size: CGFloat

    init(_ name: String, size: CGFloat = 24) {
        self.name = name
        self.size = size
    }

    var body: some View {
        Image(name)
            .renderingMode(.template)
            .resizable()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
