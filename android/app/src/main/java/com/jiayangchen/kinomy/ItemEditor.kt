package com.jiayangchen.kinomy

import android.graphics.Bitmap
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.Role as SemanticRole
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Add or edit a store item (parents). */
@Composable
internal fun ItemEditor(app: AppModel, item: StoreItem?, close: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val action = remember { FeatureAction() }
    var name by rememberSaveable { mutableStateOf(item?.name.orEmpty()) }
    var emoji by rememberSaveable { mutableStateOf(item?.emoji.orEmpty()) }
    var icon by rememberSaveable { mutableStateOf(item?.icon) }
    var useSticker by rememberSaveable { mutableStateOf(item?.photoPath == null) }
    var photoPath by rememberSaveable { mutableStateOf(item?.photoPath) }
    var preview by remember { mutableStateOf<Bitmap?>(null) }
    var uploading by remember { mutableStateOf(false) }
    var price by rememberSaveable { mutableStateOf(centsInput(item?.priceCents)) }
    var stock by rememberSaveable { mutableStateOf(item?.stock?.toString().orEmpty()) }
    var kidCanBuy by rememberSaveable { mutableStateOf(item?.kidCanBuy ?: true) }
    val priceCents = decimalCents(price) ?: 0
    val trimmedName = name.trim()

    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) scope.launch {
            uploading = true
            try {
                action.run {
                    val (bitmap, jpeg) = withContext(Dispatchers.IO) {
                        val bitmap = readPhoto(context, uri)
                        bitmap to bitmap.uploadJpeg(1200)
                    }
                    photoPath = app.api.uploadItemPhoto(app.familyId, jpeg)
                    preview = bitmap
                }
            } finally {
                uploading = false
            }
        }
    }

    FeaturePage(if (item == null) "New item" else "Edit item", close, action) {
        FeatureInput(name, { if (it.length <= 40) name = it }, "Name")
        SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
            listOf(true to "Sticker", false to "Photo").forEachIndexed { index, (value, label) ->
                SegmentedButton(useSticker == value, { useSticker = value },
                    SegmentedButtonDefaults.itemShape(index, 2), icon = {}) { Text(label) }
            }
        }
        if (useSticker) {
            if (icon != null && Stickers.find(icon) == null) {
                Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    if (emoji.isNotEmpty()) Text(emoji, style = MaterialTheme.typography.labelMedium)
                    Text("Current sticker (from a newer version)", style = MaterialTheme.typography.labelMedium,
                        color = Cobalt.Muted)
                }
            }
            Stickers.groups.forEach { group ->
                Text(group, style = MaterialTheme.typography.labelMedium, color = Cobalt.Muted)
                Stickers.all.filter { it.group == group }.chunked(5).forEach { row ->
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        row.forEach { sticker ->
                            val selected = icon == sticker.id
                            Box(
                                Modifier.size(56.dp).clip(RoundedCornerShape(16.dp)).background(Cobalt.Surface2)
                                    .then(if (selected) Modifier.border(2.dp, Cobalt.Accent, RoundedCornerShape(16.dp)) else Modifier)
                                    .clickable(role = SemanticRole.RadioButton) {
                                        icon = sticker.id
                                        emoji = sticker.emoji
                                    }
                                    .semantics { contentDescription = sticker.label; this.selected = selected },
                                contentAlignment = Alignment.Center,
                            ) {
                                Image(painterResource(sticker.drawable), null, Modifier.size(40.dp), contentScale = ContentScale.Fit)
                            }
                        }
                    }
                }
            }
            FeatureInput(if (icon == null) emoji else "", { value ->
                if (icon == null || value.isNotEmpty()) {
                    icon = null
                    emoji = value
                }
            }, "Something else? Use an emoji")
        } else {
            Box(
                Modifier.fillMaxWidth().aspectRatio(4f / 3f).clip(RoundedCornerShape(28.dp)).background(Cobalt.Surface2)
                    .clickable(enabled = !uploading && !action.busy, role = SemanticRole.Button) {
                        picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                    },
                contentAlignment = Alignment.Center,
            ) {
                val image = preview
                when {
                    image != null -> Image(image.asImageBitmap(), "Item photo", Modifier.fillMaxSize(),
                        contentScale = ContentScale.Crop)
                    item != null && photoPath != null && photoPath == item.photoPath ->
                        ItemArt(app, item, 60, Modifier.fillMaxSize())
                    else -> Text(if (uploading) "Uploading…" else "Choose a photo", color = Cobalt.Muted)
                }
                if (uploading) CircularProgressIndicator(color = Cobalt.Text)
            }
        }
        FeatureInput(price, { price = it }, "Price", KeyboardType.Decimal)
        FeatureInput(stock, { next -> stock = next.filter(Char::isDigit).take(5) }, "Stock (blank = unlimited)",
            KeyboardType.Number)
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("Kids can buy from their phone", Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge)
            Switch(kidCanBuy, { kidCanBuy = it })
        }
        FeatureButton(if (item == null) "Add to store" else "Save", action,
            trimmedName.isNotEmpty() && priceCents in 1..100_000 && !uploading && (useSticker || photoPath != null)) {
            app.api.call<ItemSaved>("save_store_item",
                "family_id" to app.familyId,
                "item_id" to item?.itemId,
                "name" to trimmedName,
                // A sticker saves its emoji too, so apps without stickers still show one.
                "emoji" to if (useSticker) emoji.trim().ifEmpty { null } else null,
                "icon" to if (useSticker) icon else null,
                "clear_icon" to (useSticker && icon == null),
                "photo_path" to if (useSticker) null else photoPath,
                "price_cents" to priceCents,
                "stock" to stock.toIntOrNull(),
                "kid_can_buy" to kidCanBuy,
                // What the editor showed: stock only changes if the parent changed it.
                "expected_stock" to item?.stock,
            )
            close()
        }
        if (item != null) OutlinedButton(
            onClick = {
                scope.launch {
                    action.run {
                        app.api.run("archive_store_item", "family_id" to app.familyId, "item_id" to item.itemId)
                        close()
                    }
                }
            },
            modifier = Modifier.fillMaxWidth().heightIn(min = 50.dp),
            enabled = !action.busy,
            colors = ButtonDefaults.outlinedButtonColors(contentColor = Cobalt.Loss),
        ) { Text("Remove from store") }
    }
}
