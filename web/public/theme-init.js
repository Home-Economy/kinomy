// Applies the saved appearance before first paint (Settings → Appearance):
// "night" (default), "paper", or "system". Kept external for the CSP.
(function () {
  try {
    var a = localStorage.getItem('kinomy.appearance') || 'night';
    var paper = a === 'paper' || (a === 'system' && matchMedia('(prefers-color-scheme: light)').matches);
    if (paper) document.documentElement.dataset.theme = 'paper';
    var meta = document.querySelector('meta[name=theme-color]');
    if (meta) meta.content = paper ? '#f8f7f2' : '#0d111b';
  } catch (e) { /* storage blocked: keep the default */ }
})();
