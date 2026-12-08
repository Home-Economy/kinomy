package com.jiayangchen.kinomy

import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role as SemanticRole
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.viewModelScope
import java.time.Duration
import java.time.OffsetDateTime
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** The register's cart: items in the order they were added. Prices are display only; the server recomputes. */
data class RegisterCart(val lines: List<Line> = emptyList()) {
    data class Line(val item: StoreItem, val quantity: Int)

    val total: Long get() = lines.sumOf { it.item.priceCents * it.quantity }
    val count: Int get() = lines.sumOf { it.quantity }

    fun quantity(item: StoreItem): Int = lines.firstOrNull { it.item.itemId == item.itemId }?.quantity ?: 0

    fun add(item: StoreItem): RegisterCart = set(item, quantity(item) + 1)

    fun set(item: StoreItem, quantity: Int): RegisterCart {
        val q = quantity.coerceIn(0, minOf(99, item.stock ?: 99))
        val index = lines.indexOfFirst { it.item.itemId == item.itemId }
        return when {
            index >= 0 && q == 0 -> copy(lines = lines.filterIndexed { i, _ -> i != index })
            index >= 0 -> copy(lines = lines.mapIndexed { i, line -> if (i == index) line.copy(quantity = q) else line })
            q > 0 -> copy(lines = lines + Line(item, q))
            else -> this
        }
    }

    /** New store data: keep quantities, take new prices, drop removed items. */
    fun refresh(items: List<StoreItem>): RegisterCart = copy(lines = lines.mapNotNull { line ->
        items.firstOrNull { it.itemId == line.item.itemId }?.let { Line(it, line.quantity) }
    })

    /** The register_* cart arguments. */
    fun args(): List<Pair<String, Any?>> = listOf(
        "item_ids" to lines.map { it.item.itemId },
        "quantities" to lines.map { it.quantity },
        "amount_cents" to total,
        "note" to null,
    )
}

enum class CheckoutStep { CHOOSE, TAP, PICK, WAITING, PAID }

/**
 * Taking payment for one cart. [key] is the idempotency key for every charge attempt of this checkout:
 * a retry after a lost response replays instead of charging twice, and a failed attempt rolls back on
 * the server so the key stays usable. It's replaced when a request ends unpaid.
 */
data class Checkout(
    val args: List<Pair<String, Any?>>,
    val totalCents: Long,
    val step: CheckoutStep = CheckoutStep.CHOOSE,
    val sale: StoreSale? = null,
    val key: String = newIdempotencyKey(),
    val error: String? = null,
    val busy: Boolean = false,
)

/** Everything the open register holds. It lives in [AppModel], so rotation keeps it. */
class RegisterSession {
    var keypad by mutableStateOf(false)
    var cart by mutableStateOf(RegisterCart())
    var amountText by mutableStateOf("0")
    var note by mutableStateOf("")
    var checkout by mutableStateOf<Checkout?>(null)

    fun nextSale() {
        cart = RegisterCart()
        amountText = "0"
        note = ""
        checkout = null
    }
}

private val staleCodes = setOf("price_changed", "item_not_found", "out_of_stock")

/**
 * Runs one checkout call in the ViewModel's scope, so rotation doesn't drop its answer.
 * [block] returns the next checkout state (null keeps the current one).
 */
private fun RegisterSession.attempt(app: AppModel, store: StoreModel, block: suspend (Checkout) -> Checkout?) {
    val start = checkout ?: return
    if (start.busy) return
    checkout = start.copy(busy = true, error = null)
    app.viewModelScope.launch {
        try {
            val next = block(start)
            val now = checkout
            if (now != null) checkout = (next ?: now).copy(busy = false)
        } catch (e: CancellationException) {
            checkout = checkout?.copy(busy = false)
            throw e
        } catch (e: Exception) {
            if (e is ApiError && e.code in staleCodes) store.load(app)
            checkout = checkout?.copy(busy = false, step = CheckoutStep.CHOOSE, error = e.message)
        }
    }
}

