# Deploying Frappe CRM to Oracle Cloud (internal testing)

This runs the CRM stack on an Oracle Cloud Always Free ARM VM with HTTPS through Caddy.
It is meant for internal testers. The Frappe bench's built-in server runs behind Caddy, not
a hardened production stack.

## What runs where

| Container | Role | Exposed |
|---|---|---|
| `caddy` | HTTPS termination, Let's Encrypt certs, reverse proxy | 80, 443 (public) |
| `frappe` | Bench: web (8000), socket.io (9000), workers | 127.0.0.1 only |
| `mariadb` | Database | none |
| `redis` | Cache, queue, socket.io | none |

## 1. Create the VM

- Image: Canonical Ubuntu 22.04 or 24.04.
- Shape: `VM.Standard.A1.Flex`, **4 OCPU / 24 GB**.
- Boot volume: about 100 GB.
- Public IPv4 address, and an SSH key you keep.

Then open ports 80 and 443 in the VCN **Security List** (Networking → VCN → Security Lists → Ingress). Port 22 is already open.

## 2. Point a hostname at the VM

1. Create a subdomain at duckdns.org (for example `yourcrm.duckdns.org`) and set its IP to the VM's public IP.
2. Check it resolves: `dig +short yourcrm.duckdns.org` should print the VM IP.

Caddy can't get a certificate until this works.

## 3. Prepare the VM

SSH in, then:

```bash
ssh -i /path/to/key ubuntu@<PUBLIC_IP>

# The repo is public, so a plain clone works.
git clone -b deploy/oracle https://github.com/tharun06x/crm.git
cd crm/deploy/oracle

bash host-setup.sh      # installs Docker and opens ports 80/443
```

If the script installed Docker, it asks you to log out and back in. Do that, then run it again.

## 4. Configure and start

```bash
cp .env.example .env
nano .env               # set SITE_NAME, MYSQL_ROOT_PASSWORD, ADMIN_PASSWORD
```

Generate the passwords with `openssl rand -hex 24`. Then start everything:

```bash
docker compose up -d
docker compose logs -f frappe
```

The first run is slow (20–40 minutes on ARM): it initialises the bench, installs CRM, builds the frontend, and creates the site. Wait for the line `==> Starting bench`. Caddy gets its certificate once the site is up.

Open `https://<SITE_NAME>` and sign in as `Administrator` with `ADMIN_PASSWORD`.

### Choosing the code version

`FRAPPE_BRANCH` must match `CRM_BRANCH`, because CRM needs Frappe 16.63 or newer:

| CRM_BRANCH | FRAPPE_BRANCH | Use for |
|---|---|---|
| `develop` (default) | `develop` (default) | Latest CRM code |
| `main` | `version-16` | Stable release |

Set them in `.env`. Changing them only takes effect on a fresh bench (see below).

## Common tasks

**Check status**

```bash
docker compose ps
docker compose logs -f frappe caddy
```

**Restart after a reboot.** Nothing to do: every service has `restart: unless-stopped`, and Docker starts on boot.

**Update the CRM code** (after pushing changes to your branch):

```bash
docker compose exec frappe bash -c '
  cd /home/frappe/frappe-bench/apps/crm && git pull &&
  cd /home/frappe/frappe-bench &&
  bench --site "$SITE_NAME" migrate &&
  bench build --app crm
'
docker compose restart frappe
```

To run a different branch or Frappe version from scratch, change `CRM_BRANCH` / `FRAPPE_BRANCH` in `.env` and delete the `bench-data` volume. This also deletes the site data, so back up first.

**Back up the site**

```bash
docker compose exec frappe bash -c 'bench --site "$SITE_NAME" backup --with-files'
docker compose exec -T frappe bash -c 'tar czf - -C /home/frappe/frappe-bench/sites "$SITE_NAME/private/backups"' > backup-$(date +%F).tgz
```

Copy the `.tgz` off the VM regularly. Oracle's boot volume backups are a second layer.

**Stop everything** (keeps data): `docker compose down`

**Never run** `docker compose down -v`. That deletes the database and site volumes.

## Troubleshooting

| Symptom | Check |
|---|---|
| Site not reachable at all | `sudo iptables -L INPUT -n --line-numbers`: the ACCEPT rules for 80/443 must sit above the REJECT rule. Re-run `host-setup.sh`. Confirm the Security List has the ingress rules. |
| Certificate not issued | DNS must point at the VM (`dig`). Check `docker compose logs caddy`. |
| `frappe` restarts in a loop | `docker compose logs frappe`. Usually a bad `.env` value, a Frappe/CRM branch mismatch, or a failed `get-app` (fix the value, then `docker compose up -d`). |
| `Site ... already exists` or a partial site | A previous run failed mid-install. Run `docker compose exec frappe bench --site "$SITE_NAME" drop-site` (this deletes the site) and restart. |
| Out of memory during the build | Check `free -h`. The 24 GB VM should be enough. |
| `frappe/bench` fails to pull | Confirm the VM is ARM64 with `uname -m` (should print `aarch64`). |

## Limits to know about

- **Not production-hardened.** `bench start` runs Frappe's development-style server behind Caddy. Keep it to internal testers.
- **Developer mode is off** (`DEVELOPER_MODE=0`). Turn it on only while debugging, and turn it off again afterwards.
- **Email is muted** (`MUTE_EMAILS=1`), so test environments don't send real messages.
- **Your code is cloned from `CRM_REPO`/`CRM_BRANCH`.** Push your branch to the remote before deploying. Uncommitted local changes are not used.
- **Idle reclaim.** Oracle can reclaim Always Free instances that stay idle for long periods. Regular use avoids this.
