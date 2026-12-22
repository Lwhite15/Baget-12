package app.baget.ui.screens

import android.app.Activity
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.credentials.CredentialManager
import androidx.credentials.CustomCredential
import androidx.credentials.GetCredentialRequest
import androidx.credentials.exceptions.GetCredentialCancellationException
import androidx.credentials.exceptions.NoCredentialException
import app.baget.BuildConfig
import app.baget.engine.*
import app.baget.ui.*
import com.google.android.libraries.identity.googleid.GetSignInWithGoogleOption
import com.google.android.libraries.identity.googleid.GoogleIdTokenCredential
import kotlinx.coroutines.launch
import androidx.compose.material.icons.filled.VisibilityOff
import androidx.compose.material.icons.filled.Visibility
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.Email
import androidx.compose.material.icons.filled.Close
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.ui.layout.ContentScale
import kotlinx.coroutines.async
import kotlinx.coroutines.Dispatchers
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.asAndroidBitmap
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject

/**
 * First screen before sign-in (Dec 18 redesign): a magazine cover that cycles through recent finds like stories,
 * one bold line, then Continue with Google. Existing email accounts sign in from the small link at the bottom.
 */
@Composable
fun WelcomeScreen() {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var working by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var showEmail by remember { mutableStateOf(false) }
    var covers by remember { mutableStateOf(listOf(WelcomeCover.loading)) }
    var photos by remember { mutableStateOf<Map<String, ImageBitmap>>(emptyMap()) }
    var index by remember { mutableIntStateOf(0) }
    val progress = remember { Animatable(0f) }
    val dwell = 3500

    LaunchedEffect(Unit) {
        // Last time's covers first, so the screen opens on real photos while fresh ones load.
        kotlinx.coroutines.withContext(Dispatchers.IO) { WelcomeCoverCache.load(context) }?.let { (cached, images) -> photos = images; covers = cached; index = 0 }
        val fresh = loadWelcomeCovers()
        if (fresh == null) {
            // Nothing loaded: keep real cached covers; otherwise (offline, never loaded) the built-in ones.
            if (covers.firstOrNull()?.isLive != true) { covers = WelcomeCover.builtIn; index = 0 }
            return@LaunchedEffect
        }
        val (live, loaded) = fresh
        val wasLive = covers.firstOrNull()?.isLive == true
        photos = photos + loaded
        covers = live
        index = if (wasLive) index % live.size else 0
        kotlinx.coroutines.withContext(Dispatchers.IO) { WelcomeCoverCache.save(context, live, loaded) }
    }
    LaunchedEffect(index, covers) {
        progress.snapTo(0f)
        // Timed separately from the bar: with the phone's animations off, the bar fills instantly and would otherwise
        // flip through the covers nonstop. Like the iPhone's Reduce Motion, each cover still holds its full time.
        launch { progress.animateTo(1f, tween(dwell, easing = LinearEasing)) }
        delay(dwell.toLong())
        if (!working && !showEmail && covers.size > 1) index = (index + 1) % covers.size
    }

    BoxWithConstraints(Modifier.fillMaxSize().background(T.bg)) {
        // Shorter on short phones, so the sign-in button and link stay on screen.
        val coverHeight = if (maxHeight < 760.dp) maxOf(260.dp, maxHeight * 0.48f) else maxOf(300.dp, maxHeight * 0.56f)
        Column(Modifier.fillMaxSize()) {
            val c = covers[index % covers.size]
            Box(Modifier.fillMaxWidth().height(coverHeight).background(c.tint).tap { if (covers.size > 1) index = (index + 1) % covers.size }) {
                Crossfade(targetState = c, animationSpec = tween(450), label = "cover") { cover ->
                    Box(Modifier.fillMaxSize().background(cover.tint), contentAlignment = Alignment.Center) {
                        val photo = cover.image?.let { photos[it] }
                        if (photo != null) {
                            // The store's own photo, framed: the background cut-out used elsewhere leaves scraps on some photos.
                            Image(photo, contentDescription = null, contentScale = ContentScale.Fit,
                                modifier = Modifier.padding(start = 48.dp, end = 48.dp, top = 90.dp, bottom = 154.dp)
                                    .clip(RoundedCornerShape(16.dp)))
                        } else if (cover.id == WelcomeCover.loading.id) {
                            // First launch, finds still on their way: a quiet spinner, never an empty icon.
                            Spinner()
                        } else {
                            Icon(cover.icon, null, tint = Color.White.copy(alpha = 0.85f), modifier = Modifier.size(96.dp).padding(bottom = 8.dp))
                        }
                    }
                }
                Column(Modifier.fillMaxSize().statusBarsPadding()) {
                    Row(Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 10.dp), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                        covers.indices.forEach { i ->
                            val fill = when { i < index -> 1f; i == index -> progress.value; else -> 0f }
                            Box(Modifier.weight(1f).height(3.dp).clip(RoundedCornerShape(2.dp)).background(Color.White.copy(alpha = 0.28f))) {
                                Box(Modifier.fillMaxHeight().fillMaxWidth(fill).background(Color.White))
                            }
                        }
                    }
                    Row(Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text("Baget", color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Black, letterSpacing = (-0.5).sp)
                        Text(".", color = T.cyan, fontSize = 20.sp, fontWeight = FontWeight.Black)
                        Spacer(Modifier.weight(1f))
                        Crossfade(targetState = c, animationSpec = tween(450), label = "pill") { cc ->
                            if (cc.id != WelcomeCover.loading.id) Txt(cc.categoryName, size = T.caption, weight = FontWeight.SemiBold, color = Color.White,
                                modifier = Modifier.clip(RoundedCornerShape(50)).background(T.bg.copy(alpha = 0.55f)).padding(horizontal = 10.dp, vertical = 4.dp))
                        }
                    }
                    Spacer(Modifier.weight(1f))
                    // Fades with the photo, so a caption never sits on the previous cover.
                    Crossfade(targetState = c, animationSpec = tween(450), label = "caption") { cc ->
                        if (cc.id != WelcomeCover.loading.id)
                        Column(Modifier.padding(14.dp).fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(T.bg.copy(alpha = 0.92f)).padding(12.dp)) {
                            Txt(cc.foundFor, size = T.caption, weight = FontWeight.SemiBold, color = T.cyan)
                            Spacer(Modifier.height(2.dp))
                            Txt(cc.title, size = T.body, weight = FontWeight.SemiBold, maxLines = 2)
                            Spacer(Modifier.height(2.dp))
                            Txt(cc.note, size = T.caption, color = T.muted, maxLines = 2)
                            cc.store?.let { Spacer(Modifier.height(3.dp)); Txt("Found on $it", size = T.caption, color = T.muted.copy(alpha = 0.8f)) }
                        }
                    }
                }
            }
            Column(Modifier.fillMaxWidth().weight(1f).navigationBarsPadding().verticalScroll(rememberScrollState()).padding(horizontal = 24.dp, vertical = 20.dp)) {
                Txt("Things you'll love. Including ones you didn't know to look for.", size = 28.sp, weight = FontWeight.Bold,
                    color = Color.White, tracking = (-0.5).sp)
                Spacer(Modifier.height(8.dp))
                Txt("Your AI personal shopper.", size = T.subhead, color = T.muted)
                Spacer(Modifier.height(20.dp))
                if (working) {
                    Box(Modifier.fillMaxWidth().height(52.dp), contentAlignment = Alignment.Center) { Spinner() }
                } else if (BuildConfig.GOOGLE_WEB_CLIENT_ID.isNotEmpty()) {
                    Row(Modifier.fillMaxWidth().height(52.dp).clip(RoundedCornerShape(14.dp)).background(Color.White)
                        .clickable {
                            error = null
                            scope.launch {
                                working = true
                                error = context.findActivity()?.let { signInWithGoogle(it) } ?: "Couldn't open Google sign-in. Try again."
                                working = false
                            }
                        }, horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                        Txt("G", size = 20.sp, weight = FontWeight.Black, color = Color(0xFF4285F4))
                        Spacer(Modifier.width(10.dp))
                        Txt("Continue with Google", size = T.body, weight = FontWeight.SemiBold, color = Color.Black)
                    }
                }
                error?.let { Spacer(Modifier.height(10.dp)); Txt(it, size = T.footnote, color = T.hot, align = TextAlign.Center, modifier = Modifier.fillMaxWidth()) }
                Spacer(Modifier.height(12.dp))
                // AI notice before anything is shared with an outside AI (Apple 5.1.2(i), and the same on Android).
                Txt("Your scouts run on AI from Anthropic and Google. They get what you share with your scouts, never your email.",
                    size = T.caption, color = T.muted, align = TextAlign.Center, modifier = Modifier.fillMaxWidth())
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center) {
                    Txt("By continuing, you agree to the ", size = T.caption, color = T.muted)
                }
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center) {
                    Txt("Terms of Use", size = T.caption, color = T.accent, modifier = Modifier.clickable { open(context, TERMS_URL) })
                    Txt(" and ", size = T.caption, color = T.muted)
                    Txt("Privacy Policy", size = T.caption, color = T.accent, modifier = Modifier.clickable { open(context, PRIVACY_URL) })
                    Txt(".", size = T.caption, color = T.muted)
                }
                Row(Modifier.fillMaxWidth().heightIn(min = 40.dp).clickable { showEmail = true },
                    horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                    Txt("Have an email account? ", size = T.footnote, color = T.muted)
                    Txt("Sign in", size = T.footnote, weight = FontWeight.Bold, color = T.cyan)
                }
                Spacer(Modifier.height(16.dp))
            }
        }
    }
    if (showEmail) EmailSignIn(onClose = { showEmail = false })
}

