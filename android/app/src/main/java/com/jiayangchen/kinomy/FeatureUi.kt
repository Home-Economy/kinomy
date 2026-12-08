package com.jiayangchen.kinomy

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.net.Uri
import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import java.io.ByteArrayOutputStream
import java.math.BigDecimal
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

internal val weekdays = listOf("Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday")
private val decimalCentsRegex = Regex("""(?:\d+(?:\.\d{0,2})?|\.\d{1,2})""")
private val featureDateFormatter = DateTimeFormatter.ofPattern("MMM d, h:mm a")

internal fun decimalCents(value: String): Long? {
    val normalized = value.trim().replace(',', '.')
    if (!normalized.matches(decimalCentsRegex)) return null
    return runCatching { BigDecimal(normalized).movePointRight(2).longValueExact() }.getOrNull()
}

internal fun centsInput(value: Long?) = value?.let {
    BigDecimal.valueOf(it, 2).stripTrailingZeros().toPlainString()
}.orEmpty()

internal fun featureDate(value: String): String = runCatching {
    OffsetDateTime.parse(value).atZoneSameInstant(ZoneId.systemDefault()).format(featureDateFormatter)
}.getOrDefault(value)

internal class FeatureAction {
    var busy by mutableStateOf(false)
        private set
    var error by mutableStateOf<String?>(null)

    suspend fun run(block: suspend () -> Unit) {
        if (busy) return
        busy = true
        error = null
        try {
            block()
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            this.error = error.localizedMessage ?: "Something went wrong. Try again."
        } finally {
            busy = false
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun FeaturePage(
    title: String,
    back: (() -> Unit)? = null,
    action: FeatureAction? = null,
    onRefresh: (() -> Unit)? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    if (back != null) BackHandler { if (action?.busy != true) back() }
    val page: @Composable () -> Unit = {
        Column(
            Modifier.fillMaxSize().verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp).padding(top = 12.dp, bottom = 32.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            if (back != null) TextButton(enabled = action?.busy != true, onClick = back) { Text("‹ Back") }
            if (title.isNotEmpty()) Display(title)
            content()
            action?.error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
        }
    }
    if (onRefresh == null) page()
    else PullToRefreshBox(action?.busy == true, onRefresh, Modifier.fillMaxSize()) { page() }
}

@Composable
internal fun FeatureButton(label: String, action: FeatureAction, enabled: Boolean = true, block: suspend () -> Unit) {
    val scope = rememberCoroutineScope()
    Pill(label, { scope.launch { action.run(block) } }, Modifier.fillMaxWidth(), enabled = enabled && !action.busy)
}

@Composable
internal fun FeatureButtonSecondary(label: String, action: FeatureAction, enabled: Boolean = true, block: suspend () -> Unit) {
    val scope = rememberCoroutineScope()
    Pill(label, { scope.launch { action.run(block) } }, Modifier.fillMaxWidth(), secondary = true,
        enabled = enabled && !action.busy)
}

@Composable
internal fun FeatureInput(
    value: String,
    change: (String) -> Unit,
    label: String,
    keyboard: KeyboardType = KeyboardType.Text,
    secure: Boolean = false,
) {
    Field(value, change, label, KeyboardOptions(keyboardType = keyboard), password = secure)
}

@Composable
internal fun <T> FeaturePicker(label: String, selection: T, choices: List<Pair<T, String>>, change: (T) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        OutlinedButton(onClick = { expanded = true }, modifier = Modifier.fillMaxWidth()) {
            Text("$label · ${choices.firstOrNull { it.first == selection }?.second.orEmpty()}")
        }
        DropdownMenu(expanded, { expanded = false }) {
            choices.forEach { (value, title) ->
                DropdownMenuItem(text = { Text(title) }, onClick = {
                    expanded = false
                    change(value)
                })
            }
        }
    }
}

@Composable
internal fun FeatureRow(title: String, subtitle: String? = null, trailing: @Composable (() -> Unit)? = null) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(title, style = MaterialTheme.typography.titleMedium)
            subtitle?.let { Text(it, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant) }
        }
        trailing?.invoke()
    }
}

/** Decodes a picked or captured photo, sampled down so its longest side is about 2000px. */
internal fun readPhoto(context: Context, uri: Uri): Bitmap {
    val resolver = context.contentResolver
    if (Build.VERSION.SDK_INT >= 28) {
        return ImageDecoder.decodeBitmap(ImageDecoder.createSource(resolver, uri)) { decoder, info, _ ->
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            val longest = maxOf(info.size.width, info.size.height)
            decoder.setTargetSampleSize(((longest - 1) / 2000 + 1).coerceAtLeast(1))
        }
    }
    val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) }
    options.inSampleSize = ((maxOf(options.outWidth, options.outHeight) - 1) / 2000 + 1).coerceAtLeast(1)
    options.inJustDecodeBounds = false
    return resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) }
        ?: error("Couldn’t open this photo.")
}

/** JPEG (quality 80) for upload, scaled so the longest side is at most [maxSide]. */
internal fun Bitmap.uploadJpeg(maxSide: Int = 1200): ByteArray {
    val longest = maxOf(width, height)
    val scaled = if (longest > maxSide) {
        val ratio = maxSide.toFloat() / longest
        Bitmap.createScaledBitmap(this, (width * ratio).toInt().coerceAtLeast(1),
            (height * ratio).toInt().coerceAtLeast(1), true)
    } else this
    try {
        return ByteArrayOutputStream().use {
            check(scaled.compress(Bitmap.CompressFormat.JPEG, 80, it)) { "Couldn’t prepare this photo." }
            it.toByteArray()
        }
    } finally {
        if (scaled !== this) scaled.recycle()
    }
}
