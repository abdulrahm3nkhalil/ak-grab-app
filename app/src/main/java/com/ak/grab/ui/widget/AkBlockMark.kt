package com.ak.grab.ui.widget

import android.content.Context
import android.graphics.Canvas
import android.graphics.drawable.Drawable
import android.graphics.Path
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
        const val COLUMNS = AkMarkGrid.COLUMNS
        const val ROWS = AkMarkGrid.ROWS
    }

    private val mark: Drawable? by lazy { ContextCompat.getDrawable(context, R.drawable.ak_mark) }
    private val revealed = Path()
    private var startedAt = 0L
    private var started = false

    /** Which blocks carry the mark. Read once, shared with the empty state's mark. */
    private val inked: Array<BooleanArray> by lazy { AkMarkGrid.inked(context) }

    override fun onDraw(canvas: Canvas) {
        if (!started) {
            started = true
            startedAt = System.currentTimeMillis()
        }
        val elapsed = System.currentTimeMillis() - startedAt
        val perBlock = AkMotion.SCREEN.toFloat() / (COLUMNS * ROWS)
        val blockWidth = width.toFloat() / COLUMNS
        val blockHeight = height.toFloat() / ROWS
        // The mark is drawn as itself, not as a silhouette of itself: ak_mark carries the yellow
        // face and the orange shadow, and filling the revealed cells with one colour threw both
        // away. The blocks are revealed by clipping to the cells that are due, so what appears is
        // the real mark, block by block.
        revealed.reset()
        var index = 0
        var revealedBlocks = 0
        for (row in 0 until ROWS) {
            for (column in 0 until COLUMNS) {
                if (inked[row][column] && elapsed >= index * perBlock) {
                    revealedBlocks++
                    revealed.addRect(
                        column * blockWidth,
                        row * blockHeight,
                        (column + 1) * blockWidth + 0.5f,
                        (row + 1) * blockHeight + 0.5f,
                        Path.Direction.CW
                    )
                }
                index++
            }
        }
        val save = canvas.save()
        canvas.clipPath(revealed)
        mark?.apply {
            setBounds(0, 0, width, height)
            draw(canvas)
        }
        canvas.restoreToCount(save)
        if (elapsed < AkMotion.SCREEN) {
            // The typing beat's own frames, so its interval and its dropped frames are measured and
            // not guessed at from how it looks on a recording.
            com.ak.grab.util.AkTrace.frame("mark", revealedBlocks, "elapsed=${elapsed}")
            postInvalidateOnAnimation()
        }
    }
}
