# cornn flaek

[![Nix](https://img.shields.io/badge/built_with-nix-blueviolet?style=for-the-badge&logo=nixos)](https://nixos.org)

![cornn flaek](assets/cornn-flaek.jpg "Cornn Flaek")

Personal Nix flake for `artemis` (headless NixOS home server: media and
Minecraft, with Factorio retained but disabled; graphical sessions are not
enabled by default),
`zakkart` (nix-darwin MacBook), and the Legion servers (`alda`, `vida`,
`zantark`, `peria` on Hetzner Cloud; `ricklent` on Linode).

![Network topology](docs/topology/network.svg "Network topology")

The networks connecting every host.

![Host topology](docs/topology/main.svg "Host topology")

The hosts, their services, and the connections between them.

- [`AGENTS.md`](AGENTS.md): workflow, layout, and the rules for changes.
- [`docs/runbooks/`](docs/runbooks/): deploy, garret, host rebuild, Legion
  service moves, NetBird, restore, secrets, wallpaper, and zakkart bootstrap
  procedures.
- [`ACKNOWLEDGEMENTS.md`](ACKNOWLEDGEMENTS.md): project name and source
  credits.
