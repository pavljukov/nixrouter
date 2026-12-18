# BIRD 2 skeleton: device + kernel protocols with an empty policy. Sessions
# (BGP, OSPF, ...) go to router.bird.extraConfig; open their ports with
# router.firewall.extraInputRules, e.g.
#   iifname "wg0" ip saddr 10.100.0.2 tcp dport 179 accept
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.router.bird;
in
{
  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.routerId != null;
        message = "router.bird.routerId must be set when BIRD is enabled.";
      }
    ];

    services.bird = {
      enable = true;
      package = pkgs.bird2;
      config = ''
        router id ${toString cfg.routerId};
        log syslog all;

        protocol device { scan time 10; }
        protocol direct { ipv4; ipv6; }

        # Nothing is exported to the kernel until a filter says so.
        protocol kernel kernel4 {
          ipv4 { import none; export none; };
          merge paths on;
        }
        protocol kernel kernel6 {
          ipv6 { import none; export none; };
          merge paths on;
        }

        ${cfg.extraConfig}
      '';
    };
  };
}
