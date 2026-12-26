# Google OAuth verification

What is left to get drain's `gmail.modify` scope verified. Researched 2026-12-27; Google changes these pages often, so re-read them before submitting.

## Where things stand

- Cloud project `drain-518923` (no organization). Gmail API enabled.
- OAuth consent: External, **Testing**. The only test user is the developer.
- Scope: `https://www.googleapis.com/auth/gmail.modify` (restricted).
- Desktop client "drain desktop". Client JSON is at `~/.config/drain/google-client.json`. Never commit it.
- Testing status expires refresh tokens after 7 days, so a weekly sign-in is expected.
- The app has no Gmail support yet. **Do not submit until it does**: the demo video must show the real features.

## First, decide whether to verify at all

Verification is only needed to let other people use drain without the "unverified app" warning.

- **Only you:** staying in Testing needs no verification (weekly sign-in). Google also describes a "Personal mode" for apps only their creator uses; it cannot later be changed to External ([policy compliance](https://developers.google.com/identity/protocols/oauth2/production-readiness/policy-compliance)).
- **A few people:** an unverified app is capped at 100 users over the project's whole life.
- **Public:** follow the steps below.

## 1. Publish the site

1. Push to `main`.
2. Repo **Settings > Pages > Source: GitHub Actions** (once), then run the "Pages" workflow.
3. Check, signed out: <https://pablopunk.github.io/drain/>, `/privacy.html`, `/terms.html`.

## 2. Verify the domain

**Biggest risk in this list.** Google says the homepage must be on a verified domain you own. Reviewers have reportedly rejected `github.io` homepages with "homepage website is not registered to you" even after Search Console verification ([forum thread](https://discuss.google.dev/t/oauth-verification-stuck-homepage-website-is-not-registered-to-you-despite-search-console-verification-github-io-no-trust-safety-email-received/422342), [another](https://discuss.google.dev/t/oauth-verification-stuck-home-page-not-registered-to-you-no-trust-safety-email-received/388024)). These are user reports, not Google policy, and no official page says `github.io` is allowed or banned.

Facts:

- `github.io` is on the Public Suffix List, so `pablopunk.github.io` is itself the "top private domain" to authorize.
- You cannot add DNS records to it, so a Search Console **Domain property is impossible**. Only a **URL-prefix property** works, verified by HTML file or meta tag.

Do this, using the Google account that owns or edits `drain-518923`:

1. Verify the root, which needs the user-site repo `pablopunk/pablopunk.github.io`. It exists (default branch `master`) but Pages was off and the root returned 404 on 2026-12-27.
   1. In [Search Console](https://search.google.com/search-console), add a **URL prefix** property `https://pablopunk.github.io/`.
   2. Choose **HTML file** and download `google<token>.html`.
   3. Commit it, unchanged, to the root of `master` in that repo. Add an `index.html` too if you want the root to show something.
   4. In that repo, **Settings > Pages > Deploy from a branch > `master` / root**. This publishes everything in the repo, so look through it first. Do not set a custom domain there: it would also move `/drain/`.
   5. When `https://pablopunk.github.io/google<token>.html` loads, click **Verify**. Keep the file.
2. A URL-prefix property for `https://pablopunk.github.io/drain/` can be verified from this repo (put the file in `site/`). It proves control of `/drain/` only, and may not satisfy the authorized-domain check, so do not rely on it alone.
3. In **Google Auth Platform > Branding > Authorized domains**, add `pablopunk.github.io`.

**If Google rejects it:** point a domain you own at GitHub Pages (repo Settings > Pages > Custom domain, plus DNS), verify it as a Domain property (DNS TXT), and use it for the authorized domain and all three URLs. The pages use relative links, so they need no changes. Update the policy history link only if the repo moves.

## 3. Branding fields

Google Auth Platform > **Branding**:

| Field | Value |
| --- | --- |
| App name | `drain` |
| User support email | yours, or a Google Group. Users see it |
| App logo | [`google-logo-120.png`](google-logo-120.png) (120x120, from `assets/crimson-mail/web/icon-512.png`) |
| Application home page | `https://pablopunk.github.io/drain/` |
| Privacy policy | `https://pablopunk.github.io/drain/privacy.html` |
| Terms of service | `https://pablopunk.github.io/drain/terms.html` |
| Authorized domains | `pablopunk.github.io` |
| Developer contact | your email |

**Logo risk:** the icon is a red envelope whose flap reads as an "M". Google rejects logos that could be confused with its own, and this could be read as Gmail-like. If rejected, change the icon or submit without a logo.

Before submitting, remove the "Gmail support is coming" / "not released yet" notes in `site/index.html` and `site/privacy.html`, and replace the screenshot with one of the released app (no real mail in it).

## 4. Check the app meets the security rules

The [Workspace user data policy](https://developers.google.com/workspace/workspace-api-user-data-developer-policy) applies to restricted scopes. Before submitting, confirm:

- [ ] Tokens are stored only in the OS keyring, never in a plain file or log.
- [ ] Any mail cached on disk is encrypted. If drain caches mail at all, say so in the privacy policy.
- [ ] No mail content or tokens in logs or crash output.
- [ ] HTTPS only; loopback redirect with PKCE and `state`.
- [ ] There is a way to sign out that revokes the token and deletes it. Put the keyring entry's real name in the privacy policy.

## 5. Publish and submit

1. **Audience > Publish app** (Testing to In production). Until approved, users see the unverified warning and the 100-user cap applies.
2. **Data access:** confirm `gmail.modify` is the only Gmail scope listed.
3. **Verification center:** complete brand verification, then submit data access with the text below and the video.
4. Reply to Trust & Safety emails from the developer contact address. Google quotes about 6 weeks for restricted scopes.

### Scope justification (paste)

> drain is a keyboard-first desktop email client. It runs entirely on the user's computer and calls the Gmail API directly; the developer operates no servers. It lists the user's inbox and displays messages, and lets the user archive them (removing the INBOX label), mark them read or unread, and undo those actions, on one or many messages at once. These are core email client features and require gmail.modify. gmail.readonly can display mail but cannot change labels, so it cannot archive, mark read or unread, or undo. gmail.labels only manages label definitions; it cannot read messages or add and remove labels on them. gmail.metadata cannot read message bodies or modify messages. gmail.modify is the narrowest scope that covers reading and relabelling messages, and drain does not request https://mail.google.com/ because it never permanently deletes mail.

Permitted use case to select or mention: built-in email client.

### Demo video

Record the released build with a test account holding fake mail. English consent screen, English narration or captions, no cuts during the sign-in flow. Upload to YouTube as **Unlisted**. Its app name, logo and scope must match the submission.

| # | Show | Say or caption |
| --- | --- | --- |
| 1 | The homepage, then the privacy policy, with address bar | "drain, a desktop email client. Homepage and privacy policy." |
| 2 | Launch drain signed out; choose sign in | "Sign-in opens in the system browser." |
| 3 | Browser address bar, zoomed, showing the full `client_id=` | "This is the OAuth client ID of drain desktop." |
| 4 | Consent screen with app name and the Gmail permission expanded; click Continue (and show the unverified-app screen if it appears) | "drain asks for gmail.modify." |
| 5 | Loopback "you can close this tab" page, back to drain, inbox loads | "Mail is fetched directly from Gmail to this computer." |
| 6 | Move with `j`/`k`, open a message with `Enter` | "Reading uses the scope." |
| 7 | Select several with `x`, `J`, `s`; press `e`; show them gone from Inbox and present in All Mail in Gmail web | "Archive removes the INBOX label." |
| 8 | `u`; show them back in Gmail web | "Undo restores it." |
| 9 | `r` twice; show read/unread changing in Gmail web | "Mark read and unread." |
| 10 | Sign out, then the Google Account permissions page | "Access can be revoked at any time." |

If AI ships before submission, add: the disclosure below, the user agreeing, entering their own OpenRouter key, and mail being filed and preselected.

## 6. CASA security assessment

Google requires the annual assessment for apps that access restricted data "from or through a third-party server" ([restricted scope verification](https://developers.google.com/identity/protocols/oauth2/production-readiness/restricted-scope-verification)). drain has no developer server, but **no official page states that local apps are exempt**, and Google may still ask for it. The developer cannot afford it; if Google insists, stay in Testing or unverified.

Send this when submitting, or in reply to an assessment request:

> Hello,
>
> Please confirm that project drain-518923 does not require a CASA security assessment.
>
> drain is an installed desktop application. It calls the Gmail API directly from the user's computer. OAuth tokens are stored in the operating system keyring, and Gmail data is processed on that computer. The developer operates no backend or server of any kind, so no restricted-scope data is stored on or transmitted to servers operated by the developer, and the developer never has access to it. drain has no analytics or telemetry.
>
> As I understand the restricted scope requirements, the assessment applies to apps that access restricted data from or through a third-party server. If you consider it applies to drain anyway, please tell me which data flow triggers it.
>
> Thank you.

Do not send it unchanged if AI has shipped: see below. Also be ready to mention that drain requests sender favicons from sender domains (the domain name is derived from mail).

## 7. Before AI is enabled (not built)

**Get verified without AI first.** Sending sender, subject and snippet to OpenRouter passes restricted data through a third-party server, even with the user's own key. That may trigger CASA, and no Google page settles the case of a user's own third-party account. Ask Google before shipping it. Adding it also means updating the video and justification.

Also required: protection against prompt injection from mail content (the Workspace policy asks for it), and the model must only ever preselect or file, never act on its own. Check that the chosen model actually has a zero-data-retention endpoint; send `zdr: true` and `data_collection: "deny"` ([OpenRouter ZDR](https://openrouter.ai/docs/guides/features/zdr)) and fail rather than relax them.

### In-app disclosure

Shown in the app, on its own screen, immediately before the user turns AI on. A link to the privacy policy is not enough. It must not time out or disappear, and `Esc`, closing it or navigating away must count as "no". Off by default.

> **Turn on AI sorting?**
>
> For the mail being sorted, drain will send the **sender, subject and a short snippet**, and your category names, to **OpenRouter** and the model provider (openai/gpt-6-luna-decisions), using **your** OpenRouter account and key. It is used only to file mail into your categories and preselect messages. You pay any OpenRouter costs.
>
> drain asks for providers that keep no data and don't train on it. That is their commitment; drain can't check or enforce it. The drain developer receives nothing.
>
> You can turn this off at any time. Privacy policy: https://pablopunk.github.io/drain/privacy.html
>
> [ Turn on ]   [ Not now ]

## 8. After approval

Google re-checks restricted-scope apps yearly. A new scope, new data flow, or changed name, logo or domain needs re-submission.
