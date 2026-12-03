import { Field } from './ui.jsx';
import { cleanHandle } from '../lib/handle.js';

export function HandleInput({ value, onChange, label = 'Handle' }) {
  return (
    <Field label={label} hint="3–20 letters, numbers or underscores. Family members pay you by it.">
      <div className="field flex items-center gap-0.5 focus-within:ring-2">
        <span className="text-muted">$</span>
        <input value={value} onChange={(e) => onChange(cleanHandle(e.target.value))} placeholder="yourname"
          autoCapitalize="none" autoCorrect="off" spellCheck={false}
          className="w-full bg-transparent outline-none placeholder:text-muted/70" />
      </div>
    </Field>
  );
}
