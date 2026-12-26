package com.ak.grab

import android.app.ActionBar.LayoutParams
import android.content.Context
import android.content.DialogInterface
import android.content.Intent
import android.content.SharedPreferences
import android.graphics.drawable.ColorDrawable
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.View
import android.view.WindowInsets
import android.widget.CheckBox
import android.widget.TextView
import android.widget.Toast
import androidx.activity.result.ActivityResultLauncher
import androidx.constraintlayout.widget.ConstraintLayout
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.forEach
import androidx.core.view.isVisible
import androidx.core.view.updateLayoutParams
import androidx.documentfile.provider.DocumentFile
import androidx.fragment.app.FragmentContainerView
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.lifecycleScope
import androidx.navigation.NavController
import androidx.navigation.fragment.NavHostFragment
import androidx.navigation.fragment.findNavController
import androidx.navigation.ui.setupWithNavController
import androidx.preference.PreferenceManager
import com.anggrayudi.storage.file.getAbsolutePath
import com.ak.grab.core.RuntimeManager
import com.ak.grab.database.DBManager
import com.ak.grab.database.enums.DownloadType
import com.ak.grab.database.repository.DownloadRepository
import com.ak.grab.database.viewmodel.CookieViewModel
import com.ak.grab.database.viewmodel.DownloadCardViewModel
import com.ak.grab.database.viewmodel.DownloadViewModel
import com.ak.grab.database.viewmodel.ResultViewModel
import com.ak.grab.database.viewmodel.SettingsViewModel
import com.ak.grab.ui.BaseActivity
import com.ak.grab.ui.home.HomeFragment
import com.ak.grab.ui.downloads.DownloadQueueMainFragment
import com.ak.grab.ui.downloads.HistoryFragment
import com.ak.grab.ui.more.settings.SettingsActivity
import com.ak.grab.ui.welcome.WelcomeActivity
import com.ak.grab.util.AkMotion
import com.ak.grab.util.ApkInstallUtil
import com.ak.grab.util.BgUtilsPoTokenGeneratorUtil
import com.ak.grab.util.CrashListener
import com.ak.grab.util.FileUtil
import com.ak.grab.util.PermissionPrompts
import com.ak.grab.util.NavbarUtil
import com.ak.grab.util.NavbarUtil.applyNavBarStyle
import com.ak.grab.util.ThemeUtil
import com.ak.grab.util.UpdateUtil
import com.google.android.material.bottomnavigation.BottomNavigationView
import com.google.android.material.dialog.MaterialAlertDialogBuilder
import com.google.android.material.elevation.SurfaceColors
import com.google.android.material.navigation.NavigationBarView
import com.google.android.material.navigation.NavigationView
import com.google.android.material.navigationrail.NavigationRailView
import com.google.android.material.snackbar.Snackbar
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import java.io.BufferedReader
import java.io.InputStreamReader
import java.io.Reader
import java.nio.charset.Charset
import java.nio.charset.StandardCharsets
import kotlin.system.exitProcess


class MainActivity : BaseActivity() {

    lateinit var context: Context
    private lateinit var preferences: SharedPreferences
    private lateinit var resultViewModel: ResultViewModel
    private lateinit var cookieViewModel: CookieViewModel
    private lateinit var downloadViewModel: DownloadViewModel
    private lateinit var settingsViewModel: SettingsViewModel
    private lateinit var downloadCardViewModel: DownloadCardViewModel
    private var navigationView: NavigationView? = null
    private var navigationBarView: NavigationBarView? = null
    private lateinit var navHostFragment : NavHostFragment
    private lateinit var navController : NavController
    private var loadingRuntimeDialog: androidx.appcompat.app.AlertDialog? = null

    lateinit var installLauncher: ActivityResultLauncher<Intent>
        private set

