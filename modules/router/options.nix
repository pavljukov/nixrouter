# Описание всех опций router.* — «интерфейс» роли роутера.
# Значения задаются в hosts/<хост>/default.nix, реализация — в остальных
# модулях. Nix проверяет типы при сборке: опечатка в MAC, порт 70000 или
# неизвестная опция — ошибка сборки, а не сломанный роутер.
{ lib, ... }:
let
  inherit (lib) mkOption mkEnableOption types;

  port = types.port;

  # Статическая аренда DHCP
  staticLease = types.submodule {
    options = {
      mac = mkOption {
        type = types.strMatching "([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}";
        description = "MAC-адрес клиента.";
      };
      ip = mkOption {
        type = types.str;
        description = "Закреплённый IPv4-адрес.";
      };
      name = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Имя в DNS: <name> и <name>.<domain>.";
      };
    };
  };

  # Проброс порта WAN -> хост в LAN
  portForward = types.submodule {
    options = {
      proto = mkOption {
        type = types.enum [
          "tcp"
          "udp"
        ];
        default = "tcp";
      };
      port = mkOption {
        type = port;
        description = "Порт на стороне WAN.";
      };
      to = mkOption {
        type = types.str;
        description = "IPv4-адрес хоста в LAN.";
      };
      toPort = mkOption {
        type = types.nullOr port;
        default = null;
        description = "Порт на хосте в LAN (по умолчанию = port).";
      };
    };
  };

  # Пир WireGuard
  wgPeer = types.submodule {
    options = {
      name = mkOption {
        type = types.str;
        description = "Имя пира (только для читаемости).";
      };
      publicKey = mkOption {
        type = types.str;
        description = "Публичный ключ пира (wg pubkey).";
      };
      allowedIPs = mkOption {
        type = types.listOf types.str;
        description = "Адреса пира внутри туннеля, например [ \"10.100.0.2/32\" ].";
      };
      endpoint = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "host:port пира, если роутер сам к нему подключается.";
      };
      persistentKeepalive = mkOption {
        type = types.nullOr types.ints.unsigned;
        default = null;
        description = "Keepalive в секундах (для пиров за NAT).";
      };
    };
  };