/** While waiting: any realtime event might be the kid answering. */
private suspend fun RegisterSession.checkRequest(app: AppModel) {
    val waiting = checkout?.takeIf { it.step == CheckoutStep.WAITING } ?: return
    val sale = waiting.sale ?: return
    val fresh = try {
        app.api.call<SaleResult>("store_sale", "family_id" to app.familyId, "sale_id" to sale.saleId).sale
    } catch (e: CancellationException) {
        throw e
    } catch (_: Exception) {
        return
    }
    val now = checkout?.takeIf { it.step == CheckoutStep.WAITING && it.sale?.saleId == sale.saleId } ?: return
    checkout = when (fresh.status) {
        SaleStatus.AWAITING_PAYMENT -> return
        SaleStatus.HANDED_OVER, SaleStatus.TO_HAND_OVER -> now.copy(step = CheckoutStep.PAID, sale = fresh)
        // The request ended unpaid. A new key: the old one is bound to that request on the server.
        else -> now.copy(step = CheckoutStep.CHOOSE, sale = null, key = newIdempotencyKey(),
            error = "${fresh.kid.displayName}'s request was ${fresh.status.label.lowercase()}.")
    }
}

/** The register: full screen, no tab bar. Leaving needs the parent's PIN, so a kid holding the phone can't wander off. */
@Composable
fun RegisterScreen(app: AppModel) {
    val session = app.register ?: return
    val store = rememberStore(app)
    val scope = rememberCoroutineScope()
    val view = LocalView.current
    var scanning by rememberSaveable { mutableStateOf(false) }

    DisposableEffect(view) {
        view.keepScreenOn = true
        onDispose { view.keepScreenOn = false }
    }
    LaunchedEffect(store.data?.items) {
        store.data?.items?.let { session.cart = session.cart.refresh(it) }
    }

    fun lock() {
        val me = app.current ?: return
        scope.launch {
            val ok = try {
                app.pins.withPin(me.membershipId, "Close the register") { pin ->
                    app.api.run("verify_pin", "family_id" to me.familyId, "pin" to pin)
                    true
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                null
            }
            if (ok == true) app.closeRegister()
        }
    }

    val checkout = session.checkout
    when {
        scanning -> ScannerScreen(onResult = { raw ->
            scanning = false
            val code = (KinomyLink.parse(raw) as? KinomyLink.PayCode)?.value
            if (code == null) session.checkout = session.checkout?.copy(error = "That isn't a kinomy pay code.")
            else session.attempt(app, store) { c ->
                val sale = app.api.call<SaleResult>("register_charge_code", *c.args.toTypedArray(),
                    "family_id" to app.familyId, "code" to code, "idempotency_key" to c.key).sale
                c.copy(step = CheckoutStep.PAID, sale = sale)
            }
        }, onClose = { scanning = false })
        checkout != null -> CheckoutPane(app, session, store, checkout, scan = {
            session.checkout = checkout.copy(error = null)
            scanning = true
        })
        else -> {
            BackHandler { lock() }
            RegisterMain(app, session, store, ::lock)
        }
    }
}

@Composable
private fun RegisterMain(app: AppModel, session: RegisterSession, store: StoreModel, lock: () -> Unit) {
    val keypadCents = decimalCents(session.amountText) ?: 0
    val total = if (session.keypad) keypadCents else session.cart.total
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Box(Modifier.weight(1f)) { Display("Register", 26) }
            SingleChoiceSegmentedButtonRow(Modifier.width(190.dp)) {
                listOf(false to "Items", true to "Keypad").forEachIndexed { index, (value, label) ->
                    SegmentedButton(session.keypad == value, { session.keypad = value },
                        SegmentedButtonDefaults.itemShape(index, 2), icon = {}) { Text(label, maxLines = 1) }
                }
            }
            Box(
                Modifier.size(48.dp).clip(CircleShape).background(Cobalt.Surface2)
                    .clickable(role = SemanticRole.Button, onClick = lock)
                    .semantics { contentDescription = "Close register" },
                contentAlignment = Alignment.Center,
            ) { Text("🔒", fontSize = 18.sp) }
        }
        Box(Modifier.weight(1f)) {
            if (session.keypad) KeypadPane(session, keypadCents) else ItemsPane(app, session, store)
        }
        Pill(
            if (session.keypad || session.cart.lines.isEmpty()) "Charge ${money(total)}"
            else "${session.cart.count} · Charge ${money(total)}",
            {
                val args = if (session.keypad) listOf(
                    "item_ids" to null, "quantities" to null, "amount_cents" to keypadCents,
                    "note" to session.note.trim().ifEmpty { null },
                ) else session.cart.args()
                session.checkout = Checkout(args, total)
            },
            Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 12.dp),
            enabled = total > 0,
        )
    }
}

