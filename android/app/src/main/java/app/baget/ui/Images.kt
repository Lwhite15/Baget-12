package app.baget.ui

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.LruCache
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Newspaper
import androidx.compose.material.icons.automirrored.filled.ListAlt
import androidx.compose.material3.Text
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.baget.engine.AppStore
import app.baget.model.Item
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.TimeUnit

/**
 * A product photo ready to show. [lifted]: the product was cut out of its plain white background, so it sits right on
 * the app's dark tile; otherwise it's the photo as-is, shown as a rounded picture on that tile. [dark]: a dark product
 * (black bottle, dark shoe) that gets a brighter spotlight so it doesn't disappear.
 */
class ProductPhoto(val image: ImageBitmap, val lifted: Boolean, val dark: Boolean)

/**
 * Product photos from store pages. Each photo is downloaded once, lifted off a white studio background when it has one
 * (or trimmed of white margins), and kept on disk.
 */
object ProductPhotos {
    private val memory = LruCache<String, ProductPhoto>(150)
    private val failed = mutableSetOf<String>()
    private val inFlight = mutableMapOf<String, Deferred<ProductPhoto?>>()
    private val http = OkHttpClient.Builder().callTimeout(15, TimeUnit.SECONDS).build()
    private val dir: File get() = File(AppStore.context.cacheDir, "product-photos").also { it.mkdirs() }

    fun cached(url: String): ProductPhoto? = memory.get(url)

    suspend fun load(url: String): ProductPhoto? {
        memory.get(url)?.let { return it }
        if (url in failed) return null
        inFlight[url]?.let { return it.await() }
        val job = AppStore.scope.async { withContext(Dispatchers.IO) { fetch(url) } }
        inFlight[url] = job
        val img = job.await()
        inFlight.remove(url)
        if (img != null) memory.put(url, img) else failed.add(url)
        return img
    }

    private fun key(url: String) = MessageDigest.getInstance("SHA-256").digest(("v3:$url").toByteArray()).take(16).joinToString("") { "%02x".format(it) }

