package app.baget.ui.screens

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.graphics.rememberGraphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.baget.engine.*
import app.baget.model.*
import app.baget.ui.*
import kotlinx.coroutines.launch

/** Baget's blue, for the moments that are about friends. */
private val Blue = Color(0.17f, 0.235f, 0.96f)
private val BlueDeep = Color(0.11f, 0.165f, 0.77f)
private val BlueInk = Color(0.06f, 0.10f, 0.42f)

private fun shareText(context: Context, text: String) {
    val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text)
    runCatching { context.startActivity(Intent.createChooser(send, null).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
}

/** One solid button, as wide as its place. */
@Composable
private fun Solid(text: String, modifier: Modifier = Modifier, fill: Color = T.cyan, ink: Color = T.accentInk, enabled: Boolean = true, onClick: () -> Unit) {
    Box(modifier.heightIn(min = 52.dp).clip(RoundedCornerShape(14.dp)).background(fill.copy(alpha = if (enabled) 1f else 0.6f))
        .clickable(enabled = enabled, onClick = onClick).padding(horizontal = 16.dp, vertical = 12.dp), contentAlignment = Alignment.Center) {
        Txt(text, size = T.body, weight = FontWeight.Bold, color = ink, align = TextAlign.Center)
    }
}

// MARK: "Should I get this?" sheet

@Composable
fun AskFriendSheet(itemID: String) {
    val store = AppStore
    val s = store.observe()
    val context = LocalContext.current
    val item = Catalog.item(itemID) ?: AsksState.mine.firstOrNull { it.item.id == itemID }?.item ?: return
    var busy by remember { mutableStateOf<String?>(null) }
    val sent = remember { mutableStateListOf<String>() }
    val friends = s.friends.filter { !it.isPending }

    fun make(what: String, to: List<String> = emptyList(), then: (String) -> Unit) {
        if (!store.isCloud) { Router.say("Sign in to ask a friend"); return }
        busy = what
        store.scope.launch {
            try { then(store.ask(item, to)) }
            catch (e: Exception) { Router.say((e as? BackendError)?.message ?: "Couldn't make the link. Try again.") }
            finally { busy = null }
        }
    }

    Column(Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding().verticalScroll(rememberScrollState()).padding(20.dp),
        verticalArrangement = Arrangement.spacedBy(18.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Txt("Should I get this?", size = 26.sp, weight = FontWeight.Black, modifier = Modifier.weight(1f))
            RoundClose { Router.close() }
        }
        // How it looks when they get it.
        Column(Modifier.align(Alignment.End).width(280.dp).clip(RoundedCornerShape(20.dp, 20.dp, 6.dp, 20.dp)).background(Blue)) {
            Box(Modifier.fillMaxWidth().background(T.bg.copy(alpha = 0.35f)).padding(vertical = 10.dp), contentAlignment = Alignment.Center) { ProductThumb(item, 128.dp) }
            Column(Modifier.padding(horizontal = 16.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Txt("Should I get this? Be honest.", size = T.body, weight = FontWeight.SemiBold, color = Color.White)
                Txt(askLine(item), size = T.footnote, color = Color.White.copy(alpha = 0.85f), maxLines = 2)
            }
        }
        Txt("They vote in their browser. No app, no sign-up. They see your first name and the price, never your budget." +
            (if (s.settings.shareTasteWithFriends) " After voting they can compare taste on a few of your finds." else ""), color = T.ink.copy(alpha = 0.75f))
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            friends.forEach { f ->
                val first = f.name.substringBefore(' ')
                val done = f.id in sent
                Column(Modifier.width(64.dp).clickable(enabled = busy == null && !done) { make(f.id, listOf(f.id)) { sent.add(f.id); Router.say("Asked $first") } }
                    .semantics(mergeDescendants = true) { contentDescription = if (done) "Asked $first" else "Ask $first" },
                    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Box(contentAlignment = Alignment.Center) {
                        FriendAvatar(f, 56.dp)
                        if (done) Box(Modifier.size(56.dp).clip(CircleShape).background(T.bg.copy(alpha = 0.7f)), contentAlignment = Alignment.Center) { Icon(Icons.Filled.Check, null, tint = T.green) }
                    }
                    Txt(first, size = T.footnote, maxLines = 1)
                }
            }
            Column(Modifier.width(68.dp).clickable(enabled = busy == null) {
                make("copy") {
                    (context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager)?.setPrimaryClip(ClipData.newPlainText("Baget", voteLink(it)))
                    Router.say("Link copied")
                }
            }, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Box(Modifier.size(56.dp).border(1.5.dp, Color.White.copy(alpha = 0.25f), CircleShape), contentAlignment = Alignment.Center) { Icon(Icons.Filled.Link, null, tint = T.ink) }
                Txt("Copy link", size = T.footnote, maxLines = 1)
            }
        }
        Solid(if (busy == "share") "Making your link…" else "Text it to a friend", Modifier.fillMaxWidth(), enabled = busy == null) { make("share") { shareText(context, askText(item, it)) } }
        if (friends.isNotEmpty()) Box(Modifier.fillMaxWidth().clickable { Router.close(); Router.open(Sheet.ShareItem(item.id, null, false)) }.padding(10.dp), contentAlignment = Alignment.Center) {
            Txt("Just send it, with a note", weight = FontWeight.SemiBold, color = T.cyan)
        }
    }
}

// MARK: Friends tab cards

/** A find with one big button: ask someone about it. */
@Composable
fun AskHero() {
    val store = AppStore
    store.observe()
    var picked by remember { mutableStateOf<String?>(null) }
    var choosing by remember { mutableStateOf(false) }
    val finds = store.findsToAsk()
    val item = finds.firstOrNull { it.id == picked } ?: finds.firstOrNull() ?: return
    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(24.dp)).background(T.panel)) {
            Plate(item, item.brand, height = 216.dp)
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Row {
                    Txt(item.title, size = 19.sp, weight = FontWeight.Black, maxLines = 2, modifier = Modifier.weight(1f))
                    if (item.priceKnown && item.price > 0) { Spacer(Modifier.width(10.dp)); Txt(item.priceLabel, size = T.body, weight = FontWeight.SemiBold, color = T.cyan) }
                }
                Solid("Ask: should I get this?", Modifier.fillMaxWidth()) { Router.open(Sheet.AskFriend(item.id)) }
            }
        }
        if (finds.size > 1) Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            finds.filter { it.id != item.id }.take(2).forEach { i ->
                Box(Modifier.clickable { picked = i.id }.semantics(mergeDescendants = true) { contentDescription = "Ask about ${i.title} instead" }) { ProductThumb(i, 62.dp) }
            }
            if (finds.size > 3) Box(Modifier.heightIn(min = 48.dp).clickable { choosing = true }.padding(horizontal = 6.dp), contentAlignment = Alignment.Center) {
                Txt("Pick another find", size = T.body, weight = FontWeight.SemiBold, color = T.cyan)
            }
        }
    }
    if (choosing) PopSheet({ choosing = false }) {
        Column(Modifier.fillMaxSize().padding(horizontal = 20.dp)) {
            Row(Modifier.padding(vertical = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                Txt("Pick a find", size = 24.sp, weight = FontWeight.Black, modifier = Modifier.weight(1f)); RoundClose { choosing = false }
            }
            LazyVerticalGrid(GridCells.Adaptive(100.dp), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                items(finds.take(60), key = { it.id }) { i ->
                    Column(Modifier.clickable { picked = i.id; choosing = false }, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        ProductThumb(i, 100.dp)
                        Txt(i.title, size = T.caption, maxLines = 2, align = TextAlign.Center)
                    }
                }
            }
        }
    }
}

