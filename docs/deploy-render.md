# Deploying to Render

Forka runs on [Render](https://render.com) as a Docker web service.
[`render.yaml`](../render.yaml) describes it, so Render creates it from the
repository (a "Blueprint"). The PostgreSQL database lives outside Render, on
[Neon](https://neon.tech): Render's free databases expire 30 days after
creation, Neon's free plan does not.

## The database (Neon)

1. Create a Neon project. Pick an AWS region close to the Render service
   (`us-east-1` for Render's `virginia`), and PostgreSQL 18 to match CI.
2. In **Connect**, turn **Connection pooling off** and copy the direct
   connection string (`postgresql://…@ep-….neon.tech/neondb?sslmode=require…`).
   The app keeps its own pool (`POOL_SIZE=5`), so it doesn't need Neon's
   PgBouncer, and a direct connection avoids its transaction-mode limits on
   session state.
3. Paste the string as is. The app turns TLS on by itself (`DATABASE_SSL`,
   default `true`) and verifies Neon's certificate against the image's CA
   store, so `sslmode` in the string has no effect. `channel_binding` (`prefer`,
   `require` or `disable`) is applied: with `require`, the app connects only
   over TLS with SCRAM channel binding (`Forka.Repo`).

The first boot creates the tables, so the Neon database can start empty.

## First deploy

1. Generate a secret locally: `mix phx.gen.secret` (64+ characters; Render's
   own generated values are too short for Phoenix).
2. In Render, choose **New > Blueprint**, pick this repository and confirm.
3. Render asks for the variables marked `sync: false`:
   - `DATABASE_URL`: Neon's direct connection string.
   - `SECRET_KEY_BASE`: the secret from step 1.
   - `ADMIN_EMAIL` and `ADMIN_PASSWORD` (12+ characters): the first `/admin`
     account. After the first deploy, delete both from the service's
     Environment page; the admin stays in the database.
4. Wait for the build. The app answers at `https://forka.onrender.com`
   (or the name Render gives it).

**Moving from a Blueprint that had a Render database:** syncing this
`render.yaml` doesn't delete the old `forka-db`. Delete it in Render yourself
(after copying anything you want to keep with `pg_dump`), and set
`DATABASE_URL` on the service to the Neon string, since it was linked to the
old database before.

## What happens on each boot

`rel/overlays/bin/start` runs `Forka.Release.setup/0` and then the server:

- runs pending migrations;
- seeds the words from `priv/repo/seeds.exs` only while the `words` table is empty, or, with
  `PUBLISH_WORDS=true`, makes the catalog equal to the files
  ([Publishing a word catalog](#publishing-a-word-catalog));
- creates the admin from `ADMIN_EMAIL`/`ADMIN_PASSWORD` if both are set and it
  does not exist yet. The admin's email is already confirmed. A password under
  12 characters stops the boot, so the deploy fails instead of running with no
  admin.

Render's health check calls `/health`, which answers `200` only when the
database responds (`503` otherwise). `config/prod.exs` keeps `/health` out of
the HTTPS redirect, so Render's plain-HTTP probe gets the real answer instead
of a redirect.

This runs at boot, not as a pre-deploy command, because the free plan has no
pre-deploy command and no shell.

## Deploys

Render deploys `main` after its GitHub checks pass (`autoDeployTrigger:
checksPass`). The `Docker` workflow builds the image and boots it against a
local PostgreSQL (with `DATABASE_SSL=false`) on every pull request that changes
the build, the boot step (`lib/forka/release.ex`, `priv/repo/`) or the health
check. It checks that the
words were seeded, the admin was created confirmed, `/health` and `/` answer
as Render would call them, and that a second boot changes nothing. A broken
image fails there first.

## Publishing a word catalog

Merging a change to `priv/repo/seeds/words-pt.csv` or `words-en.csv` does not change the live
words. Publishing is a separate step. It replaces the whole catalog: words and categories that
are not in the files are deleted, also those added in `/admin`. Matches played or in play keep
their words. A Room that had chosen a removed category cannot start until its owner picks
"Todas as categorias".

**Publish**

1. Wait until the deploy with the new files is live.
2. In Neon, create a restore point (a branch or snapshot of the database). Not verified from
   this repository: what the project's plan offers and how long it keeps it.
3. In Render, open the service's Environment page, add `PUBLISH_WORDS` with the value `true`
   (exactly that) and deploy.
4. Check it (below), then delete `PUBLISH_WORDS` and deploy again. While it is set, every
   boot undoes the edits made in `/admin`.

If a file has a word that breaks a rule or repeats, nothing changes and the boot stops, so the
deploy fails. The log names the words.

**Check**

The boot log says `PUBLISH_WORDS: catalog replaced, 480 words in the files`, or
`catalog unchanged` when the live words were already the same. Then run this in Neon's SQL
editor:

```sql
select c.language, c.name, count(w.id)
from categories c left join words w on w.category_id = c.id
group by 1, 2 order by 1, 2;
```

Today's files give 16 rows, 8 for `en` and 8 for `pt`, each with 30 words. Last, start a match
in each language, one with a single category and one with all.

**Go back**

Revert the commit that changed the files, let it deploy, and publish again. Rooms that chose a
category that was deleted in between do not get that choice back (the recreated category gets a
new id).

The catalog from before the curated ones (the first Render deploy) cannot be published again:
some of its words break today's rules. Only Neon's restore point brings it back, and that also
undoes every match, room and account change made since.

## Plans and cost

| Piece | Free | Cheapest paid |
| --- | --- | --- |
| Render web service | $0, 512 MB, sleeps after 15 min idle (~1 min to wake) | $7/month, 512 MB, always on |
| Neon PostgreSQL | $0, 0.5 GB storage, compute scales to zero when idle | Usage-based (Launch plan) |

Neon suspends its compute after a few idle minutes and wakes it on the next
connection, which adds a short delay to the first query. Render's health check
calls `/health` (a database query) while the service is awake, so the Neon
compute stays up as long as the Render service does; both sleep when nobody
plays. Move the web service to `plan: starter` ($7) if the cold start or the
dropped LiveView connections when it sleeps get in the way, and check Neon's
monthly compute allowance before doing so, since an always-on service keeps
the database awake too.

## Email

Forka sends two emails, both through [Resend](https://resend.com) on its free tier:
the password-reset link and the email-change link, for players (in Portuguese) and
admins (in English). Sign-up sends no email.

1. In Resend, add and verify a sending subdomain of Forka's domain (DNS records from
   Resend's dashboard).
2. Create an API key with sending access only.
3. In Render, set `RESEND_API_KEY` to the key and `MAIL_FROM` to an address on the
   verified subdomain (for example `nao-responda@<subdomain>`), then redeploy.

Without both variables the app boots and sends nothing; each attempt logs
`Email not sent: no email provider is configured (set RESEND_API_KEY and MAIL_FROM).`
A provider error logs only its status. No recipient, subject, body or link is ever
logged. To rotate the key, create a new one in Resend, replace `RESEND_API_KEY` in
Render, redeploy, then delete the old key.

## Custom domain

Add the domain in Render and set `PHX_HOST` to it. Without `PHX_HOST`, the app
uses `RENDER_EXTERNAL_HOSTNAME`, which Render sets.
