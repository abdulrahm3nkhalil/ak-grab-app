package com.ak.grab.ui.downloadcard

import android.annotation.SuppressLint
import android.app.Activity
import android.app.Dialog
import android.content.DialogInterface
import android.content.Intent
import android.content.SharedPreferences
import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import android.util.DisplayMetrics
import android.util.Patterns
import android.view.LayoutInflater
import android.view.View
import android.view.WindowManager
import android.view.ViewGroup
import android.widget.Button
import android.widget.EditText
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.edit
import androidx.core.os.bundleOf
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.ViewCompat
import androidx.core.view.isVisible
import androidx.fragment.app.Fragment
import androidx.fragment.app.FragmentManager
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.lifecycleScope
import androidx.navigation.fragment.findNavController
import androidx.preference.PreferenceManager
import com.ak.grab.util.Extensions.loadThumbnail
import androidx.recyclerview.widget.RecyclerView
import androidx.viewpager2.widget.ViewPager2
import com.ak.grab.R
import com.ak.grab.util.AkMotion
import com.ak.grab.core.RuntimeManager
import com.ak.grab.database.enums.DownloadType
import com.ak.grab.database.models.DownloadItem
import com.ak.grab.database.models.ResultItem
import com.ak.grab.database.repository.DownloadRepository
import com.ak.grab.database.viewmodel.CommandTemplateViewModel
import com.ak.grab.database.viewmodel.DownloadCardViewModel
import com.ak.grab.database.viewmodel.DownloadViewModel
import com.ak.grab.database.viewmodel.HistoryViewModel
import com.ak.grab.database.viewmodel.ResultViewModel
import com.ak.grab.receiver.ShareActivity
import com.ak.grab.ui.BaseActivity
import com.ak.grab.ui.more.cookies.WebViewActivity
import com.ak.grab.util.UiUtil
import com.ak.grab.util.DirectMediaUtil
import com.facebook.shimmer.ShimmerFrameLayout
import com.google.android.material.bottomsheet.BottomSheetBehavior
import com.google.android.material.bottomsheet.BottomSheetDialogFragment
import com.google.android.material.button.MaterialButton
import com.google.android.material.dialog.MaterialAlertDialogBuilder
import com.google.android.material.elevation.SurfaceColors
import com.google.android.material.progressindicator.LinearProgressIndicator
import com.google.android.material.snackbar.Snackbar
import com.google.android.material.tabs.TabLayout
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.net.URL


private const val MORE_OPTIONS_TAG = "moreOptionsSheet"

class DownloadBottomSheetDialog : BottomSheetDialogFragment() {
    private lateinit var fragmentAdapter: DownloadGroupsHost
    private var activeGroup = DownloadGroupsHost.VIDEO
    private var autoFormat: com.ak.grab.database.models.Format? = null
    // What the person tapped on the face. The face's selected row used to be read back from the
    // group's download item, and that item is created in a coroutine after the group is attached: a
    // tap on the audio row set nothing in time, so the panel still showed AUTO as the chosen row
    // even though the download used the audio group (run 53059009854). The tap is remembered here,
    // and the item is told about it as soon as the item exists.
    private var chosenFormat: com.ak.grab.database.models.Format? = null
    private var videoAvailable = true
    private var commandAvailable = true
    private val groupHeaders = arrayOfNulls<TextView>(3)
    private val groupContainers = arrayOfNulls<View>(3)
    private lateinit var downloadViewModel: DownloadViewModel
    private lateinit var historyViewModel: HistoryViewModel
    private lateinit var resultViewModel: ResultViewModel
    private lateinit var downloadCardViewModel: DownloadCardViewModel
    private lateinit var behavior: BottomSheetBehavior<View>
    private lateinit var commandTemplateViewModel : CommandTemplateViewModel
    private lateinit var sharedPreferences : SharedPreferences
    private lateinit var updateItem : Button
    private lateinit var view: View
    private lateinit var shimmerLoading :ShimmerFrameLayout
    private lateinit var title : View
    private lateinit var shimmerLoadingSubtitle : ShimmerFrameLayout
    private lateinit var subtitle : View
    private lateinit var parentActivity: BaseActivity


    private lateinit var result: ResultItem
    private lateinit var type: DownloadType
    private var ignoreDuplicates: Boolean = false
    private var disableUpdateData : Boolean = false
    private var currentDownloadItem: DownloadItem? = null
    private var incognito: Boolean = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        downloadViewModel = ViewModelProvider(requireActivity())[DownloadViewModel::class.java]
        historyViewModel = ViewModelProvider(requireActivity())[HistoryViewModel::class.java]
        resultViewModel = ViewModelProvider(requireActivity())[ResultViewModel::class.java]
        commandTemplateViewModel = ViewModelProvider(requireActivity())[CommandTemplateViewModel::class.java]
        downloadCardViewModel = ViewModelProvider(requireActivity())[DownloadCardViewModel::class.java]
        sharedPreferences = PreferenceManager.getDefaultSharedPreferences(requireContext())

        val res = downloadCardViewModel.resultItem
        val dwl = downloadCardViewModel.downloadItem

        type = arguments?.getSerializable("type") as DownloadType
        disableUpdateData = arguments?.getBoolean("disableUpdateData") == true
        ignoreDuplicates = arguments?.getBoolean("ignore_duplicates") == true

