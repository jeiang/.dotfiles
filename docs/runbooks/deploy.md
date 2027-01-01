# Runbook: deploying

How systems reach the hosts, and what a deploy must do. The
guardrails in [`AGENTS.md`](../../AGENTS.md) still apply: a deploy needs the
user's approval for that action and target, and a change request approves
deploying the hosts it changes immediately after merge and CI.

## Deploying

- Deploy only after the pull request is merged and CI has published the
  system to garret.
- A change the user asked for is deployed now to every NixOS host it
  changes, with the commands below. Auto-upgrade is for automatic updates
  such as the nightly pin pulls.
- Every NixOS host also upgrades itself (`modules/base/auto-upgrade.nix`) as
  a fallback for changes nobody deployed by hand. A `main`
  run reports each host's system as the commit status `system/<host>` once
  garret holds it. `auto-upgrade.service` runs hourly, ten minutes apart
  per host. It evaluates the reported commit without builds, and stops if
  the result is another system. A Legion server skips that when the commit
  status `signature/<host>` holds CI's signature over the host, the commit
  and the system; when the signature is missing or wrong, it logs a warning
  and evaluates. The host then substitutes the complete system before
  changing the boot profile. A cache miss leaves the running system and boot
  profile alone. It arms a timer that switches back after 10 minutes, and
  disarms it only when sshd is active and NetBird reports its management
  server connected within 2 minutes. A system that was rolled back is not
  tried again. A backup that comes due during a run starts after it, so a
  run is stopped after an hour. It never reboots a host, so a new kernel
  waits for the operator. On artemis it fails instead of switching when the
  kernel, the initrd or a persistence entry differs from the booted system,
  and its timer stops when gamemode
  runs. lookout reports an updater failure to Discord. `just status`
  compares each host with `main` and names the ones that wait for a reboot.
  `just reboot-legion` reboots those Legion nodes one at a time and stops at
  the first that does not come back healthy. A node whose new kernel does not
  start stays down until the operator picks the previous entry in GRUB's menu
  on the provider's web console.
- The upgrade cannot do these, so deploy them by hand: artemis with `--boot`,
  a host whose upgrade failed, and zakkart. The next run puts a host that
  runs anything else back on `main`; stop `auto-upgrade.timer` on the host
  to keep a test deploy.
- zakkart activates itself: `just nh darwin switch`. Give the operator that
  command, not `darwin-rebuild`.
- For Legion, use `just deploy <host> --skip-checks` from the Mac.
  This only copies the realized deploy profile, which CI publishes with the
  system. If that profile is missing, `just prepush <host>` builds it on
  artemis and publishes it to garret; retry the deploy when it is available.
  The fleet form is `just deploy-legion`; it passes `--skip-checks` itself.
  Check each node after deployment.
- For artemis, `just deploy artemis --skip-checks --remote-build` keeps
  realization on artemis. Pass `--boot` when required below.
- An artemis auto-upgrade that finds a new kernel, initrd, or persistence
  entry refuses the generation and fails hourly. Deploy it with
  `just deploy-boot` (`just deploy artemis --skip-checks --remote-build --boot`),
  then reboot artemis; both that deploy and the reboot need the operator's
  approval.
- deploy-rs magic rollback protects only a live switch. On artemis,
  removing a service that owns an impermanence bind mount cannot switch
  live: deploy with `--boot`, then reboot. Kernel and initrd changes also
  need `--boot` and a reboot.
- artemis boots a new generation with 2 tries. `boot-health.service`
  blesses it once sshd is active and NetBird reports its management server
  connected, within 5 minutes; otherwise the host reboots, and the second
  failure falls back to the previous generation. After a reboot, confirm
  `readlink /run/current-system` is the deployed closure. A redeploy of the
  same closure reuses the spent entry: to retry it, the operator renames
  `/boot/loader/entries/nixos-<hash>+0-2.conf` to `nixos-<hash>+2.conf`.

## artemis persistence

- The root subvolume is rolled back to empty on every boot. Only
  `persistence.*` paths survive, and impermanence never copies existing
  data into `/persist`.
- Before deploying any change to `persistence.*` (an added entry, or an
  entry moved between system, data, and cache), run
  `just migrate-persist <checkout>` on artemis as root from a checkout of
  the new revision, then deploy with `--boot` and reboot. After the reboot
  the old data is only in `old_roots`.
- `just persist-orphans` lists what is left in `/persist` that nothing declares.
- Persisting a path does not back it up. A backup set is an explicit
  allowlist, and every path in it must also be a `persistence.*` path: each
  module adds its own paths, excludes and snapshot-stop units to
  `backups.persist` next to its persistence entries. artemis backs them up
  from a read-only btrfs snapshot of `/persist`, so the paths in its snapshots
  carry a `/persist/.backup-snapshot` prefix. A btrfs snapshot is not
  recursive: a backup path that is, or contains, a nested subvolume would
  back up as an empty directory.
