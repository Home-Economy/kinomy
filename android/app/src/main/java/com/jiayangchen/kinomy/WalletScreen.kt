package com.jiayangchen.kinomy

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role as SemanticRole
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.Image
import java.math.RoundingMode
import kotlinx.coroutines.launch

private enum class MoneyMode(val label: String, val recipientLabel: String, val receiptLabel: String) {
    PAY("Pay", "Pay", "Paid to"),
    SEND("Send", "Send to", "Paid to"),
    REQUEST("Request", "Request from", "Requested from"),
    CHARGE("Charge", "Charge", "Charged to"),
}

private data class WalletReceipt(val title: String, val amount: Long, val memo: String?)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun WalletScreen(app: AppModel, openAlerts: () -> Unit, openInvest: () -> Unit) = key(app.familyId) {
    val action = remember { FeatureAction() }
    val scope = rememberCoroutineScope()
    var menu by remember { mutableStateOf(false) }
    var mode by rememberSaveable { mutableStateOf<MoneyMode?>(null) }
    var savings by rememberSaveable { mutableStateOf(false) }
    var receipt by remember { mutableStateOf<WalletReceipt?>(null) }
    var transaction by remember { mutableStateOf<ActivityItem?>(null) }
    val requestKeys = remember { mutableMapOf<Pair<String, Boolean>, String>() }
    val storeKeys = remember { mutableMapOf<String, String>() }
    val home = app.home
    when {
        receipt != null -> ReceiptPage(requireNotNull(receipt)) { receipt = null }
        transaction != null -> {
            val item = requireNotNull(transaction)
            FeaturePage(activityTitle(item, app.isParent), { transaction = null }) {
                Display(activityAmount(item), 48, activityColor(item))
                Text(featureDate(item.createdAt), color = Cobalt.Muted)
                activityMemo(item)?.let { Panel { FeatureRow("Note", it) } }
                activityPnl(item)?.let { Panel { FeatureRow(if ((item.pnlCents ?: 0) > 0) "Profit" else "Loss", it) } }
                item.from?.let { FeatureRow("From", it.displayName + " · $" + it.handle) }
                item.to?.let { FeatureRow("To", it.displayName + " · $" + it.handle) }
            }
        }
        mode != null -> MoneyEntry(app, requireNotNull(mode), { mode = null }) { next ->
            mode = null
            receipt = next
        }
        savings -> SavingsScreen(app) { savings = false }
        else -> FeaturePage("", action = action, onRefresh = {
            scope.launch { action.run { app.refresh() } }
        }) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Image(painterResource(R.drawable.bo_peeking), null, Modifier.size(38.dp))
                Box(Modifier.weight(1f)) {
                    TextButton(onClick = { menu = true }) {
                        Text((app.current?.familyName ?: "kinomy") + " family ▾", maxLines = 1)
                    }
                    DropdownMenu(menu, onDismissRequest = { menu = false }) {
                        app.memberships.forEach { member ->
                            DropdownMenuItem(
                                text = { Text(member.familyName + " family" + if (member.familyId == app.familyId) " ✓" else "") },
                                onClick = {
                                    menu = false
                                    scope.launch { action.run { app.switchFamily(member.familyId) } }
                                },
                            )
                        }
                    }
                }
                BadgedBox(badge = {
                    val unread = home?.unreadNotifications ?: 0
                    if (unread > 0) Badge { Text(if (unread > 99) "99+" else unread.toString()) }
                }) {
                    TextButton(onClick = openAlerts) { Text("Alerts") }
                }
            }
            if (home == null) {
                CircularProgressIndicator(Modifier.align(Alignment.CenterHorizontally))
            } else {
                Panel {
                    Text(if (app.isParent) "Family bank" else "Cash balance", color = Cobalt.Muted)
                    if (app.isParent) Display("∞", 54) else RollingMoney(home.balances.cashCents ?: 0, 54)
                    if (app.isParent) {
                        val treasury = home.balances.treasuryCents ?: 0
                        val printed = if (treasury < 0) money(treasury).removePrefix("-") else money(0)
                        Text("$printed printed so far", color = Cobalt.Muted)
                    } else {
                        val change = home.balances.weekChangeCents ?: 0
                        Text((if (change > 0) "+" else "") + money(change) + " this week",
                            color = when {
                                change > 0 -> Cobalt.Gain
                                change < 0 -> Cobalt.Loss
                                else -> Cobalt.Muted
                            })
                    }
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Pill(if (app.isParent) "Send" else "Pay",
                            { mode = if (app.isParent) MoneyMode.SEND else MoneyMode.PAY }, Modifier.weight(1f))
                        Pill(if (app.isParent) "Charge" else "Request",
                            { mode = if (app.isParent) MoneyMode.CHARGE else MoneyMode.REQUEST },
                            Modifier.weight(1f), secondary = true)
                    }
                }
                if (!app.isParent) Panel(Modifier.fillMaxWidth().clickable(role = SemanticRole.Button) { savings = true }) {
                    FeatureRow("Savings", "${rate(home.family.savingsRateBps)} a year") {
                        Text(money(home.balances.savingsCents ?: 0) + " ›")
                    }
                }
                home.investing?.takeIf { !app.isParent }?.let { investing ->
                    Panel(Modifier.fillMaxWidth().clickable(role = SemanticRole.Button, onClick = openInvest)) {
                        val change = investing.dayChangeCents
                        FeatureRow("Investing",
                            if (change == 0L) "Buy and sell shares" else Market.signed(change) + " today") {
                            Text(money(investing.valueCents) + " ›")
                        }
                    }
                }
                if (!app.isParent) {
                    val payCodeAction = remember { FeatureAction() }
                    FeatureButtonSecondary("Pay at the store", payCodeAction, !home.me.frozen) { app.showPayCode() }
                    ErrorText(payCodeAction.error)
                }
                val storeRequests = home.storeRequests.orEmpty()
                if (home.requestsIncoming.isNotEmpty() || storeRequests.isNotEmpty()) SectionLabel("Incoming requests")
                storeRequests.forEach { sale ->
                    Panel {
                        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                            Box(Modifier.size(40.dp).background(Cobalt.Surface2, CircleShape), contentAlignment = Alignment.Center) {
                                val line = sale.artLine
                                if (line != null) LineArt(line.icon, line.emoji, 22.dp)
                                else Icon(painterResource(R.drawable.ic_store), null, Modifier.size(18.dp), tint = Cobalt.AccentText)
                            }
                            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text("The store asks for ${money(sale.totalCents)}", style = MaterialTheme.typography.titleMedium)
                                val lines = sale.lines.joinToString(", ") { line ->
                                    if (line.quantity > 1) "${line.name} ×${line.quantity}" else line.name
                                }.ifEmpty { sale.title }
                                Text(lines, color = Cobalt.Muted, maxLines = 2)
                            }
                        }
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            Pill("Pay", {
                                val me = app.current
                                if (me != null) scope.launch {
                                    action.run {
                                        val intent = storeKeys.getOrPut(sale.saleId, ::newIdempotencyKey)
                                        try {
                                            val done = app.pins.withPin(me.membershipId,
                                                "Pay ${money(sale.totalCents)} at the store") { pin ->
                                                app.api.run("respond_store_request", "family_id" to me.familyId,
                                                    "sale_id" to sale.saleId, "accept" to true, "pin" to pin,
                                                    "idempotency_key" to intent)
                                                true
                                            }
                                            if (done == true) {
                                                storeKeys.remove(sale.saleId)
                                                app.refresh()
                                                receipt = WalletReceipt("Paid at the store", sale.totalCents, sale.title)
                                            }
                                        } catch (e: ApiError) {
                                            app.refresh()
                                            throw e
                                        }
                                    }
                                }
                            }, Modifier.weight(1f), enabled = !action.busy)
                            Pill("Decline", {
                                scope.launch {
                                    action.run {
                                        try {
                                            app.api.run("respond_store_request", "family_id" to app.familyId,
                                                "sale_id" to sale.saleId, "accept" to false)
                                        } finally {
                                            app.refresh()
                                        }
                                    }
                                }
                            }, Modifier.weight(1f), secondary = true, enabled = !action.busy)
                        }
                    }
                }
                home.requestsIncoming.forEach { request ->
                    Panel {
                        FeatureRow(request.from.displayName, request.memo ?: "Requested money") {
                            Text(money(request.amountCents))
                        }
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            Pill("Pay", {
                                val me = app.current
                                if (me != null) scope.launch {
                                    action.run {
                                        val intent = requestKeys.getOrPut(request.requestId to true, ::newIdempotencyKey)
                                        val done = app.pins.withPin(me.membershipId,
                                            "Pay ${request.from.displayName} ${money(request.amountCents)}") { pin ->
                                            app.api.run("respond_request", "family_id" to me.familyId,
                                                "request_id" to request.requestId, "accept" to true, "pin" to pin,
                                                "idempotency_key" to intent)
                                            true
                                        }
                                        if (done == true) {
                                            requestKeys.remove(request.requestId to true)
                                            app.refresh()
                                            receipt = WalletReceipt("Paid to ${request.from.displayName}", request.amountCents, request.memo)
                                        }
                                    }
                                }
                            }, Modifier.weight(1f), enabled = !action.busy)
                            Pill("Decline", {
                                scope.launch {
                                    action.run {
                                        val intent = requestKeys.getOrPut(request.requestId to false, ::newIdempotencyKey)
                                        app.api.run("respond_request", "family_id" to app.familyId,
                                            "request_id" to request.requestId, "accept" to false, "idempotency_key" to intent)
                                        requestKeys.remove(request.requestId to false)
                                        app.refresh()
                                    }
                                }
                            }, Modifier.weight(1f), secondary = true, enabled = !action.busy)
                        }
                    }
                }
                if (home.requestsOutgoing.isNotEmpty()) SectionLabel("Outgoing requests")
                home.requestsOutgoing.forEach { request ->
                    Panel {
                        FeatureRow("To ${request.to.displayName}", request.memo ?: "Pending") {
                            Text(money(request.amountCents))
                        }
                        TextButton(enabled = !action.busy, onClick = {
                            scope.launch {
                                action.run {
                                    app.api.run("cancel_request", "family_id" to app.familyId, "request_id" to request.requestId)
                                    app.refresh()
                                }
                            }
                        }) { Text("Cancel request") }
                    }
                }
                SectionLabel("Activity")
                if (app.activity.isEmpty()) Panel { Text("No activity yet") }
                if (app.activity.isNotEmpty()) Panel {
                    app.activity.forEachIndexed { index, item ->
                        if (index > 0) HorizontalDivider(color = Cobalt.Divider)
                        Box(Modifier.fillMaxWidth().clickable(role = SemanticRole.Button) { transaction = item }.padding(vertical = 6.dp)) {
                            FeatureRow(activityTitle(item, app.isParent), activitySubtitle(item)) {
                                Text(activityAmount(item), color = activityColor(item))
                            }
                        }
                    }
                }
                if (app.activityHasMore) FeatureButton("Load more", action) { app.loadMoreActivity() }
            }
        }
    }
}

