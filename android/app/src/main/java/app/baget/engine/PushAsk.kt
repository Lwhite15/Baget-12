package app.baget.engine

import android.content.Context

/** When to offer texts again after setup: the first liked find, then once more at the 5th if they said "Not now".
 *  (Setup still asks first; this is the better-timed second chance.) */
object PushAsk {
    fun like(context: Context, pushOn: Boolean): Boolean {
        val p = context.getSharedPreferences("baget.pushAsk", 0)
        val likes = p.getInt("likes", 0) + 1
        val shown = p.getInt("shown", 0)
        p.edit().putInt("likes", likes).apply()
        if (pushOn || !((shown == 0 && likes >= 1) || (shown == 1 && likes >= 5))) return false
        p.edit().putInt("shown", shown + 1).apply()
        return true
    }
}
