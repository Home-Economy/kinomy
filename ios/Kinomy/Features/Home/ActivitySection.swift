import SwiftUI

struct ActivitySection: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    VStack(alignment: .leading, spacing: Theme.Spacing.m) {
      Text("Activity").sectionLabel().padding(.leading, Theme.Spacing.s)
      if model.activity.isEmpty {
        Card {
          VStack(spacing: Theme.Spacing.m) {
            Mascot(pose: .sleeping, size: 80)
            Text("Nothing here yet").font(Theme.body(16, weight: .semibold)).foregroundStyle(Theme.text)
            Text(model.isParent ? "Send some money or post a chore to get started." : "Do a chore or ask for your allowance.")
              .font(Theme.body(14)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
          }
          .frame(maxWidth: .infinity)
        }
      } else {
        LazyVStack(spacing: 0) {
          ForEach(Array(model.activity.enumerated()), id: \.element.id) { index, item in
            ActivityRow(item: item, isParent: model.isParent)
              .padding(.horizontal, Theme.Spacing.l)
              .padding(.vertical, Theme.Spacing.m)
              .staggeredAppear(min(index, 6))
              .transition(.asymmetric(
                insertion: .move(edge: .top).combined(with: .opacity),
                removal: .opacity
              ))
              .onAppear {
                if item.id == model.activity.last?.id { Task { await model.loadMoreActivity() } }
              }
            if item.id != model.activity.last?.id {
              Rectangle().fill(Theme.divider).frame(height: 1).padding(.leading, 68)
            }
          }
        }
        .animation(KinomyMotion.snappy, value: model.activity.map(\.id))
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
      }
    }
  }
}

struct ActivityRow: View {
  let item: ActivityItem
  let isParent: Bool

  var body: some View {
    HStack(spacing: Theme.Spacing.m) {
      IconCircle(systemName: icon, tint: iconTint, background: iconTint.opacity(0.16))
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(Theme.body(16, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
        Text(subtitle).font(Theme.body(13)).foregroundStyle(Theme.muted).lineLimit(1)
      }
      Spacer(minLength: Theme.Spacing.s)
      Text(amountText)
        .font(Theme.body(16, weight: .semibold))
        .monospacedDigit()
        .foregroundStyle(item.direction == .incoming ? Theme.gain : Theme.text)
    }
    .accessibilityElement(children: .combine)
  }

  private var amountText: String {
    switch item.direction {
    case .incoming: "+" + Money.format(item.amountCents)
    case .outgoing: "-" + Money.format(item.amountCents)
    default: Money.format(item.amountCents)
    }
  }

  private var title: String {
    let from = item.from?.displayName ?? "Family bank"
    let to = item.to?.displayName ?? "Family bank"
    switch item.kind {
    case "savings_deposit": return "Moved to Savings"
    case "savings_withdrawal": return "Moved from Savings"
    case "interest": return "Interest"
    case "allowance": return isParent ? "Allowance to \(to)" : "Allowance"
    case "chore_payout": return item.memo ?? "Chore"
    case "member_removal": return "\(from) left"
    case "store_purchase": return isParent ? "\(from) at the store" : "Store"
    case "store_refund": return isParent ? "Store refund to \(to)" : "Store refund"
    case "trade_buy", "trade_sell", "short_open", "short_cover", "margin_call", "position_closeout":
      let verb = switch item.kind {
      case "trade_buy": "Bought"
      case "trade_sell": "Sold"
      case "short_open": "Shorted"
      case "short_cover": "Covered"
      case "margin_call": "Margin call"
      default: "Closed out"
      }
      let who = isParent ? (item.from?.displayName ?? item.to?.displayName).map { "\($0) · " } ?? "" : ""
      return "\(who)\(verb) \(item.memo ?? "")".trimmingCharacters(in: .whitespaces)
    default:
      switch item.direction {
      case .incoming: return from
      case .outgoing: return to
      default: return "\(from) → \(to)"
      }
    }
  }

  private var subtitle: String {
    let when = item.createdAt.formatted(.relative(presentation: .named))
    // A sell or cover's profit or loss replaces "Investing", which the icon and title already say.
    if let pnl = item.pnlCents, pnl != 0 {
      return "\(pnl > 0 ? "Made" : "Lost") \(Money.format(abs(pnl))) · \(when)"
    }
    let label: String = switch item.kind {
    case "payment", "parent_send": item.memo ?? "Payment"
    case "request_payment": item.memo ?? "Request"
    case "parent_charge": item.memo.map { "Charge · \($0)" } ?? "Charge"
    case "chore_payout": isParent ? "Chore · \(item.to?.displayName ?? "")" : "Chore"
    case "interest": "Savings"
    case "store_purchase": item.memo ?? "Store"
    case "store_refund": item.memo.map { $0.replacingOccurrences(of: "Refund: ", with: "") } ?? "Refund"
    case "margin_call": "Short bought back"
    case "trade_buy", "trade_sell", "short_open", "short_cover", "position_closeout": "Investing"
    default: ""
    }
    return label.isEmpty ? when : "\(label) · \(when)"
  }

  private var icon: String {
    switch item.kind {
    case "savings_deposit", "savings_withdrawal": "building.columns.fill"
    case "interest": "percent"
    case "allowance": "calendar"
    case "chore_payout": "checkmark.seal.fill"
    case "parent_charge": "minus.circle.fill"
    case "member_removal": "person.fill.xmark"
    case "store_purchase": "bag.fill"
    case "store_refund": "arrow.uturn.backward"
    case "trade_buy", "short_cover", "margin_call": "chart.line.uptrend.xyaxis"
    case "trade_sell", "short_open", "position_closeout": "chart.line.downtrend.xyaxis"
    default: item.direction == .incoming ? "arrow.down.left" : "arrow.up.right"
    }
  }

  private var iconTint: Color {
    item.direction == .incoming ? Theme.gain : Theme.accentText
  }
}
