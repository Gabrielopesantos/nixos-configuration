# Declarative disk layout for casper.
#
# Applied at install time, NOT on every rebuild - see docs/setup.md.
#
# disko generates the `fileSystems.*` entries, so they must NOT also be set in
# hardware-configuration.nix.
#
# Single NVMe, GPT: 1G EFI System Partition + ext4 root. No swap partition
# (see profiles/swap.nix).
{
  disko.devices.disk.main = {
    type = "disk";
    # by-id: /dev/nvmeXn1 numbering is not stable, and casper has a second NVMe
    # that this layout must never touch.
    device = "/dev/disk/by-id/nvme-WD_BLACK_SN850X_1000GB_2448BW4A2006";
    content = {
      type = "gpt";
      partitions = {
        ESP = {
          type = "EF00";
          size = "1G";
          content = {
            type = "filesystem";
            format = "vfat";
            mountpoint = "/boot";
            mountOptions = [ "umask=0077" ];
          };
        };
        root = {
          size = "100%";
          content = {
            type = "filesystem";
            format = "ext4";
            mountpoint = "/";
          };
        };
      };
    };
  };
}
