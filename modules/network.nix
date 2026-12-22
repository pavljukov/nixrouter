# Сеть: systemd-networkd.
#   WAN — адрес по DHCP от провайдера (+ IPv6 и делегирование префикса);
#   LAN — статический адрес, раздача IPv6 через Router Advertisement.
# Проверка: networkctl, networkctl status enp2s0, ip -br a, ip route
{ lib, ... }:
let
  r = import ../router.nix;
in
{
  networking = {
    useNetworkd = true;
    useDHCP = false; # DHCP только там, где включён ниже
    firewall.enable = false; # свой firewall в firewall.nix
    nftables.enable = true;
  };
  services.resolved.enable = false; # DNS на роутере — dnsmasq

  systemd.network = {
    enable = true;
    # Загрузка ждёт только WAN (LAN может быть без кабеля).
    wait-online.extraArgs = [ "--interface=${r.wan}" ];

    networks."10-wan" = {
      matchConfig.Name = r.wan;
      networkConfig = {
        DHCP = "yes"; # DHCPv4 + DHCPv6
        IPv6AcceptRA = true;
        LinkLocalAddressing = "ipv6";
      };
      dhcpV4Config = {
        ClientIdentifier = "mac";
        UseDNS = false; # DNS выбираем сами (router.nix: dnsUpstream)
        UseHostname = false;
        SendHostname = false;
      }
      // lib.optionalAttrs (r.wanRequestAddress != null) {
        RequestAddress = r.wanRequestAddress;
      };
      dhcpV6Config = {
        PrefixDelegationHint = "::/60"; # просить у провайдера /60 для LAN
        UseDNS = false;
        WithoutRA = "solicit";
      };
      ipv6AcceptRAConfig.UseDNS = false;
      linkConfig.RequiredForOnline = "routable";
    };

    networks."20-lan" = {
      matchConfig.Name = r.lan;
      address = [
        "${r.lanAddress}/${toString r.lanPrefixLength}"
        "${r.lanUlaAddress}/64"
      ];
      networkConfig = {
        ConfigureWithoutCarrier = true; # адрес есть даже без кабеля
        IPv6AcceptRA = false;
        DHCPPrefixDelegation = true; # /64 из префикса провайдера (если он есть)
        IPv6SendRA = true; # клиенты получают IPv6 по SLAAC
      };
      dhcpPrefixDelegationConfig = {
        UplinkInterface = r.wan;
        SubnetId = "1";
        Token = "::1"; # адрес роутера в публичном /64 — <префикс>::1
      };
      ipv6SendRAConfig = {
        DNS = [ r.lanUlaAddress ];
        Domains = [ r.domain ];
      };
      ipv6Prefixes = [ { Prefix = r.lanUlaPrefix; } ];
      linkConfig.RequiredForOnline = "no";
    };
  };

  boot.kernelModules = [
    "tcp_bbr"
    "nf_conntrack" # нужен заранее для nf_conntrack_max
  ];
  boot.kernel.sysctl = {
    # Маршрутизация
    "net.ipv4.conf.all.forwarding" = 1;
    "net.ipv6.conf.all.forwarding" = 1;
    # Проверку источника делает nftables (fib в firewall.nix): rp_filter
    # ядра ломает policy routing и асимметричные маршруты.
    "net.ipv4.conf.all.rp_filter" = 0;
    "net.ipv4.conf.default.rp_filter" = 0;
    # Безопасность
    "net.ipv4.conf.all.accept_redirects" = 0;
    "net.ipv4.conf.default.accept_redirects" = 0;
    "net.ipv6.conf.all.accept_redirects" = 0;
    "net.ipv6.conf.default.accept_redirects" = 0;
    "net.ipv4.conf.all.send_redirects" = 0;
    "net.ipv4.conf.default.send_redirects" = 0;
    "net.ipv4.conf.all.accept_source_route" = 0;
    "net.ipv6.conf.all.accept_source_route" = 0;
    "net.ipv4.tcp_syncookies" = 1;
    # Производительность
    "net.core.default_qdisc" = "fq";
    "net.ipv4.tcp_congestion_control" = "bbr";
    "net.netfilter.nf_conntrack_max" = 262144;
  };
}
