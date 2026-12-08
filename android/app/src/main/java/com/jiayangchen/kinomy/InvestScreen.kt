package com.jiayangchen.kinomy

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role as SemanticRole
import androidx.compose.ui.unit.dp
import java.math.BigDecimal
import kotlin.math.roundToInt
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Where the Invest tab is: the root page plus whatever was opened on top. */
internal sealed interface InvestRoute {
    data class Instrument(val symbol: String) : InvestRoute
    data object Search : InvestRoute
    data object Orders : InvestRoute
    data object Leaderboard : InvestRoute
    data class Kid(val kidId: String, val name: String) : InvestRoute
    data class Ticket(val instrument: InstrumentDetail, val side: OrderSide, val portfolio: Portfolio) : InvestRoute
    data class Exits(val position: Position) : InvestRoute
}

/**
 * The Invest tab. Kids: portfolio value with a scrubbable chart, buying power,
 * holdings, watchlist and search. Parents: the leaderboard, with each kid's
 * portfolio and trading controls one tap away.
 */
@Composable
fun InvestScreen(app: AppModel) = key(app.familyId) {
    var stack by remember { mutableStateOf(listOf<InvestRoute>()) }
    val push: (InvestRoute) -> Unit = { stack = stack + it }
    val pop: () -> Unit = { stack = stack.dropLast(1) }
    when (val top = stack.lastOrNull()) {
        null -> if (app.isParent) LeaderboardPage(app, linksToKids = true, back = null, push = push)
        else KidInvestHome(app, push)
        is InvestRoute.Instrument -> key(top) { InstrumentPage(app, top.symbol, pop, push) }
        InvestRoute.Search -> SearchPage(app, pop, push)
        InvestRoute.Orders -> OrdersPage(app, pop)
        InvestRoute.Leaderboard -> LeaderboardPage(app, linksToKids = false, back = pop, push = push)
        is InvestRoute.Kid -> key(top) { KidInvestingPage(app, top.kidId, top.name, pop) }
        is InvestRoute.Ticket -> key(top) { OrderTicketPage(app, top.instrument, top.side, top.portfolio, pop) }
        is InvestRoute.Exits -> key(top) { PositionExitsPage(app, top.position, pop) }
    }
}

private fun errorText(e: Exception) = e.localizedMessage ?: "Something went wrong."

