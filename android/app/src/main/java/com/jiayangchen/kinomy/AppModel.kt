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
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

class AppModel(application: Application) : AndroidViewModel(application) {
    enum class Phase { LOADING, NEEDS_FAMILY, NEEDS_PIN, READY, FAILED }

    val api = ApiClient()
    val pins = PinCoordinator(application)
    private val prefs = application.getSharedPreferences("kinomy", Context.MODE_PRIVATE)
    private val realtime = Realtime(api)
    private var socketJob: Job? = null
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
    /** Bumped after every realtime event for this family, so open store screens refetch. */
    var version by mutableStateOf(0)
        private set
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
        onSignedOut()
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
        phase = Phase.LOADING
        failure = null
        try {
            val loaded = api.call<MeResponse>("me").memberships
            if (sessionGeneration != generation) return
            memberships = loaded
            if (current == null) select(memberships.firstOrNull()?.familyId.orEmpty())
            if (pendingInvite != null) showJoin = true
            clearKidLogin()
            startRealtime()
            enterFamily()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (sessionGeneration == generation) {
                failure = e.message
                phase = Phase.FAILED
            }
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
        }
        familyId = id
        prefs.edit().putString("family", id).apply()
    }

    private suspend fun enterFamily() {
        val generation = sessionGeneration
        val nextPhase = when (current?.hasPin) {
            null -> Phase.NEEDS_FAMILY
            false -> Phase.NEEDS_PIN
            true -> {
                loadHome(familyId)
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

    private suspend fun loadHome(id: String) = homeLock.withLock {
        val generation = sessionGeneration
        coroutineScope {
            val h = async { api.call<Home>("home", "family_id" to id) }
            val a = async { api.call<ActivityPage>("activity", "family_id" to id, "limit" to 30) }
            val nextHome = h.await()
            val items = a.await().items
            if (familyId == id && sessionGeneration == generation) {
                home = nextHome
                activity = items
                activityHasMore = items.size == 30
            }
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
        if (socketJob?.isActive == true) return
        socketJob = viewModelScope.launch {
            var retry = 1_000L
            while (true) {
                try {
                    realtime.events().collect { event ->
                        retry = 1_000L
                        if (event.familyId == familyId) {
                            refresh()
                            version++
                        }
                    }
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                    // Reconnect with a fresh Clerk token.
                }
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

    fun onSignedOut() {
        sessionGeneration++
        boundSessionId = null
        socketJob?.cancel()
        socketJob = null
        pins.cancel()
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
