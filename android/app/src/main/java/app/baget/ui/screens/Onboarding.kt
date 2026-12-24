package app.baget.ui.screens

import android.Manifest
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedContent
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
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.foundation.horizontalScroll
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.baget.engine.*
import app.baget.model.*
import app.baget.ui.*
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * Interests beyond the built-in categories. Each becomes its own scout with a custom mission.
 * Grouped so it's clear Baget hunts far beyond fashion: style, hobbies and gear, home and more.
 */
private class InterestGroup(val title: String, val categories: List<Category>, val extras: List<String>)

private val interestGroups = listOf(
    InterestGroup("STYLE", listOf(Category.SNEAKERS, Category.APPAREL, Category.FRAGRANCE, Category.WATCHES, Category.ACCESSORIES),
        listOf("Bags", "Jewelry", "Beauty & skincare", "Vintage")),
    InterestGroup("HOBBIES & GEAR", listOf(Category.COLLECTIBLES),
        listOf("Fishing", "Bike gear", "Golf", "Camping & outdoor", "Fitness", "Cameras", "Trading cards", "Vinyl & music", "Toys & games")),
    InterestGroup("HOME & MORE", listOf(Category.FURNITURE, Category.CARS),
        listOf("Home decor", "Kitchen & coffee", "Tech & gadgets", "Art & prints", "Books", "Gifts")),
)

/** Setup's own-words box takes up to this many characters. */
private const val OWN_WORDS_MAX = 1200

/** What a scout hunts, in a few words: its brands, then its style ("Orvis, Sage · fly rods, waders"). */
fun scoutHunting(a: Agent): String {
    val makers = a.style.makers.take(3).joinToString(", ") { it.brandCased }
    val style = (if (a.style.traits.isEmpty()) a.keywords else a.style.traits).take(2).joinToString(", ")
    val line = listOf(makers, style).filter { it.isNotEmpty() }.joinToString(" · ")
    return line.ifEmpty { a.mission.label.lowercase() }
}

/** Custom interests that sit inside a quiz category; the rest (vinyl, kitchen, cameras...) have no quiz items. */
private val quizExtraCategory = mapOf(
    "Home decor" to Category.FURNITURE, "Bags" to Category.ACCESSORIES, "Jewelry" to Category.ACCESSORIES,
    "Vintage" to Category.APPAREL, "Trading cards" to Category.COLLECTIBLES, "Toys & games" to Category.COLLECTIBLES,
)

/** Words in "your own words" that point at a quiz category. */
internal fun quizCategories(text: String): Set<Category> {
    val t = text.lowercase()
    val map = listOf(
        Category.SNEAKERS to listOf("sneaker", "jordan", "dunk", "yeezy", "new balance", "trainer"),
        Category.APPAREL to listOf("tee", "t-shirt", "hoodie", "denim", "jeans", "jacket", "shirt", "knit", "sweater", "pants", "basics", "streetwear", "coat"),
        Category.FRAGRANCE to listOf("fragrance", "perfume", "scent", "cologne", "oud", "parfum"),
        Category.WATCHES to listOf("watch", "seiko", "rolex", "omega", "chronograph"),
        Category.FURNITURE to listOf("lamp", "chair", "sofa", "table", "rug", "decor", "furniture", "ceramic", "vase", "shelf", "lighting"),
        Category.ACCESSORIES to listOf("bag", "wallet", "sunglasses", "belt", "jewelry", "ring", "necklace"),
        Category.COLLECTIBLES to listOf("card", "figure", "lego", "collectible"),
        Category.CARS to listOf("car", "porsche", "bmw", "truck"),
    )
    return map.filter { (_, words) -> words.any { t.contains(it) } }.map { it.first }.toSet()
}

/** First run: what you're into, your taste, a quick taste check, optional photos, and your squad is built and hunting. */
/** The big tiles on setup's first screen: what people's scouts cover most. Everything else is under "More interests". */
private class SetupTile(val emoji: String, val category: Category? = null, val extra: String? = null)
/** The starts of sentences under setup's boxes: a tap drops one in and they write the rest. */
private val setupStarters = listOf("Sneakers in size ", "Fragrances like ", "Vintage furniture, ", "Pokémon and LEGO: ", "Outdoor gear for ")

