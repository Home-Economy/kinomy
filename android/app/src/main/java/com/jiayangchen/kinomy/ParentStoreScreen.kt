package com.jiayangchen.kinomy

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role as SemanticRole
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

private enum class StoreSection(val label: String) {
    HAND_OVER("Hand over"), ITEMS("Items"), SALES("Sales"), CARDS("Cards"),
}

/** The parent's store: what to hand over, the items, sales and cards, and the register. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ParentStoreScreen(app: AppModel, openRegister: () -> Unit) = key(app.familyId) {
    val model = rememberStore(app)
    val scope = rememberCoroutineScope()
    val action = remember { FeatureAction() }
    var section by rememberSaveable { mutableStateOf(StoreSection.HAND_OVER) }
    // "new", an item id, or null.
    var editing by rememberSaveable { mutableStateOf<String?>(null) }
    var openSale by remember { mutableStateOf<StoreSale?>(null) }
    val data = model.data

    val sale = openSale
    val editingItem = editing?.let { id -> data?.items?.firstOrNull { it.itemId == id } }
    when {
        sale != null -> SaleDetail(app, sale) {
            openSale = null
            scope.launch { model.load(app) }
        }
        editing != null && (editing == "new" || editingItem != null) -> key(editing) {
            ItemEditor(app, editingItem) {
                editing = null
                scope.launch { model.load(app) }
            }
        }
        else -> FeaturePage("", action = action, onRefresh = { scope.launch { action.run { model.load(app) } } }) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.weight(1f)) { Display("Store") }
                Pill("Open register", openRegister, Modifier)
            }
            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                StoreSection.entries.forEachIndexed { index, entry ->
                    val count = data?.toHandOver?.size ?: 0
                    SegmentedButton(
                        selected = section == entry,
                        onClick = { section = entry },
                        shape = SegmentedButtonDefaults.itemShape(index, StoreSection.entries.size),
                        icon = {},
                        label = {
                            Text(if (entry == StoreSection.HAND_OVER && count > 0) "${entry.label} ($count)" else entry.label,
                                maxLines = 1, overflow = TextOverflow.Ellipsis)
                        },
                    )
                }
            }
            ErrorText(model.error)
            if (data == null) {
                if (model.error == null) CircularProgressIndicator(Modifier.align(Alignment.CenterHorizontally).padding(top = 60.dp))
            } else when (section) {
                StoreSection.HAND_OVER -> HandOverList(app, data.toHandOver, action, open = { openSale = it }) { model.load(app) }
                StoreSection.ITEMS -> ItemsList(app, data.items, action, edit = { editing = it }) { model.load(app) }
                StoreSection.SALES -> SalesSection(app) { openSale = it }
                StoreSection.CARDS -> CardsSection(app, data.cards) { model.load(app) }
            }
        }
    }
}

@Composable
private fun HandOverList(
    app: AppModel,
    sales: List<StoreSale>,
    action: FeatureAction,
    open: (StoreSale) -> Unit,
    reload: suspend () -> Unit,
) {
    val scope = rememberCoroutineScope()
    if (sales.isEmpty()) {
        StoreEmpty("All handed over", "When a kid buys something on their phone, it waits here until you give it to them.")
        return
    }
    Panel {
        sales.forEachIndexed { index, sale ->
            if (index > 0) HorizontalDivider(color = Cobalt.Divider)
            SaleRow(sale, "${sale.kid.displayName} · ${money(sale.totalCents)} · ${relativeTime(sale.paidAt ?: sale.createdAt)}",
                onClick = { open(sale) }) {
                Pill("Handed over", {
                    scope.launch {
                        action.run {
                            app.api.run("mark_handed_over", "family_id" to app.familyId, "sale_id" to sale.saleId)
                            reload()
                            app.refresh()
                        }
                    }
                }, Modifier, enabled = !action.busy)
            }
        }
    }
}

@Composable
private fun ItemsList(
    app: AppModel,
    items: List<StoreItem>,
    action: FeatureAction,
    edit: (String) -> Unit,
    reload: suspend () -> Unit,
) {
    val scope = rememberCoroutineScope()
    Pill("Add item", { edit("new") }, secondary = true)
    if (items.isEmpty()) {
        StoreEmpty("Nothing for sale yet", "Add treats, screen time or privileges, and price them in kinomy dollars.", BoPose.Thinking)
        return
    }
    fun move(index: Int, delta: Int) {
        val ids = items.map { it.itemId }.toMutableList()
        java.util.Collections.swap(ids, index, index + delta)
        scope.launch {
            action.run {
                app.api.run("reorder_store_items", "family_id" to app.familyId, "item_ids" to ids)
                reload()
            }
        }
    }
    Panel {
        items.forEachIndexed { index, item ->
            if (index > 0) HorizontalDivider(color = Cobalt.Divider)
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Row(
                    Modifier.weight(1f).clickable(role = SemanticRole.Button) { edit(item.itemId) }.padding(vertical = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    ItemArt(app, item, 26, Modifier.size(48.dp).clip(RoundedCornerShape(14.dp)))
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(item.name, style = MaterialTheme.typography.bodyLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(listOfNotNull(
                            money(item.priceCents),
                            item.stock?.let { if (it == 0) "Sold out" else "$it left" } ?: "Unlimited",
                            if (item.kidCanBuy) "Phone" else null,
                        ).joinToString(" · "), style = MaterialTheme.typography.labelMedium, color = Cobalt.Muted, maxLines = 1)
                    }
                }
                var menu by remember { mutableStateOf(false) }
                Box {
                    TextButton(onClick = { menu = true }, enabled = !action.busy) { Text("⋮", color = Cobalt.Muted) }
                    DropdownMenu(menu, { menu = false }) {
                        DropdownMenuItem(text = { Text("Move up") }, enabled = index > 0,
                            onClick = { menu = false; move(index, -1) })
                        DropdownMenuItem(text = { Text("Move down") }, enabled = index < items.lastIndex,
                            onClick = { menu = false; move(index, 1) })
                    }
                }
            }
        }
    }
}

/** Every paid sale, newest first, with today's total; filter by kid. */
@Composable
private fun SalesSection(app: AppModel, open: (StoreSale) -> Unit) {
    val pageSize = 30
    var kidId by rememberSaveable { mutableStateOf<String?>(null) }
    var sales by remember { mutableStateOf<List<StoreSale>?>(null) }
    var todayCents by remember { mutableLongStateOf(0L) }
    var hasMore by remember { mutableStateOf(false) }
    var loadingMore by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    val kids = remember(app.home?.members) { app.home?.members.orEmpty().filter { it.role == Role.KID } }

    LaunchedEffect(kidId, app.storeVersion) {
        try {
            val page = app.api.call<SalesPage>("sales", "family_id" to app.familyId, "kid_id" to kidId, "limit" to pageSize)
            sales = page.items
            todayCents = page.todayCents
            hasMore = page.items.size == pageSize
            error = null
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            error = e.message
        }
    }
    val shown = sales
    fun loadMore() {
        val current = sales ?: return
        val last = current.lastOrNull() ?: return
        if (!hasMore || loadingMore) return
        loadingMore = true
        scope.launch {
            try {
                val page = app.api.call<SalesPage>("sales", "family_id" to app.familyId, "kid_id" to kidId,
                    "before_seq" to last.seq, "limit" to pageSize)
                sales = (current + page.items).distinctBy { it.saleId }
                hasMore = page.items.size == pageSize
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                error = e.message
            } finally {
                loadingMore = false
            }
        }
    }

    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("Today ${money(todayCents)}", style = MaterialTheme.typography.titleMedium)
        if (kids.size > 1) FeaturePicker("Kid", kidId,
            listOf<Pair<String?, String>>(null to "Everyone") + kids.map { it.membershipId to it.displayName }) { kidId = it }
        ErrorText(error)
        when {
            shown == null -> CircularProgressIndicator(Modifier.align(Alignment.CenterHorizontally))
            shown.isEmpty() -> StoreEmpty("No sales yet", "Sales from the shop and the register show up here.", BoPose.Saving)
            else -> Panel {
                shown.forEachIndexed { index, sale ->
                    if (index > 0) HorizontalDivider(color = Cobalt.Divider)
                    val how = if (sale.status == SaleStatus.REFUNDED) sale.status.label else sale.methodLabel
                    SaleRow(sale, "${sale.kid.displayName} · $how · ${relativeTime(sale.paidAt ?: sale.createdAt)}",
                        onClick = { open(sale) })
                }
                if (loadingMore) {
                    CircularProgressIndicator(Modifier.align(Alignment.CenterHorizontally))
                } else if (hasMore) {
                    TextButton(onClick = ::loadMore, modifier = Modifier.align(Alignment.CenterHorizontally)) {
                        Text("Load more")
                    }
                }
            }
        }
    }
}

