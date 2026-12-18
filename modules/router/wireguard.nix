# WireGuard wg0 as a networkd netdev. The private key comes from sops
# (secrets/router.yaml: wireguard/private-key). wg0 is an internal interface:
# its peers get DNS/SSH on the router, the LAN and NAT to the WAN.
{
  config,
  lib,
  ...
}:
let
  cfg = config.router;
  wg = cfg.wireguard;
  rl = import ./lib.nix { inherit lib cfg; };
in
{
  config = lib.mkIf wg.enable {
    sops.secrets."wireguard/private-key" = {
      owner = "systemd-network";
      group = "systemd-network";
      mode = "0400";
      restartUnits = [ "systemd-networkd.service" ];
    };

    systemd.network = {
      netdevs."30-${rl.wgInterface}" = {
        netdevConfig = {
          Name = rl.wgInterface;
          Kind = "wireguard";
        };
        wireguardConfig = {
          PrivateKeyFile = config.sops.secrets."wireguard/private-key".path;
          ListenPort = wg.listenPort;
        };
        wireguardPeers = map (
          p:
          {
            PublicKey = p.publicKey;
            AllowedIPs = p.allowedIPs;
          }
          // lib.optionalAttrs (p.endpoint != null) { Endpoint = p.endpoint; }
          // lib.optionalAttrs (p.persistentKeepalive != null) {
            PersistentKeepalive = p.persistentKeepalive;
          }
        ) wg.peers;
      };

      networks."30-${rl.wgInterface}" = {
        matchConfig.Name = rl.wgInterface;
        address = wg.address;
        networkConfig.ConfigureWithoutCarrier = true;
        linkConfig.RequiredForOnline = "no";
      };
    };
  };
}
