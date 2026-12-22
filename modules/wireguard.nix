# WireGuard VPN (интерфейс wg0, настраивает systemd-networkd).
#
# Закрытый ключ не хранится в git: он лежит на роутере в
# /var/lib/wireguard/wg0.key и создаётся автоматически при первом запуске.
#   Открытый ключ роутера:  sudo wg show wg0 public-key
#   Состояние пиров:        sudo wg show
# Пиры добавляются в router.nix (wg.peers). Клиенты VPN попадают в те же
# правила firewall, что и LAN (интернет, DNS, доступ к LAN).
{ lib, pkgs, ... }:
let
  r = import ../router.nix;
  w = r.wg;
  keyFile = "/var/lib/wireguard/${w.interface}.key";
in
{
  # Создать ключ, если его ещё нет (читать его может только systemd-networkd).
  systemd.services.wireguard-keygen = {
    description = "Generate WireGuard private key";
    wantedBy = [ "systemd-networkd.service" ];
    before = [ "systemd-networkd.service" ];
    unitConfig.ConditionPathExists = "!${keyFile}";
    serviceConfig.Type = "oneshot";
    path = [ pkgs.wireguard-tools ];
    script = ''
      install -d -m 0750 -g systemd-network /var/lib/wireguard
      umask 077
      wg genkey > ${keyFile}.new
      chgrp systemd-network ${keyFile}.new
      chmod 0640 ${keyFile}.new
      mv ${keyFile}.new ${keyFile}
    '';
  };

  systemd.network = {
    netdevs."30-${w.interface}" = {
      netdevConfig = {
        Name = w.interface;
        Kind = "wireguard";
      };
      wireguardConfig = {
        PrivateKeyFile = keyFile;
        ListenPort = w.port;
      };
      wireguardPeers = map (
        p:
        {
          PublicKey = p.publicKey;
          AllowedIPs = p.allowedIPs; # адреса пира (и сети за ним)
        }
        // lib.optionalAttrs (p ? endpoint) { Endpoint = p.endpoint; }
        // lib.optionalAttrs (p ? persistentKeepalive) { PersistentKeepalive = p.persistentKeepalive; }
      ) w.peers;
    };
    networks."30-${w.interface}" = {
      matchConfig.Name = w.interface;
      address = [ w.address ];
      linkConfig.RequiredForOnline = "no";
    };
  };
}
