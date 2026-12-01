package app.baget.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.Icon
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import app.baget.engine.*
import app.baget.model.*
import app.baget.ui.*
import kotlinx.coroutines.launch

private fun signalColor(s: TrendingItem.Signal): Color = when (s) {
    TrendingItem.Signal.SELLING_OUT, TrendingItem.Signal.RELEASE -> T.warn
    TrendingItem.Signal.SCOUTS, TrendingItem.Signal.DROP -> T.green
    TrendingItem.Signal.POPULAR -> T.cyan
}

private fun priceAndStore(item: Item, sep: String = " · ") =
    listOfNotNull(if (item.priceKnown && item.price > 0) item.priceLabel else null, item.source.ifBlank { null }).joinToString(sep)

private const val STRIP_SIZE = 8

/** Today: "Trending on Baget", a short row of what everyone else is saving, between Today's Drop and More for you. */
@Composable
fun TrendingStrip() {
    val store = AppStore
    val s = store.observe()
    // Reloads after signing in (the sample tour's picks must not linger), and every half hour.
    LaunchedEffect(s.accountID, store.isCloud) {
        val at = store.trendingLoadedAt
        if (at == null || at < now() - 1_800_000 || store.trendingFromCloud != store.isCloud) store.loadTrending()
    }
    val picks = store.trending.filter { Catalog.item(it.id) != null }.take(STRIP_SIZE)
    if (picks.isEmpty()) return
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(verticalAlignment = Alignment.Bottom) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Txt("Trending on Baget", size = T.title3, weight = FontWeight.Black)
                Txt("What everyone else is saving this week", size = T.caption, color = T.muted)
            }
            Txt("See all", weight = FontWeight.Bold, color = T.cyan, modifier = Modifier.clickable { Router.open(Sheet.Trending) }.padding(4.dp))
        }
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            picks.forEachIndexed { i, t -> Catalog.item(t.id)?.let { TrendingCard(t, it, i + 1) } }
        }
    }
}

@Composable
private fun TrendingCard(t: TrendingItem, item: Item, place: Int) {
    Column(Modifier.width(156.dp).clip(RoundedCornerShape(14.dp)).clickable { Router.open(Sheet.TrendingDetail(item.id)) },
        verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Box {
            Plate(item, if (item.brand.isBlank()) item.category.info.label else item.brand, height = 120.dp)
            // The rank sits top-right: the plate's brand label is top-left.
            RankBadge("#$place", Modifier.align(Alignment.TopEnd).padding(8.dp))
        }
        Txt(item.title, size = T.footnote, weight = FontWeight.SemiBold, maxLines = 2, modifier = Modifier.heightIn(min = 34.dp))
        Txt(priceAndStore(item), size = T.caption2, color = T.muted, maxLines = 1)
        Txt(t.signalText, size = T.caption2, weight = FontWeight.Bold, color = signalColor(t.signal), maxLines = 1)
    }
}

@Composable
private fun RankBadge(text: String, modifier: Modifier = Modifier) {
    Box(modifier.clip(CircleShape).background(T.accentInk.copy(alpha = 0.85f)).padding(horizontal = 8.dp, vertical = 3.dp)) {
        Txt(text, size = T.caption2, weight = FontWeight.Black, color = T.cyan, maxLines = 1)
    }
}

/** See all: the full Trending list, filterable by category, with what's releasing this week. */
@Composable
fun TrendingSheet() {
    val store = AppStore
    var category by remember { mutableStateOf<Category?>(null) }
    LaunchedEffect(Unit) { if (store.trending.isEmpty()) store.loadTrending() }
    val all = store.trending.filter { Catalog.item(it.id) != null }
    val cats = all.mapNotNull { Catalog.item(it.id)?.category }.distinct().sortedBy { it.info.label }
    val shown = all.filter { t -> category?.let { Catalog.item(t.id)?.category == it } ?: true }
    val releasing = shown.filter { it.signal == TrendingItem.Signal.RELEASE }
    val hot = shown.filter { it.signal != TrendingItem.Signal.RELEASE }
    SheetFrame("Trending") {
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Txt("What people on Baget are finding and saving this week, beyond your usual picks.", color = T.muted)
            if (cats.size > 1) {
                Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                    TrendChip(category == null, "All") { category = null }
                    cats.forEach { c -> TrendChip(category == c, c.info.label) { category = c } }
                }
            }
            if (all.isEmpty()) {
                if (store.trendingLoadedAt == null) Box(Modifier.fillMaxWidth().padding(top = 40.dp), contentAlignment = Alignment.Center) { Spinner(24.dp, T.cyan) }
                else Txt("Nothing trending yet. Check back once Baget's scouts have hunted a little.", color = T.muted)
            }
            if (hot.isNotEmpty()) {
                Txt("HOT ON BAGET", size = T.caption, weight = FontWeight.Black, color = T.cyan)
                hot.forEachIndexed { i, t -> TrendRow(t, i + 1) }
            }
            if (releasing.isNotEmpty()) {
                Txt("DROPPING THIS WEEK", size = T.caption, weight = FontWeight.Black, color = T.muted, modifier = Modifier.padding(top = 6.dp))
                releasing.forEach { TrendRow(it, null) }
            }
        }
    }
}

