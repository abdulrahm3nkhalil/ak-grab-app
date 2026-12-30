package com.ak.grab.util

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.util.LruCache
import androidx.core.content.ContextCompat
import com.ak.grab.R

/**
 * The notification card's ring: the AK mark on a dark plate, inside a ring that carries the real
 * percentage.
 *
 * The card is a RemoteViews, so nothing on it can animate itself: there is no view of ours running
 * a thread to tick. The ring is therefore drawn from the number the worker reported, one bitmap per
 * update, and the percentage on the right is drawn from that same number, so the arc and the
 * number can never disagree. Preparing has no number yet, so it shows a fixed slice of the ring and
 * three dots; done closes the ring and puts a check on it.
 *
 * Geometry, measured off the design renders at 2px per dp:
 *   ring outer 44dp, stroke 4dp; done 46dp outer, stroke 7dp
 *   plate 22dp square, corner 7dp, filled with the app background
 *   mark 18 x 13dp, the shipped AK lettering
 *   check badge 14.5dp across, centred 23.3dp from the ring's centre on the 45 degree line
 */
object NotificationCardArt {

    private const val BOX_DP = 48f
    private const val RING_RADIUS_DP = 20f
    private const val STROKE_DP = 4f
    private const val DONE_RADIUS_DP = 19.5f
    private const val DONE_STROKE_DP = 7f
    private const val PLATE_DP = 24f
    private const val PLATE_CORNER_DP = 7f
    private const val MARK_W_DP = 22f
    private const val MARK_H_DP = 13.75f
    private const val BADGE_RADIUS_DP = 7.25f
    private const val BADGE_DISTANCE_DP = 23.3f
    private const val BADGE_SEPARATION_DP = 1.5f
    private const val CHECK_STROKE_DP = 2f

    /** The render's preparing state shows this much of the ring; there is no percentage to show. */
    private const val PREPARING_SWEEP_DEGREES = 100f

    private const val TRACK_COLOUR = 0xFF2C3557.toInt()

    private val cache = LruCache<String, Bitmap>(24)

    fun preparing(context: Context): Bitmap = draw(context, Ring.Preparing, 0)

    /**
     * The ring at a real percentage - except at 100, where it is the finished ring: the arc closed and
     * the check drawn on it, once. A download's last progress frame therefore already says finished,
     * so the card reads as done whether somebody catches the step before the finished notification or
     * only ever sees the finished one.
     */
    fun progress(context: Context, percent: Int): Bitmap =
        draw(context, if (percent >= 100) Ring.Done else Ring.Progress, percent)

    fun done(context: Context): Bitmap = draw(context, Ring.Done, 100)

    private enum class Ring { Preparing, Progress, Done }

    private fun draw(context: Context, ring: Ring, percent: Int): Bitmap {
        val clamped = percent.coerceIn(0, 100)
        val key = "${ring.name}:$clamped"
        cache.get(key)?.let { return it }

        val density = context.resources.displayMetrics.density
        val size = Math.round(BOX_DP * density)
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val cx = size / 2f
        val cy = size / 2f
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        val yellow = ContextCompat.getColor(context, R.color.ak_yellow)

        // the mark sits on the app's own background, not on the card's fill: the plate is what
        // the render shows behind the lettering, and it is what keeps the mark readable
        paint.style = Paint.Style.FILL
        paint.color = ContextCompat.getColor(context, R.color.ak_bg)
        val halfPlate = PLATE_DP * density / 2f
        val corner = PLATE_CORNER_DP * density
        canvas.drawRoundRect(
            RectF(cx - halfPlate, cy - halfPlate, cx + halfPlate, cy + halfPlate),
            corner, corner, paint
        )

        val done = ring == Ring.Done
        val radius = (if (done) DONE_RADIUS_DP else RING_RADIUS_DP) * density
        paint.style = Paint.Style.STROKE
        paint.strokeCap = Paint.Cap.BUTT
        paint.strokeWidth = (if (done) DONE_STROKE_DP else STROKE_DP) * density
        paint.color = TRACK_COLOUR
        canvas.drawCircle(cx, cy, radius, paint)

        val sweep = when (ring) {
            Ring.Preparing -> PREPARING_SWEEP_DEGREES
            Ring.Progress -> clamped * 3.6f
            Ring.Done -> 360f
        }
        paint.color = yellow
        val arc = RectF(cx - radius, cy - radius, cx + radius, cy + radius)
        // the arc stops at the badge instead of running under it: the badge is 7.25dp on a ring
        // whose outer edge is at 23dp inside a 48dp box, so it cannot sit outside the ring, and an
        // arc that ends where the badge is reads as the arc's own end rather than a blob on it
        if (done) {
            canvas.drawArc(arc, 65f, 320f, false, paint)
        } else {
            canvas.drawArc(arc, -90f, sweep, false, paint)
        }

        val halfMarkW = MARK_W_DP * density / 2f
        val halfMarkH = MARK_H_DP * density / 2f
        ContextCompat.getDrawable(context, R.drawable.ak_mark_coarse)?.let { mark ->
            mark.setBounds(
                (cx - halfMarkW).toInt(), (cy - halfMarkH).toInt(),
                (cx + halfMarkW).toInt(), (cy + halfMarkH).toInt()
            )
            mark.draw(canvas)
        }

        if (done) {
            // on the 45 degree line, so the check reads as sitting on the ring's end
            val offset = BADGE_DISTANCE_DP * density / 1.41421356f
            val bx = cx + offset
            val by = cy + offset
            // the badge and the progress ring are the same yellow, and where they touch they read
            // as one blob: a ring of the card's own fill, a little wider than the badge, cuts them
            // apart without changing either shape
            paint.style = Paint.Style.FILL
            paint.color = ContextCompat.getColor(context, R.color.ak_card)
            canvas.drawCircle(bx, by, (BADGE_RADIUS_DP + BADGE_SEPARATION_DP) * density, paint)
            paint.color = yellow
            canvas.drawCircle(bx, by, BADGE_RADIUS_DP * density, paint)

            paint.style = Paint.Style.STROKE
            paint.strokeCap = Paint.Cap.ROUND
            paint.strokeJoin = Paint.Join.ROUND
            paint.strokeWidth = CHECK_STROKE_DP * density
            paint.color = ContextCompat.getColor(context, R.color.ak_bg)
            val check = Path().apply {
                moveTo(bx - 3.2f * density, by)
                lineTo(bx - 0.8f * density, by + 2.4f * density)
                lineTo(bx + 3.4f * density, by - 2.6f * density)
            }
            canvas.drawPath(check, paint)
        }

        cache.put(key, bitmap)
        return bitmap
    }
}
