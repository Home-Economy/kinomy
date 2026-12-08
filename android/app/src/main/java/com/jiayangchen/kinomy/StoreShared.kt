package com.jiayangchen.kinomy

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.text.format.DateUtils
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role as SemanticRole
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.time.OffsetDateTime
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** The store screen's data. Screens reload it when the family or [AppModel.version] changes. */
class StoreModel {
    var data by mutableStateOf<StoreSnapshot?>(null)
        private set
    var error by mutableStateOf<String?>(null)

    suspend fun load(app: AppModel) {
        val familyId = app.familyId
        if (familyId.isEmpty()) return
        try {
            val result = app.api.call<StoreSnapshot>("store", "family_id" to familyId)
            if (app.familyId == familyId) {
                data = result
                error = null
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            error = e.message
        }
    }
    fun clear() {
        data = null
        error = null
    }
}

@Composable
fun rememberStore(app: AppModel): StoreModel {
    val model = app.storeModel
    LaunchedEffect(app.familyId, app.storeVersion) { model.load(app) }
    return model
}

/** "3 minutes ago" for an ISO timestamp. */
internal fun relativeTime(value: String?): String {
    if (value == null) return ""
    return runCatching {
        DateUtils.getRelativeTimeSpanString(
            OffsetDateTime.parse(value).toInstant().toEpochMilli(),
            System.currentTimeMillis(), DateUtils.MINUTE_IN_MILLIS,
        ).toString()
    }.getOrDefault(value)
}

/** An item's picture: its photo (private, loaded through the API), else its sticker, else its emoji, else a bag. */
@Composable
fun ItemArt(app: AppModel, item: StoreItem, emojiSize: Int = 44, modifier: Modifier = Modifier) {
    val maxPx = if (emojiSize <= 28) 192 else 480
    val cacheKey = item.photoPath?.let { "item|${item.itemId}|$it|$maxPx" }
    var image by remember(cacheKey) { mutableStateOf(cacheKey?.let { PhotoMemoryCache.get(it) }) }
    LaunchedEffect(cacheKey) {
        if (cacheKey == null) {
            image = null
            return@LaunchedEffect
        }
        PhotoMemoryCache.get(cacheKey)?.let {
            image = it
            return@LaunchedEffect
        }
        image = PhotoMemoryCache.load(cacheKey, maxPx) {
            app.api.itemPhoto(app.familyId, item.itemId)
        }
    }
    Box(modifier.background(Cobalt.Surface2), contentAlignment = Alignment.Center) {
        val photo = image
        val sticker = Stickers.find(item.icon)
        when {
            photo != null -> {
                val bitmap = remember(photo) { photo.asImageBitmap() }
                Image(bitmap, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
            }
            sticker != null -> Image(painterResource(sticker.drawable), null, Modifier.fillMaxSize(.72f),
                contentScale = ContentScale.Fit)
            !item.emoji.isNullOrEmpty() -> Text(item.emoji, fontSize = emojiSize.sp)
            else -> Icon(painterResource(R.drawable.ic_store), null, Modifier.size((emojiSize * .6f).dp), tint = Cobalt.Muted)
        }
    }
}

/** One item in a grid: picture, name, price, how many are left. */
@Composable
fun ItemTile(app: AppModel, item: StoreItem, badge: Int = 0, onClick: () -> Unit) {
    val haptics = LocalHapticFeedback.current
    Box(
        Modifier.alpha(if (item.soldOut) .45f else 1f)
            .semantics(mergeDescendants = true) { contentDescription = "${item.name}, ${money(item.priceCents)}" },
    ) {
        Column(
            Modifier.fillMaxWidth().clip(RoundedCornerShape(28.dp)).background(Cobalt.Surface)
                .clickable(enabled = !item.soldOut, role = SemanticRole.Button) {
                    haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                    onClick()
                },
        ) {
            ItemArt(app, item, modifier = Modifier.fillMaxWidth().aspectRatio(1f))
            Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(item.name, style = MaterialTheme.typography.titleSmall, color = Cobalt.Text,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(money(item.priceCents), style = MaterialTheme.typography.titleSmall,
                        color = Cobalt.AccentText, modifier = Modifier.weight(1f))
                    item.stock?.let { stock ->
                        Text(if (stock == 0) "Sold out" else "$stock left", style = MaterialTheme.typography.labelSmall,
                            color = if (stock == 0) Cobalt.Loss else Cobalt.Muted)
                    }
                }
            }
        }
        if (badge > 0) {
            Box(
                Modifier.align(Alignment.TopEnd).padding(8.dp).defaultMinSize(28.dp, 28.dp)
                    .background(Cobalt.Accent, CircleShape).padding(horizontal = 6.dp),
                contentAlignment = Alignment.Center,
            ) { Text("$badge", color = androidx.compose.ui.graphics.Color.White, fontWeight = FontWeight.Bold) }
        }
    }
}

@Composable
private fun SaleIcon(sale: StoreSale) {
    Box(Modifier.size(40.dp).background(Cobalt.Surface2, CircleShape), contentAlignment = Alignment.Center) {
        val line = sale.artLine
        if (line != null) LineArt(line.icon, line.emoji, 22.dp)
        else Icon(painterResource(R.drawable.ic_store), null, Modifier.size(18.dp), tint = Cobalt.AccentText)
    }
}

/** A receipt or cart line's picture at row size: its sticker, else its emoji, else a dot. */
@Composable
fun LineArt(icon: String?, emoji: String?, size: Dp = 20.dp) {
    val sticker = Stickers.find(icon)
    if (sticker != null) Image(painterResource(sticker.drawable), null, Modifier.size(size), contentScale = ContentScale.Fit)
    else Text(emoji ?: "•", fontSize = with(LocalDensity.current) { size.toSp() })
}

/** A sale in a list. The subtitle defaults to its status and when. */
@Composable
fun SaleRow(
    sale: StoreSale,
    subtitle: String? = null,
    onClick: (() -> Unit)? = null,
    trailing: @Composable () -> Unit = { SaleAmount(sale) },
) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 48.dp)
            .then(if (onClick != null) Modifier.clickable(role = SemanticRole.Button, onClick = onClick) else Modifier)
            .padding(vertical = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        SaleIcon(sale)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(sale.title, style = MaterialTheme.typography.bodyLarge, color = Cobalt.Text,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(
                subtitle ?: "${sale.status.label} · ${relativeTime(sale.paidAt ?: sale.createdAt)}",
                style = MaterialTheme.typography.labelMedium, maxLines = 1, overflow = TextOverflow.Ellipsis,
                color = if (sale.status == SaleStatus.TO_HAND_OVER && subtitle == null) Cobalt.Caramel else Cobalt.Muted,
            )
        }
        trailing()
    }
}

