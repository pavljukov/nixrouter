# BIRD 2 — демон динамической маршрутизации (BGP, OSPF, ...).
# Здесь только каркас: протоколы device/direct/kernel с пустой политикой —
# в таблицу маршрутов ядра ничего не попадает, пока фильтр явно не разрешит.
#
# Сессии (BGP, OSPF) добавляются в router.bird.extraConfig, а их порты
# открываются в router.firewall.extraInputRules, например:
#   iifname "wg0" ip saddr 10.100.0.2 tcp dport 179 accept
#
# Диагностика: sudo birdc show protocols; sudo birdc show route
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.router.bird;
in
{
  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.routerId != null;
        message = "router.bird.routerId must be set when BIRD is enabled.";
      }
    ];

    services.bird = {
      enable = true;
      # В NixOS по умолчанию bird3 — фиксируем BIRD 2
      package = pkgs.bird2;
      # Конфиг проверяется `bird -p` при сборке системы
      config = ''
        router id ${toString cfg.routerId};
        log syslog all;

        # Отслеживание интерфейсов
        protocol device { scan time 10; }
        # Подключённые сети
        protocol direct { ipv4; ipv6; }

        # Связь с таблицей маршрутов ядра. Пока ничего не экспортируем —
        # BIRD не изменит маршрутизацию, пока вы это явно не настроите.
        protocol kernel kernel4 {
          ipv4 { import none; export none; };
          merge paths on;
        }
        protocol kernel kernel6 {
          ipv6 { import none; export none; };
          merge paths on;
        }

        ${cfg.extraConfig}
      '';
    };
  };
}
