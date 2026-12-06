// Canvas-drawn UI (charts) can't use CSS classes, so it reads the theme's
// tokens here. Read when a chart is created; the theme only changes in Settings.
const FALLBACK = {
  surface: '#151a26', 'surface-2': '#1d2331', 'surface-3': '#262d3e', line: '#232a39', 'line-strong': '#323a4d',
  ink: '#f3f4f8', muted: '#8f98ac', 'accent-text': '#8ea8ff', gain: '#3fd68f', loss: '#ff7b7b', caramel: '#e0914f', gold: '#eac261', bg: '#0d111b',
};

export function themeColors() {
  if (typeof window === 'undefined') return FALLBACK;
  const css = getComputedStyle(document.documentElement);
  return Object.fromEntries(Object.entries(FALLBACK).map(([k, v]) => [k, css.getPropertyValue(`--k-${k}`).trim() || v]));
}

/** "#rrggbb" plus alpha → "rgba(...)". */
export function alpha(hex, a) {
  const n = parseInt(hex.replace('#', ''), 16);
  return `rgba(${(n >> 16) & 255},${(n >> 8) & 255},${n & 255},${a})`;
}
