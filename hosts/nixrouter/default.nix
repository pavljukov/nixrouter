# Host: x86-64 box, enp2s0 = WAN (ISP DHCP), enp3s0 = LAN.
{ inputs, ... }:
{
  imports = [ ./hardware-configuration.nix ];

  networking.hostName = "nixrouter";

  router = {
    adminUser = "ipavlyukov";
    ssh.authorizedKeys = [
      "ecdsa-sha2-nistp521 AAAAE2VjZHNhLXNoYTItbmlzdHA1MjEAAAAIbmlzdHA1MjEAAACFBAFz9TxPEr+MKNtfsWfbyf+0FZ8qkcwGtZ7WxEow432MlZ3LdnwKN0XEAS/DQ9X+oKLc0i0/+jae+p+u7B5pw2w2EwGo6Ix2yy7u5+bUY5p53G8jUEJQ4mvRPHjwJ/4SPTh0aMAI2ksBBTztxSjiI2ZGzFU+HlvuOgW47qiOCzoe2o6fug== ivan.pavlyukov@MacBook-Air.local"
    ];

    wan = {
      interface = "enp2s0";
      requestAddress = "10.48.12.12";
    };

    lan = {
      interface = "enp3s0";
      domain = "lan";
      ipv4 = {
        address = "192.168.50.1";
        subnet = "192.168.50.0/24";
        dhcpRange = {
          start = "192.168.50.100";
          end = "192.168.50.249";
        };
      };
      ipv6.ulaPrefix = "fde3:c957:c95:1::/64";
      staticLeases = [
        # { mac = "aa:bb:cc:dd:ee:ff"; ip = "192.168.50.10"; name = "nas"; }
      ];
    };

    dns.blocklist = {
      enable = true;
      sources = [ inputs.blocklist ];
      allow = [ ];
      deny = [ ];
    };

    firewall = {
      # The uplink is a trusted office network: allow SSH from it.
      wanSshSources = [ "10.48.12.0/24" ];
      portForwards = [
        # { proto = "tcp"; port = 8443; to = "192.168.50.10"; toPort = 443; }
      ];
    };

    wireguard = {
      enable = true;
      address = [ "10.100.0.1/24" ];
      peers = [
        # { name = "laptop"; publicKey = "..."; allowedIPs = [ "10.100.0.2/32" ]; }
      ];
    };

    pbr = {
      tables = { };
      rules = [ ];
    };

    bird.enable = false;

    gitops = {
      enable = true;
      flake = "github:pavljukov/nixrouter#nixrouter";
    };
  };

  system.stateVersion = "26.11";
}