private fun activityTitle(item: ActivityItem, parent: Boolean): String {
    val from = item.from?.displayName ?: "Family bank"
    val to = item.to?.displayName ?: "Family bank"
    return when (item.kind) {
        "savings_deposit" -> "Moved to Savings"
        "savings_withdrawal" -> "Moved from Savings"
        "interest" -> "Interest"
        "allowance" -> if (parent) "Allowance to $to" else "Allowance"
        "chore_payout" -> item.memo ?: "Chore"
        "member_removal" -> "$from left"
        "store_purchase" -> if (parent) "$from at the store" else "Store"
        "store_refund" -> if (parent) "Store refund to $to" else "Store refund"
        in tradeKinds -> {
            val verb = when (item.kind) {
                "trade_buy" -> "Bought"
                "trade_sell" -> "Sold"
                "short_open" -> "Shorted"
                "short_cover" -> "Covered"
                "margin_call" -> "Margin call"
                else -> "Closed out"
            }
            val who = if (parent) (item.from?.displayName ?: item.to?.displayName)?.let { "$it · " }.orEmpty() else ""
            "$who$verb ${item.memo.orEmpty()}".trim()
        }
        else -> when (item.direction) {
            "in" -> from
            "out" -> to
            else -> "$from → $to"
        }
    }
}