private val setupTiles = listOf(
    SetupTile("👟", Category.SNEAKERS), SetupTile("👕", Category.APPAREL), SetupTile("🧴", Category.FRAGRANCE), SetupTile("⌚", Category.WATCHES),
    SetupTile("🎴", extra = "Trading cards"), SetupTile("🏕️", extra = "Camping & outdoor"), SetupTile("💻", extra = "Tech & gadgets"), SetupTile("🛋️", Category.FURNITURE),
)

@Composable
fun OnboardingScreen(onDone: () -> Unit) {
    val store = AppStore
    val s = store.observe()
    val context = LocalContext.current
    var step by remember { mutableIntStateOf(0) }
    val picked = remember { mutableStateListOf<Category>() }
    val extras = remember { mutableStateListOf<String>() }
    var text by remember { mutableStateOf("") }
    // Setup's typed boxes: what each first scout should hunt, in their own words (Scout 1 required, Scout 2 optional).
    val scoutFields = remember { mutableStateListOf(androidx.compose.ui.text.input.TextFieldValue(""), androidx.compose.ui.text.input.TextFieldValue("")) }
    val scoutTexts = scoutFields.map { it.text }
    val boxFocus = remember { List(2) { androidx.compose.ui.focus.FocusRequester() } }
    var focusedBox by remember { mutableIntStateOf(-1) }
    val descriptions = scoutTexts.map { it.trim() }.filter { it.length >= 2 }
    val firstReady = scoutTexts[0].trim().length >= 3
    val photos = remember { mutableStateListOf<Bitmap>() }
    var working by remember { mutableStateOf(false) }
    var made by remember { mutableIntStateOf(0) }
    var quiz by remember { mutableStateOf<List<Item>>(emptyList()) }
    var quizIndex by remember { mutableIntStateOf(0) }
    var quizLoading by remember { mutableStateOf(false) }
    val liked = remember { mutableStateListOf<String>() }
    val passed = remember { mutableStateListOf<String>() }
    val vibes = remember { mutableStateMapOf<Category, Set<String>>() }
    var budget by remember { mutableStateOf<Int?>(null) }
    val brands = remember { mutableStateMapOf<Category, Set<String>>() }
    val allBrands = remember { mutableStateMapOf<Category, Boolean>() }          // "More brands" opened
    val addedBrands = remember { mutableStateMapOf<Category, List<String>>() }   // typed with "Add a brand"
    var addingBrand by remember { mutableStateOf<Category?>(null) }
    var newBrand by remember { mutableStateOf("") }
    val sizes = remember { mutableStateMapOf<Category, String>() }
    val womens = remember { mutableStateListOf<Category>() }
    // Who they shop for, from the size step: Women's picked anywhere means women's; a size picked on Men's means men's.
    val department: String? = if (womens.isNotEmpty()) "women" else if (sizes.isEmpty()) null else "men"
    var editingWords by remember { mutableStateOf(false) }
    var showAll by remember { mutableStateOf(false) }
    var pushOn by remember { mutableStateOf(Notifier.allowed(context)) }
    var shotUri by remember { mutableStateOf<Uri?>(null) }
    val pickedCount = picked.size + extras.size
    val full = pickedCount >= store.scoutLimit

    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickMultipleVisualMedia(3)) { uris ->
        store.scope.launch { for (u in uris) if (photos.size < 3) Images.load(context, u, 1400)?.let { photos.add(it) } }
    }
    val camera = rememberLauncherForActivityResult(ActivityResultContracts.TakePicture()) { ok ->
        if (ok) shotUri?.let { u -> store.scope.launch { Images.load(context, u, 1400)?.let { if (photos.size < 3) photos.add(it) } } }
    }
    val askPush = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        store.scope.launch { if (granted) store.registerForPushIfAllowed(); pushOn = Notifier.allowed(context) }
    }

    fun startQuiz() {
        step = 2
        quizLoading = true
        // Quiz only what they're into: picked categories, custom interests that fit one, and clues in their words.
        // Before, picking only custom interests (or none) gave a random mix from every category: jeans for a lamp hunter.
        var cats: Set<Category> = picked.toSet() + extras.mapNotNull { quizExtraCategory[it] }
        // Their own words only when they picked nothing: "fishing" plus "a rain jacket" must not turn into a clothing quiz.
        if (picked.isEmpty() && extras.isEmpty()) cats = quizCategories(text)
        val nothingFits = cats.isEmpty() && (extras.isNotEmpty() || text.isNotBlank())
        store.scope.launch {
            quiz = if (nothingFits) emptyList() else store.tasteQuiz(cats.toList(), brands.values.flatten(), department)
            quizIndex = 0
            quizLoading = false
            if (quiz.isEmpty()) step = 3     // nothing to rate yet: go straight on
        }
    }

    fun build() {
        working = true
        store.scope.launch {
            val ids = store.onboard(picked.toList(), text.trim(), photos.toList(), liked.toList(), passed.toList(),
                vibes.mapValues { it.value.toList() }, budget?.takeIf { it > 0 }, brands.mapValues { it.value.toList() }, extras.toList(),
                sizes = sizes.mapValues { (c, z) -> Vibes.sizeValue(c, z, c in womens) }, department = department,
                descriptions = scoutFields.map { it.text.trim() }.filter { it.length >= 2 })
            working = false
            made = ids.size
            pushOn = Notifier.allowed(context)
            step = 4
            store.loadForYou()
            Billing.loadProducts()
            // Watch for the first finds every few seconds while this screen is up (up to 3 minutes).
            if (store.isCloud) for (i in 0 until 22) {
                delay(8000)
                if (step != 4) break
                store.pull()
                if (store.state.finds.any { it.status == FindStatus.OPEN } && store.state.agents.all { a -> store.state.finds.any { it.agentID == a.id } }) break
            }
        }
    }

    Column(Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding().imePadding().padding(24.dp), verticalArrangement = Arrangement.spacedBy(18.dp)) {
        // The first screen and the end need no progress bar; the optional tuning steps (1 to 3) show 3.
        if (step in 1..2) Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            for (i in 1..3) Box(Modifier.weight(1f).height(4.dp).clip(CircleShape).background(if (i <= step) T.gradient else androidx.compose.ui.graphics.SolidColor(T.glass.copy(alpha = 0.2f))))
        }
        when (step) {
            0 -> Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                fun useStarter(st: String) {
                    // The first empty box gets it (so Scout 2 fills after Scout 1); with both written, the one being typed in.
                    val box = scoutTexts.indexOfFirst { it.isBlank() }.takeIf { it >= 0 } ?: focusedBox.coerceAtLeast(0)
                    val t = if (scoutTexts[box].isBlank()) st else scoutTexts[box].trimEnd() + ". " + st
                    scoutFields[box] = androidx.compose.ui.text.input.TextFieldValue(t, androidx.compose.ui.text.TextRange(t.length))
                    focusedBox = box
                    runCatching { boxFocus[box].requestFocus() }
                }
                Txt("Tell your scouts what you're into", size = 30.sp, weight = FontWeight.Black)
                Txt("Describe your taste in your own words: brands, styles, sizes, what you never want. Each one becomes a scout.", color = T.muted)
                Column(Modifier.weight(1f).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    for (i in 0..1) {
                        val on = focusedBox == i
                        val shape = RoundedCornerShape(16.dp)
                        Column(Modifier.fillMaxWidth().clip(shape).background(T.glass.copy(alpha = 0.12f))
                            .border(if (on) 1.5.dp else 1.dp, if (on) T.accent else T.line, shape).padding(12.dp),
                            verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Txt("Scout ${i + 1}", size = T.caption, weight = FontWeight.Bold, color = T.accent)
                                if (i > 0) Txt(" · optional", size = T.caption, color = T.muted)
                            }
                            Box {
                                if (scoutTexts[i].isEmpty()) Txt(
                                    if (i == 0) "e.g. Niche fragrances, woody and smoky. Love Tobacco Vanille, nothing too sweet."
                                    else "e.g. Retro runners in size 10.5. New Balance and Salomon, earthy colors, no Jordans.",
                                    size = T.body, color = T.muted.copy(alpha = 0.8f))
                                androidx.compose.foundation.text.BasicTextField(scoutFields[i], { v -> scoutFields[i] = if (v.text.length <= 600) v else v.copy(text = v.text.take(600)) },
                                    textStyle = androidx.compose.ui.text.TextStyle(color = T.ink, fontSize = T.body),
                                    cursorBrush = androidx.compose.ui.graphics.SolidColor(T.accent),
                                    modifier = Modifier.fillMaxWidth().heightIn(min = 70.dp, max = 120.dp).focusRequester(boxFocus[i])
                                        .onFocusChanged { if (it.isFocused) focusedBox = i else if (focusedBox == i) focusedBox = -1 }
                                        .semantics { contentDescription = "What should scout ${i + 1} hunt?" })
                            }
                            if (scoutTexts[i].isNotEmpty()) Txt("${scoutTexts[i].length}/600", size = T.caption, color = T.muted, align = TextAlign.End, modifier = Modifier.fillMaxWidth())
                        }
                    }
                    Txt("Stuck? Tap one to start your sentence:", size = T.caption, color = T.muted)
                    Flow {
                        setupStarters.forEach { st -> Pill(st.trim(' ', ',', ':') + "…", false) { useStarter(st) } }
                    }
                }
                if (working) Row(Modifier.fillMaxWidth().height(50.dp), horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                    Spinner(); Spacer(Modifier.width(10.dp)); Txt("Building your scouts…", color = T.muted)
                } else {
                    PrimaryButton(if (firstReady) "Start hunting" else "Tell Scout 1 what to hunt", Modifier.fillMaxWidth(), enabled = firstReady) {
                        Analytics.track(AnalyticsEvent.SETUP_FAST_START, mapOf("boxes" to descriptions.size, "chars" to descriptions.sumOf { it.length }))
                        build()
                    }
                    TextButton(onClick = { if (firstReady) step = 3 }, modifier = Modifier.fillMaxWidth().alpha(if (firstReady) 1f else 0.5f)) {
                        Icon(Icons.Filled.PhotoCamera, null, tint = T.muted, modifier = Modifier.size(16.dp))
                        Spacer(Modifier.width(6.dp))
                        Txt("Add photos of things you love (optional)", size = T.footnote, color = T.muted)
                    }
                }
            }
            1 -> Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Txt("Your taste", size = 30.sp, weight = FontWeight.Black)
                Txt("Tap the brands you love and the vibe you're after. New to a brand? Your scouts will tell you about every one they find.", color = T.muted)
                Column(Modifier.weight(1f).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(18.dp)) {
                    Category.all.filter { it in picked }.forEach { c ->
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Icon(categoryIcon(c.info.symbol), null, tint = T.ink, modifier = Modifier.size(18.dp)); Spacer(Modifier.width(6.dp))
                                Txt(c.info.label, size = T.body, weight = FontWeight.SemiBold)
                            }
                            Txt("Brands you like", size = T.caption, weight = FontWeight.SemiBold, color = T.muted)
                            // The 12 best-known brands first; "More brands" shows the rest, and "Add a brand" takes any other name,
                            // which joins the list already picked.
                            val all = Vibes.brands(c)
                            val open = allBrands[c] == true
                            val shown = (addedBrands[c] ?: emptyList()) + (if (open) all else all.take(12))
                            fun addBrand() {
                                val name = newBrand.trim().take(40)
                                newBrand = ""; addingBrand = null
                                if (name.length < 2) return
                                val known = (all + (addedBrands[c] ?: emptyList())).firstOrNull { it.equals(name, ignoreCase = true) }
                                if (known == null) addedBrands[c] = listOf(name) + (addedBrands[c] ?: emptyList())
                                brands[c] = (brands[c] ?: emptySet()) + (known ?: name)
                            }
                            Flow {
                                shown.forEach { b -> val on = b in (brands[c] ?: emptySet()); Pill(b, on) { brands[c] = (brands[c] ?: emptySet()).let { if (on) it - b else it + b } } }
                                if (!open && all.size > 12) {
                                    Row(Modifier.clip(CircleShape).border(1.dp, T.line, CircleShape).clickable { allBrands[c] = true }
                                        .padding(horizontal = 14.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                                        Txt("${all.size - 12} more brands", color = T.muted, weight = FontWeight.SemiBold, maxLines = 1)
                                        Icon(Icons.Filled.KeyboardArrowDown, null, tint = T.muted, modifier = Modifier.size(18.dp))
                                    }
                                }
                                if (addingBrand != c) {
                                    Row(Modifier.clip(CircleShape).border(1.dp, T.accent.copy(alpha = 0.7f), CircleShape).clickable { newBrand = ""; addingBrand = c }
                                        .padding(horizontal = 14.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                                        Icon(Icons.Filled.Add, null, tint = T.accent, modifier = Modifier.size(16.dp)); Spacer(Modifier.width(4.dp))
                                        Txt("Add a brand", color = T.accent, weight = FontWeight.SemiBold, maxLines = 1)
                                    }
                                }
                            }
                            if (addingBrand == c) {
                                val focus = remember { FocusRequester() }
                                LaunchedEffect(c) { focus.requestFocus() }
                                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    Field(newBrand, { newBrand = it }, "Any brand", Modifier.weight(1f).focusRequester(focus),
                                        keyboard = androidx.compose.foundation.text.KeyboardOptions(capitalization = androidx.compose.ui.text.input.KeyboardCapitalization.Words,
                                            imeAction = androidx.compose.ui.text.input.ImeAction.Done),
                                        actions = androidx.compose.foundation.text.KeyboardActions(onDone = { addBrand() }))
                                    Button(onClick = { addBrand() }, colors = ButtonDefaults.buttonColors(containerColor = T.accent)) { Txt("Add", color = T.accentInk, weight = FontWeight.SemiBold) }
                                }
                            }
                            val women = c in womens
                            Vibes.sizes(c, women)?.let { options ->
                                // Sneaker and clothing scouts only flag what's in stock in your size, so ask here.
                                Row(Modifier.fillMaxWidth().padding(top = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                                    Txt(if (c == Category.SNEAKERS) "Your shoe size (US)" else "Your size", size = T.caption, weight = FontWeight.SemiBold,
                                        color = T.muted, modifier = Modifier.weight(1f))
                                    Row(Modifier.glass(CircleShape).padding(2.dp)) {
                                        listOf(false to "Men's", true to "Women's").forEach { (w, label) ->
                                            val sel = women == w
                                            Box(Modifier.clip(CircleShape).background(if (sel) T.ink.copy(alpha = 0.18f) else androidx.compose.ui.graphics.Color.Transparent)
                                                .clickable {
                                                    if (w != women) {
                                                        if (w) womens.add(c) else womens.remove(c)
                                                        sizes.remove(c)   // a men's 10 isn't a women's 10
                                                    }
                                                }.padding(horizontal = 14.dp, vertical = 6.dp)) {
                                                Txt(label, size = T.footnote, weight = if (sel) FontWeight.SemiBold else FontWeight.Normal, color = if (sel) T.ink else T.muted)
                                            }
                                        }
                                    }
                                }
                                Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    options.forEach { z ->
                                        val on = sizes[c] == z
                                        Pill(z, on) { if (on) sizes.remove(c) else sizes[c] = z }
                                    }
                                }
                                if (sizes[c] == null)
                                    Txt(if (c == Category.SNEAKERS) "EU or UK sizing? Put it in your own words on the first screen."
                                        else "Pants or a specific fit? Put it in your own words on the first screen.", size = T.caption2, color = T.muted)
                            }
                            Txt(Vibes.question(c), size = T.caption, weight = FontWeight.SemiBold, color = T.muted, modifier = Modifier.padding(top = 4.dp))
                            Flow { Vibes.options(c).forEach { v -> val on = v in (vibes[c] ?: emptySet()); Pill(v, on) { vibes[c] = (vibes[c] ?: emptySet()).let { if (on) it - v else it + v } } } }
                        }
                    }
                    if (picked.any { it != Category.CARS }) Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Txt("How much do you usually spend on one thing?", size = T.body, weight = FontWeight.SemiBold)
                        Flow { Vibes.budgets.forEach { (label, cap) -> Pill(label, budget == cap) { budget = if (budget == cap) null else cap } } }
                    }
                }
                val empty = vibes.values.all { it.isEmpty() } && brands.values.all { it.isEmpty() } && budget == null && sizes.isEmpty()
                PrimaryButton(if (empty) "Skip" else "Next", Modifier.fillMaxWidth()) { startQuiz() }
                TextButton(onClick = { step = 0 }, modifier = Modifier.fillMaxWidth()) { Txt("Back", size = T.footnote, color = T.muted) }
            }
            2 -> Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Txt("Quick taste check", size = 30.sp, weight = FontWeight.Black)
                Txt("Heart what you'd wear or buy, ✕ what you wouldn't. Your scouts start from your answers.", color = T.muted)
                if (quizLoading) Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) { Spinner() }
                else if (quizIndex < quiz.size) {
                    val item = quiz[quizIndex]
                    fun answer(like: Boolean) {
                        store.rateInQuiz(item, like)
                        val name = listOf(item.brand, if (item.title.startsWith(item.brand)) item.title.drop(item.brand.length).trim() else item.title)
                            .filter { it.isNotEmpty() }.joinToString(" ")
                        if (like) liked.add(name) else passed.add(name)
                        quizIndex++
                        if (quizIndex >= quiz.size) step = 3
                    }
                    Column(Modifier.weight(1f).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        key(item.id) { Plate(item, item.brand.ifEmpty { item.category.info.label }, height = 300.dp, lead = true) }
                        Txt(item.title, size = T.body, weight = FontWeight.SemiBold, maxLines = 2)
                        Txt(listOfNotNull(if (item.priceKnown && item.price > 0) item.priceLabel else null, item.source).joinToString(" · "), size = T.caption, color = T.muted)
                        if (hasAbout(item)) AboutBlock(item, lines = 3)
                    }
                    // Heart first, then ✕.
                    Row(horizontalArrangement = Arrangement.spacedBy(18.dp)) {
                        Box(Modifier.weight(1f).height(60.dp).clip(CircleShape).background(T.gradient)
                            .clickable { answer(true) }, contentAlignment = Alignment.Center) { Icon(Icons.Filled.Favorite, "Love it", tint = T.accentInk, modifier = Modifier.size(28.dp)) }
                        Box(Modifier.weight(1f).height(60.dp).clip(CircleShape).background(T.glass).border(1.dp, T.hot.copy(alpha = 0.5f), CircleShape)
                            .clickable { answer(false) }, contentAlignment = Alignment.Center) { Icon(Icons.Filled.Close, "Not for me", tint = T.hot, modifier = Modifier.size(28.dp)) }
                    }
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Txt("${quizIndex + 1} of ${quiz.size}", size = T.caption, color = T.muted, mono = true, modifier = Modifier.weight(1f))
                        Txt("Done", size = T.footnote, weight = FontWeight.SemiBold, color = T.accent, modifier = Modifier.clickable { step = 3 })
                    }
                } else {
                    Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                        Txt(if (liked.isEmpty()) "Got it." else "Nice taste. ${liked.size} noted.", size = T.title3, weight = FontWeight.Bold)
                    }
                    PrimaryButton("Next", Modifier.fillMaxWidth()) { step = 3 }
                }
            }
            3 -> Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Txt("Got photos of things you love?", size = 30.sp, weight = FontWeight.Black)
                Tag("Optional", T.muted)
                Txt("Add up to 3 screenshots or photos of pieces you own or want and your scouts read your taste from them. No photos? Skip it.", color = T.muted)
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    for (i in 0 until 3) {
                        var menu by remember { mutableStateOf(false) }
                        Box(Modifier.weight(1f).height(110.dp).clip(RoundedCornerShape(16.dp)).background(T.glass)
                            .border(1.dp, if (i == photos.size) T.accent.copy(alpha = 0.5f) else T.line, RoundedCornerShape(16.dp))
                            .clickable { menu = true }, contentAlignment = Alignment.Center) {
                            if (i < photos.size) BitmapImage(photos[i], Modifier.fillMaxSize())
                            else Column(horizontalAlignment = Alignment.CenterHorizontally) {
                                Icon(if (i == photos.size) Icons.Filled.PhotoCamera else Icons.Filled.Add, null, tint = if (i == photos.size) T.accent else T.muted)
                                if (i == photos.size) Txt("Add", size = T.caption2, weight = FontWeight.SemiBold, color = T.accent)
                            }
                            BagetMenu(menu, onDismissRequest = { menu = false }) {
                                DropdownMenuItem(text = { Txt("Take a photo") }, onClick = { menu = false; shotUri = cameraUri(context); camera.launch(shotUri!!) })
                                DropdownMenuItem(text = { Txt("Choose from library") }, onClick = { menu = false; picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) })
                                if (i < photos.size) DropdownMenuItem(text = { Txt("Remove", color = T.hot) }, onClick = { menu = false; photos.removeAt(i) })
                            }
                        }
                    }
                }
                Spacer(Modifier.weight(1f))
                if (working) Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                    Spinner(); Spacer(Modifier.width(10.dp)); Txt("Building your scouts…", color = T.muted)
                } else {
                    PrimaryButton(if (photos.isEmpty()) "Skip and build my scouts" else "Build my scouts with these", Modifier.fillMaxWidth()) { build() }
                    if (photos.isNotEmpty()) TextButton(onClick = { photos.clear(); build() }, modifier = Modifier.fillMaxWidth()) {
                        Txt("Build without photos", size = T.footnote, weight = FontWeight.SemiBold, color = T.accent)
                    }
                    TextButton(onClick = { step = 0 }, modifier = Modifier.fillMaxWidth()) { Txt("Back", size = T.footnote, color = T.muted) }
                }
            }
            else -> {
                val newest = s.finds.filter { it.status == FindStatus.OPEN }.sortedByDescending { it.foundAt }.take(3)
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                    Txt(if (newest.isEmpty()) "Your scouts are hunting" else "First finds are in", size = 30.sp, weight = FontWeight.Black)
                    Txt(if (made > 0) "They're searching stores, resale sites and small shops for you right now."
                        else "Tell Baget what you're hunting on Today and a scout starts right away.", color = T.muted)
                    Column(Modifier.weight(1f).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        s.agents.forEach { a ->
                            val n = s.finds.count { it.agentID == a.id }
                            Row(Modifier.fillMaxWidth().glass(RoundedCornerShape(14.dp)).padding(10.dp), verticalAlignment = Alignment.CenterVertically) {
                                AgentAvatar(a, 32.dp); Spacer(Modifier.width(10.dp))
                                Column(Modifier.weight(1f)) {
                                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                        Txt(a.name, weight = FontWeight.SemiBold, maxLines = 1, modifier = Modifier.weight(1f, fill = false))
                                        FocusTag(a.isSpecific)
                                    }
                                    Row {
                                        Txt(if (n > 0) "Found $n" else "Searching", size = T.caption, color = if (n > 0) T.green else T.cyan)
                                        Txt(" · ${scoutHunting(a)}", size = T.caption, color = T.muted, maxLines = 1)
                                    }
                                }
                                if (n > 0) Icon(Icons.Filled.CheckCircle, null, tint = T.green) else Spinner(16.dp)
                            }
                        }
                        if (made > 0) Column(Modifier.fillMaxWidth().glass(RoundedCornerShape(14.dp)).padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Kick("What happens next")
                            Txt("⏱  First finds land in a few minutes, right in Finds", size = T.footnote)
                            Txt("↻  " + if (store.isPro) "Then they hunt every 6 hours, around the clock" else "Then they hunt every day and keep your finds fresh", size = T.footnote)
                            Txt("♡  Like or pass what they bring, and they learn your taste fast", size = T.footnote)
                            Txt("✎  Change any scout any time: tell it more, add a brand or size, or start over. Scouts, then ••• on any scout", size = T.footnote)
                            Txt("◎  Hunting one specific thing? Send a specific scout from Today any time", size = T.footnote)
                        }
                        val trial = Billing.proTrial
                        if (made > 0 && store.isCloud && !store.isPro && trial != null)
                            Row(Modifier.fillMaxWidth().glass(RoundedCornerShape(14.dp), T.accent.copy(alpha = 0.10f), T.accent.copy(alpha = 0.4f))
                                .clickable { Router.showPro("setup") }.padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
                                Box(Modifier.size(34.dp).clip(CircleShape).background(T.gradient), contentAlignment = Alignment.Center) {
                                    Icon(Icons.Filled.Bolt, null, tint = T.accentInk, modifier = Modifier.size(18.dp))
                                }
                                Spacer(Modifier.width(12.dp))
                                Column(Modifier.weight(1f)) {
                                    Txt("Try Pro free for ${Billing.spoken(trial)}", weight = FontWeight.Bold)
                                    Txt("Up to 5 scouts, hunting every 6 hours and twice as deep", size = T.caption, color = T.muted)
                                }
                                Icon(Icons.Filled.ChevronRight, null, tint = T.accent)
                            }
                        if (newest.isNotEmpty()) Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            newest.forEach { f -> Catalog.item(f.itemID)?.let { ProductThumb(it, 70.dp) } }
                        }
                    }
                    if (store.isCloud && !pushOn) {
                        PrimaryButton("Text me when they find something", Modifier.fillMaxWidth(), icon = Icons.Filled.NotificationsActive) {
                            if (Build.VERSION.SDK_INT >= 33 && Notifier.needsPrompt(context)) askPush.launch(Manifest.permission.POST_NOTIFICATIONS)
                            else store.scope.launch { store.registerForPushIfAllowed(); pushOn = Notifier.allowed(context) }
                        }
                        Txt("Like a friend texting you a photo of the thing. You choose how often in Settings.", size = T.caption, color = T.muted,
                            align = TextAlign.Center, modifier = Modifier.fillMaxWidth())
                        TextButton(onClick = onDone, modifier = Modifier.fillMaxWidth()) {
                            Txt(if (newest.isEmpty()) "Not now, show me Today" else "Not now, see my finds", size = T.footnote, color = T.muted)
                        }
                    } else {
                        if (pushOn) Row(verticalAlignment = Alignment.CenterVertically) {
                            Icon(Icons.Filled.CheckCircle, null, tint = T.green, modifier = Modifier.size(16.dp)); Spacer(Modifier.width(6.dp))
                            Txt("Texts are on", size = T.footnote, color = T.green)
                        }
                        PrimaryButton(if (newest.isEmpty()) "Show me Today" else "See my finds", Modifier.fillMaxWidth()) {
                            if (newest.isNotEmpty()) Router.tab = AppTab.FINDS
                            onDone()
                        }
                    }
                }
            }
        }
    }
    if (editingWords) OwnWordsEditor(text, { text = it.take(OWN_WORDS_MAX) }) { editingWords = false }
}

