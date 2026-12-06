import { useCallback, useEffect, useReducer, useState } from 'react';
import { useNavigate } from 'react-router';
import { Lock, Minus, Plus, ShoppingCart } from 'lucide-react';
import { Button, EmptyState, ErrorText, IconButton, Segmented, Skeleton } from '../../components/ui.jsx';
import { usePin } from '../../components/PinProvider.jsx';
import { rpc } from '../../lib/api.js';
import { formatMoney } from '../../lib/money.js';
import { useFamily } from '../../state/FamilyProvider.jsx';
import ItemTile from '../store/ItemTile.jsx';
import { useStore } from '../store/useStore.js';
import { cartArgs, cartCount, cartReducer, emptyCart } from './Cart.js';
import Checkout from './Checkout.jsx';
import Keypad from './Keypad.jsx';

/**
 * The register: full screen, no navigation. Leaving needs the parent's PIN,
 * so a kid at the family tablet can't wander into Send.
 */
export default function RegisterPage() {
  const { familyId, home } = useFamily();
  const { data, error, reload } = useStore();
  const askPin = usePin();
  const navigate = useNavigate();
  const [mode, setMode] = useState('items');
  const [cart, dispatch] = useReducer(cartReducer, emptyCart);
  const [cents, setCents] = useState(0);
  const [note, setNote] = useState('');
  const [checkout, setCheckout] = useState(false);
  const [cartOpen, setCartOpen] = useState(false); // phones: the cart is a sheet

  useEffect(() => { if (data) dispatch({ type: 'refresh', items: data.items }); }, [data]);
  useRegisterLock();

  const args = mode === 'items' ? cartArgs(cart) : { item_ids: null, quantities: null, amount_cents: cents, note: note.trim() || null };
  const total = args.amount_cents;

  const reset = useCallback(() => {
    dispatch({ type: 'clear' });
    setCents(0);
    setNote('');
    setCheckout(false);
    setCartOpen(false);
  }, []);

  async function close() {
    const ok = await askPin((pin) => rpc('verify_pin', { family_id: familyId, pin }), { title: 'Close the register', subtitle: 'Parent PIN' });
    if (ok) { unlockRegister(); navigate('/store'); }
  }

  const panel = checkout ? (
    <Checkout args={args} onBack={() => setCheckout(false)} onPaid={reset} onStale={reload} />
  ) : (
    <CartPanel cart={cart} dispatch={dispatch} mode={mode} total={total} onCharge={() => { setCheckout(true); setCartOpen(true); }} />
  );

  return (
    <div className="flex h-dvh flex-col bg-bg">
      <header className="flex items-center justify-between gap-3 border-b border-line px-5 py-3">
        <div className="flex min-w-0 items-center gap-3">
          <span className="title text-[22px]">Register</span>
          <span className="truncate text-[15px] text-muted">{home.family.name}</span>
        </div>
        <div className="flex items-center gap-3">
          <div className="w-52"><Segmented label="Mode" value={mode} onChange={(m) => { if (!checkout) setMode(m); }} options={[['items', 'Items'], ['keypad', 'Keypad']]} /></div>
          <IconButton label="Close register" onClick={close}><Lock className="size-5" /></IconButton>
        </div>
      </header>

      <div className="flex min-h-0 flex-1">
        <main className="min-h-0 flex-1 overflow-y-auto p-5">
          {mode === 'keypad' ? (
            <Keypad cents={cents} onChange={setCents} note={note} onNote={setNote} />
          ) : !data ? (error ? <ErrorText error={error} /> : <SkeletonGrid />)
            : data.items.length === 0 ? <EmptyState pose="thinking" title="No items yet" body="Add items in Store → Items, or use the keypad." />
              : (
                <ul className="grid grid-cols-[repeat(auto-fill,minmax(140px,1fr))] gap-3">
                  {data.items.map((item) => {
                    const inCart = cart.lines.find((l) => l.item.item_id === item.item_id)?.qty ?? 0;
                    const left = item.stock == null ? null : item.stock - inCart;
                    return (
                      <li key={item.item_id} className="min-w-0">
                        <ItemTile familyId={familyId} item={{ ...item, stock: left }} badge={inCart}
                          onClick={() => { if (!checkout) dispatch({ type: 'add', item }); }} />
                      </li>
                    );
                  })}
                </ul>
              )}
        </main>
        <aside aria-label="Cart" className="hidden w-[min(400px,40vw)] shrink-0 overflow-y-auto border-l border-line bg-surface p-5 md:block">{panel}</aside>
      </div>

      {/* Phones and narrow tablets: a bottom bar, and the cart as a sheet. */}
      <div className="border-t border-divider p-4 pb-[max(1rem,env(safe-area-inset-bottom))] md:hidden">
        <Button className="w-full" disabled={!(total > 0)} onClick={() => setCartOpen(true)}>
          <ShoppingCart className="size-5" /> {mode === 'items' && cartCount(cart) ? `${cartCount(cart)} · ` : ''}Charge {formatMoney(total)}
        </Button>
      </div>
      {cartOpen && (
        <div className="fixed inset-0 z-20 flex flex-col justify-end bg-black/60 md:hidden" onClick={(e) => { if (e.target === e.currentTarget && !checkout) setCartOpen(false); }}>
          <div className="animate-sheet max-h-[90dvh] overflow-y-auto rounded-t-xl border-t border-line bg-surface p-5">{panel}</div>
        </div>
      )}
    </div>
  );
}

