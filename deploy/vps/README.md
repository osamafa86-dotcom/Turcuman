# deploy/vps — the engine on the owner's VPS

The files the server needs to run the Tercüman engine. The owner's infrastructure repository uses
them; nothing here is run by hand. The full story is in [`docs/deploy.md`](../../docs/deploy.md).

## Files

| File | What it is |
|---|---|
| `docker-compose.yml` | One service, `tercuman-engine`, built from `engine/Dockerfile`. Joins the shared `deploy_default` network only and publishes no port. Read-only root, no capabilities, memory, process and log limits. |
| `engine.env` | The non-secret settings (port, proxy hops, dev page, voice ids, translation vendor, translation model and thinking level, speech-to-text vendor). Versioned. To return to the fast model, delete the `TRANSLATION_MODEL` and `GEMINI_THINKING_LEVEL` lines from `engine.env` and redeploy. |
| `tercuman.caddy.tmpl` | The site's block for the shared Caddy. The infrastructure repository renders it: `__HOST__` becomes the site address and `__TLS__` becomes `tls internal` (or nothing). |
| `check-template.py` | Checks the template against the renderer's rules (each placeholder once, none in a comment, braces balanced). CI runs it on every push. |

## The command the server runs

From this repository's clone on the server:

```
TERCUMAN_ENV_FILE=/opt/sites/tercuman/.env docker compose -p tercuman -f deploy/vps/docker-compose.yml up -d --build
```

`TERCUMAN_ENV_FILE` names the secrets file by its absolute path. Compose stops with a clear message
if it is not set. There is no `--env-file`: it would make Compose read the secrets file for
interpolation, where `TERCUMAN_ENV_FILE` is not defined.

## Secrets

The secrets file lives on the server only (mode 600), written by the infrastructure repository from
its GitHub Actions secrets. It holds the variables that `engine/.env.example` lists under
"Secrets", except `VOICE_CALM_ID`, `VOICE_CLEAR_ID` and the twelve `VOICE_<KIND>_<LANG>` variables, which are in `engine.env`. With
`TRANSLATION_VENDOR=gemini` and `STT_VENDOR=elevenlabs` (in `engine.env`) that is
`ELEVENLABS_API_KEY`, `GEMINI_API_KEY` and `APP_TOKEN`. `APP_TOKEN` is at least 6 letters and
digits; the engine refuses to start with a shorter one (a long random one is safer). `ANTHROPIC_API_KEY` is needed only when
`TRANSLATION_VENDOR=claude`, and `SONIOX_API_KEY` only when `STT_VENDOR=soniox`.

It is read after `engine.env`, so a value there overrides one here. In the secrets file each value
is written in single quotes (`NAME='value'`), so that Compose does not expand a `$` inside a value;
the infrastructure step refuses a value that holds a single quote or a newline.

## Update

The infrastructure step runs the same command again: Compose rebuilds the image and recreates the
container. After a successful rebuild it removes this project's old, now untagged images, and no
other project's:

```
docker image prune -f --filter label=org.opencontainers.image.title=tercuman-engine
```

The label is set in `engine/Dockerfile`; CI checks that the built image carries it.

After the build and the prune, the step reports the server's free disk (`df -h /`): the disk is shared and nearly full.

## Roll back

1. `docker compose -p tercuman -f deploy/vps/docker-compose.yml down` (with `TERCUMAN_ENV_FILE` set),
   then `docker image rm tercuman-engine:local`.
2. Delete the site's one file in `/srv/sites/caddy/` (rendered from `tercuman.caddy.tmpl`) and reload Caddy.
3. Delete the one DNS record for the site in Cloudflare.

No other site shares anything with this one except Caddy and the `deploy_default` network.
