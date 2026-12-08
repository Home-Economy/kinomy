import { Suspense, useState } from 'react';
import { NavLink, useLocation } from 'react-router';
import { Bell, Check, ChevronsUpDown, ClipboardCheck, House, Plus, Settings, ShoppingBag, TrendingUp, Users } from 'lucide-react';
import { useFamily } from '../state/FamilyProvider.jsx';
import { Avatar, FullScreenSpinner } from './ui.jsx';
import { Wordmark } from '../pages/auth/AuthLayout.jsx';
import { FamilyStart, prefetchRoute } from '../lib/routes.js';

/** Sidebar on wide screens, a bottom tab bar on phones. */
export default function Shell({ children }) {
  const { isParent, home } = useFamily();
  const [adding, setAdding] = useState(false);
  const unread = home?.unread_notifications ?? 0;
  // The trading desk uses the whole width on wide screens.
  const { pathname } = useLocation();
  const wide = pathname === '/invest';

  if (adding) return <Suspense fallback={<FullScreenSpinner />}><FamilyStart onCancel={() => setAdding(false)} /></Suspense>;

  const tabs = [
    { to: '/', label: 'Home', icon: House, end: true },
    { to: '/chores', label: 'Chores', icon: ClipboardCheck },
    { to: '/store', label: 'Store', icon: ShoppingBag, badge: isParent ? home?.to_hand_over_count ?? 0 : 0 },
    { to: '/invest', label: 'Invest', icon: TrendingUp },
    ...(isParent ? [{ to: '/kids', label: 'Kids', icon: Users }] : []),
    { to: '/notifications', label: 'Alerts', icon: Bell, badge: unread },
    { to: '/settings', label: 'Settings', icon: Settings },
  ];

  return (
    <div className={`min-h-dvh lg:grid ${wide ? 'lg:grid-cols-[72px_minmax(0,1fr)] 2xl:grid-cols-[240px_minmax(0,1fr)]' : 'lg:grid-cols-[260px_minmax(0,1fr)]'}`}>
      <aside className={`sticky top-0 hidden h-dvh flex-col gap-6 border-r border-divider py-6 lg:flex ${wide ? 'items-center px-2 2xl:items-stretch 2xl:px-4' : 'px-4'}`}>
        <div className={wide ? 'px-1 2xl:px-3' : 'px-3'}>
          {wide ? (
            <>
              <span className="display block text-center text-[22px] text-accent-text 2xl:hidden">k</span>
              <div className="hidden 2xl:block"><Wordmark /></div>
            </>
          ) : <Wordmark />}
        </div>
        <div className={wide ? 'w-full' : ''}>
          <FamilySwitcher onAdd={() => setAdding(true)} rail={wide} />
        </div>
        <nav className="flex w-full flex-col gap-1">
          {tabs.map((t) => (
            <NavLink key={t.to} to={t.to} end={t.end} title={t.label}
              onPointerEnter={() => prefetchRoute(t.to)} onFocus={() => prefetchRoute(t.to)}
              className={({ isActive }) => `relative flex items-center gap-3 rounded-field py-2.5 text-[15px] font-semibold transition ${wide ? 'justify-center px-2 2xl:justify-start 2xl:px-3' : 'px-3'} ${isActive ? 'bg-surface-2 text-ink' : 'text-muted hover:bg-surface hover:text-ink'}`}>
              <t.icon className="size-5 shrink-0" />
              <span className={wide ? 'hidden flex-1 2xl:inline' : 'flex-1'}>{t.label}</span>
              {t.badge > 0 && (
                <span className={wide ? 'absolute right-1 top-1 2xl:static' : ''}>
                  <Badge n={t.badge} />
                </span>
              )}
            </NavLink>
          ))}
        </nav>
      </aside>

      <div className="flex min-h-dvh flex-col">
        <header className="sticky top-0 z-10 flex items-center justify-between gap-3 bg-bg/85 px-5 py-3 backdrop-blur lg:hidden">
          <Wordmark className="text-[24px]" />
          <div className="w-56"><FamilySwitcher onAdd={() => setAdding(true)} compact /></div>
        </header>
        <main key={pathname} className={`motion-rise mx-auto w-full flex-1 px-5 pt-4 pb-28 ${wide ? 'lg:px-4 lg:pt-4 lg:pb-6' : 'max-w-5xl lg:px-10 lg:pt-10 lg:pb-12'}`}>{children}</main>
        <nav className="fixed inset-x-0 bottom-0 z-10 grid auto-cols-fr grid-flow-col border-t border-divider bg-bg/90 pb-[env(safe-area-inset-bottom)] backdrop-blur lg:hidden">
          {tabs.map((t) => (
            <NavLink key={t.to} to={t.to} end={t.end}
              onPointerEnter={() => prefetchRoute(t.to)} onFocus={() => prefetchRoute(t.to)}
              className={({ isActive }) => `relative flex flex-col items-center gap-1 py-2.5 text-[11px] font-semibold ${isActive ? 'text-ink' : 'text-muted'}`}>
              <t.icon className="size-[22px]" />
              {t.label}
              {t.badge > 0 && <span className="absolute top-1.5 left-1/2 ml-2"><Badge n={t.badge} /></span>}
            </NavLink>
          ))}
        </nav>
      </div>
    </div>
  );
}

