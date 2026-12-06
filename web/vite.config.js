import { fileURLToPath } from 'node:url';
import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';
import tailwindcss from '@tailwindcss/vite';

// In development the API runs on :8787; the proxy keeps everything same-origin.
const api = process.env.KINOMY_API_URL || 'http://localhost:8787';

// Two pages: the landing page at / and the app at /app. In development, app
// routes (/app/invest, …) get the app's index.html, as the API does in production.
const appFallback = {
  name: 'kinomy-app-fallback',
  configureServer(server) {
    server.middlewares.use((req, _res, next) => {
      const [pathname] = req.url.split('?');
      if (/^\/app(\/|$)/.test(pathname) && !pathname.includes('.')) req.url = '/app/index.html';
      next();
    });
  },
};

// Local only, without Clerk keys: KINOMY_DEV_AUTH=1 npm run dev swaps Clerk for
// a user picker (src/dev/clerk-dev.jsx). The API must run with it too.
const devAuth = process.env.KINOMY_DEV_AUTH === '1';

export default defineConfig(({ command }) => ({
  plugins: [appFallback, react(), tailwindcss()],
  resolve: {
    alias: devAuth && command === 'serve'
      ? { '@clerk/react': fileURLToPath(new URL('./src/dev/clerk-dev.jsx', import.meta.url)) }
      : {},
  },
  build: {
    rollupOptions: {
      input: { landing: 'index.html', app: 'app/index.html' },
    },
  },
  server: {
    port: 5173,
    proxy: {
      '/api': api,
      '/auth': api,
      '/realtime': { target: api, ws: true },
    },
  },
}));
