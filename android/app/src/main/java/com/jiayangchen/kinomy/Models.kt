package com.jiayangchen.kinomy

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonPrimitive

@Serializable
enum class Role {
    @SerialName("parent") PARENT,
    @SerialName("kid") KID,
}

@Serializable
data class MemberCard(
    val membershipId: String,
    val displayName: String,
    val handle: String,
    val role: Role,
)

@Serializable
data class MeResponse(val userId: String, val memberships: List<MembershipSummary>)

@Serializable
data class MembershipSummary(
    val membershipId: String,
    val familyId: String,
    val familyName: String,
    val role: Role,
    val handle: String,
    val displayName: String,
    val hasPin: Boolean,
    val frozen: Boolean,
)

@Serializable
data class Home(
    val family: Family,
    val me: Me,
    val balances: Balances,
    val members: List<MemberCard>,
    val requestsIncoming: List<IncomingRequest>,
    val requestsOutgoing: List<OutgoingRequest>,
    val unreadNotifications: Int,
    val toHandOverCount: Int? = null,
    val storeRequests: List<StoreSale>? = null,
    /** Kids: positions value and today's change. Older servers don't send it. */
    val investing: Investing? = null,
) {
    @Serializable
    data class Investing(val valueCents: Long, val dayChangeCents: Long, val tradingEnabled: Boolean = true)

    @Serializable
    data class Family(val id: String, val name: String, val timezone: String, val savingsRateBps: Int)

    @Serializable
    data class Me(
        val membershipId: String,
        val role: Role,
        val handle: String,
        val displayName: String,
        val frozen: Boolean,
        val dailySendLimitCents: Long? = null,
        val sentTodayCents: Long? = null,
        val hasPin: Boolean,
    )

    @Serializable
    data class Balances(
        val cashCents: Long? = null,
        val savingsCents: Long? = null,
        val weekChangeCents: Long? = null,
        // The server accrues fractional cents. Keep the exact wire value for display.
        val interestAccruedThisMonth: JsonPrimitive? = null,
        val treasuryCents: Long? = null,
    )
}

@Serializable
data class IncomingRequest(
    val requestId: String,
    val from: MemberCard,
    val amountCents: Long,
    val memo: String? = null,
    val createdAt: String,
)

@Serializable
data class OutgoingRequest(
    val requestId: String,
    val to: MemberCard,
    val amountCents: Long,
    val memo: String? = null,
    val createdAt: String,
)

@Serializable
data class ActivityPage(val items: List<ActivityItem>)

@Serializable
data class ActivityItem(
    val transactionId: String,
    val seq: Long,
    val kind: String,
    val createdAt: String,
    val memo: String? = null,
    val amountCents: Long,
    /** Trades only: the profit (+) or loss (−) settled; amountCents is what moved into or out of Cash. */
    val pnlCents: Long? = null,
    val direction: String,
    val from: MemberCard? = null,
    val to: MemberCard? = null,
)

@Serializable
data class CreatedFamily(val familyId: String, val membershipId: String)

@Serializable
data class Joined(val familyId: String, val membershipId: String, val role: Role)

@Serializable
data class InviteCode(val inviteId: String, val token: String, val expiresAt: String, val kind: String)

@Serializable
data class InvitePreview(val kind: String, val familyName: String, val expiresAt: String)

@Serializable
data class KidLoginTicket(val ticket: String, val familyId: String? = null)

@Serializable
data class MoneyResult(val transactionId: String? = null, val amountCents: Long? = null)

@Serializable
data class PhotoUploaded(val photoPath: String)

@Serializable
data class RealtimeEvent(val type: String, val id: String, val familyId: String)

// Store

@Serializable
data class StoreItem(
    val itemId: String,
    val name: String,
    val emoji: String? = null,
    /** A sticker id from [Stickers.all]; unknown ids fall back to the emoji. */
    val icon: String? = null,
    val photoPath: String? = null,
    val priceCents: Long,
    /** null = unlimited. */
    val stock: Int? = null,
    val kidCanBuy: Boolean,
    val sortOrder: Int,
) {
    val soldOut: Boolean get() = stock == 0
}

@Serializable
enum class SaleStatus(val label: String) {
    @SerialName("awaiting_payment") AWAITING_PAYMENT("Waiting to be paid"),
    @SerialName("to_hand_over") TO_HAND_OVER("Waiting for a parent"),
    @SerialName("handed_over") HANDED_OVER("Handed over"),
    @SerialName("refunded") REFUNDED("Refunded"),
    @SerialName("declined") DECLINED("Declined"),
    @SerialName("canceled") CANCELED("Canceled"),
    @SerialName("expired") EXPIRED("Expired"),
}

@Serializable
data class SaleLine(
    val itemId: String? = null,
    val name: String,
    val emoji: String? = null,
    val icon: String? = null,
    val unitPriceCents: Long,
    val quantity: Int,
)

@Serializable
data class StoreSale(
    val saleId: String,
    val seq: Long,
    val kid: MemberCard,
    val channel: String,
    val method: String? = null,
    val status: SaleStatus,
    val totalCents: Long,
    val note: String? = null,
    val memo: String? = null,
    val lines: List<SaleLine>,
    val createdAt: String,
    val paidAt: String? = null,
    val handedOverAt: String? = null,
    val refundedAt: String? = null,
    val expiresAt: String? = null,
    val cardLast4: String? = null,
) {
    val title: String get() = memo ?: "Store"
    /** The first line with a picture, for the sale's icon. */
    val artLine: SaleLine? get() = lines.firstOrNull { it.icon != null || it.emoji != null }
    val methodLabel: String
        get() = when (method) {
            "phone" -> "Bought on their phone"
            "nfc" -> cardLast4?.let { "Card •••• $it" } ?: "Card"
            "qr" -> "Pay code"
            "request" -> "Request"
            else -> "Store"
        }
}

@Serializable
data class StoreCard(
    val cardId: String,
    val kid: MemberCard,
    val uidLast4: String,
    val perTapCapCents: Long,
    val frozen: Boolean,
)

@Serializable
data class StoreSnapshot(
    val items: List<StoreItem>,
    val hasCards: Boolean,
    val toHandOver: List<StoreSale>,
    val myOrders: List<StoreSale>,
    val cards: List<StoreCard>,
)

@Serializable
data class SalesPage(val items: List<StoreSale>, val todayCents: Long)

@Serializable
data class SaleResult(val sale: StoreSale)

@Serializable
data class ItemSaved(val itemId: String)

@Serializable
data class CardAdded(val cardId: String)

/** A kid's QR pay code: 60 seconds, works once. */
@Serializable
data class PayCode(val payCodeId: String, val code: String, val expiresAt: String)

@Serializable
data class PayCodeStatus(val status: String, val sale: StoreSale? = null)
