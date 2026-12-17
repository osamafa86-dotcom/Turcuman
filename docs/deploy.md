# Deploying the Tercüman engine

## Where it runs

The engine runs on the owner's own VPS, as one Docker container. Cloudflare sits in front of it,
then the server's shared Caddy, which serves many other sites too.

- Public address: `https://tercuman.emdatra.org`
- Sessions: `wss://tercuman.emdatra.org/v1/session`
- Health: `https://tercuman.emdatra.org/healthz` answers `{"ok":true}`.
- Dev page (only while `DEV_PAGE=1`): `https://tercuman.emdatra.org/dev?token=<APP_TOKEN>`

The DNS record is proxied by Cloudflare. Caddy uses its internal certificate (`tls internal`)
towards Cloudflare. The container publishes no port; Caddy reaches it as `tercuman-engine:8080`
on the shared Docker network `deploy_default`.

## What is in `deploy/vps/`

- `docker-compose.yml`: the one service, `tercuman-engine`, built from `engine/Dockerfile`.
  It has a read-only root, no capabilities, a 384 MB memory limit and capped logs.
- `engine.env`: the settings that are not secret.
- `tercuman.caddy.tmpl`: the site's Caddy block, with two placeholders.
- `check-template.py`: checks the template the way the renderer does.
- `README.md`: the same files in more detail, and the rollback steps.

## How a deployment happens

The owner's infrastructure repository does every step. No step is done by hand.

1. It clones this repository on the server.
2. It writes the secrets file `/opt/sites/tercuman/.env` (mode 600) from its GitHub Actions secrets.
3. It builds and starts the container:
   `TERCUMAN_ENV_FILE=/opt/sites/tercuman/.env docker compose -p tercuman -f deploy/vps/docker-compose.yml up -d --build`
4. It creates the DNS record in Cloudflare.
5. It renders `tercuman.caddy.tmpl` into the server's Caddy folder, validates it and reloads Caddy.
   It rolls back if the reload fails.

## Settings and secrets

`deploy/vps/engine.env` holds the settings that are not secret:

- `PORT=8080`
- `TRUSTED_PROXY_HOPS=1`: Caddy is the one proxy in front of the engine.
- `DEV_PAGE=1`: on for private testing only. It becomes `0` before any public release.
- `VOICE_<KIND>_<LANG>`: the vendor voice id for each voice kind in each language, twelve in all.
  `KIND` is `WOMAN_CALM`, `WOMAN_CLEAR`, `MAN_CALM` or `MAN_CLEAR`; `LANG` is `AR`, `TR` or `EN`.
  Each voice is a speaker native in its language. Voice ids are public, not secrets.
- `VOICE_CALM_ID` and `VOICE_CLEAR_ID`: the last resort for any language (the Arabic calm man and
  clear woman, the two voices in use before 2026-12-17). The apps' old values `calm` and `clear`
  mean `man-calm` and `woman-clear`.

  The engine tries voices for a kind and a language in this order, each id once and unset ones
  skipped: that kind's variable for the language; the other kind of the same sex; the two kinds of
  the other sex (the one with the same word, calm or clear, first); the last resort of the kind's
  word (`VOICE_CALM_ID` for a `-calm` kind, `VOICE_CLEAR_ID` for a `-clear` kind); the other last
  resort. A variable that is empty or only white space counts as not set. If the vendor answers 404
  or 403 for a voice, the engine takes the next one for that request; any other status fails the
  speech at once. A request that needed a replacement writes one log line, `tts_voice_fallback`,
  with the fields `kind`, `lang`, `status` (the first refusal's) and `tried` (how many voices were
  requested).

  To swap a voice: first try the new voice id against the vendor from the server (the
  infrastructure repository's read-only voice task), then change its line in `engine.env` and deploy
  the engine. No app release is needed. After the deploy the container's log must hold no
  `tts_voice_fallback`: a voice that is quietly replaced still answers `/healthz`.
- `TRANSLATION_VENDOR=gemini`: translation and word alternatives run on Gemini.
- `STT_VENDOR=elevenlabs`: speech-to-text runs on ElevenLabs.
- `MAX_SESSIONS=5`: a small cap for the trial (R94). The vendors' concurrency is not measured yet;
  a sixth connection gets HTTP 503 at the door instead of a session that dies later. Raise it after
  measuring.

Every other setting keeps the default of `engine/src/config.ts`.

The secrets live only on the server, in `/opt/sites/tercuman/.env`. They are the variables that
`engine/.env.example` lists under "Secrets", without the voice ids. Today that is
`ELEVENLABS_API_KEY`, `GEMINI_API_KEY` and `APP_TOKEN`. `APP_TOKEN` is at least 6 letters and
digits; the engine refuses to start with a shorter one (a long random one is safer). `ANTHROPIC_API_KEY` is needed only when
`TRANSLATION_VENDOR=claude`, and `SONIOX_API_KEY` only when `STT_VENDOR=soniox`. In the secrets file
each value is written in single quotes, so that Compose does not expand a `$` inside a value. The
infrastructure step refuses a value that holds a single quote or a newline.

## Limits that matter in production

- **One instance only.** The daily usage limits and the connection counts live in the engine's
  memory. A second instance would keep its own counts.
- **Caller addresses.** The engine counts connections per caller. It reads the last
  `X-Forwarded-For` entry, which Caddy writes. For a request from Cloudflare, Caddy copies
  `CF-Connecting-IP`. For any other request, it writes the socket address. Each entry must be a bare
  address, with no port.
- **Caddy reloads.** Other sites reload Caddy often. The site keeps open WebSockets for 35 minutes
  after a reload, longer than the longest session (30 minutes), so a reload never cuts a call.

## How to update

Push to the branch the server follows, then run the infrastructure repository's deployment again.
It rebuilds the image and recreates the container. Open sessions end when the old container stops.
Then it removes this project's old images by their label, so the server's disk does not fill up
(the command is in `deploy/vps/README.md`).

## How to roll back

- To an earlier version: deploy the earlier commit the same way.
- To remove the site: follow the three steps in `deploy/vps/README.md` (compose down, delete the
  Caddy file and reload, delete the DNS record).

## How to check it

```
curl -s https://tercuman.emdatra.org/healthz
```

The answer must be exactly `{"ok":true}`. While `DEV_PAGE=1`, open the dev page on a phone and
speak: text should appear on both sides, and the translation should play.

Then check that the engine counts callers one by one behind the proxy (R55). If
`TRUSTED_PROXY_HOPS` is wrong, every caller shares one counter.

1. From one address, send 35 requests to `/dev` in quick succession (no token is needed), for
   example `for i in $(seq 35); do curl -s -o /dev/null -w '%{http_code}\n' https://tercuman.emdatra.org/dev; done`.
   At most 30 get 401 and the rest get 429 (the count starts again each minute, so a run that
   crosses into a new minute may show a few more 401s).
2. At that moment, send one request to `/dev` from a second address (another network, such as a
   phone without Wi-Fi). It must get 401, not 429.

## Deployment record

The engine has been deployed and in daily use since 2026-12-16.
