package com.ak.grab

import com.ak.grab.util.ExtractorTitle
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ExtractorTitleTest {

    @Test
    fun `a generic page entry loses its number`() {
        assertEquals("Name Probe", ExtractorTitle.stripEntryNumber("Name Probe (1)", "page-1"))
        assertEquals("Name Probe", ExtractorTitle.stripEntryNumber("Name Probe (2)", "page-2"))
    }

    @Test
    fun `a real title ending in a number keeps it`() {
        assertEquals(
            "Live at Wembley (2008)",
            ExtractorTitle.stripEntryNumber("Live at Wembley (2008)", "dQw4w9WgXcQ")
        )
        assertEquals(
            "Live at Wembley (2008)",
            ExtractorTitle.stripEntryNumber("Live at Wembley (2008)", null)
        )
    }

    @Test
    fun `a title that is only a number is not emptied`() {
        assertEquals("(1)", ExtractorTitle.stripEntryNumber("(1)", "page-1"))
    }

    @Test
    fun `an info json written from a numbered page entry is corrected`() {
        val raw = """{"formats": [], "id": "page-1", "title": "Name Probe (1)", "extractor": "html5"}"""
        assertEquals(
            """{"formats": [], "id": "page-1", "title": "Name Probe", "extractor": "html5"}""",
            ExtractorTitle.cleanInfoJson(raw)
        )
    }

    @Test
    fun `an info json from a real extractor is left alone`() {
        assertNull(ExtractorTitle.cleanInfoJson("""{"id": "dQw4w9WgXcQ", "title": "Live at Wembley (2008)"}"""))
    }

    @Test
    fun `an escaped title is not mangled`() {
        val raw = """{"id": "page-1", "title": "He said \"hi\" (1)"}"""
        assertEquals("""{"id": "page-1", "title": "He said \"hi\""}""", ExtractorTitle.cleanInfoJson(raw))
    }
}
