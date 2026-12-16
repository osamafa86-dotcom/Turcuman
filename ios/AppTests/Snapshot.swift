import Foundation
import SnapshotTesting
import SwiftUI
import Testing
import UIKit
@testable import Tercuman

/// How a snapshot is framed.
enum SnapshotLayout: Equatable {
    /// The whole iPhone reference frame of design/reference/ios/: 402×874 pt with the status bar (62) and the home
    /// indicator (34) as safe-area insets.
    case screen
    /// A small iPhone (SE, 3rd generation): 375×667 pt, the status bar (20) as the top inset, no home indicator.
    case smallScreen
    /// A component: `width` points wide (402 by default) and as high as the view wants to be.
    case component(width: CGFloat = 402)
}

/// Asserts, or records, the image of `view` as `ios/AppTests/__Snapshots__/<test file>/<name>.<variant>.png`, wherever
/// under `ios/AppTests/` the calling test file is (the workflow copies back only that folder). The variant is the
/// mode, followed by `_rtl` for right-to-left and by `_<size>` for a Dynamic Type size other than `.large`
/// (`snapshotVariant`), so the same name in another direction or size is another image. Drawn at scale 2 (the pixel size of the reference frames: a screen is 804×1748) on the mode's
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
    var framed = SnapshotFrame(layout: layout, mode: mode, direction: direction, dynamicType: dynamicType, content: view)
    let strategy: Snapshotting<SnapshotFrame<V>, UIImage>
    switch layout {
    case .screen, .smallScreen:
        let small = layout == .smallScreen
        let device = ViewImageConfig(
            safeArea: small ? UIEdgeInsets(top: 20, left: 0, bottom: 0, right: 0) : UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0),
            size: small ? CGSize(width: 375, height: 667) : CGSize(width: 402, height: 874),
            traits: traits
        )
        strategy = .image(perceptualPrecision: 0.98, layout: .device(config: device), traits: traits)
    case .component(let width):
        // The composition is measured, its height rounded up to whole pixels, and drawn on a canvas of exactly that
        // size filled with surface/base: a height between two pixels would otherwise leave rows of the host's own
        // black or white at the image's edges.
        let height = pixelCeiling(UIHostingController(rootView: framed)
            .sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        framed.canvasHeight = height
        strategy = .image(perceptualPrecision: 0.98, layout: .fixed(width: width, height: height), traits: traits)
    }
    let testFile = URL(fileURLWithPath: "\(filePath)").deletingPathExtension().lastPathComponent
    let failure = verifySnapshot(
        of: framed,
        as: strategy,
        named: snapshotVariant(mode: mode, direction: direction, dynamicType: dynamicType),
        snapshotDirectory: snapshotsFolder.appendingPathComponent(testFile).path,
        fileID: fileID,
        file: filePath,
        testName: name,
        line: line,
        column: column
    )
    if let failure {
        Issue.record(
            Comment(rawValue: failure),
            sourceLocation: SourceLocation(
                fileID: "\(fileID)", filePath: "\(filePath)", line: Int(line), column: Int(column))
        )
    }
}

/// `points` rounded up to the next whole pixel at scale 2.
func pixelCeiling(_ points: CGFloat) -> CGFloat {
    (points * 2).rounded(.up) / 2
}

/// `ios/AppTests/__Snapshots__`, found from this file's own path (this file is directly in `ios/AppTests/`).
private let snapshotsFolder = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("__Snapshots__")

/// The part of a snapshot's file name after its name: `porcelain`, `ink_rtl`, `porcelain_xxxLarge`,
/// `ink_rtl_accessibility2`, ...
func snapshotVariant(mode: Mode, direction: LayoutDirection, dynamicType: DynamicTypeSize) -> String {
    var parts = [mode == .ink ? "ink" : "porcelain"]
    if direction == .rightToLeft { parts.append("rtl") }
    if dynamicType != .large { parts.append(dynamicTypeNames[dynamicType] ?? "\(dynamicType)") }
    return parts.joined(separator: "_")
}

private var dynamicTypeNames: [DynamicTypeSize: String] {
    [
        .xSmall: "xSmall", .small: "small", .medium: "medium", .large: "large", .xLarge: "xLarge",
        .xxLarge: "xxLarge", .xxxLarge: "xxxLarge", .accessibility1: "accessibility1",
        .accessibility2: "accessibility2", .accessibility3: "accessibility3", .accessibility4: "accessibility4",
        .accessibility5: "accessibility5",
    ]
}

/// The view under its mode's theme and background. Direction and Dynamic Type go in through the environment as
/// well as the traits, because a component is measured before the traits reach it.
struct SnapshotFrame<Content: View>: View {
    let layout: SnapshotLayout
    let mode: Mode
    let direction: LayoutDirection
    let dynamicType: DynamicTypeSize
    let content: Content
    /// For a component: the height of the canvas, a whole number of pixels at least the composition's own height;
    /// nil while the composition is measured.
    var canvasHeight: CGFloat?

    var body: some View {
        ThemeScope(mode) {
            sized
                .background(Palette.of(mode).surfaceBase)
                .environment(\.layoutDirection, direction)
                .environment(\.dynamicTypeSize, dynamicType)
                .environment(\.displayScale, 2)
        }
    }

    @ViewBuilder private var sized: some View {
        switch layout {
        case .screen, .smallScreen:
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        case .component(let width):
            if let canvasHeight {
                content
                    .frame(width: width)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: width, height: canvasHeight, alignment: .top)
            } else {
                content.frame(width: width).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