/**
 * Recent finds from Baget's public cover feed, with their photos. Only finds whose photo loads are used, and only real
 * finds: the built-in covers (an icon, no photo) appear only offline on a phone that has never loaded any. Null: none loaded.
 */
private suspend fun loadWelcomeCovers(): Pair<List<WelcomeCover>, Map<String, ImageBitmap>>? = runCatching {
    val bytes = Backend.raw("GET", "/functions/v1/found", query = listOf("kind" to "cover", "per" to "8"), authorized = false)
    val finds = plainJson.parseToJsonElement(bytes.decodeToString()).jsonObject["finds"]?.jsonArray ?: return null
    val candidates = finds.mapNotNull { WelcomeCover.live(it.jsonObject) }
    val loaded = coroutineScope { candidates.map { c -> async(Dispatchers.IO) { c to coverPhoto(c.image!!) } }.awaitAll() }
    val live = loaded.filter { it.second != null }.map { it.first }
    if (live.isEmpty()) return null
    live to loaded.mapNotNull { (c, p) -> p?.let { c.image!! to it } }.toMap()
}.getOrNull()

private val coverHttp = okhttp3.OkHttpClient.Builder().callTimeout(12, java.util.concurrent.TimeUnit.SECONDS).build()

/** A cover photo as the store shows it, downsized for the screen. */
private fun coverPhoto(url: String): ImageBitmap? = runCatching {
    val bytes = coverHttp.newCall(okhttp3.Request.Builder().url(url).header("Accept", "image/jpeg,image/png,image/webp,image/*;q=0.8").build())
        .execute().use { if (it.isSuccessful) it.body?.bytes() else null } ?: return null
    val bounds = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
    android.graphics.BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
    var sample = 1
    while (maxOf(bounds.outWidth, bounds.outHeight) / (sample * 2) >= 1200) sample *= 2
    android.graphics.BitmapFactory.decodeByteArray(bytes, 0, bytes.size, android.graphics.BitmapFactory.Options().apply { inSampleSize = sample })?.asImageBitmap()
}.getOrNull()