@Composable
private fun TrendChip(on: Boolean, label: String, onClick: () -> Unit) {
    Box(Modifier.clip(CircleShape).background(if (on) Brush.linearGradient(listOf(T.cyan, T.cyan)) else Brush.linearGradient(listOf(T.glass, T.glass)))
        .border(1.dp, if (on) Color.Transparent else T.line, CircleShape).clickable(onClick = onClick)
        .padding(horizontal = 12.dp, vertical = 8.dp)) {
        Txt(label, size = T.footnote, weight = if (on) FontWeight.Bold else FontWeight.SemiBold, color = if (on) T.accentInk else T.ink, maxLines = 1)
    }
}

@Composable
private fun TrendRow(t: TrendingItem, place: Int?) {
    val item = Catalog.item(t.id) ?: return
    Row(Modifier.fillMaxWidth().glass(RoundedCornerShape(18.dp)).clickable { Router.open(Sheet.TrendingDetail(item.id)) }.padding(10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        if (place != null) Txt("$place", size = T.title3, weight = FontWeight.Black, color = T.cyan, modifier = Modifier.width(24.dp))
        Box(Modifier.size(58.dp)) { Plate(item, "", height = 58.dp) }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Txt(item.title, weight = FontWeight.Bold, maxLines = 1)
            Txt(priceAndStore(item), size = T.caption, color = T.muted, maxLines = 1)
            Txt(t.signalText, size = T.caption, weight = FontWeight.Bold, color = signalColor(t.signal), maxLines = 1)
        }
        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, tint = T.muted, modifier = Modifier.size(18.dp))
    }
}

/** Why it's trending: the reasons, Buy, Save, and "Send a scout after it". */
@Composable
fun TrendingDetailSheet(itemID: String) {
    val store = AppStore
    val context = LocalContext.current
    val item = Catalog.item(itemID)
    val t = store.trending.firstOrNull { it.id == itemID }
    var saved by remember { mutableStateOf(false) }
    var sentTo by remember { mutableStateOf<String?>(null) }
    SheetFrame("Trending") {
        if (item == null) return@SheetFrame
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Box {
                Plate(item, if (item.brand.isBlank()) item.category.info.label else item.brand, height = 240.dp)
                val place = store.trending.filter { Catalog.item(it.id) != null }.indexOfFirst { it.id == itemID } + 1
                if (t != null && place > 0) RankBadge("#$place TRENDING", Modifier.align(Alignment.TopEnd).padding(12.dp))
            }
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Txt(item.title, size = T.title2, weight = FontWeight.Black)
                Txt(priceAndStore(item, " at "), color = T.muted)
            }
            if (t != null) {
                Column(Modifier.fillMaxWidth().glass(RoundedCornerShape(18.dp)).padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Txt("WHY IT'S TRENDING", size = T.caption, weight = FontWeight.Black, color = T.cyan)
                    t.reasons.forEach { r ->
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            Icon(Icons.Filled.LocalFireDepartment, null, tint = signalColor(t.signal), modifier = Modifier.size(16.dp))
                            Txt(r)
                        }
                    }
                }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                val url = BuyLink.tracked(item, "trending")
                if (url != null) PrimaryButton(store.buyLabel(item), Modifier.weight(1f)) {
                    Analytics.track(AnalyticsEvent.CHECKOUT_OPENED, mapOf("from" to "trending"))
                    openUrl(context, url)
                }
                GhostButton(if (saved) "Saved" else "Save", if (url != null) Modifier.width(110.dp) else Modifier.weight(1f),
                    icon = if (saved) Icons.Filled.Favorite else Icons.Filled.FavoriteBorder, enabled = !saved) {
                    store.saveTrending(item); saved = true
                    Router.say("Saved to Finds")
                }
            }
            GhostButton(sentTo?.let { "$it is on it" } ?: "Send a scout after it", Modifier.fillMaxWidth(),
                icon = if (sentTo == null) Icons.Filled.TravelExplore else Icons.Filled.Check, enabled = sentTo == null, tint = T.cyan) {
                val a = store.sendScout(item)
                if (a != null) { sentTo = a.name; Router.say("${a.name} is watching it for you") }
                else { Router.deployPrefill = Mission.Custom(item.title); Router.closeAll(); Router.open(Sheet.Deploy) }
            }
            Txt("A scout adds it to its hunt: it watches the price and stock and tells you when it's worth it.",
                size = T.caption, color = T.muted, align = TextAlign.Center, modifier = Modifier.fillMaxWidth())
        }
    }
}
