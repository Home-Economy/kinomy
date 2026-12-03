// The register's cart: item id -> quantity, in the order items were added.
// Prices come from the store data; the server recomputes and checks the total.

export const emptyCart = { lines: [] }; // [{ item, qty }]

export function cartReducer(state, action) {
  switch (action.type) {
    case 'add': {
      const found = state.lines.find((l) => l.item.item_id === action.item.item_id);
      if (found) return cartReducer(state, { type: 'setQty', itemId: action.item.item_id, qty: found.qty + 1 });
      return { lines: [...state.lines, { item: action.item, qty: 1 }] };
    }
    case 'setQty': {
      const qty = Math.min(99, action.qty);
      return { lines: qty <= 0
        ? state.lines.filter((l) => l.item.item_id !== action.itemId)
        : state.lines.map((l) => (l.item.item_id === action.itemId ? { ...l, qty } : l)) };
    }
    case 'refresh': // new store data: keep quantities, update prices, drop removed items
      return { lines: state.lines.flatMap((l) => {
        const item = action.items.find((i) => i.item_id === l.item.item_id);
        return item ? [{ item, qty: l.qty }] : [];
      }) };
    case 'clear':
      return emptyCart;
    default:
      return state;
  }
}

export const cartTotal = (cart) => cart.lines.reduce((sum, l) => sum + l.item.price_cents * l.qty, 0);
export const cartCount = (cart) => cart.lines.reduce((n, l) => n + l.qty, 0);

/** The register_* arguments for this cart. */
export const cartArgs = (cart) => ({
  item_ids: cart.lines.map((l) => l.item.item_id),
  quantities: cart.lines.map((l) => l.qty),
  amount_cents: cartTotal(cart),
});