/** One cover: a recent find (product facts only, never who found it) or a built-in category cover. */
data class WelcomeCover(val id: String, val category: String, val title: String, val note: String,
                        val store: String? = null, val image: String? = null) {
    val isLive get() = image != null
    val categoryName get() = names[category] ?: "Finds"
    val foundFor: String get() = if (isLive) when (category) {
        "fragrance" -> "Found for a fragrance lover"
        "watches" -> "Found for a watch collector"
        "apparel" -> "Found for someone with great style"
        "furniture" -> "Found for a home with character"
        "collectibles" -> "Found for a collector"
        "accessories" -> "Found for someone who loves the details"
        "cars" -> "Found for a car enthusiast"
        "sneakers" -> "Found for a sneaker fan"
        else -> "Found by a Baget scout"
    } else when (category) {
        "collectibles" -> "Scouts hunt for record collectors"
        "furniture" -> "Scouts hunt for your space"
        "fragrance" -> "Scouts hunt for fragrance lovers"
        "watches" -> "Scouts hunt for watch collectors"
        "cars" -> "Scouts hunt for car enthusiasts"
        "apparel" -> "Scouts hunt for your style"
        else -> "Scouts hunt for the people you love"
    }
    val icon: ImageVector get() = when (category) {
        "collectibles" -> Icons.Filled.Album
        "furniture" -> Icons.Filled.Chair
        "fragrance" -> Icons.Filled.WaterDrop
        "watches" -> Icons.Filled.Watch
        "cars" -> Icons.Filled.DirectionsCar
        "apparel" -> Icons.Filled.Checkroom
        "accessories" -> Icons.Filled.Diamond
        "sneakers" -> Icons.Filled.DirectionsRun
        else -> Icons.Filled.CardGiftcard
    }
    val tint: Color get() = when (category) {
        "collectibles" -> Color(0.24f, 0.20f, 0.31f)
        "furniture" -> Color(0.36f, 0.23f, 0.16f)
        "fragrance" -> Color(0.42f, 0.35f, 0.24f)
        "watches" -> Color(0.17f, 0.21f, 0.31f)
        "cars" -> Color(0.20f, 0.24f, 0.27f)
        "apparel" -> Color(0.25f, 0.28f, 0.22f)
        "accessories" -> Color(0.30f, 0.24f, 0.28f)
        "sneakers" -> Color(0.23f, 0.29f, 0.23f)
        else -> Color(0.29f, 0.18f, 0.27f)
    }

    companion object {
        private val names = mapOf("fragrance" to "Fragrance", "watches" to "Watches", "apparel" to "Style", "furniture" to "Home",
            "collectibles" to "Collectibles", "accessories" to "Accessories", "cars" to "Cars", "sneakers" to "Sneakers", "gifts" to "Gifts")

        fun live(o: JsonObject): WelcomeCover? {
            fun s(k: String) = (o[k] as? JsonPrimitive)?.takeIf { it.isString }?.content
            val image = s("image")?.takeIf { it.startsWith("https://") } ?: return null
            val note = s("note")?.trim()?.takeIf { it.isNotEmpty() } ?: return null
            val category = s("category")?.takeIf { it in names } ?: return null
            val raw = s("title")?.takeIf { it.isNotBlank() } ?: return null
            val letters = raw.filter { it.isLetter() }
            val title = if (letters.length > 3 && letters == letters.uppercase())
                raw.lowercase().split(" ").joinToString(" ") { w -> w.replaceFirstChar { it.titlecase() } } else raw
            return WelcomeCover(s("id") ?: image, category, title, note, s("store")?.removePrefix("www."), image)
        }

        /** Shown for a moment on a first launch, until the finds arrive. */
        val loading = WelcomeCover("loading", "gifts", "", "")

        /** Shown only offline on a phone that has never loaded the finds. */
        val builtIn = listOf(
            WelcomeCover("b-vinyl", "collectibles", "First pressings and rare records", "From record shops, Discogs and eBay, matched to what you play."),
            WelcomeCover("b-home", "furniture", "Mid-century chairs, lamps and one-offs", "From vintage dealers and resale sites, picked for your space."),
            WelcomeCover("b-scent", "fragrance", "Niche scents from small houses", "Matched to the notes you love, not what everyone else wears."),
            WelcomeCover("b-watch", "watches", "Field watches, divers and vintage pieces", "The sizes and dials you like, new and pre-owned."),
            WelcomeCover("b-gift", "gifts", "Gifts that fit who they are", "Tell your scouts about them, and they bring ideas you wouldn't have found."),
        )
    }
}

