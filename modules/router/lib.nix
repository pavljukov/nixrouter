# Values derived from router.* options, shared between modules.
{ lib, cfg }:
let
  ula = cfg.lan.ipv6.ulaPrefix;
in
rec {
  lanPrefixLength = lib.toInt (lib.last (lib.splitString "/" cfg.lan.ipv4.subnet));
  lanIPv4Cidr = "${cfg.lan.ipv4.address}/${toString lanPrefixLength}";

  lanIPv6 = if ula == null then null else lib.removeSuffix "/64" ula + "1";
  lanIPv6Cidr = if ula == null then null else "${lanIPv6}/64";

  wgInterface = "wg0";
  # Interfaces whose clients are trusted to use the router and the uplink.
  internalInterfaces = [ cfg.lan.interface ] ++ lib.optional cfg.wireguard.enable wgInterface;
}
