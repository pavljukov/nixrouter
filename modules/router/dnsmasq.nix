# dnsmasq: кеширующий DNS-резолвер для роутера и LAN, DHCPv4-сервер со
# статическими резервациями и локальная зона router.lan.domain (.lan).
#
# Итоговый конфиг: systemctl cat dnsmasq (путь к dnsmasq.conf в ExecStart)
# Аренды DHCP:     /var/lib/dnsmasq/dnsmasq.leases
# Логи:            journalctl -u dnsmasq
{
  config,
  lib,
  ...
}:
let
  cfg = config.router;
  rl = import ./lib.nix { inherit lib cfg; };
  host = config.networking.hostName;
  prefixLen = rl.lanPrefixLength;
  # Длина префикса -> маска для dhcp-range: 24 -> "255.255.255.0"
  netmask =
    let
      bits = lib.genList (i: if i < prefixLen then 1 else 0) 32;
      octet = n: lib.foldl (acc: b: acc * 2 + b) 0 (lib.sublist (n * 8) 8 bits);
    in
    lib.concatMapStringsSep "." (n: toString (octet n)) [
      0
      1
      2
      3
    ];
in
{
  services.dnsmasq = {
    enable = true;
    # Сам роутер тоже резолвит через dnsmasq (127.0.0.1 в /etc/resolv.conf)
    resolveLocalQueries = true;
    settings = {
      # --- На каких интерфейсах слушать ---
      # Только loopback и внутренние; на WAN dnsmasq не слушает вообще
      interface = [ "lo" ] ++ rl.internalInterfaces;
      # Подхватывать адреса, появившиеся после старта (LAN без кабеля, wg0)
      bind-dynamic = true;

      # --- Вышестоящие DNS ---
      no-resolv = true; # не читать resolv.conf, только server= ниже
      resolv-file = lib.mkForce [ ]; # (убираем строку, которую добавляет модуль NixOS)
      server = cfg.dns.upstream;
      domain-needed = true; # имена без точки не отправлять наружу
      bogus-priv = true; # обратные запросы для приватных сетей не отправлять наружу
      # Защита от DNS rebinding: внешний DNS не может вернуть приватный адрес
      stop-dns-rebind = true;
      rebind-localhost-ok = true;
      cache-size = 10000;

      # --- Локальная зона ---
      domain = cfg.lan.domain; # клиенты DHCP получают имя <host>.lan
      local = "/${cfg.lan.domain}/"; # запросы *.lan никогда не уходят наружу
      expand-hosts = true;
      no-hosts = true; # /etc/hosts роутера не публикуем
      # Сам роутер: nixrouter и nixrouter.lan -> его LAN-адреса
      host-record = [
        (lib.concatStringsSep "," (
          [
            host
            "${host}.${cfg.lan.domain}"
            cfg.lan.ipv4.address
          ]
          ++ lib.optional (rl.lanIPv6 != null) rl.lanIPv6
        ))
      ];

      # --- DHCPv4 (IPv6-адреса клиенты получают через SLAAC из RA networkd) ---
      dhcp-range = [
        "${cfg.lan.interface},${cfg.lan.ipv4.dhcpRange.start},${cfg.lan.ipv4.dhcpRange.end},${netmask},${cfg.lan.ipv4.leaseTime}"
      ];
      dhcp-option = [
        "option:router,${cfg.lan.ipv4.address}" # шлюз
        "option:dns-server,${cfg.lan.ipv4.address}" # DNS
        "option:domain-search,${cfg.lan.domain}" # домен поиска
      ];
      # Статические резервации: "MAC,IP[,имя]"
      dhcp-host = map (
        l:
        lib.concatStringsSep "," (
          [
            l.mac
            l.ip
          ]
          ++ lib.optional (l.name != null) l.name
        )
      ) cfg.lan.staticLeases;
      # Мы единственный DHCP-сервер в сети: сразу отвечать клиентам с
      # «чужой» арендой, не дожидаясь таймаутов
      dhcp-authoritative = true;
      dhcp-rapid-commit = true;
    };
  };
}
