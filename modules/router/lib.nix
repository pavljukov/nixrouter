# Вспомогательные значения, вычисляемые из опций router.* и нужные сразу
# нескольким модулям. Подключается так:
#   rl = import ./lib.nix { inherit lib cfg; };
{ lib, cfg }:
let
  ula = cfg.lan.ipv6.ulaPrefix;
in
rec {
  # "192.168.50.0/24" -> 24
  lanPrefixLength = lib.toInt (lib.last (lib.splitString "/" cfg.lan.ipv4.subnet));
  # "192.168.50.1/24" — адрес роутера с маской для networkd
  lanIPv4Cidr = "${cfg.lan.ipv4.address}/${toString lanPrefixLength}";

  # "fde3:c957:c95:1::/64" -> "fde3:c957:c95:1::1" (адрес роутера в ULA)
  lanIPv6 = if ula == null then null else lib.removeSuffix "/64" ula + "1";
  lanIPv6Cidr = if ula == null then null else "${lanIPv6}/64";

  wgInterface = "wg0";

  # «Внутренние» интерфейсы: их клиентам доверяем — они получают DNS/DHCP/SSH
  # роутера, выход в интернет и доступ друг к другу. WAN сюда не входит никогда.
  internalInterfaces = [ cfg.lan.interface ] ++ lib.optional cfg.wireguard.enable wgInterface;
}
