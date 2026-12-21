# Хост nixrouter: x86-64, два сетевых порта.
#   enp2s0 — WAN (провайдер, адрес по DHCP)
#   enp3s0 — LAN (домашняя сеть, здесь роутер раздаёт адреса и DNS)
#
# Это ЕДИНСТВЕННЫЙ файл с настройками конкретного хоста. Модули в
# modules/router/ содержат только логику и описание опций router.*
# (см. modules/router/options.nix). Почти любое изменение в работе
# роутера — это правка значений здесь, коммит и `nixos-rebuild switch`.
{ inputs, ... }:
{
  # Сгенерировано nixos-generate-config: диски, модули initrd, микрокод.
  imports = [ ./hardware-configuration.nix ];

  networking.hostName = "nixrouter";

  router = {
    # Администратор: вход по SSH-ключу, sudo без пароля.
    adminUser = "ipavlyukov";
    # Публичные SSH-ключи администратора. Вход по паролю отключён,
    # поэтому без ключа из этого списка на роутер не попасть.
    ssh.authorizedKeys = [
      "ecdsa-sha2-nistp521 AAAAE2VjZHNhLXNoYTItbmlzdHA1MjEAAAAIbmlzdHA1MjEAAACFBAFz9TxPEr+MKNtfsWfbyf+0FZ8qkcwGtZ7WxEow432MlZ3LdnwKN0XEAS/DQ9X+oKLc0i0/+jae+p+u7B5pw2w2EwGo6Ix2yy7u5+bUY5p53G8jUEJQ4mvRPHjwJ/4SPTh0aMAI2ksBBTztxSjiI2ZGzFU+HlvuOgW47qiOCzoe2o6fug== ivan.pavlyukov@MacBook-Air.local"
    ];

    # --- WAN -------------------------------------------------------------
    wan = {
      interface = "enp2s0";
      # Просим у DHCP провайдера всегда этот адрес — по нему мы ходим на
      # роутер по SSH. Если провайдер сменит сеть — убрать (null).
      requestAddress = "10.48.12.12";
    };

    # --- LAN -------------------------------------------------------------
    lan = {
      interface = "enp3s0";
      # Локальная DNS-зона: клиенты доступны как <имя>.lan
      domain = "lan";
      ipv4 = {
        address = "192.168.50.1"; # адрес роутера = шлюз и DNS для клиентов
        subnet = "192.168.50.0/24";
        # Динамический пул DHCP. Статические адреса (staticLeases) лучше
        # брать вне пула: 192.168.50.2 – .99
        dhcpRange = {
          start = "192.168.50.100";
          end = "192.168.50.249";
        };
      };
      # Случайный ULA-префикс (fd00::/8) — постоянная внутренняя IPv6-сеть,
      # не зависящая от провайдера. Роутер = ::1, он же IPv6 DNS.
      ipv6.ulaPrefix = "fde3:c957:c95:1::/64";
      # Резервации DHCP: устройство с этим MAC всегда получает этот IP и
      # имя в DNS (<name> и <name>.lan).
      staticLeases = [
        # { mac = "aa:bb:cc:dd:ee:ff"; ip = "192.168.50.10"; name = "nas"; }
      ];
    };

    # --- Блокировка рекламы на уровне DNS ---------------------------------
    dns.blocklist = {
      enable = true;
      # Списки доменов (flake input, см. flake.nix).
      sources = [ inputs.blocklist ];
      # Никогда не блокировать (если что-то сломалось из-за блок-листа):
      allow = [ ];
      # Дополнительно заблокировать (вместе со всеми поддоменами):
      deny = [ ];
    };

    # --- Firewall ----------------------------------------------------------
    firewall = {
      # Сеть провайдера — это доверенная офисная сеть, поэтому SSH с WAN
      # разрешён, но только из неё и из VPN администратора (10.48.13.0/24,
      # приходит через шлюз 10.48.12.1). Пустой список = SSH только из LAN/wg0.
      wanSshSources = [
        "10.48.12.0/24"
        "10.48.13.0/24"
      ];
      # Проброс портов с WAN на хост в LAN:
      portForwards = [
        # { proto = "tcp"; port = 8443; to = "192.168.50.10"; toPort = 443; }
      ];
    };

    # --- WireGuard (удалённый доступ в LAN) -------------------------------
    # Приватный ключ — в secrets/router.yaml (sops).
    # Публичный ключ роутера: 3t/RbjNKveXAnZ3jHQxATI97KZC86eC/ZSPSkcR5tgY=
    wireguard = {
      enable = true;
      address = [ "10.100.0.1/24" ];
      peers = [
        # { name = "laptop"; publicKey = "..."; allowedIPs = [ "10.100.0.2/32" ]; }
      ];
    };

    # --- Policy-Based Routing (пока не используется) ----------------------
    # Примеры — в docs/GUIDE.md, раздел «Policy-Based Routing».
    pbr = {
      tables = { };
      rules = [ ];
    };

    # --- BIRD 2 / BGP (выключено) -----------------------------------------
    bird.enable = false;

    # --- Оптимизация под железо -------------------------------------------
    # Celeron N3160 (Braswell, 4 ядра 1.6–2.24 ГГц, 6 Вт), 8 ГБ RAM, SATA SSD,
    # 2× Realtek RTL8168h (r8169, по одной очереди RX/TX, ring 256).
    # Без настройки прерывания обеих карт приходят на одно ядро.
    tuning = {
      flowOffload = true; # nftables fast path для установленных соединений
      nics = {
        # прерывание WAN — ядро 0, разбор пакетов (RPS) — ядра 1–3
        enp2s0 = {
          irqCpu = 0;
          rpsCpus = "e";
        };
        # прерывание LAN — ядро 1, RPS — ядра 0, 2, 3
        enp3s0 = {
          irqCpu = 1;
          rpsCpus = "d";
        };
      };
      # Фиксированная максимальная частота: меньше задержки обработки пакетов,
      # для 6-ваттного Celeron разница в потреблении ~1 Вт
      cpuGovernor = "performance";
      # Аппаратный watchdog iTCO_wdt: при зависании — автоматическая перезагрузка
      watchdog = true;
    };

    # --- GitOps ------------------------------------------------------------
    # Каждый день ~04:00 роутер сам скачивает main с GitHub и применяет его.
    # ВНИМАНИЕ: сломанный коммит применится автоматически — дожидайтесь
    # зелёного CI. Отключить: enable = false.
    gitops = {
      enable = true;
      flake = "github:pavljukov/nixrouter#nixrouter";
    };
  };

  # Прошивки (rtl8168h-2 для сетевых карт) и микрокод Intel — явно
  hardware.enableRedistributableFirmware = true;
  hardware.cpu.intel.updateMicrocode = true;

  # SSD: не писать время доступа при каждом чтении файла (fstrim.timer
  # для TRIM включён в NixOS по умолчанию)
  fileSystems."/".options = [ "noatime" ];

  # Версия NixOS, на которой система была установлена. НЕ менять при
  # обновлениях — от неё зависят форматы данных некоторых сервисов.
  system.stateVersion = "26.11";
}
