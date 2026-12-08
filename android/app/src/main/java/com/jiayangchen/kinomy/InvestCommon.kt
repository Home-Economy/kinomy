package com.jiayangchen.kinomy

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.draw.drawBehind
import androidx.compose.animation.animateContentSize
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.Role as SemanticRole
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import java.math.BigDecimal
import java.math.MathContext
import java.math.RoundingMode
import java.text.DecimalFormat
import java.text.DecimalFormatSymbols
import java.time.Instant
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.roundToInt
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * Formatting and display-only math for trading. Prices and quantities are
 * BigDecimal; values shown from live prices are estimates (the server's
 * numbers are the record).
 */
internal object Market {
    private val qtyFormat = ThreadLocal.withInitial {
        DecimalFormat("#,##0.########", DecimalFormatSymbols(Locale.US))
    }
    private val scrubTime = DateTimeFormatter.ofPattern("MMM d, h:mm a")
    private val apiDecimal = Regex("""^\d{1,12}(\.\d*)?$""")

    /** "$231.40"; coins under a dollar keep 4 significant digits ("$0.05703"). */
    fun price(d: BigDecimal?): String {
        if (d == null) return "—"
        if (d.abs() >= BigDecimal.ONE) return money(d.setScale(2, RoundingMode.HALF_UP).movePointRight(2).toLong())
        if (d.signum() == 0) return "$0.00"
        return "$" + d.round(MathContext(4, RoundingMode.HALF_UP)).stripTrailingZeros().toPlainString()
    }

    /** "0.0216076", "4", "1,250". */
    fun qty(d: BigDecimal?): String = d?.let { qtyFormat.get()!!.format(it.abs()) } ?: "0"

    /** A decimal string the API accepts ("12.5"), never with grouping or exponents. */
    fun apiString(d: BigDecimal): String = d.stripTrailingZeros().toPlainString()

    /** Parses what the member typed ("12.50") into a BigDecimal with at most [places] decimals. */
    fun decimal(text: String, places: Int = 8): BigDecimal? {
        val t = text.trim().replace(',', '.')
        if (!apiDecimal.matches(t)) return null
        val decimals = t.substringAfter('.', "").length
        if (decimals > places) return null
        val d = runCatching { BigDecimal(t) }.getOrNull() ?: return null
        return d.takeIf { it.signum() > 0 }
    }

    fun changePct(price: BigDecimal?, prev: BigDecimal?): Double? {
        if (price == null || prev == null || prev.signum() <= 0) return null
        return (price - prev).divide(prev, MathContext.DECIMAL64).toDouble() * 100
    }

    fun pct(p: Double?): String = p?.let { String.format(Locale.US, "%s%.2f%%", if (it > 0) "+" else "", it) }.orEmpty()

    /** "+3.25%" from basis points. */
    fun bps(bps: Int?): String = bps?.let { String.format(Locale.US, "%s%.2f%%", if (it > 0) "+" else "", it / 100.0) } ?: "—"

    fun tone(n: Double?): Color = when {
        n == null -> Cobalt.Muted
        n > 0 -> Cobalt.Gain
        n < 0 -> Cobalt.Loss
        else -> Cobalt.Muted
    }

    fun tone(n: Long): Color = tone(n.toDouble())

    fun signed(cents: Long): String = (if (cents > 0) "+" else "") + money(cents)

    /** Cents for quantity × price, rounded to the nearest cent (display only). */
    fun cents(qty: BigDecimal, price: BigDecimal): Long =
        (qty * price).movePointRight(2).setScale(0, RoundingMode.HALF_UP).toLong()

    /** A price as text for a price field: to the cent, or 6 places under $1. */
    fun priceText(d: BigDecimal): String =
        apiString(d.setScale(if (d.abs() < BigDecimal.ONE) 6 else 2, RoundingMode.HALF_UP))

    /** [d] moved by a fraction (0.1 = 10% higher), as price-field text. */
    fun priceText(d: BigDecimal, movedBy: Double): String = priceText(d * (BigDecimal.ONE + BigDecimal(movedBy.toString())))

