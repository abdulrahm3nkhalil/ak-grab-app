package com.ak.grab.util

import android.content.Context
import android.content.Intent

/**
 * Release builds carry no launch-intent switches. The debug source set has the version that reads
 * ak.trace, ak.metered, ak.plant-stale, ak.free-reset, ak.free-mb and ak.promote; this one ignores
 * every extra, so an exported activity cannot be used as a remote switch in a build a person runs.
 */
object AkHooks {

    @Suppress("UNUSED_PARAMETER")
    fun apply(context: Context, intent: Intent?, forwarded: Intent? = null) = Unit
}
