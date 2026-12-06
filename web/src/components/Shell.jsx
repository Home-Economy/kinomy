import { useEffect, useRef, useState } from 'react';
import { Link, NavLink, useLocation } from 'react-router';
import { Bell, Check, ChevronsUpDown, ClipboardCheck, House, Plus, Settings, ShoppingBag, Store, TrendingUp, Users } from 'lucide-react';
import { useFamily } from '../state/FamilyProvider.jsx';
import { Avatar, Mascot } from './ui.jsx';
import FamilyStart from '../pages/onboarding/FamilyStart.jsx';

/**
 * The signed-in frame. Wide screens: a sidebar with the family switcher and
 * every section. Phones: a header (family, alerts, settings) and a tab bar
 * with only the four or five places people go every day.
 */
export default function Shell({ children }) {
  const { isParent, home } = useFamily();
  const [adding, setAdding] = useState(false);
  const unread = home?.unread_notifications ?? 0;
  const handOver = isParent ? home?.to_hand_over_count ?? 0 : 0;
  const path = useLocation().pathname;
  // The trading desk uses the whole width on wide screens.
  const wide = path === '/invest' && !isParent;

  useEffect(() => { window.scrollTo(0, 0); }, [path]);

  if (adding) return <FamilyStart onCancel={() => setAdding(false)} />;

  const main = [
    { to: '/', label: 'Home', icon: House, end: true },
    { to: '/chores', label: 'Chores', icon: ClipboardCheck },
    { to: '/store', label: 'Store', icon: ShoppingBag, badge: handOver },
    { to: '/invest', label: 'Invest', icon: TrendingUp },
    ...(isParent ? [{ to: '/kids', label: 'Kids', icon: Users }] : []),
  ];
  const secondary = [
    ...(isParent ? [{ to: '/register', label: 'Register', icon: Store }] : []),
    { to: '/notifications', label: 'Alerts', icon: Bell, badge: unread },
    { to: '/settings', label: 'Settings', icon: Settings },
  ];

  return (
    <div className="min-h-dvh lg:grid lg:grid-cols-[232px_minmax(0,1fr)]">
      <a href="#main" className="sr-only z-50 rounded-md bg-accent px-3 py-2 text-on-accent focus:not-sr-only focus:fixed focus:top-3 focus:left-3">
        Skip to content
      </a>

      <aside className="sticky top-0 hidden h-dvh flex-col gap-5 border-r border-line px-3 py-5 lg:flex">
        <Link to="/" className="flex items-center gap-2 px-2.5" aria-label="kinomy home">
          <Wordmark />
        </Link>
        <FamilySwitcher onAdd={() => setAdding(true)} />
        <nav aria-label="Main" className="flex flex-col gap-0.5">
          {main.map((t) => <SideLink key={t.to} {...t} />)}
        </nav>
        <nav aria-label="More" className="mt-auto flex flex-col gap-0.5">
          {secondary.map((t) => <SideLink key={t.to} {...t} />)}
          <p className="mt-3 px-2.5 text-[12px] leading-snug text-muted">Simulated money. Nothing here is real cash.</p>
        </nav>
      </aside>

      <div className="flex min-h-dvh min-w-0 flex-col">
        <header className="sticky top-0 z-20 flex items-center gap-2 border-b border-line bg-bg/90 px-4 pt-[max(0.625rem,env(safe-area-inset-top))] pb-2.5 backdrop-blur-md lg:hidden">
          <Link to="/" aria-label="kinomy home" className="shrink-0"><Mascot pose="peeking" size={40} eager /></Link>
          <div className="min-w-0 flex-1"><FamilySwitcher onAdd={() => setAdding(true)} compact /></div>
          <HeaderIcon to="/notifications" label={unread ? `Alerts, ${unread} new` : 'Alerts'} icon={Bell} badge={unread} />
          <HeaderIcon to="/settings" label="Settings" icon={Settings} />
        </header>

        <main id="main" className={`mx-auto w-full min-w-0 flex-1 px-4 pt-5 pb-[calc(5.5rem+env(safe-area-inset-bottom))] sm:px-6 ${wide ? 'lg:px-4 lg:pt-4 lg:pb-6' : 'max-w-[1080px] lg:px-10 lg:pt-9 lg:pb-14'}`}>
          {children}
        </main>

        <nav aria-label="Main" className="fixed inset-x-0 bottom-0 z-20 grid auto-cols-fr grid-flow-col border-t border-line bg-bg/92 pb-[env(safe-area-inset-bottom)] backdrop-blur-md lg:hidden">
          {main.map((t) => (
            <NavLink key={t.to} to={t.to} end={t.end}
              className={({ isActive }) => `relative flex min-h-[56px] flex-col items-center justify-center gap-0.5 text-[11px] font-semibold transition-colors ${isActive ? 'text-ink' : 'text-muted hover:text-ink-2'}`}>
              {({ isActive }) => (
                <>
                  <span aria-hidden className={`absolute top-0 h-0.5 w-8 rounded-b-full transition-colors ${isActive ? 'bg-accent' : 'bg-transparent'}`} />
                  <t.icon className="size-[22px]" strokeWidth={isActive ? 2.25 : 1.9} />
                  {t.label}
                  {t.badge > 0 && <span className="absolute top-1.5 left-1/2 ml-2"><Badge n={t.badge} /></span>}
                </>
              )}
            </NavLink>
          ))}
        </nav>
      </div>
    </div>
  );
}