    /**
     * A position's change today at a live price. Shares held since before today
     * move from the previous close; shares opened today move from their fill.
     */
    private fun dayChange(p: Position, px: BigDecimal): Long {
        val qty = p.quantity ?: return p.dayChangeCents
        val base = p.dayBaseQuantity ?: return p.dayChangeCents
        val fresh = p.dayNewQuantity ?: return p.dayChangeCents
        val paid = p.dayNewCents ?: return p.dayChangeCents
        // No previous close yet (a coin's first day) is no change, not a move from 0.
        val move = p.prevClose?.let { if (it.signum() > 0) cents(base, px - it) else 0L } ?: 0L
        return if (qty.signum() > 0) move + cents(fresh, px) - paid else -move + paid - cents(fresh, px)
    }

    data class Live(val value: Long, val gain: Long, val day: Long)

    /** A position's value, gain and day change at a live price. */
    fun live(p: Position, price: BigDecimal?): Live {
        val px = price ?: p.price
        val qty = p.quantity
        if (px == null || qty == null) return Live(p.valueCents, p.gainCents, p.dayChangeCents)
        val day = dayChange(p, px)
        if (qty.signum() > 0) {
            val value = cents(qty, px)
            return Live(value, value - p.costBasisCents, day)
        }
        val gain = p.entryValueCents - cents(qty.abs(), px)
        return Live(maxOf(p.marginCents + gain, 0L), gain, day)
    }

    fun time(iso: String): String = runCatching {
        OffsetDateTime.parse(iso).atZoneSameInstant(ZoneId.systemDefault()).format(scrubTime)
    }.getOrDefault(iso)

    fun time(epochSeconds: Long): String =
        Instant.ofEpochSecond(epochSeconds).atZone(ZoneId.systemDefault()).format(scrubTime)
}

/**
 * One PIN unlocks trading for 15 minutes (api.unlock_trading). Trading calls
 * carry the unlock token instead of the PIN. The token lives in memory only,
 * so quitting the app locks trading again.
 */
class TradeUnlock {
    data class Token(val familyId: String, val membershipId: String, val value: String, val expiresAt: Long)

    var token by mutableStateOf<Token?>(null)
        private set

    /** When the unlock for this member runs out (epoch millis), or null while locked. */
    fun expiresAt(me: MembershipSummary?): Long? {
        val t = token ?: return null
        if (me == null || t.familyId != me.familyId || t.membershipId != me.membershipId) return null
        return t.expiresAt.takeIf { it > System.currentTimeMillis() }
    }

    /**
     * Runs a trading call with the unlock token, asking for the PIN first when
     * there is none (or the server says it ran out). Null when the PIN was cancelled.
     */
    suspend fun <T> withAuth(
        app: AppModel,
        title: String = "Unlock trading for 15 minutes",
        call: suspend (String) -> T,
    ): T? {
        val me = app.current ?: return null
        val live = token
        if (expiresAt(me) != null && live != null) {
            try {
                return call(live.value)
            } catch (e: ApiError) {
                if (e.code != "unlock_expired") throw e
                token = null
            }
        }
        val unlocked = app.pins.withPin(me.membershipId, title) { pin ->
            app.api.call<TradingUnlocked>("unlock_trading", "family_id" to me.familyId, "pin" to pin)
        } ?: return null
        val expires = runCatching { OffsetDateTime.parse(unlocked.expiresAt).toInstant().toEpochMilli() }
            .getOrDefault(System.currentTimeMillis() + 15 * 60_000L)
        token = Token(me.familyId, me.membershipId, unlocked.unlockToken, expires)
        return call(unlocked.unlockToken)
    }

    /** Locks now; the next trade asks for the PIN again. */
    suspend fun lock(api: ApiClient) {
        val current = token ?: return
        token = null
        runCatching { api.run("lock_trading", "family_id" to current.familyId, "unlock_token" to current.value) }
    }

    fun forget() {
        token = null
    }
}

