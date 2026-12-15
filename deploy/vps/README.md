# deploy/vps — the engine on the owner's VPS

The files the server needs to run the Tercüman engine. The owner's infrastructure repository uses
them; nothing here is run by hand. The full story is in [`docs/deploy.md`](../../docs/deploy.md).

## Files

| File | What it is |
|---|---|
| `docker-compose.yml` | One service, `tercuman-engine`, built from `engine/Dockerfile`. Joins the shared `deploy_default` network only and publishes no port. Read-only root, no capabilities, memory, process and log limits. |
| `engine.env` | The non-secret settings (port, proxy hops, dev page, placeholder voice ids). Versioned. |
| `tercuman.caddy.tmpl` | The site's block for the shared Caddy. The infrastructure repository renders it: `__HOST__` becomes the site address and `__TLS__` becomes `tls internal` (or nothing). |
| `check-template.py` | Checks the template against the renderer's rules (each placeholder once, none in a comment, braces balanced). CI runs it on every push. |

## The command the server runs

From this repository's clone on the server:

```
docker compose -p tercuman --env-file /opt/sites/tercuman/.env -f deploy/vps/docker-compose.yml up -d --build
```

`TERCUMAN_ENV_FILE` must be set (in the environment or in the `--env-file`) to the absolute path
of the secrets file, `/opt/sites/tercuman/.env`. Compose stops with a clear message if it is not.

## Secrets

The secrets file lives on the server only (mode 600), written by the infrastructure repository from
its GitHub Actions secrets. It holds the variables that `engine/.env.example` lists under
"Secrets", except `VOICE_CALM_ID` and `VOICE_CLEAR_ID`, which are in `engine.env`. That list is not
repeated here because the set of vendors is about to change.

It is read after `engine.env`, so a value there overrides one here. Compose expands `$` in
unquoted and double-quoted values of these files, so a value that contains `$` must be written in
single quotes (`NAME='value'`).

## Roll back

1. `docker compose -p tercuman -f deploy/vps/docker-compose.yml down` (with `TERCUMAN_ENV_FILE` set),
   then `docker image rm tercuman-engine:local`.
2. Delete the site's one file in `/srv/sites/caddy/` (rendered from `tercuman.caddy.tmpl`) and reload Caddy.
3. Delete the one DNS record for the site in Cloudflare.

No other site shares anything with this one except Caddy and the `deploy_default` network.
