# Runbook: garret (Nix binary cache)

Operator runbook for garret on peria, the fleet's Nix binary cache.
Review [`AGENTS.md`](../../AGENTS.md) before running any command here.

garret is two units on one host:

| Unit | User | Port | Reached at | Auth |
| --- | --- | --- | --- | --- |
| `garret-puller.service` | `garret-puller` | 8081 | `cache.jeiang.dev` | Anonymous |
| `garret-pusher.service` | `garret` | 8082 | `cache-push.jeiang.dev` | OIDC (GitHub Actions + Pocket ID) |

The Puller is in group `garret` only to share the database: `/var/lib/garret`
is `garret:garret` 0750 and the database files are 0660. The signing key
(`garret`, 0400) and the admin socket (`garret`, 0600) are out of its reach.
The Puller has its own S3 key (`garret/puller-s3-*`), limited by its S4
policy to GetObject on the bucket; only the Pusher holds the key that can
write it. After creating or rotating the Puller's key, confirm in the S4
console that its policy still grants GetObject only, and that `/ready/deep`
passes.

Metrics and `/healthz` are on separate listeners (9091 Pusher, 9092 Puller),
listening on all interfaces and reachable over the NetBird mesh; zantark scrapes them.
zantark also probes the Puller's `/ready/deep`, which fetches the first
byte of a real NAR through a presigned URL, so revoked S3 credentials or an
S4 outage fail it while `/ready` and the NAR redirects still look healthy.

Both hostnames must stay grey-clouded / DNS-only in Cloudflare.
`cache-push.jeiang.dev` is a hard requirement — a push is one streaming PUT
of a whole compressed NAR and Cloudflare rejects bodies over 100 MB on the
free plan, so a proxied push hostname 413s on any sizeable closure.
`cache.jeiang.dev` is a choice: NAR requests answer 302 to a presigned S3
URL, so proxying could only ever cache narinfo, while exposing the cache to
shared-PoP bans that block CI.

## Deploy

```bash
just deploy peria --skip-checks
```

Then check both units and a real round-trip:

```bash
ssh peria.svr.jeiang.dev 'bash -c "systemctl status garret-pusher garret-puller crowdsec-firewall-bouncer"'
```

```bash
curl -fsS https://cache.jeiang.dev/nix-cache-info
```

```bash
curl -fsS https://cache.jeiang.dev/ready/deep
```

A push is verified by the next `main` CI run, or manually:

```bash
nix run github:jeiang/garret#garret -- login https://cache-push.jeiang.dev
```

```bash
nix run github:jeiang/garret#garret -- push /nix/store/<some-path>
```

`login` writes the client config at `$XDG_CONFIG_HOME/garret/config.toml`
from the Pusher's discovery document. Every client command takes its token
from `GARRET_TOKEN`, then `oidc.client_secret_file` (client credentials,
renewed automatically), then the GitHub Actions environment, then the stored
login.

GitHub Actions tokens are accepted only from the repositories and workflows
listed in `githubPushers` in `modules/services/garret/default.nix`. A new repository
or workflow that pushes needs its entry there first.

## Operations

`garret-admin` is installed on peria. It talks to the Pusher over its
admin socket at `/run/garret/admin.sock`, so it needs root and a running
Pusher; it never opens the database directly.

