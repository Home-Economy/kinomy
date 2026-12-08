package com.jiayangchen.kinomy

import android.app.Application
import android.content.Context
import com.clerk.api.Clerk
import com.clerk.api.ClerkConfigurationOptions
import com.google.firebase.FirebaseApp
import com.google.firebase.messaging.FirebaseMessaging
import com.google.firebase.messaging.FirebaseMessagingService
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlin.coroutines.resume

class KinomyApplication : Application() {
    lateinit var api: ApiClient
        private set

    override fun onCreate() {
        super.onCreate()
        api = ApiClient(cacheDir)
        if (BuildConfig.CLERK_PUBLISHABLE_KEY.isNotBlank()) {
            Clerk.initialize(
                this,
                BuildConfig.CLERK_PUBLISHABLE_KEY,
                options = ClerkConfigurationOptions(telemetryEnabled = false),
            )
        }
    }
}

internal object PushRegistration {
    fun configured(context: Context) = FirebaseApp.getApps(context).isNotEmpty()

    suspend fun register(context: Context, api: ApiClient) {
        if (!configured(context)) return
        val token = suspendCancellableCoroutine<String?> { continuation ->
            FirebaseMessaging.getInstance().token.addOnCompleteListener {
                if (continuation.isActive) continuation.resume(if (it.isSuccessful) it.result else null)
            }
        } ?: return
        registerToken(context, api, token)
    }

    suspend fun registerToken(context: Context, api: ApiClient, token: String) {
        val sessionId = Clerk.session?.id ?: return
        val prefs = context.getSharedPreferences("push", Context.MODE_PRIVATE)
        if (prefs.getString("session", null) == sessionId && prefs.getString("token", null) == token) return
        try {
            api.run("register_device", "platform" to "android", "push_token" to token)
            if (Clerk.session?.id == sessionId) {
                prefs.edit().putString("session", sessionId).putString("token", token).apply()
            }
        } catch (_: ApiError) {
            // A later start will try registration again.
        }
    }

    suspend fun unregister(context: Context, api: ApiClient) {
        val prefs = context.getSharedPreferences("push", Context.MODE_PRIVATE)
        val token = prefs.getString("token", null) ?: return
        try {
            api.run("unregister_device", "push_token" to token)
        } catch (_: ApiError) {
            // Native sign-out remains available while offline.
        }
        prefs.edit().clear().apply()
    }
}

class KinomyMessagingService : FirebaseMessagingService() {
    override fun onNewToken(token: String) {
        val api = (applicationContext as? KinomyApplication)?.api ?: ApiClient(applicationContext.cacheDir)
        work.launch { PushRegistration.registerToken(applicationContext, api, token) }
    }

    private companion object {
        val work = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    }
}
