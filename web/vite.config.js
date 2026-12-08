import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';
import tailwindcss from '@tailwindcss/vite';
import { fileURLToPath } from 'node:url';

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

// Local QA without Clerk keys: `VITE_DEV_AUTH=1 npm run dev` swaps @clerk/react
// for a shim (src/dev/clerkShim.jsx). Never applies to `vite build`.
export default defineConfig(({ command }) => ({
  plugins: [appFallback, react(), tailwindcss()],
  resolve: {
    alias: command === 'serve' && process.env.VITE_DEV_AUTH === '1'
      ? { '@clerk/react': fileURLToPath(new URL('./src/dev/clerkShim.jsx', import.meta.url)) }
      : {},
  },
  build: {
    rollupOptions: {
      input: { landing: 'index.html', app: 'app/index.html' },
      output: {
        manualChunks(id) {
          if (!id.includes('node_modules')) return undefined;
          if (id.includes('lightweight-charts')) return 'charts';
          if (id.includes('@clerk/') || id.includes('@tanstack/')) return 'clerk';
          if (id.includes('/react/') || id.includes('/react-dom/') || id.includes('/scheduler/')) return 'react-vendor';
          if (id.includes('react-router')) return 'router';
          return undefined;
        },
      },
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
