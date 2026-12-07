# Cloud operations

How to run the installations of many businesses on one hosted server (change `cloud-hosting`). Each business gets
its own subdomain, its own backend container and its own database; nothing is shared except the server, PostgreSQL
and the web app. For a server inside one restaurant, see [operations.md](operations.md) instead.

> **Printing:** a hosted installation does not reach network printers in the restaurant; their tickets stay queued.
> **USB printers** print: they are plugged into a PC, Mac, or Android tablet in the restaurant whose **Print bridge**
> screen fetches the tickets from the server over HTTPS (change `add-escpos-printers`; see "USB printers and the print
> bridge" in [printing.md](printing.md)). Nothing needs to be opened in the restaurant's network. Network printers on
> hosted installations wait for a later change.

```
  Server (Docker)
  +--------------------------------------------------------------+
  |  web (Caddy, ports 80/443, Let's Encrypt per subdomain)      |
  |    baeren.<domain>  /api/* -> backend-baeren   /* -> web app |
  |    sonne.<domain>   /api/* -> backend-sonne    /* -> web app |
  |  postgres: database + role pos_baeren, pos_sonne, ...        |
  |  backup:   daily, per business, copied off the server        |
  +--------------------------------------------------------------+
```

Everything lives in `deploy/cloud/`. `tenants/<code>.env` is the list of businesses; `tenant.sh` generates
`compose.tenants.yml` and `caddy/<code>.caddy` from it. Do not edit the generated files.

## 1. Server

- A Linux VPS (e.g. Infomaniak) with Docker Engine and the Compose plugin, `git`, `curl`, `openssl`.
- Memory: about 1 GB for PostgreSQL and Caddy plus `POS_BACKEND_MEMORY` (default 512 MB) per business. 16 GB are
  enough for about 20 businesses.
- Open ports 80 and 443 only.

### DNS

At the DNS provider of your domain (here `paynesh.example.ch`), point both of these to the server's public IPv4 (A)
and, if it has one, IPv6 (AAAA) address:

| Name | Type | Value |
|---|---|---|
| `paynesh.example.ch` | A / AAAA | server address |
| `*.paynesh.example.ch` | A / AAAA | server address |

Caddy then gets a certificate from Let's Encrypt for each business when the business is created. Nothing has to be
installed on phones or PCs.

### Backup storage

Create a bucket on S3-compatible storage outside the server (e.g. Infomaniak Swiss Backup or Object Storage) and an
access key for it.

### Install

```sh
git clone https://github.com/SwissSoftware/paynesh.git
cd paynesh/deploy/cloud
cp .env.example .env
```

Edit `.env`:

- `POS_CLOUD_DOMAIN`: the domain from above, e.g. `paynesh.example.ch`.
- `POS_ACME_EMAIL`: your address; Let's Encrypt writes to it before certificates expire.
- `POS_CADDY_GLOBAL`: leave empty.
- `POS_PG_ADMIN_PASSWORD`: `openssl rand -hex 24`. Keep it with your notes.
- `POS_BACKUP_REMOTE`: `backup:<bucket>/<path>`, and `POS_BACKUP_S3_*` with endpoint, region and key of the bucket.

Keep a copy of `.env` and of the `tenants/` directory outside the server: they contain the database passwords.

## 2. Businesses

### Create

```sh
./tenant.sh create baeren "Restaurant Bären"
```

The code (`baeren`) becomes the subdomain and is what staff type in the app. It has 3 to 30 lower-case letters,
digits or hyphens and starts with a letter. A code cannot be used twice, also not after a business was removed.

The first run builds the images and takes several minutes. At the end the command prints:

```
Business 'baeren' (Restaurant Bären) is ready at https://baeren.paynesh.example.ch/
First admin: username admin, one-time PIN 123456 (shown only now; set a new PIN after logging in)
```

Give the address and the one-time PIN to the business's admin. They log in, set a new PIN under **Staff** with
**Reset PIN** for `admin`, and create their staff.

### List

```sh
./tenant.sh list
```

shows code, state (`active`/`suspended`), health of the backend (`healthy`, `starting`, `unhealthy`, `stopped`) and
name.

### Suspend and resume

```sh
./tenant.sh suspend baeren   # web and app show "not available"; all data is kept
./tenant.sh resume baeren
```

### Update all businesses

Take a backup first (`./tenant.sh backup`), then:

```sh
./tenant.sh update-all
```

It pulls the latest version, builds the images once, and restarts the backends one after another; each migrates its
database when it starts. It lists every business whose backend does not become healthy and then exits with an error;
the others run the new version. Check a failed business with `docker compose --env-file .env -f compose.yml -f
compose.tenants.yml logs backend-<code>`. Use `--no-pull` to rebuild the checked-out version.

Update outside service hours: each backend is unavailable for about half a minute.

## 3. Backup and restore

Every day at `POS_BACKUP_TIME` the backup container writes, per business,
`backups/<code>/paynesh-<code>-<stamp>.dump` (database) and `...-images.tar.gz` (menu images), and copies both to
`POS_BACKUP_REMOTE/<code>/`. Files older than `POS_BACKUP_KEEP_DAYS` are deleted on both sides. A failing business is
logged as `BACKUP FAILED <code>`; the others are still backed up.

```sh
./tenant.sh backup            # all businesses now
./tenant.sh backup baeren     # one business now
docker compose --env-file .env -f compose.yml -f compose.tenants.yml logs --tail 20 backup
```

Check once a week that new files arrive in the bucket.

### Restore one business

```sh
ls backups/baeren             # or list the bucket; pick the stamp, e.g. 2026-11-30_0330
./tenant.sh restore baeren 2026-11-30_0330
```

Only `baeren` is stopped and replaced; the other businesses keep running. A backup that is no longer on the server
is fetched from the bucket. If the restore fails, the database stays as it was.

### Move an on-site installation to the cloud

1. On the on-site server, take a backup (`docker compose exec backup /scripts/backup.sh`, see
   [operations.md](operations.md#5-backup-and-restore)).
2. On the hosted server, create the business: `./tenant.sh create baeren "Restaurant Bären"`.
3. Copy the two files to `backups/baeren/`, renamed to `paynesh-baeren-<stamp>.dump` and
   `paynesh-baeren-<stamp>-images.tar.gz`.
4. `./tenant.sh restore baeren <stamp>`. Staff log in with their existing PINs.
5. Switch the devices to the store app (next section) and enter the code `baeren`.

### Rebuild a lost server

Install as in section 1 with the saved `.env` and `tenants/` directory, run `./tenant.sh generate`, then for each
business copy its newest backup from the bucket and run `./tenant.sh restore <code> <stamp>`.

## 4. Apps

The store app is one build for all businesses. Build it from `app/` with the domain and **without** `API_BASE_URL`:

```sh
flutter build appbundle --dart-define=POS_CLOUD_DOMAIN=paynesh.example.ch
flutter build ipa --dart-define=POS_CLOUD_DOMAIN=paynesh.example.ch
```

On first start the app asks for the business code, shows the business name to confirm, and remembers it. **Change
business** on the login screen connects to another one. The web app needs no code: open
`https://<code>.paynesh.example.ch/`.

Apps built with `API_BASE_URL` (on-site installations) keep connecting to that address only.

## 5. Security notes

- The backends are not reachable from outside; only Caddy is. Each business's database role can connect to its own
  database only.
- Logins: 5 wrong PINs lock an account for 5 minutes; 20 failed logins from one address within 15 minutes block that
  address for 15 minutes. A blocked address shows in the backend log as `Logins from <address> rejected`.
- The API description (`/v3/api-docs`) is switched off on hosted backends.

## 6. Trial run

`./selftest.sh` checks the whole setup on a trial machine: two businesses, HTTPS, separation, suspend/resume, backup
and restore. It only runs with `POS_CLOUD_DOMAIN` ending in `.test` and `POS_CADDY_GLOBAL=local_certs`, and is what CI
runs. Never run it on a production server.
