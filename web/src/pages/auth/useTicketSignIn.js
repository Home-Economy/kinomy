import { useSignIn } from '@clerk/react';

/** Signs in with a short-lived Clerk sign-in token from our server. */
export function useTicketSignIn() {
  const { signIn } = useSignIn();
  return async (ticket) => {
    const { error } = await signIn.ticket({ ticket });
    if (error) throw error;
    const done = await signIn.finalize();
    if (done?.error) throw done.error;
  };
}