@Composable
private fun KidInvestHome(app: AppModel, push: (InvestRoute) -> Unit) {
    var portfolio by remember { mutableStateOf<Portfolio?>(null) }
    var status by remember { mutableStateOf<MarketStatus?>(null) }
    var watchlist by remember { mutableStateOf<List<QuoteRow>>(emptyList()) }
    var scrub by remember { mutableStateOf<PortfolioHistory.Point?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    val action = remember { FeatureAction() }
    val scope = rememberCoroutineScope()

    suspend fun load() {
        try {
            coroutineScope {
                val p = async { app.api.call<Portfolio>("portfolio", "family_id" to app.familyId) }
                val s = async { app.api.call<MarketStatus>("market_status", "family_id" to app.familyId) }
                val w = async { app.api.call<WatchlistResponse>("watchlist", "family_id" to app.familyId) }
                portfolio = p.await()
                status = s.await()
                watchlist = w.await().items
            }
            error = null
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            error = errorText(e)
        }
    }

    LaunchedEffect(app.tradingVersion) { load() }
    LivePrices(app, portfolio?.positions.orEmpty().map { it.symbol } + watchlist.map { it.symbol })

    FeaturePage("", action = action, onRefresh = { scope.launch { action.run { load() } } }) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Box(Modifier.weight(1f)) { Display("Invest") }
            UnlockChip(app)
            TextButton(onClick = { push(InvestRoute.Search) }) { Text("Search") }
        }
        val p = portfolio
        when {
            p != null -> {
                val live = p.positions.map { Market.live(it, app.prices[it.symbol]?.price) }
                val value = scrub?.valueCents ?: live.sumOf { it.value }
                val day = live.sumOf { it.day }
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    SectionLabel("Investing")
                    RollingMoney(value, 44, pulse = scrub == null)
                    val s = scrub
                    if (s != null) Text(Market.time(s.at), color = Cobalt.Muted)
                    else Row {
                        RollingNumber(Market.signed(day), day.toDouble(), LocalTextStyle.current, color = Market.tone(day))
                        Text(" today", color = Market.tone(day))
                    }
                }
                PortfolioChart(app, onScrub = { scrub = it })
                listOfNotNull(
                    "Trading is turned off by a parent.".takeIf { !p.controls.tradingEnabled },
                    "The stock market is closed. Crypto trades all the time."
                        .takeIf { status?.let { it.stocksEnabled && !it.marketOpen } == true },
                    "Prices are delayed right now."
                        .takeIf { status?.let { it.stockFeedStale || it.cryptoFeedStale } == true },
                ).forEach { Text("ⓘ $it", color = Cobalt.Caramel) }
                Panel { StatRow("Buying power", money(p.buyingPowerCents)) }
                if (p.positions.isNotEmpty()) InvestSection("Holdings") {
                    p.positions.forEach { pos -> PositionRow(app, pos) { push(InvestRoute.Instrument(pos.symbol)) } }
                }
                InvestSection("Watchlist") {
                    if (watchlist.isEmpty()) {
                        Box(Modifier.fillMaxWidth().clickable(role = SemanticRole.Button) { push(InvestRoute.Search) }) {
                            FeatureRow("Find stocks and crypto", "Tap the star on one to watch it")
                        }
                    }
                    watchlist.forEach { q -> QuoteRowView(app, q) { push(InvestRoute.Instrument(q.symbol)) } }
                }
                InvestSection("More") {
                    Box(Modifier.fillMaxWidth().clickable(role = SemanticRole.Button) { push(InvestRoute.Orders) }.padding(vertical = 6.dp)) {
                        FeatureRow("Orders") { Text("›", color = Cobalt.Muted) }
                    }
                    HorizontalDivider(color = Cobalt.Divider)
                    Box(Modifier.fillMaxWidth().clickable(role = SemanticRole.Button) { push(InvestRoute.Leaderboard) }.padding(vertical = 6.dp)) {
                        FeatureRow("Leaderboard") { Text("›", color = Cobalt.Muted) }
                    }
                }
            }
            error != null -> {
                ErrorText(error)
                Pill("Try again", { scope.launch { action.run { load() } } })
            }
            else -> Box(Modifier.fillMaxWidth().padding(top = 80.dp), contentAlignment = Alignment.Center) {
                CircularProgressIndicator()
            }
        }
    }
}

