package com.ak.grab.ui.home

import android.annotation.SuppressLint
import android.app.Activity
import android.content.ClipboardManager
import android.content.Context
import android.content.Context.CLIPBOARD_SERVICE
import android.content.DialogInterface
import android.content.Intent
import android.content.SharedPreferences
import android.content.res.ColorStateList
import android.graphics.Color
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Patterns
import android.view.LayoutInflater
import android.view.Menu
import android.view.MenuItem
import android.view.MotionEvent
import android.view.View
import android.view.View.GONE
import android.view.View.OnClickListener
import android.view.View.OnTouchListener
import android.view.View.VISIBLE
import android.view.ViewGroup
import android.widget.EditText
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import androidx.activity.addCallback
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.OptIn
import androidx.appcompat.app.AppCompatActivity
import androidx.appcompat.view.ActionMode
import androidx.constraintlayout.widget.ConstraintLayout
import androidx.core.os.bundleOf
import androidx.core.view.children
import androidx.core.view.forEach
import androidx.core.view.isVisible
import androidx.core.widget.doAfterTextChanged
import androidx.fragment.app.Fragment
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.lifecycleScope
import androidx.navigation.fragment.findNavController
import androidx.preference.PreferenceManager
import androidx.recyclerview.widget.GridLayoutManager
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.RecyclerView
import com.ak.grab.MainActivity
import com.ak.grab.R
import com.ak.grab.database.enums.DownloadType
import com.ak.grab.database.repository.DownloadRepository
import com.ak.grab.database.models.ResultItem
import com.ak.grab.database.models.SearchSuggestionItem
import com.ak.grab.database.models.SearchSuggestionType
import com.ak.grab.database.viewmodel.DownloadCardViewModel
import com.ak.grab.database.viewmodel.DownloadViewModel
import com.ak.grab.database.viewmodel.HistoryViewModel
import com.ak.grab.database.viewmodel.ResultViewModel
import com.ak.grab.ui.adapter.HomeAdapter
import com.ak.grab.ui.adapter.SearchSuggestionsAdapter
import com.ak.grab.ui.more.cookies.WebViewActivity
import com.ak.grab.util.Extensions.enableFastScroll
import com.ak.grab.util.Extensions.isURL
import com.ak.grab.util.AkMotion
import com.ak.grab.util.FileUtil
import com.ak.grab.util.NotificationUtil
import com.ak.grab.util.WorkerEventBus
import com.ak.grab.util.ThemeUtil
import com.ak.grab.core.RuntimeManager
import com.ak.grab.util.UiUtil
import com.facebook.shimmer.ShimmerFrameLayout
import com.google.android.material.appbar.AppBarLayout
import com.google.android.material.appbar.MaterialToolbar
import com.google.android.material.button.MaterialButton
import com.google.android.material.chip.Chip
import com.google.android.material.chip.ChipGroup
import com.google.android.material.color.MaterialColors
import com.google.android.material.dialog.MaterialAlertDialogBuilder
import com.google.android.material.floatingactionbutton.ExtendedFloatingActionButton
import com.google.android.material.search.SearchBar
import com.google.android.material.search.SearchView
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import androidx.lifecycle.repeatOnLifecycle
import androidx.lifecycle.Lifecycle
import androidx.paging.LoadState
import com.google.android.material.snackbar.Snackbar
import com.google.android.material.badge.ExperimentalBadgeUtils
import com.google.android.material.badge.BadgeUtils
import com.google.android.material.badge.BadgeDrawable
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.net.URL


