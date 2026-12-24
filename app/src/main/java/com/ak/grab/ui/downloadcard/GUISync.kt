package com.ak.grab.ui.downloadcard

import com.ak.grab.database.models.ResultItem

interface GUISync {
    fun updateTitleAuthor(t: String, a: String)
    fun updateUI(res: ResultItem?)
}