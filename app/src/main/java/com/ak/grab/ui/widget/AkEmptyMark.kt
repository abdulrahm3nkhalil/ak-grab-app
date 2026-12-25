package com.ak.grab.ui.widget

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.util.AttributeSet
import android.util.Log
import android.view.View
import androidx.core.content.ContextCompat
import com.ak.grab.R
import com.ak.grab.util.AkMotion

/**
 * The AK mark, standing still, with one block of light walking through it.
 *
 * This is the app's one continuous animation ([AkMotion.EMPTY_LOOP]) and the rule that comes with
 * it: it runs only while the mark is on screen. An empty library is a place a person sits and looks
 * at, so something has to say the app is alive; a looping animation on a screen nobody is looking at
 * is a battery leak with a design story.
 *
 * The walk is a single block travelling the mark's inked cells once per loop, drawn in the accent
 * colour over the mark's dim ink. Nothing fades, nothing scales, nothing bounces: the block lands on
 * one cell, then the next, which is the same step the rest of the app moves in.
 */
class AkEmptyMark @JvmOverloads constructor(
    context: Context,
    attrs: AttributeSet? = null,
    defStyleAttr: Int = 0
) : View(context, attrs, defStyleAttr) {

    private companion object {
        const val TAG = "AKEMPTY"
    }

    private val markPaint = Paint().apply {
        isAntiAlias = false
        color = ContextCompat.getColor(context, R.color.ak_dim)
    }
    private val walkPaint = Paint().apply {
        isAntiAlias = false
        color = ContextCompat.getColor(context, R.color.ak_yellow)
    }

    private val grid: Array<BooleanArray> by lazy { AkMarkGrid.inked(context) }

    /** The inked cells in reading order: the walk visits these and nothing else. */
    private val path: IntArray by lazy {
        val indices = ArrayList<Int>()
        for (row in 0 until AkMarkGrid.ROWS) {
            for (column in 0 until AkMarkGrid.COLUMNS) {
                if (grid[row][column]) indices.add(row * AkMarkGrid.COLUMNS + column)
            }
        }
        indices.toIntArray()
    }

    private var running = false
    private var startedAt = 0L

    init {
        // Decorative: a screen reader has the empty-state text to read, not a pixel mark.
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        start()
    }

    override fun onDetachedFromWindow() {
        stop()
        super.onDetachedFromWindow()
    }

    override fun onWindowVisibilityChanged(visibility: Int) {
        super.onWindowVisibilityChanged(visibility)
        if (visibility == VISIBLE) start() else stop()
    }

    override fun onVisibilityChanged(changedView: View, visibility: Int) {
        super.onVisibilityChanged(changedView, visibility)
        if (visibility == VISIBLE) start() else stop()
    }

    /** Start the loop only if the mark is attached and actually on screen. */
    private fun start() {
        if (running) return
        if (!isAttachedToWindow) return
        if (visibility != VISIBLE) return
        if (windowVisibility != VISIBLE) return
        running = true
        startedAt = System.currentTimeMillis()
        // The one line that says whether the loop is running, because "it looks animated" is not
        // something a test can read and this is.
        Log.d(TAG, "on")
        invalidate()
    }

    private fun stop() {
        if (!running) return
        running = false
        Log.d(TAG, "off")
        invalidate()
    }

    override fun onDraw(canvas: Canvas) {
        val blockWidth = width.toFloat() / AkMarkGrid.COLUMNS
        val blockHeight = height.toFloat() / AkMarkGrid.ROWS
        for (row in 0 until AkMarkGrid.ROWS) {
            for (column in 0 until AkMarkGrid.COLUMNS) {
                if (!grid[row][column]) continue
                canvas.drawRect(
                    column * blockWidth,
                    row * blockHeight,
                    (column + 1) * blockWidth + 0.5f,
                    (row + 1) * blockHeight + 0.5f,
                    markPaint
                )
            }
        }
        if (!running || path.isEmpty()) return
        val elapsed = (System.currentTimeMillis() - startedAt) % AkMotion.EMPTY_LOOP
        val at = (elapsed * path.size / AkMotion.EMPTY_LOOP).toInt().coerceIn(0, path.size - 1)
        val cell = path[at]
        val row = cell / AkMarkGrid.COLUMNS
        val column = cell % AkMarkGrid.COLUMNS
        canvas.drawRect(
            column * blockWidth,
            row * blockHeight,
            (column + 1) * blockWidth + 0.5f,
            (row + 1) * blockHeight + 0.5f,
            walkPaint
        )
        postInvalidateOnAnimation()
    }
}
