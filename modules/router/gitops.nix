# GitOps (pull-модель): роутер сам периодически применяет конфигурацию из
# ветки main на GitHub, строго по закоммиченному flake.lock (без обновления
# зависимостей). Никогда сам не перезагружается — новое ядро/initrd вступит
# в силу при ручной перезагрузке.
#
# Цикл изменения: правка -> commit -> push -> CI (nix flake check) зелёный ->
# в ~04:00 роутер применяет. Немедленно: sudo systemctl start nixos-upgrade
#
# Диагностика: systemctl list-timers nixos-upgrade.timer
#              journalctl -u nixos-upgrade
{ config, lib, ... }:
let
  cfg = config.router.gitops;
in
{
  config = lib.mkIf cfg.enable {
    system.autoUpgrade = {
      enable = true;
      flake = cfg.flake; # например github:owner/repo#host
      operation = "switch"; # применить сразу (не только к следующей загрузке)
      dates = cfg.dates;
      randomizedDelaySec = "15min";
      allowReboot = false;
      persistent = true; # если роутер был выключен в 04:00 — выполнить при включении
    };
  };
}
