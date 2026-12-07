// 1, 2 or 4 charts side by side; the focused one follows watchlist clicks.
import { Columns2, Grid2x2, Square } from 'lucide-react';
import ChartPanel from './chart/ChartPanel.jsx';
import { useChartTrade } from './useChartTrade.js';

const LAYOUTS = [[1, Square], [2, Columns2], [4, Grid2x2]];

export function LayoutPicker({ count, onChange }) {
  return (
    <div className="flex gap-0.5 rounded-lg bg-surface p-0.5" role="radiogroup" aria-label="Charts">
      {LAYOUTS.map(([n, Icon]) => (
        <button key={n} type="button" role="radio" aria-checked={count === n} aria-label={`${n} chart${n > 1 ? 's' : ''}`}
          onClick={() => onChange(n)}
          className={`grid size-8 place-items-center rounded-md ${count === n ? 'bg-surface-2 text-ink' : 'text-muted hover:text-ink'}`}>
          <Icon className="size-4" />
        </button>
      ))}
    </div>
  );
}

function PanelChart({ tradeContext, symbol, ...rest }) {
  const trade = useChartTrade({ ...tradeContext, symbol });
  return <ChartPanel symbol={symbol} trade={trade} {...rest} />;
}

export default function DeskLayout({ familyId, panels, focused, onFocus, onPanelChange, tradeContext }) {
  const grid = panels.length === 1 ? 'grid-cols-1 grid-rows-1' : panels.length === 2 ? 'grid-cols-2 grid-rows-1' : 'grid-cols-2 grid-rows-2';
  return (
    <div className={`grid h-full min-h-0 gap-2 ${grid}`}>
      {panels.map((p, i) => (
        <div key={i} onPointerDownCapture={() => onFocus(i)}
          className={`relative min-h-0 rounded-tile ring-2 ${panels.length > 1 && focused === i ? 'ring-accent/70' : 'ring-transparent'}`}>
          <PanelChart tradeContext={tradeContext} familyId={familyId} symbol={p.symbol} showSymbol
            range={p.range} onRangeChange={(range) => onPanelChange(i, { range })}
            interval={p.interval ?? null} onIntervalChange={(interval) => onPanelChange(i, { interval })}
            chartType={p.chartType ?? 'candles'} onChartTypeChange={(chartType) => onPanelChange(i, { chartType })}
            indicators={p.indicators} onIndicatorsChange={(indicators) => onPanelChange(i, { indicators })} />
        </div>
      ))}
    </div>
  );
}
