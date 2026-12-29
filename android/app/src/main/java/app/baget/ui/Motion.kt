package app.baget.ui

import android.provider.Settings
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.*
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import app.baget.engine.*
import app.baget.model.*
import kotlin.math.PI
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlinx.coroutines.launch

// Baget's four moving moments, the same as on iPhone: edges that glow while scouts hunt, a liked find that flies to Finds,
// numbers that roll, and a spinner that closes into a checkmark. They hold still when the phone's animations are off.

/** Animations are off in the phone's settings (Remove animations). Read again whenever `key` changes. */
@Composable
fun holdStill(key: Any? = null): Boolean {
    val c = LocalContext.current
    return remember(key) { Settings.Global.getFloat(c.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f }
}

/** The screen's edges glow while scouts are out hunting. */
@Composable
fun EdgeGlow(on: Boolean) {
    val still = holdStill(on)
    AnimatedVisibility(on, enter = fadeIn(tween(900)), exit = fadeOut(tween(900))) {
        val time = if (still) remember { mutableFloatStateOf(0f) }
            else rememberInfiniteTransition(label = "glow").animateFloat(0f, 1f, infiniteRepeatable(tween(6000, easing = LinearEasing)), label = "t")
        Canvas(Modifier.fillMaxSize()) {
            val t = time.value
            val a = (t * 2 * PI).toFloat()
            // A sweep can't be turned, so its stops slide around instead.
            val hues = listOf(T.cyan, T.blue, Color(0.17f, 0.235f, 0.96f), T.blue)
            val stops = Array(17) { i ->
                val p = ((i / 16f + t) % 1f) * hues.size
                val k = p.toInt() % hues.size
                i / 16f to lerp(hues[k], hues[(k + 1) % hues.size], p - p.toInt())
            }
            val sweep = Brush.sweepGradient(*stops)
            val breathe = 0.72f + 0.28f * sin(a * 2)
            // Soft light without a blur (older phones have none): wide rings that overlap, fainter toward the middle.
            // They start past the edge, so square corners are lit too.
            val steps = 24
            for (i in -8 until steps) {
                val inset = i * 1.5.dp.toPx()
                val fade = 1f - i.coerceAtLeast(0) / steps.toFloat()
                drawRoundRect(sweep, Offset(inset, inset), Size(size.width - inset * 2, size.height - inset * 2),
                    CornerRadius((44.dp.toPx() - inset).coerceAtLeast(6.dp.toPx())), alpha = fade * fade * 0.2f * breathe, style = Stroke(7.5.dp.toPx()))
            }
        }
    }
}

/** Spins while a scout searches; when its finds land the ring closes, fills and draws its own checkmark. */
@Composable
fun HuntRing(done: Boolean, size: Dp = 22.dp) {
    val still = holdStill(done)
    val close = remember { Animatable(if (done) 1f else 0f) }
    val fill = remember { Animatable(if (done) 1f else 0f) }
    val tick = remember { Animatable(if (done) 1f else 0f) }
    val spin = remember { Animatable(-90f) }
    LaunchedEffect(done) {
        if (!done) { close.snapTo(0f); fill.snapTo(0f); tick.snapTo(0f); if (!still) while (true) spin.animateTo(spin.value + 360f, tween(900, easing = LinearEasing)) }
        else if (close.value < 1f) {
            close.animateTo(1f, tween(450, easing = FastOutSlowInEasing))
            launch { fill.animateTo(1f, spring(dampingRatio = 0.6f, stiffness = 500f)) }
            tick.animateTo(1f, tween(240, delayMillis = 170))
        }
    }
    Canvas(Modifier.size(size).clearAndSetSemantics { contentDescription = if (done) "Found something" else "Searching" }) {
        val w = 2.2.dp.toPx()
        val s = this.size.width
        drawArc(lerp(T.cyan, T.green, close.value), spin.value, 94f + 266f * close.value, false, Offset(w / 2, w / 2), Size(s - w, s - w), style = Stroke(w, cap = StrokeCap.Round))
        if (fill.value > 0f) drawCircle(T.green, s / 2 * fill.value)
        if (tick.value > 0f) {
            val p1 = Offset(s * 0.30f, s * 0.52f); val p2 = Offset(s * 0.44f, s * 0.66f); val p3 = Offset(s * 0.71f, s * 0.37f)
            val a = (tick.value / 0.35f).coerceAtMost(1f); val b = ((tick.value - 0.35f) / 0.65f).coerceIn(0f, 1f)
            val path = Path().apply {
                moveTo(p1.x, p1.y); lineTo(p1.x + (p2.x - p1.x) * a, p1.y + (p2.y - p1.y) * a)
                if (b > 0f) lineTo(p2.x + (p3.x - p2.x) * b, p2.y + (p3.y - p2.y) * b)
            }
            drawPath(path, T.accentInk, style = Stroke(2.4.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
        }
    }
}

/** Short text whose digits roll to their new value instead of jumping. */
@Composable
fun RollingText(text: String, size: TextUnit, color: Color = T.ink, weight: FontWeight = FontWeight.Normal, modifier: Modifier = Modifier) {
    val value = text.takeWhile { it.isDigit() }.toIntOrNull() ?: 0
    // Up when it grows, down when it shrinks.
    val last = remember { intArrayOf(value, 1) }
    if (value != last[0]) { last[1] = if (value > last[0]) 1 else -1; last[0] = value }
    val dir = last[1]
    val parts = remember(text) { Regex("\\d|\\D+").findAll(text).map { it.value }.toList() }
    Row(modifier.clearAndSetSemantics { contentDescription = text }) {
        parts.forEachIndexed { i, p ->
            if (p[0].isDigit()) AnimatedContent(p, Modifier.clipToBounds(), label = "digit$i", transitionSpec = {
                (slideInVertically(tween(380)) { it * dir } + fadeIn(tween(380))) togetherWith (slideOutVertically(tween(380)) { -it * dir } + fadeOut(tween(250)))
            }) { Txt(it, size = size, color = color, weight = weight, maxLines = 1) }
            else Txt(p, size = size, color = color, weight = weight, maxLines = 1)
        }
    }
}

/** What's in the air, where the last touch was, and where the Finds tab is. `go` from any heart. */
object FindFlight {
    class Trip(val item: Item, val from: Offset)
    val trips = mutableStateListOf<Trip>()
    var touch: Offset? = null
    var tab by mutableStateOf<Offset?>(null)
    fun go(item: Item) {
        val from = touch ?: return
        if (tab != null && trips.size < 4) trips.add(Trip(item, from))
    }
}

/** Notes where a finger was, without ever taking the touch. */
fun Modifier.watchTouches(): Modifier = pointerInput(Unit) {
    awaitPointerEventScope { while (true) awaitPointerEvent(PointerEventPass.Initial).changes.firstOrNull()?.let { FindFlight.touch = it.position } }
}

@Composable
fun FlightLayer() {
    val tab = FindFlight.tab ?: return
    for (trip in FindFlight.trips.toList()) key(trip) {
        val still = holdStill()
        val t = remember { Animatable(0f) }
        val ring = remember { Animatable(0f) }
        LaunchedEffect(Unit) {
            if (!still) { t.animateTo(1f, tween(620, easing = CubicBezierEasing(0.45f, 0.05f, 0.55f, 0.95f))); ring.animateTo(1f, tween(350)) }
            FindFlight.trips.remove(trip)
        }
        val half = with(LocalDensity.current) { 32.dp.toPx() }
        val lift = with(LocalDensity.current) { 130.dp.toPx() }
        // Along a curve that rises first, shrinking on the way, like something tossed into a bag.
        Box(Modifier.offset {
            val p = t.value; val q = 1 - p
            val cx = (trip.from.x + tab.x) / 2; val cy = min(trip.from.y, tab.y) - lift
            IntOffset((q * q * trip.from.x + 2 * q * p * cx + p * p * tab.x - half).roundToInt(), (q * q * trip.from.y + 2 * q * p * cy + p * p * tab.y - half).roundToInt())
        }.graphicsLayer {
            val p = t.value
            scaleX = 1 - 0.72f * p; scaleY = scaleX; rotationZ = -14 * p; alpha = if (p > 0.93f) (1 - p) / 0.07f else 1f
        }.clearAndSetSemantics {}) {
            ProductThumb(trip.item, 64.dp)
            Box(Modifier.size(64.dp).border(2.dp, T.cyan, RoundedCornerShape(14.dp)))
        }
        if (ring.value > 0f) Box(Modifier.offset { IntOffset((tab.x - half).roundToInt(), (tab.y - half).roundToInt()) }
            .graphicsLayer { scaleX = 0.4f + 0.6f * ring.value; scaleY = scaleX; alpha = 0.9f * (1 - ring.value) }.size(64.dp).border(3.dp, T.cyan, CircleShape))
    }
}