/** Subscribes to live prices for these symbols while this is on screen. */
@Composable
internal fun LivePrices(app: AppModel, symbols: List<String>) {
    val familyId = app.familyId
    val list = symbols.distinct().sorted()
    DisposableEffect(familyId, list.joinToString(",")) {
        if (familyId.isNotEmpty() && list.isNotEmpty()) app.subscribePrices(familyId, list)
        onDispose { if (familyId.isNotEmpty() && list.isNotEmpty()) app.unsubscribePrices(familyId, list) }
    }
}

/** "12:40" with an open lock while trading is unlocked (tap to lock), or a quiet "Locked". */
@Composable
internal fun UnlockChip(app: AppModel) {
    val expires = app.tradeUnlock.expiresAt(app.current)
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(expires) {
        while (expires != null) {
            now = System.currentTimeMillis()
            if (now >= expires) break
            delay(1_000)
        }
    }
    val scope = rememberCoroutineScope()
    val left = expires?.let { ((it - now + 999) / 1000).toInt() } ?: 0
    if (left > 0) {
        Text(
            "🔓 %d:%02d".format(left / 60, left % 60),
            Modifier.background(Cobalt.Gain.copy(alpha = .14f), CircleShape)
                .clickable(role = SemanticRole.Button) {
                    scope.launch { app.tradeUnlock.lock(app.api) }
                }
                .padding(horizontal = 10.dp, vertical = 5.dp),
            color = Cobalt.Gain, style = MaterialTheme.typography.labelMedium,
        )
    } else {
        Text(
            "🔒 Locked",
            Modifier.background(Cobalt.Surface2, CircleShape).padding(horizontal = 10.dp, vertical = 5.dp),
            color = Cobalt.Muted, style = MaterialTheme.typography.labelMedium,
        )
    }
}

/** A titled card of rows. */
@Composable
internal fun InvestSection(title: String, content: @Composable ColumnScope.() -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        SectionLabel(title)
        Panel(content = content)
    }
}

@Composable
internal fun StatRow(label: String, value: String, tone: Color = Cobalt.Text) {
    Row(Modifier.fillMaxWidth().heightIn(min = 32.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(label, color = Cobalt.Muted, modifier = Modifier.weight(1f))
        Text(value, color = tone, fontWeight = FontWeight.SemiBold)
    }
}

/** A row of choices, one selected. */
@Composable
internal fun <T> Segmented(options: List<Pair<T, String>>, selected: T, onSelect: (T) -> Unit, enabled: Boolean = true) {
    Row(
        Modifier.fillMaxWidth().background(Cobalt.Surface, RoundedCornerShape(50)).padding(4.dp),
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        options.forEach { (value, label) ->
            val on = value == selected
            Box(
                Modifier.weight(1f).heightIn(min = 36.dp)
                    .background(if (on) Cobalt.Surface2 else Color.Transparent, RoundedCornerShape(50))
                    .clickable(enabled = enabled, role = SemanticRole.Tab) { onSelect(value) },
                contentAlignment = Alignment.Center,
            ) {
                Text(label, color = if (on) Cobalt.Text else Cobalt.Muted, style = MaterialTheme.typography.labelLarge)
            }
        }
    }
}

/** A symbol: name, live price and day change. */
@Composable
internal fun QuoteRowView(app: AppModel, row: QuoteRow, onClick: () -> Unit) {
    val live = app.prices[row.symbol]
    val px = live?.price ?: row.price
    val pct = Market.changePct(px, live?.prevClose ?: row.prevClose)
    Row(
        Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = SemanticRole.Button, onClick = onClick),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Column(Modifier.weight(1f)) {
            Text(row.symbol, style = MaterialTheme.typography.titleMedium)
            Text(row.name, color = Cobalt.Muted, style = MaterialTheme.typography.bodyMedium, maxLines = 1)
        }
        Column(horizontalAlignment = Alignment.End) {
            RollingNumber(Market.price(px), px?.toDouble() ?: 0.0, MaterialTheme.typography.titleMedium, pulse = true)
            Text(Market.pct(pct), color = Market.tone(pct), style = MaterialTheme.typography.labelMedium)
        }
    }
}

