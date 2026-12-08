package com.jiayangchen.kinomy

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

@Serializable
private data class AlertsPage(val items: List<AlertItem>)

@Serializable
private data class AlertItem(
    val id: String,
    val seq: Long,
    val title: String,
    val body: String,
    @SerialName("created_at") val createdAt: String,
    val read: Boolean,
)

@Composable
fun AlertsScreen(app: AppModel, back: (() -> Unit)? = null) = key(app.familyId) {
    val family = app.familyId
    val action = remember { FeatureAction() }
    var items by remember { mutableStateOf<List<AlertItem>?>(null) }
    var hasMore by remember { mutableStateOf(false) }
    var needsMore by remember { mutableStateOf(false) }
    val pageSize = 40

    suspend fun markRead() {
        val hasUnread = items?.any { !it.read } == true || (app.home?.unreadNotifications ?: 0) > 0
        val latest = items?.firstOrNull()?.createdAt
        if (hasUnread && latest != null) {
            app.api.run("mark_notifications_read", "family_id" to family, "up_to" to latest)
            items = items?.map { it.copy(read = true) }
            app.refresh()
        }
    }

    suspend fun fetch(more: Boolean) {
        needsMore = more
        val previous = items.orEmpty()
        val page = app.api.call<AlertsPage>("notifications", "family_id" to family,
            "before_seq" to previous.lastOrNull()?.seq?.takeIf { more }, "limit" to pageSize)
        items = if (more) (previous + page.items).distinctBy { it.id } else page.items
        hasMore = page.items.size == pageSize
        if (!more) markRead()
    }

    LaunchedEffect(Unit) { action.run { fetch(false) } }
    FeaturePage("Notifications", back = back, action = action) {
        if (items == null && action.busy) CircularProgressIndicator()
        if (items?.isEmpty() == true) Panel { Text("All caught up") }
        items.orEmpty().forEach { alert ->
            Panel {
                FeatureRow(alert.title, "${alert.body}\n${featureDate(alert.createdAt)}") {
                    if (!alert.read) Box(Modifier.size(8.dp).background(MaterialTheme.colorScheme.primary, CircleShape))
                }
            }
        }
        if (action.error != null) {
            FeatureButton("Retry", action) {
                when {
                    needsMore -> fetch(true)
                    items == null -> fetch(false)
                    else -> markRead()
                }
            }
        }
        if (hasMore) FeatureButton("Load more", action) { fetch(true) }
    }
}
