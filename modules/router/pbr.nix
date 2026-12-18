# Policy-based routing: named tables + rules live in networkd (see
# networkd.nix, attached to the WAN link), fwmark rules in nftables
# (nftables.nix, `mangle` table). Routes into a table are added on the link
# that serves it, e.g. a WireGuard netdev with `routes = [{ Table = "vpn"; ... }]`.
{ config, lib, ... }:
let
  cfg = config.router.pbr;
in
{
  systemd.network.config.routeTables = cfg.tables;

  assertions = [
    {
      assertion = lib.all (
        id:
        !lib.elem id [
          253
          254
          255
        ]
      ) (lib.attrValues cfg.tables);
      message = "router.pbr.tables: ids 253-255 are reserved (default/main/local).";
    }
  ];
}
