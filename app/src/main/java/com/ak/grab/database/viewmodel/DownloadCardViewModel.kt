package com.ak.grab.database.viewmodel

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import com.ak.grab.database.models.DownloadItem
import com.ak.grab.database.models.ResultItem

class DownloadCardViewModel(application: Application) : AndroidViewModel(application) {
    var resultItem: ResultItem? = null
        private set

    var downloadItem: DownloadItem? = null
        private set

    fun setDownloadItem(item: DownloadItem?) {
        downloadItem = item
    }

    fun setResultItem(item: ResultItem?) {
        resultItem = item
    }
}