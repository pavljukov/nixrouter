# WireGuard-интерфейс wg0 (VPN для удалённого доступа в LAN), настраивается
# через systemd-networkd. Приватный ключ хранится зашифрованным в
# secrets/router.yaml (ключ `wireguard/private-key`) и расшифровывается sops-nix.
#
# wg0 — внутренний интерфейс (lib.nix): его пиры получают DNS/SSH роутера,
# доступ в LAN и выход в интернет через NAT.
#
# Диагностика: sudo wg show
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
    # Секрет расшифровывается в /run/secrets/wireguard/private-key, читать
    # его может только systemd-networkd. При изменении секрета networkd
    # перезапускается.
    sops.secrets."wireguard/private-key" = {
      owner = "systemd-network";
      group = "systemd-network";
      mode = "0400";
      restartUnits = [ "systemd-networkd.service" ];
    };

    systemd.network = {
      # Виртуальное устройство wg0
      netdevs."30-${rl.wgInterface}" = {
        netdevConfig = {
          Name = rl.wgInterface;
          Kind = "wireguard";
        };
        wireguardConfig = {
          PrivateKeyFile = config.sops.secrets."wireguard/private-key".path;
          ListenPort = wg.listenPort;
        };
        # Пиры из router.wireguard.peers -> секции [WireGuardPeer]
        wireguardPeers = map (
          p:
          {
            PublicKey = p.publicKey;
            AllowedIPs = p.allowedIPs; # какие адреса пира пускать/маршрутизировать
          }
          // lib.optionalAttrs (p.endpoint != null) { Endpoint = p.endpoint; }
          // lib.optionalAttrs (p.persistentKeepalive != null) {
            PersistentKeepalive = p.persistentKeepalive;
          }
        ) wg.peers;
      };

      # Адрес роутера в VPN-сети
      networks."30-${rl.wgInterface}" = {
        matchConfig.Name = rl.wgInterface;
        address = wg.address;
        networkConfig.ConfigureWithoutCarrier = true;
        linkConfig.RequiredForOnline = "no";
      };
    };
  };
}