        if (res == null){
            dismiss()
            return
        }
        result = res
        currentDownloadItem = dwl
        incognito = currentDownloadItem?.incognito ?: sharedPreferences.getBoolean("incognito", false)
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        val downloadItem = getDownloadItem()
        downloadCardViewModel.setResultItem(result)
        downloadCardViewModel.setDownloadItem(downloadItem)
        arguments?.putSerializable("type", downloadItem.type)
    }

    /**
     * The sheet's open, sampled on the device rather than read off the constant.
     *
     * The window animation is not observable from the app, so the sheet's own position is sampled
     * once per frame for 400ms from the moment it is shown: the pair of (ms, y) pairs in the line
     * this logs is the only honest source for "how long did it take", and a recording at 30fps on
     * a software renderer cannot resolve 180ms from 250.
     */
    private fun logOpenMotion() {
        val target = view ?: return
        val started = android.os.SystemClock.uptimeMillis()
        val location = IntArray(2)
        val samples = StringBuilder()
        val choreographer = android.view.Choreographer.getInstance()
        val sampler = object : android.view.Choreographer.FrameCallback {
            override fun doFrame(frameTimeNanos: Long) {
                target.getLocationOnScreen(location)
                val elapsed = android.os.SystemClock.uptimeMillis() - started
                samples.append(elapsed).append(":").append(location[1]).append(" ")
                if (elapsed < 400) {
                    choreographer.postFrameCallback(this)
                } else {
                    android.util.Log.i("AKSheet", "open motion ms:y = $samples")
                }
            }
        }
        choreographer.postFrameCallback(sampler)
    }

    @SuppressLint("RestrictedApi", "InflateParams")
    override fun setupDialog(dialog: Dialog, style: Int) {
        super.setupDialog(dialog, style)
        view = LayoutInflater.from(context).inflate(R.layout.download_bottom_sheet, null)
        dialog.setContentView(view)
        // The sheet's own motion: 180ms in, 150ms out, decelerating, no spring. The content is
        // laid out before the window arrives, so nothing inside fades or staggers.
        dialog.window?.setWindowAnimations(R.style.AkSheetAnimation)
        // The window has to give up the space the keyboard takes, or the sheet keeps its full
        // height and its fields sit behind the keyboard. The layout listener below reads the
        // window's height against the screen's to know the keyboard is up, and that reading is
        // only possible once the window actually resizes.
        dialog.window?.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE)
        // The dialog's window must be the screen, not something shorter that starts part way down:
        // measured on the frames, the window was 1857px tall starting at y=244, so it ended 181px
        // below the screen and the sheet - bottom-aligned inside it - had its button drawn off the
        // bottom of the display whatever the sheet's own height was.
        dialog.window?.setLayout(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.MATCH_PARENT
        )
        dialog.window?.navigationBarColor = SurfaceColors.SURFACE_1.getColor(requireActivity())
        parentActivity = activity as BaseActivity

        dialog.setOnShowListener {
            // Named so the next run can say whether this listener runs at all: the sheet has been
            // showing no state logs, and "never called" and "called and threw" look the same
            // without a line before the first thing that can throw.
            android.util.Log.i("AKSheet", "show listener entered")
            logOpenMotion()
            val sheetParent = view.parent as? View
            val found = sheetParent?.let { parent ->
                runCatching { BottomSheetBehavior.from(parent) }
                    .onFailure { android.util.Log.e("AKSheet", "no sheet behavior on this view", it) }
                    .getOrNull()
            }
            if (found == null) return@setOnShowListener
            behavior = found
            // follow the finger, then settle open or gone; never rest at a half-open bounce
            behavior.skipCollapsed = true
            behavior.isHideable = true
            // A tap on a field raised the keyboard, and the sheet fell back to its peek the moment
            // the keyboard took the bottom of the screen: the field was focused and typing went
            // into it, but it was under the keyboard where nobody could see it. Asking the sheet
            // to expand was not enough, because the collapsed position was still there to fall
            // into. While the keyboard is up the peek height is the space that is left, so there is
            // nowhere to collapse to, and the sheet is put back to expanded.
            // When the keyboard comes up the sheet is laid out at its peek height, which here is
            // just the header and the tabs: the pager below them measures to nothing and every
            // field disappears. Whatever asks for the collapse, the sheet goes straight back to
            // expanded, with a guard so a callback that keeps collapsing cannot loop.
            // The button is pinned under the scrolling content, so a sheet taller than the screen
            // puts the one action the panel exists for below the screen edge. The sheet itself
            // stays wrap_content - the design gives it 469.2dp and the device lays it out at
            // 470.5dp, which is right - so what is bounded is the scrolling area: the formats
            // scroll inside a list that never grows past the room the screen leaves for it.
            val sheet = sheetParent ?: return@setOnShowListener
            val contentView = view
            val boundScroll = {
                val scroll = contentView?.findViewById<androidx.core.widget.NestedScrollView>(R.id.sheet_scroll)
                // the rows' own height, not the scroll's: the scroll's height is what is being
                // decided here, so measuring it against itself is how six attempts failed
                val inner = scroll?.getChildAt(0)
                if (contentView != null && scroll != null && inner != null && inner.height > 0) {
                    val screenH = sheet.rootView.height.takeIf { it > 0 }
                        ?: resources.displayMetrics.heightPixels
                    // The room the panel has is what is left below where its top edge actually
                    // sits. The sheet's top is at y=685 on every frame whatever its height - the
                    // behavior pins it there - so a panel taller than 1920-685 = 1235px hangs off
                    // the bottom of the display with its button. 94% of the screen was the wrong
                    // number: it is 1804, and it is not where the sheet starts.
                    val loc = IntArray(2)
                    sheet.getLocationOnScreen(loc)
                    val cap = if (loc[1] in 1 until screenH) screenH - loc[1]
                    else (screenH * 0.94f).toInt()
                    // everything that is not the scrolling list: the handle, the mark and the
                    // title, the three sections' headers, and the button with its margins
                    val chrome = contentView.height - scroll.height
                    val room = (cap - chrome).coerceAtLeast(0)
                    val lp = scroll.layoutParams
                    if (lp != null && room > 0) {
                        val wanted = if (inner.height > room) room
                        else ViewGroup.LayoutParams.WRAP_CONTENT
                        if (lp.height != wanted) {
                            lp.height = wanted
                            scroll.layoutParams = lp
                        }
                    }
                    val button = contentView.findViewById<View>(R.id.bottomsheet_download_button)
                    android.util.Log.i(
                        "AKSheet",
                        "cap=$cap sheet=${sheet.height} content=${contentView.height} " +
                            "rows=${inner.height} scroll=${scroll.height} chrome=$chrome " +
                            "button=${button?.top}-${button?.bottom}"
                    )
                }
            }
            sheet.post { boundScroll() }
            contentView?.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> boundScroll() }

            var lastRestoreAt = 0L
            behavior.addBottomSheetCallback(object : BottomSheetBehavior.BottomSheetCallback() {
                override fun onStateChanged(bottomSheet: View, newState: Int) {
                    android.util.Log.i(
                        "AKSheet",
                        "state=" + newState + " peek=" + behavior.peekHeight +
                            " height=" + bottomSheet.height + " root=" + bottomSheet.rootView.height
                    )
                    if (newState == BottomSheetBehavior.STATE_COLLAPSED) {
                        // With the keyboard up the window is shorter than the sheet, and the peek
                        // it falls back to is the header and the tabs: the fields end up below the
                        // window, which is what a person sees too. The peek becomes the whole
                        // window, so there is no lower resting place left, and the sheet goes up.
                        val rootHeight = bottomSheet.rootView.height
                        if (rootHeight > 0 && rootHeight != behavior.peekHeight) {
                            behavior.peekHeight = rootHeight
                        }
                        val now = System.currentTimeMillis()
                        if (now - lastRestoreAt > 400L) {
                            lastRestoreAt = now
                            bottomSheet.post { behavior.state = BottomSheetBehavior.STATE_EXPANDED }
                        }
                    }
                }

                override fun onSlide(bottomSheet: View, slideOffset: Float) = Unit
            })

            // A dialog window is not resized by the keyboard, which is why the soft input mode made
            // no difference and the fields stayed behind it. A focus listener is no good either:
            // the field can already hold focus when it is tapped, so no focus change is reported.
            // And a layout listener does not fire for it, because the sheet's own bounds do not
            // change. So while this sheet is on screen it watches, three times a second: if a field
            // has focus and the keyboard reports a height, the sheet is lifted by it, so its bottom
            // ends where the keyboard begins and the field stays in sight.
            val watchKeyboard = object : Runnable {
                override fun run() {
                    if (!view.isAttachedToWindow) return
                    val ime = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        view.rootWindowInsets?.getInsets(android.view.WindowInsets.Type.ime())?.bottom ?: 0
                    } else {
                        0
                    }
                    val focused = view.findFocus()
                    val typing = focused is EditText
                    val wanted = if (typing && ime > 0) -ime.toFloat() else 0f
                    if (view.translationY != wanted) {
                        view.translationY = wanted
                        android.util.Log.i(
                            "AKSheet",
                            "keyboard ime=" + ime + " typing=" + typing + " translationY=" + wanted
                        )
                    }
                    // Lifting the sheet only helps if the window says how tall the keyboard is. If
                    // it says nothing, the field is brought to the top of the sheet instead, which
                    // is the part the keyboard cannot reach.
                    if (typing && ime == 0 && focused is View) {
                        val scroll = view as? androidx.core.widget.NestedScrollView
                        val topInSheet = runCatching {
                            val loc = IntArray(2)
                            focused.getLocationInWindow(loc)
                            val sheetLoc = IntArray(2)
                            view.getLocationInWindow(sheetLoc)
                            loc[1] - sheetLoc[1]
                        }.getOrDefault(-1)
                        if (scroll != null && topInSheet > 0) {
                            scroll.smoothScrollTo(0, topInSheet)
                            android.util.Log.i("AKSheet", "scrolled the field to " + topInSheet)
                        }
                    }
                    view.postDelayed(this, 300L)
                }
            }
            view.post(watchKeyboard)

            val basePeek = behavior.peekHeight
            // The sheet is measured at its peek height, and here that is the header and the tabs:
            // the pager below them measures to nothing, so with the keyboard up every field sits
            // below the window and nobody can see what they are typing. The window is resized for
            // the keyboard, so its height against the screen's height says when that has happened;
            // the peek then becomes the whole window and the sheet is put back to expanded.
            val screenHeight = resources.displayMetrics.heightPixels
            view.viewTreeObserver.addOnGlobalLayoutListener {
                if (!::behavior.isInitialized) return@addOnGlobalLayoutListener
                val rootHeight = view.rootView.height
                if (rootHeight <= 0) return@addOnGlobalLayoutListener
                val keyboardUp = rootHeight < screenHeight - screenHeight / 8
                if (keyboardUp) {
                    if (behavior.peekHeight != rootHeight) behavior.peekHeight = rootHeight
                    if (behavior.state != BottomSheetBehavior.STATE_EXPANDED) {
                        behavior.state = BottomSheetBehavior.STATE_EXPANDED
                    }
                } else if (basePeek > 0 && behavior.peekHeight != basePeek) {
                    behavior.peekHeight = basePeek
                }
                android.util.Log.i(
                    "AKSheet",
                    "layout root=" + rootHeight + " screen=" + screenHeight + " keyboardUp=" + keyboardUp +
                        " peek=" + behavior.peekHeight + " state=" + behavior.state
                )
            }
            val displayMetrics = DisplayMetrics()
            requireActivity().windowManager.defaultDisplay.getMetrics(displayMetrics)
            if(resources.getBoolean(R.bool.isTablet) || resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE){
                behavior.state = BottomSheetBehavior.STATE_EXPANDED
                behavior.peekHeight = displayMetrics.heightPixels
            }
        }

        updateItem = view.findViewById(R.id.update_item)
        groupHeaders[DownloadGroupsHost.VIDEO] = view.findViewById(R.id.group_header_video)
        groupHeaders[DownloadGroupsHost.AUDIO] = view.findViewById(R.id.group_header_audio)
        groupHeaders[DownloadGroupsHost.COMMAND] = view.findViewById(R.id.group_header_command)
        groupContainers[DownloadGroupsHost.VIDEO] = view.findViewById(R.id.group_container_video)
        groupContainers[DownloadGroupsHost.AUDIO] = view.findViewById(R.id.group_container_audio)
        groupContainers[DownloadGroupsHost.COMMAND] = view.findViewById(R.id.group_container_command)


        //loading shimmers
        shimmerLoading = view.findViewById(R.id.shimmer_loading_title)
        title = view.findViewById(R.id.bottom_sheet_title)
        shimmerLoadingSubtitle = view.findViewById(R.id.shimmer_loading_subtitle)
        subtitle = view.findViewById(R.id.bottom_sheet_subtitle)

        shimmerLoading.setOnClickListener {
            lifecycleScope.launch {
                resultViewModel.cancelUpdateItemData()
                (updateItem.parent as LinearLayout).visibility = View.VISIBLE
            }
        }


        var commandTemplateNr = 0
        lifecycleScope.launch{
            withContext(Dispatchers.IO){
                commandTemplateNr = commandTemplateViewModel.getTotalNumber()
                if (!Patterns.WEB_URL.matcher(result.url).matches()) commandTemplateNr++
                if(commandTemplateNr <= 0){
                    commandAvailable = false
                    setGroupEnabled(DownloadGroupsHost.COMMAND, false)
                }
            }
        }

        //check if the item has formats and its audio-only
        // a direct media link is one format with the sound inside it, so the audio group has no row
        // to list: one is added here, and only for that case (DirectMediaUtil says when)
        val formats = DirectMediaUtil.audioRowFor(result.url, result.formats)
        if (formats.size != result.formats.size) result.formats = formats
        var isAudioOnly = formats.isNotEmpty() && formats.none { !it.format_note.contains("audio") }
        if (isAudioOnly){
            videoAvailable = false
            setGroupEnabled(DownloadGroupsHost.VIDEO, false)
        }

        //remove outdated player url of 1hr so it can refetch it in the cut player
        if (result.creationTime > System.currentTimeMillis() - 3600000) result.urls = ""
        fragmentAdapter = DownloadGroupsHost(
            result,
            currentDownloadItem,
            nonSpecific = result.url.endsWith(".txt"),
            isIncognito = incognito
        )
        val groupContainers = intArrayOf(
            R.id.group_container_audio,
            R.id.group_container_video,
            R.id.group_container_command
        )
        // The default group goes in first so the sheet can paint, then the other two. Inflating all
        // three before the first frame is what the tab version never did, and the emulator did not
        // survive it: one screen at a time, in the order the person will look at them.
        // Attaching a surface while the sheet is still being set up puts a fragment transaction in
        // the middle of a layout pass, which is the other way this panel has been going wrong: the
        // same build renders it in one run and spins the device in the next. So the surfaces are
        // attached once the sheet has actually been laid out, not during setup.
        view.post {
            runCatching {
                fragmentAdapter.attach(
                    childFragmentManager,
                    groupContainers,
                    intArrayOf(DownloadGroupsHost.VIDEO)
                )
                tameGroupScrolls()
                buildFace()
            }.onFailure {
                // a face that fails to draw must say so; swallowing it is how the panel came out
                // blank twice without a single line in the log
                android.util.Log.e("AKFace", "face build failed", it)
            }
            runCatching {
                view.findViewById<View>(R.id.face_more_options).setOnClickListener { openMoreOptions() }
            }
        }

        view.post {
            tameGroupScrolls()

            // the audio group repeats the title and folder fields the video group already shows,
            // so only the video group carries them
            runCatching {
                val audioView = (fragmentAdapter.fragments[DownloadGroupsHost.AUDIO] as DownloadAudioFragment).requireView()
                listOf(R.id.title_textinput, R.id.author_textinput, R.id.outputPath, R.id.freespace).forEach {
                    audioView.findViewById<View>(it)?.visibility = View.GONE
                }
            }
            // a card inside a group means that group is the one being set up
            runCatching {
                (fragmentAdapter.fragments[DownloadGroupsHost.AUDIO] as DownloadAudioFragment).onGroupTouched = {
                    activateGroup(DownloadGroupsHost.AUDIO)
                }
            }
            runCatching {
                (fragmentAdapter.fragments[DownloadGroupsHost.VIDEO] as DownloadVideoFragment).onGroupTouched = {
                    activateGroup(DownloadGroupsHost.VIDEO)
                }
            }

            //check if the item is coming from a text file
            val isCommandOnly = (type == DownloadType.command && !Patterns.WEB_URL.matcher(result.url).matches())
            if (isCommandOnly){
                setGroupEnabled(DownloadGroupsHost.AUDIO, false)
                setGroupEnabled(DownloadGroupsHost.VIDEO, false)
                (updateItem.parent as LinearLayout).visibility = View.GONE
            }

            // Someone who opens the panel and taps Download without touching a group gets Auto and
            // best: the video group, which produces the best file the item can produce. An item that
            // cannot produce a video opens on the only group it has.
            when {
                isAudioOnly -> activateGroup(DownloadGroupsHost.AUDIO)
                isCommandOnly -> activateGroup(DownloadGroupsHost.COMMAND)
                else -> activateGroup(DownloadGroupsHost.VIDEO)
            }
            if (isAudioOnly && type == DownloadType.video) {
                Toast.makeText(context, getString(R.string.audio_only_item), Toast.LENGTH_SHORT).show()
            }
        }

        sharedPreferences.edit(commit = true) {
            putString("last_used_download_type",
                type.toString())
        }


        for (group in 0..2) {
            // A tap on the group that is already open closes it, and a tap on a closed one opens it
            // and makes it the active group. Either way the height moves over SHEET instead of the
            // formats appearing or vanishing under the finger, so a link with many formats does not
            // jump the sheet to a new length in one frame.
            groupHeaders[group]?.setOnClickListener {
                // the field, not the local int array of container ids that shadows it in this
                // function: this@ qualifies it, and without the qualification the compiler is right
                // to say an Int has no visibility
                val container = this@DownloadBottomSheetDialog.groupContainers[group]
                if (group == activeGroup && container?.visibility == View.VISIBLE) {
                    collapseGroup(group)
                } else {
                    expandGroup(group)
                    activateGroup(group, scroll = true)
                }
            }
        }


        val shownFields = sharedPreferences.getStringSet("modify_download_card", requireContext().resources.getStringArray(R.array.modify_download_card_values).toSet())!!.toList()

        val scheduleBtn = view.findViewById<MaterialButton>(R.id.bottomsheet_schedule_button)
        scheduleBtn.visibility = if(shownFields.contains("schedule")){
            View.VISIBLE
        }else{
            View.GONE
        }
        val download = view.findViewById<Button>(R.id.bottomsheet_download_button)


        scheduleBtn.setOnClickListener{
            UiUtil.showDatePicker(parentFragmentManager, sharedPreferences) {
                lifecycleScope.launch {
                    resultViewModel.cancelUpdateItemData()
                    resultViewModel.cancelUpdateFormatsItemData()
                }

                scheduleBtn.isEnabled = false
                download.isEnabled = false
                val item: DownloadItem = getDownloadItem()
                item.status = DownloadRepository.Status.Scheduled.toString()
                item.downloadStartTime = it.timeInMillis
                if (item.videoPreferences.alsoDownloadAsAudio){
                    val itemsToQueue = mutableListOf<DownloadItem>()
                    itemsToQueue.add(item)

                    getAlsoAudioDownloadItem(finished = { audioDownloadItem ->
                        audioDownloadItem.downloadStartTime = it.timeInMillis
                        audioDownloadItem.status = DownloadRepository.Status.Scheduled.toString()
                        itemsToQueue.add(audioDownloadItem)

                        lifecycleScope.launch {
                            val result = withContext(Dispatchers.IO){
                                downloadViewModel.queueDownloads(itemsToQueue, ignoreDuplicates)
                            }

                            if (result.message.isNotBlank()){
                                Toast.makeText(requireContext(), result.message, Toast.LENGTH_LONG).show()
                            }

                            withContext(Dispatchers.Main){
                                handleDuplicatesAndDismiss(result.duplicateDownloadIDs)
                            }
                        }
                    })
                }else{
                    lifecycleScope.launch {
                        val result = withContext(Dispatchers.IO){
                            downloadViewModel.queueDownloads(listOf(item), ignoreDuplicates)
                        }

                        if (result.message.isNotBlank()){
                            Toast.makeText(requireContext(), result.message, Toast.LENGTH_LONG).show()
                        }

                        withContext(Dispatchers.Main){
                            handleDuplicatesAndDismiss(result.duplicateDownloadIDs, result.message)
                        }
                    }
                }

            }
        }
        download!!.setOnClickListener { startDownload() }

        download.setOnLongClickListener {
            val dd = MaterialAlertDialogBuilder(requireContext())
            dd.setTitle(getString(R.string.save_for_later))
            dd.setNegativeButton(getString(R.string.cancel)) { dialogInterface: DialogInterface, _: Int -> dialogInterface.cancel() }
            dd.setPositiveButton(getString(R.string.ok)) { _: DialogInterface?, _: Int ->
                lifecycleScope.launch(Dispatchers.IO){
                    downloadViewModel.putToSaved(getDownloadItem())
                    dismiss()
                }
            }
            dd.show()
            true
        }

        // The render has no link row under the button: the URL is one of the fields behind More
        // options, so the face stays a face. The button is kept in the layout and never shown on
        // this panel, because the main app's download card still uses it.
        val link = view.findViewById<Button>(R.id.bottom_sheet_link)
        link.visibility = if (activity is ShareActivity) {
            View.GONE
        } else if (shownFields.contains("url")) {
            View.VISIBLE
        } else {
            View.GONE
        }

        if (Patterns.WEB_URL.matcher(result.url).matches()){
            link.text = result.url
            link.setOnClickListener{
                UiUtil.openLinkIntent(requireContext(), result.url)
            }
            link.setOnLongClickListener{
                UiUtil.copyLinkToClipBoard(requireContext(), result.url)
                true
            }

            //if auto-update after the card is open is off
            if (result.title.isEmpty() && currentDownloadItem == null && sharedPreferences.getBoolean("quick_download", false)) {
                (updateItem.parent as LinearLayout).visibility = View.VISIBLE
                updateItem.setOnClickListener {
                    (updateItem.parent as LinearLayout).visibility = View.GONE
                    initUpdateData()
                }
            }else{
                (updateItem.parent as LinearLayout).visibility = View.GONE
            }

        }else{
            link.visibility = View.GONE
            (updateItem.parent as LinearLayout).visibility = View.GONE
        }

        val incognitoBtn = view.findViewById<Button>(R.id.bottomsheet_incognito)
        incognitoBtn.alpha = if (incognito) 1f else 0.3f
        incognitoBtn.setOnClickListener {
            if (incognito) {
                it.alpha = 0.3f
            }else{
                it.alpha = 1f
            }

            incognito = !incognito
            fragmentAdapter.isIncognito = incognito
            val onOff = if (incognito) getString(R.string.ok) else getString(R.string.disabled)
            Snackbar.make(incognitoBtn, "${getString(R.string.incognito)}: $onOff", Snackbar.LENGTH_SHORT).show()
        }


        //update in the background if there is no data
        if (!disableUpdateData) {
            if(result.title.isEmpty() && currentDownloadItem == null && !sharedPreferences.getBoolean("quick_download", false) && type != DownloadType.command){
                // The share panel does not start the engine on the way in. yt-dlp runs when the
                // person asks for the row or when the download starts, never just because a sheet
                // opened over another app: that start is what took the emulator down at the panel.
                if (activity !is ShareActivity) initUpdateData()
            }else {
                val usingGenericFormatsOrEmpty = result.formats.isEmpty() || result.formats.any { it.format_note.contains("ytdlnisgeneric") }
                if (usingGenericFormatsOrEmpty && sharedPreferences.getBoolean("update_formats", false) && !sharedPreferences.getBoolean("quick_download", false)){
                    initUpdateFormats(result)
                }
            }
        }

        lifecycleScope.launch {
            resultViewModel.uiState.collectLatest { res ->
                if (res.errorMessage != null){
                    // the raw text is the record, so it is logged with its stage; what the screen
                    // shows is one sentence a person can repeat back
                    android.util.Log.w(
                        "AKERROR",
                        "stage=formats host=${runCatching { java.net.URI(result.url).host }.getOrNull()} reason=${com.ak.grab.util.AkError.firstLine(res.errorMessage)}"
                    )
                    faceError = com.ak.grab.util.AkError.human(res.errorMessage, "formats")
                    runCatching { buildFace() }.onFailure {
                        android.util.Log.e("AKFace", "face rebuild after a format error failed", it)
                    }
                    kotlin.runCatching {
                        UiUtil.handleNoResults(requireActivity(), res.errorMessage!!,
                            url = result.url,
                            continueAnyway =  true,
                            continued = {},
                            cookieFetch = {
                                val myIntent = Intent(requireContext(), WebViewActivity::class.java)
                                myIntent.putExtra("url", "https://${URL(result.url).host}")
                                cookiesFetchedResultLauncher.launch(myIntent)
                            },
                            closed = {
                                dismiss()
                            }
                        )
                    }

                    resultViewModel.uiState.update {it.copy(errorMessage  = null) }
                }
            }
        }

        lifecycleScope.launch {
            resultViewModel.updatingData.collectLatest {
                kotlin.runCatching {
                    if (it){
                        title.visibility = View.GONE
                        subtitle.visibility = View.GONE
                        shimmerLoading.visibility = View.VISIBLE
                        shimmerLoadingSubtitle.visibility = View.VISIBLE
                        shimmerLoading.startShimmer()
                        shimmerLoadingSubtitle.startShimmer()
                        (updateItem.parent as LinearLayout).visibility = View.GONE
                    }else{
                        title.visibility = View.VISIBLE
                        subtitle.visibility = View.VISIBLE
                        shimmerLoading.visibility = View.GONE
                        shimmerLoadingSubtitle.visibility = View.GONE
                        shimmerLoading.stopShimmer()
                        shimmerLoadingSubtitle.stopShimmer()
                    }
                }
            }
        }

        lifecycleScope.launch {
            resultViewModel.updatingFormats.collectLatest {
                kotlin.runCatching {
                    if (it){
                        delay(500)
                        runCatching {
                            (fragmentAdapter.fragments[0] as DownloadAudioFragment).apply {
                                view?.findViewById<LinearProgressIndicator>(R.id.format_loading_progress)?.apply {
                                    isVisible = true
                                    isClickable = true
                                    setOnClickListener {
                                        lifecycleScope.launch {
                                            resultViewModel.cancelUpdateFormatsItemData()
                                        }
                                    }
                                }
                            }
                        }
                        runCatching {
                            (fragmentAdapter.fragments[1] as DownloadVideoFragment).apply {
                                view?.findViewById<LinearProgressIndicator>(R.id.format_loading_progress)?.apply {
                                    isVisible = true
                                    isClickable = true
                                    setOnClickListener {
                                        lifecycleScope.launch {
                                            resultViewModel.cancelUpdateFormatsItemData()
                                        }
                                    }
                                }
                            }
                        }
                    }else{
                        runCatching {
                            (fragmentAdapter.fragments[0] as DownloadAudioFragment).apply {
                                view?.findViewById<LinearProgressIndicator>(R.id.format_loading_progress)?.apply {
                                    isVisible = false
                                    isClickable = false
                                }
                            }
                        }
                        runCatching {
                            (fragmentAdapter.fragments[1] as DownloadVideoFragment).apply {
                                view?.findViewById<LinearProgressIndicator>(R.id.format_loading_progress)?.apply {
                                    isVisible = false
                                    isClickable = false
                                }
                            }
                        }
                    }
                }
            }
        }

        lifecycleScope.launch {
            resultViewModel.updateResultData.collectLatest { result ->
                if (result == null) return@collectLatest
                kotlin.runCatching {
                    lifecycleScope.launch(Dispatchers.Main) {
                        if (result.size == 1 && result[0] != null) {
                            val res = result[0]!!
                            fragmentAdapter.setResultItem(res)

                            title.visibility = View.VISIBLE
                            subtitle.visibility = View.VISIBLE
                            shimmerLoading.visibility = View.GONE
                            shimmerLoadingSubtitle.visibility = View.GONE
                            shimmerLoading.stopShimmer()
                            shimmerLoadingSubtitle.stopShimmer()

                            showHeader(res)
                            val usingGenericFormatsOrEmpty = res.formats.isEmpty() || res.formats.any { it.format_note.contains("ytdlnisgeneric") }
                            downloadCardViewModel.setResultItem(res)
                            if (usingGenericFormatsOrEmpty && sharedPreferences.getBoolean("update_formats", false)){
                                initUpdateFormats(res)
                            }

                        }else if (result.size > 1) {
                            //open multi download card instead
                            if (activity is ShareActivity){
                                findNavController().navigate(R.id.action_downloadBottomSheetDialog_to_selectPlaylistItemsDialog, bundleOf(
                                    Pair("resultIDs", result.map { it!!.id }.toLongArray()),
                                ))
                            }else{
                                dismiss()
                            }
                        }

                        resultViewModel.updateResultData.emit(null)
                    }

                }
            }
        }

        lifecycleScope.launch {
            launch{
                downloadViewModel.alreadyExistsUiState.collectLatest { res ->
                    if (res.isNotEmpty() && activity is ShareActivity){
                        withContext(Dispatchers.Main){
                            val bundle = bundleOf(
                                Pair("duplicates", ArrayList(res))
                            )
                            delay(500)
                            findNavController().navigate(R.id.action_downloadBottomSheetDialog_to_downloadsAlreadyExistDialog2, bundle)
                        }
                        downloadViewModel.alreadyExistsUiState.value = mutableListOf()
                    }
                }
            }
        }

        showHeader(result)

        // The formats load after the panel is on screen, never before it: starting the engine on
        // the way in is what took the emulator down. The sections are already drawn, so the rows
        // fill in where the placeholder was, with no tap.
        view.postDelayed({
            if (!isAdded || view == null) return@postDelayed
            if (result.formats.isNotEmpty()) return@postDelayed
            faceLoading = true
            buildFace()
            initUpdateFormats(result)
        }, 500)

        // the fetch can end without a list (no network, a page it cannot read); the section says
        // so instead of spinning for ever
        lifecycleScope.launch {
            resultViewModel.updatingFormats.collect { updating ->
                // A fetch can start from the setup path, before anything asks for a row, and that
                // path never set the loading flag: the ring stayed hidden for the whole fetch and
                // only the ladder's own placeholder moved. The flag follows the fetch itself now,
                // whichever path started it.
                if (updating && !faceLoading) {
                    faceLoading = true
                    buildFace()
                } else if (!updating && faceLoading) {
                    faceLoading = false
                    buildFace()
                }
            }
        }

        lifecycleScope.launch {
            resultViewModel.updateFormatsResultData.collectLatest { formats ->
                if (formats == null) return@collectLatest
                // the face is rebuilt below, and it reads result.formats: assigning afterwards
                // rebuilt it with the old, empty list, which is why the rows stayed placeholders
                // after a fetch that had in fact succeeded
                val shown = DirectMediaUtil.audioRowFor(result.url, formats)
                if (shown.isNotEmpty()) result.formats = shown
                android.util.Log.i("AKFace", "formats arrived: ${formats.size}")
                kotlin.runCatching {
                    isAudioOnly = shown.isNotEmpty() && shown.none { !it.format_note.contains("audio") }
                    if (isAudioOnly){
                        videoAvailable = false
                        setGroupEnabled(DownloadGroupsHost.VIDEO, false)
                        Toast.makeText(context, getString(R.string.audio_only_item), Toast.LENGTH_SHORT).show()
                        activateGroup(DownloadGroupsHost.AUDIO)
                    }

                    lifecycleScope.launch {
                        withContext(Dispatchers.Main){
                            runCatching {
                                val f1 = fragmentAdapter.fragments[0] as DownloadAudioFragment
                                val resultItem = downloadViewModel.createResultItemFromDownload(f1.downloadItem)
                                resultItem.formats = formats
                                fragmentAdapter.setResultItem(resultItem)
                                f1.view?.findViewById<LinearProgressIndicator>(R.id.format_loading_progress)?.visibility = View.GONE
                            }
                            runCatching {
                                val f1 = fragmentAdapter.fragments[1] as DownloadVideoFragment
                                val resultItem = downloadViewModel.createResultItemFromDownload(f1.downloadItem)
                                resultItem.formats = formats
                                fragmentAdapter.setResultItem(resultItem)
                                f1.view?.findViewById<LinearProgressIndicator>(R.id.format_loading_progress)?.visibility = View.GONE
                            }
                            faceLoading = false
                            runCatching { buildFace() }
                        }

                        if (formats.isNotEmpty()){
                            result.formats = formats
                        }
                        resultViewModel.updateFormatsResultData.emit(null)
                    }
                }
            }
        }
    }

    private var cookiesFetchedResultLauncher = registerForActivityResult(
        ActivityResultContracts.StartActivityForResult()
    ) { result ->
        if (result.resultCode == Activity.RESULT_OK) {
            sharedPreferences.edit().putBoolean("use_cookies", true).apply()
            updateItem.isVisible = true
            initUpdateData()
        }
    }

    /**
     * One scroll, not four. Each surface brought its own NestedScrollView from the tab days; left
     * alone they are scroll containers inside a scroll container, which is how a sheet stops
     * answering. The sheet owns the scrolling now, so theirs is off and they wrap.
     */
    private fun tameGroupScrolls() {
        fragmentAdapter.fragments.forEach { fragment ->
            runCatching {
                val root = fragment.requireView() as? androidx.core.widget.NestedScrollView ?: return@runCatching
                root.apply {
                    isNestedScrollingEnabled = false
                    isFillViewport = false
                    overScrollMode = View.OVER_SCROLL_NEVER
                    layoutParams = layoutParams.apply { height = ViewGroup.LayoutParams.WRAP_CONTENT }
                }
                // Each surface's own layout says match_parent, which is a measure loop once the
                // scroll view around it is wrap_content: the child reports the parent's height, the
                // parent grows to fit it, and it measures again. The log of the death is that loop,
                // AutofillManager re-registering the same fields with a new view id on every pass.
                (root.getChildAt(0))?.let { content ->
                    content.layoutParams = content.layoutParams.apply {
                        height = ViewGroup.LayoutParams.WRAP_CONTENT
                    }
                }
            }
        }
    }

    // true from the moment a person asks for a format list until it arrives, so the section shows
    // that it is loading in place instead of snapping back to its empty state
    private var faceLoading = false

    // what the format fetch said when it failed, shown in the section instead of an empty box
    private var faceError: String? = null

    /**
     * Draws what the person actually chooses from: the item, Auto and best, video, audio, and the
     * way into everything else. The surfaces behind it keep the download state; their own views
     * stay off the face, so the fields that belong in More options are not on it.
     */
    /**
     * The header says what the item is: the title when there is one, the link's own name until the
     * fetch brings a better one, and a meta line of duration and site.
     */
    private fun showHeader(item: ResultItem) {
        // the video's own picture when the link has one, the play glyph when it does not
        (view?.findViewById<ImageView>(R.id.face_thumb))?.let { thumb ->
            if (item.thumb.isNotBlank()) {
                thumb.setPadding(0, 0, 0, 0)
                thumb.scaleType = ImageView.ScaleType.CENTER_CROP
                thumb.loadThumbnail(false, item.thumb)
            }
        }
        (title as? TextView)?.text = item.title.ifBlank {
            item.url.substringAfterLast('/').ifBlank { item.url }
        }
        // The render reads "3:33 · youtube.com": the length, then where the link came from. A
        // direct file link has no website and no length, and used to fall back to the whole URL;
        // the host is what that line is for, so it is derived when the field is empty.
        val source = item.website.ifBlank {
            runCatching { java.net.URI(item.url).host?.removePrefix("www.") ?: "" }.getOrDefault("")
        }
        val meta = listOf(item.duration, source)
            .filter { it.isNotBlank() }
            .joinToString(" \u00b7 ")
        (subtitle as? TextView)?.text = meta.ifBlank { item.url }
    }

    private fun buildFace() {
        val container = view?.findViewById<LinearLayout>(R.id.face_sections) ?: return
        val videoFragment = fragmentAdapter.fragments.getOrNull(DownloadGroupsHost.VIDEO) as? DownloadVideoFragment
        val audioFragment = fragmentAdapter.fragments.getOrNull(DownloadGroupsHost.AUDIO) as? DownloadAudioFragment
        val formats = result.formats

        // Only the group the sheet opened with has been attached; the others have no download item
        // until someone asks for them, and reading one throws. The face has to draw before they
        // exist, so every read here is allowed to come back empty instead of taking the sheet down.
        val videoItem = runCatching { videoFragment?.downloadItem }.getOrNull()
        val audioItem = runCatching { audioFragment?.downloadItem }.getOrNull()
        if (autoFormat == null) autoFormat = videoItem?.format
        // the chosen format reaches the group's item the moment that item exists
        chosenFormat?.let { chosen ->
            val target = if (activeGroup == DownloadGroupsHost.AUDIO) audioItem else videoItem
            runCatching {
                if (target != null && target.format?.format_id != chosen.format_id) target.format = chosen
            }
        }
        val selectedId = chosenFormat?.format_id ?: if (activeGroup == DownloadGroupsHost.AUDIO) {
            audioItem?.format?.format_id
        } else {
            videoItem?.format?.format_id
        }

        // the ring is the panel's only loading indicator: it turns while the formats are on
        // their way and stops the moment the ladder arrives
        (view?.findViewById<AkSpinRing>(R.id.face_mark_ring))?.let { ring ->
            val spinning = faceLoading || resultViewModel.updatingFormats.value
            android.util.Log.i(
                "AKFace",
                "ring spinning=$spinning faceLoading=$faceLoading updating=${resultViewModel.updatingFormats.value}"
            )
            ring.visibility = if (spinning) View.VISIBLE else View.INVISIBLE
            ring.setSpinning(spinning)

            // the scene under the link: it reports the same work the ring does, in the app's own
            // pixels, and only when the wait is long enough to be worth watching. The rate comes from
            // the rows that have arrived, so the fall is a readout of the fetch and not a decoration.
            (view?.findViewById<AkGrabLoader>(R.id.ak_grab_loader))?.let { loader ->
                if (spinning) {
                    val rows = formats.size.coerceIn(0, 12)
                    loader.setRate(0.12f + rows / 12f)
                    if (loader.visibility != View.VISIBLE) {
                        loader.postDelayed({
                            val stillBusy = faceLoading || resultViewModel.updatingFormats.value
                            if (stillBusy && isAdded) {
                                loader.visibility = View.VISIBLE
                                loader.start()
                            }
                        }, 350)
                    }
                } else {
                    loader.stop()
                    loader.visibility = View.GONE
                }
            }
        }

        DownloadFace.render(
            requireContext(),
            container,
            formats,
            autoFormat,
            selectedId,
            loading = faceLoading || resultViewModel.updatingFormats.value,
            error = faceError,
            onLoad = { faceError = null; faceLoading = true; initUpdateFormats(result); buildFace() }
        ) { chosen ->
            // The fragment for a group is read again after activating it, not taken from the values
            // above: those are null until the group has been attached, and a tap on a row in a group
            // the sheet did not open with used to write its format into nothing. The row then looked
            // unselectable - run 53050751546 tapped the audio row and the next dump still had AUTO
            // selected, so the download came back with the picture in it.
            chosenFormat = chosen
            when {
                chosen == null -> {
                    activateGroup(DownloadGroupsHost.VIDEO)
                    autoFormat?.let { auto ->
                        runCatching {
                            (fragmentAdapter.fragments.getOrNull(DownloadGroupsHost.VIDEO)
                                as? DownloadVideoFragment)?.downloadItem?.format = auto
                        }
                    }
                }
                DownloadFace.videoFormats(formats).any { it.format_id == chosen.format_id } -> {
                    activateGroup(DownloadGroupsHost.VIDEO)
                    runCatching {
                        (fragmentAdapter.fragments.getOrNull(DownloadGroupsHost.VIDEO)
                            as? DownloadVideoFragment)?.downloadItem?.format = chosen
                    }
                }
                else -> {
                    activateGroup(DownloadGroupsHost.AUDIO)
                    runCatching {
                        (fragmentAdapter.fragments.getOrNull(DownloadGroupsHost.AUDIO)
                            as? DownloadAudioFragment)?.downloadItem?.format = chosen
                    }
                }
            }
            buildFace()
            // the audio group's item is made in a coroutine, so one more render a moment later is
            // what makes the chosen row and the item agree
            view?.postDelayed({ runCatching { buildFace() } }, 400)
        }
        runCatching { updateFaceSummary() }
    }

    private fun updateFaceSummary() {
        val summary = view?.findViewById<TextView>(R.id.face_more_options_summary) ?: return
        // the render's line is the list of what lives behind More options, not the item's title
        summary.text = getString(R.string.ak_more_options_summary)
    }


    /**
     * The one place a download starts from this sheet: the DOWNLOAD button and the START DOWNLOAD
     * button on the More options screen both call this, so the queue call, the duplicate handling
     * and the also-download-as-audio branch exist once. Behaviour is unchanged from the handler
     * that used to sit inline in [onCreateView]; the two buttons it disables are looked up here
     * because they are not in scope any more.
     */
    fun startDownload() {
        val downloadButton = view?.findViewById<Button>(R.id.bottomsheet_download_button)
        val scheduleButton = view?.findViewById<MaterialButton>(R.id.bottomsheet_schedule_button)
        lifecycleScope.launch {
            resultViewModel.cancelUpdateItemData()
            resultViewModel.cancelUpdateFormatsItemData()
            scheduleButton?.isEnabled = false
            downloadButton?.isEnabled = false
            // The engine is copied out of the APK on first launch and the sheet can be used before
            // that copy finishes. Waiting here is what keeps a new install's first press from
            // failing with a zipimport error; the button says what it is waiting for.
            val buttonText = downloadButton?.text
            if (!RuntimeManager.initialized) {
                downloadButton?.text = getString(R.string.ak_engine_preparing)
            }
            val ready = RuntimeManager.awaitReady()
            downloadButton?.text = buttonText
            if (!ready) {
                com.ak.grab.ui.home.AkPendingRow.clear(reason = "not-ready")
                downloadButton?.isEnabled = true
                scheduleButton?.isEnabled = true
                Toast.makeText(requireContext(), R.string.ak_engine_missing, Toast.LENGTH_LONG).show()
                return@launch
            }
            val item: DownloadItem = getDownloadItem()
            // The press shows itself: the home queue draws one provisional row at zero percent from
            // this, before any database row exists (#14 of the fifteen). It is taken down the moment
            // the row it stands for arrives, or here, when the queue refuses the link.
            com.ak.grab.ui.home.AkPendingRow.publish(item.url, item.title)
            if (item.videoPreferences.alsoDownloadAsAudio){
                val itemsToQueue = mutableListOf<DownloadItem>()
                itemsToQueue.add(item)

                getAlsoAudioDownloadItem(finished = {
                    itemsToQueue.add(it)

                    lifecycleScope.launch {
                        val result = withContext(Dispatchers.IO) {
                            downloadViewModel.queueDownloads(itemsToQueue, ignoreDuplicates)
                        }
                        if (result.message.isNotBlank() || result.duplicateDownloadIDs.isNotEmpty()) {
                            com.ak.grab.ui.home.AkPendingRow.clear(item.url, "refused")
                        }
                        withContext(Dispatchers.Main){
                            handleDuplicatesAndDismiss(result.duplicateDownloadIDs)
                        }
                    }
                })
            }else{
                val result = withContext(Dispatchers.IO) {
                    downloadViewModel.queueDownloads(listOf(item), ignoreDuplicates)
                }
                // a refusal is not a download: the provisional row goes rather than sitting at zero
                // over a link the app already said no to
                if (result.message.isNotBlank() || result.duplicateDownloadIDs.isNotEmpty()) {
                    com.ak.grab.ui.home.AkPendingRow.clear(item.url, "refused")
                }
                handleDuplicatesAndDismiss(result.duplicateDownloadIDs, result.message)
            }
        }
    }

    private fun openMoreOptions() {
        // The row stays tappable until the sheet covers it, and a second tap in that window stacked a
        // second copy of the sheet - three of them in one dump when a test pressed repeatedly. The tag
        // is the guard, and showNow puts the fragment in place before the next tap can land.
        if (parentFragmentManager.findFragmentByTag(MORE_OPTIONS_TAG) != null) return
        val item = getDownloadItem()
        val listener = object : ConfigureDownloadBottomSheetDialog.OnDownloadItemUpdateListener {
            override fun onDownloadItemUpdate(item: DownloadItem) {
                val videoFragment = fragmentAdapter.fragments[DownloadGroupsHost.VIDEO] as? DownloadVideoFragment
                val audioFragment = fragmentAdapter.fragments[DownloadGroupsHost.AUDIO] as? DownloadAudioFragment
                if (activeGroup == DownloadGroupsHost.AUDIO) {
                    audioFragment?.downloadItem?.apply {
                        title = item.title
                        downloadPath = item.downloadPath
                        container = item.container
                    }
                } else {
                    videoFragment?.downloadItem?.apply {
                        title = item.title
                        downloadPath = item.downloadPath
                        container = item.container
                    }
                }
                runCatching { updateFaceSummary() }
            }
        }
        MoreOptionsBottomSheetDialog(item, object : MoreOptionsBottomSheetDialog.Listener {
            override fun onItemChanged(changed: DownloadItem) {
                listener.onDownloadItemUpdate(changed)
            }

            override fun onStartDownload() {
                // the one start path, not a copy of it
                startDownload()
            }
        }).showNow(parentFragmentManager, MORE_OPTIONS_TAG)
    }

    /** Marks the group that a tap on Download will download from. */
    /** Builds a surface the first time it is asked for, instead of all three at open. */
    private fun ensureGroupAttached(group: Int) {
        if (group == DownloadGroupsHost.VIDEO) return
        runCatching {
            fragmentAdapter.attach(
                childFragmentManager,
                intArrayOf(
                    R.id.group_container_audio,
                    R.id.group_container_video,
                    R.id.group_container_command
                ),
                intArrayOf(group)
            )
            tameGroupScrolls()
        }
    }

    /**
     * A group's formats slide away instead of vanishing: the container's height goes to nothing over
     * [AkMotion.SHEET] and only then is it hidden, so the sheet shortens in one movement rather than
     * in a jump. The container's own height is put back to wrap_content afterwards, because a fixed
     * height would stop the formats from ever laying themselves out again.
     */
    private fun collapseGroup(group: Int) {
        val container = groupContainers[group] ?: return
        if (container.visibility != View.VISIBLE) return
        val height = container.height
        if (height <= 0) {
            container.visibility = View.GONE
            return
        }
        android.animation.ValueAnimator.ofInt(height, 0).apply {
            duration = AkMotion.SHEET
            interpolator = AkMotion.HARD
            addUpdateListener { animator ->
                container.layoutParams = container.layoutParams.also {
                    it.height = animator.animatedValue as Int
                }
                container.requestLayout()
            }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: android.animation.Animator) {
                    container.visibility = View.GONE
                    container.layoutParams = container.layoutParams.also {
                        it.height = android.view.ViewGroup.LayoutParams.WRAP_CONTENT
                    }
                    container.requestLayout()
                }
            })
            start()
        }
    }

    /** The other half: the container is measured first, then its height grows from nothing over SHEET. */
    private fun expandGroup(group: Int) {
        val container = groupContainers[group] ?: return
        if (container.visibility == View.VISIBLE) return
        container.layoutParams = container.layoutParams.also {
            it.height = android.view.ViewGroup.LayoutParams.WRAP_CONTENT
        }
        container.visibility = View.VISIBLE
        container.post {
            val target = container.measuredHeight
            if (target <= 0) return@post
            android.animation.ValueAnimator.ofInt(0, target).apply {
                duration = AkMotion.SHEET
                interpolator = AkMotion.HARD
                addUpdateListener { animator ->
                    container.layoutParams = container.layoutParams.also {
                        it.height = animator.animatedValue as Int
                    }
                    container.requestLayout()
                }
                addListener(object : android.animation.AnimatorListenerAdapter() {
                    override fun onAnimationEnd(animation: android.animation.Animator) {
                        container.layoutParams = container.layoutParams.also {
                            it.height = android.view.ViewGroup.LayoutParams.WRAP_CONTENT
                        }
                        container.requestLayout()
                    }
                })
                start()
            }
        }
    }

    private fun activateGroup(group: Int, scroll: Boolean = false) {
        if (group == DownloadGroupsHost.COMMAND && !commandAvailable) {
            showCommandUnavailable()
            return
        }
        ensureGroupAttached(group)
        activeGroup = if (group == DownloadGroupsHost.VIDEO && !videoAvailable) {
            Toast.makeText(context, getString(R.string.audio_only_item), Toast.LENGTH_SHORT).show()
            DownloadGroupsHost.AUDIO
        } else {
            group
        }

        for (i in 0..2) {
            groupHeaders[i]?.setTextColor(
                androidx.core.content.ContextCompat.getColor(
                    requireContext(),
                    if (i == activeGroup) R.color.ak_yellow else R.color.ak_dim
                )
            )
        }
        if (scroll) {
            (view as? androidx.core.widget.NestedScrollView)?.smoothScrollTo(0, groupHeaders[activeGroup]?.top ?: 0)
        }
        runCatching {
            sharedPreferences.edit(commit = true) {
                putString("last_used_download_type",
                    listOf(DownloadType.audio, DownloadType.video, DownloadType.command)[activeGroup].toString())
            }
            fragmentAdapter.updateWhenSwitching(activeGroup)
        }
    }

    private fun setGroupEnabled(group: Int, enabled: Boolean) {
        groupHeaders[group]?.apply {
            isEnabled = enabled
            alpha = if (enabled) 1f else 0.3f
        }
        groupContainers[group]?.apply {
            alpha = if (enabled) 1f else 0.3f
        }
    }

    private fun showCommandUnavailable() {
        val s = Snackbar.make(view, getString(R.string.add_template_first), Snackbar.LENGTH_LONG)
        val snackbarView: View = s.view
        val snackTextView = snackbarView.findViewById<View>(com.google.android.material.R.id.snackbar_text) as TextView
        snackTextView.maxLines = 9999999
        s.setAction(R.string.new_template){
            UiUtil.showCommandTemplateCreationOrUpdatingSheet(
                item = null, context = requireActivity(), lifeCycle = this@DownloadBottomSheetDialog, commandTemplateViewModel = commandTemplateViewModel,
                newTemplate = {
                    commandAvailable = true
                    setGroupEnabled(DownloadGroupsHost.COMMAND, true)
                    activateGroup(DownloadGroupsHost.COMMAND, scroll = true)
                },
                dismissed = {

                }
            )
        }
        s.show()
    }

    private fun getDownloadItem(selectedTabPosition: Int = activeGroup) : DownloadItem {
        // the harness reads this line to prove which group a download came from, default included
        android.util.Log.i("AKGRAB_GROUP", "download from group=$selectedTabPosition")
        return fragmentAdapter.getDownloadItem(selectedTabPosition)
    }

    private fun getAlsoAudioDownloadItem(finished: (it: DownloadItem) -> Unit) {
        try {
            val ff = fragmentAdapter.fragments[0] as DownloadAudioFragment
            getDownloadItem(1).videoPreferences.audioFormatIDs.apply {
                if (this.isNotEmpty()) {
                    ff.updateSelectedAudioFormat(this.first())
                }
            }
            finished(ff.downloadItem)
        }catch (e: Exception){
            val fragmentLifecycleCallback = object:
                FragmentManager.FragmentLifecycleCallbacks() {

                override fun onFragmentStarted(fm: FragmentManager, f: Fragment) {
                    fragmentManager?.unregisterFragmentLifecycleCallbacks(this)
                    val ff = (f as DownloadAudioFragment)
                    ff.requireView().post {
                        ff.updateSelectedAudioFormat(getDownloadItem(1).videoPreferences.audioFormatIDs.first())
                        finished(ff.downloadItem)
                    }
                    super.onFragmentStarted(fm, f)
                }


            }

            fragmentManager?.registerFragmentLifecycleCallbacks(fragmentLifecycleCallback, true)
            activateGroup(DownloadGroupsHost.AUDIO, scroll = true)
        }
    }

    private fun initUpdateData() {
        kotlin.runCatching {
            if (result.url.isBlank()) {
                dismiss()
                return
            }
            if (resultViewModel.updatingData.value) return

            lifecycleScope.launch(Dispatchers.IO) {
                resultViewModel.updateItemData(result)
            }
        }
    }

    private fun initUpdateFormats(res: ResultItem){
        kotlin.runCatching {
            if (resultViewModel.updatingFormats.value) return
            CoroutineScope(SupervisorJob()).launch(Dispatchers.IO) {
                resultViewModel.updateFormatItemData(res)
            }
        }
    }

    override fun onStart() {
        super.onStart()
        // Set here as well as in setupDialog, because the dialog sets its own mode when it starts
        // and overwrites the one from setup: the window has to give up the keyboard's space, or
        // the sheet keeps its full height and the keyboard covers the fields that are being typed
        // into. The log says which mode actually took.
        dialog?.window?.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE)
        android.util.Log.i(
            "AKSheet",
            "onStart softInputMode=" + Integer.toHexString(dialog?.window?.attributes?.softInputMode ?: 0)
        )
        // The DOWNLOAD button is pinned to the bottom of the sheet, and on a phone with a
        // navigation bar the sheet's bottom edge is under it: on a link with many formats the
        // sheet grows to its maximum and the bar sits on the button's lower half. Padding the
        // root by the bar's height lifts the button clear without moving anything else.
        val root = view ?: return
        // A ceiling on the scrolling list, in pixels of this screen. Without it the list measures
        // itself at its full content height, the sheet's root grows with it, and the DOWNLOAD
        // button's bottom-to-parent constraint lands past the sheet's own bottom edge: the button is
        // then not below the fold but out of the view tree, invisible to a dump and unreachable by a
        // thumb. Run 52864673512 proved that on a real YouTube link with eight formats at 1080x1920 -
        // there was no DOWNLOAD node at all. 0dp plus constraintHeight_default="wrap" in the layout
        // means "content height, up to this ceiling"; the ceiling is the part the layout cannot know.
        runCatching {
            val scroll = root.findViewById<androidx.core.widget.NestedScrollView>(R.id.sheet_scroll)
            val lp = scroll?.layoutParams as? androidx.constraintlayout.widget.ConstraintLayout.LayoutParams
            if (lp != null) {
                val screenH = resources.displayMetrics.heightPixels
                val ceiling = (screenH * 0.55f).toInt()
                lp.matchConstraintMaxHeight = ceiling
                scroll.layoutParams = lp
                android.util.Log.i("AKSheet", "list ceiling=${ceiling}px of ${screenH}px")
            }
        }
        ViewCompat.setOnApplyWindowInsetsListener(root) { v, insets ->
            val bars = insets.getInsets(WindowInsetsCompat.Type.systemBars())
            if (v.paddingBottom != bars.bottom) {
                v.setPadding(v.paddingLeft, v.paddingTop, v.paddingRight, bars.bottom)
            }
            insets
        }
        ViewCompat.requestApplyInsets(root)
    }

    override fun onDismiss(dialog: DialogInterface) {
        lifecycleScope.launch {
            resultViewModel.cancelUpdateItemData()
            resultViewModel.cancelUpdateFormatsItemData()
            super.onDismiss(dialog)
        }
    }

    private fun handleDuplicatesAndDismiss(res: List<DownloadViewModel.AlreadyExistsIDs>, message: String = "") {
        // the message is shown once, by queueDownloads, where every download starts: showing it here
        // as well would double it on the one path that does come through this sheet
        if (activity is ShareActivity && res.isNotEmpty()) {
            //let the lifecycle listener handle it
        }else{
            dismiss()
        }
    }
}

