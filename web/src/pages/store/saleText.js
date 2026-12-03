// Words for store sales, shared by the kid's orders, the parent's lists and receipts.

/** "Waiting for a parent" / "Handed over" / "Refunded" … */
export function statusLabel(sale) {
  return {
    awaiting_payment: 'Waiting to be paid',
    to_hand_over: 'Waiting for a parent',
    handed_over: 'Handed over',
    refunded: 'Refunded',
    declined: 'Declined',
    canceled: 'Canceled',
    expired: 'Expired',
  }[sale.status] ?? sale.status;
}

/** How it was paid. */
export function methodLabel(sale) {
  return {
    phone: 'Bought on their phone',
    nfc: sale.card_last4 ? `Card •••• ${sale.card_last4}` : 'Card',
    qr: 'Pay code',
    request: 'Request',
  }[sale.method] ?? 'Store';
}

/** The first line's emoji, for a sale's icon. */
export const saleEmoji = (sale) => sale.lines?.find((l) => l.emoji)?.emoji ?? null;
