// Every text of the relay's sign-in page, for the page script and the HTML
// shell the Worker serves (src/signin.ts).

export const Text = {
  title: "Sign in to Earthshine",
  noscript: "The Earthshine sign-in page needs JavaScript.",

  startHeading: "Sign in to Earthshine",
  startLead: "Enter your email to sign in or create an account.",
  passwordHeading: "Enter your password",
  codeHeading: "Check your email",
  signUpHeading: "Create your account",
  resetHeading: "Reset your password",
  bindHeading: "Add your email address",
  bindIntro: (login: string) =>
    `Your GitHub account ${login} has no email address on Earthshine yet. Add one to finish signing in. If the address already has an Earthshine account, GitHub is linked to it.`,
  expiredHeading: "Sign-in expired",
  expiredBody: "This sign-in link expired or was already used. Start again from Earthshine.",
  githubOnlyLead: "Continue with your GitHub account.",

  /** The lead of a code step; the address is shown in bold between the parts. */
  codeLead: ["A code is on its way to ", " if it can be used here."] as const,
  signedInAs: ["Signing in as ", "."] as const,

  email: "Email",
  password: "Password",
  newPassword: "New password",
  confirmPassword: "Confirm password",
  code: "6-digit code",

  continue: "Continue",
  signIn: "Sign in",
  createAccount: "Create account",
  resetPassword: "Set new password",
  continueWithGitHub: "Continue with GitHub",
  emailCode: "Email me a code instead",
  or: "or",

  change: "Use another email",
  toReset: "Forgot password?",
  toSignUp: "New here? Create an account",
  toPassword: "Use your password",

  expiresIn: (time: string) => `The code expires in ${time}.`,
  expired: "The code expired.",
  resend: "Send a new code",
  resendIn: (time: string) => `New code in ${time}`,
  codeResent: "A new code is on its way.",

  working: "Working…",
  hashing: "Securing your password…",
  redirecting: "Signed in. Returning to Earthshine…",

  passwordTooShort: "Use at least 8 characters.",
  passwordsDiffer: "The passwords do not match.",
  invalidEmail: "Enter a valid email address.",
  enterPassword: "Enter your password.",
  enterCode: "Enter the 6-digit code from the email.",

  errors: {
    invalid_credentials: "Wrong email or password.",
    invalid_code: "That code is wrong, expired or already used. Ask for a new one.",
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