@Composable
private fun ItemsPane(app: AppModel, session: RegisterSession, store: StoreModel) {
    val items = store.data?.items
    LazyVerticalGrid(
        GridCells.Adaptive(104.dp), Modifier.fillMaxSize(),
        contentPadding = PaddingValues(20.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        when {
            items == null -> item(span = { GridItemSpan(maxLineSpan) }) {
                Box(Modifier.fillMaxWidth().padding(top = 80.dp), contentAlignment = Alignment.Center) {
                    if (store.error == null) CircularProgressIndicator(color = Cobalt.Muted) else ErrorText(store.error)
                }
            }
            items.isEmpty() -> item(span = { GridItemSpan(maxLineSpan) }) {
                StoreEmpty("No items yet", "Add items in Store → Items, or use the keypad.", BoPose.Thinking)
            }
            else -> items(items, key = { it.itemId }) { item ->
                val inCart = session.cart.quantity(item)
                ItemTile(app, item.copy(stock = item.stock?.let { it - inCart }), badge = inCart) {
                    session.cart = session.cart.add(item)
                }
            }
        }
        if (session.cart.lines.isNotEmpty()) item(span = { GridItemSpan(maxLineSpan) }) {
            Panel {
                session.cart.lines.forEachIndexed { index, line ->
                    if (index > 0) HorizontalDivider(color = Cobalt.Divider)
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Box(Modifier.width(28.dp), contentAlignment = Alignment.Center) { LineArt(line.item.icon, line.item.emoji) }
                        Text(line.item.name, Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                        FilledTonalButton({ session.cart = session.cart.set(line.item, line.quantity - 1) }) { Text("−") }
                        Text("${line.quantity}", Modifier.widthIn(min = 24.dp), textAlign = TextAlign.Center,
                            style = MaterialTheme.typography.titleMedium)
                        FilledTonalButton({ session.cart = session.cart.set(line.item, line.quantity + 1) },
                            enabled = line.quantity < minOf(99, line.item.stock ?: 99)) { Text("+") }
                    }
                }
            }
        }
    }
}

@Composable
private fun KeypadPane(session: RegisterSession, cents: Long) {
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 24.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Spacer(Modifier.height(16.dp))
        Display(money(cents), 64)
        BasicTextField(
            session.note, { if (it.length <= 140) session.note = it },
            Modifier.fillMaxWidth().background(Cobalt.Surface, RoundedCornerShape(16.dp)).padding(14.dp),
            singleLine = true,
            textStyle = TextStyle(color = Cobalt.Text, fontSize = 16.sp, textAlign = TextAlign.Center),
            cursorBrush = SolidColor(Cobalt.AccentText),
            decorationBox = { field ->
                Box(contentAlignment = Alignment.Center) {
                    if (session.note.isEmpty()) Text("What's it for? (optional)", color = Cobalt.Muted, textAlign = TextAlign.Center)
                    field()
                }
            },
        )
        Spacer(Modifier.weight(1f))
        Column {
            AmountPad(session.amountText) { next ->
                // At most 6 digits (the server caps a register sale), 2 decimals (AmountPad enforces those).
                if (next.count(Char::isDigit) <= 6) session.amountText = next
            }
        }
    }
}