class HomeFragment : Fragment(), HomeAdapter.OnItemClickListener, SearchSuggestionsAdapter.OnItemClickListener, OnClickListener,
    FailedFetchesBottomSheetDialog.Listener, UpdatesDialog.Listener {
    private var inputQueries: MutableList<String>? = null
    private lateinit var homeAdapter: HomeAdapter
    private var totalCount: Int = 0
    private var firstResult: ResultItem? = null
    private var searchSuggestionsAdapter: SearchSuggestionsAdapter? = null
    private var queriesConstraint: ConstraintLayout? = null

    private var downloadSelectedFab: ExtendedFloatingActionButton? = null
    private var downloadAllFab: ExtendedFloatingActionButton? = null
    private var clipboardFab: ExtendedFloatingActionButton? = null
    private var homeFabs: LinearLayout? = null
    private var notificationUtil: NotificationUtil? = null
    private var downloadQueue: ArrayList<ResultItem>? = null

    private lateinit var playlistNameFilterScrollView: HorizontalScrollView
    private lateinit var playlistNameFilterChipGroup: ChipGroup

    private lateinit var resultViewModel : ResultViewModel
    private lateinit var downloadViewModel : DownloadViewModel
    private lateinit var historyViewModel : HistoryViewModel
    private lateinit var downloadCardViewModel : DownloadCardViewModel

    private var fragmentView: View? = null
    private var activity: Activity? = null
    private var mainActivity: MainActivity? = null
    private var fragmentContext: Context? = null
    private var layoutinflater: LayoutInflater? = null
    private var shimmerCards: ShimmerFrameLayout? = null
    private var searchBar: SearchBar? = null
    private var searchView: SearchView? = null
    private var providersChipGroup: ChipGroup? = null
    private var chipGroupDivider: View? = null
    private var queriesChipGroup: ChipGroup? = null
    private var recyclerView: RecyclerView? = null
    private var searchSuggestionsRecyclerView: RecyclerView? = null
    private var uiHandler: Handler? = null
    private var quickLaunchSheet = false
    private var sharedPreferences: SharedPreferences? = null
    private var actionMode: ActionMode? = null
    private var appBarLayout: AppBarLayout? = null
    private var materialToolbar: MaterialToolbar? = null
    private var loadingItems: Boolean = false
    private var queryList = mutableListOf<String>()

    private var showDownloadAllFab: Boolean = false
    private var showClipboardFab: Boolean = false

    override fun onCreateView(
        inflater: LayoutInflater, container: ViewGroup?,
        savedInstanceState: Bundle?
    ): View? {
        fragmentView = inflater.inflate(R.layout.fragment_home, container, false)
        activity = getActivity()
        mainActivity = activity as MainActivity?
        quickLaunchSheet = false
        notificationUtil = NotificationUtil(requireContext())
        return fragmentView
    }

    override fun onViewCreated(view: View, savedInstanceState: Bundle?) {
        super.onViewCreated(view, savedInstanceState)

        fragmentContext = context
        // the line under the queue names where the file really goes, from the same destination the
        // app publishes to: it said "Downloads / AK Grab" while the MediaStore row for a finished
        // download said Movies/AK Grab (options artifact, 78e0af8 run)
        runCatching {
            view.findViewById<android.widget.TextView>(R.id.home_saved_line)?.text =
                getString(R.string.home_saved_line, com.ak.grab.util.FileUtil.destinationBreadcrumb(requireContext(), "video"))
        }
        layoutinflater = LayoutInflater.from(context)
        uiHandler = Handler(Looper.getMainLooper())

        downloadViewModel = ViewModelProvider(requireActivity())[DownloadViewModel::class.java]
        historyViewModel = ViewModelProvider(this)[HistoryViewModel::class.java]
        downloadCardViewModel = ViewModelProvider(requireActivity())[DownloadCardViewModel::class.java]

        downloadQueue = ArrayList()

        sharedPreferences = PreferenceManager.getDefaultSharedPreferences(requireContext())

        //initViews
        searchBar = view.findViewById(R.id.search_bar)
        searchView = view.findViewById(R.id.search_view)
        appBarLayout = view.findViewById(R.id.home_appbarlayout)
        materialToolbar = view.findViewById(R.id.home_toolbar)
        queriesChipGroup = view.findViewById(R.id.queries)
        queriesConstraint = view.findViewById(R.id.queries_constraint)
        homeFabs = view.findViewById(R.id.home_fabs)
        downloadSelectedFab = homeFabs!!.findViewById(R.id.download_selected_fab)
        downloadAllFab = homeFabs!!.findViewById(R.id.download_all_fab)
        clipboardFab = homeFabs!!.findViewById(R.id.copied_url_fab)
        playlistNameFilterScrollView = view.findViewById(R.id.playlist_selection_chips_scrollview)
        playlistNameFilterChipGroup = view.findViewById(R.id.playlist_selection_chips)

        // The header is the logo and the bell, as the render has it: no wordmark beside the mark.
        runCatching { materialToolbar!!.title = "" }

        // The card is the way in now: the pill and its menu are not on the screen any more. The
        // button feeds the same search path the pill's editor used, so playlists, providers and
        // the download card all still work exactly as they did.
        // The QUEUE section is the render's: numbered tiles, a title, a meta line and a bar under
        // each row. It is drawn only when there is something in the queue, because the render
        // draws no empty state.
        val queueBlock = view.findViewById<LinearLayout>(R.id.home_queue_block)
        val queueRows = view.findViewById<LinearLayout>(R.id.home_queue_rows)
        viewLifecycleOwner.lifecycleScope.launch {
            viewLifecycleOwner.repeatOnLifecycle(Lifecycle.State.STARTED) {
                downloadViewModel.homeQueueDownloads.collect { items ->
                    renderQueue(queueRows, items)
                    renderPendingRow(queueRows, items)
                    val standing = AkPendingRow.pending.value != null
                    queueBlock?.visibility =
                        if (items.isEmpty() && !standing) View.GONE else View.VISIBLE
                    queueVisible = items.isNotEmpty() || standing
                    updateHomeEmpty()
                }
            }
        }

        // The provisional row: the press publishes it before the database row exists, so it is drawn
        // from its own state rather than from the queue's list (#14 of the fifteen).
        viewLifecycleOwner.lifecycleScope.launch {
            viewLifecycleOwner.repeatOnLifecycle(Lifecycle.State.STARTED) {
                AkPendingRow.pending.collect {
                    renderPendingRow(queueRows, queueShown)
                    val standing = AkPendingRow.pending.value != null
                    queueBlock?.visibility =
                        if (queueShown.isEmpty() && !standing) View.GONE else View.VISIBLE
                    queueVisible = queueShown.isNotEmpty() || standing
                    updateHomeEmpty()
                }
            }
        }

        // The bar steps as the download reports, not as the list re-emits: the list only changes
        // when a row's status does, so the percentage has to come from the worker's own events.
        viewLifecycleOwner.lifecycleScope.launch {
            viewLifecycleOwner.repeatOnLifecycle(Lifecycle.State.STARTED) {
                WorkerEventBus.events.collect { event ->
                    queuePercent[event.downloadItemID] = event.progress.coerceIn(0, 100)
                    val row = queueRowViews[event.downloadItemID] ?: return@collect
                    val index = queueShown.indexOfFirst { it.id == event.downloadItemID }
                    if (index < 0) return@collect
                    val item = queueShown[index]
                    val somethingRunning = queueShown.any {
                        it.status == DownloadRepository.Status.Active.toString()
                    }
                    bindQueueRow(row, item, index, queueShown.size, somethingRunning)
                    // The stamp: the check arrives large and presses down to size, once, and the
                    // row stays a moment so it can be seen. No bounce, no fade - AkMotion.STAMP.
                    if (event.progress >= 100 && !queueFinished.contains(event.downloadItemID)) {
                        queueFinished.add(event.downloadItemID)
                        row.tile.text = "\u2713"
                        row.tile.setTextColor(requireContext().getColor(R.color.ak_green))
                        row.tile.scaleX = 1.35f
                        row.tile.scaleY = 1.35f
                        row.tile.animate().scaleX(1f).scaleY(1f)
                            .setDuration(AkMotion.STAMP)
                            .setInterpolator(AkMotion.HARD)
                            .start()
                        // the row says where the file went before it leaves, with the same line the
                        // footer carries, so the last thing seen on that row is the answer to "where
                        // is it", not a row that simply disappears
                        val kind = when (item.type) {
                            com.ak.grab.database.enums.DownloadType.audio -> "audio"
                            com.ak.grab.database.enums.DownloadType.video -> "video"
                            else -> "other"
                        }
                        runCatching {
                            row.meta.text = getString(
                                R.string.home_saved_line,
                                com.ak.grab.util.FileUtil.destinationBreadcrumb(requireContext(), kind)
                            )
                        }
                        val finishedId = event.downloadItemID
                        viewLifecycleOwner.lifecycleScope.launch {
                            delay(1200)
                            // it leaves by sliding out over its own width, ROW_OUT, then the list
                            // closes the gap: the same movement the spec gives a row leaving
                            val width = row.root.width.toFloat()
                            if (width > 0f) {
                                row.root.animate().translationX(-width)
                                    .setDuration(AkMotion.ROW_OUT)
                                    .setInterpolator(AkMotion.HARD)
                                    .start()
                                delay(AkMotion.ROW_OUT)
                            }
                            queueFinished.remove(finishedId)
                            queueLastKnown.remove(finishedId)
                            renderQueue(queueContainer, queueShown)
                        }
                    }
                }
            }
        }

        val linkInput = view.findViewById<EditText>(R.id.home_link_input)
        // the credit line's destination lives in AkCredit, shared with the More screen
        view.findViewById<android.view.View>(R.id.home_credit)?.setOnClickListener {
            com.ak.grab.util.AkCredit.open(requireActivity())
        }

        // the card is the thing people aim at, so the card focuses the field: tapping the drawn box
        // now puts the cursor in it instead of doing nothing
        view.findViewById<android.view.View>(R.id.home_card)?.setOnClickListener {
            linkInput?.requestFocus()
            linkInput?.let { field ->
                val imm = requireContext().getSystemService(android.content.Context.INPUT_METHOD_SERVICE)
                        as? android.view.inputmethod.InputMethodManager
                imm?.showSoftInput(field, android.view.inputmethod.InputMethodManager.SHOW_IMPLICIT)
            }
        }
        view.findViewById<MaterialButton>(R.id.home_download_button)?.setOnClickListener {
            val link = linkInput?.text?.toString()?.trim().orEmpty()
            if (link.isEmpty()) return@setOnClickListener
            // the empty screen leaves on the press, not when the row arrives a few seconds later
            linkSent = true
            updateHomeEmpty()
            searchBar?.setText(link)
            searchView?.editText?.setText(link)
            searchView?.let { it1 -> initSearch(it1) }
        }

        homeAdapter =
            HomeAdapter(
                this,
                requireActivity()
            )

        // The empty state fills the space under the card when there is nothing to show, and hides
        // the moment a queue row or a result appears. It follows the results adapter, so a paste that
        // brings results takes it away without the screen having to be told twice.
        homeAdapter.registerAdapterDataObserver(object : androidx.recyclerview.widget.RecyclerView.AdapterDataObserver() {
            override fun onChanged() = updateHomeEmpty()
            override fun onItemRangeInserted(positionStart: Int, itemCount: Int) = updateHomeEmpty()
            override fun onItemRangeRemoved(positionStart: Int, itemCount: Int) = updateHomeEmpty()
        })
        updateHomeEmpty()
        recyclerView = view.findViewById(R.id.recyclerViewHome)
        recyclerView?.layoutManager = GridLayoutManager(context, resources.getInteger(R.integer.grid_size))
        recyclerView?.adapter = homeAdapter
        recyclerView?.enableFastScroll()

        shimmerCards = view.findViewById(R.id.shimmer_results_framelayout)



        searchSuggestionsAdapter = SearchSuggestionsAdapter(
                this,
                requireActivity()
            )
        searchSuggestionsRecyclerView = view.findViewById(R.id.search_suggestions_recycler)
        searchSuggestionsRecyclerView?.layoutManager = LinearLayoutManager(context)
        searchSuggestionsRecyclerView?.adapter = searchSuggestionsAdapter
        searchSuggestionsRecyclerView?.itemAnimator = null
        searchSuggestionsRecyclerView?.isNestedScrollingEnabled = false

        val progressBar = view.findViewById<View>(R.id.progress)

        resultViewModel = ViewModelProvider(requireActivity())[ResultViewModel::class.java]

        initToolbarMenu()

        // The app checks for a newer version once a day at launch. When there is one, he hears it
        // here, in the app - the version, what changed, one button. When there is not, or the check
        // failed or was not due, he hears nothing at all: no dialog, no toast, no notification.
        viewLifecycleOwner.lifecycleScope.launch {
            viewLifecycleOwner.repeatOnLifecycle(Lifecycle.State.STARTED) {
                resultViewModel.availableUpdates.collect { updates ->
                    val hasAppUpdate = updates.any { it is ResultViewModel.AvailableUpdate.App }
                    if (hasAppUpdate && !updatesNoticeShown) {
                        updatesNoticeShown = true
                        showAvailableUpdates()
                    }
                }
            }
        }

        lifecycleScope.launch {
            resultViewModel.paginatedItems.collectLatest {
                homeAdapter.submitData(it)
            }
        }

        homeAdapter.addLoadStateListener { loadStates ->
            val isNotLoading = loadStates.refresh is LoadState.NotLoading
            if (isNotLoading) {
                val size = resultViewModel.totalCount.value;
                val firstResult = resultViewModel.firstResult.value;

                progressBar.isVisible = loadingItems && size > 0
                if(resultViewModel.repository.itemCount.value > 1 || resultViewModel.repository.itemCount.value == -1){
                    showDownloadAllFab = size > 1 && firstResult!!.playlistTitle.isNotEmpty() && !loadingItems
                    downloadAllFab!!.isVisible = showDownloadAllFab
                }else if (resultViewModel.repository.itemCount.value == 1){
                    if (sharedPreferences!!.getBoolean("download_card", true)){
                        if(size == 1 && quickLaunchSheet && parentFragmentManager.findFragmentByTag("downloadSingleSheet") == null){
                            showSingleDownloadSheet(
                                firstResult!!,
                                DownloadType.valueOf(sharedPreferences!!.getString("preferred_download_type", "video")!!)
                            )
                        }
                    }
                }else{
                    showDownloadAllFab = false
                    downloadAllFab!!.visibility = GONE
                }
                quickLaunchSheet = true
            }
        }

        lifecycleScope.launch {
            resultViewModel.totalCount.collectLatest {
                totalCount = it
                searchBar?.menu?.findItem(R.id.select_range)?.isVisible = it >= 3
            }
        }

        lifecycleScope.launch {
            resultViewModel.firstResult.collectLatest {
                firstResult = it
            }
        }

        lifecycleScope.launch {
            resultViewModel.playlistResults.collectLatest {
                updateMultiplePlaylistResults(it
                    .filter { it2 -> it2 != "YTDLNIS_SEARCH" }
                )
            }
        }

        initMenu()
        downloadSelectedFab?.tag = "downloadSelected"
        downloadSelectedFab?.setOnClickListener(this)
        downloadAllFab?.tag = "downloadAll"
        downloadAllFab?.setOnClickListener(this)

        if (arguments?.getString("url") != null){
            val url = requireArguments().getString("url")
            if (inputQueries == null) inputQueries = mutableListOf()
            searchBar?.setText(url)
            val argList = url!!.split("\n").filter { it.isURL() }.toMutableList()
            argList.removeAll(listOf("", null))
            inputQueries!!.addAll(argList)
        }

        if (inputQueries != null) {
            lifecycleScope.launch(Dispatchers.IO){
                resultViewModel.deleteAll()
                resultViewModel.parseQueries(inputQueries!!){}
                inputQueries = null
            }
        }

        searchView?.addTransitionListener { _, _, newState ->
            if (newState == SearchView.TransitionState.SHOWING){
                mainActivity?.hideBottomNavigation()
            }else if (newState == SearchView.TransitionState.HIDING){
                mainActivity?.showBottomNavigation()
            } else if (newState == SearchView.TransitionState.HIDDEN) {
                appBarLayout?.setExpanded(true, true)
                // nothing was queued and nothing came back: the empty screen returns
                linkSent = false
                updateHomeEmpty()
            }
        }

        mainActivity?.onBackPressedDispatcher?.addCallback(this) {
            if (searchView?.isShowing == true) {
                searchView?.hide()
            }else{
                mainActivity?.finishAffinity()
            }
        }

        lifecycleScope.launch {
            launch{
                resultViewModel.uiState.collectLatest { res ->
                    if (res.errorMessage != null){
                        val isSingleQueryAndURL = queryList.size == 1 && Patterns.WEB_URL.matcher(queryList.first()).matches()

                        runCatching {
                            UiUtil.handleNoResults(requireActivity(), res.errorMessage!!,
                                url = if (isSingleQueryAndURL) queryList.first() else null,
                                continueAnyway = isSingleQueryAndURL,
                                continued = {
                                    resultViewModel.removeFailedQuery(queryList.first())
                                    onDownloadAnyway(queryList.first())
                                },
                                cookieFetch = {
                                    val myIntent = Intent(requireContext(), WebViewActivity::class.java)
                                    myIntent.putExtra("url", "https://${URL(queryList.first()).host}")
                                    cookiesFetchedResultLauncher.launch(myIntent)
                                },
                                closed = {}
                            )
                        }
                        resultViewModel.uiState.update {it.copy(errorMessage  = null) }
                    }

                    loadingItems = res.processing
                    progressBar.isVisible = loadingItems && totalCount > 0
                    if (res.processing){
                        recyclerView?.setPadding(0,0,0,0)
                        shimmerCards!!.startShimmer()
                        shimmerCards!!.visibility = VISIBLE
                    }else{
                        recyclerView?.setPadding(0,0,0,100)
                        shimmerCards!!.stopShimmer()
                        shimmerCards!!.visibility = GONE

                        showDownloadAllFab = totalCount > 1 && firstResult?.playlistTitle.orEmpty().isNotEmpty()
                        downloadAllFab!!.isVisible = showDownloadAllFab
                    }
                }
            }
        }

        lifecycleScope.launch {
            launch{
                downloadViewModel.alreadyExistsUiState.collectLatest { res ->
                    if (res.isNotEmpty()){
                        withContext(Dispatchers.Main){
                            val bundle = bundleOf(
                                Pair("duplicates", ArrayList(res))
                            )
                            delay(500)
                            findNavController().navigate(R.id.downloadsAlreadyExistDialog, bundle)
                        }
                        downloadViewModel.alreadyExistsUiState.value = mutableListOf()
                    }
                }
            }
        }

    }

    private var cookiesFetchedResultLauncher = registerForActivityResult(
        ActivityResultContracts.StartActivityForResult()
    ) { result ->
        if (result.resultCode == Activity.RESULT_OK) {
            sharedPreferences?.edit()?.putBoolean("use_cookies", true)?.apply()
            startSearch()
        }
    }

    override fun onResume() {
        super.onResume()
        if(arguments?.getString("url") == null){
            if (!resultViewModel.uiState.value.processing){
                resultViewModel.checkTrending()
            }
        }else{
            arguments?.remove("url")
        }

        if (arguments?.getBoolean("showDownloadsWithUpdatedFormats") == true){
            notificationUtil?.cancelDownloadNotification(NotificationUtil.FORMAT_UPDATING_FINISHED_NOTIFICATION_ID)
            arguments?.remove("showDownloadsWithUpdatedFormats")
            CoroutineScope(Dispatchers.IO).launch {
                val ids = arguments?.getLongArray("downloadIds") ?: return@launch
                downloadViewModel.turnDownloadItemsToProcessingDownloads(ids.toList(), deleteExisting = true)
                withContext(Dispatchers.Main){
                    findNavController().navigate(R.id.downloadMultipleBottomSheetDialog2)
                }
            }
        }
        
        if(arguments?.getBoolean("search") == true){
            arguments?.remove("search")
            requireView().post {
                searchBar?.performClick()
            }
        }

        if (searchView?.currentTransitionState == SearchView.TransitionState.SHOWN){
            updateSearchViewItems(searchView?.editText?.text.toString())
        }

        requireView().post {
            checkClipboard().apply {
                this?.apply {
                    showClipboardFab = this.isNotEmpty()
                    clipboardFab?.isVisible = showClipboardFab
                    clipboardFab?.setOnClickListener {
                        // The list above was read in onResume and can be minutes old: he copies
                        // something, comes back to the app, and the button still holds the previous
                        // clip. It is read again at the press, so the button can only act on what is
                        // on the clipboard at that moment.
                        val links = checkClipboard().orEmpty()
                        if (links.isEmpty()) {
                            // No link is not a search. Saying so is the whole fix: with nothing to
                            // use, the screen kept showing whatever results it already had, which
                            // reads as the app going and fetching videos of its own.
                            com.google.android.material.snackbar.Snackbar
                                .make(
                                    requireView(),
                                    R.string.ak_no_link,
                                    com.google.android.material.snackbar.Snackbar.LENGTH_SHORT
                                )
                                .show()
                            return@setOnClickListener
                        }
                        if (links.size == 1){
                            searchView?.setText(links.first())
                            showClipboardFab = false
                            clipboardFab?.isVisible = false
                            initSearch(searchView!!)
                        }else{
                            searchBar?.performClick()
                            lifecycleScope.launch {
                                withContext(Dispatchers.IO){
                                    delay(500)
                                }
                                links.forEach {
                                    onSearchSuggestionAdd(it)
                                }
                            }
                        }
                    }
                }

                lifecycleScope.launch {
                    clipboardFab?.extend()
                    delay(1000)
                    clipboardFab?.shrink()
                }
            }
        }
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun initMenu() {
        val queriesConstraint = requireView().findViewById<ConstraintLayout>(R.id.queries_constraint)
        val queriesInitStartBtn = queriesConstraint.findViewById<MaterialButton>(R.id.init_search_query)
        val isRightToLeft = resources.getBoolean(R.bool.is_right_to_left)

        providersChipGroup = searchView!!.findViewById(R.id.providers)
        val providers = resources.getStringArray(R.array.search_engines)
        val providersValues = resources.getStringArray(R.array.search_engines_values).toMutableList()

        for(i in providersValues.indices){
            val provider = providers[i]
            val providerValue = providersValues[i]
            val tmp = layoutinflater!!.inflate(R.layout.filter_chip, providersChipGroup, false) as Chip
            tmp.text = provider
            tmp.id = i
            tmp.tag = providersValues[i]

            tmp.setOnClickListener {
                val editor = sharedPreferences?.edit()
                editor?.putString("search_engine", providerValue)
                editor?.apply()

            }

            providersChipGroup?.addView(tmp)
        }

        chipGroupDivider = requireView().findViewById(R.id.chipGroupDivider)

        searchView!!.addTransitionListener { _, _, newState ->
            if (newState == SearchView.TransitionState.SHOWN) {
                val currentProvider = sharedPreferences?.getString("search_engine", "ytsearch")
                providersChipGroup?.children?.forEach {
                    val tmp = providersChipGroup?.findViewById<Chip>(it.id)
                    if (tmp?.tag?.equals(currentProvider) == true) {
                        tmp.isChecked = true
                        return@forEach
                    }
                }

                if (Patterns.WEB_URL.matcher(searchBar!!.text.toString()).matches() && searchBar!!.text.isNotBlank()){
                    providersChipGroup?.visibility = GONE
                    chipGroupDivider?.visibility = GONE
                }else{
                    providersChipGroup?.visibility = VISIBLE
                    chipGroupDivider?.visibility = VISIBLE
                }

                updateSearchViewItems(searchView!!.editText.text.toString())
            }
        }

        searchView!!.editText.doAfterTextChanged {
            if (searchView!!.currentTransitionState != SearchView.TransitionState.SHOWN) return@doAfterTextChanged
            updateSearchViewItems(it.toString())
        }

        searchView!!.editText.setOnTouchListener(OnTouchListener { _, event ->
            try{
                val drawableLeft = 0
                val drawableRight = 2
                if (event.action == MotionEvent.ACTION_UP) {
                    if (
                        (isRightToLeft && (event.x < (searchView!!.editText.left - searchView!!.editText.compoundDrawables[drawableLeft].bounds.width()))) ||
                        (!isRightToLeft && (event.x > (searchView!!.editText.right - searchView!!.editText.compoundDrawables[drawableRight].bounds.width())))
                        ){

                        val present = queriesChipGroup!!.children.firstOrNull { (it as Chip).text.toString() == searchView!!.editText.text.toString() }
                        if (present == null) {
                            val chip = layoutinflater!!.inflate(R.layout.input_chip, queriesChipGroup, false) as Chip
                            chip.text = searchView!!.editText.text
                            chip.chipBackgroundColor = ColorStateList.valueOf(MaterialColors.getColor(requireContext(), R.attr.colorSecondaryContainer, Color.BLACK))
                            chip.setOnClickListener {
                                queriesChipGroup!!.removeView(chip)
                                if (queriesChipGroup!!.childCount == 0) queriesConstraint.visibility = GONE
                            }
                            queriesChipGroup!!.addView(chip)
                        }
                        if (queriesChipGroup!!.childCount == 0) queriesConstraint.visibility = GONE
                        else queriesConstraint.visibility = VISIBLE
                        searchView!!.editText.setText("")
                        return@OnTouchListener true

                    }
                }
            }catch (ignored: Exception){}
            false
        })

        searchView!!.editText.setOnEditorActionListener { _, _, _ ->
            initSearch(searchView!!)
            true
        }

        searchBar!!.setOnMenuItemClickListener { m: MenuItem ->
            when (m.itemId) {
                R.id.copy_urls -> {
                    lifecycleScope.launch {
                        val urls = withContext(Dispatchers.IO){
                            resultViewModel.getURLs()
                        }

                        UiUtil.copyToClipboard(urls.distinct().joinToString("\n"), requireActivity())
                    }
                }
                R.id.delete_results -> {
                    resultViewModel.clearResults()
                    searchBar!!.setText("")
                    showDownloadAllFab = false
                    downloadAllFab!!.visibility = GONE
                    downloadSelectedFab!!.visibility = GONE
                }
                R.id.select_range -> {
                    UiUtil.showSelectRangeDialog(requireActivity(), totalCount) { range ->
                        lifecycleScope.launch {
                            val ids = withContext(Dispatchers.IO) {
                                resultViewModel.getAllIds()
                            }
                            val itemsBetween = ids.filterIndexed { index, _ -> index >= range.first && index <= range.second }
                            if (itemsBetween.isEmpty()) return@launch

                            homeAdapter.checkMultipleItems(itemsBetween)
                            if (actionMode == null) actionMode = (getActivity() as AppCompatActivity?)!!.startSupportActionMode(contextualActionBar)
                            actionMode?.title = "${itemsBetween.size} ${getString(R.string.selected)}"
                            actionMode?.menu?.findItem(R.id.select_between)?.isVisible = false
                        }
                    }
                }
                R.id.delete_search -> {
                    resultViewModel.deleteAllSearchQueryHistory()
                    searchSuggestionsAdapter?.submitList(listOf())
                }
            }
            true
        }
        queriesChipGroup!!.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
            if (queriesChipGroup!!.childCount == 0) queriesConstraint.visibility = GONE
            else queriesConstraint.visibility = VISIBLE
        }

        queriesInitStartBtn.setOnClickListener {
            initSearch(searchView!!)
        }
    }

    @SuppressLint("InflateParams")
    private fun updateSearchViewItems(searchQuery: String) = lifecycleScope.launch(Dispatchers.Main) {
        lifecycleScope.launch {
            if (searchView!!.editText.text.isEmpty()){
                searchView!!.editText.setCompoundDrawablesRelativeWithIntrinsicBounds(0, 0, 0, 0)
            }else{
                searchView!!.editText.setCompoundDrawablesRelativeWithIntrinsicBounds(0, 0, R.drawable.ic_plus, 0)
            }

            val combinedList = mutableListOf<SearchSuggestionItem>()

            val history = withContext(Dispatchers.IO){
                resultViewModel.getSearchHistory().map { it.query }.filter { it.contains(searchQuery, ignoreCase = true) }
            }.map {
                SearchSuggestionItem(it, SearchSuggestionType.HISTORY)
            }
            val suggestions = if (sharedPreferences!!.getBoolean("search_suggestions", false)){
                withContext(Dispatchers.IO){
                    resultViewModel.getSearchSuggestions(searchQuery)
                }
            }else{
                emptyList()
            }.map {
                SearchSuggestionItem(it, SearchSuggestionType.SUGGESTION)
            }

            combinedList.addAll(history)
            combinedList.addAll(suggestions)

            val url = checkClipboard()
            url?.apply {
                var alreadyHasThem = this.all { queriesChipGroup?.children?.any { c -> (c as Chip).text.contains(it) } == true }
                if (this.isNotEmpty() && !alreadyHasThem){
                    combinedList.add(0, SearchSuggestionItem(this.joinToString("\n"), SearchSuggestionType.CLIPBOARD))
                }
            }

            searchSuggestionsAdapter?.submitList(combinedList)

//            history.forEach { s ->
//                val v = LayoutInflater.from(fragmentContext).inflate(R.layout.search_suggestion_item, null)
//                val textView = v.findViewById<TextView>(R.id.suggestion_text)
//                textView.text = s
//                textView.setCompoundDrawablesRelativeWithIntrinsicBounds(R.drawable.ic_restore, 0, 0, 0)
//                Handler(Looper.getMainLooper()).post {
//                    searchHistoryLinearLayout!!.addView(
//                        v
//                    )
//                }
//                textView.setOnClickListener {
//                    searchView!!.setText(s)
//                    initSearch(searchView!!)
//                }
//                textView.setOnLongClickListener {
//                    val deleteDialog = MaterialAlertDialogBuilder(requireContext())
//                    deleteDialog.setTitle(getString(R.string.you_are_going_to_delete) + " \"" + s + "\"?")
//                    deleteDialog.setNegativeButton(getString(R.string.cancel)) { dialogInterface: DialogInterface, _: Int -> dialogInterface.cancel() }
//                    deleteDialog.setPositiveButton(getString(R.string.ok)) { _: DialogInterface?, _: Int ->
//                        searchHistoryLinearLayout!!.removeView(v)
//                        resultViewModel.removeSearchQueryFromHistory(s)
//                    }
//                    deleteDialog.show()
//                    true
//                }
//
//                val mb = v.findViewById<ImageButton>(R.id.set_search_query_button)
//                mb.setOnClickListener {
//                    searchView!!.editText.setText(s)
//                    searchView!!.editText.setSelection(searchView!!.editText.length())
//                }
//            }
//            searchHistoryLinearLayout!!.isVisible = history.isNotEmpty()
//            if (linkYouCopied.findViewById<TextView>(R.id.suggestion_text).text.isNotEmpty()){
//                linkYouCopied.visibility = VISIBLE
//                clipboardFab?.isVisible = true
//            }
//
//            suggestions.forEach { s ->
//                val v = LayoutInflater.from(fragmentContext)
//                    .inflate(R.layout.search_suggestion_item, null)
//                val textView = v.findViewById<TextView>(R.id.suggestion_text)
//                textView.text = s
//                Handler(Looper.getMainLooper()).post {
//                    searchSuggestionsLinearLayout!!.addView(
//                        v
//                    )
//                }
//                textView.setOnClickListener {
//                    searchView!!.setText(s)
//                    initSearch(searchView!!)
//                }
//                val mb = v.findViewById<ImageButton>(R.id.set_search_query_button)
//                mb.setOnClickListener {
//                    searchView!!.editText.setText(s)
//                    searchView!!.editText.setSelection(searchView!!.editText.length())
//                }
//            }
//            searchSuggestionsLinearLayout!!.isVisible = suggestions.isNotEmpty()

            if (Patterns.WEB_URL.matcher(searchView!!.editText.text).matches()){
                providersChipGroup?.visibility = GONE
                chipGroupDivider?.visibility = GONE
            }else{
                providersChipGroup?.visibility = VISIBLE
                chipGroupDivider?.visibility = VISIBLE
            }
        }

    }

    private fun initSearch(searchView: SearchView){

        queryList = mutableListOf()
        if (queriesChipGroup!!.childCount > 0){
            queriesChipGroup!!.children.forEach {
                val query = (it as Chip).text.toString().trim {it2 -> it2 <= ' '}
                if (query.isNotEmpty()){
                    queryList.add(query)
                }
            }
            queriesChipGroup!!.removeAllViews()
        }
        if (searchView.editText.text.isNotBlank()) {
            queryList.add(searchView.editText.text.toString())
        }

        if (queryList.isEmpty()) return
        if (queryList.size == 1){
            searchBar!!.setText(searchView.text)
        }

        searchView.hide()
        if(!sharedPreferences!!.getBoolean("incognito", false)){
            queryList.forEach { q ->
                resultViewModel.addSearchQueryToHistory(q)
            }
        }
        startSearch()
    }

    private fun startSearch() {
        lifecycleScope.launch(Dispatchers.IO){
            resultViewModel.deleteAll()
            if(sharedPreferences!!.getBoolean("quick_download", false) || sharedPreferences!!.getString("preferred_download_type", "video") == "command"){
                if (queryList.size == 1 && Patterns.WEB_URL.matcher(queryList.first()).matches()){
                    if (sharedPreferences!!.getBoolean("download_card", true)) {
                        withContext(Dispatchers.Main){
                            showSingleDownloadSheet(
                                resultItem = downloadViewModel.createEmptyResultItem(queryList.first()),
                                type = DownloadType.valueOf(sharedPreferences!!.getString("preferred_download_type", "video")!!)
                            )
                        }
                    } else {
                        val downloadItem = downloadViewModel.createDownloadItemFromResult(
                            result = downloadViewModel.createEmptyResultItem(queryList.first()),
                            givenType = DownloadType.valueOf(sharedPreferences!!.getString("preferred_download_type", "video")!!)
                        )
                        downloadViewModel.queueDownloads(listOf(downloadItem))
                    }

                }else{
                    resultViewModel.parseQueries(queryList){}
                }
            }else{
                // A single link goes straight to the panel, the way the share path does: the sheet
                // opens with the link in it and fills its quality rows as the engine answers, instead
                // of sitting on this screen waiting for the whole metadata fetch. A playlist or a
                // channel keeps the list path, because there the list of entries is the thing to show.
                val singleUrl = queryList.size == 1 && Patterns.WEB_URL.matcher(queryList.first()).matches()
                val playlistLink = singleUrl && com.ak.grab.util.AkLink.looksLikePlaylist(queryList.first())
                if (singleUrl && !playlistLink && sharedPreferences!!.getBoolean("download_card", true)) {
                    android.util.Log.i("AKPASTE", "paste path: the panel opens directly, no metadata wait")
                    withContext(Dispatchers.Main){
                        showSingleDownloadSheet(
                            resultItem = downloadViewModel.createEmptyResultItem(queryList.first()),
                            type = DownloadType.valueOf(sharedPreferences!!.getString("preferred_download_type", "video")!!)
                        )
                    }
                } else {
                    resultViewModel.parseQueries(queryList){}
                }
            }
        }
    }

    fun scrollToTop() {
        recyclerView!!.scrollToPosition(0)
        runCatching { (searchBar!!.parent as AppBarLayout).setExpanded(true, true) }
    }

    @SuppressLint("ResourceType")
    override fun onButtonClick(item: ResultItem, type: DownloadType?) {
        if (sharedPreferences!!.getBoolean("download_card", true)) {
            showSingleDownloadSheet(item, type!!)
        } else {
            lifecycleScope.launch{
                val downloadItem = withContext(Dispatchers.IO){
                    downloadViewModel.createDownloadItemFromResult(
                        result = item,
                        givenType = type!!)
                }
                downloadViewModel.queueDownloads(listOf(downloadItem))
            }
        }
    }

    override fun onLongButtonClick(item: ResultItem, type: DownloadType?) {
        showSingleDownloadSheet(item, type!!)
    }


    private class QueueRowView(
        val root: LinearLayout,
        val tile: TextView,
        val title: TextView,
        val meta: TextView,
        val barTrack: LinearLayout,
        val barFill: View,
        val barRest: View,
        val retry: TextView
    )

    private val queueRowViews = LinkedHashMap<Long, QueueRowView>()
    private val queuePercent = HashMap<Long, Int>()
    private var queueShown: List<com.ak.grab.database.models.DownloadItem> = emptyList()
    private var queueContainer: LinearLayout? = null
    private var pendingRowView: View? = null
    private val queueLastKnown = LinkedHashMap<Long, com.ak.grab.database.models.DownloadItem>()
    private val queueFinished = LinkedHashSet<Long>()

    @OptIn(ExperimentalBadgeUtils::class)
    /**
     * One row per queued download, as the render has it: a numbered tile, the title, a meta line
     * and a bar under it. The rows are kept and re-bound rather than rebuilt on every emission,
     * so the bar is the same view from start to finish and its progress survives a status change.
     */
    private fun renderQueue(container: LinearLayout?, items: List<com.ak.grab.database.models.DownloadItem>) {
        container ?: return
        queueContainer = container
        queueShown = items
        items.forEach { queueLastKnown[it.id] = it }
        val live = items.take(3)
        // A finished row leaves the queue the moment it is finished, so the check that stamps onto
        // it would never be seen. It stays for a moment, drawn from the last state it had.
        val finishedRows = queueFinished
            .filter { id -> live.none { it.id == id } }
            .mapNotNull { queueLastKnown[it] }
            .take(3 - live.size)
        val shown = live + finishedRows
        val shownIds = shown.map { it.id }.toSet()
        queueRowViews.keys.filter { it !in shownIds }.forEach { id ->
            queueRowViews.remove(id)?.let { container.removeView(it.root) }
            queuePercent.remove(id)
        }
        val somethingRunning = shown.any { it.status == DownloadRepository.Status.Active.toString() }
        shown.forEachIndexed { index, item ->
            val row = queueRowViews[item.id] ?: buildQueueRow(item).also {
                queueRowViews[item.id] = it
                container.addView(it.root)
            }
            bindQueueRow(row, item, index, live.size, somethingRunning)
            // the gap under the last row belongs to the footer, not to the row: the render puts
            // the saved-to line 15dp under it, and a full row margin left 26.6dp of air
            (row.root.layoutParams as LinearLayout.LayoutParams).bottomMargin =
                ((if (index == shown.lastIndex) 10 else 16) * resources.displayMetrics.density).toInt()
        }
    }

    /**
     * The row for a download that has been asked for and is not in the queue yet. It is drawn at zero
     * percent from what the press knew, and it stands only while the truth it stands in for is on its
     * way: a real row with the same link takes it down, a refusal takes it down, and the window takes
     * it down. The three ways out are all here so the row can never outlive what it claims.
     */
    private fun renderPendingRow(
        container: LinearLayout?,
        items: List<com.ak.grab.database.models.DownloadItem>
    ) {
        container ?: return
        val published = AkPendingRow.pending.value
        if (published != null && items.any { it.url == published.url }) {
            AkPendingRow.clear(published.url, "replaced")
        }
        pendingRowView?.let { old ->
            container.removeView(old)
            pendingRowView = null
        }
        val standing = AkPendingRow.pending.value ?: return
        if (AkPendingRow.isExpired(standing)) {
            AkPendingRow.clear(standing.url, "expired")
            return
        }
        val row = buildPendingRow(standing)
        container.addView(row)
        pendingRowView = row
        android.util.Log.i("AKGRAB_PENDING", "drawn url=${standing.url} title=${standing.title}")
        // the window is a backstop, not a promise: when it runs out the row is taken down
        viewLifecycleOwner.lifecycleScope.launch {
            delay((AkPendingRow.LIFETIME_MS - (System.currentTimeMillis() - standing.startedAt))
                .coerceAtLeast(0L))
            if (AkPendingRow.pending.value?.url == standing.url) {
                AkPendingRow.clear(standing.url, "expired")
            }
        }
    }

    /**
     * The same row the queue draws - numbered tile, title, meta line, bar - at zero percent and with
     * the meta line saying it is starting, so nothing about it claims progress it has not made.
     */
    private fun buildPendingRow(pending: AkPendingRow.Pending): View {
        val d = resources.displayMetrics.density
        val row = LinearLayout(requireContext()).apply {
            orientation = LinearLayout.HORIZONTAL
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply { bottomMargin = (10 * d).toInt() }
            setBackgroundResource(R.drawable.bg_ak_card)
            setPadding((12 * d).toInt(), (10 * d).toInt(), (12 * d).toInt(), (10 * d).toInt())
        }
        val tile = TextView(requireContext()).apply {
            gravity = android.view.Gravity.CENTER
            setTextColor(requireContext().getColor(R.color.ak_yellow))
            textSize = 16f
            typeface = androidx.core.content.res.ResourcesCompat.getFont(requireContext(), R.font.ak_pixel)
            setBackgroundResource(R.drawable.bg_ak_thumb)
            text = (queueShown.size + 1).toString()
            layoutParams = LinearLayout.LayoutParams((56 * d).toInt(), (56 * d).toInt())
                .apply { rightMargin = (12 * d).toInt() }
        }
        val column = LinearLayout(requireContext()).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
        }
        val title = TextView(requireContext()).apply {
            setTextColor(requireContext().getColor(R.color.ak_ink))
            textSize = 13.5f
            setTypeface(typeface, android.graphics.Typeface.BOLD)
            maxLines = 1
            ellipsize = android.text.TextUtils.TruncateAt.END
            text = pending.title
        }
        val meta = TextView(requireContext()).apply {
            setTextColor(requireContext().getColor(R.color.ak_dim))
            textSize = 11.5f
            maxLines = 1
            ellipsize = android.text.TextUtils.TruncateAt.END
            text = requireContext().getString(R.string.ak_pending_starting)
        }
        val radius = 2 * d
        val barTrack = LinearLayout(requireContext()).apply {
            orientation = LinearLayout.HORIZONTAL
            background = android.graphics.drawable.GradientDrawable().apply {
                cornerRadius = radius
                setColor(requireContext().getColor(R.color.ak_line))
            }
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                (4 * d).toInt()
            ).apply { topMargin = (8 * d).toInt() }
        }
        val barFill = View(requireContext()).apply {
            background = android.graphics.drawable.GradientDrawable().apply {
                cornerRadius = radius
                setColor(requireContext().getColor(R.color.ak_green))
            }
        }
        barTrack.addView(barFill, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 0f))
        barTrack.addView(View(requireContext()), LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 1f))
        column.addView(title)
        column.addView(meta)
        column.addView(barTrack)
        row.addView(tile)
        row.addView(column)
        // it arrives the way a row arrives: it rises into place over ROW_IN, so a press reads as
        // something appearing rather than something blinking on
        row.alpha = 0f
        row.translationY = 4 * d
        row.animate().alpha(1f).translationY(0f)
            .setDuration(AkMotion.ROW_IN)
            .setInterpolator(AkMotion.STEP)
            .start()
        return row
    }

    private fun buildQueueRow(item: com.ak.grab.database.models.DownloadItem): QueueRowView {
        val d = resources.displayMetrics.density
        val row = LinearLayout(requireContext()).apply {
            orientation = LinearLayout.HORIZONTAL
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply { bottomMargin = (16 * d).toInt() }
            setBackgroundResource(R.drawable.bg_ak_card)
            setPadding((12 * d).toInt(), (10 * d).toInt(), (12 * d).toInt(), (10 * d).toInt())
        }
        val tile = TextView(requireContext()).apply {
            gravity = android.view.Gravity.CENTER
            setTextColor(requireContext().getColor(R.color.ak_yellow))
            textSize = 16f
            typeface = androidx.core.content.res.ResourcesCompat.getFont(requireContext(), R.font.ak_pixel)
            setBackgroundResource(R.drawable.bg_ak_thumb)
            layoutParams = LinearLayout.LayoutParams((56 * d).toInt(), (56 * d).toInt())
                .apply { rightMargin = (12 * d).toInt() }
        }
        val column = LinearLayout(requireContext()).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
        }
        val title = TextView(requireContext()).apply {
            setTextColor(requireContext().getColor(R.color.ak_ink))
            textSize = 13.5f
            setTypeface(typeface, android.graphics.Typeface.BOLD)
            maxLines = 1
            ellipsize = android.text.TextUtils.TruncateAt.END
        }
        val meta = TextView(requireContext()).apply {
            setTextColor(requireContext().getColor(R.color.ak_dim))
            textSize = 11.5f
            maxLines = 1
            ellipsize = android.text.TextUtils.TruncateAt.END
        }
        // A track and a fill, not a ProgressBar: the platform bar drew nothing at all in the first
        // frame that had a queue on it, and a view whose track colour is the card's own colour is
        // not something to debug through a screenshot twice. The render's track is ak_line, the
        // fill is ak_green, both 4dp with a 2dp radius.
        val radius = 2 * d
        val barTrack = LinearLayout(requireContext()).apply {
            orientation = LinearLayout.HORIZONTAL
            background = android.graphics.drawable.GradientDrawable().apply {
                cornerRadius = radius
                setColor(requireContext().getColor(R.color.ak_line))
            }
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                (4 * d).toInt()
            ).apply { topMargin = (8 * d).toInt() }
        }
        val barFill = View(requireContext()).apply {
            background = android.graphics.drawable.GradientDrawable().apply {
                cornerRadius = radius
                setColor(requireContext().getColor(R.color.ak_green))
            }
        }
        val barRest = View(requireContext())
        barTrack.addView(barFill, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 0f))
        barTrack.addView(barRest, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 1f))
        // Retry, on the row itself. A download that fails keeps its row now, so the way to run it
        // again has to be on that row: the same chip the tile is drawn with, and the same word the
        // rest of the app uses for it.
        val retry = TextView(requireContext()).apply {
            text = requireContext().getString(R.string.ak_retry)
            setTextColor(requireContext().getColor(R.color.ak_yellow))
            textSize = 11.5f
            typeface = androidx.core.content.res.ResourcesCompat.getFont(requireContext(), R.font.ak_pixel)
            gravity = android.view.Gravity.CENTER
            setPadding((12 * d).toInt(), (7 * d).toInt(), (12 * d).toInt(), (7 * d).toInt())
            setBackgroundResource(R.drawable.bg_ak_thumb)
            visibility = View.GONE
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply { leftMargin = (12 * d).toInt() }
        }
        column.addView(title)
        column.addView(meta)
        column.addView(barTrack)
        row.addView(tile)
        row.addView(column)
        row.addView(retry)
        return QueueRowView(row, tile, title, meta, barTrack, barFill, barRest, retry)
    }

    private fun bindQueueRow(
        row: QueueRowView,
        item: com.ak.grab.database.models.DownloadItem,
        index: Int,
        queueSize: Int,
        somethingRunning: Boolean
    ) {
        row.tile.text = if (queueFinished.contains(item.id)) "\u2713" else (index + 1).toString()
        row.tile.setTextColor(
            requireContext().getColor(if (queueFinished.contains(item.id)) R.color.ak_green else R.color.ak_yellow)
        )
        row.title.text = queueTitle(item)
        row.meta.text = queueMetaLine(item, index, queueSize, somethingRunning)
        val failed = item.status == DownloadRepository.Status.Error.toString()
        row.retry.visibility = if (failed) View.VISIBLE else View.GONE
        if (failed) {
            row.retry.setOnClickListener { downloadViewModel.resumeDownload(item.id) }
            // A frozen bar on a failed row says a number that is no longer true: the failure is the
            // state, and the retry is the next move.
            row.barTrack.visibility = View.GONE
        } else {
            row.retry.setOnClickListener(null)
            row.barTrack.visibility = View.VISIBLE
        }
        // The bar is the same number the meta line prints. It still steps rather than glides -
        // nothing interpolates it - but quantising it to tens made the bar and the percentage
        // disagree for most of a download, which is a row that does not add up on screen.
        val shown = (queuePercent[item.id] ?: 0).coerceIn(0, 100)
        (row.barFill.layoutParams as LinearLayout.LayoutParams).apply { weight = shown.toFloat() }
        (row.barRest.layoutParams as LinearLayout.LayoutParams).apply { weight = (100 - shown).toFloat() }
        row.barFill.requestLayout()
        row.barRest.requestLayout()
    }

    /**
     * The meta line under a queue title, in the three shapes the render draws:
     * a running download shows quality, the real percentage and the megabytes it has of its total;
     * one that is waiting for the slot shows its place in the queue; anything else shows its state,
     * its quality and its size. The percentage is the true number; only the bar is stepped.
     */
    private fun queueMetaLine(
        item: com.ak.grab.database.models.DownloadItem,
        index: Int,
        queueSize: Int,
        somethingRunning: Boolean
    ): String {
        val quality = item.format.format_note.ifBlank { item.format.format_id }.take(24)
        val bytes = item.format.filesize
        val size = if (bytes > 1) FileUtil.convertFileSize(bytes) else ""
        val percent = queuePercent[item.id] ?: 0
        val running = item.status == DownloadRepository.Status.Active.toString()
        return when {
            running -> listOf(
                quality,
                "$percent%",
                if (bytes > 1) "${FileUtil.convertFileSize(bytes * percent / 100L)} of $size" else ""
            ).filter { it.isNotBlank() }.joinToString(" · ")
            somethingRunning -> "Waiting · ${index + 1} of $queueSize in queue"
            else -> listOf(
                if (item.status == DownloadRepository.Status.Error.toString()) "Failed" else item.status,
                quality,
                size
            ).filter { it.isNotBlank() }.joinToString(" · ")
        }
    }

    /**
     * The row's first line: a title, or the closest thing a direct file link has to one.
     *
     * A pasted MP4 has no title, and the raw URL ran the width of the row. The file's own name is
     * what a person recognises, so that comes first, then the host, and the URL only if neither
     * exists. Chosen, not specified: the render's rows all have titles and say nothing about this.
     */
    private fun queueTitle(item: com.ak.grab.database.models.DownloadItem): String {
        if (item.title.isNotBlank()) return item.title
        val last = item.url.substringBefore('?').trimEnd('/').substringAfterLast('/')
        val name = last.substringBeforeLast('.', last)
        if (name.isNotBlank() && !name.startsWith("http")) return name
        val host = runCatching { java.net.URI(item.url).host?.removePrefix("www.") ?: "" }.getOrDefault("")
        return host.ifBlank { item.url }
    }

    private fun initToolbarMenu() {
        val toolbar = materialToolbar ?: return
        toolbar.inflateMenu(R.menu.home_toolbar_menu)
        val failedItem = toolbar.menu.findItem(R.id.failed_fetches)
        val updatesItem = toolbar.menu.findItem(R.id.app_updates)
        // the button is a custom action view, so it doesn't reach the menu item listener
        updatesItem.actionView?.findViewById<View>(R.id.update_button)?.setOnClickListener { showAvailableUpdates() }
        toolbar.setOnMenuItemClickListener { m ->
            when (m.itemId) {
                R.id.failed_fetches -> {
                    showFailedFetches()
                    true
                }
                R.id.app_updates -> {
                    showAvailableUpdates()
                    true
                }
                else -> false
            }
        }

        val badge = BadgeDrawable.create(requireContext())
        var badgeAttached = false

        viewLifecycleOwner.lifecycleScope.launch {
            viewLifecycleOwner.repeatOnLifecycle(Lifecycle.State.STARTED) {
                launch {
                    // The bell is not in the render, so it does not come back on this header.
                    // Updates are still reached from Settings, which has its own update section.
                    resultViewModel.availableUpdates.collect { updatesItem.isVisible = false }
                }
                launch {
                    resultViewModel.failedQueries.collect { list ->
                        failedItem.isVisible = list.isNotEmpty()
                        badge.number = list.size
                        badge.badgeTextColor = requireContext().getColor(R.color.black)
                        badge.backgroundColor = requireContext().getColor(R.color.white)

                        if (list.isNotEmpty() && !badgeAttached) {
                            // the action view only exists after the toolbar lays out the now visible item
                            toolbar.post {
                                if (failedItem.isVisible && !badgeAttached) {
                                    BadgeUtils.attachBadgeDrawable(badge, toolbar, R.id.failed_fetches)
                                    badgeAttached = true
                                }
                            }
                        } else if (list.isEmpty() && badgeAttached) {
                            BadgeUtils.detachBadgeDrawable(badge, toolbar, R.id.failed_fetches)
                            badgeAttached = false
                        }
                    }
                }
                launch {
                    resultViewModel.failedQueriesEvent.collect { count ->
                        Snackbar.make(requireView(), resources.getQuantityString(R.plurals.items_failed_to_fetch, count, count), Snackbar.LENGTH_LONG)
                            .setAction(R.string.view) { showFailedFetches() }
                            .show()
                    }
                }
            }
        }
    }

    /** Once per session: a dialog that reappears on every resume is not a notice, it is a nag. */
    private var updatesNoticeShown = false

    private fun showAvailableUpdates() {
        if (childFragmentManager.findFragmentByTag("updates") != null) return
        UpdatesDialog().show(childFragmentManager, "updates")
    }

    override fun onUpdateSelected(update: ResultViewModel.AvailableUpdate) {
        val activity = requireActivity() as MainActivity
        when (update) {
            is ResultViewModel.AvailableUpdate.App -> UiUtil.showNewAppUpdateDialog(
                update.release, activity, update.updateUtil, activity,
                PreferenceManager.getDefaultSharedPreferences(activity), activity.installLauncher
            )
            is ResultViewModel.AvailableUpdate.Package -> UiUtil.showNewReleaseUpdateDialog(
                update.release, update.item, activity, activity,
                activity.findViewById(R.id.frame_layout),
                activity.findViewById(R.id.bottomNavigationView),
                activity.installLauncher
            ) { result ->
                result.onSuccess {
                    resultViewModel.dismissUpdate(update)
                    RuntimeManager.reInit(activity)
                }.onFailure { f ->
                    Snackbar.make(activity.findViewById(R.id.frame_layout), f.message ?: "", Snackbar.LENGTH_LONG).apply {
                        anchorView = activity.findViewById(R.id.bottomNavigationView)
                        show()
                    }
                }
            }
        }
    }

    private fun showFailedFetches() {
        if (childFragmentManager.findFragmentByTag("failedFetches") != null) return
        FailedFetchesBottomSheetDialog().show(childFragmentManager, "failedFetches")
    }

    override fun onDownloadAnyway(url: String) {
        lifecycleScope.launch {
            val type = DownloadType.valueOf(sharedPreferences!!.getString("preferred_download_type", "video")!!)
            if (sharedPreferences!!.getBoolean("download_card", true)) {
                withContext(Dispatchers.Main){
                    showSingleDownloadSheet(
                        resultItem = downloadViewModel.createEmptyResultItem(url),
                        type = type,
                        disableUpdateData = true
                    )
                }
            } else {
                val downloadItem = downloadViewModel.createDownloadItemFromResult(
                    result = downloadViewModel.createEmptyResultItem(url),
                    givenType = type
                )
                downloadViewModel.queueDownloads(listOf(downloadItem))
            }
        }
    }

    @SuppressLint("RestrictedApi")
    private fun showSingleDownloadSheet(
        resultItem: ResultItem,
        type: DownloadType,
        disableUpdateData : Boolean = false
    ){
        if(findNavController().currentBackStack.value.firstOrNull {it.destination.id == R.id.downloadBottomSheetDialog} == null &&
            findNavController().currentDestination?.id == R.id.homeFragment
            ){
            //show the fragment if its not in the backstack
            val bundle = Bundle()
            downloadCardViewModel.setResultItem(resultItem)
            downloadCardViewModel.setDownloadItem(null)
            bundle.putSerializable("type", downloadViewModel.getDownloadType(type, resultItem.url))
            if (disableUpdateData) {
                bundle.putBoolean("disableUpdateData", true)
            }
            findNavController().navigate(R.id.downloadBottomSheetDialog, bundle)
        }
    }

    override fun onCardClick(item: ResultItem, add: Boolean) {
        lifecycleScope.launch {
            val selectedObjects = homeAdapter.getSelectedObjectsCount(totalCount)
            if (actionMode == null) actionMode = (getActivity() as AppCompatActivity?)!!.startSupportActionMode(contextualActionBar)
            actionMode?.apply {
                if (selectedObjects == 0){
                    this.finish()
                }else{
                    actionMode?.title = "$selectedObjects ${getString(R.string.selected)}"
                    this.menu.findItem(R.id.select_between).isVisible = false
                    if(selectedObjects == 2){
                        val selectedIDs = contextualActionBar.getSelectedIDs().sortedBy { it }
                        val resultsInMiddle = withContext(Dispatchers.IO){
                            resultViewModel.getResultsBetweenTwoItems(selectedIDs.first(), selectedIDs.last())
                        }.toMutableList()
                        this.menu.findItem(R.id.select_between).isVisible = resultsInMiddle.isNotEmpty()
                    }
                }
            }
        }
    }

    override fun onCardDetailsClick(item: ResultItem) {
        if (parentFragmentManager.findFragmentByTag("resultDetails") == null){
            val bundle = Bundle()
            bundle.putParcelable("result", item)
            findNavController().navigate(R.id.resultCardDetailsDialog, bundle)
        }
    }

    override fun onClick(v: View) {
        val viewIdName: String = try {
            v.tag.toString()
        } catch (e: Exception) {""}
        if (viewIdName.isNotEmpty()) {
            if (viewIdName == "downloadAll") {
                val showDownloadCard = sharedPreferences!!.getBoolean("download_card", true)

                lifecycleScope.launch {
                    val resultIds = withContext(Dispatchers.IO) {
                        resultViewModel.getAllIds()
                    }

                    downloadViewModel.turnResultItemsToProcessingDownloads(resultIds, downloadNow = !showDownloadCard)
                    if (showDownloadCard){
                        findNavController().navigate(R.id.downloadMultipleBottomSheetDialog2)
                    }
                }


            }
        }
    }

    private val contextualActionBar = object : ActionMode.Callback {
        override fun onCreateActionMode(mode: ActionMode?, menu: Menu?): Boolean {
            mode!!.menuInflater.inflate(R.menu.main_menu_context, menu)
            mode.title = "${homeAdapter.getSelectedObjectsCount(totalCount)} ${getString(R.string.selected)}"
            searchBar!!.isEnabled = false
            playlistNameFilterChipGroup.children.forEach { it.isEnabled = false }
            searchBar!!.menu.forEach { it.isEnabled = false }
            (activity as MainActivity).disableBottomNavigation()
            downloadAllFab!!.isVisible = false
            clipboardFab!!.isVisible = false
            return true
        }

        override fun onPrepareActionMode(
            mode: ActionMode?,
            menu: Menu?
        ): Boolean {
            return false
        }

        override fun onActionItemClicked(
            mode: ActionMode?,
            item: MenuItem?
        ): Boolean {
            return when (item!!.itemId) {
                R.id.select_between -> {
                    lifecycleScope.launch {
                        val selectedIDs = getSelectedIDs().toMutableList()
                        val resultsInMiddle = withContext(Dispatchers.IO){
                            resultViewModel.getResultsBetweenTwoItems(selectedIDs.first(), selectedIDs.last())
                        }.toMutableList()
                        if (resultsInMiddle.isNotEmpty()){
                            selectedIDs.addAll(resultsInMiddle.map { it.id })
                            homeAdapter.checkMultipleItems(selectedIDs)
                            actionMode?.title = "${selectedIDs.count()} ${getString(R.string.selected)}"
                        }
                        mode?.menu?.findItem(R.id.select_between)?.isVisible = false
                    }
                    true
                }
                R.id.delete_results -> {
                    val deleteDialog = MaterialAlertDialogBuilder(fragmentContext!!)
                    deleteDialog.setTitle(getString(R.string.you_are_going_to_delete_multiple_items))
                    deleteDialog.setNegativeButton(getString(R.string.cancel)) { dialogInterface: DialogInterface, _: Int -> dialogInterface.cancel() }
                    deleteDialog.setPositiveButton(getString(R.string.ok)) { _: DialogInterface?, _: Int ->
                        lifecycleScope.launch {
                            val selectedObjects = getSelectedIDs()
                            if (selectedObjects.size == totalCount) {
                                resultViewModel.deleteAll()
                            } else {
                                resultViewModel.deleteSelected(selectedObjects)
                            }
                            homeAdapter.clearCheckedItems()
                            actionMode?.finish()
                        }
                    }
                    deleteDialog.show()
                    true
                }
                R.id.download -> {
                    lifecycleScope.launch {
                        val showDownloadCard = sharedPreferences!!.getBoolean("download_card", true)
                        val selectedObjects = getSelectedIDs()

                        if (showDownloadCard && selectedObjects.size == 1) {
                            var resultItem = withContext(Dispatchers.IO) {
                                resultViewModel.getByID(selectedObjects.first())
                            }

                            resultItem?.apply {
                                showSingleDownloadSheet(
                                    resultItem,
                                    downloadViewModel.getDownloadType(url = resultItem.url)
                                )
                            }
                        }else{
                            downloadViewModel.turnResultItemsToProcessingDownloads(selectedObjects, downloadNow = !showDownloadCard)
                            if (showDownloadCard){
                                findNavController().navigate(R.id.downloadMultipleBottomSheetDialog2)
                            }
                        }
                        homeAdapter.clearCheckedItems()
                        actionMode?.finish()
                    }
                    true
                }
                R.id.select_all -> {
                    homeAdapter.checkAll()
                    val selectedCount = homeAdapter.getSelectedObjectsCount(totalCount)
                    mode?.title = "(${selectedCount}) ${resources.getString(R.string.all_items_selected)}"
                    true
                }
                R.id.invert_selected -> {
                    homeAdapter.invertSelected()
                    val selectedCount = homeAdapter.getSelectedObjectsCount(totalCount)
                    actionMode!!.title = "$selectedCount ${getString(R.string.selected)}"
                    if (selectedCount == 0) actionMode?.finish()
                    true
                }
                else -> false
            }
        }

        override fun onDestroyActionMode(mode: ActionMode?) {
            actionMode = null
            (activity as MainActivity).enableBottomNavigation()
            homeAdapter.clearCheckedItems()
            searchBar!!.isEnabled = true
            playlistNameFilterChipGroup.children.forEach { it.isEnabled = true }
            searchBar!!.menu.forEach { it.isEnabled = true }
            searchBar?.expand(appBarLayout!!)

            downloadAllFab!!.isVisible = showDownloadAllFab
            clipboardFab!!.isVisible = showClipboardFab
        }

        suspend fun getSelectedIDs() : List<Long>{
            return if (homeAdapter.inverted || homeAdapter.checkedItems.isEmpty()){
                withContext(Dispatchers.IO){
                    resultViewModel.getItemIDsNotPresentIn(homeAdapter.checkedItems.toList())
                }
            }else{
                homeAdapter.checkedItems.toList()
            }
        }
    }

    private fun checkClipboard(): List<String>?{
        val checkClipboard = sharedPreferences!!.getBoolean("check_clipboard_home", true)
        if (!checkClipboard) return null

        return runCatching {
            val clipboard = requireContext().getSystemService(CLIPBOARD_SERVICE) as ClipboardManager
            val clip = clipboard.primaryClip!!.getItemAt(0).text
            return clip.split("\r","\n").map { it.trim() }.filter { Patterns.WEB_URL.matcher(it).matches() }
        }.getOrNull()
    }


    /** Whether the queue block is on screen; the empty state has to know. */
    private var queueVisible = false

    private fun updateHomeEmpty() {
        val root = view ?: return
        val empty = root.findViewById<android.view.View>(R.id.home_empty) ?: return
        val results = root.findViewById<androidx.recyclerview.widget.RecyclerView>(R.id.recyclerViewHome)
        val hasResults = (results?.adapter?.itemCount ?: 0) > 0
        // The mark and the credit belong to the empty screen, and they go together. He watched them
        // sit there after he pasted a link and pressed download, waiting for the queue row to arrive
        // before they left: the credit had no rule at all and the mark only went when a row or a
        // result appeared. Now a press that is going to bring something back hides them on the press.
        val showing = !queueVisible && !hasResults && !linkSent
        empty.visibility = if (showing) View.VISIBLE else View.GONE
        root.findViewById<android.view.View>(R.id.home_credit)?.visibility =
            if (showing) View.VISIBLE else View.GONE
    }

    /** True from the moment a link is sent until the screen has something to show again. */
    private var linkSent = false

    companion object {
        private const val TAG = "HomeFragment"
    }

    override fun onSearchSuggestionClick(text: String) {
        val res = text.split("\n")
        if (res.size == 1){
            showClipboardFab = false
            clipboardFab?.isVisible = false
            searchView!!.setText(text)
            initSearch(searchView!!)
        }else{
            res.forEach {
                onSearchSuggestionAdd(it)
            }
        }

    }

    override fun onSearchSuggestionAdd(text: String) {
        val items = text.split("\n")

        items.forEach {t ->
            val present = queriesChipGroup!!.children.firstOrNull { (it as Chip).text.toString() == t }
            if (present == null) {
                val chip = layoutinflater!!.inflate(R.layout.input_chip, queriesChipGroup, false) as Chip
                chip.text = t
                chip.chipBackgroundColor = ColorStateList.valueOf(MaterialColors.getColor(requireContext(), R.attr.colorSecondaryContainer, Color.BLACK))
                chip.setOnClickListener {
                    if (queriesChipGroup!!.childCount == 1) queriesConstraint!!.visibility = GONE
                    queriesChipGroup!!.removeView(chip)
                }
                queriesChipGroup!!.addView(chip)
            }

        }

        searchView!!.editText.setText("")
        queriesConstraint?.isVisible = queriesChipGroup?.childCount!! > 0

        searchSuggestionsAdapter?.getList()?.apply {
            if (this.isNotEmpty()) {
                if (this.first().type == SearchSuggestionType.CLIPBOARD){
                    val newList = this.toMutableList().drop(1)
                    searchSuggestionsAdapter?.submitList(newList)
                }
            }

        }
    }

    override fun onSearchSuggestionLongClick(text: String, position: Int) {
        val deleteDialog = MaterialAlertDialogBuilder(requireContext())
        deleteDialog.setTitle(getString(R.string.you_are_going_to_delete) + " \"" + text + "\"?")
        deleteDialog.setNegativeButton(getString(R.string.cancel)) { dialogInterface: DialogInterface, _: Int -> dialogInterface.cancel() }
        deleteDialog.setPositiveButton(getString(R.string.ok)) { _: DialogInterface?, _: Int ->
            resultViewModel.removeSearchQueryFromHistory(text)
            updateSearchViewItems(searchView!!.editText.text.toString())
        }
        deleteDialog.show()
    }

    override fun onSearchSuggestionAddToSearchBar(text: String) {
          searchView!!.editText.setText(text)
          searchView!!.editText.setSelection(searchView!!.editText.length())
    }


    private fun updateMultiplePlaylistResults(playlistTitles: List<String>) {
        playlistNameFilterChipGroup.children.filter { it.tag != "all" }.forEach {
            playlistNameFilterChipGroup.removeView(it)
        }

        if (playlistTitles.isEmpty() || playlistTitles.size == 1) {
            playlistNameFilterScrollView.isVisible = false
            return
        }

        playlistNameFilterChipGroup.children.first().setOnClickListener {
            resultViewModel.setPlaylistFilter("")
        }

        for (t in playlistTitles) {
            val tmp = layoutinflater!!.inflate(R.layout.filter_chip, playlistNameFilterChipGroup, false) as Chip
            tmp.text = t
            tmp.tag = t
            tmp.setOnClickListener {
                resultViewModel.setPlaylistFilter(t)
            }

            playlistNameFilterChipGroup.addView(tmp)
        }

        if (playlistNameFilterChipGroup.children.all { !(it as Chip).isChecked }) {
            (playlistNameFilterChipGroup.children.first() as Chip).isChecked = true
        }

        playlistNameFilterScrollView.isVisible = true
    }
}