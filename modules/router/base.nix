# Базовая система: Nix, загрузчик, администратор, утилиты диагностики.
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
      # Flakes и новая CLI `nix ...`
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      # Дедупликация одинаковых файлов в /nix/store (экономит место)
      auto-optimise-store = true;
      # Управлять nix-daemon может только root; пользоваться — группа wheel
      trusted-users = [ "root" ];
      allowed-users = [ "@wheel" ];
    };
    # Раз в неделю удалять поколения системы старше 30 дней
    # (последние поколения для отката остаются).
    gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 30d";
    };
    # Единственный источник правды — flake. Каналы выключены, а `nixpkgs`
    # в nix-shell / nix run указывает на ту же ревизию, что в flake.lock.
    channel.enable = false;
    registry.nixpkgs.flake = inputs.nixpkgs;
    nixPath = [ "nixpkgs=${inputs.nixpkgs}" ];
  };

  boot.loader = {
    systemd-boot = {
      enable = true;
      # Последние 10 поколений в меню загрузки — для отката, если новая
      # конфигурация не загрузилась.
      configurationLimit = 10;
      # Запрет правки параметров ядра в меню (иначе init=/bin/sh = root)
      editor = false;
    };
    efi.canTouchEfiVariables = true;
  };

  time.timeZone = lib.mkDefault "Europe/Moscow";
  i18n.defaultLocale = "en_US.UTF-8";

  # Администратор. Пароль (для локальной консоли) задаётся вручную `passwd`
  # и в конфигурации не хранится; SSH — только по ключу (ssh.nix).
  users.users.${config.router.adminUser} = {
    isNormalUser = true;
    extraGroups = [ "wheel" ];
  };
  security.sudo = {
    # sudo могут запускать только члены wheel
    execWheelOnly = true;
    # sudo без пароля: вход и так только по SSH-ключу
    wheelNeedsPassword = false;
  };

  # Ограничить размер журнала systemd
  services.journald.settings.Journal.SystemMaxUse = "500M";

  # Утилиты для диагностики сети и работы с секретами
  environment.systemPackages = with pkgs; [
    git
    htop
    iftop # трафик по соединениям
    micro # простой редактор
    tcpdump # захват пакетов
    ethtool # параметры сетевых карт
    dnsutils # dig, nslookup
    mtr # traceroute + ping
    conntrack-tools # таблица соединений NAT/firewall
    iperf3 # замер пропускной способности
    sops # редактирование секретов
    age
    ssh-to-age
    wireguard-tools # wg, wg genkey
  ];

  # Минимализм: роутеру не нужны документация, звуки и шрифты
  documentation.nixos.enable = false;
  xdg.sounds.enable = false;
  fonts.fontconfig.enable = false;
}
