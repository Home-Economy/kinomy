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
) {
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
