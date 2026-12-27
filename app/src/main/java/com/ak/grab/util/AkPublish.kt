package com.ak.grab.util

/**
 * The last step of a download: files that were downloaded have to end up somewhere a person can
 * open them.
 *
 * FileUtil.publishToMediaStore drops a file it cannot publish without saying so - a missing file, an
 * empty one, or a media library that refuses the row. The worker used to take that silence as
 * success: it deleted the queue row and posted the "download finished" notification, and the person
 * was left with a card that said done and no file anywhere. This is the one decision that turns that
 * silence into a failure, kept apart from the worker so it can be tested without an emulator.
 */
object AkPublish {

    /**
     * True when something was downloaded and nothing of it could be saved.
     *
     * [staged] is what the download produced and [published] is what the media library accepted.
     * Nothing staged means the download produced no file at all (a subtitle-only run, an item that
     * was already in the archive): that is not a publish failure and is left to the caller.
     */
    fun refused(staged: List<String>, published: List<String>): Boolean =
        staged.isNotEmpty() && published.isEmpty()
}
