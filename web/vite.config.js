import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';
import tailwindcss from '@tailwindcss/vite';

// In development the API runs on :8787; the proxy keeps everything same-origin.
const api = process.env.KINOMY_API_URL || 'http://localhost:8787';

export default defineConfig({
  plugins: [react(), tailwindcss()],
  server: {
    port: 5173,
    proxy: {
      '/api': api,
      '/auth': api,
      '/realtime': { target: api, ws: true },
    },
  },
});
