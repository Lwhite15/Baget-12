package app.baget.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.baget.engine.*
import app.baget.model.*
import app.baget.ui.*

@Composable
fun SquadScreen() {
    val store = AppStore
    val s = store.observe()
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 24.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp)) {
        SectionTitle("Your scouts")
        NewScoutCard(compact = true)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            GhostButton("What Baget knows", Modifier.weight(1f), icon = Icons.Filled.Psychology) { Router.open(Sheet.Taste) }
            GhostButton("Detailed hunt setup", Modifier.weight(1f), icon = Icons.Filled.Tune) { Router.deployPrefill = null; Router.open(Sheet.Deploy) }
        }
        if (s.agents.isEmpty()) EmptyCard("No scouts yet. Tap New scout above and tell it what to hunt.")
        HuntDoneCard()
        val specific = s.agents.filter { it.isSpecific }
        if (specific.isEmpty()) {
            s.agents.toList().forEach { a -> key(a.id) { AgentCard(a) } }
        } else {
            val interests = s.agents.filter { !it.isSpecific }
            if (interests.isNotEmpty()) {
                Kick("Interests", modifier = Modifier.padding(top = 4.dp))
                interests.forEach { a -> key(a.id) { AgentCard(a) } }
            }
            Kick("Specific hunts", modifier = Modifier.padding(top = 4.dp))
            specific.forEach { a -> key(a.id) { AgentCard(a) } }
        }
        Column(Modifier.fillMaxWidth().glassCard(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Kick("Scout activity")
            if (s.log.isEmpty()) Txt("No activity yet.", size = T.footnote, color = T.muted)
            s.log.take(6).forEach { l ->
                Row {
                    Txt(Fmt.ago(l.date), size = T.caption2, color = T.muted, mono = true, modifier = Modifier.width(64.dp))
                    Txt(l.text, size = T.footnote, maxLines = 2)
                }
            }
        }
    }
}