/** "Nia is asking you": two buttons, then room to say why. */
@Composable
fun IncomingAskCard(ask: IncomingAsk) {
    val store = AppStore
    var why by remember(ask.id) { mutableStateOf("") }
    var said by remember(ask.id) { mutableStateOf(false) }
    fun send() { val t = why.trim(); val yes = ask.answer; if (t.isNotEmpty() && yes != null) { store.answer(ask, yes, t); said = true } }
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(24.dp)).background(Blue).padding(16.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            ProductThumb(ask.item, 104.dp)
            Spacer(Modifier.width(14.dp))
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Txt("${ask.name} is asking you", color = Color.White.copy(alpha = 0.88f))
                Txt("Should I get this?", size = 22.sp, weight = FontWeight.Black, color = Color.White)
                Txt(askLine(ask.item), color = Color.White, maxLines = 3)
            }
        }
        val a = ask.answer
        if (a != null) {
            Txt("You said ${if (a) "get it" else "pass"}. ${ask.name} knows.", size = T.body, weight = FontWeight.SemiBold, color = Color.White)
            if (!said) Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.weight(1f).clip(RoundedCornerShape(14.dp)).background(BlueDeep)) {
                    Field(why, { why = it.take(140) }, "Say why (optional)", Modifier.fillMaxWidth(), keyboard = KeyboardOptions(imeAction = ImeAction.Send), actions = KeyboardActions(onSend = { send() }))
                }
                Solid("Send", fill = Color.White, ink = BlueInk) { send() }
            }
        } else Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Solid("Pass", Modifier.weight(1f), fill = BlueDeep, ink = Color.White) { store.answer(ask, false) }
            Solid("Get it", Modifier.weight(1f), fill = Color.White, ink = BlueInk) { store.answer(ask, true) }
        }
    }
}

