package org.emdatra.tercuman.ui.onboarding

import android.Manifest.permission.RECORD_AUDIO
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.absoluteOffset
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.compose.LifecycleEventEffect
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.Who
import org.emdatra.tercuman.ui.LocalStrings
import org.emdatra.tercuman.ui.components.IconButton
import org.emdatra.tercuman.ui.components.Marker
import org.emdatra.tercuman.ui.components.PrimaryButton
import org.emdatra.tercuman.ui.components.QuietButton
import org.emdatra.tercuman.ui.theme.LocalPalette
import org.emdatra.tercuman.ui.theme.SystemBarIcons
import org.emdatra.tercuman.ui.theme.TercumanIcon
import org.emdatra.tercuman.ui.theme.TercumanTheme
import org.emdatra.tercuman.ui.theme.Tokens
import org.emdatra.tercuman.ui.theme.Type
import org.emdatra.tercuman.ui.theme.systemMode

// Measured in Figma iOS 02 Microphone (14:942); values off the token scale.
private val CONTENT_BELOW_SAFE_TOP = 106.dp // 168 in the frame, under its 62 dp status bar
private val ART = 180.dp
private val ART_DISC = 132.dp
private val ART_DISC_AT = 24.dp
private val ART_ICON = 48.dp
private val CONTROLS_TOP = 6.dp // as the handheld controls row

