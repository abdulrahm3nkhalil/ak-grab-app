package com.ak.grab.ui.widget

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Rect
import androidx.core.content.ContextCompat
import com.ak.grab.R

/**
 * The AK mark as the pixel grid it is: which of its cells carry ink.
 *
 * Two views draw this mark - the welcome screen typing it in, and the empty state walking a light
 * through it - and they have to agree on the shape, so the shape is read once here and both use it.
 * A cell counts as inked when the middle of it is more than 24/255 opaque, which ignores the
 * drawable's anti-aliased edges and keeps the grid square.
 */
internal object AkMarkGrid {

    const val COLUMNS = 14
    const val ROWS = 10
    private const val CELL = 8
    private const val INK_ALPHA = 24

    @Volatile
    private var cached: Array<BooleanArray>? = null

    fun inked(context: Context): Array<BooleanArray> {
        cached?.let { return it }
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
                    grid[row][column] = (bitmap.getPixel(x, y) ushr 24) > INK_ALPHA
                }
            }
        }
        bitmap.recycle()
        cached = grid
        return grid
    }
}
