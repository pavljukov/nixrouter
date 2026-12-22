# DNS и DHCP: dnsmasq.
#   DNS: кеширующий сервер для LAN и WireGuard, зона .lan с именами клиентов.
#   DHCP: адреса в LAN, постоянные адреса по MAC (router.nix → staticLeases).
# IPv6 клиенты получают через RA от systemd-networkd (network.nix).
#
# Итоговый файл: systemctl cat dnsmasq | grep conf-file → cat <путь>
# Аренды:        cat /var/lib/dnsmasq/dnsmasq.leases
# Проверка:      dig @192.168.50.1 nixrouter.lan
{ lib, config, ... }:
let
  r = import ../router.nix;
  host = config.networking.hostName;
in
{
  services.dnsmasq = {
    enable = true;
    resolveLocalQueries = true; # сам роутер тоже ходит в DNS через dnsmasq

    settings = {
      # Где слушать. bind-dynamic: интерфейсы могут появиться позже (wg0).
      interface = [
        "lo"
        r.lan
        r.wg.interface
      ];
      bind-dynamic = true;

      # Вышестоящие DNS — только из router.nix, resolv.conf не читаем.
      no-resolv = true;
      resolv-file = lib.mkForce [ ];
      server = r.dnsUpstream;

      domain-needed = true; # имена без точки наружу не отправлять
      bogus-priv = true; # обратные запросы по частным сетям наружу не отправлять
      stop-dns-rebind = true; # публичные имена не могут указывать в частные сети
      rebind-localhost-ok = true;
      cache-size = 10000;

      # Локальная зона: клиенты DHCP доступны как <имя>.lan.
      domain = r.domain;
      local = [ "/${r.domain}/" ];
      expand-hosts = true;
      no-hosts = true;
      host-record = [ "${host},${host}.${r.domain},${r.lanAddress},${r.lanUlaAddress}" ];

      # DHCP
      dhcp-range = [ "${r.lan},${r.dhcpStart},${r.dhcpEnd},${r.leaseTime}" ];
      dhcp-option = [
        "option:router,${r.lanAddress}"
        "option:dns-server,${r.lanAddress}"
        "option:domain-search,${r.domain}"
      ];
      dhcp-host = map (
        l:
        lib.concatStringsSep "," (
          [
            l.mac
            l.ip
          ]
          ++ lib.optional (l ? name) l.name
        )
      ) r.staticLeases;
      dhcp-authoritative = true; # единственный DHCP в сети — отвечать сразу
      dhcp-rapid-commit = true;
    };
  };
}
