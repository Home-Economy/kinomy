import ClerkKit
import Foundation

/// An error from the kinomy API. `code` is the server's stable code
/// (insufficient_funds, wrong_pin, ...).
struct APIError: Error, LocalizedError {
  let status: Int
  let code: String
  var detail: String?
  var attemptsLeft: Int?
  var lockedUntil: Date?

  var isPinError: Bool { ["wrong_pin", "pin_locked", "pin_not_set"].contains(code) }

  var errorDescription: String? {
    switch code {
    case "insufficient_funds": "Not enough money for that."
    case "daily_limit_exceeded": "That's over your daily sending limit" + (detail.map { " (\($0))." } ?? ".")
    case "wallet_frozen": "Your wallet is frozen. Ask a parent."
    case "wrong_pin":
      attemptsLeft.map { "Wrong PIN. \($0) \($0 == 1 ? "try" : "tries") left." } ?? "Wrong PIN."
    case "pin_locked": "Too many wrong PINs. Try again in 15 minutes."
    case "pin_not_set": "Set a PIN first."
    case "handle_taken": "That handle is taken in this family."
    case "invalid_handle": "Handles are 3–20 letters, numbers or underscores."
    case "invite_expired": "That code expired. Ask for a new one."
    case "invite_used": "That code was already used."
    case "invite_invalid": "That code isn't valid."
    case "already_member": "You're already in this family."
    case "already_claimed": "Someone already claimed that chore."
    case "not_a_member": "You're not in this family."
    case "parent_only": "Only parents can do that."
    case "request_not_pending": "That request was already handled."
    case "invalid_amount": "Enter an amount."
    case "memo_too_long": "Notes can be up to 140 characters."
    case "cannot_pay_self": "You can't pay yourself."
    case "invalid_recipient": "Parents share the family bank, so they can't pay each other."
    case "password_rejected": detail ?? "Clerk rejected that password."
    case "not_authenticated": "Please sign in again."
    case "rate_limited": "Slow down a little and try again."
    case "network": "Can't reach kinomy. Check your connection."
    case "login_code_invalid": "That sign-in code isn't valid. Ask a parent for a new one."
    case "login_code_used": "That sign-in code was already used. Ask a parent for a new one."
    case "login_code_expired": "That sign-in code expired. Ask a parent for a new one."
    case "login_create_failed": "Couldn't create your account. Try again in a moment."
    case "parent_invite": "That code is for a parent. Create your account first, then you'll join."
    case "invalid_name": "Enter your name (up to 40 characters)."
    case "login_failed": "Couldn't sign in. Try again."
    case "not_kid": "Only kids can buy from the store."
    case "item_not_found": "That item isn't in the store anymore."
    case "out_of_stock": "Sold out" + (detail.map { " (\($0))." } ?? ".")
    case "price_changed": "The price just changed. Take another look."
    case "code_invalid": "That pay code expired. Ask for a new one."
    case "code_used": "That pay code was already used."
    case "card_not_found": "This card isn't set up."
    case "card_frozen": "This card is frozen."
    case "card_in_use": "That card is already set up."
    case "over_card_limit": detail ?? "That's over this card's limit."
    case "request_closed": "This request is closed."
    case "request_expired": "This request expired."
    case "sale_not_found": "Couldn't find that sale."
    case "sale_not_pending": "That order was already handled."
    case "sale_not_paid": "That sale wasn't paid."
    case "already_refunded": "Already refunded."
    case "kids_only": "Only kids can do that."
    case "unsupported_image": "Use a JPEG, PNG or WebP photo."
    case "trading_disabled": "Trading is turned off for you."
    case "stocks_disabled": "Stocks aren't available in this family yet."
    case "shorting_disabled": "Shorting is turned off for you."
    case "over_investing_cap": "That's over your investing limit."
    case "below_minimum": "The minimum is $1."
    case "whole_shares_only": "Shorts are whole shares only."
    case "insufficient_position": "You don't have that many shares."
    case "has_long_position": "Sell your shares before shorting."
    case "has_short_position": "Cover your short before buying."
    case "crypto_long_only": "Crypto can't be shorted."
    case "not_tradable": "This can't be traded right now."
    case "not_fractionable": "This one trades in whole shares."
    case "order_not_open": "That order is already closed."
    case "order_not_found": "Couldn't find that order."
    case "invalid_order": "Check the order details."
    case "instrument_not_found": "Couldn't find that stock or coin."
    case "kid_only": "Only kids can trade."
    case "invalid_exit": "Auto-sell has to be above the price and the loss limit below it (the other way round for a short)."
    case "order_not_modifiable": "That order can't be changed."
    case "unlock_expired": "Your trading unlock ran out. Enter your PIN again."
    case "market_data_unavailable": "Charts aren't available right now."
    default: detail ?? "Something went wrong."
    }
  }
}

