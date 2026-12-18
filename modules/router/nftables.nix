# Stateful firewall + NAT (single inet family for IPv4/IPv6).
#   input:   drop by default; internal interfaces get router services,
#            WAN gets only DHCPv6 replies, ICMP and (optionally) SSH/WireGuard.
#   forward: internal -> WAN and internal <-> internal; WAN -> LAN only for
#            established flows and explicit port forwards.
{
  config,
  lib,
  ...
}:
let
  cfg = config.router;
  fw = cfg.firewall;
  rl = import ./lib.nix { inherit lib cfg; };

  wan = ''"${cfg.wan.interface}"'';
  lan = ''"${cfg.lan.interface}"'';
  set = xs: "{ ${lib.concatMapStringsSep ", " toString xs} }";
  quoted = xs: set (map (x: ''"${x}"'') xs);
  internal = quoted rl.internalInterfaces;

  isV6 = lib.hasInfix ":";
  sshV4 = lib.filter (s: !isV6 s) fw.wanSshSources;
  sshV6 = lib.filter isV6 fw.wanSshSources;

  fwdDnat = lib.concatMapStringsSep "\n" (
    f:
    "iifname ${wan} ${f.proto} dport ${toString f.port} dnat ip to ${f.to}:${
      toString (if f.toPort == null then f.port else f.toPort)
    }"
  ) fw.portForwards;
in
{
  networking.nftables = {
    flushRuleset = true;
    tables = {
      filter = {
        family = "inet";
        content = ''
          chain prerouting_raw {
            type filter hook prerouting priority raw; policy accept;
            # Loose reverse-path filter: drop packets whose source is not routable at all.
            # (Loose mode keeps policy-based / asymmetric routing working.)
            iifname ${wan} fib saddr oif missing counter drop
          }

          chain input {
            type filter hook input priority filter; policy drop;

            ct state vmap { established : accept, related : accept, invalid : drop }
            iif lo accept

            # ICMP: essential types only, echo rate-limited
            ip protocol icmp icmp type { destination-unreachable, time-exceeded, parameter-problem } accept
            ip protocol icmp icmp type echo-request limit rate 10/second accept
            meta l4proto ipv6-icmp icmpv6 type { destination-unreachable, packet-too-big, time-exceeded, parameter-problem, nd-router-advert, nd-neighbor-solicit, nd-neighbor-advert, nd-router-solicit, mld-listener-query, mld-listener-report, mld2-listener-report } accept
            meta l4proto ipv6-icmp icmpv6 type echo-request limit rate 10/second accept

            # Router services for internal networks
            iifname ${internal} tcp dport ${set fw.lanTCPPorts} accept
            iifname ${internal} udp dport ${set fw.lanUDPPorts} accept

            # WAN: DHCP client replies
            iifname ${wan} udp dport 68 udp sport 67 accept
            iifname ${wan} ip6 saddr fe80::/10 udp dport 546 udp sport 547 accept
            ${lib.optionalString (sshV4 != [ ]) ''
              iifname ${wan} ip saddr ${set sshV4} tcp dport 22 ct state new limit rate 10/minute burst 20 packets accept
            ''}
            ${lib.optionalString (sshV6 != [ ]) ''
              iifname ${wan} ip6 saddr ${set sshV6} tcp dport 22 ct state new limit rate 10/minute burst 20 packets accept
            ''}
            ${lib.optionalString cfg.wireguard.enable ''
              iifname ${wan} udp dport ${toString cfg.wireguard.listenPort} accept
            ''}
            ${fw.extraInputRules}
          }

          chain forward {
            type filter hook forward priority filter; policy drop;

            # Clamp MSS to path MTU (PPPoE / tunnels)
            tcp flags syn tcp option maxseg size set rt mtu

            ct state vmap { established : accept, related : accept, invalid : drop }

            # Anti-spoofing: LAN clients may only use LAN source addresses
            iifname ${lan} ip saddr != ${cfg.lan.ipv4.subnet} counter drop

            # ICMPv6 that must pass for IPv6 to work
            meta l4proto ipv6-icmp icmpv6 type { destination-unreachable, packet-too-big, time-exceeded, parameter-problem } accept
            meta l4proto ipv6-icmp icmpv6 type echo-request limit rate 50/second accept

            iifname ${internal} oifname ${wan} accept
            iifname ${internal} oifname ${internal} accept

            # Port forwards (DNAT'ed in the nat table)
            iifname ${wan} ct status dnat accept
            ${fw.extraForwardRules}
          }

          chain output {
            type filter hook output priority filter; policy accept;
          }
        '';
      };

      nat = {
        family = "inet";
        content = ''
          chain prerouting {
            type nat hook prerouting priority dstnat; policy accept;
            ${lib.optionalString cfg.dns.redirectLan ''
              # Force LAN clients to use the filtering resolver
              iifname ${internal} meta l4proto { tcp, udp } th dport 53 redirect to :53
            ''}
            ${fwdDnat}
          }

          chain postrouting {
            type nat hook postrouting priority srcnat; policy accept;
            oifname ${wan} meta nfproto ipv4 masquerade
          }
        '';
      };

      mangle = lib.mkIf (cfg.pbr.markRules != "") {
        family = "inet";
        content = ''
          chain prerouting {
            type filter hook prerouting priority mangle; policy accept;
            ${cfg.pbr.markRules}
          }
        '';
      };
    };
  };
}
