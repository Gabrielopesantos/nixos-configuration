# Secrets via sops-nix. Recipients live in ../.sops.yaml; see docs/setup.md for
# how to edit the store and add a machine.
{ inputs, ... }:
{
  imports = [ inputs.sops-nix.nixosModules.sops ];

  # Decrypt on-host using the machine's SSH host key as an age identity.
  sops.age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];

  sops.defaultSopsFile = ../secrets/secrets.yaml;

  # Reusable auth key from the Tailscale admin console, for unattended
  # enrollment of new machines (picked up automatically by
  # profiles/tailscale.nix).
  sops.secrets.tailscale-auth-key = { };

  # Login password for gabriel (yescrypt hash from `mkpasswd -m yescrypt`),
  # consumed by hashedPasswordFile in common.nix.
  sops.secrets.gabriel-password = {
    neededForUsers = true; # decrypted early enough to set a login password
  };
}