fun open(context: android.content.Context, url: String) {
    runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
}

/** Sign in with Google through Android's account sheet. Returns an error to show, or null. */
suspend fun signInWithGoogle(activity: Activity): String? {
    val nonce = Backend.makeNonce()
    return try {
        val option = GetSignInWithGoogleOption.Builder(BuildConfig.GOOGLE_WEB_CLIENT_ID).setNonce(Backend.sha256(nonce)).build()
        val result = CredentialManager.create(activity).getCredential(activity, GetCredentialRequest.Builder().addCredentialOption(option).build())
        val cred = result.credential
        if (cred !is CustomCredential || cred.type != GoogleIdTokenCredential.TYPE_GOOGLE_ID_TOKEN_CREDENTIAL) return "Google didn't send a sign-in token. Try again."
        val g = GoogleIdTokenCredential.createFrom(cred.data)
        Backend.signInWithIdToken("google", g.idToken, nonce)
        // The welcome screen goes away as soon as the account loads, so this runs on the app's own scope.
        val name = g.displayName
        AppStore.scope.launch { AppStore.didSignIn(name) }
        null
    } catch (e: GetCredentialCancellationException) {
        // Backing out of the sheet is silent. Google also reports its own refusals as a "cancel"
        // (a setup problem, e.g. "[16] Account reauth failed"): show those, with Google's reason.
        val why = e.message.orEmpty()
        if (why.isBlank() || why.contains("cancelled by the user", ignoreCase = true) || why.contains("canceled by the user", ignoreCase = true)) null
        else "Google sign-in didn't finish ($why). Try again, or sign in with email."
    } catch (e: NoCredentialException) {
        "No Google account on this phone. Add one in Settings, then try again."
    } catch (e: BackendError) {
        e.message
    } catch (e: Exception) {
        "Google sign-in didn't finish (${e.message ?: e.javaClass.simpleName}). Try again."
    }
}

