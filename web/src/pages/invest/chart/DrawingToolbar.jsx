// Vertical toolbar for the chart's drawing tools.
import { Magnet, Minus, MousePointer2, MoveUpRight, RectangleHorizontal, Slash, Trash2, Waves } from 'lucide-react';

const TOOLS = [
  [null, 'Select', MousePointer2],
  ['trend', 'Trend line', Slash],
  ['ray', 'Ray', MoveUpRight],
  ['hline', 'Horizontal line', Minus],
  ['rect', 'Rectangle', RectangleHorizontal],
  ['fib', 'Fib retracement', Waves],
];

const btn = (on) => `grid size-8 place-items-center rounded-lg transition ${on ? 'bg-accent text-white' : 'text-muted hover:bg-surface-2 hover:text-ink'}`;

export default function DrawingToolbar({ tool, onTool, magnet, onMagnet, onDelete, canDelete }) {
  return (
    <div className="flex flex-col gap-1 border-r border-divider p-1" role="toolbar" aria-label="Drawing tools">
      {TOOLS.map(([id, label, Icon]) => (
        <button key={label} type="button" title={label} aria-label={label} aria-pressed={tool === id}
          onClick={() => onTool(id)} className={btn(tool === id)}>
          <Icon className="size-4" />
        </button>
      ))}
      <span className="my-1 h-px bg-divider" />
      <button type="button" title="Magnet (snap to prices)" aria-label="Magnet" aria-pressed={magnet}
        onClick={() => onMagnet(!magnet)} className={btn(magnet)}>
        <Magnet className="size-4" />
      </button>
      <button type="button" title="Delete drawing" aria-label="Delete drawing" disabled={!canDelete}
        onClick={onDelete} className={`${btn(false)} disabled:opacity-30`}>
        <Trash2 className="size-4" />
      </button>
    </div>
  );
}
