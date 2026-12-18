# Сетевые интерфейсы через systemd-networkd.
#
#   WAN: DHCPv4-клиент + IPv6 (SLAAC/DHCPv6) с запросом делегированного
#        префикса (DHCPv6-PD) у провайдера.
#   LAN: статический IPv4, ULA IPv6 и /64 из делегированного префикса;
#        роутер рассылает Router Advertisement (клиенты сами получают IPv6).
#   IPv4 DHCP-сервер и DNS для клиентов — dnsmasq (dnsmasq.nix).
#
# Сгенерированные файлы: /etc/systemd/network/*.network
# Диагностика: networkctl, networkctl status enp2s0, journalctl -u systemd-networkd
{
  config,
  lib,
  ...
}:
let
  cfg = config.router;
  rl = import ./lib.nix { inherit lib cfg; };
in
{
  networking = {
    useNetworkd = true; # сеть настраивает systemd-networkd
    useDHCP = false; # DHCP только там, где явно включён ниже
    networkmanager.enable = false; # NetworkManager роутеру не нужен
    firewall.enable = false; # встроенный firewall NixOS заменён своим (nftables.nix)
    nftables.enable = true;
  };

  # Резолвер для роутера и LAN — dnsmasq; systemd-resolved не нужен
  services.resolved.enable = false;

  systemd.network = {
    enable = true;
    # Загрузка считается «сеть готова», когда WAN получил адрес и маршрут.
    # LAN может быть без кабеля — его не ждём.
    wait-online.extraArgs = [ "--interface=${cfg.wan.interface}" ];

    # ---------------- WAN ----------------
    networks."10-wan" = {
      matchConfig.Name = cfg.wan.interface;
      networkConfig = {
        DHCP = "yes"; # DHCPv4 + DHCPv6
        IPv6AcceptRA = true; # принимать RA провайдера (SLAAC, шлюз IPv6)
        LinkLocalAddressing = "ipv6"; # IPv4 link-local (169.254/16) не нужен
        IPv6PrivacyExtensions = false; # стабильный адрес роутера
      };
      dhcpV4Config = {
        # Идентификатор клиента = MAC (как было у NetworkManager), чтобы
        # DHCP-сервер выдавал тот же адрес
        ClientIdentifier = "mac";
        # DNS, имя и домен от провайдера не используем — у нас свои
        UseDNS = false;
        UseHostname = false;
        UseDomains = false;
        SendHostname = false;
      }
      # Попросить конкретный адрес (router.wan.requestAddress)
      // lib.optionalAttrs (cfg.wan.requestAddress != null) {
        RequestAddress = cfg.wan.requestAddress;
      };
      dhcpV6Config = {
        # Размер запрашиваемого делегированного префикса (обычно /56 или /60)
        PrefixDelegationHint = "::/${toString cfg.wan.ipv6.prefixDelegationHint}";
        UseDNS = false;
        UseHostname = false;
        # Запрашивать префикс даже если провайдер не прислал RA с флагом M
        WithoutRA = "solicit";
      };
      ipv6AcceptRAConfig = {
        UseDNS = false;
        DHCPv6Client = "always";
      };
      # Правила Policy-Based Routing (pbr.nix) привязаны к WAN-линку
      routingPolicyRules = cfg.pbr.rules;
      linkConfig.RequiredForOnline = "routable";
    };

    # ---------------- LAN ----------------
    networks."20-lan" = {
      matchConfig.Name = cfg.lan.interface;
      # Статические адреса роутера в LAN: IPv4 и (если задан) ULA ::1
      address = [ rl.lanIPv4Cidr ] ++ lib.optional (rl.lanIPv6Cidr != null) rl.lanIPv6Cidr;
      networkConfig = {
        # Назначать адреса даже без кабеля — dnsmasq и firewall стабильны
        ConfigureWithoutCarrier = true;
        LinkLocalAddressing = "ipv6";
        IPv6AcceptRA = false; # в LAN роутер сам источник RA
        DHCPPrefixDelegation = true; # взять /64 из префикса провайдера
        IPv6SendRA = true; # рассылать Router Advertisement клиентам
      };
      dhcpPrefixDelegationConfig = {
        UplinkInterface = cfg.wan.interface; # откуда брать делегированный префикс
        SubnetId = "1"; # номер /64 внутри делегированного префикса
        Announce = true; # анонсировать этот /64 клиентам в RA
        Token = "::1"; # адрес роутера в этом /64 — <префикс>::1
      };
      ipv6SendRAConfig = {
        # IPv6 DNS для клиентов (RDNSS) — ULA-адрес роутера
        EmitDNS = rl.lanIPv6 != null;
        DNS = lib.optional (rl.lanIPv6 != null) rl.lanIPv6;
        # Домен поиска: «nas» = «nas.lan»
        EmitDomains = true;
        Domains = [ cfg.lan.domain ];
      };
      # Постоянный ULA-префикс тоже анонсируется в RA — внутренняя IPv6-сеть
      # работает, даже если провайдер не даёт IPv6
      ipv6Prefixes = lib.optional (cfg.lan.ipv6.ulaPrefix != null) {
        Prefix = cfg.lan.ipv6.ulaPrefix;
      };
      linkConfig.RequiredForOnline = "no";
    };
  };
}
