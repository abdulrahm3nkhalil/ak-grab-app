package com.ak.grab.util

import android.os.SystemClock
import android.util.Log

/**
 * Frame-level timing for the three animated beats, so "it feels heavy" can be answered with numbers
 * instead of an opinion.
 *
 * Off unless a launch intent carries `ak.trace=true`, which only the motion-clip job does, so a
 * normal launch pays one boolean read and logs nothing. Each line is one animation frame or one
 * applied step, stamped with [SystemClock.uptimeMillis], so the gaps between consecutive lines are
 * the intervals a person actually sees. The run reads these with `logcat -s AKMOTION` and computes
 * the interval per step and the dropped-frame count from them; `dumpsys gfxinfo` on the same beat
 * is the independent second opinion, because an app's own log can only report the frames it was
 * given, not the ones the system threw away before it got them.
 */
object AkTrace {

    const val TAG = "AKMOTION"

    /** Set from the launch intent by the activities that can be first on screen. */
    @Volatile
    var enabled: Boolean = false

    fun frame(beat: String, step: Int, note: String = "") {
        if (!enabled) return
        Log.d(TAG, "$beat step=$step t=${SystemClock.uptimeMillis()} $note")
    }
}
