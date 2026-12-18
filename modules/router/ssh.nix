# OpenSSH: вход только по ключу и только для администратора.
# Откуда SSH доступен, решает nftables (nftables.nix): из LAN/wg0 всегда,
# с WAN — только из сетей router.firewall.wanSshSources.
{ config, ... }:
let
  cfg = config.router;
in
{
  services.openssh = {
    enable = true;
    # Порт открываем своим ruleset'ом, а не встроенным firewall NixOS
    openFirewall = false;
    settings = {
      PermitRootLogin = "no"; # root по SSH нельзя — только через sudo
      PasswordAuthentication = false; # пароли не принимаются
      KbdInteractiveAuthentication = false;
      AuthenticationMethods = "publickey";
      AllowUsers = [ cfg.adminUser ]; # больше никто не войдёт
      # Отключаем то, что на роутере не нужно
      X11Forwarding = false;
      AllowAgentForwarding = false;
      AllowStreamLocalForwarding = false;
      # Защита от перебора и «висящих» сессий
      MaxAuthTries = 3;
      LoginGraceTime = 30;
      ClientAliveInterval = 60;
      ClientAliveCountMax = 3;
    };
  };

  # Ключи кладутся в /etc/ssh/authorized_keys.d/<user> (управляется Nix).
  users.users.${cfg.adminUser}.openssh.authorizedKeys.keys = cfg.ssh.authorizedKeys;
}
