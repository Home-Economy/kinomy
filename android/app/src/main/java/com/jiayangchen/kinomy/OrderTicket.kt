package com.jiayangchen.kinomy

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role as SemanticRole
import androidx.compose.ui.unit.dp
import java.math.BigDecimal
import java.math.RoundingMode
import java.util.Locale

private val percents = listOf(25, 50, 100)

/**
 * Order entry: size in dollars, shares or a share of Max (the server sizes
 * those), market / limit / stop, optional auto-sell and loss limit on a buy or
 * short, an estimate, Review, then the trading unlock (one PIN for 15
 * minutes). The idempotency key belongs to the reviewed order, so retrying the
 * same review can't place it twice.
 */
@Composable
internal fun OrderTicketPage(app: AppModel, instrument: InstrumentDetail, side: OrderSide, portfolio: Portfolio, close: () -> Unit) {
    val action = remember { FeatureAction() }
    var dollarsMode by remember { mutableStateOf(true) }
    var type by remember { mutableStateOf(OrderType.MARKET) }
    var amountText by remember { mutableStateOf("") }
    var qtyText by remember { mutableStateOf("") }
    var priceText by remember { mutableStateOf("") }
    var sizePct by remember { mutableStateOf<Int?>(null) }
    var tpOn by remember { mutableStateOf(false) }
    var slOn by remember { mutableStateOf(false) }
    var tpText by remember { mutableStateOf("") }
    var slText by remember { mutableStateOf("") }
    var reviewing by remember { mutableStateOf(false) }
    var reviewKey by remember { mutableStateOf(newIdempotencyKey()) }
    var placed by remember { mutableStateOf<Order?>(null) }

    val symbol = instrument.symbol
    val isCrypto = instrument.isCrypto
    val dollarsAllowed = (side == OrderSide.BUY || side == OrderSide.SELL) && instrument.fractionable
    val dollars = dollarsAllowed && dollarsMode
    // Stock shorts are whole shares; coins short and cover in fractions like buys.
    val wholeOnly = (!isCrypto && (side == OrderSide.SHORT || side == OrderSide.COVER)) || !instrument.fractionable
    val unit = if (isCrypto) "coins" else "shares"
    // Buys and shorts open a position, so they can carry exits.
    val isEntry = side == OrderSide.BUY || side == OrderSide.SHORT
    val entryLong = side == OrderSide.BUY

    val cents = decimalCents(amountText) ?: 0L
    val qty = Market.decimal(qtyText, if (wholeOnly) 0 else 8)
    val price = Market.decimal(priceText)
    LivePrices(app, listOf(symbol))
    val lastPrice = app.prices[symbol]?.price ?: instrument.price
    val refPrice = if (type == OrderType.MARKET) lastPrice else price
    val maxSize = instrument.max?.get(side)

    val tp = if (isEntry && tpOn) Market.decimal(tpText) else null
    val sl = if (isEntry && slOn) Market.decimal(slText) else null

    // The size a % chip stands for, from the server's Max preview (the server sizes it for real).
    val pctCents: Long? = sizePct?.let { pct -> maxSize?.amountCents?.let { it * pct / 100 } }
    val pctQty: BigDecimal? = sizePct?.let { pct ->
        if (maxSize?.amountCents != null) null
        else maxSize?.quantity?.multiply(BigDecimal(pct))?.divide(BigDecimal(100))
            ?.setScale(if (wholeOnly) 0 else 8, RoundingMode.DOWN)
    }

    val estimate: Long? = when {
        sizePct != null -> pctCents ?: if (pctQty != null && refPrice != null) Market.cents(pctQty, refPrice) else null
        dollars -> cents.takeIf { it > 0 }
        qty != null && refPrice != null -> Market.cents(qty, refPrice)
        else -> null
    }

    val sizeOK = when {
        sizePct != null -> maxSize != null
        dollars -> cents >= 100
        qty == null -> false
        // Crypto shorts have a $1 minimum, like dollar orders.
        isCrypto && side == OrderSide.SHORT && estimate != null -> estimate >= 100
        else -> true
    }

    val sizeHint: String? = when {
        sizePct != null -> null
        dollars && cents in 1L..99L -> "Minimum order is $1.00."
        isCrypto && side == OrderSide.SHORT && qty != null && estimate != null && estimate < 100 -> "Crypto shorts have a $1.00 minimum."
        dollars && maxSize?.amountCents != null && cents > maxSize.amountCents -> "That's more than you can invest right now."
        !dollars && maxSize?.quantity != null && qty != null && qty > maxSize.quantity ->
            if (side == OrderSide.SELL || side == OrderSide.COVER) "That's more than your position."
            else "That's more than you can invest right now."
        else -> null
    }

    val exitError: String? = if (!isEntry || refPrice == null) null else when {
        tp != null && (if (entryLong) tp <= refPrice else tp >= refPrice) ->
            if (entryLong) "Auto-sell has to be above the price." else "Auto-sell has to be below the price for a short."
        sl != null && (if (entryLong) sl >= refPrice else sl <= refPrice) ->
            if (entryLong) "Loss limit has to be below the price." else "Loss limit has to be above the price for a short."
        else -> null
    }
    val exitsOK = !isEntry || ((!tpOn || tp != null) && (!slOn || sl != null) && exitError == null)
    val tradingOff = !portfolio.controls.tradingEnabled && isEntry
    // Exits on a new buy or short replace the position's current ones.
    val replacesExits = instrument.position?.exits?.takeIf { isEntry && (tpOn || slOn) && !it.isEmpty }
    val valid = instrument.tradable && sizeOK && (type == OrderType.MARKET || price != null) && exitsOK && !tradingOff

    // Fills and cancels arrive as realtime events.
    LaunchedEffect(app.tradingVersion) {
        val current = placed ?: return@LaunchedEffect
        if (!current.isOpen) return@LaunchedEffect
        runCatching { app.api.call<OrdersPage>("orders", "family_id" to app.familyId, "limit" to 20) }
            .getOrNull()?.orders?.firstOrNull { it.id == current.id }?.let { placed = it }
    }

    val back: () -> Unit = {
        if (reviewing && placed == null) {
            reviewing = false
        } else {
            close()
        }
    }
    FeaturePage("${side.label} $symbol", back, action) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text("${Market.price(lastPrice)} · Buying power ${money(portfolio.buyingPowerCents)}", color = Cobalt.Muted)
                instrument.position?.let { pos ->
                    Text("${if (pos.isShort) "Short" else "You own"} ${Market.qty(pos.quantity)} $unit", color = Cobalt.Muted)
                }
            }
            UnlockChip(app)
        }

        val done = placed
        when {
            done != null -> {
                Panel {
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
                        when (done.status) {
                            "open" -> CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp)
                            "filled" -> Text("✓", color = Cobalt.Gain, style = MaterialTheme.typography.titleLarge)
                            else -> Text("✕", color = Cobalt.Muted, style = MaterialTheme.typography.titleLarge)
                        }
                        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            Text(if (done.isOpen) (if (done.type == "market") "Filling…" else "Order placed") else OrderText.status(done),
                                style = MaterialTheme.typography.titleMedium)
                            Text("${OrderText.side(done)} ${OrderText.size(done)} ${done.symbol} · ${OrderText.terms(done)}",
                                color = Cobalt.Muted)
                            done.takeProfitPrice?.let { Text("Auto-sell ${Market.price(it)}", color = Cobalt.Gain) }
                            done.stopLossPrice?.let { Text("Loss limit ${Market.price(it)}", color = Cobalt.Loss) }
                        }
                    }
                }
                Pill("Done", close)
            }
            reviewing -> {
                val size = sizePct?.let { if (it == 100) "the max" else "$it% of the max" }
                    ?: if (dollars) money(cents) else "${Market.qty(qty)} $unit"
                val details = buildList {
                    add(when (type) {
                        OrderType.MARKET -> "At the market price."
                        OrderType.LIMIT -> "Limit ${Market.price(price)}. Open up to 30 days."
                        OrderType.STOP -> "Stop ${Market.price(price)}. Open up to 30 days."
                    })
                    estimate?.let { add("About ${money(it)}.") }
                    if (sizePct != null) add("The exact size is worked out when the order is placed.")
                    tp?.let { add("Auto-sell at ${Market.price(it)}.") }
                    sl?.let { add("Loss limit at ${Market.price(it)}.") }
                    if (side == OrderSide.SHORT) add("Half the value is held as margin. If the price climbs too far, it's bought back automatically.")
                    if (!isCrypto && type == OrderType.MARKET) add("Stock orders fill when the market is open.")
                }.joinToString(" ")
                Panel {
                    SectionLabel("Review")
                    Text("${side.label} $size of $symbol", style = MaterialTheme.typography.titleLarge)
                    Text(details, color = Cobalt.Muted)
                }
                FeatureButton("Place order", action) {
                    val order = app.tradeUnlock.withAuth(app) { token ->
                        app.api.call<OrderPlaced>(
                            "place_order",
                            "family_id" to app.familyId,
                            "symbol" to symbol,
                            "side" to side.wire,
                            "type" to type.wire,
                            "amount_cents" to (if (sizePct == null && dollars) cents else null),
                            "quantity" to (if (sizePct == null && !dollars) qty?.let(Market::apiString) else null),
                            "size_pct" to sizePct,
                            "limit_price" to (if (type == OrderType.LIMIT) price?.let(Market::apiString) else null),
                            "stop_price" to (if (type == OrderType.STOP) price?.let(Market::apiString) else null),
                            "take_profit_price" to tp?.let(Market::apiString),
                            "stop_loss_price" to sl?.let(Market::apiString),
                            "unlock_token" to token,
                            "idempotency_key" to reviewKey,
                        ).order
                    } ?: return@FeatureButton
                    placed = order
                    app.tradingChanged()
                    app.refresh()
                }
                FeatureButtonSecondary("Edit", action) { reviewing = false }
            }
            else -> {
                if (dollarsAllowed) {
                    Segmented(listOf(true to "Dollars", false to (if (isCrypto) "Coins" else "Shares")), dollarsMode, { dollarsMode = it })
                }
                val pctPlaceholder = sizePct?.let { pct ->
                    val label = if (pct == 100) "Max" else "$pct%"
                    when {
                        pctCents != null -> "$label ≈ ${String.format(Locale.US, "%.2f", pctCents / 100.0)}"
                        pctQty != null -> "$label ≈ ${Market.qty(pctQty)}"
                        else -> label
                    }
                } ?: "0"
                if (dollars) {
                    DecimalField(amountText, { amountText = it; if (it.isNotEmpty()) { sizePct = null } }, "Amount",
                        pctPlaceholder, dollars = true,
                        hint = sizeHint ?: if (sizePct == null) "At least $1." else null, hintIsError = sizeHint != null)
                } else {
                    DecimalField(qtyText, { qtyText = it; if (it.isNotEmpty()) { sizePct = null } }, if (isCrypto) "Coins" else "Shares",
                        pctPlaceholder,
                        hint = sizeHint ?: if (wholeOnly && sizePct == null) "Whole shares only." else null,
                        hintIsError = sizeHint != null)
                }
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    percents.forEach { pct ->
                        val on = sizePct == pct
                        val enabled = maxSize != null
                        Box(
                            Modifier.weight(1f).heightIn(min = 38.dp)
                                .background(if (on) Cobalt.Accent else Cobalt.Surface, CircleShape)
                                .clickable(enabled = enabled, role = SemanticRole.Button) {
                                    amountText = ""
                                    qtyText = ""
                                    sizePct = if (on) null else pct
                                },
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(if (pct == 100) "Max" else "$pct%",
                                color = when {
                                    !enabled -> Cobalt.Muted.copy(alpha = .4f)
                                    on -> Color.White
                                    else -> Cobalt.Text
                                },
                                style = MaterialTheme.typography.labelLarge)
                        }
                    }
                }
                Segmented(OrderType.entries.map { it to it.label }, type, { next ->
                    type = next
                    if (next != OrderType.MARKET && priceText.isEmpty() && lastPrice != null) {
                        priceText = Market.priceText(lastPrice)
                    }
                })
                if (type != OrderType.MARKET) {
                    val buying = side == OrderSide.BUY || side == OrderSide.COVER
                    DecimalField(priceText, { priceText = it }, if (type == OrderType.LIMIT) "Limit price" else "Stop price",
                        dollars = true, hint = if (type == OrderType.LIMIT) {
                            if (buying) "Fills at this price or lower." else "Fills at this price or higher."
                        } else {
                            if (buying) "Becomes a market order at or above this price." else "Becomes a market order at or below this price."
                        })
                }
                if (isEntry) {
                    SectionLabel("Exits")
                    ExitToggle("Auto-sell", tpOn, tpText, { on ->
                        tpOn = on
                        if (on && tpText.isEmpty() && refPrice != null) {
                            tpText = Market.priceText(refPrice, if (entryLong) 0.1 else -0.1)
                        }
                    }, { tpText = it }, if (entryLong) "Sells when the price climbs here." else "Buys back when the price drops here.")
                    ExitToggle("Loss limit", slOn, slText, { on ->
                        slOn = on
                        if (on && slText.isEmpty() && refPrice != null) {
                            slText = Market.priceText(refPrice, if (entryLong) -0.05 else 0.05)
                        }
                    }, { slText = it }, if (entryLong) "Sells if the price falls here." else "Buys back if the price climbs here.")
                    exitError?.let { Text(it, color = Cobalt.Loss) }
                }
                Panel {
                    StatRow(if (side == OrderSide.SELL || side == OrderSide.SHORT) "Estimated proceeds" else "Estimated cost",
                        estimate?.let(::money) ?: "—")
                    if (side == OrderSide.SHORT) StatRow("Margin held", estimate?.let { money((it + 1) / 2) } ?: "—")
                }
                replacesExits?.let { ex ->
                    val parts = listOfNotNull(
                        ex.stopLoss?.let { "loss limit ${Market.price(it.price)}" },
                        ex.takeProfit?.let { "auto-sell ${Market.price(it.price)}" },
                    )
                    Text("This replaces your current ${parts.joinToString(" and ")}.",
                        Modifier.fillMaxWidth().background(Cobalt.Caramel.copy(alpha = .12f), RoundedCornerShape(12.dp))
                            .padding(horizontal = 12.dp, vertical = 8.dp),
                        color = Cobalt.Caramel)
                }
                if (tradingOff) Text("Trading is turned off for you. You can still sell and cover.", color = Cobalt.Muted)
                Pill("Review", {
                    action.error = null
                    reviewKey = newIdempotencyKey()
                    reviewing = true
                }, enabled = valid)
            }
        }
    }
}
