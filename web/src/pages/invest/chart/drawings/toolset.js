// The full drawing toolset, registered with the drawing manager and grouped
// the way the toolbar shows it.
import { registerShapes } from './tools.js';
import { ExtendedLine, HorizontalRay, ParallelChannel, VerticalLine } from './lines.js';
import { FibExtension } from './FibExtension.js';
import { Brush, Ellipse, Path } from './shapes.js';
import { Arrow, Callout, Text } from './annotations.js';
import { DateRange, PriceRange } from './measures.js';
import { LongPosition, ShortPosition } from './positions.js';

registerShapes([ExtendedLine, HorizontalRay, VerticalLine, ParallelChannel, FibExtension, Ellipse, Path, Brush,
  Text, Callout, Arrow, PriceRange, DateRange, LongPosition, ShortPosition]);

export const GROUPS = [
  { id: 'lines', label: 'Lines', tools: ['trend', 'ray', 'xline', 'hline', 'hray', 'vline', 'channel'] },
  { id: 'fib', label: 'Fibonacci', tools: ['fib', 'fibext'] },
  { id: 'shapes', label: 'Shapes', tools: ['rect', 'ellipse', 'path', 'brush'] },
  { id: 'notes', label: 'Text and arrows', tools: ['text', 'callout', 'arrow'] },
  { id: 'measure', label: 'Measure', tools: ['prange', 'drange'] },
  { id: 'positions', label: 'Positions', tools: ['long', 'short'] },
];

export const SHORTCUTS = { trend: 'Alt+T', hline: 'Alt+H', fib: 'Alt+F' };
