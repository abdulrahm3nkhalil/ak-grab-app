package com.ak.grab.util

import android.content.Context
import android.media.AudioManager
import android.media.SoundPool
import android.util.Log
import com.ak.grab.R

/**
 * The app's two sounds, and only two.
 *
 * A sound here is a confirmation, not decoration: the key is the press that queues a download and the
 * stamp is a download finishing. Anything else - a tap on a tab, a sheet opening - is noise, and an app
 * that clicks at everything stops being usable with the sound on.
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
    private var keyId = 0
    private var stampId = 0
    private var loaded = false

    private fun ensure(context: Context) {
        if (pool != null) return
        val soundPool = SoundPool.Builder().setMaxStreams(2).build()
        soundPool.setOnLoadCompleteListener { _, _, status ->
            loaded = status == 0
            Log.d(TAG, "loaded=$loaded status=$status")
        }
        keyId = soundPool.load(context.applicationContext, R.raw.ak_key, 1)
        stampId = soundPool.load(context.applicationContext, R.raw.ak_stamp, 1)
        pool = soundPool
    }

    private fun audible(context: Context): Boolean {
        val audio = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return false
        return audio.ringerMode == AudioManager.RINGER_MODE_NORMAL
    }

    /** The press that queued a download. */
    fun key(context: Context) = play(context, stamp = false)

    /** A download finishing. */
    fun stamp(context: Context) = play(context, stamp = true)

    private fun play(context: Context, stamp: Boolean) {
        val name = if (stamp) "stamp" else "key"
        runCatching {
            if (!audible(context)) {
                Log.i(TAG, "$name skipped: ringer mode is not normal")
                return
            }
            ensure(context)
            val id = if (stamp) stampId else keyId
            if (id == 0) {
                Log.i(TAG, "$name skipped: not loaded yet")
                return
            }
            // the key is quieter than the stamp: it fires on every download, and a press should not be
            // the loudest thing in the app
            val volume = if (stamp) 0.9f else 0.55f
            // the stream id is the proof it played: SoundPool answers 0 when it did not start, and a
            // run can tell "asked the audio system" from "the audio system started a stream"
            val stream = pool?.play(id, volume, volume, 1, 0, 1f) ?: 0
            Log.i(TAG, "$name stream=$stream")
        }.onFailure { Log.i(TAG, "$name failed: ${it.message}") }
    }
}
