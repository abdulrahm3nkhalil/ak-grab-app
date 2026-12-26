package com.ak.grab.util

import android.content.Context
import android.media.AudioManager
import android.media.SoundPool
import android.util.Log
import com.ak.grab.R

/**
 * The app's four sounds.
 *
 * A sound here is a confirmation, not decoration: a tap when the screen changes, the key when a
 * download is queued, the stamp when one finishes, and a low pair of notes when something is refused
 * or fails. Nothing plays on a scroll, a sheet opening or a list row, because an app that clicks at
 * everything stops being usable with the sound on.
 *
 * Silence wins: nothing plays while the phone is on silent or vibrate. That is the one rule a person
 * never expects to have to configure, and a sound effect that ignores the ringer switch is a bug in
 * someone's meeting.
 *
 * The line it logs is the proof the call happened: `AKSOUND key` or `AKSOUND stamp`, and the reason it
 * did not when it did not.
 */
object AkSound {

    private const val TAG = "AKSOUND"

    private var pool: SoundPool? = null
    /** The sound asked for before the pool finished loading, played the moment it is ready. */
    @Volatile
    private var pending: Kind? = null

    private var tapId = 0
    private var keyId = 0
    private var stampId = 0
    private var errorId = 0
    private var loaded = false

    private fun ensure(context: Context) {
        if (pool != null) return
        val soundPool = SoundPool.Builder().setMaxStreams(3).build()
        soundPool.setOnLoadCompleteListener { _, _, status ->
            loaded = status == 0
            Log.d(TAG, "loaded=$loaded status=$status")
            // the first sound of a process used to be lost: the pool loads asynchronously, play()
            // ran before it was ready and SoundPool answered 0. AKSOUND stamp stream=0, then
            // loaded=true 65ms later. The sound that was asked for is played now instead.
            val waiting = pending
            if (loaded && waiting != null) {
                pending = null
                play(context, waiting)
            }
        }
        tapId = soundPool.load(context.applicationContext, R.raw.ak_tap, 1)
        keyId = soundPool.load(context.applicationContext, R.raw.ak_key, 1)
        stampId = soundPool.load(context.applicationContext, R.raw.ak_stamp, 1)
        errorId = soundPool.load(context.applicationContext, R.raw.ak_error, 1)
        pool = soundPool
    }

    private fun audible(context: Context): Boolean {
        val audio = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return false
        return audio.ringerMode == AudioManager.RINGER_MODE_NORMAL
    }

    /** Load the sounds before anyone asks for one. Called once from App.onCreate. */
    fun warm(context: Context) {
        runCatching { ensure(context) }
    }

    /** Moving between screens. */
    fun tap(context: Context) = play(context, Kind.TAP)

    /** The press that queued a download. */
    fun key(context: Context) = play(context, Kind.KEY)

    /** A download finishing. */
    fun stamp(context: Context) = play(context, Kind.STAMP)

    /** Something refused or failed. */
    fun error(context: Context) = play(context, Kind.ERROR)

    private enum class Kind(val label: String, val volume: Float) {
        TAP("tap", 0.30f),
        KEY("key", 0.55f),
        STAMP("stamp", 0.90f),
        ERROR("error", 0.70f)
    }

    private fun play(context: Context, kind: Kind) {
        val name = kind.label
        runCatching {
            if (!audible(context)) {
                Log.i(TAG, "$name skipped: ringer mode is not normal")
                return
            }
            ensure(context)
            val id = when (kind) {
                Kind.TAP -> tapId
                Kind.KEY -> keyId
                Kind.STAMP -> stampId
                Kind.ERROR -> errorId
            }
            if (!loaded || id == 0) {
                // not ready yet: keep the last thing asked for and play it when the pool says so
                pending = kind
                Log.i(TAG, "$name waiting: not loaded yet")
                return
            }
            // a tap is the quietest thing in the app and the stamp the loudest: the tap happens on
            // every screen change, and a press should not be the loudest thing in someone's day
            val volume = kind.volume
            // the stream id is the proof it played: SoundPool answers 0 when it did not start, and a
            // run can tell "asked the audio system" from "the audio system started a stream"
            val stream = pool?.play(id, volume, volume, 1, 0, 1f) ?: 0
            Log.i(TAG, "$name stream=$stream")
        }.onFailure { Log.i(TAG, "$name failed: ${it.message}") }
    }
}