@Composable
fun SaleAmount(sale: StoreSale) {
    val refunded = sale.status == SaleStatus.REFUNDED
    Text(money(sale.totalCents), style = MaterialTheme.typography.titleMedium,
        color = if (refunded) Cobalt.Muted else Cobalt.Text,
        textDecoration = if (refunded) TextDecoration.LineThrough else null)
}

/** The big ✓ after a purchase. */
@Composable
fun StoreReceipt(sale: StoreSale, title: String = "Paid", note: String? = null) {
    val haptics = LocalHapticFeedback.current
    LaunchedEffect(sale.saleId) { haptics.performHapticFeedback(HapticFeedbackType.LongPress) }
    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(Modifier.size(84.dp).background(Cobalt.Gain.copy(alpha = .15f), CircleShape), contentAlignment = Alignment.Center) {
            Text("✓", color = Cobalt.Gain, fontSize = 38.sp, fontWeight = FontWeight.Bold)
        }
        SectionLabel(title)
        Display(money(sale.totalCents), 48)
        Text(sale.title, style = MaterialTheme.typography.titleMedium, color = Cobalt.Text, textAlign = TextAlign.Center)
        note?.let { Text(it, color = Cobalt.Muted, textAlign = TextAlign.Center) }
    }
}

/** A centered "nothing here" card. */
@Composable
internal fun StoreEmpty(title: String, subtitle: String, pose: BoPose = BoPose.Sleeping) {
    Panel {
        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Bo(90, pose)
            Text(title, style = MaterialTheme.typography.titleMedium, color = Cobalt.Text)
            Text(subtitle, color = Cobalt.Muted, textAlign = TextAlign.Center)
        }
    }
}
