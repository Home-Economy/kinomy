// The chart's drawing toolbar, grouped like TradingView's: each group button
// draws with the group's last-used tool, and its corner arrow opens the rest
// of the group. Below: magnet, lock all, hide all, undo, redo, delete all.
import { useEffect, useRef, useState } from 'react';
import {
  ArrowDownFromLine, ArrowRightToLine, ArrowUpFromLine, ArrowUpRight, Brush, Circle, Equal, Eye, EyeOff, Lock, LockOpen,
  Magnet, MessageSquare, Minus, MousePointer2, MoveDiagonal, MoveHorizontal, MoveUpRight, MoveVertical,
  RectangleHorizontal, Redo2, SeparatorVertical, Slash, Spline, Trash2, TrendingUp, Type, Undo2, Waves,
} from 'lucide-react';
import { SHAPES } from './drawings/tools.js';
import { GROUPS, SHORTCUTS } from './drawings/toolset.js';

const ICONS = {
  trend: Slash, ray: MoveUpRight, xline: MoveDiagonal, hline: Minus, hray: ArrowRightToLine, vline: SeparatorVertical,
  channel: Equal, fib: Waves, fibext: TrendingUp, rect: RectangleHorizontal, ellipse: Circle, path: Spline, brush: Brush,
  text: Type, callout: MessageSquare, arrow: ArrowUpRight, prange: MoveVertical, drange: MoveHorizontal,
  long: ArrowUpFromLine, short: ArrowDownFromLine,
};

const btn = (on) => `relative grid size-8 shrink-0 place-items-center rounded-lg transition ${on ? 'bg-accent text-white' : 'text-muted hover:bg-surface-2 hover:text-ink'}`;

function lastTool(group) {
  try {
    const t = localStorage.getItem(`kinomy:tool-group:${group.id}`);
    if (group.tools.includes(t)) return t;
  } catch { /* storage is optional */ }
  return group.tools[0];
}

function Group({ group, tool, onTool, open, onOpen }) {
  const [current, setCurrent] = useState(() => lastTool(group));
  const active = group.tools.includes(tool);
  const shown = active ? tool : current;
  const Icon = ICONS[shown];
  const pick = (t) => {
    setCurrent(t);
    try { localStorage.setItem(`kinomy:tool-group:${group.id}`, t); } catch { /* optional */ }
    onTool(t);
    onOpen(null);
  };
  const rect = open;
  const tip = `${SHAPES[shown]?.label}${SHORTCUTS[shown] ? ` (${SHORTCUTS[shown]})` : ''}`;
  return (
    <div className="relative">
      <button type="button" title={tip} aria-label={tip} aria-pressed={active} onClick={() => onTool(active ? null : shown)} className={btn(active)}>
        <Icon className="size-4" />
      </button>
      {group.tools.length > 1 && (
        <button type="button" aria-label={`More ${group.label.toLowerCase()}`} aria-expanded={Boolean(open)}
          onClick={(e) => onOpen(open ? null : { id: group.id, rect: e.currentTarget.parentElement.getBoundingClientRect() })}
          className="absolute -right-0.5 bottom-0 grid size-3.5 place-items-center rounded text-muted hover:text-ink">
          <svg viewBox="0 0 6 6" className="size-1.5 fill-current"><path d="M6 0v6H0z" /></svg>
        </button>
      )}
      {rect && (() => {
        const estH = group.tools.length * 34 + 44;
        const top = Math.max(8, Math.min(rect.top, window.innerHeight - estH - 12));
        const left = Math.max(8, Math.min(rect.right + 8, window.innerWidth - 208));
        return (
          <div role="group" aria-label={group.label} style={{ top, left }}
            className="animate-pop fixed z-50 min-w-48 rounded-xl bg-surface-2 p-1 shadow-xl shadow-black/40 ring-1 ring-white/5">
            <p className="px-2.5 pb-1 pt-1.5 text-[12px] font-semibold text-muted">{group.label}</p>
            {group.tools.map((t) => {
              const I = ICONS[t];
              return (
                <button key={t} type="button" onClick={() => pick(t)}
                  className={`flex w-full items-center gap-2.5 rounded-lg px-2.5 py-1.5 text-left text-[13px] font-medium ${t === tool ? 'bg-accent/20 text-ink' : 'text-ink/90 hover:bg-white/5'}`}>
                  <I className="size-4 text-muted" />
                  <span className="flex-1">{SHAPES[t].label}</span>
                  {SHORTCUTS[t] && <span className="text-[11px] text-muted">{SHORTCUTS[t]}</span>}
                </button>
              );
            })}
          </div>
        );
      })()}
    </div>
  );
}

