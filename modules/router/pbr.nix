# Policy-Based Routing — маршрутизация не только по адресу назначения, но и
# по источнику, метке пакета и т.д. (например: часть LAN — через VPN).
#
# Из чего состоит:
#   router.pbr.tables    — именованные таблицы маршрутизации (здесь);
#   router.pbr.rules     — правила `ip rule` (networkd.nix, на WAN-линке);
#   router.pbr.markRules — правила nftables, ставящие fwmark (nftables.nix,
#                          таблица mangle);
#   маршруты в таблицу добавляются на том линке, который её обслуживает,
#   например на wg0: routes = [ { Destination = "0.0.0.0/0"; Table = "vpn"; } ].
#
# Диагностика: ip rule; ip route show table vpn
{ config, lib, ... }:
let
  cfg = config.router.pbr;
in
{
  # Имена таблиц появятся в networkd и в `ip route show table <имя>`
  systemd.network.config.routeTables = cfg.tables;

  assertions = [
    {
      # 253 default, 254 main, 255 local — системные таблицы ядра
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