/** The row's note. Store refunds carry "Refund: <items>"; the title already says refund. */
private fun activityMemo(item: ActivityItem): String? =
    if (item.kind == "store_refund") item.memo?.removePrefix("Refund: ") else item.memo

/** A sell or cover's settled profit or loss: "Made $0.12" / "Lost $0.01". */
private fun activityPnl(item: ActivityItem): String? = item.pnlCents?.takeIf { it != 0L }?.let {
    (if (it > 0) "Made " else "Lost ") + money(kotlin.math.abs(it))
}

private val tradeKinds = setOf("trade_buy", "trade_sell", "short_open", "short_cover", "margin_call", "position_closeout")

/** The row's second line: its note and any trade result, or the date when it has neither. */
private fun activitySubtitle(item: ActivityItem): String {
    // Trades carry the symbol in the title; the result (or "Investing") goes here.
    if (item.kind in tradeKinds) {
        val label = activityPnl(item) ?: if (item.kind == "margin_call") "Short bought back" else "Investing"
        return "$label · ${featureDate(item.createdAt)}"
    }
    return listOfNotNull(activityMemo(item), activityPnl(item)).joinToString(" · ").ifEmpty { featureDate(item.createdAt) }
}

private fun activityAmount(item: ActivityItem): String = when (item.direction) {
    "in" -> "+" + money(item.amountCents)
    "out" -> "−" + money(item.amountCents)
    else -> money(item.amountCents)
}

