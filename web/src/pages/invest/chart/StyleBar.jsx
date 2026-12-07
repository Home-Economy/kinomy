// Floats above the selected drawing: colour, line width, line style, fill,
// words (text tools), lock and delete. Every change is one undo step.
import { useLayoutEffect, useRef, useState } from 'react';
import { Lock, LockOpen, Trash2 } from 'lucide-react';

const COLORS = ['#7b9bff', '#34d399', '#f87171', '#f5c542', '#d9833f', '#c084fc', '#38bdf8', '#f4f6fb'];
const WIDTHS = [1, 1.5, 2.5, 4];
const DASHES = [['solid', ''], ['dashed', '5 3'], ['dotted', '1.5 2.5']];
const FILLED = new Set(['rect', 'ellipse', 'channel', 'prange', 'drange']);
const WORDS = new Set(['text', 'callout']);

const chip = (on) => `grid h-7 min-w-7 place-items-center rounded-md px-1 transition ${on ? 'bg-white/12 text-ink' : 'text-muted hover:bg-white/6 hover:text-ink'}`;

export default function StyleBar({ drawing, style, anchor, bounds, onStyle, onDelete }) {
  const barRef = useRef(null);
  const [size, setSize] = useState({ width: 320, height: 38 });

  useLayoutEffect(() => {
    const el = barRef.current;
    if (!el) return;
    const rect = el.getBoundingClientRect();
    if (rect.width > 0) {
      setSize((cur) => (cur.width === rect.width && cur.height === rect.height ? cur : { width: rect.width, height: rect.height }));
    }
  }, [drawing?.type, bounds.width]);

  if (!drawing || !anchor) return null;
  const maxLeft = Math.max(8, (bounds.width || size.width + 16) - size.width - 8);
  const left = Math.max(8, Math.min(anchor.x - size.width / 2, maxLeft));
  const top = anchor.y < size.height + 20 ? anchor.y + 18 : anchor.y - size.height - 14;
  return (
    <div ref={barRef} role="toolbar" aria-label="Drawing style" style={{ left, top }}
      onPointerDown={(e) => e.stopPropagation()}
      className="animate-pop absolute z-20 flex max-w-[calc(100%-16px)] flex-wrap items-center gap-1 rounded-xl bg-surface-2/95 p-1 shadow-lg shadow-black/40 ring-1 ring-white/5 backdrop-blur">
      <div className="flex items-center gap-0.5 px-0.5" role="radiogroup" aria-label="Colour">
        {COLORS.map((c) => (
          <button key={c} type="button" role="radio" aria-checked={style.color === c} aria-label={c} onClick={() => onStyle({ color: c })}
            className={`size-5 rounded-full ring-offset-2 ring-offset-surface-2 transition ${style.color === c ? 'ring-2 ring-ink' : 'hover:scale-110'}`}
            style={{ background: c }} />
        ))}
      </div>
      <span className="h-5 w-px bg-white/10" />
      {drawing.type !== 'text' && (
        <>
          <div className="flex" role="radiogroup" aria-label="Line width">
            {WIDTHS.map((w) => (
              <button key={w} type="button" role="radio" aria-checked={style.width === w} aria-label={`${w}px`} onClick={() => onStyle({ width: w })} className={chip(style.width === w)}>
                <span className="block w-4 rounded-full bg-current" style={{ height: w }} />
              </button>
            ))}
          </div>
          <div className="flex" role="radiogroup" aria-label="Line style">
            {DASHES.map(([d, arr]) => (
              <button key={d} type="button" role="radio" aria-checked={style.dash === d} aria-label={d} onClick={() => onStyle({ dash: d })} className={chip(style.dash === d)}>
                <svg viewBox="0 0 18 4" className="w-[18px]"><line x1="1" y1="2" x2="17" y2="2" stroke="currentColor" strokeWidth="1.6" strokeDasharray={arr} strokeLinecap="round" /></svg>
              </button>
            ))}
          </div>
        </>
      )}
      {FILLED.has(drawing.type) && (
        <label className="flex items-center gap-1.5 px-1.5 text-[12px] text-muted" title="Fill">
          Fill
          <input type="range" min="0" max="0.4" step="0.02" value={style.fill} onChange={(e) => onStyle({ fill: Number(e.target.value) })}
            className="h-1 w-16 accent-[var(--color-accent-text)]" />
        </label>
      )}
      {WORDS.has(drawing.type) && (
        <input aria-label="Text" value={style.text} placeholder="Text" maxLength={80} onChange={(e) => onStyle({ text: e.target.value })}
          className="h-7 w-36 rounded-md bg-bg/70 px-2 text-[13px] outline-none ring-1 ring-white/10 focus:ring-accent-text" />
      )}
      <span className="h-5 w-px bg-white/10" />
      <button type="button" aria-label={style.locked ? 'Unlock' : 'Lock'} title={style.locked ? 'Unlock' : 'Lock in place'} onClick={() => onStyle({ locked: !style.locked })} className={chip(style.locked)}>
        {style.locked ? <Lock className="size-3.5" /> : <LockOpen className="size-3.5" />}
      </button>
      <button type="button" aria-label="Delete drawing" title="Delete (Del)" onClick={onDelete} className={`${chip(false)} hover:!text-loss`}>
        <Trash2 className="size-3.5" />
      </button>
    </div>
  );
}
