// Lazy route factories shared between SignedInApp (React.lazy) and Shell (hover prefetch).
import { lazy } from 'react';

export const routeLoaders = {
  '/chores': () => import('../pages/chores/ChoresPage.jsx'),
  '/store': () => import('../pages/store/StorePage.jsx'),
  '/invest': () => import('../pages/invest/InvestPage.jsx'),
  '/kids': () => import('../pages/kids/KidsPage.jsx'),
  '/notifications': () => import('../pages/NotificationsPage.jsx'),
  '/settings': () => import('../pages/settings/SettingsPage.jsx'),
  '/register': () => import('../pages/register/RegisterPage.jsx'),
};

const prefetched = new Set();
export function prefetchRoute(path) {
  const loader = routeLoaders[path];
  if (!loader || prefetched.has(path)) return;
  prefetched.add(path);
  loader().catch(() => prefetched.delete(path));
}

export const ChoresPage = lazy(routeLoaders['/chores']);
export const StorePage = lazy(routeLoaders['/store']);
export const InvestPage = lazy(routeLoaders['/invest']);
export const KidsPage = lazy(routeLoaders['/kids']);
export const NotificationsPage = lazy(routeLoaders['/notifications']);
export const SettingsPage = lazy(routeLoaders['/settings']);
export const RegisterPage = lazy(routeLoaders['/register']);
export const FamilyStart = lazy(() => import('../pages/onboarding/FamilyStart.jsx'));
export const JoinFamily = lazy(() => import('../pages/onboarding/JoinFamily.jsx'));
export const SetPin = lazy(() => import('../pages/onboarding/SetPin.jsx'));
