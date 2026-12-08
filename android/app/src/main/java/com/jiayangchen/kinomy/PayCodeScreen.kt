package com.jiayangchen.kinomy

import android.os.SystemClock
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.layout.*
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.blur
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay

/** The kid's QR pay code for the register: 60 seconds, works once. Switches to the receipt when it's used. */
@Composable
fun PayCodeScreen(app: AppModel) {
    val shown = app.payCode ?: return
    val code = shown.code
    val action = remember { FeatureAction() }
    var sale by remember(code.payCodeId) { mutableStateOf<StoreSale?>(null) }
    var now by remember { mutableLongStateOf(SystemClock.elapsedRealtime()) }
    var resumes by remember { mutableIntStateOf(0) }
    // Counted from when the code arrived, so a wrong phone clock doesn't matter.
    val left = (60 - (now - shown.receivedAt) / 1000).coerceIn(0, 60).toInt()

    BackHandler { app.closePayCode() }

    LaunchedEffect(code.payCodeId, sale != null) {
        if (sale != null) return@LaunchedEffect
        while (true) {
            val currentNow = SystemClock.elapsedRealtime()
            now = currentNow
            if (currentNow - shown.receivedAt >= 60_000L) break
            delay(500)
        }
    }

    // Easier to scan with the screen bright.
    val activity = LocalActivity.current
    DisposableEffect(activity) {
        val window = activity?.window
        val previous = window?.attributes?.screenBrightness
        window?.attributes = window.attributes.apply { screenBrightness = 1f }
        onDispose {
            if (window != null && previous != null) window.attributes = window.attributes.apply { screenBrightness = previous }
        }
    }

    val lifecycle = LocalLifecycleOwner.current.lifecycle
    DisposableEffect(lifecycle) {
        val observer = LifecycleEventObserver { _, event -> if (event == Lifecycle.Event.ON_RESUME) resumes++ }
        lifecycle.addObserver(observer)
        onDispose { lifecycle.removeObserver(observer) }
    }

    LaunchedEffect(code.payCodeId, app.storeVersion, resumes) {
        if (sale != null) return@LaunchedEffect
        try {
            val status = app.api.call<PayCodeStatus>("pay_code", "family_id" to app.familyId,
                "pay_code_id" to code.payCodeId)
            if (status.status == "used" && status.sale != null) {
                sale = status.sale
                app.refresh()
            }
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            // Checked again on the next realtime event or resume.
        }
    }

    Column(
        Modifier.fillMaxSize().padding(horizontal = 24.dp).padding(top = 8.dp, bottom = 32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(20.dp),
    ) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            TextButton(onClick = app::closePayCode) { Text("✕  Close") }
        }
        val paid = sale
        if (paid != null) {
            Spacer(Modifier.weight(1f))
            StoreReceipt(paid, "You paid")
            Spacer(Modifier.weight(1f))
            Pill("Done", app::closePayCode)
        } else {
            Display("Pay at the store", 26)
            Text("Show this to the parent at the register.", color = Cobalt.Muted, textAlign = TextAlign.Center)
            QrImage("kinomy://pay?code=${code.code}",
                Modifier.alpha(if (left == 0) .15f else 1f).blur(if (left == 0) 6.dp else 0.dp))
            Text(app.home?.me?.displayName.orEmpty(), style = MaterialTheme.typography.titleLarge, color = Cobalt.Text)
            if (left > 0) {
                LinearProgressIndicator(progress = { left / 60f }, Modifier.width(180.dp), color = Cobalt.Accent,
                    trackColor = Cobalt.Surface2)
                Text("Works once · ${left}s left", color = Cobalt.Muted)
            } else {
                Text("This code expired.", color = Cobalt.Loss, style = MaterialTheme.typography.titleSmall)
                ErrorText(action.error)
                FeatureButton("New code", action) { app.showPayCode() }
            }
            Spacer(Modifier.weight(1f))
        }
    }
}
