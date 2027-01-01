package com.ak.grab.ui.downloadcard

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.util.AttributeSet
import android.view.View
import androidx.core.content.ContextCompat
import com.ak.grab.R

/**
 * The loading ring around the AK mark: eight pixel dashes in the app's yellow, turned in steps
 * rather than smoothly, so it reads as a sprite and not as a Material spinner.
 *
 * It draws outside its own bounds on purpose (the parent allows clipping off), so the mark keeps
 * its size and position and the handle row does not reflow when the ring appears.
 */
class AkSpinRing @JvmOverloads constructor(
    context: Context,
    attrs: AttributeSet? = null
) : View(context, attrs) {

    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = ContextCompat.getColor(context, R.color.ak_yellow)
        style = Paint.Style.FILL
    }

    private var step = 0
    private var running = false

    /** 0 when nothing has been tapped, up to 1 after a few: a faster turn and a brighter head. */
    private var boost = 0f

    /** Eight steps per turn, one every 90ms: a full turn in 720ms, each step held flat. */
    private val steps = 8
    private val stepMillis = 90L

    /** The step interval right now: 90ms plain, down to about 30ms when the ring has been tapped. */
    private val stepMillisNow: Long
        get() = (stepMillis * (1f - 0.66f * boost)).toLong().coerceAtLeast(30L)

    private val tick = object : Runnable {
        override fun run() {
            if (!running) return
            step = (step + 1) % steps
            // the tap's effect fades over the next few steps, so the ring comes back to its own
            // pace on its own and a single tap is a moment rather than a mode
            boost = (boost - 0.08f).coerceAtLeast(0f)
            invalidate()
            postDelayed(this, stepMillisNow)
        }
    }

    /**
     * A tap on the ring while it is working: the next steps are quicker and the head is brighter,
     * decaying back to the plain ring over about a second. Only reachable while the ring is on
     * screen, so a fast load never sees it.
     */
    fun nudge() {
        boost = (boost + 0.34f).coerceAtMost(1f)
        if (!running) return
        // re-post at the new interval instead of waiting out the old one
        removeCallbacks(tick)
        postDelayed(tick, stepMillisNow)
        invalidate()
    }

    fun setSpinning(spinning: Boolean) {
        if (spinning == running) return
        running = spinning
        removeCallbacks(tick)
        if (spinning) {
            post(tick)
        } else {
            step = 0
            invalidate()
        }
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val cx = width / 2f
        val cy = height / 2f
        val dash = width / 8f
        // dashes sit inside the view's own bounds, not on them: a dash centred on the edge is
        // clipped to a sliver by the view's canvas, which is why the ring looked like nothing
        val radius = width / 2f - dash / 2f
        // Eight dashes evenly spaced and turned by one dash each step is the same picture every
        // step: a ring that spins and looks still. The dashes stay put and the brightness travels
        // around them, a head and a fading tail, so each step is a different picture and the turn
        // reads as a turn while staying stepped rather than smooth.
        for (i in 0 until steps) {
            val trail = (i - step + steps) % steps
            val fade = 1f - trail.toFloat() / steps
            // a tapped ring is brighter at the head as well as quicker
            val glow = 1f + 0.5f * boost
            paint.alpha = (255 * (0.18f + 0.82f * fade * fade * glow)).toInt().coerceIn(0, 255)
            val angle = Math.toRadians((i * (360f / steps)).toDouble())
            val x = cx + (radius * Math.cos(angle)).toFloat()
            val y = cy + (radius * Math.sin(angle)).toFloat()
            canvas.drawRect(x - dash / 2f, y - dash / 2f, x + dash / 2f, y + dash / 2f, paint)
        }
        paint.alpha = 255
    }
}
