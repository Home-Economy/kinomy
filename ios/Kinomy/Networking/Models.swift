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
  /// Kids: positions value and today's change. Optional: older servers don't send it.
  let investing: Investing?

  struct Investing: Decodable { let valueCents: Int; let dayChangeCents: Int; let tradingEnabled: Bool }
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
  /// Trades only: the profit (+) or loss (−) settled; amountCents is what moved into or out of Cash.
  let pnlCents: Int?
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
  /// A sticker id from Stickers.all; unknown ids fall back to the emoji.
  let icon: String?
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
  let icon: String?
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
  /// The first line with a picture, for the sale's icon.
  var artLine: SaleLine? { lines.first { $0.icon != nil || $0.emoji != nil } }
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

// MARK: trading
//
// Prices and quantities arrive as decimal strings ("231.4", "0.0216076") so
// nothing is lost to floating point; they decode into Decimal. Cents stay Int
// (64-bit on iOS). Times on quotes stay strings: they are only shown.

/// A Decimal decoded from the API's decimal strings (null allowed).
@propertyWrapper
struct DecimalString: Decodable, Hashable {
  var wrappedValue: Decimal?

  init(wrappedValue: Decimal?) { self.wrappedValue = wrappedValue }

  init(from decoder: Decoder) throws {
    let c = try decoder.singleValueContainer()
    if c.decodeNil() { wrappedValue = nil; return }
    // Market bars from Alpaca carry plain JSON numbers; those are display-only.
    guard let raw = try? c.decode(String.self) else {
      wrappedValue = try c.decode(Decimal.self)
      return
    }
    guard let d = Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX")) else {
      throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "bad decimal \(raw)"))
    }
    wrappedValue = d
  }
}

extension KeyedDecodingContainer {
  // A missing key decodes as nil, like an Optional.
  func decode(_: DecimalString.Type, forKey key: Key) throws -> DecimalString {
    try decodeIfPresent(DecimalString.self, forKey: key) ?? DecimalString(wrappedValue: nil)
  }
}

enum InstrumentKind: String, Decodable { case stock, etf, crypto }
enum OrderSide: String, Decodable, CaseIterable, Identifiable { case buy, sell, short, cover; var id: String { rawValue } }
enum OrderType: String, Decodable, CaseIterable, Identifiable { case market, limit, stop; var id: String { rawValue } }
enum OrderStatus: String, Decodable { case open, filled, canceled, expired }

/// A symbol with its latest price (search results, watchlist rows).
struct QuoteRow: Decodable, Hashable, Identifiable {
  let symbol: String
  let name: String
  let kind: InstrumentKind
  @DecimalString var price: Decimal?
  let priceTime: String?
  @DecimalString var prevClose: Decimal?
  var id: String { symbol }
}

struct Position: Decodable, Hashable, Identifiable {
  let symbol: String
  let name: String
  let kind: InstrumentKind
  @DecimalString var price: Decimal?
  @DecimalString var prevClose: Decimal?
  let side: String            // long | short
  @DecimalString var quantity: Decimal?
  @DecimalString var avgCost: Decimal?
  let costBasisCents: Int
  let entryValueCents: Int
  let marginCents: Int
  let valueCents: Int
  let gainCents: Int
  let dayChangeCents: Int
  /// Today's split: shares held since before today (moving from prevClose),
  /// and shares opened today with what was paid (or received) for them.
  @DecimalString var dayBaseQuantity: Decimal?
  @DecimalString var dayNewQuantity: Decimal?
  let dayNewCents: Int?
  @DecimalString var coverage: Decimal?
  /// The open auto-sell / loss limit watching this position.
  let exits: PositionExits?
  var id: String { symbol }
  var isShort: Bool { side == "short" }
}

/// A position's exits: auto-sell (take profit) and loss limit (stop loss).
struct PositionExits: Decodable, Hashable {
  struct Leg: Decodable, Hashable {
    let orderId: String
    @DecimalString var price: Decimal?
  }
  let takeProfit: Leg?
  let stopLoss: Leg?
  var isEmpty: Bool { takeProfit == nil && stopLoss == nil }
}

/// What Max would size right now: dollars for a fractional buy, otherwise a quantity.
struct MaxSize: Decodable, Hashable {
  let amountCents: Int?
  @DecimalString var quantity: Decimal?
}

struct MaxSizes: Decodable, Hashable {
  let buy: MaxSize?
  let sell: MaxSize?
  let short: MaxSize?
  let cover: MaxSize?

