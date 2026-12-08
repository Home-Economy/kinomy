package com.jiayangchen.kinomy

import android.app.Application
import android.content.Context
import android.os.SystemClock
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.clerk.api.Clerk
import java.io.File
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

class AppModel(application: Application) : AndroidViewModel(application) {
    enum class Phase { LOADING, NEEDS_FAMILY, NEEDS_PIN, READY, FAILED }

    val api = (application as? KinomyApplication)?.api ?: ApiClient(application.cacheDir)
    val pins = PinCoordinator(application)
    val storeModel = StoreModel()
    internal var choresCache by mutableStateOf<ChoresUi?>(null)
    private val prefs = application.getSharedPreferences("kinomy", Context.MODE_PRIVATE)
    private val snapshotDir = File(application.cacheDir, "kinomy-snapshots")
    private val realtime = Realtime(api)
    private var socketJob: Job? = null
    private var debouncedRefreshJob: Job? = null
    private var isForeground = true
    private var lastHomeLoadAt = 0L
    private val homeLock = Mutex()
    private val transitionLock = Mutex()
    private var sessionGeneration = 0L
    var boundSessionId by mutableStateOf<String?>(null)
        private set

    var phase by mutableStateOf(Phase.LOADING)
        private set
    var failure by mutableStateOf<String?>(null)
        private set
    var memberships by mutableStateOf<List<MembershipSummary>>(emptyList())
        private set
    var familyId by mutableStateOf(prefs.getString("family", "").orEmpty())
        private set
    val current: MembershipSummary? get() = memberships.firstOrNull { it.familyId == familyId }
    val isParent get() = current?.role == Role.PARENT

    var home by mutableStateOf<Home?>(null)
        private set
    var activity by mutableStateOf<List<ActivityItem>>(emptyList())
        private set
    var activityHasMore by mutableStateOf(false)
        private set
    var showJoin by mutableStateOf(false)
    var showAccount by mutableStateOf(false)
    var pendingInvite by mutableStateOf(loadInvite())
        private set
    var pendingKidLogin by mutableStateOf<String?>(null)
        private set
    /** Bumped after general realtime events for this family. */
    var version by mutableStateOf(0)
        private set
    /** Bumped only after store_item / store_sale events so store screens don't refetch on unrelated events. */
    var storeVersion by mutableStateOf(0)
        private set
    /** Bumped after order / transaction events so investing screens refetch. */
    var tradingVersion by mutableStateOf(0)
        private set
    /** One PIN unlocks trading for 15 minutes; trading calls carry the token. */
    val tradeUnlock = TradeUnlock()
    /** Live prices for symbols some screen subscribed to. */
    val prices get() = realtime.prices

    fun subscribePrices(familyId: String, symbols: List<String>) = realtime.subscribe(familyId, symbols)
    fun unsubscribePrices(familyId: String, symbols: List<String>) = realtime.unsubscribe(familyId, symbols)

    /** After a local trade, so open investing screens refetch without waiting for the socket. */
    fun tradingChanged() {
        tradingVersion++
    }
    /** The kid's shown pay code. Lives here so rotation keeps the code and its countdown. */
    var payCode by mutableStateOf<ShownPayCode?>(null)
        private set

    /** Asks for the PIN, then makes a 60-second pay code. False if the PIN was canceled. */
    suspend fun showPayCode(): Boolean {
        val me = current ?: return false
        val code = pins.withPin(me.membershipId, "Show a code to pay at the store") { pin ->
            api.call<PayCode>("create_pay_code", "family_id" to me.familyId, "pin" to pin)
        } ?: return false
        if (familyId != me.familyId) return false
        payCode = ShownPayCode(code, SystemClock.elapsedRealtime())
        return true
    }

    fun closePayCode() {
        payCode = null
    }

    /** The open register. Lives here so rotation keeps it locked, with its cart and checkout. */
    var register by mutableStateOf<RegisterSession?>(null)
        private set

    fun openRegister() {
        if (register == null) register = RegisterSession()
    }

    fun closeRegister() {
        register = null
    }

    fun receiveLink(link: KinomyLink) {
        when (link) {
            is KinomyLink.Invite -> {
                pendingInvite = link.value
                showJoin = true
                prefs.edit().putString("invite", link.value)
                    .putLong("invite_at", System.currentTimeMillis()).apply()
            }
            is KinomyLink.KidLogin -> {
                if (Clerk.session == null) pendingKidLogin = link.value
            }
            // Pay codes are only scanned at the register.
            is KinomyLink.PayCode -> Unit
        }
    }