private fun activityColor(item: ActivityItem) = when (item.direction) {
    "in" -> Cobalt.Gain
    "out" -> Cobalt.Loss
    else -> Cobalt.Text
}

@Composable
private fun MoneyEntry(app: AppModel, mode: MoneyMode, close: () -> Unit, complete: (WalletReceipt) -> Unit) {
    val action = remember { FeatureAction() }
    var editingRecipient by rememberSaveable { mutableStateOf(false) }
    var amount by rememberSaveable { mutableStateOf("0") }
    var recipientId by rememberSaveable { mutableStateOf<String?>(null) }
    var memo by rememberSaveable { mutableStateOf("") }
    var intent by rememberSaveable { mutableStateOf(newIdempotencyKey()) }
    val cents = decimalCents(amount) ?: 0
    val choices = app.home?.members.orEmpty().filter {
        it.membershipId != app.current?.membershipId && (!app.isParent || it.role == Role.KID)
    }

    val recipient = choices.firstOrNull { it.membershipId == recipientId }

    if (!editingRecipient) FeaturePage(mode.label, close) {
        Column(Modifier.fillMaxWidth().padding(vertical = 24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Display(money(cents), 56)
            if (mode == MoneyMode.PAY) Text("${money(app.home?.balances?.cashCents ?: 0)} available", color = Cobalt.Muted)
        }
        AmountPad(amount) { next ->
            if (amount != next) {
                amount = next
                intent = newIdempotencyKey()
            }
        }
        Pill("Continue", { editingRecipient = true }, enabled = cents > 0)
    } else FeaturePage(money(cents), { editingRecipient = false }, action) {
        SectionLabel(mode.recipientLabel)
        if (choices.isEmpty()) Panel { Text("No family members available yet.") }
        if (choices.isNotEmpty()) Panel {
            choices.forEach { person ->
                Box(Modifier.fillMaxWidth().clickable(enabled = !action.busy, role = SemanticRole.RadioButton) {
                    if (recipientId != person.membershipId) {
                        recipientId = person.membershipId
                        intent = newIdempotencyKey()
                    }
                }.padding(vertical = 4.dp)) {
                    FeatureRow(person.displayName, "$" + person.handle) {
                        RadioButton(selected = person == recipient, onClick = null)
                    }
                }
            }
        }
        Field(memo, { note ->
            if (!action.busy && memo != note) {
                memo = note
                intent = newIdempotencyKey()
            }
        }, "Note", singleLine = false)
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            listOf("👍", "🎉", "💙", "🍕", "✨").forEach { emoji ->
                SuggestionChip(onClick = {
                    if (!action.busy) {
                        memo = "$memo $emoji".trim()
                        intent = newIdempotencyKey()
                    }
                }, label = { Text(emoji) })
            }
        }
        FeatureButton(mode.recipientLabel + (recipient?.let { " ${it.displayName}" } ?: ""), action,
            recipient != null && cents > 0) {
            val person = recipient ?: return@FeatureButton
            val me = app.current ?: return@FeatureButton
            val note = memo.trim().ifEmpty { null }
            val key = intent
            val args = arrayOf("family_id" to me.familyId, "amount_cents" to cents, "memo" to note, "idempotency_key" to key)
            val result = if (mode == MoneyMode.REQUEST) {
                app.api.run("request_money", *args, "from_membership_id" to person.membershipId)
                MoneyResult()
            } else app.pins.withPin(me.membershipId, "${mode.label} ${person.displayName} ${money(cents)}") { pin ->
                if (mode == MoneyMode.CHARGE) app.api.call<MoneyResult>(
                    "charge", *args, "kid_membership_id" to person.membershipId, "pin" to pin,
                ) else app.api.call<MoneyResult>("pay", *args, "to_membership_id" to person.membershipId, "pin" to pin)
            }
            if (result != null) {
                app.refresh()
                complete(WalletReceipt("${mode.receiptLabel} ${person.displayName}", result.amountCents ?: cents, note))
            }
        }
    }
}

