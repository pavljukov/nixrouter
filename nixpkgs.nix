# Закреплённая версия nixpkgs: один конкретный выпуск канала nixos-26.11.
#
# Пока этот файл не изменён, сборка всегда берёт одни и те же пакеты,
# поэтому `nixos-rebuild` предсказуем. Обновление — только осознанно:
#   ./update-nixpkgs.sh        # подставит свежий выпуск канала и его хеш
#   sudo nixos-rebuild build   # собрать, посмотреть разницу, затем switch
#
# Берётся именно выпуск канала (releases.nixos.org), а не произвольный
# коммит GitHub: канал обновляется только после прохождения тестов Hydra.
builtins.fetchTarball {
  url = "https://releases.nixos.org/nixos/26.11/nixos-26.11.3221.1fbe61b5b277/nixexprs.tar.xz";
  sha256 = "1niikf4381q610xlrx1p8bv2yqjyrnwf2ck0307p3apnygks51r8";
}