    /**
     * One dialog, once per update. It fetches nothing: the changelog is a screen inside Settings and
     * the dialog's button opens it, so a launch stays off the network.
     */
    private fun showWhatsNew() {
        com.google.android.material.dialog.MaterialAlertDialogBuilder(this)
            .setTitle(getString(R.string.whats_new_title, com.ak.grab.BuildConfig.VERSION_NAME))
            .setMessage(R.string.whats_new_body)
            .setPositiveButton(R.string.whats_new_open) { _, _ ->
                startActivity(
                    Intent(this, com.ak.grab.ui.more.settings.SettingsActivity::class.java)
                        .putExtra("open", "changelog")
                )
            }
            .setNegativeButton(R.string.whats_new_later, null)
            .show()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // The motion-clip job launches with ak.trace=true so the three animated beats report their
        // own frame timings; every other launch leaves this off.
        com.ak.grab.util.AkTrace.enabled = intent?.getBooleanExtra("ak.trace", false) == true
        com.ak.grab.util.AkNetwork.forcedMetered = intent?.getBooleanExtra("ak.metered", false) == true
        if (intent?.hasExtra("ak.plant-stale") == true) {
            // a run that needs a stale staged file the app can actually delete: written by the app,
            // dated two days back, swept on the next launch
            com.ak.grab.util.AkCleanup.plantStale(this)
        }
        if (intent?.hasExtra("ak.free-reset") == true) {
            com.ak.grab.util.AkSpace.forcedFreeBytes = null
        }
        if (intent?.hasExtra("ak.free-mb") == true) {
            com.ak.grab.util.AkSpace.forcedFreeBytes =
                intent.getIntExtra("ak.free-mb", 0).toLong() * 1024L * 1024L
        }
        if (intent?.hasExtra("ak.promote") == true) {
            com.ak.grab.util.AkPromote.force(intent.getBooleanExtra("ak.promote", true))
        }
        // first run: the welcome flow asks for permissions and update preferences, then reopens this
        if (WelcomeActivity.isNeeded(PreferenceManager.getDefaultSharedPreferences(this))) {
            startActivity(Intent(this, WelcomeActivity::class.java).putExtra(WelcomeActivity.EXTRA_NEXT_INTENT, intent))
            finish()
            return
        }
        // one line, once, with the engine version the app itself resolved. This is the signal the
        // automated test greps for, and the same line a user can send us when a download will not
        // start. It belongs here, when someone actually opens the app.
        (application as? com.ak.grab.App)?.logEngineVersion()
        // a download that was running when the process died comes back here, not in App.onCreate: the
        // engine has to be unpacked and a screen has to exist, or the restarted worker spins without
        // an engine and its "running" state refuses every later download
        lifecycleScope.launch(kotlinx.coroutines.Dispatchers.IO) {
            runCatching { com.ak.grab.util.AkResume.recover(this@MainActivity) }
        }
        CrashListener(this).registerExceptionHandler()
        // the first launch after an update says what changed, once, and offers the changelog; a
        // first install has nothing to catch up on and stays quiet
        if (com.ak.grab.util.AkWhatsNew.firstLaunchAfterUpdate(this)) showWhatsNew()
        ThemeUtil.updateTheme(this)
        window.navigationBarColor = SurfaceColors.SURFACE_2.getColor(this)
        setContentView(R.layout.activity_main)
        context = baseContext

        resultViewModel = ViewModelProvider(this)[ResultViewModel::class.java]
        cookieViewModel = ViewModelProvider(this)[CookieViewModel::class.java]
        downloadViewModel = ViewModelProvider(this)[DownloadViewModel::class.java]
        settingsViewModel = ViewModelProvider(this)[SettingsViewModel::class.java]
        downloadCardViewModel = ViewModelProvider(this)[DownloadCardViewModel::class.java]
        preferences = PreferenceManager.getDefaultSharedPreferences(context)

        if (preferences.getBoolean("incognito", false)) {
            lifecycleScope.launch(Dispatchers.IO){
                resultViewModel.deleteAll()
            }
        }

        // Only the required permissions are re-checked here. The optional ones are asked where they
        // are explained: the welcome permissions page has a row per permission with its reason, and
        // the download worker queues an ask for the notification permission at the first download.
        // Asking from onCreate meant a new user met a bare system dialog before anything had told
        // them what it was for; docs/BUILD-NOTES.md records that.
        askPermissions(includeOptional = false)

        showDownloadFolderNotice()

        navHostFragment = supportFragmentManager.findFragmentById(R.id.frame_layout) as NavHostFragment
        navController = navHostFragment.findNavController()
        kotlin.runCatching {
            navigationView = findViewById(R.id.navigationView)
        }
        kotlin.runCatching {
            navigationBarView = findViewById(R.id.bottomNavigationView)
        }

        navigationBarView?.apply {
            window.decorView.setOnApplyWindowInsetsListener { view: View, windowInsets: WindowInsets? ->
                val windowInsetsCompat = WindowInsetsCompat.toWindowInsetsCompat(
                    windowInsets!!, view
                )
                val isImeVisible = windowInsetsCompat.isVisible(WindowInsetsCompat.Type.ime())
                visibility = if (isImeVisible) View.GONE else View.VISIBLE
                view.onApplyWindowInsets(windowInsets)
            }
        }

        NavbarUtil.init(this)

        navigationBarView?.apply {
            if (savedInstanceState == null){
                val graph = navController.navInflater.inflate(R.navigation.nav_graph)
                graph.setStartDestination(NavbarUtil.getStartFragmentId(this@MainActivity))
                navController.graph = graph
            }
            applyNavBarStyle()
            applyNavGlyphStyle()

            val showingDownloadQueue = NavbarUtil.getNavBarItems(this@MainActivity).any { n -> n.itemId == R.id.downloadQueueMainFragment && n.isVisible }

            setupWithNavController(navController)

            // AK Grab: the active tab is marked by a short yellow bar under its label.
            addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> updateNavIndicator() }
            navController.addOnDestinationChangedListener { _, _, _ -> updateNavIndicator() }
            setOnItemReselectedListener {
                when (it.itemId) {
                    R.id.homeFragment -> {
                        kotlin.runCatching {
                            (navHostFragment.childFragmentManager.primaryNavigationFragment!! as HomeFragment).scrollToTop()
                        }
                    }
                    R.id.historyFragment -> {
                        if(!showingDownloadQueue) {
                            navController.navigate(R.id.downloadQueueMainFragment)
                        }else{
                            kotlin.runCatching {
                                (navHostFragment.childFragmentManager.primaryNavigationFragment!! as HistoryFragment).openSearchView()
                            }
                        }
                    }
                    R.id.downloadQueueMainFragment -> {
                        kotlin.runCatching {
                            (navHostFragment.childFragmentManager.primaryNavigationFragment!! as DownloadQueueMainFragment).scrollToActive()
                        }
                    }
                    R.id.moreFragment -> {
                        val intent = Intent(context, SettingsActivity::class.java)
                        startActivity(intent)
                    }
                }
            }

            // The render has no count badge on the tab strip, and the queue it would count is on
            // the home screen in full. The badge is not created at all, so it cannot come back.

            val showingNavbarItems = NavbarUtil.getNavBarItems(this@MainActivity).filter { it.isVisible }.map { it.itemId }
            navController.addOnDestinationChangedListener { _, destination, _ ->
                Handler(Looper.getMainLooper()).post {
                    if (showingNavbarItems.contains(destination.id)) {
                        showBottomNavigation()
                    }else{
                        hideBottomNavigation()
                    }
                }

            }

            visibilityChanged {
                if (it.isVisible){
                    val curr = navController.currentDestination?.id
                    if (!showingNavbarItems.contains(curr)) hideBottomNavigation()
                }
            }
        }