@Composable
private fun AgentCard(agent: Agent) {
    val store = AppStore
    val s = store.observe()
    var confirmRetire by remember { mutableStateOf(false) }
    val k = Matcher.intel(agent)
    val finds = s.finds.count { it.agentID == agent.id }
    val learned = agent.learned.filter { (it.value > 0 || it.value <= -2) && !TextMatch.notATaste(it.key) }.entries.sortedByDescending { kotlin.math.abs(it.value) }.take(8)
    // Show "season:aw26" as "aw26": the part before the colon is for the scout, not for people. No repeats.
    val styleTags = (agent.style.traits + agent.style.makers + agent.style.creators).map { t ->
        val parts = t.split(":", limit = 2); if (parts.size == 2) parts[1] else t
    }.distinct().filter { !TextMatch.notATaste(it) }
    var open by remember { mutableStateOf(false) }
    var menuOpen by remember { mutableStateOf(false) }

    fun change(name: String, edit: (Agent) -> Unit) {
        val a = agent.deepCopy(); edit(a); store.update(a)
        Analytics.track(AnalyticsEvent.AGENT_SETTING_CHANGED, mapOf("setting" to name))
    }

    Column(Modifier.fillMaxWidth().alpha(if (agent.isOff) 0.75f else 1f).glassCard(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(verticalAlignment = Alignment.Top) {
            Box(Modifier.clickable { Router.open(Sheet.AgentIcon(agent.id)) }) { AgentAvatar(agent, 46.dp) }
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Txt(agent.name, size = 21.sp, weight = FontWeight.Black, maxLines = 2)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    if (agent.isSpecific) { FocusTag(true); Spacer(Modifier.width(6.dp)) }
                    Txt(listOfNotNull(if (agent.isOff) "Off" else null, "$finds ${if (finds == 1) "find" else "finds"}",
                        agent.size.takeIf { it.isNotEmpty() }?.let { "size $it" }).joinToString(" · "), size = T.footnote, color = T.muted, maxLines = 1)
                }
            }
            // Change or delete it, right from the top of its card.
            Box {
                Box(Modifier.size(34.dp).clip(CircleShape).background(T.glass).clickable { menuOpen = true }, contentAlignment = Alignment.Center) {
                    Icon(Icons.Filled.MoreHoriz, "Change or delete ${agent.name}", tint = T.muted, modifier = Modifier.size(18.dp))
                }
                BagetMenu(menuOpen, onDismissRequest = { menuOpen = false }) {
                    DropdownMenuItem(text = { Txt("Change what it hunts") }, leadingIcon = { Icon(Icons.Filled.Edit, null, tint = T.ink) },
                        onClick = { menuOpen = false; if (store.isCloud) Router.open(Sheet.Chat(agent.id)) })
                    DropdownMenuItem(text = { Txt(if (agent.isOff) "Turn on" else "Turn off") },
                        leadingIcon = { Icon(if (agent.isOff) Icons.Filled.PlayArrow else Icons.Filled.Pause, null, tint = T.ink) },
                        onClick = { menuOpen = false; store.setOff(agent.id, !agent.isOff) })
                    DropdownMenuItem(text = { Txt("Delete scout…", color = T.hot) }, leadingIcon = { Icon(Icons.Filled.Delete, null, tint = T.hot) },
                        onClick = { menuOpen = false; confirmRetire = true })
                }
            }
        }
        // What it hunts, in their words, across the whole card.
        Txt(agent.mission.label, color = T.ink.copy(alpha = 0.85f), maxLines = if (open) Int.MAX_VALUE else 3)
        // Over the Free limit: the server only sends the first scouts (oldest first, among those switched on), the rest wait.
        val resting = store.isCloud && !store.isPro && store.plan != null && !agent.isOff &&
            s.agents.filter { !it.isOff }.indexOfFirst { it.id == agent.id }.let { it >= 0 && it >= store.scoutLimit }
        if (resting) Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(T.warn.copy(alpha = 0.10f))
            .clickable { Router.showPro("resting_scouts") }.padding(10.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Filled.Hotel, null, tint = T.warn, modifier = Modifier.size(16.dp)); Spacer(Modifier.width(8.dp))
            Column {
                Txt("Resting on Free, which includes ${store.scoutLimit} scouts.", size = T.footnote)
                Txt(Billing.proTrial?.let { "Try Pro free for ${Billing.spoken(it)} to wake it" } ?: "Go Pro to wake it", size = T.footnote, weight = FontWeight.Bold, color = T.accent)
            }
        }
        if (agent.isOff) Row(Modifier.fillMaxWidth().glass(RoundedCornerShape(12.dp)).padding(10.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Filled.Bedtime, null, tint = T.muted, modifier = Modifier.size(16.dp)); Spacer(Modifier.width(6.dp))
            Txt("Off. Not searching or texting until you switch it back on.", size = T.footnote, color = T.muted)
        }
        PrimaryButton("Talk to ${agent.name}", Modifier.fillMaxWidth(), icon = Icons.Filled.Forum) {
            if (store.isCloud) Router.open(Sheet.Chat(agent.id)) else Router.say("Sign in to talk to your scouts. They need the internet to search.")
        }
        if (Sizes.required(agent) && !Sizes.has(agent)) Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(T.warn.copy(alpha = 0.1f)).padding(10.dp)) {
            Txt("Needs your size. ", size = T.footnote, weight = FontWeight.Bold, color = T.warn)
            Txt("I won't flag anything until I know it, so you only see things that fit.", size = T.footnote)
        }
        Row(Modifier.fillMaxWidth().heightIn(min = 40.dp).tap { open = !open }, verticalAlignment = Alignment.CenterVertically) {
            Txt("Taste and settings", weight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
            Icon(if (open) Icons.Filled.KeyboardArrowUp else Icons.Filled.KeyboardArrowDown, if (open) "Close" else "Open", tint = T.muted, modifier = Modifier.size(20.dp))
        }
        if (open) Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            if (agent.keywords.isNotEmpty()) Flow { agent.keywords.forEach { Tag(it) } }
            if (styleTags.isNotEmpty()) Flow { styleTags.forEach { Tag(it) } }
            TasteBoardRow(agent)
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Txt("Taste profile $k% complete${if (k < 70) " · rate finds so I learn faster" else ""}", size = T.caption, color = T.muted)
                Meter(k / 100.0)
            }
            if (learned.isEmpty() && agent.priceNote == 0.0) {
                Txt("Nothing learned yet. Buy, watch or pass on finds and I'll pick up your taste.", size = T.footnote, color = T.muted)
            } else Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Txt("What I've learned about you", size = T.caption, color = T.muted)
                Flow {
                    learned.forEach { (key, w) -> LearnedChip("${if (w > 0) "Likes" else "Not into"} $key", w > 0) { store.unlearn(agent.id, key) } }
                    if (agent.priceNote > 0) LearnedChip("Prefers under ${Fmt.money(agent.priceNote)}", null) { store.unlearn(agent.id, "__price") }
                }
            }
            Column {
                Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
                    Txt("Hunting", modifier = Modifier.weight(1f))
                    Switch(checked = !agent.isOff, onCheckedChange = { on ->
                        store.setOff(agent.id, !on)
                        Analytics.track(AnalyticsEvent.AGENT_SETTING_CHANGED, mapOf("setting" to "on"))
                        Router.say(if (on) "${agent.name} is back on the hunt" else "${agent.name} is off. No searching, no texts.")
                    }, colors = SwitchDefaults.colors(checkedTrackColor = T.cyan, checkedThumbColor = Color.White))
                }
                SettingRow("Texting style", agent.voice.label, Voice.entries.map { it.label to it.blurb }) { i -> change("voice") { it.voice = Voice.entries[i] } }
                SettingRow("When it finds something", agent.mode.short, BuyMode.entries.map { it.label to null }) { i -> change("mode") { it.mode = BuyMode.entries[i] } }
                SettingRow("Alerts", agent.alerts.short, AgentAlerts.entries.map { it.label to it.blurb }) { i -> change("alerts") { it.alerts = AgentAlerts.entries[i] } }
            }
        }
    }
    if (confirmRetire) {
        val mine = s.finds.filter { it.agentID == agent.id && (it.status == FindStatus.OPEN || it.status == FindStatus.LIKED) }.map { it.id }
        AlertDialog(onDismissRequest = { confirmRetire = false },
            title = { Txt("Delete ${agent.name}?", size = T.body, weight = FontWeight.Bold) },
            text = {
                Column {
                    Txt("It stops hunting for good and what it learned is lost. You can clear its finds too, or keep them in Finds.", color = T.muted)
                    Spacer(Modifier.height(10.dp))
                    if (mine.isNotEmpty()) Txt("Delete it and clear its ${mine.size} finds", color = T.hot, weight = FontWeight.Bold,
                        modifier = Modifier.fillMaxWidth().clickable {
                            confirmRetire = false
                            store.removeFinds(mine)
                            store.retire(agent.id)
                            Analytics.track(AnalyticsEvent.AGENT_RETIRED, mapOf("mission" to agent.mission.label, "cleared" to mine.size))
                            Router.say("${agent.name} and its finds are gone")
                        }.padding(vertical = 12.dp))
                    Txt(if (mine.isEmpty()) "Delete" else "Delete it, keep its finds", color = T.hot, weight = FontWeight.Bold,
                        modifier = Modifier.fillMaxWidth().clickable {
                            confirmRetire = false
                            store.retire(agent.id)
                            Analytics.track(AnalyticsEvent.AGENT_RETIRED, mapOf("mission" to agent.mission.label))
                            Router.say("${agent.name} deleted")
                        }.padding(vertical = 12.dp))
                    if (!agent.isOff) Txt("Just turn it off", color = T.accent, modifier = Modifier.fillMaxWidth().clickable {
                        confirmRetire = false; store.setOff(agent.id, true); Router.say("${agent.name} is off")
                    }.padding(vertical = 12.dp))
                }
            },
            confirmButton = {},
            dismissButton = { TextButton(onClick = { confirmRetire = false }) { Txt("Cancel", color = T.muted) } })
    }
}

