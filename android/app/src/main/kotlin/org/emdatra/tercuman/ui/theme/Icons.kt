package org.emdatra.tercuman.ui.theme

import androidx.annotation.DrawableRes
import androidx.compose.foundation.Image
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.res.painterResource
import org.emdatra.tercuman.R

/**
 * The 25 icons of design/icons/. The drawable of `<name>.svg` is `ic_<name>` with every `-` as `_`
 * (resource names allow no hyphen). ThemeParityTest holds this list equal to the directory.
 */
object Icons {
    private val drawables: Map<String, Int> = mapOf(
        "check" to R.drawable.ic_check,
        "chevron-down" to R.drawable.ic_chevron_down,
        "chevron-left" to R.drawable.ic_chevron_left,
        "chevron-right" to R.drawable.ic_chevron_right,
        "close" to R.drawable.ic_close,
        "copy" to R.drawable.ic_copy,
        "edit" to R.drawable.ic_edit,
        "history" to R.drawable.ic_history,
        "layout-facing" to R.drawable.ic_layout_facing,
        "layout-handheld" to R.drawable.ic_layout_handheld,
        "lock" to R.drawable.ic_lock,
        "mic" to R.drawable.ic_mic,
        "more" to R.drawable.ic_more,
        "pause" to R.drawable.ic_pause,
        "play" to R.drawable.ic_play,
        "plus" to R.drawable.ic_plus,
        "press" to R.drawable.ic_press,
        "replay" to R.drawable.ic_replay,
        "search" to R.drawable.ic_search,
        "settings" to R.drawable.ic_settings,
        "share" to R.drawable.ic_share,
        "speaker" to R.drawable.ic_speaker,
        "speaker-off" to R.drawable.ic_speaker_off,
        "trash" to R.drawable.ic_trash,
        "wifi-off" to R.drawable.ic_wifi_off,
    )

    /** The icon names, as the files in design/icons/ are named. */
    val names: Set<String> get() = drawables.keys

    @DrawableRes
    fun drawable(name: String): Int = requireNotNull(drawables[name]) { "no icon named $name" }
}

/**
 * The design icon [name] (as in design/icons/, e.g. "chevron-down"), 24 dp unless [modifier] sizes it,
 * drawn in [tint]. Decorative: the control that holds it carries the label.
 */
@Composable
fun TercumanIcon(name: String, tint: Color, modifier: Modifier = Modifier) {
    Image(
        painter = painterResource(Icons.drawable(name)),
        contentDescription = null,
        modifier = modifier,
        colorFilter = ColorFilter.tint(tint),
    )
}
