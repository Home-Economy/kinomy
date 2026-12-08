import { useState } from 'react';

/**
 * The light behind a balance: a cobalt bloom behind the number and a small
 * caramel ember at the far edge, drifting slowly, with grain so it reads as
 * light, not a CSS gradient. When `value` changes the bloom swells once.
 * Put it first inside a `relative isolate overflow-hidden` card.
 */
export default function BalanceGlow({ value, ember = true }) {
  const [prev, setPrev] = useState(value);
  const [swells, setSwells] = useState(0);
  if (value !== prev) {
    setPrev(value);
    setSwells((n) => n + 1);
  }
  return (
    <span aria-hidden="true" className={`balance-glow ${ember ? '' : 'balance-glow--calm'}`}>
      {swells > 0 && <span key={swells} className="balance-glow-swell" />}
      <span className="balance-glow-grain" />
    </span>
  );
}
