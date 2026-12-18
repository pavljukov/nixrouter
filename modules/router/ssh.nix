# Key-only SSH for the admin user. Reachability is decided by nftables
# (LAN always, WAN only from router.firewall.wanSshSources).
{ config, ... }:
let
  cfg = config.router;
in
{
  services.openssh = {
    enable = true;
    openFirewall = false;
    settings = {
      PermitRootLogin = "no";
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      AuthenticationMethods = "publickey";
      AllowUsers = [ cfg.adminUser ];
      X11Forwarding = false;
      AllowAgentForwarding = false;
      AllowStreamLocalForwarding = false;
      MaxAuthTries = 3;
      LoginGraceTime = 30;
      ClientAliveInterval = 60;
      ClientAliveCountMax = 3;
    };
  };

  users.users.${cfg.adminUser}.openssh.authorizedKeys.keys = cfg.ssh.authorizedKeys;
}
