# Interfaces and addressing via systemd-networkd.
#   WAN: DHCPv4 + SLAAC/DHCPv6 with prefix delegation.
#   LAN: static IPv4, ULA + delegated /64, router advertisements (networkd).
#   IPv4 DHCP and DNS for clients are served by dnsmasq.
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
    useNetworkd = true;
    useDHCP = false;
    networkmanager.enable = false;
    firewall.enable = false; # replaced by our own nftables ruleset
    nftables.enable = true;
  };

  # dnsmasq is the resolver for the router and the LAN.
  services.resolved.enable = false;

  systemd.network = {
    enable = true;
    # Boot is "online" once the uplink is routable; the LAN may have no carrier.
    wait-online.extraArgs = [ "--interface=${cfg.wan.interface}" ];

    networks."10-wan" = {
      matchConfig.Name = cfg.wan.interface;
      networkConfig = {
        DHCP = "yes";
        IPv6AcceptRA = true;
        LinkLocalAddressing = "ipv6";
        IPv6PrivacyExtensions = false;
      };
      dhcpV4Config = {
        ClientIdentifier = "mac";
        UseDNS = false;
        UseHostname = false;
        UseDomains = false;
        SendHostname = false;
      }
      // lib.optionalAttrs (cfg.wan.requestAddress != null) {
        RequestAddress = cfg.wan.requestAddress;
      };
      dhcpV6Config = {
        PrefixDelegationHint = "::/${toString cfg.wan.ipv6.prefixDelegationHint}";
        UseDNS = false;
        UseHostname = false;
        WithoutRA = "solicit";
      };
      ipv6AcceptRAConfig = {
        UseDNS = false;
        DHCPv6Client = "always";
      };
      routingPolicyRules = cfg.pbr.rules;
      linkConfig.RequiredForOnline = "routable";
    };

    networks."20-lan" = {
      matchConfig.Name = cfg.lan.interface;
      address = [ rl.lanIPv4Cidr ] ++ lib.optional (rl.lanIPv6Cidr != null) rl.lanIPv6Cidr;
      networkConfig = {
        ConfigureWithoutCarrier = true;
        LinkLocalAddressing = "ipv6";
        IPv6AcceptRA = false;
        DHCPPrefixDelegation = true;
        IPv6SendRA = true;
      };
      dhcpPrefixDelegationConfig = {
        UplinkInterface = cfg.wan.interface;
        SubnetId = "1";
        Announce = true;
        Token = "::1";
      };
      ipv6SendRAConfig = {
        EmitDNS = rl.lanIPv6 != null;
        DNS = lib.optional (rl.lanIPv6 != null) rl.lanIPv6;
        EmitDomains = true;
        Domains = [ cfg.lan.domain ];
      };
      ipv6Prefixes = lib.optional (cfg.lan.ipv6.ulaPrefix != null) {
        Prefix = cfg.lan.ipv6.ulaPrefix;
      };
      linkConfig.RequiredForOnline = "no";
    };
  };
}
