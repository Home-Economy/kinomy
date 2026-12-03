import { useFamily } from '../../state/FamilyProvider.jsx';
import ParentStoreView from './ParentStoreView.jsx';
import ShopView from './ShopView.jsx';
import { useStore } from './useStore.js';

/** Kids shop; parents run the store. */
export default function StorePage() {
  const { isParent } = useFamily();
  const store = useStore();
  return isParent ? <ParentStoreView store={store} /> : <ShopView store={store} />;
}
