package com.ak.grab.ui.downloads

import android.annotation.SuppressLint
import android.app.Activity
import android.content.SharedPreferences
import android.os.Bundle
import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.RelativeLayout
import android.widget.TextView
import androidx.annotation.OptIn
import androidx.core.view.isVisible
import androidx.fragment.app.Fragment
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import androidx.navigation.fragment.findNavController
import androidx.preference.PreferenceManager
import androidx.recyclerview.widget.GridLayoutManager
import androidx.recyclerview.widget.RecyclerView
import androidx.work.WorkManager
import com.ak.grab.R
import com.ak.grab.database.models.DownloadItem
import com.ak.grab.database.viewmodel.DownloadViewModel
import com.ak.grab.ui.adapter.ActiveDownloadAdapter
import com.ak.grab.util.Extensions.forceFastScrollMode
import com.ak.grab.util.NotificationUtil
import com.ak.grab.util.WorkerEventBus
import com.ak.grab.util.AkMotion
import com.google.android.material.badge.ExperimentalBadgeUtils
import com.google.android.material.progressindicator.LinearProgressIndicator
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext


class ActiveDownloadsFragment : Fragment(), ActiveDownloadAdapter.OnItemClickListener {
    private var fragmentView: View? = null
    private var activity: Activity? = null
    private lateinit var downloadViewModel : DownloadViewModel

    //private lateinit var activeDownloadsLinear: LinearLayout
    private lateinit var activeRecyclerView : RecyclerView
    private lateinit var activeDownloads : ActiveDownloadAdapter

    private lateinit var notificationUtil: NotificationUtil
    private lateinit var noResults: RelativeLayout
    private lateinit var workManager: WorkManager
    private lateinit var preferences: SharedPreferences


    override fun onCreateView(
        inflater: LayoutInflater,
        container: ViewGroup?,
        savedInstanceState: Bundle?
    ): View? {
        fragmentView = inflater.inflate(R.layout.fragment_active, container, false)
        return fragmentView
    }

    @OptIn(ExperimentalBadgeUtils::class)
    @SuppressLint("NotifyDataSetChanged", "RestrictedApi")
    override fun onViewCreated(view: View, savedInstanceState: Bundle?) {
        super.onViewCreated(view, savedInstanceState)

        activity = getActivity()
        notificationUtil = NotificationUtil(requireContext())
        downloadViewModel = ViewModelProvider(this)[DownloadViewModel::class.java]
        workManager = WorkManager.getInstance(requireContext())
        preferences = PreferenceManager.getDefaultSharedPreferences(requireContext())

        activeDownloads = ActiveDownloadAdapter(this,requireActivity())
        activeRecyclerView = view.findViewById(R.id.download_recyclerview)
        activeRecyclerView.forceFastScrollMode()
        activeRecyclerView.adapter = activeDownloads
        activeRecyclerView.layoutManager = GridLayoutManager(context, resources.getInteger(R.integer.grid_size))

        noResults = view.findViewById(R.id.no_results)
        // The empty library is the first screen a new install lands on, so it says what to do
        // there instead of only that there is nothing.
        view.findViewById<View>(R.id.no_results_hint)?.visibility = View.VISIBLE

        downloadViewModel.pausedAllDownloads.observe(viewLifecycleOwner) { value ->
            if (value == DownloadViewModel.PausedAllDownloadsState.PAUSE || value == DownloadViewModel.PausedAllDownloadsState.RESUME) {
                activeDownloads.notifyDataSetChanged()
            }
        }

        lifecycleScope.launch {
            downloadViewModel.activePausedDownloads.collectLatest {
                noResults.isVisible = it.isEmpty()
                activeDownloads.submitList(it)
                activeRecyclerView.scrollTo(0,0)

                if (it.isEmpty()) {
                    requireActivity().window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                } else {
                    requireActivity().window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                }
            }
        }


        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) {
                WorkerEventBus.events.collectLatest { event ->
                    val progressBar = requireView().findViewWithTag<LinearProgressIndicator>("${event.downloadItemID}##progress")
                    val outputText = requireView().findViewWithTag<TextView>("${event.downloadItemID}##output")

                    requireActivity().runOnUiThread {
                        try {
                            val stepped = AkMotion.steppedProgress(event.progress)
                            if (progressBar != null && progressBar.progress != stepped) {
                                // The bar's own step, stamped: the gap between two lines is how long
                                // the number sat still, which is what "the bar feels slow" means.
                                com.ak.grab.util.AkTrace.frame(
                                    "progress",
                                    stepped,
                                    "raw=${event.progress}"
                                )
                            }
                            progressBar?.setProgressCompat(stepped, false)
                            outputText?.text = event.output
                            // speed and time left, out of the same line the engine just wrote: the
                            // raw line is a log, these two numbers are the answer to "how long"
                            val speedView = (outputText?.parent as? android.view.ViewGroup)
                                ?.findViewById<TextView>(com.ak.grab.R.id.ak_speed)
                            val summary = com.ak.grab.util.AkRate.summary(
                                event.output,
                                getString(com.ak.grab.R.string.ak_speed_eta)
                            )
                            speedView?.text = summary.orEmpty()
                            speedView?.isVisible = !summary.isNullOrBlank()
                        }catch (ignored: Exception) {}
                    }
                }
            }
        }

    }


    override fun onCancelClick(itemID: Long) {
        lifecycleScope.launch {
            withContext(Dispatchers.IO){
                downloadViewModel.cancelDownload(itemID)
            }
        }
    }

    override fun onOutputClick(item: DownloadItem) {
        if (item.logID != null && item.logID != 0L) {
            val bundle = Bundle()
            bundle.putLong("logID", item.logID!!)
            findNavController().navigate(
                R.id.downloadLogFragment,
                bundle
            )
        }
    }

    override fun onPauseClick(itemID: Long) {
        lifecycleScope.launch {
            withContext(Dispatchers.IO){
                downloadViewModel.pauseDownload(itemID)
            }
        }
    }

    override fun onResumeClick(itemID: Long) {
        downloadViewModel.resumeDownload(itemID)
        //activeRecyclerView.smoothScrollToPosition(0)
    }

}