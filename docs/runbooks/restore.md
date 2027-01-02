# Runbook: restic restore

Restore one Legion service's backup set, or artemis's `/persist` allowlist.
Read [`AGENTS.md`](../../AGENTS.md) first. Every Legion command runs on the
node that owns the service. `sudo` needs no password inside an SSH session.

## Where the Legion backups are

- Bucket `legion-restic-backups` at `https://s3.eu-central-1.s4.mega.io`,
  created outside this flake with an application key scoped to it.
- One repository per service:
  `s3:https://s3.eu-central-1.s4.mega.io/legion-restic-backups/<node>/<service>`.
- Secrets in `modules/backups/secrets.yaml`: `restic/password` (one
  repository password for all services) and `restic/s4-env` (an
  `AWS_ACCESS_KEY_ID=` line and an `AWS_SECRET_ACCESS_KEY=` line).
- Each node has a `restic-<service>` wrapper that already sets the
  repository, password file, and S4 credentials, so no secret leaves the node.
- The four sections below are the Legion procedure. artemis has its own.
- The backed-up paths and the units a backup stops:

  ```sh
  nix eval --json .#nixosConfigurations.<node>.config.backups.jobs
  ```

## List snapshots

```sh
ssh -t <node>.svr.jeiang.dev sudo restic-<service> snapshots
```

## Restore to a scratch directory

Never restore over live data first.

```sh
ssh -t <node>.svr.jeiang.dev sudo restic-<service> restore <snapshot-id> --target /tmp/restore-<service>
```

## Verify

- Every path in the job's `paths` exists under `/tmp/restore-<service>`.
- Each SQLite database passes an integrity check:

  ```sh
  ssh -t <node>.svr.jeiang.dev "sudo nix shell nixpkgs#sqlite -c sqlite3 /tmp/restore-<service>/<path-to-db> 'PRAGMA integrity_check;'"
  ```

- File counts and sizes are close to the live path.
- Delete the scratch copy when done:

  ```sh
  ssh -t <node>.svr.jeiang.dev sudo rm -rf /tmp/restore-<service>
  ```

## Restore over the live path

Only after the scratch copy passes, and only to recover from data loss.

1. Stop the job's timer and every unit in its `pauseUnits`. A backup that
    runs during the restore would start the units again; atuin's runs hourly:

    ```sh
    ssh -t <node>.svr.jeiang.dev sudo systemctl stop restic-backups-<service>.timer <pause-units>
    ```

2. Restore. Do not add `--delete`: with `--target /` it deletes everything on
    the node that is not in the snapshot.

    ```sh
    ssh -t <node>.svr.jeiang.dev sudo restic-<service> restore <snapshot-id> --target / --overwrite always
    ```

3. Start the units and the timer again and confirm the service answers:

    ```sh
    ssh -t <node>.svr.jeiang.dev sudo systemctl start <pause-units> restic-backups-<service>.timer
    ```

## Pocket ID version 2

Version 2 cannot open a database that version 3 has converted. Going back needs
a snapshot from before the upgrade, and loses every change made since. A
snapshot that holds `francis.db` is from version 3:

```sh
ssh -t vida.svr.jeiang.dev "sudo restic-pocket-id ls <snapshot-id> | grep francis"
```