/** Sign in for accounts made with an email and password before Dec 16. New accounts start with Google: email sign-ups
 * couldn't prove the address was theirs. */
@Composable
private fun EmailSignIn(onClose: () -> Unit) {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    var email by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var showPassword by remember { mutableStateOf(false) }
    var working by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var focused by remember { mutableStateOf("") }
    val valid = email.contains("@") && email.contains(".") && password.isNotEmpty()
    val ink = Color(0xFF06202A)

    fun submit() {
        if (!valid || working) return
        scope.launch {
            error = null; working = true
            try {
                Backend.signInWithEmail(email.trim().lowercase(), password)
                AppStore.scope.launch { AppStore.didSignIn(null) }
                onClose()
            } catch (e: BackendError) {
                error = if (e.message.contains("invalid login", true)) "That email and password don't match. Check them and try again." else e.message
            }
            working = false
        }
    }

    @Composable
    fun Label(text: String) = Txt(text, size = T.footnote, weight = FontWeight.Medium, color = T.muted,
        modifier = Modifier.padding(top = 18.dp, bottom = 6.dp))

    @Composable
    fun Box2(key: String, icon: androidx.compose.ui.graphics.vector.ImageVector, content: @Composable RowScope.() -> Unit) {
        val on = focused == key
        Row(Modifier.fillMaxWidth().height(52.dp).clip(RoundedCornerShape(14.dp)).background(Color.White.copy(alpha = 0.06f))
            .border(if (on) 1.5.dp else 0.5.dp, if (on) T.cyan else Color.White.copy(alpha = 0.12f), RoundedCornerShape(14.dp))
            .padding(horizontal = 14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Icon(icon, null, tint = if (on) T.cyan else T.muted, modifier = Modifier.size(20.dp))
            content()
        }
    }

    @Composable
    fun RowScope.Input(key: String, value: String, onChange: (String) -> Unit, hint: String, secret: Boolean, type: KeyboardType, ime: androidx.compose.ui.text.input.ImeAction, onIme: () -> Unit) {
        androidx.compose.foundation.text.BasicTextField(value, onChange, singleLine = true,
            textStyle = androidx.compose.ui.text.TextStyle(color = Color.White, fontSize = T.body),
            cursorBrush = androidx.compose.ui.graphics.SolidColor(T.cyan),
            visualTransformation = if (secret) androidx.compose.ui.text.input.PasswordVisualTransformation() else androidx.compose.ui.text.input.VisualTransformation.None,
            keyboardOptions = KeyboardOptions(keyboardType = type, imeAction = ime, autoCorrectEnabled = false),
            keyboardActions = androidx.compose.foundation.text.KeyboardActions(onAny = { onIme() }),
            modifier = Modifier.weight(1f).onFocusChanged { if (it.isFocused) focused = key else if (focused == key) focused = "" }
                .semantics { contentDescription = if (key == "email") "Email" else "Password" },
            decorationBox = { inner -> Box { if (value.isEmpty()) Txt(hint, size = T.body, color = T.muted.copy(alpha = 0.7f)); inner() } })
    }

    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Box(Modifier.fillMaxSize().background(T.bg)) {
            Column(Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding().imePadding().verticalScroll(rememberScrollState())
                .padding(horizontal = 24.dp, vertical = 16.dp)) {
                Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp),
                        modifier = Modifier.semantics(mergeDescendants = true) { contentDescription = "Baget" }) {
                        Image(androidx.compose.ui.res.painterResource(app.baget.R.drawable.baget_mark), null,
                            modifier = Modifier.size(28.dp).clip(RoundedCornerShape(7.dp)))
                        Text("Baget", color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Black, letterSpacing = (-0.5).sp)
                        Text(".", color = T.cyan, fontSize = 20.sp, fontWeight = FontWeight.Black, modifier = Modifier.offset(x = (-8).dp))
                    }
                    Box(Modifier.align(Alignment.CenterStart).size(36.dp).clip(CircleShape).background(Color.White.copy(alpha = 0.08f))
                        .clickable { onClose() }.semantics { contentDescription = "Close" }, contentAlignment = Alignment.Center) {
                        Icon(Icons.Filled.Close, null, tint = Color.White, modifier = Modifier.size(18.dp))
                    }
                }
                Spacer(Modifier.height(32.dp))
                Txt("Welcome back.", size = 30.sp, weight = FontWeight.Bold, color = Color.White, tracking = (-0.5).sp)
                Spacer(Modifier.height(6.dp))
                Txt("Sign in to the account you made with your email. Your scouts and finds are right where you left them.", size = T.subhead, color = T.muted)

                Label("Email")
                Box2("email", Icons.Filled.Email) {
                    Input("email", email, { email = it }, "you@example.com", false, KeyboardType.Email, androidx.compose.ui.text.input.ImeAction.Next) {}
                }
                Label("Password")
                Box2("password", Icons.Filled.Lock) {
                    Input("password", password, { password = it }, "Your password", !showPassword, KeyboardType.Password, androidx.compose.ui.text.input.ImeAction.Go) { submit() }
                    Icon(if (showPassword) Icons.Filled.VisibilityOff else Icons.Filled.Visibility, if (showPassword) "Hide password" else "Show password",
                        tint = T.muted, modifier = Modifier.size(20.dp).clickable { showPassword = !showPassword })
                }
                error?.let { Spacer(Modifier.height(10.dp)); Txt(it, size = T.footnote, color = T.hot) }

                Box(Modifier.padding(top = 22.dp).fillMaxWidth().height(52.dp).clip(RoundedCornerShape(14.dp))
                    .background(if (valid) T.cyan else T.cyan.copy(alpha = 0.18f)).clickable(enabled = valid && !working) { submit() }
                    .semantics { role = androidx.compose.ui.semantics.Role.Button }, contentAlignment = Alignment.Center) {
                    if (working) Spinner() else Txt("Sign in", size = T.body, weight = FontWeight.SemiBold, color = if (valid) ink else T.muted)
                }

                Row(Modifier.padding(top = 30.dp).fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Box(Modifier.weight(1f).height(0.5.dp).background(T.muted.copy(alpha = 0.3f)))
                    Txt("New to Baget?", size = T.caption, color = T.muted)
                    Box(Modifier.weight(1f).height(0.5.dp).background(T.muted.copy(alpha = 0.3f)))
                }
                if (BuildConfig.GOOGLE_WEB_CLIENT_ID.isNotEmpty()) {
                    Row(Modifier.padding(top = 16.dp).fillMaxWidth().height(50.dp).clip(RoundedCornerShape(14.dp)).background(Color.White)
                        .clickable(enabled = !working) {
                            error = null
                            scope.launch {
                                working = true
                                val act = context.findActivity()
                                val err = if (act == null) "Couldn't open Google sign-in. Try again." else signInWithGoogle(act)
                                working = false
                                if (err == null) onClose() else error = err
                            }
                        }, horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                        Txt("G", size = 20.sp, weight = FontWeight.Black, color = Color(0xFF4285F4))
                        Spacer(Modifier.width(10.dp))
                        Txt("Create an account with Google", size = T.body, weight = FontWeight.SemiBold, color = Color.Black)
                    }
                }
            }
        }
    }
}

