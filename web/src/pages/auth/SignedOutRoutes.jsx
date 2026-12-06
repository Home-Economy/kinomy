import { Link, Navigate, Route, Routes } from 'react-router';
import { SignIn, SignUp } from '@clerk/react';
import { ChevronRight, KeyRound, QrCode, UserRound } from 'lucide-react';
import AuthLayout from './AuthLayout.jsx';
import KidLoginPage from './KidLoginPage.jsx';
import JoinPage from './JoinPage.jsx';

function Welcome() {
  return (
    <AuthLayout>
      <div className="flex flex-col gap-6">
        <div className="flex flex-col gap-2">
          <h1 className="title text-[30px]">Welcome to kinomy</h1>
          <p className="text-[15px] text-muted">How are you getting in?</p>
        </div>
        <ul className="divide-y divide-line overflow-hidden rounded-lg border border-line bg-surface">
          <Choice to="/sign-in" icon={UserRound} title="Sign in" body="Parents and teens with an account" />
          <Choice to="/sign-up" icon={KeyRound} title="Create your family" body="Parents start here" />
          <Choice to="/kid-login" icon={QrCode} title="I have a code from a parent" body="Teens: sign in with a one-time code" />
        </ul>
      </div>
    </AuthLayout>
  );
}

function Choice({ to, icon: Icon, title, body }) {
  return (
    <li>
      <Link to={to} className="flex items-center gap-3.5 px-4 py-4 transition-colors hover:bg-surface-2">
        <Icon className="size-5 shrink-0 text-accent-text" />
        <span className="flex min-w-0 flex-1 flex-col">
          <span className="text-[16px] font-semibold">{title}</span>
          <span className="text-[13px] text-muted">{body}</span>
        </span>
        <ChevronRight className="size-4 text-muted" />
      </Link>
    </li>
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
