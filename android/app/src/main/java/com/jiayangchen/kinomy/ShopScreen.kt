package com.jiayangchen.kinomy

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch

/** The kid's shop: what they can buy from their phone, and their orders. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ShopScreen(app: AppModel) = key(app.familyId) {
    val model = rememberStore(app)
    val scope = rememberCoroutineScope()
    var refreshing by remember { mutableStateOf(false) }
    var buyingId by rememberSaveable { mutableStateOf<String?>(null) }
    val data = model.data

    PullToRefreshBox(refreshing, {
        scope.launch {
            refreshing = true
            model.load(app)
            refreshing = false
        }
    }, Modifier.fillMaxSize()) {
        LazyVerticalGrid(
            GridCells.Adaptive(150.dp),
            Modifier.fillMaxSize(),
            contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = 12.dp, bottom = 32.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            item(span = { GridItemSpan(maxLineSpan) }) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.weight(1f)) { Display("Store") }
                    app.home?.balances?.cashCents?.let {
                        Text(money(it), style = MaterialTheme.typography.titleMedium, color = Cobalt.Muted)
                    }
                }
            }
            if (data == null) {
                item(span = { GridItemSpan(maxLineSpan) }) {
                    if (model.error == null) Box(Modifier.fillMaxWidth().padding(top = 80.dp), contentAlignment = Alignment.Center) {
                        CircularProgressIndicator(color = Cobalt.Muted)
                    }
                }
            } else {
                if (data.items.isEmpty()) item(span = { GridItemSpan(maxLineSpan) }) {
                    StoreEmpty("The store is empty", "Ask a parent to add something to buy.", BoPose.Shrug)
                }
                items(data.items, key = { it.itemId }) { item ->
                    ItemTile(app, item) { buyingId = item.itemId }
                }
                if (data.myOrders.isNotEmpty()) item(span = { GridItemSpan(maxLineSpan) }) {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Spacer(Modifier.height(4.dp))
                        SectionLabel("Your orders")
                        Panel {
                            data.myOrders.forEachIndexed { index, sale ->
                                if (index > 0) HorizontalDivider(color = Cobalt.Divider)
                                SaleRow(sale)
                            }
                        }
                    }
                }
            }
            item(span = { GridItemSpan(maxLineSpan) }) { ErrorText(model.error) }
        }
    }

    val buying = buyingId?.let { id -> data?.items?.firstOrNull { it.itemId == id } }
    if (buyingId != null) BuySheet(app, model, buying, loaded = data != null, close = {
        buyingId = null
        scope.launch { model.load(app) }
    })
}

/** Buy one item: charged now, a parent hands it over. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun BuySheet(app: AppModel, model: StoreModel, current: StoreItem?, loaded: Boolean, close: () -> Unit) {
    val sheet = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    val action = remember { FeatureAction() }
    // The item as last seen: it follows store reloads, and stays put after a sale.
    var item by remember { mutableStateOf(current) }
    var quantity by rememberSaveable { mutableStateOf(1) }
    var sale by remember { mutableStateOf<StoreSale?>(null) }
    // One key per (item, quantity, price): a new quantity or price is a new intent.
    val keys = remember { mutableMapOf<Triple<String, Int, Long>, String>() }

    LaunchedEffect(current, loaded) {
        // The item left the store (or was never there): nothing to buy.
        if (loaded && current == null && sale == null) close()
        if (current != null && sale == null) {
            item = current
            quantity = quantity.coerceIn(1, maxOf(1, minOf(10, current.stock ?: 10)))
        }
    }

    ModalBottomSheet(onDismissRequest = { if (!action.busy) close() }, sheetState = sheet,
        containerColor = Cobalt.Background) {
        val shown = item
        Column(
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 24.dp)
                .padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            val done = sale
            if (done != null) {
                Spacer(Modifier.height(16.dp))
                StoreReceipt(done, "You paid", "Ask a parent for it. It's on their hand-over list.")
                Spacer(Modifier.height(8.dp))
                Pill("Done", {
                    scope.launch { sheet.hide() }.invokeOnCompletion { close() }
                })
            } else if (shown == null) {
                Box(Modifier.fillMaxWidth().padding(40.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = Cobalt.Muted)
                }
            } else {
                val total = shown.priceCents * quantity
                val maxQuantity = maxOf(1, minOf(10, shown.stock ?: 10))
                val cash = app.home?.balances?.cashCents ?: 0
                val frozen = app.home?.me?.frozen ?: false
                ItemArt(app, shown, 96, Modifier.fillMaxWidth().aspectRatio(4f / 3f).clip(RoundedCornerShape(28.dp)))
                Display(shown.name, 28)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("${money(shown.priceCents)} each", style = MaterialTheme.typography.titleMedium)
                        shown.stock?.let { Text("$it left", color = Cobalt.Muted) }
                    }
                    FilledTonalButton(onClick = { quantity-- }, enabled = quantity > 1 && !action.busy) { Text("−") }
                    Text("$quantity", style = MaterialTheme.typography.titleLarge,
                        modifier = Modifier.widthIn(min = 40.dp), textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                    FilledTonalButton(onClick = { quantity++ }, enabled = quantity < maxQuantity && !action.busy) { Text("+") }
                }
                ErrorText(action.error)
                if (total > cash) Text("You have ${money(cash)}.", color = Cobalt.Muted)
                else if (frozen) Text("Your wallet is frozen.", color = Cobalt.Muted)
                FeatureButton("Buy for ${money(total)}", action, total <= cash && !frozen) {
                    val me = app.current ?: return@FeatureButton
                    val intent = Triple(shown.itemId, quantity, shown.priceCents)
                    val key = keys.getOrPut(intent, ::newIdempotencyKey)
                    try {
                        val result = app.pins.withPin(me.membershipId,
                            "Buy ${shown.name}${if (quantity > 1) " ×$quantity" else ""} for ${money(total)}") { pin ->
                            app.api.call<SaleResult>("buy_item", "family_id" to me.familyId, "item_id" to shown.itemId,
                                "quantity" to quantity, "expected_price_cents" to shown.priceCents, "pin" to pin,
                                "idempotency_key" to key)
                        } ?: return@FeatureButton
                        keys.remove(intent)
                        sale = result.sale
                        app.refresh()
                    } catch (e: ApiError) {
                        // The item changed since the sheet opened: reload, and the sheet follows the fresh item
                        // (or closes when it's gone).
                        if (e.code in setOf("price_changed", "item_not_found", "out_of_stock")) model.load(app)
                        throw e
                    }
                }
            }
        }
    }
}
