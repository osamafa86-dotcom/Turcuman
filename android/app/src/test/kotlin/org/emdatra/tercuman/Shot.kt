package org.emdatra.tercuman

import androidx.compose.runtime.Composable
import androidx.compose.ui.test.SemanticsNodeInteraction
import com.github.takahirom.roborazzi.captureRoboImage

/**
 * The one screenshot helper of the app's tests. Renders [content] and records it as `<name>.png` in
 * `app/src/test/snapshots/` (`recordRoborazziDebug`), or compares it with that golden
 * (`verifyRoborazziDebug`). [name] may name a subfolder: `components/seam_ink` is
 * `app/src/test/snapshots/components/seam_ink.png`. The file path is resolved against Roborazzi's output directory
 * (`roborazzi.record.filePathStrategy`, set in app/build.gradle.kts).
 *
 * The calling test class needs `@RunWith(RobolectricTestRunner::class)` and
 * `@GraphicsMode(GraphicsMode.Mode.NATIVE)`. The device (size, density, SDK level) is fixed for every test
 * in `src/test/resources/robolectric.properties`; a test overrides it with `@Config(qualifiers = …)`.
 */
fun shot(name: String, content: @Composable () -> Unit) {
    captureRoboImage(goldenPath(name)) { content() }
}

/**
 * The same for what a compose test rule shows now, after the test has driven it (a tapped chip, a finger held
 * down): [node] is usually `rule.onRoot()`. Same golden names and folders as [shot].
 */
fun shot(name: String, node: SemanticsNodeInteraction) {
    node.captureRoboImage(goldenPath(name))
}

private fun goldenPath(name: String): String {
    require(Regex("[a-z0-9_-]+(/[a-z0-9_-]+)*").matches(name)) { "golden name must be [a-z0-9_-], folders split by /: $name" }
    return "$name.png"
}