The weekly prune removes the last version 2 snapshot from S4, but
[artemis](#second-copies-on-artemis) keeps it.

1. Stop the service, its backup, and the upgrade timer, which would start version
    2 on the converted database as soon as the revert is on `main`:

    ```sh
    ssh -t vida.svr.jeiang.dev sudo systemctl stop auto-upgrade.timer restic-backups-pocket-id.timer pocket-id
    ```

2. Revert the upgrade in `modules/services/pocket-id/`, and merge it.
3. Move the converted data away. A write-ahead log left beside a restored
    database corrupts it:

    ```sh
    ssh -t vida.svr.jeiang.dev sudo mv /mnt/pocket-id/data /mnt/pocket-id/data-3
    ```

4. Restore the snapshot:

    ```sh
    ssh -t vida.svr.jeiang.dev sudo restic-pocket-id restore <snapshot-id> --target /
    ```

5. `just deploy vida --skip-checks` starts all three units again. Sign in, then
    delete `/mnt/pocket-id/data-3`.

## Portfolio

The backup does not stop the site. Its snapshot has a copy of the database,
`backup.db`, in place of `portfolio.db`; in a snapshot without `backup.db`,
`portfolio.db` is the copy. To restore over the live path:

1. Stop the site and its backup:

    ```sh
    ssh -t vida.svr.jeiang.dev sudo systemctl stop restic-backups-portfolio.timer portfolio
    ```

2. Move the live directory away. A write-ahead log left beside a restored
    database corrupts it:

    ```sh
    ssh -t vida.svr.jeiang.dev sudo mv /var/lib/portfolio /var/lib/portfolio-old
    ```

3. Restore the snapshot and name its copy `portfolio.db`:

    ```sh
    ssh -t vida.svr.jeiang.dev "sudo restic-portfolio restore <snapshot-id> --target / && sudo mv /var/lib/portfolio/backup.db /var/lib/portfolio/portfolio.db"
    ```

4. Start both again. Once the site shows its posts, delete
    `/var/lib/portfolio-old`:

    ```sh
    ssh -t vida.svr.jeiang.dev sudo systemctl start portfolio restic-backups-portfolio.timer
    ```

## Minecraft worlds

Minecraft on artemis selects its world with `level-name` in
`modules/gaming/minecraft.nix`. To start a fresh world, set a new, unused
`level-name` and the requested `level-seed`, then deploy artemis. Changing
only the seed does not regenerate an existing world.

The current world is `world-amplified`. The earlier ones,
`world-7728672820586227199` and `world/`, remain untouched under
`/srv/minecraft/mc/`. All are persisted and included in artemis's `/persist`
backup. Each world has its own player inventories and progress.

To return to an earlier world, restore its `level-name` in the configuration,
remove Terralith and Lithostitched, which it was made without, and deploy. A
generation rollback also restores that generation's world selection; it does not
undo changes made inside any world.

## artemis

artemis has one repository,
`s3:https://s3.eu-central-1.s4.mega.io/artemis-restic-backups/persist`, its
own bucket with an application key scoped to it, and its own
`restic/password` and `restic/s4-env` in
`modules/backups/secrets.artemis.yaml`. The wrapper is `restic-persist`.

Every path in a snapshot carries the `/persist/.backup-snapshot` prefix of
the btrfs snapshot it was read from, so a restore never writes straight back
over the live path. Restore, then copy:

```sh
ssh artemis.jeiang.vpn sudo restic-persist snapshots
```

```sh
ssh artemis.jeiang.vpn sudo restic-persist restore <snapshot-id> --target /tmp/restore-persist --include '/persist/.backup-snapshot/data/home/aidanp/.gnupg'
```

Check the copy, then put it back with `rsync -a` (`--delete` only when the
live directory must end up identical, and never with `/` as the target):

```sh
ssh artemis.jeiang.vpn sudo rsync -a /tmp/restore-persist/persist/.backup-snapshot/data/home/aidanp/.gnupg/ /home/aidanp/.gnupg/
```

```sh
ssh artemis.jeiang.vpn sudo rm -rf /tmp/restore-persist
```

`/persist/data/home/aidanp/...` and the path under `/home/aidanp` are the
same files: impermanence bind-mounts one onto the other. Writing to either
is the same write.

Minecraft restores from
`/tmp/restore-persist/persist/.backup-snapshot/srv/minecraft/mc/`. Stop it
before copying, preserve its entire state directory, and restore ownership as
`minecraft:minecraft`. Older London snapshots, Factorio's included, remain in
the `ricklent/minecraft` and `ricklent/factorio` Legion repositories.

Rebuilding artemis from nothing reads the repository with an admin key,
not with anything on the host. Restore `/persist/etc/ssh` first anyway: the
rebuilt host then decrypts every existing shard with its old key, instead of
needing new recipients in `.sops.yaml`.

## Second copies on artemis

After each successful backup, `restic-copy-<service>` copies the newest
snapshot to a rest-server on artemis, which stores it on the Mumei drive as
`/mnt/Mumei/Backup/<host>/<service>`. A copy has the password of its source
repository and keeps every snapshot it is sent: nothing prunes it, and the
server is append-only, so no machine can delete or overwrite a copy. artemis
has no Legion password, so it cannot read the Legion copies.

Use a copy when S4 is not available. Give the wrapper the copy as its
repository, on the host that owns the backup:

```sh
ssh -t <node>.svr.jeiang.dev sudo restic-<service> -r rest:http://100.89.148.91:8000/<node>/<service> snapshots
```

```sh
ssh -t artemis.jeiang.vpn sudo restic-persist -r rest:http://127.0.0.1:8000/artemis/persist snapshots
```

The server starts only while the drive is mounted, and the copy units fail
while it is not. After the drive is attached again:

```sh
ssh -t artemis.jeiang.vpn sudo systemctl restart mnt-Mumei.mount restic-rest-server.socket
```

## GitHub repositories

`github-mirror.service` on artemis mirrors every repository the operator owns
on GitHub, forks included, to `/mnt/Mumei/GitHub/<owner>/<name>.git` each
night. A mirror has every branch, tag, and pull request head, and drops a
branch the night after GitHub does. Beside it, `<name>.issues.jsonl` holds
the repository's issues and pull requests and `<name>.comments.jsonl` the
comments on both, one JSON object per line as the GitHub API returns them.
Releases, wikis, and review comments on code are not copied. A repository
deleted or renamed on GitHub keeps its last mirror. The unit fails while the
drive is not attached.

The mirrors belong to the `github-mirror` user. To get a repository back
without GitHub, stream it as a bundle and clone that:

```sh
ssh artemis.jeiang.vpn sudo -u github-mirror git --git-dir /mnt/Mumei/GitHub/jeiang/<name>.git bundle create - --all > <name>.bundle
```

```sh
git clone <name>.bundle <name>
```

## zakkart

zakkart has no restic backup: iCloud holds what it needs, so nothing here
restores it. Only pi's digests have a copy, `~/Documents/pi-history` on
artemis; it belongs in `~/.pi/agent/history`.

## Retention

Each `restic-backups-<service>` run, on its job's own schedule, only backs
up; it keeps every snapshot. A separate weekly
`restic-maintenance-<service>` timer runs
`restic forget --prune --keep-daily 7 --keep-weekly 4 --keep-monthly 6`
followed by `restic check --read-data-subset=N/52`, where N comes from the
ISO week so every pack is read about once a year, both defined in
`modules/backups/default.nix`. Snapshots outside that policy are gone
once a maintenance run has pruned them. The same run then checks the copy on
artemis with the same subset, and fails while the drive is not attached.

garret's backup set is an online copy of its database, and restoring it over
the live index takes more than the steps above; see
[`garret.md`](garret.md#restoring-the-index).