@Composable
private fun LearnedChip(text: String, like: Boolean?, forget: () -> Unit) {
    val tint = if (like == false) T.hot else T.ink.copy(alpha = 0.85f)
    Row(Modifier.clip(CircleShape).background(tint.copy(alpha = 0.14f)).padding(horizontal = 9.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Txt(text, size = T.caption, weight = FontWeight.Medium, color = tint)
        Spacer(Modifier.width(4.dp))
        Icon(Icons.Filled.Close, "Forget $text", tint = tint, modifier = Modifier.size(12.dp).clickable(onClick = forget))
    }
}

/** One setting on its own line: what it is on the left, what it's set to on the right. */
@Composable
private fun SettingRow(title: String, value: String, options: List<Pair<String, String?>>, onPick: (Int) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box(Modifier.fillMaxWidth()) {
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).tap { open = true }, verticalAlignment = Alignment.CenterVertically) {
            Txt(title, maxLines = 1, modifier = Modifier.weight(1f))
            Txt(value, color = T.muted, maxLines = 1)
            Icon(Icons.Filled.UnfoldMore, null, tint = T.muted, modifier = Modifier.padding(start = 4.dp).size(16.dp))
        }
        BagetMenu(open, onDismissRequest = { open = false }) {
            options.forEachIndexed { i, (name, blurb) ->
                DropdownMenuItem(text = { Column { Txt(name); if (blurb != null) Txt(blurb, size = T.caption, color = T.muted) } }, onClick = { open = false; onPick(i) })
            }
        }
    }
}

