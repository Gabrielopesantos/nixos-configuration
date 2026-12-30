{
  description = "NixOS configuration";

  inputs = {
    # Stable channel - the default for all hosts.
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.11";

    # Per-device tuning modules (CPU/SSD/GPU profiles).
    hardware.url = "github:NixOS/nixos-hardware";

    # Declarative disk partitioning (used at install time).
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Secrets management (sops + age, host-key backed).
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    website = {
      url = "github:gabrielopesantos/gabrielopesantos.github.io/nix-main";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # NOTE: home-manager is intentionally not an input here.
    # The user environment for 'gabriel' lives in a separate repo and is
    # applied standalone with `home-manager switch`.
  };

  outputs =
    { nixpkgs, ... }@inputs:
    let
      # Systems we build the formatter and dev shell for. Includes aarch64 for
      # future ARM cloud hosts.
      systems = [
        "aarch64-linux"
        "x86_64-linux"
      ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
    in
    {
      # `nix fmt` - matches the nixfmt RFC style used to edit this repo.
      formatter = forAllSystems (system: nixpkgs.legacyPackages.${system}.nixfmt);

      # `nix develop`: formatting and secrets tools for this repo.
      devShells = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          default = pkgs.mkShell {
            packages = with pkgs; [
              nixfmt # `nix fmt`
              sops # edit secrets/*.yaml
              gnupg # YubiKey GPG backing for sops (personal recipient)
              age # age key management
              ssh-to-age # derive an age key from an ssh host key
              git
            ];
          };
        }
      );

      # Reusable NixOS modules (stuff you might upstream).
      nixosModules = import ./modules/nixos;

      # NixOS hosts. Build/switch with:
      #   sudo nixos-rebuild switch --flake .#casper
      nixosConfigurations = {
        casper = nixpkgs.lib.nixosSystem {
          specialArgs = { inherit inputs; };
          modules = [ ./hosts/casper ];
        };

        atlas = nixpkgs.lib.nixosSystem {
          specialArgs = { inherit inputs; };
          modules = [ ./hosts/atlas ];
        };
      };
    };
}
