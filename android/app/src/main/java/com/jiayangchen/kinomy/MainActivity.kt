package com.jiayangchen.kinomy

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.material3.Badge
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.clerk.api.Clerk
import com.clerk.api.session.Session
import kotlinx.coroutines.launch

class MainActivity : FragmentActivity() {
    private val model: AppModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        model.pins.attach(this)
        if (savedInstanceState == null) receive(intent)
        setContent { KinomyTheme { KinomyRoot(model) } }
    }

    override fun onStart() {
        super.onStart()
        model.setForeground(true)
    }

    override fun onStop() {
        super.onStop()
        model.setForeground(false)
    }

    override fun onResume() {
        super.onResume()
        if (BuildConfig.CLERK_PUBLISHABLE_KEY.isNotBlank()) Clerk.attachActivity(this)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        receive(intent)
    }

    private fun receive(intent: Intent) {
        intent.dataString?.let(KinomyLink::parse)?.let(model::receiveLink)
    }
}

@Composable
private fun KinomyRoot(app: AppModel) {
    val initialized by Clerk.isInitialized.collectAsStateWithLifecycle()
    val initError by Clerk.initializationError.collectAsStateWithLifecycle()
    val session by Clerk.sessionFlow.collectAsStateWithLifecycle()
    val sessionId = session?.takeIf { it.status == Session.SessionStatus.ACTIVE }?.id
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val permissions = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {}
    var requestedPush by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(initialized, sessionId) {
        if (!initialized) return@LaunchedEffect
        if (sessionId == null) {
            app.onSignedOut()
        } else {
            app.bindSession(sessionId)
            if (PushRegistration.configured(context)) {
                if (Build.VERSION.SDK_INT >= 33 && !requestedPush &&
                    ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
                ) {
                    requestedPush = true
                    permissions.launch(Manifest.permission.POST_NOTIFICATIONS)
                }
                PushRegistration.register(context, app.api)
            }
        }
    }

    val bound = initialized && sessionId != null && app.boundSessionId == sessionId
    val ready = bound && app.phase == AppModel.Phase.READY
    val join = bound && app.showJoin &&
        app.phase in setOf(AppModel.Phase.NEEDS_FAMILY, AppModel.Phase.READY, AppModel.Phase.NEEDS_PIN)
    var tab by rememberSaveable(sessionId) { mutableStateOf(Tab.HOME) }
    var alerts by rememberSaveable(sessionId, app.familyId) { mutableStateOf(false) }
    val showTabs = ready && !join && !alerts && !app.showAccount && app.payCode == null && app.register == null

    Scaffold(
        containerColor = Cobalt.Background,
        contentWindowInsets = WindowInsets.safeDrawing,
        bottomBar = {
            if (showTabs) NavigationBar(containerColor = Cobalt.Surface) {
                Tab.entries.forEach { entry ->
                    NavigationBarItem(
                        selected = tab == entry,
                        onClick = { tab = entry },
                        icon = {
                            val handOver = if (entry == Tab.STORE && app.isParent) app.home?.toHandOverCount ?: 0 else 0
                            BadgedBox(badge = { if (handOver > 0) Badge { Text(if (handOver > 99) "99+" else "$handOver") } }) {
                                Icon(painterResource(entry.icon), contentDescription = null)
                            }
                        },
                        label = { Text(entry.label) },
                        colors = NavigationBarItemDefaults.colors(
                            indicatorColor = Cobalt.Accent.copy(alpha = .18f),
                            selectedIconColor = Cobalt.AccentText,
                            selectedTextColor = Cobalt.Text,
                            unselectedIconColor = Cobalt.Muted,
                            unselectedTextColor = Cobalt.Muted,
                        ),
                    )
                }
            }
        },
    ) { padding ->
        Surface(Modifier.fillMaxSize().padding(padding).imePadding(), color = Cobalt.Background) {
            when {
                BuildConfig.CLERK_PUBLISHABLE_KEY.isBlank() -> Screen("Set up kinomy") {
                    Bo(pose = BoPose.Thinking)
                    Text("Add CLERK_PUBLISHABLE_KEY to local.properties and rebuild to sign in.")
                }
                !initialized && initError != null -> Screen("Can't connect to Clerk") {
                    Text("Check your connection and try again.", color = Cobalt.Muted)
                    Pill("Try again", { Clerk.reinitialize() })
                }
                !initialized -> CenterLoading()
                sessionId == null -> AuthScreen(app)
                !bound -> CenterLoading()
                join -> JoinFamily(app)
                app.phase == AppModel.Phase.LOADING -> CenterLoading()
                app.phase == AppModel.Phase.FAILED -> Screen("Can't load your family") {
                    val action = remember { FeatureAction() }
                    ErrorText(app.failure)
                    Pill("Try again", { scope.launch { app.bootstrap() } })
                    FeatureButton("Sign out", action) { app.signOut() }
                    ErrorText(action.error)
                }
                app.phase == AppModel.Phase.NEEDS_FAMILY -> FamilyStart(app)
                app.phase == AppModel.Phase.NEEDS_PIN -> key(app.familyId) { SetPinScreen(app) }
                app.register != null -> RegisterScreen(app)
                app.payCode != null -> PayCodeScreen(app)
                alerts -> AlertsScreen(app, back = { alerts = false })
                app.showAccount -> AccountScreen(app)
                else -> when (tab) {
                    Tab.HOME -> WalletScreen(app, openAlerts = { alerts = true })
                    Tab.CHORES -> ChoresScreen(app)
                    Tab.STORE -> if (app.isParent) ParentStoreScreen(app, openRegister = app::openRegister) else ShopScreen(app)
                    Tab.INVEST -> ComingSoon("Invest", "Buy pretend shares of real companies. Coming soon.")
                    Tab.ME -> MeScreen(app)
                }
            }
        }
    }
    PinPrompt(app.pins)
}

@Composable
private fun CenterLoading() {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { LoadingScreen() }
}

private enum class Tab(val label: String, val icon: Int) {
    HOME("Home", R.drawable.ic_home),
    CHORES("Chores", R.drawable.ic_chores),
    STORE("Store", R.drawable.ic_store),
    INVEST("Invest", R.drawable.ic_invest),
    ME("Me", R.drawable.ic_me),
}

@Composable
private fun ComingSoon(title: String, subtitle: String) {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        androidx.compose.foundation.layout.Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Bo(130, BoPose.Thinking)
            Display(title)
            Text(subtitle, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}
