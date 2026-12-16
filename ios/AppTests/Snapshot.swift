import SnapshotTesting
import SwiftUI
import UIKit
@testable import Tercuman

/// How a snapshot is framed.
enum SnapshotLayout {
    /// The whole iPhone reference frame of design/reference/ios/: 402×874 pt with the status bar (62) and the home
    /// indicator (34) as safe-area insets.
    case screen
    /// A component: `width` points wide (402 by default) and as high as the view wants to be.
    case component(width: CGFloat = 402)
}

/// Asserts, or records, the image of `view` as `__Snapshots__/<test file>/<name>.<mode>.png` next to the calling
/// test file, drawn at scale 2 (the pixel size of the reference frames: a screen is 804×1748) on the mode's
/// `surface/base`, with the mode, layout direction and Dynamic Type size given. The record mode comes from the
/// environment only (`SNAPSHOT_TESTING_RECORD`, which the workflow sets); nothing here turns recording on.
@MainActor
func assertViewSnapshot<V: View>(
    _ name: String,
    of view: V,
    layout: SnapshotLayout = .component(),
    mode: Mode = .porcelain,
    direction: LayoutDirection = .leftToRight,
    dynamicType: DynamicTypeSize = .large,
    fileID: StaticString = #fileID,
    filePath: StaticString = #filePath,
    line: UInt = #line,
    column: UInt = #column
) {
    let traits = UITraitCollection { mutable in
        mutable.displayScale = 2
        mutable.userInterfaceStyle = mode == .ink ? .dark : .light
        mutable.layoutDirection = direction == .rightToLeft ? .rightToLeft : .leftToRight
        mutable.preferredContentSizeCategory = UIContentSizeCategory(dynamicType)
    }
    let framed = SnapshotFrame(layout: layout, mode: mode, direction: direction, dynamicType: dynamicType, content: view)
    let strategy: Snapshotting<SnapshotFrame<V>, UIImage>
    switch layout {
    case .screen:
        let device = ViewImageConfig(
            safeArea: UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0),
            size: CGSize(width: 402, height: 874),
            traits: traits
        )
        strategy = .image(perceptualPrecision: 0.98, layout: .device(config: device), traits: traits)
    case .component:
        strategy = .image(perceptualPrecision: 0.98, layout: .sizeThatFits, traits: traits)
    }
    assertSnapshot(
        of: framed,
        as: strategy,
        named: mode == .ink ? "ink" : "porcelain",
        fileID: fileID,
        file: filePath,
        testName: name,
        line: line,
        column: column
    )
}

/// The view under its mode's theme and background. Direction and Dynamic Type go in through the environment as
/// well as the traits, because a component is measured before the traits reach it.
struct SnapshotFrame<Content: View>: View {
    let layout: SnapshotLayout
    let mode: Mode
    let direction: LayoutDirection
    let dynamicType: DynamicTypeSize
    let content: Content

    var body: some View {
        ThemeScope(mode) {
            sized
                .background(Palette.of(mode).surfaceBase)
                .environment(\.layoutDirection, direction)
                .environment(\.dynamicTypeSize, dynamicType)
        }
    }

    @ViewBuilder private var sized: some View {
        switch layout {
        case .screen:
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        case .component(let width):
            content.frame(width: width).fixedSize(horizontal: false, vertical: true)
        }
    }
}
