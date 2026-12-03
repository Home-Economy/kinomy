package com.jiayangchen.kinomy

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
import java.math.BigDecimal
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

internal val weekdays = listOf("Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday")

internal fun decimalCents(value: String): Long? {
    val normalized = value.trim().replace(',', '.')
    if (!normalized.matches(Regex("""(?:\d+(?:\.\d{0,2})?|\.\d{1,2})"""))) return null
    return runCatching { BigDecimal(normalized).movePointRight(2).longValueExact() }.getOrNull()
}

internal fun centsInput(value: Long?) = value?.let {
    BigDecimal.valueOf(it, 2).stripTrailingZeros().toPlainString()
}.orEmpty()

internal fun featureDate(value: String): String = runCatching {
    DateTimeFormatter.ofPattern("MMM d, h:mm a").withZone(ZoneId.systemDefault())
        .format(OffsetDateTime.parse(value))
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
            Modifier.fillMaxSize().verticalScroll(rememberScrollState()).imePadding()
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
