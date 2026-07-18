# vietanhdev.com

A deliberately tiny Vercel project that does two things:

1. serves `/.well-known/*` — currently the Flathub domain-verification token for
   `com.vietanhdev.bulwark`;
2. forwards **everything else** to <https://vietanh.dev>, which is what
   `vietanhdev.com` has always done.

Point 2 is not an afterthought. `vietanhdev.com` is not a site — it is a redirect
to the real one. Replacing it with a static file host would quietly break that,
so this project keeps the redirect and carves out only the one path that has to
be served directly.

## Why this exists

Flathub verifies app ownership by mapping the app-id to a domain — drop the first
component, reverse the rest — so `com.vietanhdev.bulwark` resolves to
`vietanhdev.com`. It then fetches
`https://vietanhdev.com/.well-known/org.flathub.VerifiedApps.txt` and looks for
the app's token on a line of its own.

The current redirect can't satisfy that. It is a **catch-all that discards the
path**: request the verification file today and you land on
`https://www.vietanh.dev/` — an HTML page, HTTP 200, no token. Flathub follows
redirects, so a *path-preserving* redirect would have worked; this one isn't.

## Two things to know before you start

**The token doesn't exist yet.** It comes from the
[Flathub Developer Portal](https://flathub.org/developer-portal), and only after
Bulwark is published on Flathub and you have collaborator access to its
repository. There is no way to pre-generate it. Deploy this now if you like — it
will serve the placeholder and verify nothing until you paste the real token in.

**Verification is optional.** It grants the blue checkmark next to the developer
name. It is *not* a gate on publishing, and it is not blocking the Flathub
submission.

## Deploying

```bash
npm i -g vercel        # if you don't have it
vercel link            # attach this directory to a Vercel project
vercel                 # preview deployment -> prints a URL
```

Then **verify the preview before touching DNS**:

```bash
scripts/verify.sh https://<the-preview-url>.vercel.app
```

That run is the whole safety net: it proves the config is right while
`vietanhdev.com` is still pointing at the old redirect, so the cutover carries no
risk. Only once it passes:

```bash
vercel --prod
```

…then add `vietanhdev.com` as a domain on the Vercel project and move the DNS
record. Today the domain is fronted by **Cloudflare**, so the change happens
there — and note that a Cloudflare Page Rule or Redirect Rule will win over
Vercel regardless of DNS. If verification still fails after the cutover, that
leftover rule is the first thing to check.

Finally, re-run against the real domain:

```bash
scripts/verify.sh https://vietanhdev.com
```

## What `scripts/verify.sh` checks

| Check | Why |
|---|---|
| Returns 200 | The obvious one |
| Final URL is `https://` | Flathub follows redirects but **requires** HTTPS; one `http` hop invalidates it |
| Path survives redirects | The exact bug the current setup has — the catch-all swallows `/.well-known/...` |
| `Content-Type: text/plain` | Serving HTML here means a redirect is still intercepting the path |
| Body isn't HTML | Belt and braces on the same failure, since a 200 HTML page looks fine to `curl -o /dev/null` |
| Token present, comments stripped | Distinguishes "deployed correctly, token pending" from "misconfigured" |
| `/`, `/blog`, `/some/deep/path` still reach `vietanh.dev` | The redirect must not regress |

A missing token is a **warning**, not a failure — a correct deployment
legitimately ships the placeholder until Flathub issues one. Anything else is a
hard failure and exits non-zero.

`.github/workflows/verify.yml` runs the same script on push and daily. The daily
run is the useful one: a verification file that silently starts 404ing — a
changed redirect rule, a DNS edit, an expired cert — is otherwise invisible until
Flathub quietly drops the checkmark.

## Filling in the token

Edit `public/.well-known/org.flathub.VerifiedApps.txt`, replace the
`REPLACE_ME_WITH_FLATHUB_TOKEN` line with the real token, and deploy. Keep one
token per line if more apps get verified under this domain later; `#` comments
are ignored by Flathub.

## If you'd rather skip all of this

`io.github.vietanhdev.bulwark` as an app-id is verified by logging in with
GitHub — no domain, no file, no DNS. The trade-off is a less clean app-id and a
rename, which is free before submission and painful after.