/// Talks to the kinomy API. Every call carries the Clerk session token.
/// Money logic lives on the server; this only sends requests.
@MainActor
final class APIClient {
  static let shared = APIClient()

  private let session: URLSession = {
    let config = URLSessionConfiguration.default
    config.timeoutIntervalForRequest = 20
    config.waitsForConnectivity = false
    return URLSession(configuration: config)
  }()

  let decoder: JSONDecoder = {
    let d = JSONDecoder()
    d.keyDecodingStrategy = .convertFromSnakeCase
    d.dateDecodingStrategy = .custom { decoder in
      let raw = try decoder.singleValueContainer().decode(String.self)
      if let date = PostgresDate.parse(raw) { return date }
      throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "bad date \(raw)"))
    }
    return d
  }()

  /// A fresh key for one user intent (one tap of Pay). Reuse it on retries.
  static func newIdempotencyKey() -> String { UUID().uuidString }

  // MARK: RPC

  /// POST /api/rpc/<fn>. nil arguments are sent as JSON null.
  func call<T: Decodable>(_ fn: String, _ args: [String: Any?] = [:], as _: T.Type = T.self) async throws -> T {
    var body: [String: Any] = [:]
    for (k, v) in args { body[k] = v ?? NSNull() }
    let data = try JSONSerialization.data(withJSONObject: body)
    return try await send(path: "/api/rpc/\(fn)", method: "POST", body: data, contentType: "application/json")
  }

  @discardableResult
  func run(_ fn: String, _ args: [String: Any?] = [:]) async throws -> OKResult {
    try await call(fn, args)
  }

  // MARK: Parent admin

  func resetKidPassword(familyId: String, kidId: String, password: String) async throws {
    let body = try JSONSerialization.data(withJSONObject: ["password": password])
    let _: OKResult = try await send(path: "/api/families/\(familyId)/kids/\(kidId)/password", method: "POST", body: body)
  }

  func signOutKidEverywhere(familyId: String, kidId: String) async throws {
    let _: OKResult = try await send(path: "/api/families/\(familyId)/kids/\(kidId)/sign-out-everywhere", method: "POST", body: Data("{}".utf8))
  }

  func removeKid(familyId: String, kidId: String, pin: String, idempotencyKey: String) async throws {
    let body = try JSONSerialization.data(withJSONObject: ["pin": pin, "idempotency_key": idempotencyKey])
    let _: OKResult = try await send(path: "/api/families/\(familyId)/kids/\(kidId)", method: "DELETE", body: body)
  }

  // MARK: Kid accounts

  /// Signed out: which family an invite is for, and whether it's a kid invite.
  func invitePreview(token: String) async throws -> InvitePreview {
    try await signedOutPost("/auth/invite-preview", ["token": token])
  }

  /// Signed out: a kid scanned a parent's invite and picked a name and handle.
  /// The server makes their login and returns a Clerk sign-in ticket.
  func kidSignup(token: String, displayName: String, handle: String) async throws -> String {
    let r: KidLoginTicket = try await signedOutPost("/auth/kid-signup",
      ["token": token, "display_name": displayName, "handle": handle])
    return r.ticket
  }

  /// Signed out: trade a parent's sign-in code for a Clerk sign-in ticket.
  func kidLoginTicket(code: String) async throws -> String {
    let r: KidLoginTicket = try await signedOutPost("/auth/kid-login", ["code": code])
    return r.ticket
  }

  private func signedOutPost<T: Decodable>(_ path: String, _ body: [String: String]) async throws -> T {
    var request = URLRequest(url: AppConfig.apiURL.appending(path: path))
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONSerialization.data(withJSONObject: body)
    let (data, response) = try await perform(request)
    guard (200..<300).contains(response.statusCode) else { throw error(from: data, status: response.statusCode) }
    return try decoder.decode(T.self, from: data)
  }

  // MARK: Chore photos

  func uploadChorePhoto(familyId: String, occurrenceId: String, jpeg: Data) async throws -> String {
    let boundary = "kinomy-\(UUID().uuidString)"
    var body = Data()
    body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"photo\"; filename=\"chore.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
    body.append(jpeg)
    body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
    let result: PhotoUploaded = try await send(
      path: "/api/families/\(familyId)/chore-occurrences/\(occurrenceId)/photo", method: "POST",
      body: body, contentType: "multipart/form-data; boundary=\(boundary)")
    return result.photoPath
  }

  func chorePhoto(familyId: String, occurrenceId: String) async throws -> Data {
    var request = try await authorizedRequest(path: "/api/families/\(familyId)/chore-occurrences/\(occurrenceId)/photo", method: "GET")
    request.cachePolicy = .returnCacheDataElseLoad
    let (data, response) = try await perform(request)
    guard (200..<300).contains(response.statusCode) else { throw error(from: data, status: response.statusCode) }
    return data
  }

  // MARK: Store item photos

  func uploadItemPhoto(familyId: String, jpeg: Data) async throws -> String {
    let boundary = "kinomy-\(UUID().uuidString)"
    var body = Data()
    body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"photo\"; filename=\"item.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
    body.append(jpeg)
    body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
    let result: PhotoUploaded = try await send(
      path: "/api/families/\(familyId)/store-items/photo", method: "POST",
      body: body, contentType: "multipart/form-data; boundary=\(boundary)")
    return result.photoPath
  }

  func itemPhoto(familyId: String, itemId: String) async throws -> Data {
    var request = try await authorizedRequest(path: "/api/families/\(familyId)/store-items/\(itemId)/photo", method: "GET")
    request.cachePolicy = .returnCacheDataElseLoad
    let (data, response) = try await perform(request)
    guard (200..<300).contains(response.statusCode) else { throw error(from: data, status: response.statusCode) }
    return data
  }

  // MARK: Plumbing

  func bearerToken() async throws -> String {
    guard let token = try await Clerk.shared.auth.getToken() else {
      throw APIError(status: 401, code: "not_authenticated")
    }
    return token
  }

  private func authorizedRequest(path: String, method: String) async throws -> URLRequest {
    var request = URLRequest(url: AppConfig.apiURL.appending(path: path))
    request.httpMethod = method
    request.setValue("Bearer \(try await bearerToken())", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    return request
  }

  private func send<T: Decodable>(path: String, method: String, body: Data?, contentType: String = "application/json") async throws -> T {
    var request = try await authorizedRequest(path: path, method: method)
    request.httpBody = body
    request.setValue(contentType, forHTTPHeaderField: "Content-Type")
    let (data, response) = try await perform(request)
    guard (200..<300).contains(response.statusCode) else { throw error(from: data, status: response.statusCode) }
    if T.self == OKResult.self { return OKResult() as! T }
    return try decoder.decode(T.self, from: data)
  }

  private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
    do {
      let (data, response) = try await session.data(for: request)
      return (data, response as! HTTPURLResponse)
    } catch {
      throw APIError(status: 0, code: "network")
    }
  }

  private struct ErrorBody: Decodable {
    let error: String?
    let detail: String?
    let attemptsLeft: Int?
    let lockedUntil: Date?
  }

  private func error(from data: Data, status: Int) -> APIError {
    let body = try? decoder.decode(ErrorBody.self, from: data)
    return APIError(status: status, code: body?.error ?? "server_error", detail: body?.detail,
                    attemptsLeft: body?.attemptsLeft, lockedUntil: body?.lockedUntil)
  }
}