/** One sale for a parent: lines, how it was paid; hand it over or refund it. */
@Composable
internal fun SaleDetail(app: AppModel, sale: StoreSale, close: () -> Unit) {
    val action = remember { FeatureAction() }
    var shown by remember(sale.saleId) { mutableStateOf(sale) }
    // One refund key for this screen: a retry after a lost response replays, not refunds twice.
    val refundKey = remember(sale.saleId) { newIdempotencyKey() }
    FeaturePage(shown.kid.displayName, close, action) {
        Display(money(shown.totalCents), 44)
        Text("${shown.status.label} · ${shown.methodLabel}", color = Cobalt.Muted)
        Panel {
            shown.lines.forEachIndexed { index, line ->
                if (index > 0) HorizontalDivider(color = Cobalt.Divider)
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Box(Modifier.width(28.dp), contentAlignment = Alignment.Center) { LineArt(line.icon, line.emoji) }
                    Column(Modifier.weight(1f)) {
                        Text(if (line.quantity > 1) "${line.name} ×${line.quantity}" else line.name,
                            style = MaterialTheme.typography.bodyLarge)
                        if (line.quantity > 1) Text("${money(line.unitPriceCents)} each",
                            style = MaterialTheme.typography.labelMedium, color = Cobalt.Muted)
                    }
                    Text(money(line.unitPriceCents * line.quantity))
                }
            }
            if (shown.lines.isEmpty()) Text(shown.title)
            HorizontalDivider(color = Cobalt.Divider)
            FeatureRow("Total") { Text(money(shown.totalCents), style = MaterialTheme.typography.titleMedium) }
        }
        shown.note?.let { Text(it, color = Cobalt.Muted) }
        shown.paidAt?.let { Text("Paid ${featureDate(it)}", color = Cobalt.Muted) }
        if (shown.status == SaleStatus.TO_HAND_OVER) FeatureButton("Handed over", action) {
            shown = app.api.call<SaleResult>("mark_handed_over", "family_id" to app.familyId, "sale_id" to shown.saleId).sale
            app.refresh()
        }
        if (shown.status == SaleStatus.TO_HAND_OVER || shown.status == SaleStatus.HANDED_OVER) {
            val scope = rememberCoroutineScope()
            OutlinedButton(
                onClick = {
                    scope.launch {
                        action.run {
                            val me = app.current ?: return@run
                            val result = app.pins.withPin(me.membershipId,
                                "Refund ${money(shown.totalCents)} to ${shown.kid.displayName}") { pin ->
                                app.api.call<SaleResult>("refund_sale", "family_id" to me.familyId,
                                    "sale_id" to shown.saleId, "pin" to pin, "idempotency_key" to refundKey)
                            } ?: return@run
                            shown = result.sale
                            app.refresh()
                        }
                    }
                },
                modifier = Modifier.fillMaxWidth().heightIn(min = 50.dp),
                enabled = !action.busy,
                colors = ButtonDefaults.outlinedButtonColors(contentColor = Cobalt.Loss),
            ) { Text("Refund ${money(shown.totalCents)}") }
        }
    }
}