/** A holding: symbol, size, live value and gain. */
@Composable
internal fun PositionRow(app: AppModel, pos: Position, onClick: (() -> Unit)? = null) {
    val live = Market.live(pos, app.prices[pos.symbol]?.price)
    Row(
        Modifier.fillMaxWidth().heightIn(min = 48.dp)
            .then(if (onClick != null) Modifier.clickable(role = SemanticRole.Button, onClick = onClick) else Modifier),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(pos.symbol + if (pos.isShort) " · Short" else "", style = MaterialTheme.typography.titleMedium)
            Text("${Market.qty(pos.quantity)} ${if (pos.isCrypto) "coins" else "shares"}",
                color = Cobalt.Muted, style = MaterialTheme.typography.bodyMedium)
        }
        Column(horizontalAlignment = Alignment.End) {
            RollingNumber(money(live.value), live.value.toDouble(), MaterialTheme.typography.titleMedium, pulse = true)
            Text(Market.signed(live.gain), color = Market.tone(live.gain), style = MaterialTheme.typography.labelMedium)
        }
    }
}

internal object OrderText {
    fun size(o: Order): String = o.amountCents?.let(::money)
        ?: "${Market.qty(o.quantity)} ${if (o.isCrypto) "coins" else "sh"}"

    fun terms(o: Order): String {
        if (o.status == "filled") return "at ${Market.price(o.fillPrice)}" + (o.fillCents?.let { " · ${money(it)}" } ?: "")
        return when (o.type) {
            "limit" -> "limit ${Market.price(o.limitPrice)}"
            "stop" -> "stop ${Market.price(o.stopPrice)}"
            else -> "market"
        }
    }

    fun status(o: Order): String = when (o.status) {
        "open" -> if (o.type == "market") "Filling…" else "Open"
        "filled" -> "Filled"
        "canceled" -> if (o.cancelReason == "margin_call") "Margin call" else "Canceled"
        "expired" -> "Expired"
        else -> o.status.replaceFirstChar { it.uppercase() }
    }

    fun side(o: Order): String = o.side.replaceFirstChar { it.uppercase() }
}

/** One order: side, size, symbol, price terms and status. */
@Composable
internal fun OrderRowView(order: Order, trailing: @Composable (() -> Unit)? = null) {
    val buying = order.side == "buy" || order.side == "cover"
    Row(
        Modifier.fillMaxWidth().heightIn(min = 48.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(OrderText.side(order), Modifier.width(48.dp), color = if (buying) Cobalt.Gain else Cobalt.Loss,
            style = MaterialTheme.typography.titleSmall)
        Column(Modifier.weight(1f)) {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                Text("${order.symbol} · ${OrderText.size(order)}", style = MaterialTheme.typography.bodyLarge)
                order.exitRole?.let { role ->
                    val tp = role == "take_profit"
                    val tint = if (tp) Cobalt.Gain else Cobalt.Loss
                    Text(if (tp) "Auto-sell" else "Loss limit",
                        Modifier.background(tint.copy(alpha = .15f), CircleShape).padding(horizontal = 7.dp, vertical = 2.dp),
                        color = tint, style = MaterialTheme.typography.labelSmall)
                }
            }
            Text("${OrderText.terms(order)} · ${Market.time(order.filledAt ?: order.placedAt)}",
                color = Cobalt.Muted, style = MaterialTheme.typography.bodyMedium, maxLines = 1)
        }
        Text(OrderText.status(order), style = MaterialTheme.typography.labelMedium, color = when (order.status) {
            "filled" -> Cobalt.Gain
            "open" -> Cobalt.AccentText
            else -> Cobalt.Muted
        })
        trailing?.invoke()
    }
}

