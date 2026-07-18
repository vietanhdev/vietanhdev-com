#!/usr/bin/env bash
# Verify a deployment of vietanhdev.com actually behaves the way Flathub and the
# existing redirect both need it to.
#
# Run it against a Vercel PREVIEW url before repointing DNS — that's the whole
# point. A preview proves the config works while vietanhdev.com is still pointing
# at the old redirect, so the cutover is boring.
#
#   scripts/verify.sh https://vietanhdev-com-xxxx.vercel.app   # preview
#   scripts/verify.sh https://vietanhdev.com                   # after DNS
#   scripts/verify.sh                                          # defaults to prod
#
# Exit code is non-zero if any REQUIRED check fails. A missing Flathub token is a
# warning, not a failure: the token cannot exist until the app is published on
# Flathub, so a correct deployment legitimately ships the placeholder for a while.
set -uo pipefail

# NOTE: every `grep -q` below reads from a herestring, never from a pipe. Under
# `pipefail`, `grep -q` exits on its first match and SIGPIPEs the writer, whose
# 141 becomes the pipeline's status — so a successful match reads as FALSE. That
# bug silently inverted the "is this HTML?" check here once already.

BASE="${1:-https://vietanhdev.com}"
BASE="${BASE%/}"
WELL_KNOWN="${BASE}/.well-known/org.flathub.VerifiedApps.txt"
REDIRECT_TARGET_HOST="vietanh.dev"

pass=0; fail=0; warn=0
ok()   { printf '  \033[32m✓\033[0m %s\n' "$1"; pass=$((pass+1)); }
bad()  { printf '  \033[31m✗\033[0m %s\n' "$1"; fail=$((fail+1)); }
note() { printf '  \033[33m!\033[0m %s\n' "$1"; warn=$((warn+1)); }

curl_available() { command -v curl >/dev/null || { echo "ERROR: curl not found" >&2; exit 2; }; }
curl_available

printf '\nVerifying %s\n\n' "${BASE}"

# ── 1. The verification file itself ──────────────────────────────────────────
echo "Flathub verification file"

# Flathub follows redirects but REQUIRES https. Resolve the whole chain and make
# sure every hop stayed on https — a single http hop invalidates verification.
chain="$(curl -sS -L --max-time 20 -o /dev/null \
          -w '%{http_code} %{url_effective}\n' "${WELL_KNOWN}" 2>/dev/null)"
code="${chain%% *}"
final="${chain#* }"

if [[ "${code}" == "200" ]]; then
  ok "serves 200 (${final})"
else
  bad "expected 200, got ${code} (landed on ${final})"
fi

if [[ "${final}" == https://* ]]; then
  ok "final URL is https"
else
  bad "final URL is not https — Flathub rejects plain http: ${final}"
fi

# The catch-all redirect must NOT swallow this path. That is the exact bug the
# current Cloudflare redirect has: /.well-known/... lands on the homepage.
if [[ "${final}" == *"/.well-known/org.flathub.VerifiedApps.txt" ]]; then
  ok "path preserved through redirects"
else
  bad "path was swallowed by a redirect — ended at ${final}"
fi

ctype="$(curl -sS -L --max-time 20 -o /dev/null -w '%{content_type}' "${WELL_KNOWN}" 2>/dev/null)"
case "${ctype}" in
  text/plain*) ok "Content-Type is ${ctype}" ;;
  text/html*)  bad "Content-Type is ${ctype} — you are being served a web page, not the token file" ;;
  *)           bad "unexpected Content-Type: ${ctype:-<none>}" ;;
esac

body="$(curl -sS -L --max-time 20 "${WELL_KNOWN}" 2>/dev/null)"
if [[ -z "${body}" ]]; then
  bad "file is empty"
elif grep -qi '<html\|<!doctype' <<<"${body}"; then
  # Check this BEFORE counting tokens. An intercepted request returns a whole
  # HTML page, and every non-comment line of it would otherwise be counted as a
  # token — reporting "carries 23 real token line(s)" for a homepage.
  bad "body is HTML, not the token file — a redirect is still intercepting this path"
else
  # Strip comments and blanks the way Flathub does, then look at what is left.
  tokens="$(printf '%s\n' "${body}" | sed -e 's/#.*$//' -e '/^[[:space:]]*$/d' | tr -d '\r')"
  if [[ -z "${tokens}" ]]; then
    note "no token lines yet (file is all comments)"
  elif grep -q 'REPLACE_ME_WITH_FLATHUB_TOKEN' <<<"${tokens}"; then
    note "still the placeholder token — expected until Bulwark is published on Flathub"
  else
    n="$(printf '%s\n' "${tokens}" | wc -l | tr -d ' ')"
    ok "carries ${n} token line(s)"
  fi
fi

# ── 2. The existing redirect must survive ────────────────────────────────────
# vietanhdev.com has always forwarded to vietanh.dev. Taking that away to serve
# one text file would be a regression, so prove it still works.
echo
echo "Redirect to ${REDIRECT_TARGET_HOST}"

for path in "/" "/blog" "/some/deep/path"; do
  dest="$(curl -sS -L --max-time 20 -o /dev/null -w '%{url_effective}' "${BASE}${path}" 2>/dev/null)"
  if [[ "${dest}" == *"${REDIRECT_TARGET_HOST}"* ]]; then
    ok "${path} -> ${dest}"
  else
    bad "${path} did not reach ${REDIRECT_TARGET_HOST} (got ${dest})"
  fi
done

# ── 3. Summary ───────────────────────────────────────────────────────────────
echo
printf 'passed %d   failed %d   warnings %d\n\n' "${pass}" "${fail}" "${warn}"

if (( fail > 0 )); then
  echo "FAILED — do not repoint DNS until these pass against a preview URL."
  exit 1
fi
if (( warn > 0 )); then
  echo "OK, with warnings (see above). Deployment is correct; the token is pending."
  exit 0
fi
echo "All checks passed."
