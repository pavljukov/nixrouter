# Основная конфигурация NixRouter: система, пользователи, SSH, Nix.
# Сетевые функции разнесены по ./modules, параметры сети — в ./router.nix.
{ pkgs, ... }:
let
  r = import ./router.nix;
in
{
  imports = [
    ./hardware-configuration.nix
    ./modules/network.nix # systemd-networkd: WAN, LAN, IPv6, sysctl
    ./modules/firewall.nix # nftables: firewall, NAT, проброс портов
    ./modules/dnsmasq.nix # DNS + DHCP
    ./modules/adblock.nix # блокировка рекламы через DNS
    ./modules/wireguard.nix # VPN
    ./modules/bird.nix # динамическая маршрутизация
    ./modules/tuning.nix # оптимизация под железо
  ];

  networking.hostName = "nixrouter";
  time.timeZone = "Europe/Moscow";
  i18n.defaultLocale = "en_US.UTF-8";

  # ---------- Загрузка ----------
  boot.loader = {
    systemd-boot = {
      enable = true;
      configurationLimit = 10; # пунктов в меню загрузки (= доступных откатов)
      editor = false; # запрет правки параметров ядра в меню загрузки
    };
    efi.canTouchEfiVariables = true;
  };

  # ---------- Nix ----------
  nix = {
    channel.enable = false; # каналов нет: версия nixpkgs задана в ./nixpkgs.nix
    # <nixpkgs> для nix-shell / nix-instantiate — та же закреплённая версия.
    nixPath = [ "nixpkgs=${import ./nixpkgs.nix}" ];
    settings = {
      auto-optimise-store = true; # одинаковые файлы в /nix/store — жёсткими ссылками
      allowed-users = [ "@wheel" ];
    };
    gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 30d";
    };
  };

  # ---------- Пользователи ----------
  users.users.${r.adminUser} = {
    isNormalUser = true;
    extraGroups = [ "wheel" ];
    openssh.authorizedKeys.keys = r.sshKeys;
  };
  security.sudo = {
    execWheelOnly = true;
    wheelNeedsPassword = false; # вход только по ключу, пароля у пользователя нет
  };

  # ---------- SSH ----------
  # Доступ по сети ограничивает firewall (см. sshFrom в router.nix).
  services.openssh = {
    enable = true;
    openFirewall = false;
    settings = {
      PermitRootLogin = "no";
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      AllowUsers = [ r.adminUser ];
      X11Forwarding = false;
      MaxAuthTries = 3;
      LoginGraceTime = 30;
    };
  };

  # ---------- Прочее ----------
  services.journald.settings.Journal.SystemMaxUse = "500M";

  environment.systemPackages = with pkgs; [
    git # история конфигурации в /etc/nixos
    nvd # разница между поколениями системы
    htop
    micro # простой редактор
    tcpdump
    ethtool
    dnsutils # dig
    mtr
    iperf3
    conntrack-tools # таблица NAT/соединений
    wireguard-tools # wg show
  ];

  documentation.nixos.enable = false;
  fonts.fontconfig.enable = false;

  hardware.enableRedistributableFirmware = true; # прошивки сетевых карт Realtek
  hardware.cpu.intel.updateMicrocode = true;
  fileSystems."/".options = [ "noatime" ];

  # Версия, с которой система была установлена. Не менять при обновлениях.
  system.stateVersion = "26.11";
}