/** A price or amount field with an optional "$" prefix and hint. */
@Composable
internal fun DecimalField(
    value: String,
    onChange: (String) -> Unit,
    label: String,
    placeholder: String = "0",
    dollars: Boolean = false,
    hint: String? = null,
    hintIsError: Boolean = false,
) {
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        OutlinedTextField(
            value = value,
            onValueChange = { next -> if (next.length <= 21) onChange(next.filter { it.isDigit() || it == '.' || it == ',' }) },
            label = { Text(label) },
            placeholder = { Text(placeholder) },
            prefix = if (dollars) ({ Text("$", color = Cobalt.Muted) }) else null,
            modifier = Modifier.fillMaxWidth(),
            singleLine = true,
            shape = RoundedCornerShape(16.dp),
            textStyle = MaterialTheme.typography.titleLarge,
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal),
        )
        hint?.let { Text(it, color = if (hintIsError) Cobalt.Loss else Cobalt.Muted, style = MaterialTheme.typography.bodyMedium) }
    }
}

@Composable
internal fun RangePicker(ranges: List<String>, selected: String, onSelect: (String) -> Unit) {
    Segmented(ranges.map { it to it }, selected, onSelect)
}

/**
 * A scrubbable line: drag across it to see a point (reported by index, null
 * on release). Green when up over the range, red when down.
 */
@Composable
internal fun ScrubChart(values: List<Double>, height: Dp, onScrub: (Int?) -> Unit) {
    var selected by remember { mutableStateOf<Int?>(null) }
    val latestValues by rememberUpdatedState(values)
    val latestScrub by rememberUpdatedState(onScrub)
    val up = (values.lastOrNull() ?: 0.0) >= (values.firstOrNull() ?: 0.0)
    val color = if (up) Cobalt.Gain else Cobalt.Loss
    Canvas(
        Modifier.fillMaxWidth().height(height).pointerInput(Unit) {
            fun indexAt(x: Float): Int? {
                val n = latestValues.size
                if (n < 2) return null
                return ((x / size.width) * (n - 1)).roundToInt().coerceIn(0, n - 1)
            }
            fun update(x: Float) {
                val i = indexAt(x)
                if (i != selected) {
                    selected = i
                    latestScrub(i)
                }
            }
            awaitEachGesture {
                val down = awaitFirstDown()
                down.consume()
                update(down.position.x)
                while (true) {
                    val change = awaitPointerEvent().changes.firstOrNull() ?: break
                    if (!change.pressed) break
                    change.consume()
                    update(change.position.x)
                }
                selected = null
                latestScrub(null)
            }
        },
    ) {
        if (values.size < 2) return@Canvas
        val min = values.min()
        val max = values.max()
        val span = (max - min).takeIf { it > 0 } ?: 1.0
        val stepX = size.width / (values.size - 1)
        fun y(v: Double) = (size.height * 0.95 - (v - min) / span * size.height * 0.9).toFloat()
        val path = Path()
        values.forEachIndexed { i, v -> if (i == 0) path.moveTo(0f, y(v)) else path.lineTo(i * stepX, y(v)) }
        drawPath(path, color, style = Stroke(2.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
        selected?.takeIf { it in values.indices }?.let { i ->
            val x = i * stepX
            drawLine(Cobalt.Muted.copy(alpha = .5f), Offset(x, 0f), Offset(x, size.height), 1.dp.toPx())
            drawCircle(color, 4.dp.toPx(), Offset(x, y(values[i])))
        }
    }
}

/** The investing value over time, scrubbable. */
@Composable
internal fun PortfolioChart(app: AppModel, kidId: String? = null, onScrub: (PortfolioHistory.Point?) -> Unit = {}) {
    var range by remember { mutableStateOf("1D") }
    var points by remember { mutableStateOf<List<PortfolioHistory.Point>>(emptyList()) }
    LaunchedEffect(range, app.tradingVersion, kidId) {
        runCatching {
            app.api.call<PortfolioHistory>("portfolio_history", "family_id" to app.familyId, "kid_id" to kidId, "range" to range)
        }.onSuccess { points = it.points }
    }
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        ScrubChart(points.map { it.valueCents.toDouble() }, 160.dp) { i -> onScrub(i?.let(points::getOrNull)) }
        RangePicker(listOf("1D", "1W", "1M", "1Y", "ALL"), range) { range = it }
    }
}

/** A symbol's closes over a range; the live price extends the line. */
@Composable
internal fun PriceChart(app: AppModel, symbol: String, onScrub: (Pair<BigDecimal, String>?) -> Unit = {}) {
    var range by remember { mutableStateOf("1D") }
    var bars by remember { mutableStateOf<List<Pair<Long, BigDecimal>>>(emptyList()) }
    var failed by remember { mutableStateOf(false) }
    LaunchedEffect(symbol, range) {
        runCatching { app.api.marketBars(app.familyId, symbol, range) }
            .onSuccess { list ->
                bars = list.mapNotNull { b -> b.c?.let { b.t to it } }
                failed = false
            }
            .onFailure {
                if (it is CancellationException) throw it
                bars = emptyList()
                failed = true
            }
    }
    val live = app.prices[symbol]
    val points = if (live != null && bars.isNotEmpty()) bars + (System.currentTimeMillis() / 1000 to live.price) else bars
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(contentAlignment = Alignment.Center) {
            ScrubChart(points.map { it.second.toDouble() }, 220.dp) { i ->
                onScrub(i?.let(points::getOrNull)?.let { (t, p) -> p to Market.time(t) })
            }
            if (failed && bars.isEmpty()) Text("Chart unavailable", color = Cobalt.Muted)
        }
        RangePicker(listOf("1D", "1W", "1M", "3M", "1Y", "5Y"), range) { range = it }
    }
}