// MARK: - Trading
//
// One method per trading RPC (names match server/src/routes/rpc.js), plus the
// market data endpoints. Prices and quantities go out as decimal strings.

extension APIClient {
  func marketStatus(familyId: String) async throws -> MarketStatus {
    try await call("market_status", ["family_id": familyId])
  }

  func marketSearch(familyId: String, query: String) async throws -> [QuoteRow] {
    let r: SearchResults = try await call("market_search", ["family_id": familyId, "query": String(query.prefix(40))])
    return r.results
  }

  func instrument(familyId: String, symbol: String) async throws -> InstrumentDetail {
    try await call("instrument", ["family_id": familyId, "symbol": symbol])
  }

  func portfolio(familyId: String) async throws -> Portfolio {
    try await call("portfolio", ["family_id": familyId])
  }

  func kidPortfolio(familyId: String, kidId: String) async throws -> Portfolio {
    try await call("kid_portfolio", ["family_id": familyId, "kid_id": kidId])
  }

  func orders(familyId: String, kidId: String? = nil, status: String? = nil, beforeSeq: Int? = nil, limit: Int = 50) async throws -> OrdersPage {
    try await call("orders", ["family_id": familyId, "kid_id": kidId, "status": status, "before_seq": beforeSeq, "limit": limit])
  }

