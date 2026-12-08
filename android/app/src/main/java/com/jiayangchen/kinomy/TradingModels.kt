package com.jiayangchen.kinomy

import java.math.BigDecimal
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.jsonPrimitive

/**
 * Prices and quantities arrive as decimal strings (sometimes numbers). They
 * decode straight to BigDecimal, never through a binary double, so what goes
 * back out in an order is exactly what the server sent.
 */
object DecimalSerializer : KSerializer<BigDecimal> {
    override val descriptor = PrimitiveSerialDescriptor("Decimal", PrimitiveKind.STRING)

    override fun deserialize(decoder: Decoder): BigDecimal {
        val content = if (decoder is JsonDecoder) decoder.decodeJsonElement().jsonPrimitive.content
        else decoder.decodeString()
        return BigDecimal(content)
    }

    override fun serialize(encoder: Encoder, value: BigDecimal) = encoder.encodeString(value.toPlainString())
}

typealias Dec = @Serializable(with = DecimalSerializer::class) BigDecimal

@Serializable
data class QuoteRow(
    val symbol: String,
    val name: String,
    val kind: String,
    val price: Dec? = null,
    val prevClose: Dec? = null,
)

@Serializable
data class PositionExits(val takeProfit: Leg? = null, val stopLoss: Leg? = null) {
    @Serializable
    data class Leg(val orderId: String, val price: Dec? = null)

    val isEmpty get() = takeProfit == null && stopLoss == null
}

@Serializable
data class Position(
    val symbol: String,
    val name: String,
    val kind: String,
    val price: Dec? = null,
    val prevClose: Dec? = null,
    val side: String,
    val quantity: Dec? = null,
    val avgCost: Dec? = null,
    val costBasisCents: Long = 0,
    val entryValueCents: Long = 0,
    val marginCents: Long = 0,
    val valueCents: Long = 0,
    val gainCents: Long = 0,
    val dayChangeCents: Long = 0,
    val dayBaseQuantity: Dec? = null,
    val dayNewQuantity: Dec? = null,
    val dayNewCents: Long? = null,
    val coverage: Dec? = null,
    val exits: PositionExits? = null,
) {
    val isShort get() = side == "short"
    val isCrypto get() = kind == "crypto"
}

/** What Max would size right now: dollars for a fractional buy, otherwise a quantity. */
@Serializable
data class MaxSize(val amountCents: Long? = null, val quantity: Dec? = null)

@Serializable
data class MaxSizes(
    val buy: MaxSize? = null,
    val sell: MaxSize? = null,
    val short: MaxSize? = null,
    val cover: MaxSize? = null,
) {
    operator fun get(side: OrderSide): MaxSize? = when (side) {
        OrderSide.BUY -> buy
        OrderSide.SELL -> sell
        OrderSide.SHORT -> short
        OrderSide.COVER -> cover
    }
}

@Serializable
data class TradingControls(
    val tradingEnabled: Boolean,
    val shortingEnabled: Boolean,
    val investingCapPct: Int,
    val frozen: Boolean? = null,
)

@Serializable
data class Portfolio(
    val membershipId: String,
    val valueCents: Long,
    val dayChangeCents: Long,
    val cashCents: Long? = null,
    val buyingPowerCents: Long,
    val investedCents: Long,
    val capCents: Long,
    val controls: TradingControls,
    val positions: List<Position>,
    /** kid_portfolio (parents) only. */
    val orders: List<Order>? = null,
)

@Serializable
data class Order(
    val id: String,
    val seq: Long,
    val membershipId: String,
    val symbol: String,
    val name: String,
    val kind: String,
    val side: String,
    val type: String,
    val amountCents: Long? = null,
    val quantity: Dec? = null,
    val limitPrice: Dec? = null,
    val stopPrice: Dec? = null,
    val status: String,
    val placedAt: String,
    val filledAt: String? = null,
    val fillPrice: Dec? = null,
    val fillQuantity: Dec? = null,
    val fillCents: Long? = null,
    val cancelReason: String? = null,
    /** "take_profit" or "stop_loss" when this order is a position's exit. */
    val exitRole: String? = null,
    val takeProfitPrice: Dec? = null,
    val stopLossPrice: Dec? = null,
) {
    val isOpen get() = status == "open"
    val isCrypto get() = kind == "crypto"
}

@Serializable
data class OrdersPage(val orders: List<Order>, val nextBeforeSeq: Long? = null)

@Serializable
data class OrderPlaced(val order: Order)

@Serializable
data class InstrumentDetail(
    val symbol: String,
    val name: String,
    val kind: String,
    val price: Dec? = null,
    val prevClose: Dec? = null,
    val exchange: String? = null,
    val fractionable: Boolean,
    val shortable: Boolean,
    val tradable: Boolean,
    val position: Position? = null,
    val openOrders: List<Order> = emptyList(),
    val watching: Boolean = false,
    /** Max sizes per side (kids only). */
    val max: MaxSizes? = null,
) {
    val isCrypto get() = kind == "crypto"
}

@Serializable
data class TradingUnlocked(val unlockToken: String, val expiresAt: String)

@Serializable
data class MarketStatus(
    val stocksEnabled: Boolean,
    val marketOpen: Boolean,
    val stockFeedStale: Boolean,
    val cryptoFeedStale: Boolean,
)

@Serializable
data class SearchResults(val results: List<QuoteRow>)

@Serializable
data class WatchlistResponse(val items: List<QuoteRow>)

@Serializable
data class PortfolioHistory(val range: String, val points: List<Point>) {
    @Serializable
    data class Point(val at: String, val valueCents: Long)
}

@Serializable
data class LeaderboardResponse(val period: String, val entries: List<Entry>) {
    @Serializable
    data class Entry(
        val membershipId: String,
        val displayName: String,
        val handle: String,
        val returnBps: Int? = null,
        val investing: Boolean,
    )
}

/** GET /api/market/bars: {t (unix seconds), o, h, l, c} with decimal strings. */
@Serializable
data class BarsResponse(val bars: List<Bar>) {
    @Serializable
    data class Bar(val t: Long, val c: Dec? = null)
}

/** A live price from the realtime socket. */
data class LiveQuote(val price: BigDecimal, val prevClose: BigDecimal?)

enum class OrderSide(val wire: String, val label: String) {
    BUY("buy", "Buy"), SELL("sell", "Sell"), SHORT("short", "Short"), COVER("cover", "Cover"),
}

enum class OrderType(val wire: String, val label: String) {
    MARKET("market", "Market"), LIMIT("limit", "Limit"), STOP("stop", "Stop"),
}

/** GET /api/market/stats. Prices are null when the vendor has nothing; coins add volume (USD) and the all-time high. */
@Serializable
data class MarketStatsResponse(val stats: MarketStats)

@Serializable
data class MarketStats(
    val open: Dec? = null,
    val high: Dec? = null,
    val low: Dec? = null,
    val volumeUsd: Dec? = null,
    @SerialName("volume_30d_usd") val volume30dUsd: Dec? = null,
    @SerialName("high_52w") val high52w: Dec? = null,
    @SerialName("low_52w") val low52w: Dec? = null,
    val allTimeHigh: Dec? = null,
)