in
{
  options.router = {
    # ---------------------------------------------------------------- WAN
    wan = {
      interface = mkOption {
        type = types.str;
        description = "Интерфейс к провайдеру (DHCPv4 / DHCPv6-PD).";
      };
      requestAddress = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "IPv4, который просить у DHCP провайдера (стабильный адрес).";
      };
      ipv6.prefixDelegationHint = mkOption {
        type = types.ints.between 48 64;
        default = 60;
        description = "Длина префикса, запрашиваемого через DHCPv6-PD.";
      };
    };

    # ---------------------------------------------------------------- LAN
    lan = {
      interface = mkOption {
        type = types.str;
        description = "Интерфейс в локальную сеть.";
      };
      domain = mkOption {
        type = types.str;
        default = "lan";
        description = "Локальная DNS-зона dnsmasq.";
      };
      ipv4 = {
        address = mkOption {
          type = types.str;
          example = "192.168.50.1";
          description = "Адрес роутера в LAN (шлюз и DNS для клиентов).";
        };
        subnet = mkOption {
          type = types.str;
          example = "192.168.50.0/24";
          description = "Подсеть LAN в формате CIDR.";
        };
        dhcpRange = {
          start = mkOption {
            type = types.str;
            description = "Начало динамического пула DHCP.";
          };
          end = mkOption {
            type = types.str;
            description = "Конец динамического пула DHCP.";
          };
        };
        leaseTime = mkOption {
          type = types.str;
          default = "12h";
          description = "Время аренды DHCP.";
        };
      };
      ipv6.ulaPrefix = mkOption {
        type = types.nullOr (types.strMatching ".*::/64");
        default = null;
        example = "fd12:3456:789a:1::/64";
        description = ''
          ULA /64 для LAN; роутер берёт в нём адрес ::1. Анонсируется в RA вместе
          с префиксом от провайдера (если он есть) и используется как IPv6 DNS.
        '';
      };
      staticLeases = mkOption {
        type = types.listOf staticLease;
        default = [ ];
        description = "Резервации DHCP.";
      };
    };

    # ---------------------------------------------------------------- DNS
    dns = {
      upstream = mkOption {
        type = types.listOf types.str;
        default = [
          "9.9.9.9" # Quad9
          "149.112.112.112" # Quad9
          "1.1.1.1" # Cloudflare
        ];
        description = "Вышестоящие DNS-серверы для dnsmasq.";
      };
      redirectLan = mkOption {
        type = types.bool;
        default = true;
        description = "Перехватывать весь DNS (порт 53) из LAN на роутер, чтобы блок-лист нельзя было обойти.";
      };
      blocklist = {
        enable = mkEnableOption "блокировку рекламы, трекеров и нежелательных доменов через DNS";
        sources = mkOption {
          type = types.listOf types.path;
          default = [ ];
          description = "Файлы со списками доменов (домен на строку, '#' — комментарий). Блокируется домен со всеми поддоменами.";
        };
        deny = mkOption {
          type = types.listOf types.str;
          default = [ ];
          description = "Дополнительные домены для блокировки.";
        };
        allow = mkOption {
          type = types.listOf types.str;
          default = [ ];
          description = "Домены, которые никогда не блокировать (точные имена; важнее списков).";
        };
      };
    };

    # ----------------------------------------------------------- Firewall
    firewall = {
      lanTCPPorts = mkOption {
        type = types.listOf port;
        default = [
          22 # SSH
          53 # DNS
        ];
        description = "TCP-сервисы роутера, доступные из внутренних интерфейсов.";
      };
      lanUDPPorts = mkOption {
        type = types.listOf port;
        default = [
          53 # DNS
          67 # DHCP
        ];
        description = "UDP-сервисы роутера, доступные из внутренних интерфейсов.";
      };
      wanSshSources = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Сети IPv4/IPv6, из которых разрешён SSH на WAN. Пусто — SSH только из LAN/wg0.";
      };
      portForwards = mkOption {
        type = types.listOf portForward;
        default = [ ];
        description = "Пробросы портов с WAN в LAN.";
      };
      extraInputRules = mkOption {
        type = types.lines;
        default = "";
        description = "Дополнительные правила nftables для цепочки input (например BGP от пира).";
      };
      extraForwardRules = mkOption {
        type = types.lines;
        default = "";
        description = "Дополнительные правила nftables для цепочки forward.";
      };
    };

    # ---------------------------------------------------------------- PBR
    pbr = {
      tables = mkOption {
        type = types.attrsOf types.ints.positive;
        default = { };
        example = {
          vpn = 100;
        };
        description = "Именованные таблицы маршрутизации (RouteTable= в networkd).";
      };
      rules = mkOption {
        type = types.listOf (types.attrsOf types.anything);
        default = [ ];
        example = [
          {
            From = "192.168.50.128/25";
            Table = "vpn";
            Priority = 1000;
          }
          {
            FirewallMark = 1;
            Table = "vpn";
            Priority = 1001;
          }
        ];
        description = "Секции [RoutingPolicyRule] systemd-networkd (аналог `ip rule`).";
      };
      markRules = mkOption {
        type = types.lines;
        default = "";
        example = "iifname \"enp3s0\" ip daddr 203.0.113.0/24 meta mark set 1";
        description = "Правила nftables (mangle prerouting), ставящие fwmark для `rules`.";
      };
    };

    # ---------------------------------------------------------- WireGuard
    wireguard = {
      enable = mkEnableOption "интерфейс WireGuard wg0 (приватный ключ из sops)";
      listenPort = mkOption {
        type = port;
        default = 51820;
        description = "UDP-порт WireGuard на WAN.";
      };
      address = mkOption {
        type = types.listOf types.str;
        default = [ "10.100.0.1/24" ];
        description = "Адрес(а) роутера в VPN-сети.";
      };
      peers = mkOption {
        type = types.listOf wgPeer;
        default = [ ];
        description = "Пиры WireGuard.";
      };
    };

    # --------------------------------------------------------------- BIRD
    bird = {
      enable = mkEnableOption "демон маршрутизации BIRD 2 (BGP/OSPF)";
      routerId = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Router ID (обычно один из IPv4-адресов роутера).";
      };
      extraConfig = mkOption {
        type = types.lines;
        default = "";
        description = "Протоколы, добавляемые в bird.conf (например `protocol bgp ...`).";
      };
    };

    # ------------------------------------------------------------- GitOps
    gitops = {
      enable = mkEnableOption "автоматическое применение конфигурации из Git-репозитория";
      flake = mkOption {
        type = types.str;
        example = "github:owner/repo#host";
        description = "Flake-ссылка на конфигурацию этого хоста.";
      };
      dates = mkOption {
        type = types.str;
        default = "04:00";
        description = "Когда применять (формат systemd OnCalendar).";
      };
    };

    # ---------------------------------------------------------------- SSH
    ssh.authorizedKeys = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Публичные SSH-ключи администратора.";
    };

    adminUser = mkOption {
      type = types.str;
      description = "Учётная запись администратора (вход по SSH-ключу, sudo без пароля).";
    };
  };
}