/** One stock or coin: live price, chart, stats, the kid's position and the trade buttons. */
@Composable
private fun InstrumentPage(app: AppModel, symbol: String, back: () -> Unit, push: (InvestRoute) -> Unit) {
    var detail by remember { mutableStateOf<InstrumentDetail?>(null) }
    var stats by remember { mutableStateOf<MarketStats?>(null) }
    var portfolio by remember { mutableStateOf<Portfolio?>(null) }
    var watchingOverride by remember { mutableStateOf<Boolean?>(null) }
    var scrub by remember { mutableStateOf<Pair<BigDecimal, String>?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()

    LaunchedEffect(app.tradingVersion) {
        try {
            coroutineScope {
                val inst = async { app.api.call<InstrumentDetail>("instrument", "family_id" to app.familyId, "symbol" to symbol) }
                val st = async { runCatching { app.api.marketStats(app.familyId, symbol) }.getOrNull() }
                val port = if (app.isParent) null else async {
                    runCatching { app.api.call<Portfolio>("portfolio", "family_id" to app.familyId) }.getOrNull()
                }
                detail = inst.await()
                port?.await()?.let { portfolio = it }
                st.await()?.let { stats = it }
            }
            watchingOverride = null
            error = null
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            error = errorText(e)
        }
    }
    LivePrices(app, listOf(symbol))

    FeaturePage(symbol, back) {
        val d = detail
        if (d != null) {
            val live = app.prices[symbol]
            val px = scrub?.first ?: live?.price ?: d.price
            val prev = live?.prevClose ?: d.prevClose
            val pct = Market.changePct(px, prev)
            val moveCents = if (px != null && prev != null) Market.cents(BigDecimal.ONE, px) - Market.cents(BigDecimal.ONE, prev) else null
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(d.name, color = Cobalt.Muted, maxLines = 1)
                RollingNumber(Market.price(px), px?.toDouble() ?: 0.0, displayStyle(44), pulse = scrub == null)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    val tone = Market.tone(pct)
                    val style = MaterialTheme.typography.titleSmall
                    if (pct != null) {
                        Text(if (pct >= 0) "↗ " else "↘ ", color = tone, style = style)
                        if (moveCents != null) RollingNumber(money(kotlin.math.abs(moveCents)), kotlin.math.abs(moveCents).toDouble(), style, color = tone)
                        Text(" (", color = tone, style = style)
                        RollingNumber(String.format(java.util.Locale.US, "%.2f%%", kotlin.math.abs(pct)), kotlin.math.abs(pct), style, color = tone)
                        Text(")", color = tone, style = style)
                    }
                    val s = scrub
                    if (s != null) Text("  ${s.second}", color = Cobalt.Muted, style = style)
                    else if (pct != null) Text(" today", color = Cobalt.Muted, style = style)
                }
            }
            if (!app.isParent) {
                val watching = watchingOverride ?: d.watching
                TextButton(onClick = {
                    val target = !watching
                    watchingOverride = target
                    scope.launch {
                        try {
                            val current = app.api.call<WatchlistResponse>("watchlist", "family_id" to app.familyId).items.map { it.symbol }
                            val next = if (target) (if (symbol in current) current else current + symbol) else current - symbol
                            app.api.call<WatchlistResponse>("set_watchlist", "family_id" to app.familyId, "symbols" to next)
                        } catch (e: CancellationException) {
                            throw e
                        } catch (e: Exception) {
                            watchingOverride = watching
                            error = errorText(e)
                        }
                    }
                }) { Text(if (watching) "★ Watching" else "☆ Watch", color = if (watching) Cobalt.Caramel else Cobalt.AccentText) }
            }
        } else if (error == null) {
            CircularProgressIndicator()
        }
        ErrorText(error)
        if (error == null || d != null) PriceChart(app, symbol) { scrub = it }
        if (d != null) {
            val crypto = d.kind == "crypto"
            val st = stats
            StatGrid("Stats", listOfNotNull(
                if (crypto) Stat("24h volume", compactUsd(st?.volumeUsd), "How many dollars of it people traded in the last 24 hours.")
                else Stat("Open", Market.price(st?.open), "The price when the market opened today."),
                if (crypto) Stat("30-day volume", compactUsd(st?.volume30dUsd), "How many dollars of it people traded in the last 30 days.")
                else Stat("Previous close", Market.price(d.prevClose), "The price when the market closed last trading day."),
                Stat(if (crypto) "24h high" else "Day high", Market.price(st?.high),
                    if (crypto) "The highest price in the last 24 hours." else "The highest price today."),
                Stat(if (crypto) "24h low" else "Day low", Market.price(st?.low),
                    if (crypto) "The lowest price in the last 24 hours." else "The lowest price today."),
                Stat("52-week high", Market.price(st?.high52w), "The highest price in the past year."),
                Stat("52-week low", Market.price(st?.low52w), "The lowest price in the past year."),
                st?.allTimeHigh?.takeIf { crypto }?.let {
                    Stat("All-time high", Market.price(it), "The highest price it has ever traded at on Coinbase.")
                },
            ))
            StatGrid("About ${d.name}", listOfNotNull(
                Stat("Type", when (d.kind) { "crypto" -> "Crypto"; "etf" -> "ETF"; else -> "Stock" }),
                d.exchange?.let { Stat("Traded on", if (crypto) "Coinbase" else it) },
                Stat("Fractional", if (d.fractionable) "Yes" else "Whole shares only", "Whether you can buy part of one instead of a whole one."),
                Stat("Can short", if (d.shortable) "Yes" else "No", "Whether you can bet on the price going down.").takeIf { !crypto },
            ))
            d.position?.let { pos ->
                val live = Market.live(pos, app.prices[symbol]?.price)
                InvestSection(if (pos.isShort) "Your short" else "Your position") {
                    StatRow(if (pos.isCrypto) "Coins" else "Shares", Market.qty(pos.quantity))
                    StatRow("Value", money(live.value))
                    StatRow(if (pos.isShort) "Sold at" else "Average cost", Market.price(pos.avgCost))
                    StatRow("Gain", Market.signed(live.gain), Market.tone(live.gain))
                    if (pos.isShort) {
                        StatRow("Margin held", money(pos.marginCents))
                        pos.coverage?.let { StatRow("Coverage", "${(it.toDouble() * 100).roundToInt()}% (bought back under 120%)") }
                    }
                    pos.exits?.takeProfit?.let { StatRow("Auto-sell", Market.price(it.price), Cobalt.Gain) }
                    pos.exits?.stopLoss?.let { StatRow("Loss limit", Market.price(it.price), Cobalt.Loss) }
                    if (!app.isParent) TextButton(onClick = { push(InvestRoute.Exits(pos)) }) {
                        Text(if (pos.exits?.isEmpty == false) "Edit exits" else "Add auto-sell or loss limit")
                    }
                }
            }
            if (d.openOrders.isNotEmpty()) InvestSection("Open orders") {
                d.openOrders.forEach { OrderRowView(it) }
            }
            if (!app.isParent) {
                val pos = d.position
                val shorting = portfolio?.controls?.shortingEnabled == true && d.shortable
                val sides = OrderSide.entries.filter { side ->
                    when (side) {
                        OrderSide.BUY -> pos?.isShort != true
                        OrderSide.SELL -> pos != null && !pos.isShort
                        OrderSide.SHORT -> shorting && (pos?.isShort ?: true)
                        OrderSide.COVER -> pos?.isShort == true
                    }
                }
                val p = portfolio
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    sides.forEach { side ->
                        Pill(side.label, { if (p != null) push(InvestRoute.Ticket(d, side, p)) }, Modifier.weight(1f),
                            secondary = side == OrderSide.SELL || side == OrderSide.SHORT,
                            enabled = d.tradable && p != null)
                    }
                }
                if (!d.tradable) Text("This can't be traded right now.", color = Cobalt.Muted)
            }
        }
    }
}

