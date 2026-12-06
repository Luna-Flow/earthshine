// Every text of the relay's sign-in page, for the page script and the HTML
// shell the Worker serves (src/signin.ts).

export const Text = {
  title: "Sign in to Earthshine",
  noscript: "The Earthshine sign-in page needs JavaScript.",
  brand: "Earthshine",

  signInHeading: "Sign in",
  signUpHeading: "Create your account",
  codeHeading: "Sign in with an email code",
  resetHeading: "Reset your password",
  bindHeading: "Add your email address",
  bindIntro: (login: string) =>
    `Your GitHub account ${login} has no email address on Earthshine yet. Add one to finish signing in. If the address already has an Earthshine account, GitHub is linked to it.`,
  expiredHeading: "Sign-in expired",
  expiredBody: "This sign-in link expired or was already used. Start again from Earthshine.",

  email: "Email",
  password: "Password",
  newPassword: "New password",
  confirmPassword: "Confirm password",
  code: "6-digit code",
  codeSent: (email: string) => `If ${email} can use it, a code is on its way. Check your inbox.`,

  signIn: "Sign in",
  sendCode: "Send code",
  resendCode: "Send a new code",
  createAccount: "Create account",
  resetPassword: "Set new password",
  continue: "Continue",
  continueWithGitHub: "Continue with GitHub",
  or: "or",

  toCode: "Email me a code instead",
  toPassword: "Sign in with a password",
  toSignUp: "Create an account",
  toSignIn: "Already have an account? Sign in",
  toReset: "Forgot password?",

  working: "Working…",
  hashing: "Securing your password…",
  redirecting: "Signed in. Returning to Earthshine…",

  passwordTooShort: "Use at least 8 characters.",
  passwordsDiffer: "The passwords do not match.",
  invalidEmail: "Enter a valid email address.",

  errors: {
    invalid_credentials: "Wrong email or password.",
    invalid_code: "That code is wrong, expired or already used. Request a new one.",
    locked: "Too many wrong passwords. Try again in 15 minutes, or sign in with an email code.",
    rate_limited: "Too many requests. Wait a minute and try again.",
    daily_mail_limit: "This relay has sent all the mail it may today. Try again tomorrow or continue with GitHub.",
    mail_unavailable: "This relay cannot send mail. Continue with GitHub instead.",
    password_unavailable: "Password sign-in is not available on this relay.",
    mail_failed: "The mail could not be sent. Try again.",
    not_admitted: "This email address is not admitted to this relay.",
    account_exists: "This email address already has an account. Sign in instead.",
    github_conflict: "This email address belongs to an account linked to another GitHub account.",
    email_taken: "This email address already belongs to another Earthshine account. Use a different address.",
    flow_expired: "This sign-in expired. Start again from Earthshine.",
    invalid_email: "Enter a valid email address.",
    network: "The relay could not be reached. Check your connection and try again.",
    unknown: "Something went wrong. Try again.",
  } as Record<string, string>,
} as const;