    fun clearKidLogin() {
        pendingKidLogin = null
    }

    fun clearInvite() {
        pendingInvite = null
        prefs.edit().remove("invite").remove("invite_at").apply()
    }

    private fun loadInvite(): String? {
        val age = System.currentTimeMillis() - prefs.getLong("invite_at", 0L)
        return prefs.getString("invite", null)?.takeIf { age in 0 until 7 * 24 * 60 * 60 * 1000L }
    }

    suspend fun bindSession(sessionId: String) {
        if (boundSessionId == sessionId) return
        onSignedOut(clearDiskCache = false)
        boundSessionId = sessionId
        bootstrap()
    }

    suspend fun bootstrap() = transition { loadMemberships() }

    private suspend fun transition(block: suspend () -> Unit) {
        val generation = sessionGeneration
        viewModelScope.async {
            transitionLock.withLock {
                if (sessionGeneration == generation && Clerk.session != null) block()
            }
        }.await()
    }

    private suspend fun loadMemberships() {
        val generation = sessionGeneration
        val sessionId = boundSessionId
        val rememberedFamilyId = familyId
        failure = null

        val hydrated = if (sessionId != null && rememberedFamilyId.isNotEmpty()) {
            hydrateSnapshot(sessionId, rememberedFamilyId)
        } else false
        if (!hydrated) phase = Phase.LOADING

        try {
            if (rememberedFamilyId.isNotEmpty()) {
                coroutineScope {
                    val meJob = async { api.callRaw("me") }
                    val homeJob = async { runCatching { api.callRaw("home", "family_id" to rememberedFamilyId) }.getOrNull() }
                    val actJob = async { runCatching { api.callRaw("activity", "family_id" to rememberedFamilyId, "limit" to 30) }.getOrNull() }

                    val meBytes = meJob.await()
                    val loaded = api.decodeOffMain<MeResponse>(meBytes).memberships
                    if (sessionGeneration != generation) return@coroutineScope
                    memberships = loaded
                    if (current == null) select(memberships.firstOrNull()?.familyId.orEmpty())
                    if (pendingInvite != null) showJoin = true
                    clearKidLogin()
                    startRealtime()

                    val targetFamily = familyId
                    if (targetFamily == rememberedFamilyId && current?.hasPin == true) {
                        val homeBytes = homeJob.await()
                        val actBytes = actJob.await()
                        if (homeBytes != null) {
                            val nextHome = api.decodeOffMain<Home>(homeBytes)
                            val nextActivity = actBytes?.let { runCatching { api.decodeOffMain<ActivityPage>(it).items }.getOrNull() }
                            if (familyId == targetFamily && sessionGeneration == generation) {
                                home = nextHome
                                lastHomeLoadAt = SystemClock.elapsedRealtime()
                                if (nextActivity != null) {
                                    activity = nextActivity
                                    activityHasMore = nextActivity.size == 30
                                }
                                phase = if (nextHome.me.hasPin) Phase.READY else Phase.NEEDS_PIN
                                if (sessionId != null) {
                                    saveSnapshot(sessionId, targetFamily, meBytes, homeBytes, actBytes)
                                }
                                if (nextActivity == null) {
                                    viewModelScope.launch {
                                        runCatching {
                                            val page = api.call<ActivityPage>("activity", "family_id" to targetFamily, "limit" to 30)
                                            if (familyId == targetFamily && sessionGeneration == generation) {
                                                activity = page.items
                                                activityHasMore = page.items.size == 30
                                            }
                                        }
                                    }
                                }
                            }
                            return@coroutineScope
                        }
                    }
                    enterFamily(meBytes)
                }
            } else {
                val meBytes = api.callRaw("me")
                val loaded = api.decodeOffMain<MeResponse>(meBytes).memberships
                if (sessionGeneration != generation) return
                memberships = loaded
                if (current == null) select(memberships.firstOrNull()?.familyId.orEmpty())
                if (pendingInvite != null) showJoin = true
                clearKidLogin()
                startRealtime()
                enterFamily(meBytes)
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (sessionGeneration == generation && !hydrated) {
                failure = e.message
                phase = Phase.FAILED
            }
        }
    }

    /** Refreshes memberships + home in place without resetting phase to LOADING. */
    suspend fun refreshFamilyMetadata() {
        val generation = sessionGeneration
        val id = familyId
        if (id.isEmpty()) return
        coroutineScope {
            val meJob = async { runCatching { api.call<MeResponse>("me").memberships }.getOrNull() }
            val homeJob = async { refresh() }
            val loaded = meJob.await()
            if (loaded != null && sessionGeneration == generation) memberships = loaded
            homeJob.await()
        }
    }

    suspend fun didJoin(familyId: String) = transition {
        select(familyId)
        showJoin = false
        clearInvite()
        realtime.refreshMemberships()
        loadMemberships()
    }

    fun preferFamily(id: String) {
        select(id)
    }

    suspend fun switchFamily(familyId: String) = transition {
        if (this.familyId == familyId) return@transition
        select(familyId)
        phase = Phase.LOADING
        try {
            enterFamily()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            failure = e.message
            phase = Phase.FAILED
        }
    }

    private fun select(id: String) {
        if (id != familyId) {
            home = null
            activity = emptyList()
            activityHasMore = false
            payCode = null
            register = null
            storeModel.clear()
            choresCache = null
        }
        familyId = id
        prefs.edit().putString("family", id).apply()
    }

    private suspend fun enterFamily(meBytes: ByteArray? = null) {
        val generation = sessionGeneration
        val nextPhase = when (current?.hasPin) {
            null -> Phase.NEEDS_FAMILY
            false -> Phase.NEEDS_PIN
            true -> {
                loadHome(familyId, meBytes)
                if (home?.me?.hasPin == false) Phase.NEEDS_PIN else Phase.READY
            }
        }
        if (sessionGeneration == generation) phase = nextPhase
    }

    suspend fun refresh() {
        val id = familyId
        val generation = sessionGeneration
        if (id.isEmpty()) return
        try {
            loadHome(id)
            if (id == familyId && generation == sessionGeneration && home?.me?.hasPin == false) {
                current?.let { pins.clearBiometrics(it.membershipId) }
                phase = Phase.NEEDS_PIN
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: ApiError) {
            if (e.code == "not_a_member") bootstrap()
        }
    }

    private suspend fun loadHome(id: String, meBytes: ByteArray? = null) = homeLock.withLock {
        val generation = sessionGeneration
        coroutineScope {
            val h = async { api.callRaw("home", "family_id" to id) }
            val a = async { runCatching { api.callRaw("activity", "family_id" to id, "limit" to 30) }.getOrNull() }
            val homeBytes = h.await()
            val actBytes = a.await()
            val nextHome = api.decodeOffMain<Home>(homeBytes)
            val items = actBytes?.let { runCatching { api.decodeOffMain<ActivityPage>(it).items }.getOrNull() }
            if (familyId == id && sessionGeneration == generation) {
                home = nextHome
                lastHomeLoadAt = SystemClock.elapsedRealtime()
                if (items != null) {
                    activity = items
                    activityHasMore = items.size == 30
                }
                boundSessionId?.let { saveSnapshot(it, id, meBytes, homeBytes, actBytes) }
            }
        }
    }

    private fun snapshotFolder(sessionId: String, famId: String): File {
        val s = sessionId.replace(Regex("[^A-Za-z0-9_-]"), "_")
        val f = famId.replace(Regex("[^A-Za-z0-9_-]"), "_")
        return File(File(snapshotDir, s), f)
    }

    private suspend fun hydrateSnapshot(sessionId: String, famId: String): Boolean {
        val folder = snapshotFolder(sessionId, famId)
        val raw = withContext(Dispatchers.IO) {
            val meFile = File(folder, "me.json")
            val homeFile = File(folder, "home.json")
            if (!meFile.isFile || !homeFile.isFile) return@withContext null
            if (System.currentTimeMillis() - homeFile.lastModified() > 7L * 24 * 60 * 60 * 1000) return@withContext null
            val actFile = File(folder, "activity.json")
            Triple(
                runCatching { meFile.readBytes() }.getOrNull(),
                runCatching { homeFile.readBytes() }.getOrNull(),
                if (actFile.isFile) runCatching { actFile.readBytes() }.getOrNull() else null,
            )
        } ?: return false
        val meBytes = raw.first ?: return false
        val homeBytes = raw.second ?: return false
        val cachedMe = runCatching { api.decodeOffMain<MeResponse>(meBytes) }.getOrNull() ?: return false
        val cachedHome = runCatching { api.decodeOffMain<Home>(homeBytes) }.getOrNull() ?: return false
        val cachedAct = raw.third?.let { runCatching { api.decodeOffMain<ActivityPage>(it).items }.getOrNull() }
        val match = cachedMe.memberships.firstOrNull { it.familyId == famId } ?: return false
        if (!match.hasPin || !cachedHome.me.hasPin) return false
        memberships = cachedMe.memberships
        home = cachedHome
        if (cachedAct != null) {
            activity = cachedAct
            activityHasMore = cachedAct.size == 30
        }
        phase = Phase.READY
        return true
    }

    private fun saveSnapshot(sessionId: String, famId: String, meBytes: ByteArray?, homeBytes: ByteArray, actBytes: ByteArray?) {
        val folder = snapshotFolder(sessionId, famId)
        viewModelScope.launch(Dispatchers.IO) {
            runCatching {
                folder.mkdirs()
                if (meBytes != null) File(folder, "me.json").writeBytes(meBytes)
                File(folder, "home.json").writeBytes(homeBytes)
                if (actBytes != null) File(folder, "activity.json").writeBytes(actBytes)
            }
        }
    }

    fun setForeground(active: Boolean) {
        if (isForeground == active) return
        isForeground = active
        if (active) {
            if (boundSessionId != null && memberships.isNotEmpty()) {
                startRealtime()
                if (phase == Phase.READY) viewModelScope.launch { refresh() }
            }
        } else {
            socketJob?.cancel()
            socketJob = null
        }
    }

    private fun scheduleRefresh() {
        debouncedRefreshJob?.cancel()
        debouncedRefreshJob = viewModelScope.launch {
            delay(250)
            if (SystemClock.elapsedRealtime() - lastHomeLoadAt < 350L) return@launch
            refresh()
        }
    }

    suspend fun loadMoreActivity() = homeLock.withLock {
        val before = activity.lastOrNull()?.seq ?: return@withLock
        if (!activityHasMore) return@withLock
        val id = familyId
        val generation = sessionGeneration
        val page = api.call<ActivityPage>("activity", "family_id" to id, "before_seq" to before, "limit" to 30)
        if (familyId == id && sessionGeneration == generation) {
            activity = (activity + page.items).distinctBy { it.seq }
            activityHasMore = page.items.size == 30
        }
    }

    private fun startRealtime() {
        if (!isForeground || socketJob?.isActive == true) return
        socketJob = viewModelScope.launch {
            var retry = 1_000L
            while (isForeground) {
                try {
                    realtime.events().collect { event ->
                        retry = 1_000L
                        if (event.familyId == familyId) {
                            when (event.type) {
                                "store_item" -> storeVersion++
                                "store_sale" -> {
                                    storeVersion++
                                    version++
                                    scheduleRefresh()
                                }
                                "notification" -> {
                                    version++
                                    scheduleRefresh()
                                }
                                else -> {
                                    // order, transaction and anything newer can move investing.
                                    tradingVersion++
                                    version++
                                    scheduleRefresh()
                                }
                            }
                        }
                    }
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                    // Reconnect with a fresh Clerk token.
                }
                if (!isForeground) break
                delay(retry)
                retry = (retry * 2).coerceAtMost(30_000L)
            }
        }
    }

    suspend fun signOut() {
        PushRegistration.unregister(getApplication(), api)
        Clerk.auth.signOut().requireValue()
        onSignedOut()
    }

    fun onSignedOut(clearDiskCache: Boolean = true) {
        sessionGeneration++
        boundSessionId = null
        debouncedRefreshJob?.cancel()
        debouncedRefreshJob = null
        socketJob?.cancel()
        socketJob = null
        pins.cancel()
        tradeUnlock.forget()
        realtime.clear()
        PhotoMemoryCache.clear()
        storeModel.clear()
        choresCache = null
        if (clearDiskCache) {
            viewModelScope.launch(Dispatchers.IO) { runCatching { snapshotDir.deleteRecursively() } }
        }
        memberships = emptyList()
        home = null
        activity = emptyList()
        activityHasMore = false
        payCode = null
        register = null
        phase = Phase.LOADING
        showJoin = pendingInvite != null
        showAccount = false
    }
}

/** A pay code and when it arrived, on the elapsed-time clock (not the wall clock). */
data class ShownPayCode(val code: PayCode, val receivedAt: Long)

fun newIdempotencyKey(): String = UUID.randomUUID().toString()
