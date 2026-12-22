# Все параметры роутера в одном месте: интерфейсы, адреса, DHCP, доступы.
# Модули в ./modules читают отсюда: `let r = import ../router.nix; in ...`.
# Обычные изменения (статический адрес клиенту, проброс порта, пир WireGuard)
# делаются здесь, логика модулей при этом не трогается.
{
  # ---------- Администратор ----------
  adminUser = "ipavlyukov";
  sshKeys = [
    "ecdsa-sha2-nistp521 AAAAE2VjZHNhLXNoYTItbmlzdHA1MjEAAAAIbmlzdHA1MjEAAACFBAFz9TxPEr+MKNtfsWfbyf+0FZ8qkcwGtZ7WxEow432MlZ3LdnwKN0XEAS/DQ9X+oKLc0i0/+jae+p+u7B5pw2w2EwGo6Ix2yy7u5+bUY5p53G8jUEJQ4mvRPHjwJ/4SPTh0aMAI2ksBBTztxSjiI2ZGzFU+HlvuOgW47qiOCzoe2o6fug== ivan.pavlyukov@MacBook-Air.local"
  ];
  # С каких адресов WAN разрешён SSH (из LAN и WireGuard он открыт всегда).
  sshFrom = [
    "10.48.12.0/24" # сеть провайдера / домашняя сеть выше роутера
    "10.48.13.0/24" # VPN администратора
  ];

  # ---------- WAN ----------
  wan = "enp2s0";
  # Какой адрес просить у DHCP провайдера (null — любой).
  wanRequestAddress = "10.48.12.12";

  # ---------- LAN ----------
  lan = "enp3s0";
  lanAddress = "192.168.50.1"; # адрес роутера: шлюз и DNS для клиентов
  lanPrefixLength = 24;
  lanSubnet = "192.168.50.0/24";
  # IPv6 ULA: постоянные локальные адреса, не зависят от провайдера.
  lanUlaPrefix = "fde3:c957:c95:1::/64";
  lanUlaAddress = "fde3:c957:c95:1::1";
  domain = "lan"; # клиенты доступны как <имя>.lan

  dhcpStart = "192.168.50.100";
  dhcpEnd = "192.168.50.249";
  leaseTime = "12h";
  # Постоянные адреса клиентам (адрес — вне диапазона DHCP выше).
  staticLeases = [
    # { mac = "aa:bb:cc:dd:ee:ff"; ip = "192.168.50.10"; name = "nas"; }
  ];

  # ---------- DNS ----------
  dnsUpstream = [
    "9.9.9.9" # Quad9
    "149.112.112.112" # Quad9
    "1.1.1.1" # Cloudflare
  ];
  # Блокировка рекламы (modules/adblock.nix).
  adblock = {
    enable = true;
    url = "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/pro-onlydomains.txt";
    allow = [ ]; # домены, которые нельзя блокировать
    deny = [ ]; # блокировать дополнительно
  };

  # ---------- Проброс портов из интернета ----------
  portForwards = [
    # { proto = "tcp"; port = 8443; to = "192.168.50.10"; toPort = 443; }
  ];

  # ---------- WireGuard ----------
  wg = {
    interface = "wg0";
    port = 51820;
    address = "10.100.0.1/24";
    # Закрытый ключ лежит только на роутере (/var/lib/wireguard/wg0.key),
    # в git — только открытые ключи пиров.
    peers = [
      # { name = "phone"; publicKey = "..."; allowedIPs = [ "10.100.0.2/32" ]; }
    ];
  };
}
