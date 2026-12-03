import { Link, Navigate, Route, Routes } from 'react-router';
import { SignIn, SignUp } from '@clerk/react';
import { KeyRound, QrCode, UserRound } from 'lucide-react';
import AuthLayout from './AuthLayout.jsx';
import KidLoginPage from './KidLoginPage.jsx';
import JoinPage from './JoinPage.jsx';
import { Mascot } from '../../components/ui.jsx';

function Welcome() {
  return (
    <AuthLayout>
      <div className="flex flex-col gap-6">
        <div className="flex flex-col items-center gap-3 text-center lg:hidden">
          <Mascot size={110} />
          <h1 className="display text-[36px]">Your family&rsquo;s own economy.</h1>
        </div>
        <h2 className="display hidden text-[32px] lg:block">Welcome to kinomy</h2>
        <div className="flex flex-col gap-3">
          <Choice to="/sign-in" icon={UserRound} title="Sign in" body="Parents and teens with an account" />
          <Choice to="/sign-up" icon={KeyRound} title="Create an account" body="Parents start here, then make a family" />
          <Choice to="/kid-login" icon={QrCode} title="I'm a kid" body="Sign in with a code from your parent" />
        </div>
      </div>
    </AuthLayout>
  );
}

function Choice({ to, icon: Icon, title, body }) {
  return (
    <Link to={to} className="flex items-center gap-4 rounded-tile bg-surface p-4 transition hover:bg-surface-2">
      <span className="grid size-11 place-items-center rounded-full bg-accent/20 text-accent-text"><Icon className="size-5" /></span>
      <span className="flex flex-col">
        <span className="text-[17px] font-semibold">{title}</span>
        <span className="text-[14px] text-muted">{body}</span>
      </span>
    </Link>
  );
}

export default function SignedOutRoutes() {
  return (
    <Routes>
      <Route path="/" element={<Welcome />} />
      <Route path="/sign-in/*" element={<AuthLayout><SignIn routing="path" path="/sign-in" /></AuthLayout>} />
      <Route path="/sign-up/*" element={<AuthLayout><SignUp routing="path" path="/sign-up" /></AuthLayout>} />
      <Route path="/kid-login" element={<KidLoginPage />} />
      <Route path="/join" element={<JoinPage />} />
      <Route path="*" element={<Navigate to="/" replace />} />
    </Routes>
  );
}