/** Setup's "in your own words" box, full height so a long description stays readable while you type. */
@Composable
private fun OwnWordsEditor(text: String, onChange: (String) -> Unit, onDone: () -> Unit) {
    val focus = remember { androidx.compose.ui.focus.FocusRequester() }
    androidx.compose.ui.window.Dialog(onDismissRequest = onDone,
        properties = androidx.compose.ui.window.DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Box(Modifier.fillMaxSize().background(T.panel)) {
            SheetFrame("In your own words", trailing = "Done", onTrailing = onDone) {
                Column(Modifier.weight(1f).fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Txt("Your taste: styles, brands, colors, materials, sizes, your budget, what you use it for and what you don't like.", color = T.muted)
                    Field(text, onChange, "e.g. Indie citrus perfumes, nothing too sweet. Also into fly fishing gear for trout, mostly Orvis and Simms.",
                        Modifier.fillMaxWidth().weight(1f).focusRequester(focus), singleLine = false, minLines = 6, maxLines = Int.MAX_VALUE)
                    Txt("${text.length}/$OWN_WORDS_MAX", size = T.caption2, color = T.muted, align = TextAlign.End, modifier = Modifier.fillMaxWidth())
                }
            }
        }
    }
    LaunchedEffect(Unit) { delay(150); runCatching { focus.requestFocus() } }
}
