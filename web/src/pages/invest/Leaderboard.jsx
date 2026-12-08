// The family leaderboard: kids ranked by time-weighted return over a period.
import { useEffect, useState } from 'react';
import { Trophy } from 'lucide-react';
import { Avatar, ErrorText, Segmented, Spinner } from '../../components/ui.jsx';
import { rpc } from '../../lib/api.js';
import { getCached, setCached } from '../../lib/cache.js';
import { tone } from '../../lib/market.js';
import { useFamily } from '../../state/FamilyProvider.jsx';
import { bpsText } from './format.js';

export default function Leaderboard({ onSelect }) {
  const { familyId, versions, home } = useFamily();
  const [period, setPeriod] = useState('week');
  const cacheKey = familyId ? `leaderboard:${familyId}:${period}` : null;
  const cached = cacheKey ? getCached(cacheKey) : undefined;
  const [state, setState] = useState(() => (cached ? { cacheKey, data: cached } : { cacheKey, data: null }));
  const [error, setError] = useState(null);

  const data = state.cacheKey === cacheKey ? state.data : (cached ?? null);

  useEffect(() => {
    let alive = true;
    rpc('leaderboard', { family_id: familyId, period })
      .then((r) => {
        if (cacheKey) setCached(cacheKey, r);
        if (alive) { setState({ cacheKey, data: r }); setError(null); }
      })
      .catch((err) => { if (alive) setError(err); });
    return () => { alive = false; };
  }, [familyId, period, cacheKey, versions.invest]);

  const myId = home?.me?.membership_id;
  return (
    <div className="flex flex-col gap-3">
      <div className="max-w-xs">
        <Segmented label="Period" value={period} onChange={setPeriod} options={[['week', 'Week'], ['month', 'Month'], ['all', 'All time']]} />
      </div>
      <ErrorText error={error} />
      {!data ? (!error && <div className="grid place-items-center py-6"><Spinner /></div>) : data.entries.length === 0 ? (
        <p className="py-6 text-center text-[15px] text-muted">No kids yet.</p>
      ) : (
        <ol className="divide-y divide-divider">
          {data.entries.map((e, i) => {
            const rank = e.investing ? i + 1 : null;
            const Row = onSelect ? 'button' : 'div';
            return (
              <li key={e.membership_id}>
                <Row {...(onSelect ? { type: 'button', onClick: () => onSelect(e) } : {})}
                  className={`flex w-full items-center gap-3 py-2.5 text-left ${onSelect ? 'hover:bg-surface-2/50' : ''} ${e.membership_id === myId ? 'font-semibold' : ''}`}>
                  <span className="w-6 text-center text-[14px] tabular-nums text-muted">
                    {rank === 1 ? <Trophy className="mx-auto size-4 text-caramel" /> : rank ?? '·'}
                  </span>
                  <Avatar name={e.display_name} size={32} />
                  <span className="min-w-0 flex-1">
                    <span className="block truncate text-[15px]">{e.display_name}{e.membership_id === myId ? ' (you)' : ''}</span>
                    <span className="block text-[12px] font-normal text-muted">${e.handle}</span>
                  </span>
                  <span className={`text-[15px] font-semibold tabular-nums ${e.investing ? tone(e.return_bps) : 'text-muted'}`}>
                    {e.investing ? bpsText(e.return_bps) : 'Not investing'}
                  </span>
                </Row>
              </li>
            );
          })}
        </ol>
      )}
    </div>
  );
}
