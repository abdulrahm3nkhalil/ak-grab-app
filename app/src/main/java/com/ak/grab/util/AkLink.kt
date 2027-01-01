package com.ak.grab.util

/**
 * Whether a link is a list of videos rather than one video.
 *
 * A single link goes straight to the download panel, the way the share path does. A playlist or a
 * channel must not: there the list of entries is the thing to show, and opening the panel would hide
 * everything except the first video.
 */
object AkLink {

    private val LIST_MARKERS = listOf(
        "list=", "/playlist", "/channel/", "/user/", "/c/", "/@", "/videos", "/shorts?"
    )

    fun looksLikePlaylist(url: String?): Boolean {
        val u = url?.lowercase().orEmpty()
        if (u.isEmpty()) return false
        return LIST_MARKERS.any { u.contains(it) }
    }
}