/** The last welcome covers and their photos, kept in the cache folder so the next launch opens on real finds. */
private object WelcomeCoverCache {
    private fun dir(context: android.content.Context) = java.io.File(context.cacheDir, "welcome-covers")

    fun save(context: android.content.Context, covers: List<WelcomeCover>, images: Map<String, ImageBitmap>) = runCatching {
        val d = dir(context); d.deleteRecursively(); d.mkdirs()
        val kept = kotlinx.serialization.json.JsonArray(covers.mapIndexedNotNull { i, c ->
            val img = c.image?.let { images[it] } ?: return@mapIndexedNotNull null
            java.io.File(d, "$i.jpg").outputStream().use { img.asAndroidBitmap().compress(android.graphics.Bitmap.CompressFormat.JPEG, 82, it) }
            kotlinx.serialization.json.buildJsonObject {
                put("i", JsonPrimitive(i)); put("id", JsonPrimitive(c.id)); put("category", JsonPrimitive(c.category))
                put("title", JsonPrimitive(c.title)); put("note", JsonPrimitive(c.note)); put("image", JsonPrimitive(c.image))
                c.store?.let { put("store", JsonPrimitive(it)) }
            }
        })
        java.io.File(d, "covers.json").writeText(kept.toString())
    }

    fun load(context: android.content.Context): Pair<List<WelcomeCover>, Map<String, ImageBitmap>>? = runCatching {
        val d = dir(context)
        val arr = plainJson.parseToJsonElement(java.io.File(d, "covers.json").readText()).jsonArray
        val images = mutableMapOf<String, ImageBitmap>()
        val covers = arr.mapNotNull { e ->
            val o = e.jsonObject
            fun str(k: String) = (o[k] as? JsonPrimitive)?.content
            val image = str("image") ?: return@mapNotNull null
            val bmp = android.graphics.BitmapFactory.decodeFile(java.io.File(d, "${str("i")}.jpg").path) ?: return@mapNotNull null
            images[image] = bmp.asImageBitmap()
            WelcomeCover(str("id") ?: image, str("category") ?: "gifts", str("title") ?: "", str("note") ?: "", str("store"), image)
        }
        if (covers.isEmpty()) null else covers to images
    }.getOrNull()
}
