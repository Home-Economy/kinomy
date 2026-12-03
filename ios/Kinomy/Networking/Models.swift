import Foundation

// Shapes of the server's JSON (snake_case keys are converted to camelCase).
// Money is always integer cents.

enum Role: String, Codable { case parent, kid }

struct MemberCard: Codable, Hashable, Identifiable {
  let membershipId: String
  let displayName: String
  let handle: String
  let role: Role
  var id: String { membershipId }
}

// MARK: me

struct MeResponse: Decodable {
  let userId: String
  let memberships: [MembershipSummary]
}

struct MembershipSummary: Decodable, Hashable, Identifiable {
  let membershipId: String
  let familyId: String
  let familyName: String
  let role: Role
  let handle: String
  let displayName: String
  let hasPin: Bool
  let frozen: Bool
  var id: String { membershipId }
}

// MARK: home

struct Home: Decodable {
  struct Family: Decodable { let id: String; let name: String; let timezone: String; let savingsRateBps: Int }
  struct Me: Decodable {
    let membershipId: String
    let role: Role
    let handle: String
    let displayName: String
    let frozen: Bool
    let dailySendLimitCents: Int?
    let sentTodayCents: Int?
    let hasPin: Bool
  }
  struct Balances: Decodable {
    let cashCents: Int?
    let savingsCents: Int?
    let weekChangeCents: Int?
    let interestAccruedThisMonth: Double?
    let treasuryCents: Int?
  }

  let family: Family
  let me: Me
  let balances: Balances
  let members: [MemberCard]
  let requestsIncoming: [IncomingRequest]
  let requestsOutgoing: [OutgoingRequest]
  let unreadNotifications: Int
  /// Parents: kid orders still to hand over. Optional: older servers don't send it.
  let toHandOverCount: Int?
  /// Kids: register requests waiting for them.
  let storeRequests: [StoreSale]?
}

struct IncomingRequest: Decodable, Identifiable, Hashable {
  let requestId: String
  let from: MemberCard
  let amountCents: Int
  let memo: String?
  let createdAt: Date
  var id: String { requestId }
}

struct OutgoingRequest: Decodable, Identifiable, Hashable {
  let requestId: String
  let to: MemberCard
  let amountCents: Int
  let memo: String?
  let createdAt: Date
  var id: String { requestId }
}

// MARK: activity

struct ActivityPage: Decodable { let items: [ActivityItem] }

struct ActivityItem: Decodable, Identifiable, Hashable {
  enum Direction: String, Decodable { case incoming = "in", outgoing = "out", `internal`, other }

  let transactionId: String
  let seq: Int
  let kind: String
  let createdAt: Date
  let memo: String?
  let amountCents: Int
  let direction: Direction
  let from: MemberCard?
  let to: MemberCard?
  var id: String { transactionId }
}

// MARK: chores

enum ChoreStatus: String, Decodable {
  case open, claimed, submitted, sentBack = "sent_back", approved, expired, canceled
}

struct ChoresResponse: Decodable {
  let occurrences: [ChoreOccurrence]
  let templates: [ChoreTemplate]
}

struct ChoreOccurrence: Decodable, Identifiable, Hashable {
  let occurrenceId: String
  let choreId: String
  let title: String
  let priceCents: Int
  let forDate: String
  let dueAt: Date?
  let status: ChoreStatus
  let assignee: MemberCard?
  let hasPhoto: Bool
  let submitNote: String?
  let reviewNote: String?
  let submittedAt: Date?
  let reviewedAt: Date?
  var id: String { occurrenceId }
}

struct ChoreTemplate: Decodable, Identifiable, Hashable {
  let choreId: String
  let title: String
  let priceCents: Int
  let `repeat`: String
  let daysOfWeek: [Int]?
  let assignee: MemberCard?
  let dueOn: String?
  let dueTime: String?
  var id: String { choreId }
}

// MARK: notifications

struct NotificationsPage: Decodable { let items: [AppNotification] }

struct AppNotification: Decodable, Identifiable, Hashable {
  let id: String
  let seq: Int
  let kind: String
  let title: String
  let body: String
  let createdAt: Date
  let read: Bool
}

// MARK: kids (parents)

struct KidsResponse: Decodable { let kids: [KidSummary] }