/** Taking payment: tap a card, scan the kid's pay code, or send a request and wait. */
@Composable
private fun CheckoutPane(app: AppModel, session: RegisterSession, store: StoreModel, checkout: Checkout, scan: () -> Unit) {
    val nfc = rememberNfcState()
    val activity = LocalActivity.current as ComponentActivity
    val kids = app.home?.members.orEmpty().filter { it.role == Role.KID }
    val canTap = nfc != NfcState.NONE && store.data?.hasCards == true
    val step = checkout.step

    fun back() {
        val c = session.checkout ?: return
        if (c.busy) return
        when (c.step) {
            CheckoutStep.CHOOSE -> session.checkout = null
            CheckoutStep.TAP, CheckoutStep.PICK -> session.checkout = c.copy(step = CheckoutStep.CHOOSE, error = null)
            CheckoutStep.WAITING -> session.attempt(app, store) { now ->
                val sale = now.sale ?: return@attempt now.copy(step = CheckoutStep.CHOOSE, key = newIdempotencyKey())
                try {
                    app.api.run("cancel_store_request", "family_id" to app.familyId, "sale_id" to sale.saleId)
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                    // Cancel can lose a race with the kid paying: then show the receipt.
                    val fresh = runCatching {
                        app.api.call<SaleResult>("store_sale", "family_id" to app.familyId, "sale_id" to sale.saleId).sale
                    }.getOrNull()
                    if (fresh?.status == SaleStatus.HANDED_OVER) return@attempt now.copy(step = CheckoutStep.PAID, sale = fresh)
                }
                // The request is over unpaid: a new key, so another request or a card isn't refused as a reuse.
                now.copy(step = CheckoutStep.CHOOSE, sale = null, key = newIdempotencyKey())
            }
            CheckoutStep.PAID -> session.nextSale()
        }
    }
    BackHandler { back() }

    // Reading a card: only while on TAP and not already charging, so a second report of the same tap is ignored.
    if (step == CheckoutStep.TAP && !checkout.busy) LaunchedEffect(checkout.key) {
        val uid = try {
            readCardUid(activity)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            session.checkout = session.checkout?.copy(step = CheckoutStep.CHOOSE, error = e.message)
            return@LaunchedEffect
        }
        session.attempt(app, store) { c ->
            val sale = app.api.call<SaleResult>("register_charge_card", *c.args.toTypedArray(),
                "family_id" to app.familyId, "card_uid" to uid, "idempotency_key" to c.key).sale
            c.copy(step = CheckoutStep.PAID, sale = sale)
        }
    }
    if (step == CheckoutStep.WAITING) {
        LaunchedEffect(app.storeVersion, checkout.sale?.saleId) { session.checkRequest(app) }
        LaunchedEffect(checkout.sale?.expiresAt) {
            // Check again just after the request expires (the server marks it on read).
            val expires = checkout.sale?.expiresAt?.let { runCatching { OffsetDateTime.parse(it) }.getOrNull() }
                ?: return@LaunchedEffect
            val wait = Duration.between(OffsetDateTime.now(), expires).toMillis() + 1_000
            delay(wait.coerceAtLeast(1_000))
            session.checkRequest(app)
        }
    }
    if (step == CheckoutStep.PAID) LaunchedEffect(checkout.sale?.saleId) {
        // Show the receipt, then start the next sale.
        delay(5_000)
        if (session.checkout?.step == CheckoutStep.PAID) session.nextSale()
    }

    Column(
        Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 24.dp).padding(top = 8.dp, bottom = 24.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        if (step != CheckoutStep.PAID) TextButton(onClick = ::back, enabled = !checkout.busy) {
            Text(if (step == CheckoutStep.CHOOSE) "✕  Close" else if (step == CheckoutStep.WAITING) "‹ Cancel request" else "‹ Back")
        }
        when (step) {
            CheckoutStep.CHOOSE -> {
                Box(Modifier.fillMaxWidth().padding(vertical = 16.dp), contentAlignment = Alignment.Center) {
                    Display(money(checkout.totalCents), 56)
                }
                ErrorText(checkout.error)
                if (checkout.busy) CircularProgressIndicator(Modifier.align(Alignment.CenterHorizontally))
                if (canTap) {
                    if (nfc == NfcState.OFF) NfcOffNotice()
                    else Pill("Tap a card", { session.checkout = checkout.copy(step = CheckoutStep.TAP, error = null) },
                        enabled = !checkout.busy)
                }
                Pill("Scan pay code", scan, secondary = canTap, enabled = !checkout.busy)
                Pill("Send a request", { session.checkout = checkout.copy(step = CheckoutStep.PICK, error = null) },
                    secondary = true, enabled = !checkout.busy)
                Text("The kid opens Home → Pay at the store to show a code.", Modifier.fillMaxWidth(),
                    color = Cobalt.Muted, textAlign = TextAlign.Center)
            }
            CheckoutStep.TAP -> {
                if (checkout.busy) {
                    Box(Modifier.fillMaxWidth().padding(top = 80.dp), contentAlignment = Alignment.Center) {
                        CircularProgressIndicator()
                    }
                } else TapCardPane("Hold the card to the back of the phone. ${money(checkout.totalCents)}", ::back)
            }
            CheckoutStep.PICK -> {
                SectionLabel("Who's paying?")
                ErrorText(checkout.error)
                if (kids.isEmpty()) Text("No kids in this family yet.", color = Cobalt.Muted)
                kids.forEach { kid ->
                    Row(
                        Modifier.fillMaxWidth().clip(RoundedCornerShape(28.dp)).background(Cobalt.Surface)
                            .clickable(enabled = !checkout.busy, role = SemanticRole.Button) {
                                session.attempt(app, store) { c ->
                                    val sale = app.api.call<SaleResult>("register_request", *c.args.toTypedArray(),
                                        "family_id" to app.familyId, "kid_id" to kid.membershipId,
                                        "idempotency_key" to c.key).sale
                                    c.copy(step = CheckoutStep.WAITING, sale = sale)
                                }
                            }
                            .padding(14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Initial(kid.displayName, 44)
                        Text(kid.displayName, Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
                        Text("$" + kid.handle, color = Cobalt.Muted)
                    }
                }
                if (checkout.busy) CircularProgressIndicator(Modifier.align(Alignment.CenterHorizontally))
            }
            CheckoutStep.WAITING -> {
                val name = checkout.sale?.kid?.displayName.orEmpty()
                Column(Modifier.fillMaxWidth().padding(top = 40.dp), horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(16.dp)) {
                    Initial(name.ifEmpty { "?" }, 72)
                    Text("Waiting for $name…", style = MaterialTheme.typography.titleLarge)
                    Text("They'll get “Pay ${money(checkout.totalCents)}?” on their phone.", color = Cobalt.Muted,
                        textAlign = TextAlign.Center)
                    CircularProgressIndicator(color = Cobalt.Muted)
                }
                Spacer(Modifier.height(24.dp))
                Pill("Cancel request", ::back, secondary = true, enabled = !checkout.busy)
            }
            CheckoutStep.PAID -> {
                val sale = checkout.sale
                Spacer(Modifier.height(40.dp))
                if (sale != null) StoreReceipt(sale, "${sale.kid.displayName} paid")
                Spacer(Modifier.height(24.dp))
                Pill("Next sale", session::nextSale)
            }
        }
    }
}

@Composable
private fun Initial(name: String, size: Int) {
    Box(Modifier.size(size.dp).background(Cobalt.Accent.copy(alpha = .25f), CircleShape), contentAlignment = Alignment.Center) {
        Text(name.take(1).uppercase(), color = Cobalt.AccentText, fontSize = (size * .42f).sp,
            style = MaterialTheme.typography.titleLarge)
    }
}
