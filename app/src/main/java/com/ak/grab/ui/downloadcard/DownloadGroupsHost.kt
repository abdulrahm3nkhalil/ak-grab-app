package com.ak.grab.ui.downloadcard

import androidx.fragment.app.Fragment
import androidx.fragment.app.FragmentManager
import com.ak.grab.database.models.DownloadItem
import com.ak.grab.database.models.ResultItem

/**
 * The three download surfaces, stacked in one scrolling sheet instead of a tab strip.
 *
 * Keeps the surface the dialog used to get from DownloadFragmentAdapter, so the download logic
 * did not move; only the way the three are shown changed. The fragments themselves are untouched.
 */
class DownloadGroupsHost(
    private var result: ResultItem?,
    private var downloadItem: DownloadItem?,
    nonSpecific: Boolean = false,
    var isIncognito: Boolean = false
) {

    companion object {
        const val AUDIO = 0
        const val VIDEO = 1
        const val COMMAND = 2
    }

    val fragments = listOf<Fragment>(
        DownloadAudioFragment(result, downloadItem, "", nonSpecific),
        DownloadVideoFragment(result, downloadItem, "", nonSpecific),
        DownloadCommandFragment(result, downloadItem)
    )

    /**
     * Puts the given surfaces in their containers, in the order the containers are given.
     * The sheet attaches its default group first so it can paint before the others inflate.
     */
    fun attach(fragmentManager: FragmentManager, containerIds: IntArray, groups: IntArray = intArrayOf(AUDIO, VIDEO, COMMAND)) {
        groups.forEach { index ->
            val fragment = fragments[index]
            val tag = "download_group_$index"
            if (fragmentManager.findFragmentByTag(tag) != null) return@forEach
            val transaction = fragmentManager.beginTransaction()
                .add(containerIds[index], fragment, tag)
            runCatching { transaction.commitNow() }.onFailure { runCatching { transaction.commit() } }
        }
    }

    fun setResultItem(res: ResultItem) {
        result = res

        fragments.forEachIndexed { idx, it ->
            when (idx) {
                0 -> runCatching { (it as DownloadAudioFragment).updateUI(res) }
                1 -> runCatching { (it as DownloadVideoFragment).updateUI(res) }
                2 -> runCatching { (it as DownloadCommandFragment).updateUI(res) }
            }
        }
    }

    private fun setTitleAuthor(t: String, a: String) {
        result?.title = t
        result?.author = a
        downloadItem?.title = t
        downloadItem?.author = a
    }

    fun updateWhenSwitching(currentViewPagerItem: Int) {
        val prevDownloadItem = getDownloadItem(if (currentViewPagerItem == 1) 0 else 1)
        setTitleAuthor(prevDownloadItem.title, prevDownloadItem.author)

        when (currentViewPagerItem) {
            0 -> {
                runCatching {
                    (fragments[0] as DownloadAudioFragment).apply {
                        updateTitleAuthor(prevDownloadItem.title, prevDownloadItem.author)
                        updateSelectedAudioFormat(getDownloadItem(1).videoPreferences.audioFormatIDs.first())
                    }
                }
            }
            1 -> {
                runCatching {
                    (fragments[1] as DownloadVideoFragment).apply {
                        updateTitleAuthor(prevDownloadItem.title, prevDownloadItem.author)
                        updateSelectedAudioFormat(getDownloadItem(0).format)
                    }
                }
            }
            2 -> {
                runCatching {
                    (fragments[2] as DownloadCommandFragment).apply {
                        updateTitleAuthor(prevDownloadItem.title, prevDownloadItem.author)
                    }
                }
            }
            else -> {}
        }
    }

    fun getDownloadItem(position: Int): DownloadItem {
        return when (position) {
            0 -> (fragments[0] as DownloadAudioFragment).downloadItem
            1 -> (fragments[1] as DownloadVideoFragment).downloadItem
            else -> (fragments[2] as DownloadCommandFragment).downloadItem
        }.apply {
            incognito = isIncognito
        }
    }
}