/** Search stocks and coins by symbol or name; tap one to open it. */
@Composable
private fun SearchPage(app: AppModel, back: () -> Unit, push: (InvestRoute) -> Unit) {
    var query by remember { mutableStateOf("") }
    var results by remember { mutableStateOf<List<QuoteRow>>(emptyList()) }
    var error by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(query) {
        // A short pause so typing doesn't search on every letter.
        delay(250)
        try {
            results = app.api.call<SearchResults>("market_search", "family_id" to app.familyId,
                "query" to query.take(40)).results
            error = null
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            error = errorText(e)
        }
    }
    LivePrices(app, results.take(20).map { it.symbol })
    FeaturePage("Search", back) {
        Field(query, { query = it.uppercase() }, "Stocks and crypto")
        ErrorText(error)
        if (results.isNotEmpty()) Panel {
            results.forEach { r -> QuoteRowView(app, r) { push(InvestRoute.Instrument(r.symbol)) } }
        }
    }
}

/** Open orders (cancel without a PIN) and finished ones, newest first. */
@Composable
private fun OrdersPage(app: AppModel, back: () -> Unit) {
    var open by remember { mutableStateOf<List<Order>>(emptyList()) }
    var done by remember { mutableStateOf<List<Order>>(emptyList()) }
    var nextBefore by remember { mutableStateOf<Long?>(null) }
    val action = remember { FeatureAction() }
    val scope = rememberCoroutineScope()

    suspend fun load() {
        coroutineScope {
            val o = async { app.api.call<OrdersPage>("orders", "family_id" to app.familyId, "status" to "open", "limit" to 100) }
            val d = async { app.api.call<OrdersPage>("orders", "family_id" to app.familyId, "status" to "done", "limit" to 50) }
            open = o.await().orders
            val page = d.await()
            done = page.orders
            nextBefore = page.nextBeforeSeq
        }
    }
    LaunchedEffect(app.tradingVersion) { action.run { load() } }

    FeaturePage("Orders", back, action, onRefresh = { scope.launch { action.run { load() } } }) {
        InvestSection("Open") {
            if (open.isEmpty()) Text("No open orders.", color = Cobalt.Muted)
            open.forEach { o ->
                OrderRowView(o) {
                    TextButton(enabled = !action.busy, onClick = {
                        scope.launch {
                            action.run {
                                app.api.run("cancel_order", "family_id" to app.familyId, "order_id" to o.id)
                                load()
                            }
                        }
                    }) { Text("Cancel", color = Cobalt.Loss) }
                }
            }
        }
        InvestSection("History") {
            if (done.isEmpty()) Text("No trades yet.", color = Cobalt.Muted)
            done.forEach { OrderRowView(it) }
        }
        nextBefore?.let { before ->
            FeatureButtonSecondary("Load more", action) {
                val page = app.api.call<OrdersPage>("orders", "family_id" to app.familyId, "status" to "done",
                    "before_seq" to before, "limit" to 50)
                done = (done + page.orders).distinctBy { it.id }
                nextBefore = page.nextBeforeSeq
            }
        }
    }
}

