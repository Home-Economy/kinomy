package com.jiayangchen.kinomy

import android.content.Context
import android.content.Intent
import android.nfc.NfcAdapter
import android.provider.Settings
import androidx.activity.ComponentActivity
import androidx.compose.animation.core.*
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.coroutines.resume
import kotlinx.coroutines.suspendCancellableCoroutine

enum class NfcState { NONE, OFF, ON }

fun nfcState(context: Context): NfcState {
    val adapter = NfcAdapter.getDefaultAdapter(context) ?: return NfcState.NONE
    return if (adapter.isEnabled) NfcState.ON else NfcState.OFF
}

private const val READER_FLAGS = NfcAdapter.FLAG_READER_NFC_A or NfcAdapter.FLAG_READER_NFC_B or
    NfcAdapter.FLAG_READER_NFC_F or NfcAdapter.FLAG_READER_NFC_V or NfcAdapter.FLAG_READER_SKIP_NDEF_CHECK

/**
 * Waits for an NFC card or sticker and returns its ID as uppercase hex, e.g. "04A22B1A7C1190".
 * The ID isn't secret: the server caps every tap and parents can freeze a card; this only reads it.
 * Resumes once, however many times reader mode reports the tag. Cancel the caller to stop reading.
 * Call on the main thread.
 */
suspend fun readCardUid(activity: ComponentActivity): String {
    val adapter = NfcAdapter.getDefaultAdapter(activity) ?: error("This phone can't read NFC cards.")
    val done = AtomicBoolean(false)
    var observer: LifecycleEventObserver? = null
    try {
        return suspendCancellableCoroutine { continuation ->
            // Reader mode calls back on a binder thread, possibly more than once for one tap.
            val callback = NfcAdapter.ReaderCallback { tag ->
                val id = tag.id
                if (id != null && id.isNotEmpty() && done.compareAndSet(false, true)) {
                    continuation.resume(id.joinToString("") { "%02X".format(it) })
                }
            }
            // Android drops reader mode when the activity pauses; arm it again on every resume.
            // Adding the observer to a resumed activity delivers ON_RESUME at once.
            val armer = LifecycleEventObserver { _, event ->
                if (event == Lifecycle.Event.ON_RESUME && !done.get()) {
                    runCatching { adapter.enableReaderMode(activity, callback, READER_FLAGS, null) }
                }
            }
            observer = armer
            activity.lifecycle.addObserver(armer)
        }
    } finally {
        done.set(true)
        observer?.let { activity.lifecycle.removeObserver(it) }
        runCatching { adapter.disableReaderMode(activity) }
    }
}

@Composable
fun NfcOffNotice() {
    val context = LocalContext.current
    Panel {
        Text("NFC is off", style = MaterialTheme.typography.titleMedium)
        Text("Turn it on to tap a card.", color = Cobalt.Muted)
        Pill("Turn on NFC", {
            context.startActivity(Intent(Settings.ACTION_NFC_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }, secondary = true)
    }
}

@Composable
fun TapCardPane(prompt: String, cancel: () -> Unit) {
    val pulse = rememberInfiniteTransition(label = "nfc")
    val scale by pulse.animateFloat(1f, 1.6f, infiniteRepeatable(tween(1400), RepeatMode.Restart), label = "scale")
    val fade by pulse.animateFloat(.6f, 0f, infiniteRepeatable(tween(1400), RepeatMode.Restart), label = "fade")
    Column(Modifier.fillMaxWidth().padding(vertical = 24.dp), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(20.dp)) {
        Box(Modifier.size(160.dp), contentAlignment = Alignment.Center) {
            Box(
                Modifier.size(96.dp)
                    .graphicsLayer {
                        scaleX = scale
                        scaleY = scale
                        alpha = fade
                    }
                    .border(3.dp, Cobalt.Accent, CircleShape),
            )
            Box(Modifier.size(96.dp).background(Cobalt.Accent.copy(alpha = .18f), CircleShape),
                contentAlignment = Alignment.Center) {
                Icon(painterResource(R.drawable.ic_nfc), null, Modifier.size(44.dp), tint = Cobalt.AccentText)
            }
        }
        Text(prompt, style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
        Pill("Cancel", cancel, secondary = true)
    }
}

/** [nfcState], checked again whenever the app resumes (say, back from NFC settings). */
@Composable
fun rememberNfcState(): NfcState {
    val context = LocalContext.current
    var state by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(nfcState(context)) }
    val lifecycle = androidx.lifecycle.compose.LocalLifecycleOwner.current.lifecycle
    androidx.compose.runtime.DisposableEffect(lifecycle) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) state = nfcState(context)
        }
        lifecycle.addObserver(observer)
        onDispose { lifecycle.removeObserver(observer) }
    }
    return state
}