/** Your votes so far, newest first. */
@Composable
fun YouAsked() {
    var all by remember { mutableStateOf(false) }
    val asks = AsksState.mine
    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Txt("You asked", size = 21.sp, weight = FontWeight.Black)
        (if (all) asks else asks.take(3)).forEach { key(it.id) { MyAskRow(it) } }
        if (asks.size > 3 && !all) Box(Modifier.clickable { all = true }.padding(vertical = 8.dp)) { Txt("Show all ${asks.size}", weight = FontWeight.SemiBold, color = T.cyan) }
    }
}

@Composable
private fun MyAskRow(ask: Ask) {
    val store = AppStore
    var menu by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf(false) }
    val comment = ask.votes.firstOrNull { it.why.isNotEmpty() }
    Row(Modifier.fillMaxWidth()) {
        ProductThumb(ask.item, 84.dp)
        Spacer(Modifier.width(14.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(7.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                RollingText(ask.headline, size = 19.sp, weight = FontWeight.Black, modifier = Modifier.weight(1f))
                Box {
                    Box(Modifier.size(36.dp).clip(CircleShape).clickable { menu = true }, contentAlignment = Alignment.Center) { Icon(Icons.Filled.MoreHoriz, "More options for this vote", tint = T.muted) }
                    DropdownMenu(menu, { menu = false }, containerColor = T.panel) {
                        if (ask.open) DropdownMenuItem({ Txt("Ask someone else") }, { menu = false; Router.open(Sheet.AskFriend(ask.item.id)) })
                        if (comment != null) DropdownMenuItem({ Txt("Remove this comment") }, { menu = false; store.removeComment(comment, ask) })
                        DropdownMenuItem({ Txt("Delete this vote", color = T.hot) }, { menu = false; deleting = true })
                    }
                }
            }
            if (ask.total > 0) Row(Modifier.fillMaxWidth().height(9.dp).clip(CircleShape).semantics(mergeDescendants = true) { contentDescription = "${ask.yes} get it, ${ask.total - ask.yes} pass" },
                horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                // One block per vote while they fit; a plain bar after that.
                val off = Color.White.copy(alpha = 0.2f)
                if (ask.total <= 12) repeat(ask.total) { i -> Box(Modifier.weight(1f).fillMaxHeight().background(if (i < ask.yes) T.cyan else off)) }
                else {
                    if (ask.yes > 0) Box(Modifier.weight(ask.yes.toFloat()).fillMaxHeight().background(T.cyan))
                    if (ask.yes < ask.total) Box(Modifier.weight((ask.total - ask.yes).toFloat()).fillMaxHeight().background(off))
                }
            }
            Txt(if (ask.open) ask.item.title else "Closed · ${ask.item.title}", size = T.footnote, color = T.muted, maxLines = 1)
            if (comment != null) Txt("${comment.name.ifEmpty { "A friend" }}: “${comment.why}”", color = T.ink.copy(alpha = 0.88f), maxLines = 3)
        }
    }
    if (deleting) AlertDialog(onDismissRequest = { deleting = false }, containerColor = T.panel,
        title = { Txt("Delete this vote?", size = T.body, weight = FontWeight.Bold) },
        text = { Txt("The link stops working and the votes are gone.", color = T.muted) },
        confirmButton = { TextButton(onClick = { deleting = false; store.deleteAsk(ask) }) { Txt("Delete", color = T.hot, weight = FontWeight.Bold) } },
        dismissButton = { TextButton(onClick = { deleting = false }) { Txt("Cancel", color = T.muted) } })
}

