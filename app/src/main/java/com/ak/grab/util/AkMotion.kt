package com.ak.grab.util

import android.view.MotionEvent
import android.view.View
import android.view.animation.DecelerateInterpolator
import android.view.animation.Interpolator
import android.view.animation.LinearInterpolator

/**
 * AK Grab motion, in one place.
 *
 * The app should feel mechanical and quick: a physical pixel key, not a soft Material surface.
 * Two rules decide every entry here, and anything added later has to pass both:
 *
 *  1. nothing on the path between a tap and its result. The tap is instant; motion happens after
 *     it or around it. If an animation delays the person using the app, it does not ship.
 *  2. motion says something real. Progress moves in steps because the number moves in steps; a
 *     check stamps because the download finished. Nothing moves to look busy.
 *
 * Every duration is under 200ms except the empty-library loop, which is the only continuous
 * animation allowed and must stop when its screen is not visible.
 */
object AkMotion {

    /** A screen arriving or leaving. Hard, short, no bounce. */
    const val SCREEN = 180L

    /** A sheet rising from the bottom: one step, not a glide. */
    const val SHEET = 160L

    /** A button pressing in: the whole card moves a millimetre, not just the label. */
    const val PRESS = 90L

    /** A row arriving in the queue: in a step, never a fade. */
    const val ROW_IN = 140L

    /** A finished row's check stamping onto it. */
    const val STAMP = 150L

    /** A deleted row collapsing to nothing. */
    const val ROW_OUT = 140L

    /** A failed row shaking once, then stopping. */
    const val SHAKE = 180L

    /** The download button flashing once when a link lands and it is armed. */
    const val ARMED = 160L

    /** The tab indicator sliding between tabs. */
    const val TAB = 150L

    /**
     * The tab underline travels in whole steps rather than gliding: four steps of [TAB_STEP_MS],
     * 220ms in all. It is the same language as the stepped progress bars and the typed-in mark -
     * the line moves to a place, then to the next place - and 220ms is long enough to be read as a
     * deliberate move and short enough that a second tap never waits for it.
     */
    const val TAB_STEPS = 4
    const val TAB_STEP_MS = 55L

    /** The library header shrinking to the logo alone as the list scrolls. */
    const val HEADER_SHRINK = 160L

    /** One block of the splash logo being typed in. Repeated per block. */
    const val SPLASH_BLOCK = 70L

    /** The empty-library loop. The only continuous animation in the app. */
    const val EMPTY_LOOP = 1400L

    /** How often the progress bar is allowed to step. Ten steps, because ten is the real number. */
    const val PROGRESS_STEPS = 10

    /**
     * A progress value rounded down to the step the bar is allowed to show. A bar that moves on
     * every engine tick is a glide; the number a person reads moves in whole steps, so the bar does
     * too, and both agree.
     */
    fun steppedProgress(progress: Int): Int {
        val step = 100 / PROGRESS_STEPS
        return (progress.coerceIn(0, 100) / step) * step
    }

    /** Hard, quick, no overshoot. Used for everything that moves a thing into place. */
    val HARD: Interpolator = DecelerateInterpolator(1.6f)

    /** A single step: no easing at all, for the pixel-face moves. */
    val STEP: Interpolator = LinearInterpolator()

    /** A shake: one pass out and back, then still. */
    val SHAKE_CURVE: Interpolator = DecelerateInterpolator(1.2f)

    /**
     * The chevron of a row that opens something else: it moves [NUDGE_DP] to the right while the row
     * is held and comes back when it is let go. The row itself does not move, and nothing is drawn
     * behind it - the movement says "this goes somewhere", which is what the tap is about to do.
     *
     * Returning false leaves the click to the row's own listener, so this can sit on a view that
     * already has a click without taking it away.
     */
    fun nudgeOnPress(row: View, chevron: View): View.OnTouchListener {
        val distance = NUDGE_DP * row.resources.displayMetrics.density
        return View.OnTouchListener { _, event ->
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> chevron.animate().translationX(distance)
                    .setDuration(PRESS).setInterpolator(STEP).start()
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> chevron.animate().translationX(0f)
                    .setDuration(PRESS).setInterpolator(STEP).start()
            }
            false
        }
    }

    /**
     * A row that failed says so once, in the accent, and then stays still: the card's stroke goes to
     * [accent] and back to [resting] over [SHAKE]. Nothing moves - a row that jumps in a list somebody
     * is reading is noise - because the colour is the part that carries the news.
     */
    fun blinkStrokeOnce(card: com.google.android.material.card.MaterialCardView, accent: Int, resting: Int) {
        val evaluator = android.animation.ArgbEvaluator()
        android.animation.ValueAnimator.ofFloat(0f, 1f).apply {
            duration = SHAKE
            interpolator = STEP
            addUpdateListener { animator ->
                val t = animator.animatedFraction
                // out to the accent by the middle of the blink, back to the resting colour by the end
                val strength = if (t < 0.5f) t * 2f else (1f - t) * 2f
                card.strokeColor = evaluator.evaluate(strength, resting, accent) as Int
            }
            start()
        }
    }

    /**
     * A row that can be pressed lifts by [LIFT_DP] under the finger and settles back when it is let
     * go - the spec's "1dp of travel" press. The row moves, not its label, and nothing changes
     * colour. Returning false leaves the click and the long press to the view's own listeners.
     */
    fun liftOnPress(row: View): View.OnTouchListener {
        val distance = LIFT_DP * row.resources.displayMetrics.density
        return View.OnTouchListener { _, event ->
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> row.animate().translationY(-distance)
                    .setDuration(PRESS).setInterpolator(STEP).start()
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> row.animate().translationY(0f)
                    .setDuration(PRESS).setInterpolator(STEP).start()
            }
            false
        }
    }

    const val LIFT_DP = 1f
    const val NUDGE_DP = 2f
}
