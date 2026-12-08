package com.jiayangchen.kinomy

import android.content.Context
import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.keyframes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import java.lang.ref.WeakReference
import java.security.GeneralSecurityException
import java.security.KeyStore
import javax.crypto.Cipher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import kotlin.coroutines.resume
import kotlin.math.roundToInt
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CancellableContinuation
import kotlinx.coroutines.suspendCancellableCoroutine

class PinCoordinator(private val context: Context) {
    data class Prompt(
        val title: String,
        val error: String? = null,
        val attempt: Int = 0,
        val busy: Boolean = false,
        val locked: Boolean = false,
    )

    private val prefs = context.getSharedPreferences("biometric_pin", Context.MODE_PRIVATE)
    private var host: WeakReference<FragmentActivity>? = null
    private var continuation: CancellableContinuation<String?>? = null
    private var prompting = false
    var prompt by mutableStateOf<Prompt?>(null)
        private set

    fun attach(activity: FragmentActivity) {
        host = WeakReference(activity)
    }

    suspend fun <T> withPin(
        membershipId: String,
        title: String,
        action: suspend (String) -> T,
    ): T? {
        if (prompting) return null
        prompting = true
        var error: String? = null
        var attempt = 0
        try {
            var biometricPin = readBiometrics(membershipId, title)
            while (true) {
                val usedBiometrics = biometricPin != null
                val pin = biometricPin ?: ask(Prompt(title, error, attempt)) ?: return null
                try {
                    return action(pin)
                } catch (e: ApiError) {
                    if (e.code == "pin_locked") {
                        ask(Prompt("PIN locked", error = e.message, locked = true))
                        return null
                    }
                    if (e.code != "wrong_pin") throw e
                    if (usedBiometrics) clearBiometrics(membershipId)
                    biometricPin = null
                    error = e.message
                    attempt++
                }
            }
        } finally {
            prompting = false
            prompt = null
            continuation = null
        }
    }

    private suspend fun ask(state: Prompt): String? = suspendCancellableCoroutine {
        continuation = it
        prompt = state
    }

    fun submit(pin: String) {
        val request = continuation ?: return
        continuation = null
        prompt = prompt?.copy(busy = true)
        if (request.isActive) request.resume(pin)
    }

    fun cancel() {
        val request = continuation ?: return
        continuation = null
        if (request.isActive) request.resume(null)
        prompt = null
    }

