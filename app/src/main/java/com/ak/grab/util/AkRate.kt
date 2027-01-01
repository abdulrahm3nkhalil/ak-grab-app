package com.ak.grab.util

/**
 * Speed and time remaining, read out of the engine's own progress line.
 *
 * yt-dlp writes one line per update:
 *
 *     [download]  42.3% of   30.00MiB at    1.25MiB/s ETA 00:14
 *
 * The queue row used to show that line raw, which is a log rather than an answer to "how long".
 * These two numbers are the answer, and they are parsed in one place so a unit test can hold the
 * shapes the engine actually writes: bytes per second in KB/MB/GB (with or without the "i"), and
 * an ETA as mm:ss or hh:mm:ss, or the word Unknown on a fresh start.
 */
object AkRate {

    private val SPEED = Regex("""\bat\s+([0-9]+(?:\.[0-9]+)?\s*[KMGTP]?i?B/s)""")
    private val ETA = Regex("""\bETA\s+([0-9]+:[0-9]{2}(?::[0-9]{2})?)""")

    fun speed(line: String?): String? =
        line?.let { SPEED.find(it)?.groupValues?.get(1)?.replace(Regex("\\s+"), "") }

    fun eta(line: String?): String? = line?.let { ETA.find(it)?.groupValues?.get(1) }

    /**
     * The row's own line: speed and time left, filled into the caller's template so the words stay
     * in the app's own language. Null when the line carries no speed yet, which is the first second
     * of every download and every non-download line the engine writes.
     */
    fun summary(line: String?, template: String): String? {
        val speed = speed(line) ?: return null
        val eta = eta(line) ?: return speed
        return String.format(template, speed, eta)
    }
}
