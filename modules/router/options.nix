{ lib, ... }:
let
  inherit (lib) mkOption mkEnableOption types;

  port = types.port;

  staticLease = types.submodule {
    options = {
      mac = mkOption {
        type = types.strMatching "([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}";
        description = "Client MAC address.";
      };
      ip = mkOption {
        type = types.str;
        description = "Reserved IPv4 address.";
      };
      name = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Hostname published in DNS as <name> and <name>.<domain>.";
      };
    };
  };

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
        description = "Port on the WAN side.";
      };
      to = mkOption {
        type = types.str;
        description = "LAN IPv4 address.";
      };
      toPort = mkOption {
        type = types.nullOr port;
        default = null;
        description = "Port on the LAN host (defaults to `port`).";
      };
    };
  };

  wgPeer = types.submodule {
    options = {
      name = mkOption { type = types.str; };
      publicKey = mkOption { type = types.str; };
      allowedIPs = mkOption { type = types.listOf types.str; };
      endpoint = mkOption {
        type = types.nullOr types.str;
        default = null;
      };
      persistentKeepalive = mkOption {
        type = types.nullOr types.ints.unsigned;
        default = null;
      };
    };
  };
in
{
  options.router = {
    wan = {
      interface = mkOption {
        type = types.str;
        description = "Upstream interface (DHCPv4 / DHCPv6-PD from the ISP).";
      };
      requestAddress = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "IPv4 address to ask the ISP DHCP server for (keeps the lease stable).";
      };
      ipv6.prefixDelegationHint = mkOption {
        type = types.ints.between 48 64;
        default = 60;
        description = "Prefix length requested via DHCPv6-PD.";
      };
    };

    lan = {
      interface = mkOption {
        type = types.str;
        description = "Downstream interface.";
      };
      domain = mkOption {
        type = types.str;
        default = "lan";
        description = "Local DNS domain served by dnsmasq.";
      };
      ipv4 = {
        address = mkOption {
          type = types.str;
          example = "192.168.50.1";
        };
        subnet = mkOption {
          type = types.str;
          example = "192.168.50.0/24";
        };
        dhcpRange = {
          start = mkOption { type = types.str; };
          end = mkOption { type = types.str; };
        };
        leaseTime = mkOption {
          type = types.str;
          default = "12h";
        };
      };
      ipv6.ulaPrefix = mkOption {
        type = types.nullOr (types.strMatching ".*::/64");
        default = null;
        example = "fd12:3456:789a:1::/64";
        description = ''
          ULA /64 for the LAN; the router takes `::1` in it. It is announced via RA
          together with any prefix delegated by the ISP and used as the IPv6 DNS server.
        '';
      };
      staticLeases = mkOption {
        type = types.listOf staticLease;
        default = [ ];
        description = "DHCP reservations.";
      };
    };

    dns = {
      upstream = mkOption {
        type = types.listOf types.str;
        default = [
          "9.9.9.9"
          "149.112.112.112"
          "1.1.1.1"
        ];
        description = "Upstream resolvers used by dnsmasq.";
      };
      redirectLan = mkOption {
        type = types.bool;
        default = true;
        description = "Redirect all plain DNS (port 53) from the LAN to the router, so the blocklist cannot be bypassed.";
      };
      blocklist = {
        enable = mkEnableOption "DNS-level blocking of ads, trackers and unwanted domains";
        sources = mkOption {
          type = types.listOf types.path;
          default = [ ];
          description = "Domain lists (one domain per line, '#' comments). Every listed domain is blocked with all its subdomains.";
        };
        deny = mkOption {
          type = types.listOf types.str;
          default = [ ];
          description = "Extra domains to block.";
        };
        allow = mkOption {
          type = types.listOf types.str;
          default = [ ];
          description = "Domains to never block (exact names; overrides the lists).";
        };
      };
    };

    firewall = {
      lanTCPPorts = mkOption {
        type = types.listOf port;
        default = [
          22
          53
        ];
        description = "TCP services of the router reachable from internal interfaces.";
      };
      lanUDPPorts = mkOption {
        type = types.listOf port;
        default = [
          53
          67
        ];
        description = "UDP services of the router reachable from internal interfaces.";
      };
      wanSshSources = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "IPv4/IPv6 networks allowed to reach SSH on the WAN interface. Empty: SSH is LAN-only.";
      };
      portForwards = mkOption {
        type = types.listOf portForward;
        default = [ ];
      };
      extraInputRules = mkOption {
        type = types.lines;
        default = "";
        description = "Extra nftables rules for the input chain (e.g. BGP from a peer).";
      };
      extraForwardRules = mkOption {
        type = types.lines;
        default = "";
        description = "Extra nftables rules for the forward chain.";
      };
    };

    pbr = {
      tables = mkOption {
        type = types.attrsOf types.ints.positive;
        default = { };
        example = {
          vpn = 100;
        };
        description = "Named routing tables (systemd-networkd RouteTable=).";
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
        description = "systemd-networkd [RoutingPolicyRule] sections.";
      };
      markRules = mkOption {
        type = types.lines;
        default = "";
        example = "iifname \"enp3s0\" ip daddr 203.0.113.0/24 meta mark set 1";
        description = "nftables rules (mangle prerouting) that set fwmarks consumed by `rules`.";
      };
    };

    wireguard = {
      enable = mkEnableOption "WireGuard interface wg0 (private key from sops)";
      listenPort = mkOption {
        type = port;
        default = 51820;
      };
      address = mkOption {
        type = types.listOf types.str;
        default = [ "10.100.0.1/24" ];
      };
      peers = mkOption {
        type = types.listOf wgPeer;
        default = [ ];
      };
    };

    bird = {
      enable = mkEnableOption "BIRD 2 routing daemon (BGP/OSPF)";
      routerId = mkOption {
        type = types.nullOr types.str;
        default = null;
      };
      extraConfig = mkOption {
        type = types.lines;
        default = "";
        description = "Protocols appended to bird.conf (e.g. `protocol bgp ...`).";
      };
    };

    gitops = {
      enable = mkEnableOption "pull-based deployment from the Git repository";
      flake = mkOption {
        type = types.str;
        example = "github:owner/repo#host";
      };
      dates = mkOption {
        type = types.str;
        default = "04:00";
      };
    };

    ssh.authorizedKeys = mkOption {
      type = types.listOf types.str;
      default = [ ];
    };

    adminUser = mkOption {
      type = types.str;
      description = "Administrator account (SSH key login, passwordless sudo).";
    };
  };
}