/** Kids ranked by return over a week, a month or all time. For parents each row opens that kid. */
@Composable
private fun LeaderboardPage(app: AppModel, linksToKids: Boolean, back: (() -> Unit)?, push: (InvestRoute) -> Unit) {
    var period by remember { mutableStateOf("week") }
    var entries by remember { mutableStateOf<List<LeaderboardResponse.Entry>>(emptyList()) }
    var loaded by remember { mutableStateOf(false) }
    val action = remember { FeatureAction() }
    val scope = rememberCoroutineScope()

    suspend fun load() {
        entries = app.api.call<LeaderboardResponse>("leaderboard", "family_id" to app.familyId, "period" to period).entries
        loaded = true
    }
    LaunchedEffect(period, app.tradingVersion) { action.run { load() } }

    FeaturePage(if (linksToKids) "Investing" else "Leaderboard", back, action,
        onRefresh = { scope.launch { action.run { load() } } }) {
        Segmented(listOf("week" to "Week", "month" to "Month", "all" to "All time"), period, { period = it })
        if (loaded && entries.isEmpty()) Panel { Text("No kids in this family yet.", color = Cobalt.Muted) }
        if (entries.isNotEmpty()) Panel {
            entries.forEachIndexed { i, e ->
                if (i > 0) HorizontalDivider(color = Cobalt.Divider)
                val me = app.home?.me?.membershipId == e.membershipId
                Row(
                    Modifier.fillMaxWidth().heightIn(min = 56.dp)
                        .then(if (linksToKids) Modifier.clickable(role = SemanticRole.Button) {
                            push(InvestRoute.Kid(e.membershipId, e.displayName))
                        } else Modifier),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Text(if (e.investing && i == 0) "🏆" else if (e.investing) "${i + 1}" else "·",
                        Modifier.width(24.dp), color = Cobalt.Muted)
                    Column(Modifier.weight(1f)) {
                        Text(e.displayName + if (me) " (you)" else "", style = MaterialTheme.typography.titleMedium)
                        Text("$" + e.handle, color = Cobalt.Muted, style = MaterialTheme.typography.bodyMedium)
                    }
                    Text(if (e.investing) Market.bps(e.returnBps) else "Not investing",
                        color = if (e.investing) Market.tone(e.returnBps?.toDouble()) else Cobalt.Muted,
                        style = MaterialTheme.typography.titleMedium)
                    if (linksToKids) Text("›", color = Cobalt.Muted)
                }
            }
        }
        if (linksToKids) Text("Tap a kid to see their portfolio and trading controls.", color = Cobalt.Muted)
    }
}

