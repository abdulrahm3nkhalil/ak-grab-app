package com.ak.grab.ui.welcome

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.util.AttributeSet
import android.view.View
import com.ak.grab.R
import com.ak.grab.util.AkMotion

/**
 * The welcome pages' position, as the render draws it: one pill for the page you are on and a dot
 * for each of the others.
 *
 * A linear bar said "progress"; a welcome flow is not progress, it is a set of pages, and the render
 * draws it that way. The pill moves in AkMotion.TAB, which is the same motion the tab indicator uses
 * for the same idea.
 */
class AkDots @JvmOverloads constructor(
    context: Context,
    attrs: AttributeSet? = null,
    defStyleAttr: Int = 0
) : View(context, attrs, defStyleAttr) {

    private val density = resources.displayMetrics.density
    private val dot = 6f * density
    private val pill = 18f * density
    private val gap = 8f * density
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val rect = RectF()

    private var count = 1
    private var page = 0
    private var pillCentre = 0f
    private var pillTarget = 0f

    private val idle = context.getColor(R.color.ak_line)
    private val active = context.getColor(R.color.ak_yellow)

    fun setPages(count: Int, page: Int) {
        val first = this.count != count
        this.count = count.coerceAtLeast(1)
        this.page = page.coerceIn(0, this.count - 1)
        pillTarget = centreOf(this.page)
        if (first || pillCentre == 0f) {
            pillCentre = pillTarget
        } else {
            animate().cancel()
            valueAnimator(pillCentre, pillTarget)
        }
        requestLayout()
        invalidate()
    }

    private fun valueAnimator(from: Float, to: Float) {
        val start = System.currentTimeMillis()
        post(object : Runnable {
            override fun run() {
                val t = ((System.currentTimeMillis() - start).toFloat() / AkMotion.TAB).coerceIn(0f, 1f)
                pillCentre = from + (to - from) * AkMotion.HARD.getInterpolation(t)
                invalidate()
                if (t < 1f) post(this)
            }
        })
    }

    private fun centreOf(index: Int): Float {
        var x = 0f
        for (i in 0 until count) {
            val w = if (i == page) pill else dot
            if (i == index) return x + w / 2f
            x += w + gap
        }
        return 0f
    }

    private fun totalWidth(): Float {
        var w = 0f
        for (i in 0 until count) {
            w += if (i == page) pill else dot
            if (i < count - 1) w += gap
        }
        return w
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        setMeasuredDimension(totalWidth().toInt() + paddingLeft + paddingRight, (pill + paddingTop + paddingBottom).toInt())
    }

    override fun onDraw(canvas: Canvas) {
        var x = paddingLeft.toFloat()
        for (i in 0 until count) {
            val isActive = i == page
            val w = if (isActive) pill else dot
            val h = if (isActive) dot else dot
            val top = (height - h) / 2f
            // the moving pill is drawn at its animated centre; the rest are still
            val left = if (isActive) pillCentre - w / 2f else x
            paint.color = if (isActive) active else idle
            rect.set(left, top, left + w, top + h)
            canvas.drawRoundRect(rect, h / 2f, h / 2f, paint)
            x += w + gap
        }
    }
}
