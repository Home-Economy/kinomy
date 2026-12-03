/** Handles: 3–20 lowercase letters, numbers or underscores (shown as $handle). */
export const cleanHandle = (text) => text.toLowerCase().replace(/^\$/, '').replace(/[^a-z0-9_]/g, '').slice(0, 20);
export const isValidHandle = (h) => /^[a-z0-9_]{3,20}$/.test(h);
