package com.ak.grab.database.viewmodel

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import androidx.preference.PreferenceManager
import com.ak.grab.R
import com.ak.grab.database.DBManager
import com.ak.grab.database.enums.DownloadType
import com.ak.grab.database.models.DownloadItem
import com.ak.grab.database.models.Format
import com.ak.grab.database.models.FormatRecyclerView
import com.ak.grab.database.models.ResultItem
import com.ak.grab.database.repository.DownloadRepository
import com.ak.grab.ui.downloadcard.FormatSelectionBottomSheetDialog.FormatCategory
import com.ak.grab.ui.downloadcard.FormatSelectionBottomSheetDialog.FormatSorting
import com.ak.grab.ui.downloadcard.FormatTuple
import com.ak.grab.ui.downloadcard.MultipleItemFormatTuple
import com.ak.grab.util.Extensions.isYoutubeURL
import com.ak.grab.util.FileUtil
import com.ak.grab.util.FormatUtil
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.launch
import java.io.File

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