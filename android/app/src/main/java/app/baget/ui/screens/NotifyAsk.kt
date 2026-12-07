package app.baget.ui.screens

import android.Manifest
import android.content.Intent
import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material3.Icon
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import app.baget.engine.*
import app.baget.model.*
import app.baget.ui.*
import kotlinx.coroutines.launch

/** Right after a like: would you like a text about this exact thing? Android's own prompt only comes after "Text me". */
@Composable
fun NotifyAskDialog(findID: String, onDone: () -> Unit) {
    val store = AppStore
    val context = LocalContext.current
    val find = store.state.finds.firstOrNull { it.id == findID }
    val item = find?.let { Catalog.item(it.itemID) }
    val scout = find?.let { store.agent(it.agentID)?.name } ?: "Your scout"
    // Android 13+ asks for the permission itself (at most twice); older phones, or notifications switched off, need Settings.
    val canPrompt = Build.VERSION.SDK_INT >= 33 && Notifier.needsPrompt(context)
    var askedAt by remember { mutableLongStateOf(0L) }
    LaunchedEffect(Unit) { Analytics.track(AnalyticsEvent.PUSH_ASK_SHOWN, mapOf("blocked" to !canPrompt)) }

    fun openSettings() = runCatching {
        context.startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName))
    }
    fun watchIt() { if (find != null && !find.watching) store.watch(findID) }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        // Answered in a blink means Android didn't show its prompt (it was declined twice before): send them to Settings.
        val noPrompt = !granted && SystemClock.elapsedRealtime() - askedAt < 400
        Analytics.track(AnalyticsEvent.PUSH_ASK_ANSWERED, mapOf("yes" to true, "allowed" to granted))
        onDone()
        if (granted) {
            store.scope.launch { store.registerForPushIfAllowed() }
            Router.say("Texts are on. $scout will let you know.")
        } else if (noPrompt) openSettings()
        else Router.say("No problem. You can turn texts on anytime in Settings.")
    }

    Dialog(onDismissRequest = onDone, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.55f))
            .clickable(remember { MutableInteractionSource() }, null) {
                Analytics.track(AnalyticsEvent.PUSH_ASK_ANSWERED, mapOf("yes" to false)); onDone()
            }) {
            Column(Modifier.align(Alignment.BottomCenter).fillMaxWidth()
                .clip(RoundedCornerShape(topStart = 24.dp, topEnd = 24.dp)).background(T.panel)
                .clickable(remember { MutableInteractionSource() }, null) {}
                .navigationBarsPadding().padding(horizontal = 22.dp).padding(top = 12.dp, bottom = 10.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Box(Modifier.align(Alignment.CenterHorizontally).size(36.dp, 4.dp).clip(CircleShape).background(Color.White.copy(alpha = 0.25f)))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    if (item != null) Box {
                        Box(Modifier.clip(RoundedCornerShape(12.dp))) { ProductThumb(item, 62.dp) }
                        Box(Modifier.align(Alignment.TopEnd).offset(7.dp, (-7).dp).size(24.dp).clip(CircleShape).background(Color(0xFFFFB547)),
                            contentAlignment = Alignment.Center) {
                            Icon(Icons.Filled.Notifications, null, tint = Color.Black, modifier = Modifier.size(14.dp))
                        }
                    }
                    Spacer(Modifier.width(14.dp))
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Txt("Want a text if this drops in price or restocks?", size = T.body, weight = FontWeight.Bold)
                        if (item != null) Txt("$scout can keep an eye on ${item.title} for you.", size = T.footnote, color = T.muted, maxLines = 2)
                    }
                }
                Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
                    listOf("Price drops on what you've liked", "Back in stock, before it sells out again", "Your morning drop, once a day").forEach {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Icon(Icons.Filled.Check, null, tint = T.green, modifier = Modifier.size(16.dp)); Spacer(Modifier.width(9.dp))
                            Txt(it)
                        }
                    }
                }
                if (!canPrompt) Txt("Notifications are off for Baget in Settings. Turn them on there.", size = T.caption, color = T.muted)
                PrimaryButton(if (canPrompt) "Text me" else "Open Settings", Modifier.fillMaxWidth()) {
                    // Price drops and restocks are sent for watched things, so "Text me" also watches it.
                    watchIt()
                    if (canPrompt) { askedAt = SystemClock.elapsedRealtime(); ask.launch(Manifest.permission.POST_NOTIFICATIONS) }
                    else { Analytics.track(AnalyticsEvent.PUSH_ASK_ANSWERED, mapOf("yes" to true, "blocked" to true)); onDone(); openSettings() }
                }
                TextButton(onClick = { Analytics.track(AnalyticsEvent.PUSH_ASK_ANSWERED, mapOf("yes" to false)); onDone() },
                    modifier = Modifier.fillMaxWidth()) {
                    Txt("Not now", size = T.footnote, color = T.muted, align = TextAlign.Center)
                }
            }
        }
    }
}