  /// Size with amountCents, quantity or sizePct (1–100 of Max, sized by the server).
  /// Auth is the trading unlock token (see TradeUnlock).
  func placeOrder(familyId: String, symbol: String, side: OrderSide, type: OrderType,
                  amountCents: Int?, quantity: String?, sizePct: Int?, limitPrice: String?, stopPrice: String?,
                  takeProfitPrice: String?, stopLossPrice: String?,
                  unlockToken: String, idempotencyKey: String) async throws -> Order {
    let r: OrderPlaced = try await call("place_order", [
      "family_id": familyId, "symbol": symbol, "side": side.rawValue, "type": type.rawValue,
      "amount_cents": amountCents, "quantity": quantity, "size_pct": sizePct,
      "limit_price": limitPrice, "stop_price": stopPrice,
      "take_profit_price": takeProfitPrice, "stop_loss_price": stopLossPrice,
      "unlock_token": unlockToken, "idempotency_key": idempotencyKey,
    ])
    return r.order
  }

  /// Sets, moves or removes (both nil) a position's auto-sell and loss limit.
  func setPositionExits(familyId: String, symbol: String, takeProfitPrice: String?, stopLossPrice: String?,
                        unlockToken: String) async throws -> PositionExits? {
    let r: ExitsSaved = try await call("set_position_exits", [
      "family_id": familyId, "symbol": symbol, "take_profit_price": takeProfitPrice,
      "stop_loss_price": stopLossPrice, "unlock_token": unlockToken,
    ])
    return r.exits
  }

  /// One PIN opens trading for 15 minutes.
  func unlockTrading(familyId: String, pin: String) async throws -> TradingUnlocked {
    try await call("unlock_trading", ["family_id": familyId, "pin": pin])
  }

  func lockTrading(familyId: String, unlockToken: String) async throws {
    try await run("lock_trading", ["family_id": familyId, "unlock_token": unlockToken])
  }

  func cancelOrder(familyId: String, orderId: String) async throws {
    try await run("cancel_order", ["family_id": familyId, "order_id": orderId])
  }

  func watchlist(familyId: String) async throws -> [QuoteRow] {
    let r: WatchlistResponse = try await call("watchlist", ["family_id": familyId])
    return r.items
  }

  func setWatchlist(familyId: String, symbols: [String]) async throws -> [QuoteRow] {
    let r: WatchlistResponse = try await call("set_watchlist", ["family_id": familyId, "symbols": symbols])
    return r.items
  }

  func portfolioHistory(familyId: String, kidId: String? = nil, range: String) async throws -> PortfolioHistory {
    try await call("portfolio_history", ["family_id": familyId, "kid_id": kidId, "range": range])
  }

  func leaderboard(familyId: String, period: String) async throws -> LeaderboardResponse {
    try await call("leaderboard", ["family_id": familyId, "period": period])
  }

  func setTradingControls(familyId: String, kidId: String, tradingEnabled: Bool? = nil,
                          shortingEnabled: Bool? = nil, investingCapPct: Int? = nil) async throws -> TradingControls {
    let r: ControlsSaved = try await call("set_trading_controls", [
      "family_id": familyId, "kid_id": kidId, "trading_enabled": tradingEnabled,
      "shorting_enabled": shortingEnabled, "investing_cap_pct": investingCapPct,
    ])
    return r.controls
  }

  /// Chart bars, oldest first (GET /api/market/bars).
  func marketBars(familyId: String, symbol: String, range: String) async throws -> [BarsResponse.Bar] {
    var c = URLComponents()
    c.queryItems = [.init(name: "family_id", value: familyId), .init(name: "symbol", value: symbol), .init(name: "range", value: range)]
    var request = try await authorizedRequest(path: "/api/market/bars", method: "GET")
    if let url = request.url, var full = URLComponents(url: url, resolvingAgainstBaseURL: false) {
      full.queryItems = c.queryItems
      request.url = full.url
    }
    let (data, response) = try await perform(request)
    guard (200..<300).contains(response.statusCode) else { throw error(from: data, status: response.statusCode) }
    return try decoder.decode(BarsResponse.self, from: data).bars
  }
}

/// Postgres JSON timestamps look like 2026-12-03T12:13:14.123456+00:00.
enum PostgresDate {
  private static let formats = [
    "yyyy-MM-dd'T'HH:mm:ss.SSSSSSXXXXX",
    "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX",
    "yyyy-MM-dd'T'HH:mm:ssXXXXX",
  ].map { format -> DateFormatter in
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = format
    return f
  }

  static func parse(_ raw: String) -> Date? {
    for f in formats { if let d = f.date(from: raw) { return d } }
    // Other fraction lengths: trim to 6 digits and retry.
    if let dot = raw.firstIndex(of: "."), let tz = raw[dot...].firstIndex(where: { $0 == "+" || $0 == "-" || $0 == "Z" }) {
      var digits = String(raw[raw.index(after: dot)..<tz])
      digits = String((digits + "000000").prefix(6))
      return formats[0].date(from: String(raw[..<dot]) + "." + digits + String(raw[tz...]))
    }
    return nil
  }
}
