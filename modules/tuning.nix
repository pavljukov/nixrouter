# Оптимизация под железо: Celeron N3160 (4 ядра), 2× Realtek RTL8168h (r8169).
#
# У RTL8168h одна очередь и одно прерывание на карту, поэтому:
#   - прерывание WAN — на ядро 0, LAN — на ядро 1;
#   - обработку пакетов (RPS) раскидываем на остальные ядра;
#   - flowtable в firewall.nix пропускает установленные соединения
#     в обход основных правил.
# Проверка: cat /proc/interrupts | grep enp
#           cat /sys/class/net/enp2s0/queues/rx-0/rps_cpus
{ lib, pkgs, ... }:
let
  r = import ../router.nix;
  # интерфейс → { ядро для IRQ; маска ядер для RPS (hex: e = 1,2,3; d = 0,2,3) }
  nics = {
    ${r.wan} = {
      irqCpu = 0;
      rpsCpus = "e";
    };
    ${r.lan} = {
      irqCpu = 1;
      rpsCpus = "d";
    };
  };
  devUnit = d: "sys-subsystem-net-devices-${d}.device";
in
{
  boot.kernel.sysctl = {
    "net.core.netdev_budget" = 600; # больше пакетов за один проход softirq
    "net.core.netdev_budget_usecs" = 4000;
    "net.core.netdev_max_backlog" = 4096;
    "net.core.rps_sock_flow_entries" = 32768; # RFS
  };

  # r8169 запрашивает прерывание только при поднятии интерфейса,
  # поэтому ждём флаг UP и лишь потом привязываем IRQ.
  systemd.services.nic-affinity = {
    description = "Pin NIC IRQs and configure RPS";
    wantedBy = [ "multi-user.target" ];
    after = [ "systemd-networkd.service" ] ++ map devUnit (lib.attrNames nics);
    wants = map devUnit (lib.attrNames nics);
    path = [
      pkgs.coreutils
      pkgs.gawk
    ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = lib.concatStrings (
      lib.mapAttrsToList (dev: n: ''
        for i in $(seq 120); do
          [ $(( $(cat /sys/class/net/${dev}/flags) & 1 )) -eq 1 ] && break
          sleep 1
        done
        for irq in $(awk '$NF == "${dev}" || $NF ~ /^${dev}-/ { sub(":", "", $1); print $1 }' /proc/interrupts); do
          echo ${toString n.irqCpu} > /proc/irq/$irq/smp_affinity_list
          echo "${dev}: irq $irq -> cpu ${toString n.irqCpu}"
        done
        for q in /sys/class/net/${dev}/queues/rx-*; do
          echo ${n.rpsCpus} > $q/rps_cpus
          echo 4096 > $q/rps_flow_cnt
        done
        echo "${dev}: rps_cpus=${n.rpsCpus}"
      '') nics
    );
  };

  # Максимальная частота CPU всегда: задержки важнее экономии пары ватт.
  powerManagement.cpuFreqGovernor = "performance";

  # Аппаратный watchdog: если система зависнет, плата перезагрузится сама.
  systemd.settings.Manager = {
    RuntimeWatchdogSec = "30s";
    RebootWatchdogSec = "10min";
  };
}