function Badge({ n }) {
  return (
    <span className="relative grid h-5 min-w-5 place-items-center rounded-full bg-accent px-1.5 text-[11px] font-bold text-white">
      <span aria-hidden className="motion-badge-ping pointer-events-none absolute inset-0 rounded-full bg-accent" />
      <span className="relative">{n > 99 ? '99+' : n}</span>
    </span>
  );
}

/** Switch between families (each has separate money), or join/start another. */
function FamilySwitcher({ onAdd, compact = false, rail = false }) {
  const { memberships, current, switchFamily } = useFamily();
  const [open, setOpen] = useState(false);
  return (
    <div className="relative">
      <button type="button" onClick={() => setOpen((o) => !o)} aria-expanded={open} aria-haspopup="menu"
        title={current ? `${current.family_name} ($${current.handle})` : 'Switch family'}
        className={`flex w-full items-center rounded-field bg-surface text-left transition hover:bg-surface-2 ${compact ? 'gap-3 px-2.5 py-1.5' : rail ? 'justify-center p-2 2xl:justify-start 2xl:gap-3 2xl:p-3' : 'gap-3 p-3'}`}>
        <Avatar name={current?.family_name} size={compact ? 28 : 36} />
        <span className={`min-w-0 flex-1 flex-col ${rail ? 'hidden 2xl:flex' : 'flex'}`}>
          <span className="truncate text-[15px] font-semibold">{current?.family_name}</span>
          {!compact && <span className="truncate text-[13px] text-muted">${current?.handle} · {current?.role}</span>}
        </span>
        <ChevronsUpDown className={`size-4 shrink-0 text-muted ${rail ? 'hidden 2xl:block' : ''}`} />
      </button>
      {open && (
        <>
          <button type="button" aria-label="Close menu" className="fixed inset-0 z-20 cursor-default" onClick={() => setOpen(false)} />
          <div role="menu" className={`animate-pop absolute top-full z-30 mt-2 min-w-56 overflow-hidden rounded-field bg-surface-2 py-1 shadow-2xl shadow-black/50 ${rail ? 'left-0' : 'inset-x-0'}`}>
            {memberships.map((m) => (
              <button key={m.membership_id} role="menuitem" type="button"
                onClick={() => { setOpen(false); switchFamily(m.family_id); }}
                className="flex w-full items-center gap-3 px-3 py-2.5 text-left hover:bg-white/5">
                <Avatar name={m.family_name} size={28} />
                <span className="flex min-w-0 flex-1 flex-col">
                  <span className="truncate text-[15px] font-semibold">{m.family_name}</span>
                  <span className="text-[12px] text-muted">${m.handle} · {m.role}</span>
                </span>
                {m.family_id === current?.family_id && <Check className="size-4 text-accent-text" />}
              </button>
            ))}
            <button role="menuitem" type="button" onClick={() => { setOpen(false); onAdd(); }}
              className="flex w-full items-center gap-3 border-t border-divider px-3 py-2.5 text-left text-[15px] font-semibold text-accent-text hover:bg-white/5">
              <Plus className="size-5" /> Join or start a family
            </button>
          </div>
        </>
      )}
    </div>
  );
}
