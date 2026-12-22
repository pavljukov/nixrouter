# Динамическая маршрутизация: BIRD (версия 3 — по умолчанию в NixOS 26.11).
#
# Сейчас BIRD запущен с «пустой» конфигурацией: видит интерфейсы и
# таблицу маршрутов ядра, но ничего не принимает и не экспортирует.
# Чтобы включить OSPF или BGP — раскомментировать нужный блок ниже,
# открыть порт в firewall.nix и сделать `sudo nixos-rebuild switch`.
# Синтаксис проверяется при сборке (bird -p), ошибка не попадёт на роутер.
#
#   Состояние:  sudo birdc show protocols
#   Маршруты:   sudo birdc show route
{ ... }:
let
  r = import ../router.nix;
in
{
  services.bird = {
    enable = true;
    config = ''
      router id ${r.lanAddress};
      log syslog all;

      # Отслеживание интерфейсов.
      protocol device {
        scan time 10;
      }

      # Синхронизация с таблицей маршрутов ядра.
      # export none: пока ни один маршрут из BIRD не попадает в ядро.
      # Для работы протоколов заменить на export all (или фильтр).
      protocol kernel kernel4 {
        ipv4 { import none; export none; };
        merge paths on;
      }
      protocol kernel kernel6 {
        ipv6 { import none; export none; };
        merge paths on;
      }

      # --- Пример: OSPF через WireGuard (firewall: ip protocol ospf accept) ---
      # protocol ospf v2 ospf4 {
      #   ipv4 { import all; export none; };
      #   area 0 {
      #     interface "${r.wg.interface}" { type ptp; cost 10; };
      #     interface "${r.lan}" { stub yes; };
      #   };
      # }

      # --- Пример: BGP с соседом (firewall: tcp dport 179 от соседа) ---
      # protocol bgp upstream {
      #   local as 65001;
      #   neighbor 10.100.0.2 as 65002;
      #   ipv4 {
      #     import filter { if net ~ [ 10.0.0.0/8+ ] then accept; reject; };
      #     export filter { if net = ${r.lanSubnet} then accept; reject; };
      #   };
      # }
      # protocol static announce4 {
      #   ipv4;
      #   route ${r.lanSubnet} unreachable;
      # }
    '';
  };
}