/** A parent's view of one kid: switches, investing limit, portfolio and open orders. */
@Composable
private fun KidInvestingPage(app: AppModel, kidId: String, name: String, back: () -> Unit) {
    var portfolio by remember { mutableStateOf<Portfolio?>(null) }
    var cap by remember { mutableFloatStateOf(0f) }
    val action = remember { FeatureAction() }
    val scope = rememberCoroutineScope()

    suspend fun load() {
        val p = app.api.call<Portfolio>("kid_portfolio", "family_id" to app.familyId, "kid_id" to kidId)
        if (portfolio == null) cap = p.controls.investingCapPct.toFloat()
        portfolio = p
    }

    fun save(trading: Boolean? = null, shorting: Boolean? = null, capPct: Int? = null) {
        scope.launch {
            action.run {
                try {
                    app.api.run("set_trading_controls", "family_id" to app.familyId, "kid_id" to kidId,
                        "trading_enabled" to trading, "shorting_enabled" to shorting, "investing_cap_pct" to capPct)
                } catch (e: Exception) {
                    portfolio?.let { cap = it.controls.investingCapPct.toFloat() }
                    throw e
                }
                load()
            }
        }
    }

    LaunchedEffect(app.tradingVersion) { action.run { load() } }
    LivePrices(app, portfolio?.positions.orEmpty().map { it.symbol })

    FeaturePage(name, back, action, onRefresh = { scope.launch { action.run { load() } } }) {
        val p = portfolio
        if (p == null) {
            if (action.error == null) CircularProgressIndicator()
            return@FeaturePage
        }
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            SectionLabel("Investing")
            Display(money(p.valueCents), 40)
            Text("${Market.signed(p.dayChangeCents)} today", color = Market.tone(p.dayChangeCents))
        }
        PortfolioChart(app, kidId)
        InvestSection("Controls") {
            FeatureRow("Trading", "Off cancels open buys; they can still sell") {
                Switch(p.controls.tradingEnabled, { save(trading = it) }, enabled = !action.busy)
            }
            FeatureRow("Shorting", "Betting a stock goes down") {
                Switch(p.controls.shortingEnabled, { save(shorting = it) }, enabled = !action.busy)
            }
            FeatureRow("Investing limit") { Text("${cap.roundToInt()}%", color = Cobalt.AccentText) }
            Slider(
                value = cap,
                onValueChange = { cap = (it / 5).roundToInt() * 5f },
                valueRange = 0f..100f,
                steps = 19,
                enabled = !action.busy,
                onValueChangeFinished = {
                    if (cap.roundToInt() != p.controls.investingCapPct) save(capPct = cap.roundToInt())
                },
            )
            Text("Of all their money. Now ${money(p.investedCents)} of ${money(p.capCents)}.", color = Cobalt.Muted)
        }
        InvestSection("Holdings") {
            if (p.positions.isEmpty()) Text("No positions yet.", color = Cobalt.Muted)
            p.positions.forEach { PositionRow(app, it) }
        }
        val all = p.orders.orEmpty()
        val open = all.filter { it.isOpen }
        if (open.isNotEmpty()) InvestSection("Open orders") {
            open.forEach { o ->
                OrderRowView(o) {
                    TextButton(enabled = !action.busy, onClick = {
                        scope.launch {
                            action.run {
                                app.api.run("cancel_order", "family_id" to app.familyId, "order_id" to o.id)
                                load()
                            }
                        }
                    }) { Text("Cancel", color = Cobalt.Loss) }
                }
            }
        }
        val recent = all.filter { !it.isOpen }.take(10)
        if (recent.isNotEmpty()) InvestSection("Recent trades") { recent.forEach { OrderRowView(it) } }
    }
}

