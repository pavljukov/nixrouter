# dnsmasq: caching DNS resolver for the router and LAN, DHCPv4 server with
# static reservations, local zone `router.lan.domain`.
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
    resolveLocalQueries = true;
    settings = {
      # Listening
      interface = [ "lo" ] ++ rl.internalInterfaces;
      bind-dynamic = true;

      # Upstream
      no-resolv = true;
      resolv-file = lib.mkForce [ ];
      server = cfg.dns.upstream;
      domain-needed = true;
      bogus-priv = true;
      stop-dns-rebind = true;
      rebind-localhost-ok = true;
      cache-size = 10000;

      # Local zone
      domain = cfg.lan.domain;
      local = "/${cfg.lan.domain}/";
      expand-hosts = true;
      no-hosts = true;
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

      # DHCPv4 (IPv6 addressing is SLAAC via networkd RA)
      dhcp-range = [
        "${cfg.lan.interface},${cfg.lan.ipv4.dhcpRange.start},${cfg.lan.ipv4.dhcpRange.end},${netmask},${cfg.lan.ipv4.leaseTime}"
      ];
      dhcp-option = [
        "option:router,${cfg.lan.ipv4.address}"
        "option:dns-server,${cfg.lan.ipv4.address}"
        "option:domain-search,${cfg.lan.domain}"
      ];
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
      dhcp-authoritative = true;
      dhcp-rapid-commit = true;
    };
  };
}
