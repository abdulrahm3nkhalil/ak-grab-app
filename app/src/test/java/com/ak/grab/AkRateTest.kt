package com.ak.grab

import com.ak.grab.util.AkRate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * The shapes yt-dlp actually writes, and the ones it does not. The queue row shows what these
 * return, so a line the engine changes shape in must fall back to nothing rather than to nonsense.
 */
class AkRateTest {

    private val template = "%1\$s · %2\$s left"

    @Test
    fun readsSpeedAndEtaFromAProgressLine() {
        val line = "[download]  42.3% of   30.00MiB at    1.25MiB/s ETA 00:14"
        assertEquals("1.25MiB/s", AkRate.speed(line))
        assertEquals("00:14", AkRate.eta(line))
        assertEquals("1.25MiB/s · 00:14 left", AkRate.summary(line, template))
    }

    @Test
    fun readsAnHoursLongEta() {
        val line = "[download]   1.2% of ~1.20GiB at  512.00KiB/s ETA 1:02:33 (frag 3/40)"
        assertEquals("512.00KiB/s", AkRate.speed(line))
        assertEquals("1:02:33", AkRate.eta(line))
    }

    @Test
    fun readsASpeedWithoutAnEta() {
        val line = "[download] 100% of 12.00MiB in 00:03 at 3.90MiB/s"
        assertEquals("3.90MiB/s", AkRate.speed(line))
        assertNull(AkRate.eta(line))
        assertEquals("3.90MiB/s", AkRate.summary(line, template))
    }

    @Test
    fun saysNothingWhenTheLineCarriesNoSpeed() {
        assertNull(AkRate.summary("[youtube] Extracting URL: https://example.com/w", template))
        assertNull(AkRate.summary("", template))
        assertNull(AkRate.summary(null, template))
    }
}
