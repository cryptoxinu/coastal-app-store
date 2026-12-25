package app.coastal.android

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.*
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.*
import app.coastal.board.*
import app.coastal.core.*
import android.Manifest.permission.*
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.PredictiveBackHandler
import androidx.compose.ui.graphics.graphicsLayer
import android.animation.ValueAnimator
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.Saver
import kotlinx.serialization.json.Json
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    private val coastal get() = application as Coastal
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Coastal is always dark, so its icons stay light even when the phone's own theme is light.
        val bars = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT)
        enableEdgeToEdge(bars, bars)
        setContent { CoastalTheme { Home(coastal) } }
    }
    override fun onStart() {
        super.onStart()
        coastal.visible(true)
    }
    override fun onStop() {
        if (!isChangingConfigurations) coastal.visible(false)
        super.onStop()
    }
}

// Some Android 12 phones ignore a request for precise location alone, so approximate always goes with it.
internal fun Context.ridePermissions(routes: Boolean): List<String> = buildList {
    if (Build.VERSION.SDK_INT >= 33 && !allowed(POST_NOTIFICATIONS)) add(POST_NOTIFICATIONS)
    if (routes && !allowed(ACCESS_FINE_LOCATION)) {
        add(ACCESS_COARSE_LOCATION)
        add(ACCESS_FINE_LOCATION)
    }
}

/// A known board only needs a connection. Without an address, Coastal has to search.
private fun permissions(address: String?) = if (address == null) scanPermissions else connectPermissions

enum class Screen { Board, Rides, Garage, Find, Customize, Setup, Detail, Agreement, Privacy, Location, Help, Remote, Mode }

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun Frame(tab: Screen, navigate: (Screen) -> Unit, back: () -> Unit, editing: Boolean = false, content: @Composable () -> Unit) {
    val tabs = listOf(Screen.Board, Screen.Rides, Screen.Garage)
    // Connecting happens on Board, so nothing around it moves.
    val home = if (tab == Screen.Find) Screen.Board else tab
    val icons = listOf(R.drawable.deck, R.drawable.route, R.drawable.garage)
    val caption = when (tab) {
        Screen.Board, Screen.Rides, Screen.Garage -> tab.name
        Screen.Agreement -> "Before you ride"
        Screen.Privacy -> "Settings and privacy"
        Screen.Location -> "Location"
        Screen.Detail -> "Ride details"
        Screen.Setup -> if (editing) "Edit setup" else "New setup"
        Screen.Customize -> "Your board"
        Screen.Find -> "Connect"
        Screen.Help -> "How to pair"
        Screen.Remote -> "New remote"
        Screen.Mode -> "Ride mode"
    }
    // The pane's title is what TalkBack says when one screen replaces another.
    Column(Modifier.fillMaxSize().semantics { paneTitle = caption }.background(road).safeDrawingPadding().imePadding()) {
        if (home !in tabs) {
            TopAppBar(title = { Heading(caption, style = if (largeText || windowWidth < 350.dp) heading else title) },
                navigationIcon = {
                    IconButton(onClick = back) { Icon(painterResource(R.drawable.back), "Back") }
                }, colors = TopAppBarDefaults.topAppBarColors(containerColor = road),
                windowInsets = WindowInsets(0))
        }
        Box(Modifier.weight(1f)) { content() }
        if (home in tabs) {
            NavigationBar(containerColor = surface, windowInsets = WindowInsets(0)) {
                tabs.forEachIndexed { i, screen ->
                    NavigationBarItem(selected = home == screen, onClick = { navigate(screen) },
                        icon = { Icon(painterResource(icons[i]), null) },
                        label = { Text(screen.name, style = label) },
                        colors = NavigationBarItemDefaults.colors(selectedIconColor = ember, selectedTextColor = ember,
                            indicatorColor = raised, unselectedIconColor = quiet, unselectedTextColor = quiet))
                }
            }
        }
    }
}

/// After two refusals Android stops asking, so only its settings can allow access.
@Composable
fun AccessRefused(text: String, close: () -> Unit) {
    val context = LocalContext.current
    AlertDialog(onDismissRequest = close, text = { Text(text) },
        confirmButton = {
            TextButton({
                close()
                context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${context.packageName}")))
            }) { Text("Open Settings", style = heading, color = ink) }
        },
        dismissButton = { TextButton(close) { Text("Not now", style = heading, color = ink) } })
}

