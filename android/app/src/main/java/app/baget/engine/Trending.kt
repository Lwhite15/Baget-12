package app.baget.engine

import app.baget.model.*
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.math.roundToInt

/** One product in Trending: what's hot across Baget this week, and the real signals behind it. */
data class TrendingItem(
    val id: String, val rank: Int, val scouts: Int, val people: Int, val stores: Int, val soldOutStores: Int,
    val drop: Double?, val releaseAt: Long?,
) {
    enum class Signal { RELEASE, SELLING_OUT, SCOUTS, DROP, POPULAR }

    /** The strongest reason it's trending, for the one-line label on a card. */
    val signal: Signal get() = when {
        releaseAt != null && releaseAt > now() -> Signal.RELEASE
        soldOutStores > 0 && stores > soldOutStores -> Signal.SELLING_OUT
        scouts >= 2 -> Signal.SCOUTS
        drop != null -> Signal.DROP
        else -> Signal.POPULAR
    }

    val signalText: String get() = when (signal) {
        Signal.RELEASE -> "Releases " + SimpleDateFormat("EEEE", Locale.US).format(Date(releaseAt!!))
        Signal.SELLING_OUT -> "Selling out"
        Signal.SCOUTS -> "Spotted by $scouts scouts"
        Signal.DROP -> "Dropped $${(drop ?: 0.0).roundToInt()}"
        Signal.POPULAR -> "Popular on Baget"
    }

    /** Every reason, for the "Why it's trending" card. */
    val reasons: List<String> get() {
        val out = mutableListOf<String>()
        if (scouts >= 2) out.add(if (people > 1) "$scouts different scouts found it this week, for $people people" else "$scouts different scouts found it this week")
        if (soldOutStores > 0 && stores > soldOutStores) out.add("Sold out at $soldOutStores of $stores stores scouts check")
        drop?.let { out.add("$${it.roundToInt()} below its original price") }
        if (releaseAt != null && releaseAt > now()) out.add("Releases " + SimpleDateFormat("MMM d, h:mm a", Locale.US).format(Date(releaseAt)))
        if (out.isEmpty()) out.add("Popular with Baget's scouts this week")
        return out
    }
}

@Serializable
private data class TrendingRow(val listing: ListingRow, val rank: Int, val scouts: Int = 0, val people: Int = 0, val stores: Int = 1,
                               val soldOutStores: Int = 0, val drop: Double? = null, val releaseAt: String? = null)

/** Loads Trending (signed in: ranked on the server across everyone's scouts; sample: a few tour picks). */
suspend fun AppStore.loadTrending(limit: Int = 40) {
    if (!isCloud) {
        val found = state.finds.map { it.itemID }.toSet()
        trending = Catalog.items.filter { it.id !in found }.take(minOf(limit, 12))
            .mapIndexed { i, it -> TrendingItem(it.id, i + 1, 0, 0, 1, 0, null, null) }
        trendingFromCloud = false
        trendingLoadedAt = now()
        return
    }
    if (trendingLoading) return
    trendingLoading = true
    try {
        val rows = Backend.rpc("trending", jobj("p_limit" to limit), ListSerializer(TrendingRow.serializer()))
        for (r in rows) Catalog.cloud[r.listing.id] = r.listing.item
        val known = state.listings.map { it.id }.toSet()
        state.listings.addAll(rows.map { it.listing.item }.filter { it.id !in known })
        val items = rows.map { TrendingItem(it.listing.id, it.rank, it.scouts, it.people, it.stores, it.soldOutStores, it.drop, parseDate(it.releaseAt)) }
        if (items != trending) trending = items
        trendingFromCloud = true
        trendingLoadedAt = now()
    } catch (e: Exception) {
        // Keep whatever is on screen.
    } finally {
        trendingLoading = false
    }
}

/** "Send a scout after it": the scout that fits takes it on (into Finds, watching price and stock).
 *  Returns that scout, or null when none fits (the caller offers a new scout for it). */
fun AppStore.sendScout(item: Item): Agent? {
    val a = best(item)?.first
        ?: state.agents.firstOrNull { !it.isOff && Matcher.covers(it, item) }
        ?: state.agents.firstOrNull { !it.isOff && it.mission.category == item.category }
        ?: return null
    val f = ensureFind(a.id, item.id, "Trending on Baget") ?: return null
    watch(f.id)
    Analytics.track(AnalyticsEvent.FIND_WATCHED, mapOf("from" to "trending"))
    save()
    return a
}

/** Save from Trending: into Finds under the scout that fits, liked (teaches your taste). */
fun AppStore.saveTrending(item: Item) {
    val existing = state.finds.firstOrNull { it.itemID == item.id }
    if (existing != null) like(existing.id)
    else {
        val a = best(item)?.first ?: state.agents.firstOrNull { Matcher.covers(it, item) } ?: state.agents.firstOrNull { it.mission.category == item.category }
        if (a != null) ensureFind(a.id, item.id, "Trending on Baget")?.let { like(it.id) }
    }
    if (isCloud) {
        val row = jobj("listing_id" to item.id, "action" to "like")
        push { it.raw("POST", "/rest/v1/feed_reactions", json = row, prefer = "return=minimal,resolution=ignore-duplicates") }
    }
    save()
}
