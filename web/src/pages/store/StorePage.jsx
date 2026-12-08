import { Suspense, lazy } from 'react';
import { Spinner } from '../../components/ui.jsx';
import { useFamily } from '../../state/FamilyProvider.jsx';
import { useStore } from './useStore.js';

const ParentStoreView = lazy(() => import('./ParentStoreView.jsx'));
const ShopView = lazy(() => import('./ShopView.jsx'));

/** Kids shop; parents run the store. */
export default function StorePage() {
  const { isParent } = useFamily();
  const store = useStore();
  return (
    <Suspense fallback={<div className="grid place-items-center py-24"><Spinner /></div>}>
      {isParent ? <ParentStoreView store={store} /> : <ShopView store={store} />}
    </Suspense>
  );
}