    fun biometricAvailable(): Boolean =
        BiometricManager.from(context).canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG) ==
            BiometricManager.BIOMETRIC_SUCCESS

    fun hasBiometrics(membershipId: String): Boolean = prefs.contains(membershipId)

    fun clearBiometrics(membershipId: String) {
        prefs.edit().remove(membershipId).apply()
        runCatching { keyStore().deleteEntry(alias(membershipId)) }
    }

    suspend fun saveBiometrics(membershipId: String, pin: String): Boolean {
        if (!biometricAvailable()) return false
        clearBiometrics(membershipId)
        var saved = false
        try {
            val cipher = withContext(Dispatchers.Default) {
                val params = KeyGenParameterSpec.Builder(alias(membershipId),
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setUserAuthenticationRequired(true)
                    .setInvalidatedByBiometricEnrollment(true)
                if (Build.VERSION.SDK_INT >= 30) {
                    params.setUserAuthenticationParameters(0, KeyProperties.AUTH_BIOMETRIC_STRONG)
                }
                val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
                generator.init(params.build())
                cipher().apply { init(Cipher.ENCRYPT_MODE, generator.generateKey()) }
            }
            val authenticated = authenticate(cipher, "Enable biometric PIN") ?: return false
            val payload = withContext(Dispatchers.Default) {
                val encrypted = authenticated.doFinal(pin.encodeToByteArray())
                "${encoded(authenticated.iv)}:${encoded(encrypted)}"
            }
            prefs.edit().putString(membershipId, payload).apply()
            saved = true
            return true
        } catch (_: GeneralSecurityException) {
            return false
        } finally {
            if (!saved) clearBiometrics(membershipId)
        }
    }

    private suspend fun readBiometrics(membershipId: String, title: String): String? {
        val record = prefs.getString(membershipId, null) ?: return null
        if (!biometricAvailable()) return null
        try {
            val (cipher, encryptedBytes) = withContext(Dispatchers.Default) {
                val (iv, bytes) = record.split(':', limit = 2)
                val key = keyStore().getKey(alias(membershipId), null) as? SecretKey
                    ?: throw GeneralSecurityException("PIN key missing")
                val c = cipher().apply { init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, decoded(iv))) }
                c to decoded(bytes)
            }
            val authenticated = authenticate(cipher, title) ?: return null
            return withContext(Dispatchers.Default) {
                authenticated.doFinal(encryptedBytes).decodeToString()
            }
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            clearBiometrics(membershipId)
            return null
        }
    }

    private suspend fun authenticate(cipher: Cipher, title: String): Cipher? {
        val activity = host?.get() ?: return null
        if (activity.isFinishing || activity.isDestroyed) return null
        return suspendCancellableCoroutine { request ->
            val prompt = BiometricPrompt(activity, ContextCompat.getMainExecutor(activity),
                object : BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                        if (request.isActive) request.resume(result.cryptoObject?.cipher)
                    }

                    override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                        if (request.isActive) request.resume(null)
                    }
                })
            request.invokeOnCancellation { activity.runOnUiThread { prompt.cancelAuthentication() } }
            val info = BiometricPrompt.PromptInfo.Builder()
                .setTitle(title)
                .setNegativeButtonText("Use keypad")
                .setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG)
                .build()
            prompt.authenticate(info, BiometricPrompt.CryptoObject(cipher))
        }
    }

    private fun alias(membershipId: String) = "kinomy.pin.$membershipId"
    private fun keyStore() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
    private fun cipher() = Cipher.getInstance("AES/GCM/NoPadding")
    private fun encoded(bytes: ByteArray) = Base64.encodeToString(bytes, Base64.NO_WRAP)
    private fun decoded(value: String) = Base64.decode(value, Base64.NO_WRAP)
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PinPrompt(pins: PinCoordinator) {
    val prompt = pins.prompt ?: return
    ModalBottomSheet(
        onDismissRequest = { if (!prompt.busy) pins.cancel() },
        sheetGesturesEnabled = !prompt.busy,
    ) {
        if (prompt.locked) {
            Column(Modifier.fillMaxWidth().padding(24.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                Display(prompt.title)
                ErrorText(prompt.error)
                Pill("Close", pins::cancel)
            }
        } else {
            PinPad(prompt.title, prompt.error, prompt.attempt, !prompt.busy, pins::submit)
            TextButton(
                onClick = pins::cancel,
                enabled = !prompt.busy,
                modifier = Modifier.align(Alignment.CenterHorizontally),
            ) { Text("Cancel") }
        }
    }
}

@Composable
fun PinPad(
    title: String,
    error: String?,
    reset: Int,
    enabled: Boolean,
    onComplete: (String) -> Unit,
) {
    var digits by remember(reset) { mutableStateOf("") }
    val shake = remember { Animatable(0f) }
    val haptics = LocalHapticFeedback.current
    LaunchedEffect(reset) {
        if (error != null) {
            shake.animateTo(0f, keyframes {
                durationMillis = 390
                -14f at 70
                14f at 140
                -10f at 205
                8f at 270
                -4f at 330
            })
        }
    }
    Column(
        Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 14.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Display(title, 26)
        Row(
            Modifier.offset { IntOffset(shake.value.roundToInt(), 0) }
                .semantics { contentDescription = "${digits.length} of 4 digits entered" },
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            repeat(4) { i -> Text("●", color = if (i < digits.length) Cobalt.AccentText else Cobalt.Surface2) }
        }
        ErrorText(error)
        for (row in listOf(listOf("1", "2", "3"), listOf("4", "5", "6"), listOf("7", "8", "9"), listOf("", "0", "⌫"))) {
            Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                for (key in row) {
                    if (key.isEmpty()) {
                        androidx.compose.foundation.layout.Spacer(Modifier.size(70.dp, 54.dp))
                    } else {
                        FilledTonalButton(
                            onClick = {
                                haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                                digits = if (key == "⌫") digits.dropLast(1) else digits + key
                                if (digits.length == 4) onComplete(digits)
                            },
                            enabled = enabled && digits.length < 4,
                            modifier = Modifier.size(70.dp, 54.dp).semantics {
                                if (key == "⌫") contentDescription = "Delete digit"
                            },
                            shape = CircleShape,
                            colors = ButtonDefaults.filledTonalButtonColors(containerColor = Cobalt.Surface2),
                        ) { Text(key) }
                    }
                }
            }
        }
    }
}