@Composable
internal fun AmountPad(amount: String, change: (String) -> Unit) {
    val haptics = LocalHapticFeedback.current
    listOf(listOf("1", "2", "3"), listOf("4", "5", "6"), listOf("7", "8", "9"), listOf(".", "0", "⌫")).forEach { row ->
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            row.forEach { digit ->
                TextButton(onClick = {
                    val candidate = when (digit) {
                        "⌫" -> amount.dropLast(1).ifEmpty { "0" }
                        "." -> if ('.' in amount) amount else "$amount."
                        else -> if (amount == "0") digit else amount + digit
                    }
                    if (candidate != amount && candidate.length <= 16 && decimalCents(candidate) != null) {
                        haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                        change(candidate)
                    }
                }, modifier = Modifier.weight(1f).heightIn(min = 50.dp)) {
                    Text(digit, style = MaterialTheme.typography.headlineSmall, color = Cobalt.Text)
                }
            }
        }
    }
}

@Composable
private fun ReceiptPage(receipt: WalletReceipt, close: () -> Unit) {
    var visible by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { visible = true }
    FeaturePage("Receipt", close) {
        Spacer(Modifier.height(24.dp))
        AnimatedVisibility(visible, Modifier.align(Alignment.CenterHorizontally)) {
            Box(Modifier.size(68.dp).background(Cobalt.Gain.copy(alpha = .15f), CircleShape),
                contentAlignment = Alignment.Center) {
                Text("✓", color = Cobalt.Gain, style = MaterialTheme.typography.headlineLarge)
            }
        }
        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Display(money(receipt.amount), 52)
            Text(receipt.title, color = Cobalt.Muted)
            receipt.memo?.let { Text(it) }
        }
        Spacer(Modifier.height(24.dp))
        Pill("Done", close)
    }
}

@Composable
private fun SavingsScreen(app: AppModel, close: () -> Unit) {
    var direction by rememberSaveable { mutableStateOf<String?>(null) }
    val home = app.home
    val balances = home?.balances
    val rate = home?.family?.savingsRateBps ?: 0
    val cash = balances?.cashCents ?: 0
    val savings = balances?.savingsCents ?: 0
    val accrued = balances?.interestAccruedThisMonth?.content?.toBigDecimalOrNull()
        ?.setScale(0, RoundingMode.FLOOR)?.toLong() ?: 0L
    if (direction == null) FeaturePage("Savings", close) {
        Panel {
            RollingMoney(savings, 52)
            Text(if (rate > 0) "Earning ${rate(rate)} a year, paid monthly" else "Your parents haven't set an interest rate yet",
                color = if (rate > 0) Cobalt.Gain else Cobalt.Muted)
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Pill("Add", { direction = "in" }, Modifier.weight(1f))
                Pill("Move out", { direction = "out" }, Modifier.weight(1f), secondary = true)
            }
        }
        Panel { FeatureRow("This month", "Interest so far") { Text(money(accrued)) } }
        Panel { FeatureRow("Cash", "Ready to spend") { Text(money(cash)) } }
        Text("Interest grows every day and lands in Savings at the start of each month.", color = Cobalt.Muted)
    } else key(direction) {
        val inbound = direction == "in"
        val action = remember { FeatureAction() }
        var amount by rememberSaveable { mutableStateOf("") }
        var intent by rememberSaveable { mutableStateOf(newIdempotencyKey()) }
        val cents = decimalCents(amount) ?: 0
        FeaturePage(if (inbound) "Add to Savings" else "Move to Cash", { direction = null }, action) {
            Text(if (inbound) "From your ${money(cash)} cash." else "From your ${money(savings)} savings.")
            FeatureInput(amount, { next ->
                if (!action.busy && amount != next) {
                    amount = next
                    intent = newIdempotencyKey()
                }
            }, "Amount", KeyboardType.Decimal)
            FeatureButton("Move ${money(cents)}", action, cents > 0) {
                val me = app.current ?: return@FeatureButton
                val args = arrayOf("family_id" to me.familyId, "amount_cents" to cents, "idempotency_key" to intent)
                val done = if (inbound) {
                    app.api.run("move_to_savings", *args)
                    true
                } else app.pins.withPin(me.membershipId, "Move ${money(cents)} to Cash") { pin ->
                    app.api.run("move_from_savings", *args, "pin" to pin)
                    true
                }
                if (done == true) {
                    app.refresh()
                    direction = null
                }
            }
        }
    }
}