@Composable
fun MenuButton(label: String, icon: ImageVector, modifier: Modifier, options: List<Pair<String, String?>>, onPick: (Int) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box(modifier) {
        Row(Modifier.fillMaxWidth().glass(RoundedCornerShape(13.dp)).clickable { open = true }.padding(vertical = 10.dp, horizontal = 6.dp),
            horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
            Icon(icon, null, tint = T.ink, modifier = Modifier.size(14.dp)); Spacer(Modifier.width(5.dp))
            Txt(label, size = T.footnote, weight = FontWeight.SemiBold, maxLines = 1)
        }
        BagetMenu(open, onDismissRequest = { open = false }) {
            options.forEachIndexed { i, (title, blurb) ->
                DropdownMenuItem(text = {
                    Column { Txt(title); if (blurb != null) Txt(blurb, size = T.caption, color = T.muted) }
                }, onClick = { open = false; onPick(i) })
            }
        }
    }
}

/** The taste board on an agent's card. */
@Composable
fun TasteBoardRow(agent: Agent) {
    val store = AppStore
    store.observe()
    store.photoVersion
    Column(Modifier.fillMaxWidth().glass(RoundedCornerShape(14.dp)).padding(12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Kick("Taste board${if (agent.tasteBoard.isEmpty()) "" else " · ${agent.tasteBoard.size}"}", modifier = Modifier.weight(1f))
            val full = agent.tasteBoard.size >= AppStore.maxTastePhotos
            Row(Modifier.clickable(enabled = !full) { Router.open(Sheet.TastePhoto(agent.id)) }, verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Filled.Add, null, tint = if (full) T.muted else T.accent, modifier = Modifier.size(14.dp))
                Txt("Add a photo", size = T.caption, weight = FontWeight.SemiBold, color = if (full) T.muted else T.accent)
            }
        }
        if (agent.tasteBoard.isEmpty()) Txt("Show me photos of things you love, like a fit, a shelf, a car or a room. I'll pick up the style and hunt for more of it.",
            size = T.footnote, color = T.muted)
        else Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            agent.tasteBoard.chunked(3).forEach { row ->
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    row.forEach { p ->
                        Box(Modifier.weight(1f).aspectRatio(1f).clip(RoundedCornerShape(12.dp)).background(T.glass)) {
                            store.image(p)?.let { BitmapImage(it, Modifier.fillMaxSize()) }
                            Box(Modifier.fillMaxSize().background(Brush.verticalGradient(listOf(Color.Transparent, T.bg.copy(alpha = 0.85f)), startY = 80f)))
                            Txt(p.tags.take(3).joinToString(" · "), size = 10.sp, weight = FontWeight.SemiBold, color = Color.White, maxLines = 1,
                                modifier = Modifier.align(Alignment.BottomStart).padding(6.dp))
                            Box(Modifier.align(Alignment.TopEnd).padding(4.dp).size(22.dp).clip(CircleShape).background(T.bg.copy(alpha = 0.75f))
                                .clickable { store.removeTastePhoto(agent.id, p.id); Router.say("Photo removed") }, contentAlignment = Alignment.Center) {
                                Icon(Icons.Filled.Close, "Remove this photo", tint = Color.White, modifier = Modifier.size(12.dp))
                            }
                        }
                    }
                    repeat(3 - row.size) { Spacer(Modifier.weight(1f)) }
                }
            }
        }
    }
}
