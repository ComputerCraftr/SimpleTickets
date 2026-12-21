# SimpleTickets

SimpleTickets is a support desk built with Yesod, PostgreSQL 19 and Vue 3. Customers submit tickets and follow public replies. Staff manage tickets, internal notes and reporting through role-based permissions.

Use a fresh database or a reviewed version 1 or 2 installation for production. Version 3 adds [private avatars](#private-avatars). Version 2 adds [inventory and depreciation reporting](docs/inventory.md) and supports multiple roles per account. Unversioned installations require separate review. Keep backups and never reset existing volumes to upgrade.

## Start a local development instance

Install Docker with BuildKit, Compose v2 and a compatible Buildx plugin (0.17 or newer). Run these commands from the repository root with an unused project name. The first build downloads the base images, npm packages and Haskell dependencies. Stack uses the compiler bundled in the Haskell image.

```bash
export COMPOSE_PROJECT_NAME=simpletickets-dev-new
export YESOD_ADMIN_EMAIL=admin@example.test
printf 'Admin password: '
read -rs YESOD_ADMIN_PASSWORD
export YESOD_ADMIN_PASSWORD
APP_PORT=8080 docker compose --env-file /dev/null -f docker-compose.dev.yml up --build
```

Run this example in Bash. Use a new password from your password manager at the prompt. Open [the local sign-in page](http://localhost:8080/login). Development binds HTTP to the loopback interface. Keep its fallback credentials and local database settings out of production. To stop, use the same project name and Compose file with `stop`.

## Frontend delivery

Open the NGINX port for both environments. The [shared Dockerfile](Dockerfile) builds Vite once per set of frontend inputs. Yesod runs a Node export worker on demand. NGINX serves the browser bundle.

- In development the `assets` service runs once as `node` without network access. It copies the complete Vite output to a fresh directory, then atomically replaces the `dist` symlink. A successful exit is expected. NGINX mounts that volume read-only. Run the same `up --build` command after changing the frontend.
- In production the `nginx-runtime` stage packages the generated HTML, hashed assets, configuration template and entry point together. Rebuild and replace the NGINX image when these change. There is no production asset volume or Node service. Roll back the whole image if necessary.

Vite minifies the production bundle. The Node builder generates Brotli and gzip copies of public hashed JavaScript, CSS, SVG, JSON and text assets and verifies both against their originals. The pinned NGINX image uses njs to select an existing file from the same release. Only the original public URL is exposed. HTML, authentication, API responses and errors bypass compression. Keep Prettier on source files and leave generated output under `static/dist` untouched.

NGINX serves the shell at `/`, `/tickets`, `/calendar`, `/login`, `/signup` and `/admin`. The production admin network restriction applies before serving `/admin` and before forwarding administration API requests. The shell uses `no-store`. Successful requests for Vite assets under `/static/dist/assets/` are immutable for one year. Unknown pages, missing chunks and unknown API paths return 404. Reload an old tab if it requests a retired bundle.

Vue mounts only after `/api/csrf` returns the expected token metadata and the browser accepts the cookie. A bootstrap error leaves the form unavailable. Check upstream health, cookies and TLS before retrying. Yesod still handles `/api/`, legacy `/auth/`, the favicon and robots file.

## Build cache

Use the same Docker builder for repeated Compose builds. Docker reuses dependency layers when manifests are unchanged. After a lockfile change, [BuildKit cache mounts](https://docs.docker.com/build/cache/optimize/#use-cache-mounts) let npm reuse package downloads and Stack reuse compiled dependencies. The frontend runs `npm ci --prefer-offline` and builds assets as `node` (UID 1000). Stack builds as `www-data` (UID 33). Development and production keep separate project compilation caches.

The builder manages these caches independently of Compose service volumes. A new builder or cache eviction requires a cold build. Use a trusted builder for release images. The runtime images contain neither the build caches nor `node_modules`.

## Container permissions

Both web images run as `www-data` (UID and GID 33). Root owns the executable. NGINX serves the frontend assets. The runtime contains no source checkout or build tools. Rebuild with `docker compose --env-file /dev/null -f docker-compose.dev.yml up --build` after editing code. Keep the same project name and port settings.

Compose makes the web filesystem read-only, drops capabilities and prevents privilege escalation. Each environment has a separate private volume for the session key under `/var/lib/simpletickets`. Keep that volume across replacements. Losing the key invalidates existing sessions. The previous checkout key is never copied into an image.

NGINX runs as UID 101 with a private temporary directory. The host ports map to internal ports 8080 and 8443. Certbot uses a dedicated outbound network and publishes no ports. It shares only the HTTP-01 webroot and the public TLS staging volume with the edge proxy. Two offline jobs stage the private client and server identities separately. The web application receives no certificate volumes.

## Use the application

| Starting role | Default access |
| --- | --- |
| Customer | Sign up at `/signup`, choose a site, create tickets and read or reply to personal tickets. Internal notes stay private. |
| Agent | Search and manage tickets, update statuses and add internal notes. |
| Supervisor | Use the agent tools and open `/calendar` for date, inbox, priority, site and company filters. Export CSV uses the last applied filters. |
| Administrator | Open `/admin` to manage accounts, roles, companies and sites. Select an active account to impersonate and use the banner to stop. Check the audit log for the actor, target, reason and times. |

The backend checks permissions on each request. Impersonation cannot grant permissions the actor lacks. Editing a role changes the effective permissions on subsequent requests. Startup preserves edits to existing roles. Changing the bootstrap password in the environment does not reset an existing account's password.

## Deploy a fresh HTTPS instance

Production requires TLS 1.3 clients. The same minimum applies to the private mTLS connection. The HTTP request body limit is 2 MiB.

Install Python 3.11 or newer and OpenSSL on the host for certificate setup. Use a separate host or Compose project for production. Point the public DNS name to the host. Make TCP ports 80 and 443 reachable and allow UDP 443 for HTTP/3. A temporary NGINX listener needs port 80 free during initial HTTP-01 verification. The setup script removes it after issuance. Review the [CIS NGINX v3.1.0 checklist](docs/CIS.md) and the deployment-specific items before accepting traffic.

1. Copy `.env.example` to a new `.env` with mode 600. Set `ADMIN_NETWORK` to the trusted administrator IP or CIDR seen by the edge proxy. Verify the source address before deploying behind NAT. Access to `/admin` and `/api/admin/` requires that network as well as application permissions. Set `DOMAIN_NAME`, `CERTBOT_EMAIL`, `YESOD_ADMIN_EMAIL`, `YESOD_ADMIN_PASSWORD`, `POSTGRES_PASSWORD`, `SIMPLETICKETS_APP_DB_PASSWORD` and `SIMPLETICKETS_DEPLOY_DB_PASSWORD`. Use a different random password for each account and keep the file private. The app reads its own database and administrator bootstrap settings on every start.
2. Set the shell variables below to match the non-secret values in that file. Compose loads the remaining values from `.env`. Use a separate staging project, volumes and credentials for a rehearsal with `CERTBOT_STAGING=1`.
3. Start the empty database, provision roles once, and apply the reviewed SQL. Then initialize the private upstream certificates, obtain the public certificate and start the services. Stop on any failed command.

```bash
export COMPOSE_PROJECT_NAME=simpletickets-prod-new
export DOMAIN_NAME=tickets.example.org CERTBOT_EMAIL=ops@example.org
export CERTBOT_STAGING=0
docker compose -f docker-compose.prod.yml config --quiet
docker compose -f docker-compose.prod.yml build web nginx
docker compose -f docker-compose.prod.yml up -d --wait db
docker compose -f docker-compose.prod.yml -f docker-compose.deploy.yml run --rm --no-deps provision
docker compose -f docker-compose.prod.yml -f docker-compose.deploy.yml run --rm --no-deps migrate
scripts/init-upstream-pki.sh
scripts/init-letsencrypt.sh
docker compose -f docker-compose.prod.yml up -d
docker compose -f docker-compose.prod.yml ps
curl --fail --show-error "https://$DOMAIN_NAME/api/health"
```

### PostgreSQL schema and privileges

Routine production startup runs neither deployment command. The web process uses `simpletickets_app` with `YESOD_SCHEMA_MODE=verify`. It checks the ledger before seeding data and exits if the ledger is missing or unexpected. The login can read and write application data and read the ledger. It cannot create tables or edit the ledger. Development and disposable backend tests use Persistent migrations.

The deployment overlay runs short-lived `psql` clients on the private database network. Use `provision` only for initial setup or intentional password rotation. It uses the bootstrap login to configure the application and deployment roles. To rotate credentials, update the corresponding secrets, rerun `provision` and recreate web if its password changed. Keep deployment credentials out of the web environment.

For each release, back up the database, review [the versioned SQL](sql/migrations) and rehearse on a disposable database. Stop old writers before upgrading. Version 2 removes the single-role column, version 3 permanently drops legacy avatar URLs and version 4 introduces dated role grants. Use the same Compose project and healthy database. Rebuild the web and NGINX images for the new release before restarting services.

```bash
docker compose -f docker-compose.prod.yml -f docker-compose.deploy.yml run --rm --no-deps migrate
docker compose -f docker-compose.prod.yml up -d --wait
```

Fresh databases use [the current bootstrap](sql/migrations/current_baseline.sql) and the shared inventory, avatar and membership migrations. Version 1 upgrades validate account memberships and ticket history before dropping the old role column. Both version 1 and version 2 installations then apply [the avatar migration](sql/migrations/003_avatar.sql). Legacy URLs are discarded without fetching them. Existing accounts start with initials. [Version 4](sql/migrations/004_membership_history.sql) marks existing grants as imported at migration time. Earlier grant dates remain unknown. Review the [history rules](docs/inventory.md#read-history) before interpreting old records. To roll back after a committed migration, restore a tested pre-upgrade backup and the matching application together.

The `simpletickets_deploy` login assumes the non-login schema owner for a single transaction under an advisory lock. Reapplying the current release preserves data and credentials. If the command fails, stop the rollout and inspect the error. An existing unversioned database requires a separately reviewed migration plan. Never mark it as applied by hand. Run `python3 scripts/check_deploy.py` to test the commands on an isolated PostgreSQL instance.

The edge proxy connects to an NGINX sidecar using mutual TLS. Only the sidecar can reach Yesod through the shared loopback interface on port 3000. Keep the CA key offline after provisioning. Rotate the internal client and server certificates **before 90 days**. Follow the [certificate procedures](docs/CIS.md) for the separate trust domains. Certbot renews the public certificate using the webroot. The proxy reloads every six hours.

After changing proxy settings, run `scripts/check-nginx.sh` and `python3 scripts/check-nginx-traffic.py`. Rebuild and recreate the production proxy with `docker compose -f docker-compose.prod.yml up -d --build nginx` to render an updated template. Verify HTTPS, sign-in and a ticket round trip. If the check fails, restore the last working proxy configuration and matching certificate mounts, then recreate the affected services. Preserve database volumes. A proxy rollback does not reverse database changes.

## API guide

Use same-origin cookies. A GET to `/api/csrf` primes the CSRF cookie. Send its value in the header specified by the response on every write. The client implementation is in [api.ts](frontend/src/services/api.ts). Authentication endpoints share a limit of five requests per second per IP with a burst of ten.

| Routes | Purpose |
| --- | --- |
| `/api/csrf` | Uncached session bootstrap with CSRF cookie and header names |
| `/api/health`, `/api/site-locations` | Public health and active site lookup |
| `/api/auth/signup`, `/api/auth/login`, `/api/auth/logout`, `/api/auth/me` | Customer registration, password login, logout and session state |
| `/api/avatar`, `/api/avatar/image` | Signed-in account only. Read or change avatar settings and retrieve the processed image |
| `/api/meta`, `/api/customers`, `/api/companies` | Lookups and authorized customer or company operations |
| `/api/tickets`, `/api/tickets/:id`, `/api/tickets/:id/threads` | Search, create, read, update, delete and reply |
| `/api/stats/calendar`, `/api/stats/reports`, `/api/stats/reports/csv` | Calendar, breakdowns and export with `reports.view` |
| `/api/admin/users`, `/api/admin/roles`, `/api/admin/site-locations`, `/api/admin/companies/:id` | Account, permission and location administration |
| `/api/admin/impersonate`, `/api/auth/impersonate/stop`, `/api/admin/impersonation-logs` | Begin, end and review impersonation |

Statistics and depreciation reports accept start and end dates up to 731 days apart. Ticket statistics allow 1,000 groups per breakdown and 2,000 ticket rows or 8 MiB per CSV. Larger reports return HTTP 413. Narrow the date range or add filters to get a complete result. See [inventory reporting](docs/inventory.md) for depreciation export limits and historical calculations.

See the [route definitions](config/routes.yesodroutes) for methods and the [contributor guide](CONTRIBUTING.md) for local checks, CI, accessibility testing and isolated database tests.

## Private avatars

Open **Profile** to choose Sun, Moon, Leaf or Wave. Alternatively, select a single PNG or JPEG of at most 1 MiB and 2,048 pixels on each side. The server crops it to a 256 × 256 square and saves a newly encoded PNG without the original metadata. If processing fails, the previous choice remains. **Remove avatar** restores initials.

Only the signed-in owner can read or change the avatar. Settings are unavailable during impersonation. No avatar is attached to tickets, account lists or session responses. Preset artwork ships with the application. The browser displays uploads through a private, uncached image endpoint. No remote URL is accepted.

Each web process admits one upload at a time. The worker has a ten-second deadline, one Sharp processing thread and a 128 MiB JavaScript heap limit. Native decoder allocations are additional. A processed image over 256 KiB is rejected. The original is held temporarily during processing. Database backups include saved avatars and should receive the same access controls and retention policy as account data. Removing an avatar does not erase earlier backups.