/** Bo's head and the lowercase wordmark: the brand lockup. */
export function Wordmark({ size = 'md' }) {
  const big = size === 'lg';
  return (
    <span className="flex items-center gap-2">
      <Mascot pose="peeking" size={big ? 44 : 34} eager />
      <span className={`display ${big ? 'text-[27px]' : 'text-[22px]'}`}>kinomy</span>
    </span>
  );
}

function SideLink({ to, label, icon: Icon, badge, end }) {
  return (
    <NavLink to={to} end={end}
      className={({ isActive }) => `group flex h-9 items-center gap-3 rounded-sm px-2.5 text-[14px] font-semibold transition-colors ${isActive ? 'bg-surface-2 text-ink' : 'text-muted hover:bg-surface hover:text-ink'}`}>
      {({ isActive }) => (
        <>
          <Icon className={`size-[18px] ${isActive ? 'text-accent-text' : ''}`} strokeWidth={2} />
          <span className="flex-1">{label}</span>
          {badge > 0 && <Badge n={badge} />}
        </>
      )}
    </NavLink>
  );
}

function HeaderIcon({ to, label, icon: Icon, badge = 0 }) {
  return (
    <NavLink to={to} aria-label={label} title={label}
      className={({ isActive }) => `relative grid size-10 shrink-0 place-items-center rounded-md transition-colors ${isActive ? 'bg-surface-2 text-ink' : 'text-ink-2 hover:bg-surface-2'}`}>
      <Icon className="size-[20px]" />
      {badge > 0 && <span aria-hidden className="absolute top-1.5 right-1.5 size-2 rounded-full bg-accent ring-2 ring-bg" />}
    </NavLink>
  );
}

function Badge({ n }) {
  return <span className="money grid h-[18px] min-w-[18px] place-items-center rounded-full bg-accent px-1 text-[11px] font-bold text-on-accent">{n > 99 ? '99+' : n}</span>;
}

/** Switch between families (each has separate money), or join or start another. */
function FamilySwitcher({ onAdd, compact = false }) {
  const { memberships, current, switchFamily } = useFamily();
  const [open, setOpen] = useState(false);
  const ref = useRef(null);

  // Close on Escape or a click outside; return focus to the button.
  useEffect(() => {
    if (!open) return undefined;
    const onKey = (e) => { if (e.key === 'Escape') { setOpen(false); ref.current?.querySelector('button')?.focus(); } };
    const onDown = (e) => { if (!ref.current?.contains(e.target)) setOpen(false); };
    document.addEventListener('keydown', onKey);
    document.addEventListener('pointerdown', onDown);
    return () => { document.removeEventListener('keydown', onKey); document.removeEventListener('pointerdown', onDown); };
  }, [open]);

  const role = current?.role === 'parent' ? 'Parent' : 'Teen';
  return (
    <div ref={ref} className="relative">
      <button type="button" onClick={() => setOpen((o) => !o)} aria-expanded={open} aria-haspopup="menu"
        className={`flex w-full items-center gap-2.5 rounded-md text-left transition-colors hover:bg-surface-2 ${compact ? 'h-10 px-2' : 'border border-line bg-surface p-2.5'}`}>
        {!compact && <Avatar name={current?.family_name} size={32} />}
        <span className="flex min-w-0 flex-1 flex-col leading-tight">
          <span className="truncate text-[14px] font-semibold">{current?.family_name} family</span>
          <span className="truncate text-[12px] text-muted">${current?.handle} · {role}</span>
        </span>
        <ChevronsUpDown className="size-4 shrink-0 text-muted" />
      </button>
      {open && (
        <div role="menu" className="animate-pop absolute top-full left-0 z-30 mt-1.5 w-full min-w-64 overflow-hidden rounded-md border border-line-strong bg-surface py-1 shadow-lift">
          <p className="px-3 pt-1.5 pb-1 text-[12px] font-semibold text-muted">Your families</p>
          {memberships.map((m) => (
            <button key={m.membership_id} role="menuitemradio" aria-checked={m.family_id === current?.family_id} type="button"
              onClick={() => { setOpen(false); switchFamily(m.family_id); }}
              className="flex w-full items-center gap-2.5 px-3 py-2 text-left hover:bg-surface-2">
              <Avatar name={m.family_name} size={28} />
              <span className="flex min-w-0 flex-1 flex-col leading-tight">
                <span className="truncate text-[14px] font-semibold">{m.family_name}</span>
                <span className="text-[12px] text-muted">${m.handle} · {m.role === 'parent' ? 'Parent' : 'Teen'}</span>
              </span>
              {m.family_id === current?.family_id && <Check className="size-4 text-accent-text" />}
            </button>
          ))}
          <button role="menuitem" type="button" onClick={() => { setOpen(false); onAdd(); }}
            className="mt-1 flex w-full items-center gap-2.5 border-t border-line px-3 py-2.5 text-left text-[14px] font-semibold text-accent-text hover:bg-surface-2">
            <Plus className="size-4" /> Join or start a family
          </button>
        </div>
      )}
    </div>
  );
}
