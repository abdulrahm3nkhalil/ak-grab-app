package com.ak.grab.ui.downloadcard

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.util.AttributeSet
import android.view.View
import androidx.core.content.ContextCompat
import com.ak.grab.R
import kotlin.math.abs
import kotlin.math.min
import kotlin.random.Random

/**
 * The little scene under the link while the panel is working: things fall, the AK mark catches them.
 *
 * It is a readout, not a decoration. The fall gets quicker as the quality list fills - the sheet hands
 * it the rate - and it stops and disappears the moment the rows are in, so the animation cannot outlive
 * the work it is reporting. It only starts after a wait worth watching: a fast load never shows it at
 * all, so the flourish cannot become noise on a link that answers in a moment.
 *
 * A tap makes the mark jump and catch whatever is in the air. It draws on its own thread-free
 * invalidate loop and touches nothing else, so it cannot add latency to the fetch: the work runs in
 * the engine, and this only draws what the sheet tells it.
 */
class AkGrabLoader @JvmOverloads constructor(
    context: Context,
    attrs: AttributeSet? = null,
    defStyle: Int = 0
) : View(context, attrs, defStyle) {

    private class Drop(var x: Float, var y: Float, var speed: Float, var caught: Boolean = false)

    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
    private val yellow = ContextCompat.getColor(context, R.color.ak_yellow)
    private val ink = ContextCompat.getColor(context, R.color.ak_ink)
    private val dim = ContextCompat.getColor(context, R.color.ak_dim)
    private val random = Random(System.nanoTime())

    private val drops = mutableListOf<Drop>()
    private var started = false
    private var lastFrame = 0L
    private var rate = 0.2f
    private var caught = 0
    private var jump = 0f
    private var flash = 0f
    private var spawnWait = 0f

    private val frame = object : Runnable {
        override fun run() {
            if (!started || visibility != VISIBLE) return
            step()
            invalidate()
            postOnAnimation(this)
        }
    }

    /** 0 to 1: how fast things fall and how often they come. The sheet sets it from the row count. */
    fun setRate(value: Float) {
        rate = value.coerceIn(0.05f, 1f)
    }

    fun start() {
        if (started) return
        started = true
        lastFrame = System.nanoTime()
        postOnAnimation(frame)
    }

    fun stop() {
        started = false
        removeCallbacks(frame)
        drops.clear()
        jump = 0f
        flash = 0f
    }

    override fun onDetachedFromWindow() {
        stop()
        super.onDetachedFromWindow()
    }

    override fun onTouchEvent(event: android.view.MotionEvent): Boolean {
        if (event.actionMasked == android.view.MotionEvent.ACTION_DOWN) {
            // the jump, and whatever is in the air within reach comes down with it
            jump = 1f
            flash = 1f
            val cx = width / 2f
            val reach = width * 0.42f
            drops.filter { !it.caught && abs(it.x - cx) <= reach && it.y < height * 0.8f }
                .forEach { it.caught = true; caught++ }
            invalidate()
            performClick()
            return true
        }
        return super.onTouchEvent(event)
    }

    override fun performClick(): Boolean {
        super.performClick()
        return true
    }

    private fun step() {
        val now = System.nanoTime()
        val dt = ((now - lastFrame) / 1_000_000_000f).coerceIn(0f, 0.05f)
        lastFrame = now
        if (height == 0 || width == 0) return

        jump = (jump - dt * 3.2f).coerceAtLeast(0f)
        flash = (flash - dt * 3f).coerceAtLeast(0f)

        // the faster the rate, the shorter the wait between drops
        spawnWait -= dt * (0.6f + 2.6f * rate)
        if (spawnWait <= 0f) {
            spawnWait = 1f
            if (drops.count { !it.caught } < 6) {
                drops.add(Drop(x = random.nextFloat() * width, y = 0f, speed = 0.35f + 1.5f * rate))
            }
        }

        val catchLine = height - 10f * resources.displayMetrics.density
        val cx = width / 2f
        val reach = width * 0.16f
        for (d in drops) {
            if (d.caught) continue
            d.y += d.speed * height * dt * 1.6f
            if (d.y >= catchLine) {
                if (abs(d.x - cx) <= reach) {
                    d.caught = true
                    caught++
                    flash = 1f
                } else {
                    d.caught = true
                }
            }
        }
        drops.removeAll { it.caught && it.y > height }
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val d = resources.displayMetrics.density
        val pixel = 3f * d

        // the strip's own dark plate, so the scene reads as a little screen
        paint.color = ContextCompat.getColor(context, R.color.ak_panel2)
        canvas.drawRoundRect(0f, 0f, width.toFloat(), height.toFloat(), 8f * d, 8f * d, paint)

        // the drops: pixel squares, the near ones brighter
        for (drop in drops) {
            if (drop.caught) continue
            paint.color = if (drop.y > height * 0.6f) yellow else dim
            canvas.drawRect(drop.x, drop.y, drop.x + pixel, drop.y + pixel, paint)
        }

        // the mark: a small pixel block that lifts on a tap and flashes when it catches something
        val cx = width / 2f
        val baseY = height - 7f * d - jump * 14f * d
        paint.color = if (flash > 0.05f) ink else yellow
        val half = 5f * d
        canvas.drawRect(cx - half, baseY - half, cx + half, baseY + half, paint)
        paint.color = ContextCompat.getColor(context, R.color.ak_bg)
        canvas.drawRect(cx - half * 0.4f, baseY - half * 0.4f, cx + half * 0.4f, baseY + half * 0.4f, paint)

        // the count, in the corner, so the scene says it is doing something even when nothing falls
        paint.color = dim
        canvas.drawRect(6f * d, height - 6f * d, 6f * d + min(caught, 12) * pixel, height - 3f * d, paint)
    }
}