    private fun fetch(url: String): ProductPhoto? {
        val k = key(url)
        for ((name, lifted, dark) in listOf(Triple("cut.png", true, false), Triple("dark.png", true, true), Triple("flat.jpg", false, false))) {
            val f = File(dir, "$k-$name")
            if (f.exists()) BitmapFactory.decodeFile(f.path)?.let { return ProductPhoto(it.asImageBitmap(), lifted, dark) }
        }
        val bytes = runCatching {
            http.newCall(Request.Builder().url(url).header("Accept", "image/jpeg,image/png,image/webp,image/*;q=0.8").build()).execute().use {
                if (it.isSuccessful) it.body?.bytes() else null
            }
        }.getOrNull() ?: return null
        val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
        if (opts.outWidth < 120 || opts.outHeight < 120) return null
        var sample = 1
        while (maxOf(opts.outWidth, opts.outHeight) / (sample * 2) >= 1000) sample *= 2
        val raw = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = sample }) ?: return null
        knockOutWhite(raw)?.let { cut ->
            val dark = brightness(cut) <= 0.28
            runCatching { File(dir, "$k-${if (dark) "dark" else "cut"}.png").outputStream().use { cut.compress(Bitmap.CompressFormat.PNG, 100, it) } }
            return ProductPhoto(cut.asImageBitmap(), true, dark)
        }
        val trimmed = trimWhite(raw) ?: raw
        runCatching { File(dir, "$k-flat.jpg").outputStream().use { trimmed.compress(Bitmap.CompressFormat.JPEG, 85, it) } }
        return ProductPhoto(trimmed.asImageBitmap(), false, false)
    }

    /**
     * Lifts a product off a plain white (or near-white) studio background: every near-white pixel connected to the
     * photo's edge becomes transparent, with a soft edge, and the result is cropped to the product. Null when the photo
     * isn't on white, or nothing sensible is left (a white product on white, a scene). Same rules as the iPhone app.
     */
    private fun knockOutWhite(src: Bitmap): Bitmap? {
        val w = src.width; val h = src.height
        if (w < 60 || h < 60) return null
        val px = IntArray(w * h)
        src.getPixels(px, 0, w, 0, 0, w, h)
        fun bg(i: Int): Boolean {
            val p = px[i]
            if (((p ushr 24) and 0xff) < 16) return true
            val r = (p shr 16) and 0xff; val g = (p shr 8) and 0xff; val b = p and 0xff
            val lo = minOf(r, g, b); val hi = maxOf(r, g, b)
            return lo > 226 && hi - lo < 20
        }
        val border = ArrayList<Int>(2 * (w + h))
        for (x in 0 until w) { border.add(x); border.add((h - 1) * w + x) }
        for (y in 1 until h - 1) { border.add(y * w); border.add(y * w + w - 1) }
        val whiteEdge = border.filter { bg(it) }
        if (whiteEdge.size.toDouble() / border.size <= 0.8) return null
        val clear = BooleanArray(w * h)
        val stack = IntArray(w * h); var top = 0
        for (i in whiteEdge) if (!clear[i]) { clear[i] = true; stack[top++] = i }
        while (top > 0) {
            val i = stack[--top]; val x = i % w; val y = i / w
            if (x > 0 && !clear[i - 1] && bg(i - 1)) { clear[i - 1] = true; stack[top++] = i - 1 }
            if (x < w - 1 && !clear[i + 1] && bg(i + 1)) { clear[i + 1] = true; stack[top++] = i + 1 }
            if (y > 0 && !clear[i - w] && bg(i - w)) { clear[i - w] = true; stack[top++] = i - w }
            if (y < h - 1 && !clear[i + w] && bg(i + w)) { clear[i + w] = true; stack[top++] = i + w }
        }
        var minX = w; var minY = h; var maxX = -1; var maxY = -1; var kept = 0
        val out = IntArray(w * h)
        for (y in 0 until h) for (x in 0 until w) {
            val i = y * w + x
            if (clear[i]) { out[i] = 0; continue }
            kept++
            if (x < minX) minX = x; if (x > maxX) maxX = x; if (y < minY) minY = y; if (y > maxY) maxY = y
            val p = px[i]
            val touches = (x > 0 && clear[i - 1]) || (x < w - 1 && clear[i + 1]) || (y > 0 && clear[i - w]) || (y < h - 1 && clear[i + w])
            val lum = (((p shr 16) and 0xff) + ((p shr 8) and 0xff) + (p and 0xff)) / 3
            out[i] = if (touches && lum > 190) (maxOf(60, 255 - (lum - 190) * 3) shl 24) or (p and 0xffffff) else p or (0xff shl 24)
        }
        val share = kept.toDouble() / (w * h)
        if (share <= 0.01 || share >= 0.95 || maxX <= minX || maxY <= minY) return null
        val pad = (maxOf(maxX - minX, maxY - minY) * 0.03).toInt()
        val left = maxOf(0, minX - pad); val topY = maxOf(0, minY - pad)
        val right = minOf(w, maxX + pad + 1); val bottom = minOf(h, maxY + pad + 1)
        val full = Bitmap.createBitmap(out, w, h, Bitmap.Config.ARGB_8888)
        return Bitmap.createBitmap(full, left, topY, right - left, bottom - topY)
    }

    /** Perceived brightness (0 to 1) of the visible part of a cut-out. */
    private fun brightness(b: Bitmap): Double {
        val s = Bitmap.createScaledBitmap(b, 64, 64, true)
        val px = IntArray(64 * 64)
        s.getPixels(px, 0, 64, 0, 0, 64, 64)
        var seen = 0; var light = 0.0
        for (p in px) {
            if (((p ushr 24) and 0xff) <= 128) continue
            seen++
            light += (0.299 * ((p shr 16) and 0xff) + 0.587 * ((p shr 8) and 0xff) + 0.114 * (p and 0xff)) / 255.0
        }
        return if (seen == 0) 0.0 else light / seen
    }

    /** Crops away plain white or near-white margins so the product fills the tile. */
    private fun trimWhite(b: Bitmap): Bitmap? {
        val w = b.width; val h = b.height
        val px = IntArray(w * h)
        b.getPixels(px, 0, w, 0, 0, w, h)
        fun blank(x: Int, y: Int): Boolean {
            val p = px[y * w + x]
            val a = (p ushr 24) and 0xff
            if (a < 16) return true
            return ((p shr 16) and 0xff) > 242 && ((p shr 8) and 0xff) > 242 && (p and 0xff) > 242
        }
        var minX = w; var minY = h; var maxX = -1; var maxY = -1
        var y = 0
        while (y < h) { var x = 0; while (x < w) { if (!blank(x, y)) { if (x < minX) minX = x; if (x > maxX) maxX = x; if (y < minY) minY = y; if (y > maxY) maxY = y }; x += 2 }; y += 2 }
        if (maxX <= minX || maxY <= minY) return null
        val pad = (maxOf(maxX - minX, maxY - minY) * 0.04).toInt()
        val left = maxOf(0, minX - pad); val top = maxOf(0, minY - pad)
        val right = minOf(w, maxX + pad); val bottom = minOf(h, maxY + pad)
        if (right - left >= w * 0.98 && bottom - top >= h * 0.98) return null
        return Bitmap.createBitmap(b, left, top, right - left, bottom - top)
    }
}