/** Whether this app may record audio now. */
fun hasMicPermission(context: Context): Boolean =
    ContextCompat.checkSelfPermission(context, RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

/** Where the latest permission request is: none open, open with no dialog seen yet, or a dialog was shown. */
private enum class Asking { No, Waiting, Dialog }

/**
 * The microphone screen with its behaviour (spec §5, rulings A61 and A63), in either place: route `mic` (with
 * [onLater]) or in the conversation's place (with [onOpenHistory] and [onOpenSettings], without [onLater]).
 *
 * The permission is checked whenever the screen starts (`ON_START`, so also on return from the system settings)
 * and after each answer; once it is granted, [onGranted] is called. Every tap on the main button asks for
 * `RECORD_AUDIO`. A denial for which the system showed no dialog — it will no longer ask — opens this app's page
 * in the system settings at once and turns the label into `mic.openSettings`; a denial through the dialog
 * (refused or dismissed) turns it back into `mic.allow`. The system's dialog is an activity over this one, so
 * "a dialog was shown" is read as "this activity was paused between the request and its answer". This state
 * lives with the screen (and across a configuration change); nothing of it is kept between launches.
 */
@Composable
fun MicPermission(
    onGranted: () -> Unit,
    onLater: (() -> Unit)?,
    onOpenHistory: (() -> Unit)? = null,
    onOpenSettings: (() -> Unit)? = null,
) {
    val context = LocalContext.current
    val activityLifecycle = (LocalActivity.current as? LifecycleOwner)?.lifecycle
    val granted by rememberUpdatedState(onGranted)
    var allowed by remember { mutableStateOf(hasMicPermission(context)) }
    var asking by rememberSaveable { mutableStateOf(Asking.No) }
    var openSettings by rememberSaveable { mutableStateOf(false) }
    LifecycleEventEffect(Lifecycle.Event.ON_START) { allowed = hasMicPermission(context) }
    LaunchedEffect(allowed) { if (allowed) granted() }
    if (activityLifecycle != null) {
        DisposableEffect(activityLifecycle) {
            val observer = LifecycleEventObserver { _, event ->
                if (event == Lifecycle.Event.ON_PAUSE && asking == Asking.Waiting) asking = Asking.Dialog
            }
            activityLifecycle.addObserver(observer)
            onDispose { activityLifecycle.removeObserver(observer) }
        }
    }
    val request = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { ok ->
        val dialog = asking == Asking.Dialog
        asking = Asking.No
        when {
            ok -> allowed = true
            dialog -> openSettings = false
            else -> {
                openSettings = true
                context.startActivity(
                    Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", context.packageName, null)),
                )
            }
        }
    }
    MicPermissionScreen(
        openSettings = openSettings,
        onAllow = {
            asking = Asking.Waiting
            request.launch(RECORD_AUDIO)
        },
        onLater = onLater,
        onOpenHistory = onOpenHistory,
        onOpenSettings = onOpenSettings,
    )
}

/**
 * The microphone screen as drawn (Figma iOS 02, rulings A60 and A61): in the system setting's mode,
 * right-to-left, Arabic. The art (the microphone in a disc, the two speakers' markers), `mic.title`, `mic.body`;
 * at the bottom the main button — `mic.openSettings` when [openSettings], else `mic.allow` — and, when [onLater]
 * is given, `mic.later`. When [onOpenHistory] and [onOpenSettings] are given, the controls row of the
 * conversation's owner half (history, settings) stands at the top. Copy comes from [LocalStrings].
 */
@Composable
fun MicPermissionScreen(
    openSettings: Boolean,
    onAllow: () -> Unit,
    onLater: (() -> Unit)?,
    onOpenHistory: (() -> Unit)? = null,
    onOpenSettings: (() -> Unit)? = null,
) {
    val strings = LocalStrings.current
    val mode = systemMode()
    SystemBarIcons(statusBarOver = mode, navigationBarOver = mode)
    TercumanTheme(mode) {
        val p = LocalPalette.current
        CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
            Box(Modifier.fillMaxSize().background(p.surfaceBase)) {
                Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)) {
                    Column(
                        Modifier
                            .weight(1f)
                            .fillMaxWidth()
                            .verticalScroll(rememberScrollState())
                            .padding(horizontal = Tokens.space[6]),
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        Spacer(Modifier.height(CONTENT_BELOW_SAFE_TOP))
                        MicArt()
                        Spacer(Modifier.height(Tokens.space[7]))
                        BasicText(
                            strings.get("mic.title", Lang.ar),
                            Modifier.fillMaxWidth(),
                            style = Type.titleL.copy(color = p.textPrimary, textAlign = TextAlign.Center),
                        )
                        Spacer(Modifier.height(Tokens.space[3]))
                        BasicText(
                            strings.get("mic.body", Lang.ar),
                            Modifier.fillMaxWidth(),
                            style = Type.bodyM.copy(color = p.textSecondary, textAlign = TextAlign.Center),
                        )
                        Spacer(Modifier.height(Tokens.space[4]))
                    }
                    Column(
                        Modifier.fillMaxWidth().padding(start = Tokens.space[6], end = Tokens.space[6], bottom = Tokens.space[4]),
                        verticalArrangement = Arrangement.spacedBy(Tokens.space[2]),
                    ) {
                        PrimaryButton(strings.get(if (openSettings) "mic.openSettings" else "mic.allow", Lang.ar), onAllow, Modifier.fillMaxWidth())
                        if (onLater != null) QuietButton(strings.get("mic.later", Lang.ar), onLater, Modifier.fillMaxWidth())
                    }
                }
                if (onOpenHistory != null && onOpenSettings != null) {
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .windowInsetsPadding(WindowInsets.safeDrawing)
                            .padding(top = CONTROLS_TOP)
                            .heightIn(min = 40.dp)
                            .padding(horizontal = Tokens.space[4]),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Spacer(Modifier.weight(1f))
                        Row(horizontalArrangement = Arrangement.spacedBy(Tokens.space[1])) {
                            IconButton("history", false, strings.get("history.title", Lang.ar), onOpenHistory)
                            IconButton("settings", false, strings.get("settings.title", Lang.ar), onOpenSettings)
                        }
                    }
                }
            }
        }
    }
}

/**
 * The microphone in a `surface/raised` disc outlined in `border/subtle`, the owner's diamond above it at the
 * right and the guest's circle below it at the left, placed as in Figma (left-to-right coordinates).
 */
@Composable
private fun MicArt() {
    val p = LocalPalette.current
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
        Box(Modifier.size(ART)) {
            Box(
                Modifier
                    .absoluteOffset(ART_DISC_AT, ART_DISC_AT)
                    .size(ART_DISC)
                    .clip(CircleShape)
                    .background(p.surfaceRaised)
                    .border(1.dp, p.borderSubtle, CircleShape),
                contentAlignment = Alignment.Center,
            ) { TercumanIcon("mic", p.textPrimary, Modifier.size(ART_ICON)) }
            Marker(Who.me, p.meSolid, Modifier.absoluteOffset(148.dp, 18.dp), size = 20.dp)
            Marker(Who.guest, p.guestSolid, Modifier.absoluteOffset(10.dp, 140.dp), size = 16.dp)
        }
    }
}