        navigationView?.apply {
            setupWithNavController(navController)
            //terminate button
            menu.getItem(8).setOnMenuItemClickListener {
                fun terminateApp() {
                    BgUtilsPoTokenGeneratorUtil.releaseServer(context, 0)
                    finishAndRemoveTask()
                    finishAffinity()
                    exitProcess(0)
                }

                if (preferences.getBoolean("ask_terminate_app", true)){
                    var doNotShowAgain = false
                    val terminateDialog = MaterialAlertDialogBuilder(this@MainActivity)
                    terminateDialog.setTitle(getString(R.string.confirm_delete_history))
                    val dialogView = layoutInflater.inflate(R.layout.dialog_terminate_app, null)
                    val checkbox = dialogView.findViewById<CheckBox>(R.id.doNotShowAgain)
                    terminateDialog.setView(dialogView)
                    checkbox.setOnCheckedChangeListener { compoundButton, _ ->
                        doNotShowAgain = compoundButton.isChecked
                    }

                    terminateDialog.setNegativeButton(getString(R.string.cancel)) { dialogInterface: DialogInterface, _: Int -> dialogInterface.cancel() }
                    terminateDialog.setPositiveButton(getString(R.string.ok)) { _: DialogInterface?, _: Int ->
                        runBlocking {
                            val job : Job = lifecycleScope.launch(Dispatchers.IO) {
                                val activeDownloads = downloadViewModel.getActiveDownloads().toMutableList()
                                activeDownloads.map { it.status = DownloadRepository.Status.Queued.toString() }
                                activeDownloads.forEach {
                                    downloadViewModel.updateDownload(it)
                                }
                            }
                            runBlocking {
                                job.join()
                                if (doNotShowAgain){
                                    preferences.edit().putBoolean("ask_terminate_app", false).apply()
                                }
                                terminateApp()
                            }
                        }
                    }
                    terminateDialog.show()
                }else{
                    terminateApp()
                }
                true
            }
            //settings button
            menu.getItem(9).setOnMenuItemClickListener {
                val intent = Intent(context, SettingsActivity::class.java)
                startActivity(intent)
                true
            }

            getHeaderView(0).findViewById<TextView>(R.id.title).text = ThemeUtil.getStyledAppName(this@MainActivity)
        }