@Composable
fun rememberProductPhoto(item: Item): ProductPhoto? {
    val url = item.imageURL?.takeIf { it.startsWith("https://") } ?: return null
    var img by remember(url) { mutableStateOf(ProductPhotos.cached(url)) }
    LaunchedEffect(url) { if (img == null) img = ProductPhotos.load(url) }
    return img
}

private fun brandInitials(brand: String, n: Int) = brand.split(" ").mapNotNull { it.firstOrNull()?.toString() }.take(n).joinToString("").uppercase()

/** Product photo on the app's dark tile (cut out of its white background when it can be), or the maker's initials on a gradient tile. */
@Composable
fun Plate(item: Item, label: String, height: Dp = 120.dp, live: Boolean = false, lead: Boolean = false, modifier: Modifier = Modifier) {
    val photo = rememberProductPhoto(item)
    // A thumbnail (rows, the Trending line): the photo fills the tile, with no brand, store or initials over it.
    val compact = height < 90.dp
    val radius = if (compact) 10.dp else if (lead) 22.dp else 18.dp
    val shape = RoundedCornerShape(radius)
    Box(modifier.fillMaxWidth().height(height).clip(shape).then(
        when {
            photo != null -> Modifier.background(T.panel).background(Brush.radialGradient(
                if (photo.dark) listOf(Color.White.copy(alpha = 0.30f), T.cyan.copy(alpha = 0.22f), Color.Transparent)
                else listOf(T.cyan.copy(alpha = 0.22f), Color.Transparent))).border(1.dp, T.line, shape)
            lead -> Modifier.background(T.gradient)
            else -> Modifier.background(T.glass).background(Brush.linearGradient(listOf(T.blue.copy(alpha = 0.4f), Color.Transparent, T.green.copy(alpha = 0.28f))))
        })) {
        AnimatedContent(photo, transitionSpec = { fadeIn() togetherWith fadeOut() }, label = "plate") { p ->
            if (p != null) Box(Modifier.fillMaxSize().then(if (compact) Modifier.padding(3.dp)
                else Modifier.padding(start = if (p.lifted) 18.dp else 10.dp, end = if (p.lifted) 18.dp else 10.dp, top = 50.dp, bottom = 24.dp)),
                contentAlignment = Alignment.Center) {
                Image(p.image, item.title, contentScale = ContentScale.Fit,
                    modifier = if (p.lifted || compact) Modifier.fillMaxSize() else Modifier.clip(RoundedCornerShape(12.dp)))
            }
        }
        // A thumbnail still waiting on (or without) its photo shows the brand's initials, never an empty tile.
        if (compact && photo == null) Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            Txt(brandInitials(item.brand, 3), size = 18.sp, weight = FontWeight.Black, color = T.muted, tracking = (-1).sp, maxLines = 1)
        }
        if (!compact) Column(Modifier.fillMaxSize().padding(12.dp)) {
            BrandTag(label, live = live)
            Spacer(Modifier.weight(1f))
            if (photo == null) Txt(brandInitials(item.brand, 3), size = if (lead) 84.sp else 40.sp, weight = FontWeight.Black,
                color = if (lead) T.accentInk else T.ink, tracking = (-2).sp, maxLines = 1)
            // The store only: model codes ("NBU990TK4") read like debug text.
            Txt(item.source, size = 10.sp, mono = true, maxLines = 1,
                color = if (photo != null) T.muted else if (lead) T.accentInk.copy(alpha = 0.7f) else T.muted)
        }
    }
}

