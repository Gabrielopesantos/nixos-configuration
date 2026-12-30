# NixOS configuration

Flake-based NixOS config.

- `casper` - desktop workstation.
- `atlas` - Hetzner VPS, see [`docs/atlas.md`](docs/atlas.md).

A host imports `hardware-configuration.nix` + `disko.nix` plus whichever profiles
apply. A desktop imports `desktop.nix` + `nvidia.nix`; a server imports `server.nix`.

The home-manager config for `gabriel` lives in a **separate repo** and is applied
standalone (`home-manager switch`); it is not wired into this flake.

## Inputs of note

- `nixpkgs` stable `nixos-26.11`. A release stops getting updates about seven
  months after it ships, and `nix flake update` does not move to the next one.
- `hardware` (nixos-hardware) - casper pulls `common-cpu-amd` + `common-pc-ssd`.
- `disko` - declarative partitioning, used at install.
- `sops-nix` - secrets, host-SSH-key backed (see [`docs/setup.md`](docs/setup.md)).

## Commands

```sh
sudo nixos-rebuild switch --flake .#casper   # apply changes
nix flake update                             # bump all inputs
nix flake check                              # evaluate everything
nix fmt                                      # format (nixfmt)
```

## License

MIT