/** One cell of a [StatGrid]: a label, an optional plain-words explanation, and the value. */
internal data class Stat(val label: String, val value: String, val help: String? = null)

/**
 * Coinbase-style stats: a titled two-column grid. Labels with an explanation
 * get a dotted underline and show it when tapped.
 */
@Composable
internal fun StatGrid(title: String, stats: List<Stat>) {
    var open by remember { mutableStateOf<String?>(null) }
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(title, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.SemiBold)
        stats.chunked(2).forEach { pair ->
            Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                pair.forEach { stat ->
                    Column(Modifier.weight(1f).animateContentSize(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        val help = stat.help
                        if (help != null) {
                            Text(
                                stat.label, color = Cobalt.Muted, style = MaterialTheme.typography.bodyMedium,
                                modifier = Modifier
                                    .clickable(role = SemanticRole.Button) { open = if (open == stat.label) null else stat.label }
                                    .drawBehind {
                                        val y = size.height - 1.dp.toPx()
                                        drawLine(Cobalt.Muted, Offset(0f, y), Offset(size.width, y), 1.dp.toPx(),
                                            pathEffect = PathEffect.dashPathEffect(floatArrayOf(2.dp.toPx(), 2.dp.toPx())))
                                    },
                            )
                        } else {
                            Text(stat.label, color = Cobalt.Muted, style = MaterialTheme.typography.bodyMedium)
                        }
                        Text(stat.value, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, maxLines = 1)
                        if (help != null && open == stat.label) {
                            Text(help, style = MaterialTheme.typography.bodySmall,
                                modifier = Modifier.background(Cobalt.Surface2, RoundedCornerShape(12.dp)).padding(horizontal = 10.dp, vertical = 8.dp))
                        }
                    }
                }
                if (pair.size == 1) Spacer(Modifier.weight(1f))
            }
        }
    }
}

/** "$43.7B" for big dollar amounts. */
internal fun compactUsd(d: BigDecimal?): String {
    if (d == null) return "—"
    val n = d.toDouble()
    val (div, suffix) = when {
        n >= 1e12 -> 1e12 to "T"
        n >= 1e9 -> 1e9 to "B"
        n >= 1e6 -> 1e6 to "M"
        n >= 1e3 -> 1e3 to "K"
        else -> 1.0 to ""
    }
    return "$" + BigDecimal(n / div).setScale(2, RoundingMode.HALF_UP).stripTrailingZeros().toPlainString() + suffix
}
