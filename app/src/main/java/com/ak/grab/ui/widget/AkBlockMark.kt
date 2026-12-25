package com.ak.grab.ui.widget

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Rect
import android.util.AttributeSet
import android.view.View
import androidx.core.content.ContextCompat
import com.ak.grab.R
import com.ak.grab.util.AkMotion

/**
 * The AK mark drawn as the pixel grid it is, typed in block by block.
 *
 * The face of this app is a pixel key, so its mark does not fade in: it is built the way a pixel
 * display builds it, one block at a time, left to right and top to bottom. A block is painted only
 * where the mark has ink, so the shape that appears is the mark's own and not a rectangle.
 *
 * The whole build is one [AkMotion.SCREEN] long, which keeps it under the 200ms rule; the blocks
 * are staggered inside that time rather than each taking a slot of its own, because 140 blocks at
 * [AkMotion.SPLASH_BLOCK] each would be seven seconds of a person waiting for a logo.
 */
class AkBlockMark @JvmOverloads constructor(
    context: Context,
    attrs: AttributeSet? = null,
    defStyleAttr: Int = 0
) : View(context, attrs, defStyleAttr) {

    private companion object {
        const val COLUMNS = 14
        const val ROWS = 10
        const val CELL = 8
    }

    private val paint = Paint().apply { isAntiAlias = false }
    private val tint = ContextCompat.getColor(context, R.color.ak_ink)
    private var startedAt = 0L
    private var started = false

    /** Which blocks carry the mark, read once from the drawable. */
    private val inked: Array<BooleanArray> by lazy {
        val grid = Array(ROWS) { BooleanArray(COLUMNS) }
        val bitmap = Bitmap.createBitmap(COLUMNS * CELL, ROWS * CELL, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        ContextCompat.getDrawable(context, R.drawable.ak_mark)?.let { drawable ->
            drawable.bounds = Rect(0, 0, bitmap.width, bitmap.height)
            drawable.draw(canvas)
            for (row in 0 until ROWS) {
                for (column in 0 until COLUMNS) {
                    val x = column * CELL + CELL / 2
                    val y = row * CELL + CELL / 2
                    grid[row][column] = (bitmap.getPixel(x, y) ushr 24) > 24
                }
            }
        }
        bitmap.recycle()
        grid
    }

    override fun onDraw(canvas: Canvas) {
        if (!started) {
            started = true
            startedAt = System.currentTimeMillis()
        }
        val elapsed = System.currentTimeMillis() - startedAt
        val perBlock = AkMotion.SCREEN.toFloat() / (COLUMNS * ROWS)
        val blockWidth = width.toFloat() / COLUMNS
        val blockHeight = height.toFloat() / ROWS
        paint.color = tint
        var index = 0
        for (row in 0 until ROWS) {
            for (column in 0 until COLUMNS) {
                if (inked[row][column] && elapsed >= index * perBlock) {
                    canvas.drawRect(
                        column * blockWidth,
                        row * blockHeight,
                        (column + 1) * blockWidth + 0.5f,
                        (row + 1) * blockHeight + 0.5f,
                        paint
                    )
                }
                index++
            }
        }
        if (elapsed < AkMotion.SCREEN) postInvalidateOnAnimation()
    }
}