/**
 * The brand on a product card: the name in the system font, semibold (same as product titles). The whole name always
 * shows (up to two lines). White on a dark glass capsule (plain white text vanished on white product photos).
 * Live drops get a solid hot badge.
 */
@Composable
fun BrandTag(text: String, live: Boolean = false) {
    val style = TextStyle(fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
    Box(Modifier.clip(RoundedCornerShape(50)).background(if (live) T.hot else Color.Black.copy(alpha = 0.45f))
        .padding(horizontal = 9.dp, vertical = 4.dp)) {
        Text(text, style = style, color = Color.White, maxLines = 2, overflow = TextOverflow.Ellipsis)
    }
}

/** A product photo (or brand letters) in a small rounded square. */
@Composable
fun ProductThumb(item: Item, size: Dp = 76.dp) {
    val photo = rememberProductPhoto(item)
    val shape = RoundedCornerShape(14.dp)
    Box(Modifier.size(size).clip(shape).background(if (photo != null) T.panel else T.glass).border(1.dp, T.line, shape), contentAlignment = Alignment.Center) {
        if (photo != null) {
            if (photo.dark) Box(Modifier.fillMaxSize().background(Brush.radialGradient(listOf(Color.White.copy(alpha = 0.28f), Color.Transparent))))
            Image(photo.image, null, contentScale = ContentScale.Fit,
                modifier = Modifier.padding(if (photo.lifted) 8.dp else 4.dp).then(if (photo.lifted) Modifier.fillMaxSize() else Modifier.clip(RoundedCornerShape(6.dp))))
        }
        else {
            Box(Modifier.fillMaxSize().background(Brush.radialGradient(listOf(T.blue.copy(alpha = 0.35f), Color.Transparent))))
            if (item.isProduct) Txt(brandInitials(item.brand, 2), size = (size.value * 0.3f).sp, weight = FontWeight.Black)
            else androidx.compose.material3.Icon(if (item.isIntel) Icons.Filled.Newspaper
                else Icons.AutoMirrored.Filled.ListAlt, null, tint = T.cyan, modifier = Modifier.size(size * 0.36f))
        }
    }
}

/** A local picture (taste photo or icon photo) filling its box. */
@Composable
fun BitmapImage(bitmap: Bitmap, modifier: Modifier = Modifier, crop: Boolean = true) {
    Image(remember(bitmap) { bitmap.asImageBitmap() }, null, modifier = modifier, contentScale = if (crop) ContentScale.Crop else ContentScale.Fit)
}

/** The Activity behind a Compose context. Inside sheets and dialogs the context is a wrapper around it, so a plain
 *  `context as Activity` crashes (Google Play's purchase sheet and Google sign-in both need the real Activity). */
tailrec fun android.content.Context.findActivity(): android.app.Activity? = when (this) {
    is android.app.Activity -> this
    is android.content.ContextWrapper -> baseContext.findActivity()
    else -> null
}