/** Sets, moves or removes the auto-sell and loss limit on the kid's position. */
@Composable
private fun PositionExitsPage(app: AppModel, position: Position, back: () -> Unit) {
    val action = remember { FeatureAction() }
    val long = !position.isShort
    var tpOn by remember { mutableStateOf(position.exits?.takeProfit?.price != null) }
    var slOn by remember { mutableStateOf(position.exits?.stopLoss?.price != null) }
    var tpText by remember { mutableStateOf(position.exits?.takeProfit?.price?.let(Market::apiString).orEmpty()) }
    var slText by remember { mutableStateOf(position.exits?.stopLoss?.price?.let(Market::apiString).orEmpty()) }
    LivePrices(app, listOf(position.symbol))

    val ref = app.prices[position.symbol]?.price ?: position.price
    val tp = if (tpOn) Market.decimal(tpText) else null
    val sl = if (slOn) Market.decimal(slText) else null
    val wrong = ref != null && ((tp != null && (if (long) tp <= ref else tp >= ref)) ||
        (sl != null && (if (long) sl >= ref else sl <= ref)))
    val incomplete = (tpOn && tp == null) || (slOn && sl == null)
    val changed = tp?.stripTrailingZeros() != position.exits?.takeProfit?.price?.stripTrailingZeros() ||
        sl?.stripTrailingZeros() != position.exits?.stopLoss?.price?.stripTrailingZeros()
    val rule = if (long) "Auto-sell goes above the price and the loss limit below it."
    else "For a short, auto-sell goes below the price and the loss limit above it."

    FeaturePage("Exits for ${position.symbol}", back, action) {
        UnlockChip(app)
        Text("Now ${Market.price(ref)}. $rule", color = Cobalt.Muted)
        ExitToggle("Auto-sell", tpOn, tpText, { on ->
            tpOn = on
            if (on && tpText.isEmpty() && ref != null) {
                tpText = Market.priceText(ref, if (long) 0.1 else -0.1)
            }
        }, { tpText = it })
        ExitToggle("Loss limit", slOn, slText, { on ->
            slOn = on
            if (on && slText.isEmpty() && ref != null) {
                slText = Market.priceText(ref, if (long) -0.05 else 0.05)
            }
        }, { slText = it })
        if (wrong) Text(rule, color = Cobalt.Loss)
        FeatureButton(if (tp != null || sl != null) "Save exits" else "Remove exits", action,
            changed && !wrong && !incomplete) {
            val saved = app.tradeUnlock.withAuth(app) { token ->
                app.api.run("set_position_exits", "family_id" to app.familyId, "symbol" to position.symbol,
                    "take_profit_price" to tp?.let(Market::apiString), "stop_loss_price" to sl?.let(Market::apiString),
                    "unlock_token" to token)
                true
            }
            if (saved == true) {
                app.tradingChanged()
                back()
            }
        }
    }
}

@Composable
internal fun ExitToggle(
    label: String,
    on: Boolean,
    text: String,
    setOn: (Boolean) -> Unit,
    setText: (String) -> Unit,
    hint: String? = null,
) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        FeatureRow(label) { Switch(on, setOn) }
        if (on) DecimalField(text, setText, "$label price", dollars = true, hint = hint)
    }
}
