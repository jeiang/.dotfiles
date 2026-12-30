# AGENTS.md

`cornn-flaek` is a flake-parts + import-tree flake for every host. `main`
is what every host runs.

Hosts: NixOS `artemis` (home server, impermanent root) and the Legion
servers `alda`, `vida`, `zantark`, `peria` (Hetzner Cloud) and `ricklent`
(Linode); nix-darwin `zakkart` (the operator's Mac). A Legion service runs
on its `legion.services.<name>.node`.

## Workflow

- Never commit to `main`; use a branch and a pull request. Commits must be
  signed. Merge with a merge commit and auto-merge on, then wait for the
  merge: pi's `github` tool (`pr_merge` with `auto: true`, then `pr_watch`),
  or `gh pr merge --auto --merge` and
  `gh pr checks <n> --watch --fail-fast --interval 30` (no `--required`) in
  the background.
- Conventional Commits.
- Tools come from the devshell: pi's `run` is already inside it; elsewhere
  `.envrc` or `nix develop -c <cmd>`. A new worktree needs the gitignored
  `.pre-commit-config.yaml` symlink from the main checkout before the first
  commit; pi's `worktree` tool copies it.
- Validate with `just fmt` and `just check`. On the Mac that covers zakkart
  only: compare a NixOS host with pi's `nix` `drv_diff`, and CI builds it.
  Everything evaluates in pure mode: never add `--impure`.
- Nix questions go through pi's `nix` tool: `eval`, option defaults, `drv_diff`,
  `dry_run`, `build`, and `log`.
- `just prepush` pushes the changed host systems to garret (the Nix cache)
  so CI does not compile large builds such as the artemis kernel. Run it
  before opening a pull request and after a flake input bump. It needs
  artemis reachable at `artemis.jeiang.vpn` over NetBird.
- Inputs are tack pins in `.tack/pins.toml`: `just pins-look` lists drift,
  `just pins` writes `.tack/pins.lock.json`, and `just pins-verify` checks that
  each `jeiang:` pin's commit is signed by you or by GitHub. The nightly
  `.github/workflows/pins.yml` runs all three and auto-merges two pull
  requests: `heavy`, and every other pin with the action pins, which pinact
  moves once a release is a week old.
  Groups: `heavy` (`nixpkgs`, `nix-darwin`, whose release branches must match)
  rebuilds every host; by hand it is `just pins-heavy`, then `just prepush`.
  `kernel` (`nix-cachyos-kernel`) moves only by hand, with `just pins-kernel`,
  then `just prepush`, because artemis compiles it. The nightly run fails while
  `main`'s nixpkgs or kernel pin is over 14 days old.
  `jeiang` (own repos) sets their signers; `homebrew` holds the darwin taps.
  `tack update <group>` cannot move a frozen member, so never freeze a heavy
  or kernel pin. A pin that cannot move yet is frozen at its revision:
  `tack freeze <pin>` and `tack unfreeze <pin>`.
  `tack` comes from the devshell.
- netbird is pinned ahead of nixpkgs in `modules/netbird/package.nix`: move it
  with `just bump-netbird <version>` on zakkart.
- Long builds run on artemis:
  `nix build --eval-store auto --store ssh-ng://artemis.jeiang.vpn <installable>`,
  then `garret push` on artemis.
- A command that runs more than once becomes a `justfile` recipe.

## Layout

- `modules/<domain>/`: related features grouped by domain, not by host:
  `flake/` (flake-parts plumbing), `base/` (every host), `netbird/`,
  `edge/`, `observability/`, `services/`, `backups/`, `desktop/`,
  `gaming/`, `media/`, `shell/`, `agents/`, `darwin/`. A feature is
  `<domain>/<feature>.nix` or `<domain>/<feature>/`, holding every class it
  applies to and its package (`package.nix`). It contributes to aspects,
  never to a host it does not own:
  - every host: `shared.modules.base`, `nixos.modules.base`,
    `darwin.modules.base`;
  - artemis and zakkart share `shared.modules.workstation`; artemis
    imports `nixos.modules.workstation`, and zakkart imports
    `darwin.modules.workstation`;
  - artemis: `gaming`, `media`, and `impermanence`. No graphical session
    starts, but the `gaming` aspect installs its client packages beside
    Minecraft; `gaming.pauseUnits` fires only when gamemode runs;
    `nixos.modules.artemis` owns artemis's hardware, boot, networking,
    services, persistence backup, GitHub mirror, and pairings;
  - Legion: `nixos.modules.legion` and `nixos.modules.<service>`.
- A registration option (`persistence.*`, `backups.persist.*`,
  `gaming.pauseUnits`, `monitoredUnits`) is declared in
  `nixos.modules.base`, so any aspect sets it; the aspect that implements it
  reads it.
- `modules/hosts/<host>/`: one host, assembled from modules, with its
  hardware, disko, and secrets. Legion nodes share `modules/hosts/legion/`,
  which also owns the Legion inventory, `legion.services`, Hetzner, and the
  Legion kernel.
- A Legion service sets `legion.services.<name>` in its feature file (node,
  ports, public ports, Volume, backup set, hostnames);
  `modules/hosts/legion/` derives imports, firewall, monitoring, and
  backups from it.
- A custom package or wrapped program lives beside its feature.
  Linux-only packages go in `perSystem.linuxPackages`, darwin-only ones in
  `perSystem.darwinPackages`.
- A secret shard is `secrets.yaml` beside its consumer, or
  `secrets.<consumer>.yaml` for a second one in the same directory.
- `dns/dnsconfig.js`: public DNS. `docs/runbooks/`: procedures.
  `docs/topology/`: generated diagrams.

## Access

- Legion: `<name>.svr.jeiang.dev`. artemis: `artemis.jeiang.vpn`.
- `sudo` needs no password inside an SSH session.
- Metrics, logs, and history: `just lookout '<question>'` from zakkart;
  `just lookout` lists the questions.

## Rules

### Operator boundary

- Never run `sudo` or reboot a host unless the user permits it for the
  current task. Otherwise give the exact command in fish syntax; wrap POSIX
  one-liners run over SSH in `bash -c '...'`.
- Deploy, `clean-deploy`, `install`, `disko-format`, `just netbird-apply`,
  and any sops change need explicit approval for that action and target.
  A request to change the NixOS configuration approves deploying the hosts
  it changes immediately after the pull request is merged and CI has pushed
  to garret; deploy them rather than waiting for auto-upgrade, which is for
  automatic updates. `--boot`, a migration, or a reboot needs its own
  approval. Read `docs/runbooks/deploy.md` first. artemis's auto-upgrade
  refuses any generation that changes the kernel, initrd, or persistence
  entries, and fails hourly saying to deploy with `--boot` and reboot; apply
  it with `just deploy artemis --skip-checks --remote-build --boot`, then
  reboot artemis. Both `--boot` and the reboot need their own approval.
- Never print, decrypt, move, or re-key secrets unless the task asks.
- Never change disk layouts, host networking, deploy targets, module
  boundaries, or host names as incidental cleanup. Never destroy or format
  a disk unless the user names the host.
- A merge to `main` reaches every NixOS host as root. Never weaken branch
  protection, the auto-upgrade checks, the `systems` environment, or garret
  signing.
- Flag a change that would break a rollback to the previous generation.

### Code

- Comment only a workaround (what is broken and why), one line of context
  the code cannot express, or a one- or two-line purpose note on an obscure
  script. Never write history, measurements, or rejected alternatives.
- Define a shared literal (port, secret name, hostname) once, as a
  `flake.lib` name owned by its module. Address a Legion service through
  `self.lib.serviceAddress`, `serviceMeshAddress`, or `legionAddress`; never
  type a node name.
- Add a typed option only for a value reused across modules or hosts, tuned
  per host, or marking a module boundary.
- Prefer the nixpkgs module for a service.
- A wrapped program keeps its configuration beside the package, and
  consumers use the flake's package, not `pkgs.<name>`.
- Formatting and linting is treefmt (alejandra, deadnix, stylua, shfmt,
  shellcheck, actionlint, zizmor) plus statix. Lua uses tabs.
- A module adds the units it owns to `monitoredUnits`.
- Re-run `just topology` when hosts, networks, or services change.

### State, secrets, backups

- A change to artemis `persistence.*` needs `just migrate-persist` and a
  `--boot` deploy (`docs/runbooks/deploy.md`). Every backup path must be a
  persistence path and must not be or contain a nested subvolume.
- Never edit `.sops.yaml`; follow `docs/runbooks/secrets.md`. A rotated
  secret reaches a process only through its `restartUnits`.
- A Legion host that owns no backup job is not a recipient of the backups
  shard.
- The copies on artemis are append-only and never pruned: no unit runs
  `forget` or `prune` against one, and `appendOnly` stays on.

### Legion

- Each stateful service has exactly one node. State that must survive a
  server loss uses a Hetzner Volume with `mountGuard`, mounted by an ext4
  label equal to its service key (at most 16 bytes) that is formatted
  before the deploy. Other state stays on the root disk with a `backupSet`.
  ricklent has no Volumes. Moving a stateful service is a state migration.
- Address a Hetzner server disk as `self.lib.hetznerServerDisk`, never
  `/dev/sdX`.
- A new connection between Legion machines over the mesh needs a
  `netbird.meshFlows` entry in the feature that owns the port. A port
  another Hetzner node reaches over the private network needs a `ports`
  entry.
- A unit that needs another host as it starts waits for it with
  `self.lib.waitForPort`, and one that listens on its host's NetBird address
  with `self.lib.waitForAddress`: a unit that fails during a switch rolls the
  host back.
- A feature registers its own monitoring: `lookout.checks` for public
  addresses, `lookout.metrics` for its endpoint with rules and graphs, and
  `monitoring.probes`, both built from `self.lib.monitoringTargets`.
  lookout tells Discord about a problem older than 5 minutes. A public site
  is an `edge.sites` entry set through `nixos.modules.edge` in the feature.
- A public opening is `publicPorts` or `publicPortRanges`, plus a rule in
  the Hetzner `legion` Cloud Firewall (`just hcloud-apply` after
  `just hcloud-drift`) or ricklent's Linode firewall (`just linode-drift`),
  which the operator changes by hand. Tell the operator.
- The nodes run the kernel in `modules/hosts/legion/kernel/`, which has
  everything built in and nothing to load later: a feature that needs a kernel
  option adds it to `legion.config` with its purpose. What `hardening.nix`
  blacklists stays off in it, because a blacklist cannot stop built-in code.
  When the series in `package.nix` changes, compare the section Safety with
  nixpkgs' `configfile` for that series.
- Each Hetzner node's drop of NetBird traffic to `172.16.0.0/12` stays in a
  prerouting chain; NetBird's accepts preempt forward and input chains.
- NetBird management is declarative: `just netbird-apply` deletes
  undeclared objects. Run `just netbird-plan` first. Keep the addresses in
  `modules/netbird/peers.nix` when re-enrolling a peer.
- Every CrowdSec credential is an entry in the `crowdsec.bouncers`
  registry; firewall bouncers are named `<node>-firewall`.
- `monitoring.probes` target private backend addresses, never public URLs.
- `cache.jeiang.dev` and `cache-push.jeiang.dev` stay DNS-only in
  Cloudflare.
- A new repository or workflow that pushes to garret needs its entry in
  `job_workflow_refs` (`modules/services/garret/default.nix`).
- garret's units must not start without the index: an empty index makes
  the Pusher delete every bucket object older than 24 hours.
- The portfolio runs unreviewed upstream code: its `IPAddressAllow` stays
  limited to the edge.
- `dns/dnsconfig.js` is applied with full purge on merge. Legion service
  records come from `publicHostnames` through `just dns-nodes`.
- Pocket ID settings are declared in Nix; an undeclared setting takes
  Pocket ID's default.
- Pocket ID groups and OIDC clients are declarative (`pocketId.*`, beside
  the service that uses each): `just pocket-id-apply` deletes undeclared
  ones. Run `just pocket-id-plan` first. A client's `allowedUserGroups` is
  who may sign in to it.

### artemis

- qBittorrent: the Web UI skips its password for loopback, which is where
  the NetBird proxy connects from, so that proxy's `artemis_services` ACL is
  the only boundary. No subnet is whitelisted, and peers connect on
  artemis's own connection, never through a Legion node. The ISP's CGNAT
  makes IPv4 inbound impossible; peers arrive over IPv6.
- Minecraft enters only through ricklent's stream proxy, never a home
  firewall opening. Its whitelist is declared in Nix.

### zakkart and agent tooling

- Determinate Nix owns Nix: on zakkart `nix.enable = false`, and settings
  go in `determinateNix.customSettings` with `extra-*` keys.
- zakkart applications come from nixpkgs; a Homebrew cask only when no
  working darwin package exists or the app must manage itself.
- Shared agent skills change by bumping the `agent-skills` input. Entry
  names come from its `lib.entries`, never from the built package.
- The `llm-agents` input's `nixpkgs` must not follow ours.
- pi's extensions, instructions, agents, own skills, and prompt templates
  change by bumping the `pi-extensions` input, which also pins pi-web-access. Every
  extension is linked into
  `~/.pi/agent/extensions/<name>`, the path the pi agents load. A skill in pi-extensions replaces the shared skill of
  the same name. pi rewrites `settings.json`, so hjem copies it.

## CI

- `all-checks` is the only required status.
- Only a `main` run pushes to garret; it then sets each host's
  `system/<host>` commit status, which auto-upgrade reads. It also signs each
  Legion system as `signature/<host>`, which spares the server evaluating it.
  artemis accepts no signature.
- `dns.yml` previews DNS changes on a pull request and applies them on
  merge. `hcloud.yml` and `linode.yml` are advisory.
