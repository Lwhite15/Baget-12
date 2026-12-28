package app.baget.engine

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.baget.model.*
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.*

// "Should I get this?": ask friends about a find. Friends on Baget vote in the app; anyone else taps a link and votes in
// their browser (shopbaget.com/v/), no account. Links last 7 days. The same server calls as the iPhone app.

data class AskVote(val id: String, val yes: Boolean, val why: String, val name: String)

/** Something you asked about, with the votes so far (server: my_asks). */
data class Ask(val id: String, val code: String, val item: Item, val open: Boolean, val yes: Int, val total: Int, val votes: List<AskVote>) {
    val headline: String get() = when (total) {
        0 -> if (open) "No votes yet" else "Nobody voted"
        1 -> if (yes == 1) "First vote: get it" else "First vote: pass"
        else -> "$yes of $total say get it"
    }
}

/** A friend asking you (server: asks_for_me). `answer` is what you just said; the card stays up so you can add why. */
data class IncomingAsk(val id: String, val friendID: String, val name: String, val item: Item, val answer: Boolean? = null)

/** Something you and a friend would both love (server: love_together). */
data class LoveTogether(val friendID: String, val name: String, val item: Item)

/** Kept outside the saved state: the server is the source. */
object AsksState {
    var mine by mutableStateOf<List<Ask>>(emptyList())
    var incoming by mutableStateOf<List<IncomingAsk>>(emptyList())
    var love by mutableStateOf<LoveTogether?>(null)
    fun clear() { mine = emptyList(); incoming = emptyList(); love = null }
}

@Serializable private data class VoteRow(val id: String, val yes: Boolean, val why: String = "", val name: String = "")
@Serializable private data class AskRow(val id: String, val code: String, val listing: ListingRow, val open: Boolean = true, val yes: Int = 0,
                                        val total: Int = 0, val votes: List<VoteRow> = emptyList())
@Serializable private data class IncomingAskRow(val id: String, val friendId: String, val name: String = "", val listing: ListingRow)
@Serializable private data class LoveRow(val friendId: String, val name: String = "", val listing: ListingRow)
@Serializable private data class NewAsk(val id: String, val code: String, val sent: Int = 0)

private val none = JsonObject(emptyMap())

fun voteLink(code: String) = "https://shopbaget.com/v/?c=$code"

/** "Baltic HMS 002 Black, $400" */
fun askLine(item: Item): String = item.title.take(80) + (if (item.priceKnown && item.price > 0) ", ${item.priceLabel}" else "")

fun askText(item: Item, code: String) = "Should I get this? Be honest. ${askLine(item)} ${voteLink(code)}"

/** Friends asking you. Loaded with everything else, so the tab's badge is right. */
suspend fun AppStore.loadIncomingAsks() {
    if (!isCloud) return
    val rows = runCatching { Backend.rpc("asks_for_me", none, ListSerializer(IncomingAskRow.serializer())) }.getOrNull() ?: return
    if (!isCloud) return
    // The ones you've just answered stay until you leave the tab.
    val answered = AsksState.incoming.filter { it.answer != null }
    AsksState.incoming = answered + rows.filter { r -> answered.none { it.id == r.id } }.map { IncomingAsk(it.id, it.friendId, it.name, it.listing.item) }
}

suspend fun AppStore.loadMyAsks() {
    if (!isCloud) return
    val rows = runCatching { Backend.rpc("my_asks", none, ListSerializer(AskRow.serializer())) }.getOrNull() ?: return
    if (!isCloud) return
    AsksState.mine = rows.map { r -> Ask(r.id, r.code, r.listing.item, r.open, r.yes, r.total, r.votes.map { AskVote(it.id, it.yes, it.why, it.name) }) }
}

suspend fun AppStore.loadLoveTogether() {
    if (!isCloud) return
    val e = runCatching { Backend.rpc("love_together") }.getOrNull()
    if (!isCloud) return
    val row = (e as? JsonObject)?.let { runCatching { rowJson.decodeFromJsonElement(LoveRow.serializer(), it) }.getOrNull() }
    AsksState.love = row?.let { LoveTogether(it.friendId, it.name, it.listing.item) }
}

/** Makes (or finds) the ask for an item, sending it to these friends in the app. Returns its link code. */
suspend fun AppStore.ask(item: Item, to: List<String> = emptyList()): String {
    val args = buildJsonObject { put("p_listing", item.id); put("p_to", JsonArray(to.map { JsonPrimitive(it) })) }
    val r = Backend.rpc("create_ask", args, NewAsk.serializer())
    Analytics.track(AnalyticsEvent.ITEM_SHARED, mapOf("via" to if (to.isEmpty()) "ask_link" else "ask_friend"))
    loadMyAsks()
    return r.code
}

fun AppStore.answer(ask: IncomingAsk, yes: Boolean, why: String = "") {
    AsksState.incoming = AsksState.incoming.map { if (it.id == ask.id) it.copy(answer = yes) else it }
    if (isCloud) push { it.rpc("vote_ask", jobj("p_ask" to ask.id, "p_yes" to yes, "p_why" to why)) }
}

fun AppStore.removeComment(vote: AskVote, on: Ask) {
    AsksState.mine = AsksState.mine.map { a -> if (a.id == on.id) a.copy(votes = a.votes.map { if (it.id == vote.id) it.copy(why = "") else it }) else a }
    if (isCloud) push { it.rpc("clear_vote_comment", jobj("p_vote" to vote.id)) }
}

fun AppStore.deleteAsk(ask: Ask) {
    AsksState.mine = AsksState.mine.filter { it.id != ask.id }
    if (isCloud) push { it.rpc("close_ask", jobj("p_ask" to ask.id)) }
}

/** Finds worth asking about: liked first, then the best new ones. Nothing you're already asking about. */
fun AppStore.findsToAsk(): List<Item> {
    val asked = AsksState.mine.filter { it.open }.map { it.item.id }.toSet()
    return state.finds.filter { it.status == FindStatus.LIKED || it.status == FindStatus.OPEN }
        .sortedWith(compareByDescending<Find> { it.status == FindStatus.LIKED }.thenByDescending { it.score })
        .mapNotNull { Catalog.item(it.itemID) }
        .filter { it.isProduct && it.imageURL != null && it.id !in asked }.distinctBy { it.id }
}

/** The sample tour's asks, so the tab shows what it does before you sign in. */
fun AppStore.seedSampleAsks() {
    if (isCloud || AsksState.mine.isNotEmpty() || AsksState.incoming.isNotEmpty()) return
    val items = Catalog.items.filter { it.isProduct && it.priceKnown }
    val f = state.friends.firstOrNull { !it.isPending } ?: return
    if (items.size <= 6) return
    val first = f.name.substringBefore(' ')
    AsksState.incoming = listOf(IncomingAsk("sample-in", f.id, first, items[4]))
    AsksState.mine = listOf(Ask("sample-out", "", items[1], true, 3, 4, listOf(AskVote("v1", true, "Looks like it costs way more.", first))))
    AsksState.love = LoveTogether(f.id, first, items[6])
}
