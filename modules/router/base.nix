{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
{
  nix = {
    settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      auto-optimise-store = true;
      trusted-users = [ "root" ];
      allowed-users = [ "@wheel" ];
    };
    gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 30d";
    };
    # The flake is the only source of truth: no channels, NIX_PATH follows the lock.
    channel.enable = false;
    registry.nixpkgs.flake = inputs.nixpkgs;
    nixPath = [ "nixpkgs=${inputs.nixpkgs}" ];
  };

  boot.loader = {
    systemd-boot = {
      enable = true;
      configurationLimit = 10;
      editor = false;
    };
    efi.canTouchEfiVariables = true;
  };

  time.timeZone = lib.mkDefault "Europe/Moscow";
  i18n.defaultLocale = "en_US.UTF-8";

  users.users.${config.router.adminUser} = {
    isNormalUser = true;
    extraGroups = [ "wheel" ];
  };
  security.sudo = {
    execWheelOnly = true;
    wheelNeedsPassword = false;
  };

  services.journald.settings.Journal.SystemMaxUse = "500M";

  environment.systemPackages = with pkgs; [
    git
    htop
    iftop
    micro
    tcpdump
    ethtool
    dnsutils
    mtr
    conntrack-tools
    iperf3
    sops
    age
    ssh-to-age
    wireguard-tools
  ];

  # No GUI, no docs, no surprises.
  documentation.nixos.enable = false;
  xdg.sounds.enable = false;
  fonts.fontconfig.enable = false;
}