function SkeletonGrid() {
  return (
    <div className="grid grid-cols-[repeat(auto-fill,minmax(140px,1fr))] gap-3">
      {[0, 1, 2, 3, 4, 5].map((i) => <Skeleton key={i} className="aspect-[4/5] rounded-lg" />)}
    </div>
  );
}

function CartPanel({ cart, dispatch, mode, total, onCharge }) {
  return (
    <div className="flex flex-col gap-4">
      <h2 className="section-label">{mode === 'items' ? 'Cart' : 'Amount'}</h2>
      {mode === 'items' && (cart.lines.length === 0 ? (
        <p className="rounded-md border border-dashed border-line-strong py-8 text-center text-[14px] text-muted">Tap an item to add it.</p>
      ) : (
        <ul className="divide-y divide-divider">
          {cart.lines.map(({ item, qty }) => (
            <li key={item.item_id} className="flex items-center gap-3 py-2.5">
              <span aria-hidden className="w-7 text-center text-[20px]">{item.emoji ?? '•'}</span>
              <span className="min-w-0 flex-1">
                <span className="block truncate text-[15px] font-semibold">{item.name}</span>
                <span className="block text-[13px] tabular-nums text-muted">{formatMoney(item.price_cents)}</span>
              </span>
              <IconButton label={`One less ${item.name}`} className="size-8" onClick={() => dispatch({ type: 'setQty', itemId: item.item_id, qty: qty - 1 })}><Minus className="size-4" /></IconButton>
              <span className="w-5 text-center font-semibold tabular-nums">{qty}</span>
              <IconButton label={`One more ${item.name}`} className="size-8 disabled:opacity-30"
                disabled={item.stock != null && qty >= item.stock} onClick={() => dispatch({ type: 'setQty', itemId: item.item_id, qty: qty + 1 })}><Plus className="size-4" /></IconButton>
            </li>
          ))}
        </ul>
      ))}
      <div className="flex items-baseline justify-between border-t border-divider pt-4">
        <span className="text-[17px] font-semibold">Total</span>
        <span className="money-display text-[40px]">{formatMoney(total)}</span>
      </div>
      <Button size="lg" disabled={!(total > 0)} onClick={onCharge}>Charge {formatMoney(total)}</Button>
      {mode === 'items' && cart.lines.length > 0 && (
        <Button variant="ghost" onClick={() => dispatch({ type: 'clear' })}>Clear cart</Button>
      )}
    </div>
  );
}

// The browser back button and closing the tab are blocked while the register
// is open (this app uses <BrowserRouter>, so react-router's useBlocker isn't
// available). Each back press lands on a duplicate /register entry.
let unlocked = false;
function unlockRegister() { unlocked = true; }

function useRegisterLock() {
  useEffect(() => {
    unlocked = false;
    const trap = () => { if (!unlocked) window.history.pushState(null, '', window.location.href); };
    const leave = (e) => { if (!unlocked) e.preventDefault(); };
    trap();
    window.addEventListener('popstate', trap);
    window.addEventListener('beforeunload', leave);
    return () => {
      window.removeEventListener('popstate', trap);
      window.removeEventListener('beforeunload', leave);
    };
  }, []);
}
