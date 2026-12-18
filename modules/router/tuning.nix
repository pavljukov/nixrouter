# Производительность и надёжность под конкретное железо (router.tuning.*).
#
# Для слабых CPU с «простыми» сетевыми картами (одна очередь RX/TX, как
# Realtek RTL8111/8168) главное — не дать одному ядру захлебнуться:
#
#   * flowOffload — программный fast path nftables (flowtable): пакеты уже
#     установленных TCP/UDP-соединений пересылаются прямо с ingress-хука,
#     минуя маршрутизацию и цепочки firewall. Самый большой выигрыш на
#     слабом CPU. Сами правила firewall от этого не слабеют: в fast path
#     попадает только соединение, которое уже прошло forward-цепочку.
#   * nics.<if>.irqCpu — закрепить прерывание карты за ядром (иначе ядро
#     отправляет прерывания обеих карт на одно и то же ядро);
#   * nics.<if>.rpsCpus — RPS: обработку принятых пакетов (softirq)
#     раскидать по другим ядрам по хешу соединения. Для карт с одной
#     очередью это программная замена RSS;
#   * больший netdev_budget — больше пакетов за один проход softirq.
#
# Проверка:
#   sudo nft list flowtables
#   sudo conntrack -L | grep OFFLOAD        (соединения в fast path)
#   grep enp /proc/interrupts               (по какому ядру идут прерывания)
#   cat /sys/class/net/enp2s0/queues/rx-0/rps_cpus
#   systemctl status nic-affinity
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.router.tuning;
  inherit (lib) mkOption types;

  nicOpts = types.submodule {
    options = {
      irqCpu = mkOption {
        type = types.nullOr types.ints.unsigned;
        default = null;
        description = "Номер ядра CPU для прерываний этой карты.";
      };
      rpsCpus = mkOption {
        type = types.nullOr (types.strMatching "[0-9a-fA-F]+");
        default = null;
        example = "e";
        description = "Шестнадцатеричная маска ядер для RPS (e = ядра 1,2,3).";
      };
    };
  };

  # Скрипт применения affinity/RPS (идемпотентный, можно запускать повторно)
  affinityScript = pkgs.writeShellScript "nic-affinity" ''
    set -eu
    PATH=${pkgs.coreutils}/bin:$PATH
    ${lib.concatStrings (
      lib.mapAttrsToList (dev: nic: ''
        # Драйвер (например r8169) выделяет IRQ заново при поднятии интерфейса
        # (ip link set up), и привязка, сделанная раньше, теряется. Поэтому
        # ждём, пока networkd поднимет интерфейс (флаг IFF_UP), до 120 с.
        for i in $(seq 120); do
          [ $(( $(cat /sys/class/net/${dev}/flags) & 1 )) -eq 1 ] && break
          sleep 1
        done
        ${lib.optionalString (nic.irqCpu != null) ''
          # все IRQ, принадлежащие ${dev}, — на ядро ${toString nic.irqCpu}
          for irq in $(${pkgs.gawk}/bin/awk '$NF == "${dev}" || $NF ~ /^${dev}-/ { sub(":", "", $1); print $1 }' /proc/interrupts); do
            echo ${toString nic.irqCpu} > /proc/irq/$irq/smp_affinity_list
            echo "${dev}: irq $irq -> cpu ${toString nic.irqCpu}"
          done
        ''}
        ${lib.optionalString (nic.rpsCpus != null) ''
          # RPS/RFS на всех RX-очередях ${dev}
          for q in /sys/class/net/${dev}/queues/rx-*; do
            echo ${nic.rpsCpus} > $q/rps_cpus
            echo 4096 > $q/rps_flow_cnt
          done
          echo "${dev}: rps_cpus=${nic.rpsCpus}"
        ''}
      '') cfg.nics
    )}
  '';
in
{
  options.router.tuning = {
    flowOffload = mkOption {
      type = types.bool;
      default = true;
      description = "Программный fast path nftables (flowtable) для WAN и LAN.";
    };
    nics = mkOption {
      type = types.attrsOf nicOpts;
      default = { };
      description = "Привязка прерываний и RPS для сетевых карт.";
    };
    cpuGovernor = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "performance";
      description = "cpufreq governor (null — оставить по умолчанию).";
    };
    watchdog = mkOption {
      type = types.bool;
      default = false;
      description = "Аппаратный watchdog: если система зависнет, плата перезагрузится сама.";
    };
  };

  config = lib.mkMerge [
    {
      boot.kernel.sysctl = {
        # Сколько пакетов/микросекунд softirq обрабатывает за один проход
        # (по умолчанию 300 / 2000) — меньше «ksoftirqd на 100%» под нагрузкой
        "net.core.netdev_budget" = 600;
        "net.core.netdev_budget_usecs" = 4000;
        # Очередь пакетов на ядро для RPS (по умолчанию 1000)
        "net.core.netdev_max_backlog" = 4096;
        # RFS: таблица «соединение -> ядро приложения» (для трафика самого роутера)
        "net.core.rps_sock_flow_entries" = 32768;
      };
    }

    (lib.mkIf (cfg.nics != { }) {
      systemd.services.nic-affinity = {
        description = "Pin NIC IRQs and configure RPS";
        wantedBy = [ "multi-user.target" ];
        # После networkd: он поднимает интерфейсы, а с ними драйвер выделяет IRQ.
        # Если интерфейс переподнимали вручную — systemctl restart nic-affinity
        after = [
          "systemd-networkd.service"
        ]
        ++ map (d: "sys-subsystem-net-devices-${d}.device") (lib.attrNames cfg.nics);
        wants = map (d: "sys-subsystem-net-devices-${d}.device") (lib.attrNames cfg.nics);
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = affinityScript;
        };
      };
    })

    (lib.mkIf (cfg.cpuGovernor != null) {
      powerManagement.cpuFreqGovernor = cfg.cpuGovernor;
    })

    (lib.mkIf cfg.watchdog {
      # systemd «пинает» /dev/watchdog каждые 15 с; если PID 1 завис на 30 с —
      # плата перезагружается. Зависшая перезагрузка — принудительный сброс через 10 мин.
      systemd.settings.Manager = {
        RuntimeWatchdogSec = "30s";
        RebootWatchdogSec = "10min";
      };
    })
  ];
}