export default function DrawingToolbar({
  tool, onTool, magnet, onMagnet, locked, onLocked, hidden, onHidden, onUndo, onRedo, canUndo, canRedo, onDeleteAll, canDeleteAll,
}) {
  const [open, setOpen] = useState(null);
  const box = useRef(null);
  useEffect(() => {
    if (!open) return undefined;
    const close = (e) => { if (!box.current?.contains(e.target)) setOpen(null); };
    const esc = (e) => { if (e.key === 'Escape') setOpen(null); };
    const dismiss = () => setOpen(null);
    window.addEventListener('pointerdown', close, true);
    window.addEventListener('keydown', esc);
    window.addEventListener('scroll', dismiss, true);
    window.addEventListener('resize', dismiss);
    return () => {
      window.removeEventListener('pointerdown', close, true);
      window.removeEventListener('keydown', esc);
      window.removeEventListener('scroll', dismiss, true);
      window.removeEventListener('resize', dismiss);
    };
  }, [open]);

  return (
    <div ref={box} className="flex flex-col items-center gap-0.5 overflow-y-auto border-r border-divider p-1 [scrollbar-width:none]"
      role="toolbar" aria-label="Drawing tools" aria-orientation="vertical">
      <button type="button" title="Cursor" aria-label="Cursor" aria-pressed={tool === null} onClick={() => onTool(null)} className={btn(tool === null)}>
        <MousePointer2 className="size-4" />
      </button>
      {GROUPS.map((g) => (
        <Group key={g.id} group={g} tool={tool} onTool={onTool} open={open?.id === g.id ? open.rect : null} onOpen={setOpen} />
      ))}
      <span className="my-1 h-px w-5 shrink-0 bg-divider" />
      <button type="button" title="Magnet: snap to prices" aria-label="Magnet" aria-pressed={magnet} onClick={() => onMagnet(!magnet)} className={btn(magnet)}>
        <Magnet className="size-4" />
      </button>
      <button type="button" title={locked ? 'Unlock drawings' : 'Lock all drawings'} aria-label="Lock all drawings" aria-pressed={locked}
        onClick={() => onLocked(!locked)} className={btn(locked)}>
        {locked ? <Lock className="size-4" /> : <LockOpen className="size-4" />}
      </button>
      <button type="button" title={hidden ? 'Show drawings' : 'Hide drawings'} aria-label="Hide drawings" aria-pressed={hidden}
        onClick={() => onHidden(!hidden)} className={btn(hidden)}>
        {hidden ? <EyeOff className="size-4" /> : <Eye className="size-4" />}
      </button>
      <button type="button" title="Undo (⌘Z)" aria-label="Undo" disabled={!canUndo} onClick={onUndo} className={`${btn(false)} disabled:opacity-30`}>
        <Undo2 className="size-4" />
      </button>
      <button type="button" title="Redo (⇧⌘Z)" aria-label="Redo" disabled={!canRedo} onClick={onRedo} className={`${btn(false)} disabled:opacity-30`}>
        <Redo2 className="size-4" />
      </button>
      <button type="button" title="Delete all drawings (undo brings them back)" aria-label="Delete all drawings" disabled={!canDeleteAll}
        onClick={onDeleteAll} className={`${btn(false)} hover:!text-loss disabled:opacity-30`}>
        <Trash2 className="size-4" />
      </button>
    </div>
  );
}
