package app.baget.engine

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.baget.BuildConfig
import app.baget.model.FindStatus
import app.baget.model.NoteKind

/**
 * Debug builds only: the Google Play pictures, taken by the "Store screenshots" workflow from the demo account. Same as
 * StoreShots.swift: shows only the picked finds, their scouts and those scouts' newest texts, on this phone only.
 */
object StoreShots {
    val enabled: Boolean get() = BuildConfig.DEBUG && picks.isNotEmpty()
    private val skip = listOf("—", "Gypsy", "Lorier", "back in stock", "Autoportrait")
    private val all = HashMap<String, app.baget.model.Find>()
    private var picks: List<String> = emptyList()
    var detail: String? = null
        private set
    /** Today's cards, once the picks are in. */
    var deck by mutableStateOf(listOf<String>())
        private set
    /** Setup is on screen for its picture. */
    var setup by mutableStateOf(false)
    val setupTexts = listOf("Smoky, woody perfume. I love Tobacco Vanille. Nothing sweet or fruity.",
        "Mid-century furniture, walnut and cane, for a small apartment.")

    suspend fun signIn(email: String, password: String, finds: String, open: String?) {
        if (!BuildConfig.DEBUG) return
        picks = finds.split(",").map { it.trim().lowercase() }.filter { it.isNotEmpty() }
        detail = open?.lowercase()
        AppStore.context.getSharedPreferences("baget.ui", 0).edit().putBoolean("onboarded", true).putBoolean("howToSeen", true).putInt("findsTips", 9).apply()
        Analytics.enabled = false
        Backend.signInWithEmail(email, password)
        AppStore.didSignIn(null)
        curate()
        deck = AppStore.state.finds.map { it.id }
    }

    /** `lead`: which pick comes first (Today and Finds open on different things). */
    fun curate(lead: Int = 0) {
        if (!enabled) return
        val s = AppStore.state
        for (f in s.finds) all.putIfAbsent(f.id.lowercase(), f)
        val finds = picks.mapNotNull { all[it] }.mapIndexed { i, f -> f.copy(score = if (i == lead) 95 else maxOf(61, 92 - i), status = FindStatus.OPEN) }
        if (finds.isEmpty()) return
        val scouts = finds.map { it.agentID }.toSet()
        // Finds puts the scout with the most first: the lead's keeps all of its own, the others one each.
        val leadScout = finds.getOrNull(lead)?.agentID
        val one = HashSet<String>()
        s.finds = finds.filter { lead == 0 || it.agentID == leadScout || one.add(it.agentID) }.toMutableList()
        s.agents = s.agents.filter { it.id in scouts }.toMutableList()
        s.notes = s.notes.filter { it.kind == NoteKind.AVAILABLE && it.agentID in scouts && skip.none { w -> w in it.body } }
            .sortedByDescending { it.date }.take(7).mapIndexed { i, n -> n.copy(read = i > 2) }.toMutableList()
        AppStore.redraw()
    }
}