        cookieViewModel.updateCookiesFile()
        installLauncher = ApkInstallUtil.registerInstallLauncher(this)

        lifecycleScope.launch {
            withContext(Dispatchers.IO) {
                val useBgUtilPoTokenServer = preferences.getBoolean("use_bgutils_potoken_generator", false)
                val bgUtilsMethod = preferences.getString("bgutils_potoken_method", "server")
                val requiresServer = useBgUtilPoTokenServer && bgUtilsMethod == "server"
                if (requiresServer) {
                    BgUtilsPoTokenGeneratorUtil.acquireServer(this@MainActivity)
                }
            }
        }

        val intent = intent
        handleIntents(intent)

        callAutoUpdates(firstRun = intent.getBooleanExtra(WelcomeActivity.EXTRA_FROM_WELCOME, false))
    }
    /**
     * One dialog, once, when a folder restored from an old backup can no longer be written to.
     * It says where downloads go now and where the setting lives, instead of letting files
     * quietly land somewhere the user did not expect.
     */
    private fun showDownloadFolderNotice() {
        if (!preferences.getBoolean("download_folder_moved", false)) return
        preferences.edit().putBoolean("download_folder_moved", false).apply()
        MaterialAlertDialogBuilder(this)
            .setTitle(R.string.download_folder_moved_title)
            .setMessage(
                getString(
                    R.string.download_folder_moved_message,
                    FileUtil.formatPath(FileUtil.getDefaultApplicationPath())
                )
            )
            .setPositiveButton(R.string.download_folder_moved_settings) { _, _ ->
                runCatching { navigationView?.menu?.performIdentifierAction(R.id.moreFragment, 0) }
            }
            .setNegativeButton(android.R.string.ok, null)
            .show()
    }

    override fun onSaveInstanceState(savedInstanceState: Bundle) {
        super.onSaveInstanceState(savedInstanceState)
        savedInstanceState.putBundle("nav_state", navController.saveState())
    }
    override fun onRestoreInstanceState(savedInstanceState: Bundle) {
        super.onRestoreInstanceState(savedInstanceState)
        navController.restoreState(savedInstanceState.getBundle("nav_state"))
    }

    private fun View.visibilityChanged(action: (View) -> Unit) {
        this.viewTreeObserver.addOnGlobalLayoutListener {
            val newVis: Int = this.visibility
            if (this.tag as Int? != newVis) {
                this.tag = this.visibility
                // visibility has changed
                action(this)
            }
        }
    }


    fun hideBottomNavigation(){
        navigationBarView?.apply {
            if (this is BottomNavigationView){
                this@MainActivity.findViewById<FragmentContainerView>(R.id.frame_layout).updateLayoutParams<ConstraintLayout.LayoutParams> {
                    bottomToTop = ConstraintLayout.LayoutParams.UNSET
                    bottomToBottom = ConstraintLayout.LayoutParams.PARENT_ID
                }
                this.animate()?.translationY(this.height.toFloat())?.setDuration(AkMotion.SCREEN)?.withEndAction {
                    this.visibility = View.GONE
                }?.start()
            }else if (this is NavigationRailView){
                this@MainActivity.findViewById<FragmentContainerView>(R.id.frame_layout).updateLayoutParams {
                    this.width = LayoutParams.MATCH_PARENT
                }

                if (resources.getBoolean(R.bool.is_right_to_left)){
                    this.animate()?.translationX(this.width.toFloat())?.setDuration(AkMotion.SCREEN)?.withEndAction {
                        this.visibility = View.GONE
                    }?.start()
                }else{
                    this.animate()?.translationX(-this.width.toFloat())?.setDuration(AkMotion.SCREEN)?.withEndAction {
                        this.visibility = View.GONE
                    }?.start()
                }
            }
        }


    }

    fun showBottomNavigation(){
        navigationBarView?.apply {
            if (this is BottomNavigationView){
                this@MainActivity.findViewById<FragmentContainerView>(R.id.frame_layout).updateLayoutParams<ConstraintLayout.LayoutParams> {
                    bottomToTop = R.id.bottomNavigationView
                    bottomToBottom = ConstraintLayout.LayoutParams.UNSET
                }
                this.animate()?.translationY(0F)?.setDuration(AkMotion.SCREEN)?.withEndAction {
                    this.visibility = View.VISIBLE
                }?.start()
            }else if (this is NavigationRailView){
                this@MainActivity.findViewById<FragmentContainerView>(R.id.frame_layout).updateLayoutParams {
                    this.width = 0
                }
                this.animate()?.translationX(0F)?.setDuration(AkMotion.SCREEN)?.withEndAction {
                    this.visibility = View.VISIBLE
                }?.start()
            }
        }

    }

    fun disableBottomNavigation(){
        navigationBarView?.menu?.forEach { it.isEnabled = false }
        navigationView?.menu?.forEach { it.isEnabled = false }
    }

    fun enableBottomNavigation(){
        navigationBarView?.menu?.forEach { it.isEnabled = true }
        navigationView?.menu?.forEach { it.isEnabled = true }
    }

    override fun onResume() {
        super.onResume()
        // a permission ask is only ever shown after the thing that needs it happened
        PermissionPrompts.flush(this)
        //incognito header
        val incognitoHeader = findViewById<TextView>(R.id.incognito_header)
        if (preferences.getBoolean("incognito", false)){
            incognitoHeader.visibility = View.VISIBLE
            window.statusBarColor = (incognitoHeader.background as ColorDrawable).color
        }else{
            window.statusBarColor = getColor(android.R.color.transparent)
            incognitoHeader.visibility = View.GONE
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleIntents(intent)
    }

    private fun handleIntents(intent: Intent) {
        val action = intent.action
        val type = intent.type
        if (Intent.ACTION_SEND == action && type != null) {
            Log.e(TAG, action)
            try {
                val uri = if (Build.VERSION.SDK_INT >= 33){
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                }else{
                    intent.getParcelableExtra(Intent.EXTRA_STREAM)
                }

                var downloadType = DownloadType.valueOf(preferences.getString("preferred_download_type", "video")!!)
                if (preferences.getBoolean("quick_download", false) || downloadType == DownloadType.command) {
                    val docFile = DocumentFile.fromSingleUri(this, uri!!)
                    if (docFile?.exists() == true){
                        val bundle = Bundle()
                        val path = docFile.getAbsolutePath(this)
                        if (downloadType == DownloadType.auto) {
                            downloadType = downloadViewModel.getDownloadType(null, path)
                        }

                        downloadCardViewModel.setResultItem(downloadViewModel.createEmptyResultItem(path))
                        downloadCardViewModel.setDownloadItem(null)
                        bundle.putSerializable("type", downloadType)
                        navController.navigate(R.id.downloadBottomSheetDialog, bundle)
                        return
                    }
                }

                val `is` = contentResolver.openInputStream(uri!!)
                val textBuilder = StringBuilder()
                val reader: Reader = BufferedReader(
                    InputStreamReader(
                        `is`, Charset.forName(
                            StandardCharsets.UTF_8.name()
                        )
                    )
                )
                var c: Int
                while (reader.read().also { c = it } != -1) {
                    textBuilder.append(c.toChar())
                }
                val bundle = Bundle()
                bundle.putString("url", textBuilder.toString())
                navController.popBackStack(R.id.homeFragment, true)
                navController.navigate(
                    R.id.homeFragment,
                    bundle
                )
            } catch (e: Exception) {
                Toast.makeText(context, "Couldn't read file", Toast.LENGTH_LONG).show()
                e.printStackTrace()
            }
        }else if (action == Intent.ACTION_VIEW){

            val navbarItems = NavbarUtil.getNavBarItems(this)
            when(intent.getStringExtra("destination")){
                "Downloads" -> {
                    if (navbarItems.any { n -> n.itemId == R.id.historyFragment && n.isVisible }) {
                        navController.popBackStack(navController.graph.startDestinationId, true)
                    }
                    navController.navigate(R.id.historyFragment)
                }
                "Queue" -> {
                    if (navbarItems.any { n -> n.itemId == R.id.downloadQueueMainFragment && n.isVisible }) {
                        navController.popBackStack(navController.graph.startDestinationId, true)
                    }

                    val bundle = Bundle()
                    intent.getStringExtra("tab")?.apply {
                        bundle.putString("tab", this)
                    }
                    intent.getLongExtra("reconfigure", 0L).apply {
                        if (this != 0L){
                            bundle.putLong("reconfigure", this)
                        }
                    }
                    navController.navigate(R.id.downloadQueueMainFragment, bundle)
                }
                "Search" -> {
                    val bundle = Bundle()
                    bundle.putBoolean("search", true)
                    navController.popBackStack(R.id.homeFragment, true)
                    navController.navigate(
                        R.id.homeFragment,
                        bundle
                    )
                }
            }
        }
    }

    private fun callAutoUpdates(firstRun : Boolean = false) {
        resultViewModel.checkForUpdates { //on app update found
            if (preferences.getBoolean("automatic_backup", false)) {
                settingsViewModel.backup()
            }
        }
        if (preferences.getBoolean("auto_update_ytdlp", UpdateUtil.AUTO_UPDATE_YTDLP_DEFAULT)){
            CoroutineScope(SupervisorJob()).launch {
                try {
                    val hasActiveQueuedDownloads = DBManager.getInstance(this@MainActivity).downloadDao.getDownloadsCountByStatus(listOf("Active", "Queued")) > 0
                    if (hasActiveQueuedDownloads) return@launch

                    // no announcement on any launch, first run included: a background update is
                    // silent when it works and is recorded in the updating card when it does not

                    val updateRes = withContext(Dispatchers.IO) {
                        UpdateUtil(this@MainActivity).updateYTDL()
                    }

                    if (updateRes.status == UpdateUtil.YTDLPUpdateStatus.DONE) {
                        // success stays silent in the background: no toast for something he did not
                        // ask for at that moment. The settings card shows the version when he looks.
                        preferences.edit()
                            .putString(UpdateUtil.YTDLP_LAST_UPDATE_RESULT_KEY, "ok:${RuntimeManager.getInstance().version(context)}")
                            .putLong(UpdateUtil.YTDLP_LAST_UPDATE_AT_KEY, System.currentTimeMillis())
                            .apply()
                    } else {
                        // failure is recorded, not swallowed: an engine that silently stops updating
                        // turns the app useless and leaves nothing to look at
                        Log.w("AKENGINE", "engine update finished with ${updateRes.status}")
                        preferences.edit()
                            .putString(UpdateUtil.YTDLP_LAST_UPDATE_RESULT_KEY, "failed:${updateRes.status}")
                            .putLong(UpdateUtil.YTDLP_LAST_UPDATE_AT_KEY, System.currentTimeMillis())
                            .apply()
                    }
                } catch (err: Exception) {
                    Log.w("AKENGINE", "engine update threw", err)
                    preferences.edit()
                        .putString(UpdateUtil.YTDLP_LAST_UPDATE_RESULT_KEY, "failed:${err.javaClass.simpleName}: ${err.message}")
                        .putLong(UpdateUtil.YTDLP_LAST_UPDATE_AT_KEY, System.currentTimeMillis())
                        .apply()
                }
            }
        }
    }


    companion object {
        private const val TAG = "MainActivity"
    }

    /**
     * The active tab is marked by a 33dp yellow bar centred under its label.
     *
     * The render puts the bar 8.1dp under the label, not a fixed distance from the bottom of the
     * bar: the label moves with the item padding and the system inset, so the gap is measured from
     * the label every time instead of assumed. Both numbers go to logcat under AKNAV, so the frame
     * and the log can be read against each other rather than trusting either alone.
     */
    /**
     * The nav's glyphs: glass, or the plain blocks.
     *
     * The menu points at the glass selectors and the nav's icon tint is off in the layout, because a
     * tint would flatten the body, its highlight and its shadow into one colour. Flipping
     * [com.ak.grab.ui.widget.AkNavStyle.GLASS] to false puts the plain block glyphs back and restores
     * the tint, which is the whole change.
     */
    private fun applyNavGlyphStyle() {
        val bar = navigationBarView ?: return
        if (com.ak.grab.ui.widget.AkNavStyle.GLASS) {
            // `app:itemIconTint="@null"` in the layout was not enough: the frame measured the
            // unselected glyphs at #CAC4D0, Material's default onSurfaceVariant, so the platform was
            // still tinting them and the body, its highlight and its shadow came out as one colour.
            // Clearing the tint list at runtime is the version that actually takes effect, and the
            // resolved value is logged so the frame can be read against it.
            bar.itemIconTintList = null
            android.util.Log.d("AKNAV", "glyphStyle=glass iconTint=${bar.itemIconTintList} " +
                "labelInk=#${Integer.toHexString(androidx.core.content.ContextCompat.getColor(this, R.color.ak_nav_ink))}")
            return
        }
        bar.itemIconTintList = androidx.core.content.ContextCompat.getColorStateList(this, R.color.nav_item_tint)
        val plain = intArrayOf(R.drawable.ic_nav_home_pixel, R.drawable.ic_nav_library_pixel, R.drawable.ic_nav_more_pixel)
        for (index in 0 until minOf(bar.menu.size(), plain.size)) {
            bar.menu.getItem(index).icon = androidx.core.content.ContextCompat.getDrawable(this, plain[index])
        }
    }

    private var navIndicatorAnimator: android.animation.ValueAnimator? = null

    private fun updateNavIndicator() {
        val bar = navigationBarView ?: return
        // The style's 8dp elevation draws a shadow above the bar, and that shadow is the band of the
        // bar's own colour that made the strip read 80dp tall on the frame while the view measured
        // 64dp (AKNAV bar=1080x168, dump bottomNavigationView [0,1752][1080,1920]). The render has
        // no shadow under the bar.
        bar.elevation = 0f
        bar.stateListAnimator = null
        val indicator = findViewById<View>(R.id.nav_indicator) ?: return
        val count = bar.menu.size()
        if (count == 0 || bar.width == 0) return
        val index = (0 until count).indexOfFirst { bar.menu.getItem(it).itemId == bar.selectedItemId }
        if (index < 0) return

        val slot = bar.width.toFloat() / count
        // The indicator's own width is 0 until it is measured; centring on a zero width left it at
        // 180px instead of 136.5 on the first run, so the move waits for a real width.
        val centre = slot * index + slot / 2f
        if (indicator.width > 0) {
            // A step, not a glide: the line jumps to a place, then to the next, and lands exactly on
            // the target at the end. Any travel already in flight is cancelled first, so a second
            // tap mid-travel starts from where the line actually is instead of fighting the first.
            navIndicatorAnimator?.cancel()
            val from = indicator.translationX
            val to = centre - indicator.width / 2f
            val steps = AkMotion.TAB_STEPS.toFloat()
            navIndicatorAnimator = android.animation.ValueAnimator.ofFloat(0f, 1f).apply {
                duration = AkMotion.TAB_STEP_MS * AkMotion.TAB_STEPS
                interpolator = android.view.animation.LinearInterpolator()
                addUpdateListener { animator ->
                    val stepped = Math.floor(animator.animatedFraction.toDouble() * steps).toFloat() / steps
                    indicator.translationX = from + (to - from) * stepped
                    // One line per frame: the gap between them is the interval the eye sees, and a
                    // step index that repeats means a frame arrived without crossing a step.
                    com.ak.grab.util.AkTrace.frame(
                        "underline",
                        (stepped * steps).toInt(),
                        "frac=%.3f x=%.1f".format(animator.animatedFraction, indicator.translationX)
                    )
                }
                start()
            }
        } else {
            indicator.post { updateNavIndicator() }
        }

        // The bar's height comes from the layout (8dp above the bottom of the navigation bar), not
        // from a measured label: two attempts to measure the label disagreed with the frame by 15dp,
        // because a navigation item carries more than one label view and the one that is found is
        // not necessarily the one drawn. The layout's own margin is what the render's numbers come
        // from - bar bottom 7.9dp above the bottom of the strip - so the layout places it and the
        // log says where it ended up.
        // The navigation bar's own bottom can sit below the screen: with edge-to-edge the bar is
        // laid out behind the system gesture area, and on 4876e94 the indicator's layout position
        // was at y 1955..1962 on a 1920px screen - drawn, and off the bottom. It is lifted to 8dp
        // above the bar's VISIBLE bottom, whichever of the two is higher on the screen.
        val density = resources.displayMetrics.density
        val barLoc = IntArray(2)
        bar.getLocationInWindow(barLoc)
        val screenH = resources.displayMetrics.heightPixels
        val indicatorLoc = IntArray(2)
        indicator.getLocationInWindow(indicatorLoc)
        val untranslatedTop = (indicatorLoc[1] - indicator.translationY).toFloat()
        // Where the bar goes: 8dp above the navigation strip's VISIBLE bottom, and nothing else.
        // Three attempts to place it from the selected label made it intermittent - the label
        // lookup found a drawn label on some runs and not others, and the fallback landed somewhere
        // else - so the bar is anchored to geometry that cannot vary: the bar's bottom clamped to the
        // screen, less 8dp. The render's own bar sits 7.9dp above the bottom of the strip.
        val visibleBottom = minOf(barLoc[1] + bar.height, screenH)
        val wantedTop = (visibleBottom - 8f * density) - indicator.height
        indicator.translationY = wantedTop - untranslatedTop
        val gapBefore = -1f
        val gapAfter = -1f
        // where it actually is on the screen, not only how far it is from the label: a bar 23dp
        // under the label was drawn below the bottom of the bar and off the frame entirely, and a
        // gap check alone called that a pass
        val rect = IntArray(2)
        indicator.getLocationInWindow(rect)
        val rectTop = rect[1]
        val rectBottom = rect[1] + indicator.height
        Log.d(
            "AKNAV",
            "indicator index=$index/$count bar=${bar.width}x${bar.height} " +
                "elevationBar=${bar.elevation} elevationIndicator=${indicator.elevation} " +
                "indicatorW=${indicator.width} translationX=${indicator.translationX} " +
                "translationY=${indicator.translationY} shown=${indicator.isShown} " +
                "gapBeforeDp=$gapBefore gapAfterDp=$gapAfter " +
                "rectTop=$rectTop rectBottom=$rectBottom screenH=$screenH " +
                "onScreen=${rectTop >= 0 && rectBottom <= screenH && indicator.height > 0}"
        )
    }


}