/** "You and Dre would both love this", with one tap to send it. */
@Composable
fun LoveTogetherCard(love: LoveTogether) {
    val store = AppStore
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Txt("You and ${love.name} would both love this", size = 21.sp, weight = FontWeight.Black)
        Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(T.panel).padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
            ProductThumb(love.item, 108.dp)
            Spacer(Modifier.width(14.dp))
            Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
                Txt(askLine(love.item), size = T.body, weight = FontWeight.SemiBold, maxLines = 3)
                Solid("Send to ${love.name}") {
                    if (store.isCloud) store.share(love.item.id, listOf(love.friendID), "", true)
                    Analytics.track(AnalyticsEvent.SUGGESTION_SENT, mapOf("friends" to 1, "hasNote" to false, "from" to "both_love"))
                    Router.say("Sent to ${love.name}")
                    AsksState.love = null
                }
            }
        }
    }
}

/** "Your Taste Card is ready", for someone with no friends here yet. */
@Composable
fun TasteCardBanner() {
    val store = AppStore
    val context = LocalContext.current
    var card by remember { mutableStateOf<TasteCard?>(null) }
    var open by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { card = store.myTasteCard() }
    val c = card ?: return
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Blue).padding(horizontal = 18.dp, vertical = 16.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Txt("Your Taste Card is ready", size = 19.sp, weight = FontWeight.Black, color = Color.White)
            Txt("Share it and see whose taste is closest to yours.", size = T.footnote, color = Color.White.copy(alpha = 0.88f))
        }
        Spacer(Modifier.width(14.dp))
        Solid("Share", fill = Color.White, ink = BlueInk) { open = true }
    }
    if (open) PopSheet({ open = false }) {
        val layer = rememberGraphicsLayer()
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(top = 60.dp, bottom = 24.dp), horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(20.dp)) {
            Box(Modifier.drawWithContent { layer.record { this@drawWithContent.drawContent() }; drawLayer(layer) }) { TasteCardView(c, store.state.profile?.displayName ?: "") }
            Solid("Share", Modifier.width(310.dp)) {
                store.scope.launch { runCatching { shareCardImage(context, layer.toImageBitmap().asAndroidBitmap(), store.inviteMessage) } }
            }
        }
        Box(Modifier.align(Alignment.TopEnd).padding(top = 14.dp, end = 16.dp)) { RoundClose { open = false } }
    }
}
