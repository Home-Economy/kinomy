import { Link, Navigate, Route, Routes } from 'react-router';
import { SignIn, SignUp } from '@clerk/react';
import { ChevronRight, KeyRound, QrCode, UserRound } from 'lucide-react';
import AuthLayout from './AuthLayout.jsx';
import KidLoginPage from './KidLoginPage.jsx';
import JoinPage from './JoinPage.jsx';

function Welcome() {
  return (
    <AuthLayout>
      <div className="flex flex-col gap-5 rounded-card border border-line bg-surface p-6 sm:p-7">
        <div className="flex flex-col gap-1.5">
          <h2 className="display text-[30px]">Welcome to kinomy</h2>
          <p className="text-[14px] text-muted">Choose how you&rsquo;re getting in.</p>
        </div>
        <div className="flex flex-col gap-2.5">
          <Choice to="/sign-in" icon={UserRound} title="Sign in" body="Parents and teens with an account" primary />
          <Choice to="/sign-up" icon={KeyRound} title="Create an account" body="Parents start here, then make a family" />
          <Choice to="/kid-login" icon={QrCode} title="I’m a kid" body="Sign in with a code from your parent" />
        </div>
      </div>
    </AuthLayout>
  );
}

function Choice({ to, icon: Icon, title, body, primary = false }) {
  return (
    <Link
      to={to}
      className={`group flex items-center gap-3.5 rounded-tile border p-3.5 transition ${
        primary
          ? 'border-accent/50 bg-accent/10 hover:border-accent hover:bg-accent/15'
          : 'border-line bg-bg/60 hover:border-line-strong hover:bg-surface-2'
      }`}
    >
      <span className={`grid size-10 shrink-0 place-items-center rounded-field border ${
        primary ? 'border-accent/40 bg-accent text-white' : 'border-line bg-surface-2 text-muted group-hover:text-ink'
      }`}>
        <Icon className="size-[18px]" />
      </span>
      <span className="min-w-0 flex-1">
        <span className="block text-[15px] font-semibold text-ink">{title}</span>
        <span className="block text-[13px] text-muted">{body}</span>
      </span>
      <ChevronRight className="size-4 shrink-0 text-muted transition-transform group-hover:translate-x-0.5 group-hover:text-ink" />
    </Link>
  );
}

export default function SignedOutRoutes() {
  return (
    <Routes>
      <Route path="/" element={<Welcome />} />
      <Route path="/sign-in/*" element={<AuthLayout><SignIn routing="path" path="/app/sign-in" /></AuthLayout>} />
      <Route path="/sign-up/*" element={<AuthLayout><SignUp routing="path" path="/app/sign-up" /></AuthLayout>} />
      <Route path="/kid-login" element={<KidLoginPage />} />
      <Route path="/join" element={<JoinPage />} />
      <Route path="*" element={<Navigate to="/" replace />} />
    </Routes>
  );
}