@Composable
private fun Home(app: Coastal) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val busy by app.busy.collectAsStateWithLifecycle()
    val loading by app.loading.collectAsStateWithLifecycle()
    val review by app.review.collectAsStateWithLifecycle()
    val error by app.storage.error.collectAsStateWithLifecycle()
    val settings by app.garage.collectAsStateWithLifecycle()
    val live by app.live.collectAsStateWithLifecycle()
    val active by app.active.collectAsStateWithLifecycle()
    val paused by app.paused.collectAsStateWithLifecycle()
    val step by app.step.collectAsStateWithLifecycle()
    val visits by app.visits.collectAsStateWithLifecycle()
    val search by app.search.collectAsStateWithLifecycle()
    val history by app.storage.rides.collectAsStateWithLifecycle(emptyList())
    val rides = history.filterNot { it.id == active?.id }
    var tab by rememberSaveable { mutableStateOf(Screen.Board) }
    var draft by rememberSaveable(stateSaver = Saver<Profile?, String>(
        save = { it?.let { board -> Json.encodeToString(board) } },
        restore = { Json.decodeFromString<Profile>(it) }
    )) { mutableStateOf<Profile?>(null) }
    var originalId by rememberSaveable { mutableStateOf<String?>(null) }
    val original = settings?.kits?.find { it.id == originalId }
    var detail by rememberSaveable { mutableStateOf<String?>(null) }
    var reconnect by rememberSaveable { mutableStateOf<String?>(null) }
    var scanReason by rememberSaveable { mutableStateOf(false) }
    var returnTo by rememberSaveable { mutableStateOf(Screen.Board) }
    var refused by rememberSaveable { mutableStateOf<String?>(null) }
    val export = rememberLauncherForActivityResult(CreateDocument("application/json")) { uri ->
        if (uri != null) app.export(uri)
    }
    val bluetooth = rememberLauncherForActivityResult(RequestMultiplePermissions()) {
        val address = reconnect
        if (permissions(address).all(app::allowed)) address?.let(app::connect) ?: app.scan()
        else refused = "Allow ${if (Build.VERSION.SDK_INT < 31) "Location" else "Nearby devices"} to find your board."
    }
    val location = rememberLauncherForActivityResult(RequestMultiplePermissions()) {
        if (app.permits(Entry.Connect) && app.allowed(ACCESS_FINE_LOCATION)) app.garage.value?.let { value -> app.save(value.copy(routes = true)) }
        else refused = "Routes are off. Rides still record without location."
    }
    val rideAccess = rememberLauncherForActivityResult(RequestMultiplePermissions()) { app.startRide() }
    val picker = rememberLauncherForActivityResult(PickVisualMedia()) { uri ->
        if (uri != null) scope.launch {
            try {
                val photo = app.copyPhoto(uri)
                if (tab == Screen.Customize && draft != null) {
                    app.discardDraftPhoto(draft?.photo)
                    draft = draft?.copy(photo = photo, finish = Finish.Photo, underside = false)
                } else app.discardDraftPhoto(photo)
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { app.storage.report("Photo didn’t open. Choose another.", e) }
        }
    }

    fun access(address: String?) {
        if (!app.permits(Entry.Connect, true)) return
        reconnect = address
        if (permissions(address).all(app::allowed)) address?.let(app::connect) ?: app.scan()
        else if (Build.VERSION.SDK_INT < 31) {
            scanReason = true
            returnTo = tab
            tab = Screen.Location
        } else bluetooth.launch(permissions(address))
    }
    /// A board that has just connected stays connected.
    fun leaveSearch() {
        if (tab == Screen.Find && live.phase != Phase.Live) app.cancelSearch()
    }
    fun back() {
        leaveSearch()
        if (tab == Screen.Customize) {
            app.discardDraftPhoto(draft?.photo)
            draft = null
        }
        tab = when (tab) {
            Screen.Location, Screen.Help -> returnTo
            Screen.Remote, Screen.Mode -> Screen.Help
            Screen.Privacy -> Screen.Garage
            Screen.Agreement -> {
                app.review.value = false
                if (app.policies.allowed(Entry.Connect, app.garage.value?.agreement)) Screen.Privacy else Screen.Board
            }
            Screen.Detail -> Screen.Rides
            Screen.Setup -> Screen.Customize
            else -> Screen.Board
        }
    }
    fun edit() {
        draft = app.garage.value?.board
        tab = Screen.Customize
    }
    fun find() {
        if (!app.permits(Entry.Scan, true)) return
        app.prepareSearch()
        tab = Screen.Find
        access(null)
    }
    fun help() {
        returnTo = tab
        tab = Screen.Help
    }
    fun decide(terms: Boolean, risks: Boolean) {
        app.decide(terms, risks)
        tab = Screen.Board
    }
    LaunchedEffect(review, active?.id, settings?.agreement, settings?.declined, busy) {
        val local = settings ?: return@LaunchedEffect
        if (busy || active != null) return@LaunchedEffect
        val accepted = app.permits(Entry.Connect)
        if (review || (local.agreement != null && !accepted && !local.declined)) {
            if (tab != Screen.Agreement) tab = Screen.Agreement
        }
    }
    // Without notifications, nothing else tells a returning rider that a ride is still open.
    var seen by rememberSaveable { mutableIntStateOf(0) }
    LaunchedEffect(visits) {
        if (visits != seen && active != null && tab in setOf(Screen.Rides, Screen.Garage, Screen.Detail)) tab = Screen.Board
        seen = visits
    }
    var progress by remember { mutableFloatStateOf(0f) }
    PredictiveBackHandler(tab != Screen.Board) { events ->
        try {
            events.collect { progress = it.progress }
            back()
        } finally {
            progress = 0f
        }
    }
    LaunchedEffect(live.phase, tab) {
        if (tab != Screen.Find || live.phase !in setOf(Phase.Live, Phase.Changed) || search.scanning) return@LaunchedEffect
        // Long enough to see the board light up and its charge arrive.
        if (live.phase == Phase.Live) delay(1300)
        tab = Screen.Board
    }
    // Each link that opens while its rider is looking gets one short welcome. Returning to Board later doesn't.
    var greeted by rememberSaveable { mutableLongStateOf(-1L) }
    LaunchedEffect(live.phase, live.generation, active != null, tab) {
        if (live.phase == Phase.Live && (active != null || tab != Screen.Board && tab != Screen.Find)) greeted = live.generation
    }
    // The link on which the rider last tapped Pair.
    var asked by rememberSaveable { mutableLongStateOf(-1L) }
    fun pair() {
        asked = live.generation
        app.pair()
    }
    if (error != null) AlertDialog(onDismissRequest = { app.storage.error.value = null },
        text = { Text(error.orEmpty()) }, confirmButton = {
            TextButton(onClick = { app.storage.error.value = null }) { Text("OK", style = heading, color = ink) }
        })
    refused?.let { AccessRefused(it) { refused = null } }
    if (settings == null || busy || loading) {
        Box(Modifier.fillMaxSize().background(road).safeDrawingPadding().padding(20.dp), contentAlignment = Alignment.Center) {
            if (busy || loading) CircularProgressIndicator()
            else Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
                Heading("Garage didn’t load")
                Action("Try again", primary = true, click = app::loadGarage)
            }
        }
        return
    }
    val garage = requireNotNull(settings)
    val profile = garage.board
    val changes = app.policies.changes(garage)
    if (changes.isNotEmpty() && active == null) {
        val acknowledge = { app.save(garage.copy(seenVersions = app.policies.versions)) }
        AlertDialog(onDismissRequest = acknowledge, title = { Text("What changed", style = heading) }, text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                for (doc in changes) {
                    Text(doc.title, style = heading)
                    Text(doc.changes?.takeIf { it.isNotBlank() } ?: "Updated ${doc.effectiveDate}")
                }
            }
        }, confirmButton = { TextButton(acknowledge) { Text("Got it", style = heading, color = ink) } })
    }
    if (profile == null && tab == Screen.Board && garage.agreement == null && !garage.declined) {
        Box(Modifier.fillMaxSize().background(road).safeDrawingPadding()) {
            Welcome({ app.permits(Entry.Connect, true) }, { app.choose(demoBoard) })
        }
        return
    }

    @Composable fun route(id: String): List<Point> {
        val points by remember(id) { app.storage.route(id) }.collectAsStateWithLifecycle(emptyList())
        return points
    }

    Frame(tab, { leaveSearch(); tab = it }, ::back, original != null) {
        Box(Modifier.fillMaxSize().graphicsLayer {
            alpha = 1f - 0.35f * progress
            if (ValueAnimator.areAnimatorsEnabled()) translationX = 32.dp.toPx() * progress
        }) {
            if (tab == Screen.Find || tab == Screen.Board && profile == null) {
                val finding = tab == Screen.Find
                val seeking = if (finding) search else Search()
                val link = if (finding) live else BoardState()
                // Before any board, it is the one from the welcome screen.
                val board = garage.boards.find { it.id == link.address && it.shownModel != null }
                ConnectScene(connectStep(finding || app.permits(Entry.Connect), seeking, link, asked == link.generation, board?.name),
                    board ?: demoBoard, garage.kits.find { it.id == board?.kit }, seeking.scanning, garage.boards,
                    { greeted = live.generation }, app::connect) { next ->
                    when (next) {
                        Next.Pair -> pair()
                        Next.Reconnect -> live.address?.let(app::connect)
                        Next.Cancel -> back()
                        Next.Help -> help()
                        else -> if (finding) access(null) else find()
                    }
                }
            } else when (tab) {
                Screen.Agreement -> AgreementScreen(app.policies, app.policies.allowed(Entry.Connect, garage.agreement), ::back, ::decide)
                Screen.Privacy -> PrivacyScreen(app.policies, garage, active != null, { tab = Screen.Agreement },
                    { export.launch("Coastal.json") }, {
                        app.erase(it)
                        if (it) {
                            draft = null
                            reconnect = null
                            detail = null
                            originalId = null
                            tab = Screen.Board
                        }
                    })
                Screen.Location -> LocationScreen(scanReason, {
                    tab = returnTo
                    if (app.permits(Entry.Connect, true)) {
                        if (scanReason) bluetooth.launch(scanPermissions)
                        else location.launch(arrayOf(ACCESS_COARSE_LOCATION, ACCESS_FINE_LOCATION))
                    }
                }, ::back)
                Screen.Help -> PairingHelp({ tab = Screen.Remote }) { tab = Screen.Mode }
                Screen.Remote -> Steps(remoteSteps)
                Screen.Mode -> Steps(modeSteps)
                Screen.Find -> Unit
                Screen.Board -> if (profile != null) Dashboard(garage, live, rides, active, paused, ::edit, ::find,
                    { access(live.address ?: profile.id) }, ::pair, {
                        // "Only this time" ends with the app, so a rider with routes on is asked again.
                        val missing = app.ridePermissions(garage.routes)
                        when {
                            active != null -> app.stopRide()
                            !app.permits(Entry.Start, true) -> Unit
                            missing.isNotEmpty() && profile.id != DEMO -> rideAccess.launch(missing.toTypedArray())
                            else -> app.startRide()
                        }
                    }, app::restartTrip, useDetails = { app.useDetails(live) }, forget = {
                        live.address?.let(app::forget)
                        tab = Screen.Board
                    }, deferChange = app::deferChange, acknowledgeRecall = app::acknowledgeRecall, dismissBattery = {
                        app.save(garage.save(profile.copy(seenNotices = profile.seenNotices + fullBatteryNotice.id)))
                    }, weigh = { app.save(garage.copy(riderKilograms = it)) },
                    step = step, keepCheckpoint = app::keepCheckpoint, asked = asked == live.generation,
                    arriving = live.phase == Phase.Live && live.generation != greeted && active == null,
                    arrived = { greeted = live.generation })
                Screen.Rides -> Rides(rides, garage.metric, { route(it) },
                    { detail = it.id; tab = Screen.Detail }, { tab = Screen.Board })
                Screen.Detail -> rides.find { it.id == detail }?.let { item ->
                    val points = route(item.id)
                    RideDetail(item, garage.metric, points, {
                        scope.launch {
                            try { context.shareRoute(points) }
                            catch (e: CancellationException) { throw e }
                            catch (e: Exception) { app.storage.report("Couldn’t share this route.", e) }
                        }
                    }, { app.delete(item.id); back() })
                }
                Screen.Garage -> GarageScreen(garage, active != null, { app.choose(it); tab = Screen.Board },
                    ::edit, ::find, {
                        if (garage.routes) app.save(garage.copy(routes = false))
                        else if (app.permits(Entry.Connect, true)) {
                            scanReason = false
                            returnTo = Screen.Garage
                            tab = Screen.Location
                        }
                    }, app::save, { id ->
                        app.forget(id)
                        if (app.garage.value?.board == null) tab = Screen.Board
                    }, { tab = Screen.Privacy }, ::help)
                Screen.Customize -> (draft ?: profile)?.let { board ->
                    YourBoard(garage, board, { draft = it },
                        { picker.launch(PickVisualMediaRequest(PickVisualMedia.ImageOnly)) },
                        { originalId = it?.id; tab = Screen.Setup }, {
                            app.save(garage.save(board.copy(name = board.name.trim(),
                                mileage = profile?.mileage, last = profile?.last, identity = profile?.identity,
                                seenNotices = profile?.seenNotices ?: board.seenNotices)))
                            back()
                        }, library = app::save)
                }
                Screen.Setup -> (draft ?: profile)?.let { board ->
                    SetupEditor(board, original) { kit ->
                        draft = garage.fit(kit, board)
                        app.save(garage.save(kit))
                        back()
                    }
                }
            }
        }
    }
}