| Task | Command |
| --- | --- |
| Object count, usage vs quota, in-flight uploads | `ssh -t peria.svr.jeiang.dev sudo garret-admin status` |
| One object's metadata, who pushed it included | `ssh -t peria.svr.jeiang.dev sudo garret-admin show /nix/store/<path>` |
| List the pins | `ssh -t peria.svr.jeiang.dev sudo garret-admin pins` |
| Force a GC pass | `ssh -t peria.svr.jeiang.dev sudo garret-admin gc run` |
| Backfill signatures after adding a key (refuses rows whose existing signature does not verify) | `ssh -t peria.svr.jeiang.dev sudo garret-admin resign` |
| Audit rows against blobs (dry run) | `ssh -t peria.svr.jeiang.dev sudo garret-admin fsck --verify-sizes` |
| Take a database copy now | see [Backup](#backup) |

### Pruning old closures

`prune` deletes every closure last pushed before a cutoff, keeping whatever
a newer push or a live pin still references. The cutoff is a UTC date or an
age, at least a day ago. Without `--apply` it only lists what would go:

```bash
ssh -t peria.svr.jeiang.dev sudo garret-admin prune --before 90d
```

```bash
ssh -t peria.svr.jeiang.dev sudo garret-admin prune --before 90d --apply
```

Negotiation and uploads pause while an applied prune runs.

### Deleting what one identity pushed

For a leaked or misused push identity, first revoke it (`githubPushers` in
`modules/services/garret/default.nix`, or the Pocket ID client or user),
then list everything that subject first pushed. The subject is
`<issuer>#<sub>`, the `pushed_by` that `garret-admin show` prints; `--since`
takes a UTC date or an age:

```bash
ssh -t peria.svr.jeiang.dev "sudo garret-admin delete --pushed-by 'https://token.actions.githubusercontent.com#repo:jeiang/<repo>:ref:<ref>' --since 2d"
```

Without `--apply` the command is a dry run that only lists them; add
`--apply` to the same command to delete them. Unlike GC and `prune`,
`delete` is unconditional: it can remove paths other cached closures
reference, and those closures stay incomplete until they are pushed again.

### Key rotation

Generate the replacement (the key name is positional, not a flag), then read
back its public half:

```bash
nix run github:jeiang/garret#garret-admin -- key generate cache.jeiang.dev-2 ./key
```

```bash
nix run github:jeiang/garret#garret-admin -- key show ./key
```

`signingKeyFiles` is a list precisely so a rotation can overlap: add the new
key to `modules/services/garret/secrets.yaml` alongside the old, with the same
`owner = "garret"` and no `mode` or `group` (sops-nix's 0400), since a
group-readable key is one the Puller can read. Deploy and run
`garret-admin resign` to backfill signatures; from then on every path
carries both signatures.

In this repository the public key lives in three places:

- `cacheKey` in `modules/base/facts.nix`, which `modules/base/nix.nix` reads into
  every host's `trusted-public-keys`. It holds one key, so for the overlap
  add a second `caches` entry in `modules/base/nix.nix` with
  `url = self.lib.facts.cacheUrl` and the new key, and deploy every host.
- `GARRET_PUBLIC_KEY` in `.github/actions/install-nix/action.yml`. It holds
  one key; replace it once `resign` has run. The other repositories in
  `githubPushers` carry a copy each.
- `extra-trusted-public-keys` in `zakkart-bootstrap.md`; replace it too.

Only after every host trusts the new key, set `cacheKey` to it, remove the
extra `caches` entry, deploy, and drop the old key from
`modules/services/garret/secrets.yaml` and `signingKeyFiles`.

## Backup

The 6-hourly `restic-backups-garret` job does not stop garret. Its prepare step
removes `/var/lib/garret/backup.db` and has the Pusher write a fresh consistent
copy there with `garret-admin backup` (SQLite `VACUUM INTO`, mode 0600),
and restic backs up only that file. The job fails if the Pusher is down. To
take a copy by hand, pick a new name inside `/var/lib/garret` (the Pusher can
write nowhere else and never overwrites a file):

```bash
ssh -t peria.svr.jeiang.dev sudo garret-admin backup /var/lib/garret/manual-<date>.db
```

## Moving the live index

Stop both old units before copying `garret.db` and any `garret.db-wal`.
The WAL can remain nonempty after a clean stop; omitting it loses committed
changes. Do not copy `garret.db-shm`; SQLite rebuilds it. Verify both copied
files before starting either unit on the destination, and assign them to
the destination's `garret` user and group with mode 0660.

Only one host may run the Pusher against the bucket. Keep the retired
Pusher, Puller, backup timer, and maintenance timer masked across reboots.
On a retired NixOS host, mask symlinks in `/etc/systemd/system.control/`
take precedence over the store-backed units. A rollback must copy the
current index back before removing those masks; the retired index is stale.

Transfer only the cache domains' existing Caddy certificates and private
keys before changing DNS. Preserve their permissions and verify TLS against
the destination address while public DNS still points to the old host.

## Restoring the index

The copy is older than the bucket. Blobs evicted since it was taken still
have rows in it, and blobs uploaded since have none. `fsck --repair` drops
the first kind; the orphan sweep deletes the second and clients push them
again. That costs cache misses, never a broken closure, provided pushes stay
closed until fsck has covered every restored row. See garret's
`docs/operations.md` ("Backup and restore") for the reasoning.

1. Restore the copy to a scratch directory and check it
    ([`restore.md`](restore.md#restore-to-a-scratch-directory)). The file is
    `/tmp/restore-garret/var/lib/garret/backup.db`.

2. Close the push endpoint. The NetBird interface is trusted, and Caddy
    reaches the Pusher over loopback, so a separate table rejects the
    Pusher's port on every interface. A deploy leaves it in place, a reboot
    does not: do not reboot peria before step 7, and if it reboots, repeat this step at once.

    ```bash
    ssh -t peria.svr.jeiang.dev "sudo nft 'add table inet garret-restore; add chain inet garret-restore input { type filter hook input priority -10; }; add rule inet garret-restore input tcp dport 8082 reject with tcp reset'"
    ```

3. Stop both units:

    ```bash
    ssh -t peria.svr.jeiang.dev sudo systemctl stop garret-puller garret-pusher
    ```

4. Put the copy in place, owned by `garret`, and delete the old WAL, which
    would otherwise be replayed over it:

    ```bash
    ssh -t peria.svr.jeiang.dev "sudo bash -c 'install -d -o garret -g garret -m 0750 /var/lib/garret && install -o garret -g garret -m 0660 /tmp/restore-garret/var/lib/garret/backup.db /var/lib/garret/garret.db && rm -f /var/lib/garret/garret.db-wal /var/lib/garret/garret.db-shm'"
    ```

5. Start only the Pusher, then repair:

    ```bash
    ssh -t peria.svr.jeiang.dev sudo systemctl start garret-pusher
    ```

    ```bash
    ssh -t peria.svr.jeiang.dev sudo garret-admin fsck --repair --verify-sizes
    ```

6. Start the Puller:

    ```bash
    ssh -t peria.svr.jeiang.dev sudo systemctl start garret-puller
    ```

7. fsck skips rows younger than 24 hours, and no restored row is newer than
    the copy. From 24 hours after the snapshot time `restic-garret snapshots`
    showed, run the step 5 fsck again, then reopen pushes:

    ```bash
    ssh -t peria.svr.jeiang.dev sudo nft delete table inet garret-restore
    ```

    CI pushes fail until then; its push steps are best-effort.

8. Re-apply any pins set or removed since the copy was taken, and delete
    the scratch directory.

### Cold cache

Without a usable copy, start from an empty cache:

1. Stop both units: `ssh -t peria.svr.jeiang.dev sudo systemctl stop garret-puller garret-pusher`.
2. Empty the `garret` bucket.
3. Replace the database with an empty one. Both units skip their start while
    the file is missing, so a lost index never starts a sweep that empties
    the bucket: `ssh -t peria.svr.jeiang.dev "sudo bash -c 'install -d -o garret -g garret -m 0750 /var/lib/garret && rm -f /var/lib/garret/garret.db /var/lib/garret/garret.db-wal /var/lib/garret/garret.db-shm && install -o garret -g garret -m 0660 /dev/null /var/lib/garret/garret.db'"`.
4. Start both units again: `ssh -t peria.svr.jeiang.dev sudo systemctl start garret-pusher garret-puller`.
5. Let CI push again on the next `main` run.