  subscript(side: OrderSide) -> MaxSize? {
    switch side {
    case .buy: buy
    case .sell: sell
    case .short: short
    case .cover: cover
    }
  }
}

struct TradingControls: Decodable, Hashable {
  let tradingEnabled: Bool
  let shortingEnabled: Bool
  let investingCapPct: Int
  let frozen: Bool?
}

struct Portfolio: Decodable {
  let membershipId: String
  let valueCents: Int
  let dayChangeCents: Int
  let cashCents: Int?
  let buyingPowerCents: Int
  let investedCents: Int
  let capCents: Int
  let controls: TradingControls
  let positions: [Position]
  /// kid_portfolio (parents) only.
  let orders: [Order]?
}

struct Order: Decodable, Hashable, Identifiable {
  let id: String
  let seq: Int
  let membershipId: String
  let symbol: String
  let name: String
  let kind: InstrumentKind
  let side: OrderSide
  let type: OrderType
  let amountCents: Int?
  @DecimalString var quantity: Decimal?
  @DecimalString var limitPrice: Decimal?
  @DecimalString var stopPrice: Decimal?
  let status: OrderStatus
  let placedAt: Date
  let filledAt: Date?
  @DecimalString var fillPrice: Decimal?
  @DecimalString var fillQuantity: Decimal?
  let fillCents: Int?
  let cancelReason: String?
  /// "take_profit" or "stop_loss" when this order is a position's exit.
  let exitRole: String?
  /// Exits that attach to the position when this entry order fills.
  @DecimalString var takeProfitPrice: Decimal?
  @DecimalString var stopLossPrice: Decimal?
}

struct OrdersPage: Decodable { let orders: [Order]; let nextBeforeSeq: Int? }
struct OrderPlaced: Decodable { let order: Order }
struct ControlsSaved: Decodable { let controls: TradingControls }

struct InstrumentDetail: Decodable {
  let symbol: String
  let name: String
  let kind: InstrumentKind
  @DecimalString var price: Decimal?
  let priceTime: String?
  @DecimalString var prevClose: Decimal?
  let exchange: String?
  let fractionable: Bool
  let shortable: Bool
  let tradable: Bool
  let position: Position?
  let openOrders: [Order]
  let watching: Bool
  /// Max sizes per side (kids only).
  let max: MaxSizes?
}

/// GET /api/market/stats. Prices are nil when the vendor has nothing; coins
/// add volume (USD) and the all-time high on Coinbase.
struct MarketStatsResponse: Decodable {
  let stats: MarketStats
}

struct MarketStats: Decodable {
  @DecimalString var open: Decimal?
  @DecimalString var high: Decimal?
  @DecimalString var low: Decimal?
  @DecimalString var volumeUsd: Decimal?
  @DecimalString var volume30dUsd: Decimal?
  @DecimalString var high52w: Decimal?
  @DecimalString var low52w: Decimal?
  @DecimalString var allTimeHigh: Decimal?
  let allTimeHighAt: String?
}

struct TradingUnlocked: Decodable { let unlockToken: String; let expiresAt: Date }
struct ExitsSaved: Decodable { let exits: PositionExits? }

struct MarketStatus: Decodable {
  let stocksEnabled: Bool
  let marketOpen: Bool
  let stockFeedStale: Bool
  let cryptoFeedStale: Bool
}

struct SearchResults: Decodable { let results: [QuoteRow] }
struct WatchlistResponse: Decodable { let items: [QuoteRow] }

struct PortfolioHistory: Decodable {
  struct Point: Decodable, Hashable { let at: Date; let valueCents: Int }
  let range: String
  let points: [Point]
}

struct LeaderboardResponse: Decodable {
  struct Entry: Decodable, Identifiable, Hashable {
    let membershipId: String
    let displayName: String
    let handle: String
    let returnBps: Int?
    let investing: Bool
    var id: String { membershipId }
  }
  let period: String
  let entries: [Entry]
}

/// GET /api/market/bars: {t (unix seconds), o, h, l, c, v} with decimal strings.
struct BarsResponse: Decodable {
  struct Bar: Decodable, Hashable {
    let t: Int
    @DecimalString var o: Decimal?
    @DecimalString var h: Decimal?
    @DecimalString var l: Decimal?
    @DecimalString var c: Decimal?
  }
  let bars: [Bar]
}

/// A live price from the realtime socket.
struct LiveQuote: Hashable {
  let price: Decimal
  let prevClose: Decimal?
  let time: String?
}
