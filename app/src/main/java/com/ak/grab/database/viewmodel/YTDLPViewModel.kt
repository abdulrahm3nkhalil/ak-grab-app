package com.ak.grab.database.viewmodel

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import com.ak.grab.database.DBManager
import com.ak.grab.database.dao.CommandTemplateDao
import com.ak.grab.database.models.DownloadItem
import com.ak.grab.util.extractors.ytdlp.YTDLPUtil


class YTDLPViewModel(private val application: Application) : AndroidViewModel(application) {
    private val dbManager: DBManager
    private val commandTemplateDao: CommandTemplateDao
    private val ytdlpUtil: YTDLPUtil

    init {
        dbManager =  DBManager.getInstance(application)
        commandTemplateDao = DBManager.getInstance(application).commandTemplateDao
        ytdlpUtil = YTDLPUtil(application, commandTemplateDao)
    }

    fun parseYTDLRequestString(item: DownloadItem) : String {
        val req = ytdlpUtil.buildYTDLRequest(item)
        return ytdlpUtil.parseYTDLRequestString(req)
    }

    fun getVersion(channel: String) : String {
        return ytdlpUtil.getVersion(application, channel)
    }

    fun getFilenameTemplatePreview(item: DownloadItem, filenameTemplate: String) : String {
        return ytdlpUtil.getFilenameTemplatePreview(item, filenameTemplate)
    }

    /** Values to prefill the tags sheet with, by tag key */
    suspend fun getMetadata(item: DownloadItem) : Map<String, String> {
        return ytdlpUtil.getMetadata(item)
    }
}