# Deploying to Render

Forka runs on [Render](https://render.com) as a Docker web service with a
managed PostgreSQL database. [`render.yaml`](../render.yaml) describes both, so
Render creates them from the repository (a "Blueprint").

## First deploy

1. Generate a secret locally: `mix phx.gen.secret` (64+ characters; Render's
   own generated values are too short for Phoenix).
2. In Render, choose **New > Blueprint**, pick this repository and confirm.
3. Render asks for the variables marked `sync: false`:
   - `SECRET_KEY_BASE`: the secret from step 1.
   - `ADMIN_EMAIL` and `ADMIN_PASSWORD` (12+ characters): the first `/admin`
     account. After the first deploy, delete both from the service's
     Environment page; the admin stays in the database.
4. Wait for the build. The app answers at `https://forka.onrender.com`
   (or the name Render gives it).

## What happens on each boot

`rel/overlays/bin/start` runs `Forka.Release.setup/0` and then the server:

- runs pending migrations;
- seeds the words from `priv/repo/seeds.exs` only while the `words` table is empty;
- creates the admin from `ADMIN_EMAIL`/`ADMIN_PASSWORD` if both are set and it
  does not exist yet. The admin's email is already confirmed, since nobody can
  follow a confirmation link at boot. A password under 12 characters stops the
  boot, so the deploy fails instead of running with no admin.

Render's health check calls `/health`, which answers `200` only when the
database responds (`503` otherwise). `config/prod.exs` keeps `/health` out of
the HTTPS redirect, so Render's plain-HTTP probe gets the real answer instead
of a redirect.

This runs at boot, not as a pre-deploy command, because the free plan has no
pre-deploy command and no shell.

## Deploys

Render deploys `main` after its GitHub checks pass (`autoDeployTrigger:
checksPass`). The `Docker` workflow builds the image and boots it against
PostgreSQL on every pull request that changes the build, the boot step
(`lib/forka/release.ex`, `priv/repo/`) or the health check. It checks that the
words were seeded, the admin was created confirmed, `/health` and `/` answer
as Render would call them, and that a second boot changes nothing. A broken
image fails there first.

## Plans and cost

`render.yaml` starts on the free plans:

| Piece | Free | Cheapest paid |
| --- | --- | --- |
| Web service | $0, 512 MB, sleeps after 15 min idle (~1 min to wake) | $7/month, 512 MB, always on |
| PostgreSQL | $0, 1 GB, **expires 30 days after creation** | $6/month (256 MB RAM) + $0.30/GB storage |

Before the free database expires, change `forka-db` to `plan: basic-256mb`
(about $6.30/month with 1 GB). Move the web service to `plan: starter` ($7) if
the cold start or the dropped LiveView connections when it sleeps get in the
way. Both together: about $13/month.

## Email

No email provider is configured yet. Production uses `Swoosh.Adapters.Logger`,
so confirmation and password reset links appear in the Render logs. Configure
a real adapter in `config/runtime.exs` before opening sign-ups to strangers.

## Custom domain

Add the domain in Render and set `PHX_HOST` to it. Without `PHX_HOST`, the app
uses `RENDER_EXTERNAL_HOSTNAME`, which Render sets.