struct KidSummary: Decodable, Identifiable, Hashable {
  struct Allowance: Decodable, Hashable {
    let amountCents: Int
    let frequency: String
    let weekday: Int?
    let dayOfMonth: Int?
    let nextRunOn: String
  }

  let membershipId: String
  let displayName: String
  let handle: String
  let cashCents: Int
  let savingsCents: Int
  let frozen: Bool
  let dailySendLimitCents: Int?
  let sentTodayCents: Int
  let hasPin: Bool
  let pinLockedUntil: Date?
  let allowance: Allowance?
  var id: String { membershipId }
}

// MARK: store

struct StoreItem: Decodable, Identifiable, Hashable {
  let itemId: String
  let name: String
  let emoji: String?
  let photoPath: String?
  let priceCents: Int
  /// nil = unlimited.
  let stock: Int?
  let kidCanBuy: Bool
  let sortOrder: Int
  var id: String { itemId }
  var soldOut: Bool { stock == 0 }
}

enum SaleStatus: String, Decodable {
  case awaitingPayment = "awaiting_payment", toHandOver = "to_hand_over", handedOver = "handed_over"
  case refunded, declined, canceled, expired

  var label: String {
    switch self {
    case .awaitingPayment: "Waiting to be paid"
    case .toHandOver: "Waiting for a parent"
    case .handedOver: "Handed over"
    case .refunded: "Refunded"
    case .declined: "Declined"
    case .canceled: "Canceled"
    case .expired: "Expired"
    }
  }
}

struct SaleLine: Decodable, Hashable {
  let itemId: String?
  let name: String
  let emoji: String?
  let unitPriceCents: Int
  let quantity: Int
}

struct StoreSale: Decodable, Identifiable, Hashable {
  let saleId: String
  let seq: Int
  let kid: MemberCard
  let channel: String
  let method: String?
  let status: SaleStatus
  let totalCents: Int
  let note: String?
  let memo: String?
  let lines: [SaleLine]
  let createdAt: Date
  let paidAt: Date?
  let handedOverAt: Date?
  let refundedAt: Date?
  let expiresAt: Date?
  let cardLast4: String?
  var id: String { saleId }

  var title: String { memo ?? "Store" }
  var emoji: String? { lines.first { $0.emoji != nil }?.emoji }
  var methodLabel: String {
    switch method {
    case "phone": "Bought on their phone"
    case "nfc": cardLast4.map { "Card •••• \($0)" } ?? "Card"
    case "qr": "Pay code"
    case "request": "Request"
    default: "Store"
    }
  }
}

struct StoreCard: Decodable, Identifiable, Hashable {
  let cardId: String
  let kid: MemberCard
  let uidLast4: String
  let perTapCapCents: Int
  let frozen: Bool
  var id: String { cardId }
}

struct StoreSnapshot: Decodable {
  let items: [StoreItem]
  let hasCards: Bool
  let toHandOver: [StoreSale]
  let myOrders: [StoreSale]
  let cards: [StoreCard]
}

struct SalesPage: Decodable { let items: [StoreSale]; let todayCents: Int }
struct SaleResult: Decodable { let sale: StoreSale }
struct ItemSaved: Decodable { let itemId: String }
struct CardAdded: Decodable { let cardId: String }
/// A kid's QR pay code: 60 seconds, works once.
struct PayCode: Decodable, Identifiable { let payCodeId: String; let code: String; let expiresAt: Date; var id: String { payCodeId } }
struct PayCodeStatus: Decodable { let status: String; let sale: StoreSale? }

// MARK: action results

struct OKResult: Decodable {}
struct CreatedFamily: Decodable { let familyId: String; let membershipId: String }
struct Invite: Decodable { let inviteId: String; let token: String; let expiresAt: Date; let kind: String }
struct Joined: Decodable { let familyId: String; let membershipId: String; let role: Role }
struct MoneyResult: Decodable { let transactionId: String?; let amountCents: Int? }
struct RequestCreated: Decodable { let requestId: String }
struct ChoreCreated: Decodable { let choreId: String }
struct PhotoUploaded: Decodable { let photoPath: String }
/// A one-time code a kid scans to sign in (10 minutes, single use).
struct KidLoginCode: Decodable, Identifiable { let membershipId: String; let code: String; let expiresAt: Date; var id: String { code } }
struct InvitePreview: Decodable { let kind: String; let familyName: String; let expiresAt: Date }
struct KidLoginTicket: Decodable { let ticket: String }
