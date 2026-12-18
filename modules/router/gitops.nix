# Pull-based GitOps: the router periodically switches to the configuration
# committed to the default branch (respecting flake.lock). Never reboots on
# its own; kernel/initrd changes take effect on the next manual reboot.
{ config, lib, ... }:
let
  cfg = config.router.gitops;
in
{
  config = lib.mkIf cfg.enable {
    system.autoUpgrade = {
      enable = true;
      flake = cfg.flake;
      operation = "switch";
      dates = cfg.dates;
      randomizedDelaySec = "15min";
      allowReboot = false;
      persistent = true;
    };
  };
}
