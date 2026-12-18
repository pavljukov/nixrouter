# Блокировка рекламы, трекеров и вредоносных доменов на уровне DNS.
#
# Как работает: при сборке системы списки доменов (flake inputs) превращаются
# в конфиг dnsmasq вида `local=/домен/` — на такой домен и ВСЕ его поддомены
# dnsmasq отвечает NXDOMAIN («не существует»). Allow-лист превращается в
# `server=/домен/#` — эти имена всегда резолвятся обычным образом, даже если
# родительский домен заблокирован.
#
# Плюсы такого подхода: блок-лист — часть системы (воспроизводимо, видно в
# git через flake.lock, откатывается вместе с системой), нет скриптов
# обновления по cron, ничего не скачивается на роутере в рантайме.
#
# Проверка: dig mc.yandex.ru @127.0.0.1   -> status: NXDOMAIN
{
  config,
  lib,
  pkgs,
  ...
}:
let
  bl = config.router.dns.blocklist;

  denyFile = pkgs.writeText "blocklist-deny.txt" (lib.concatLines bl.deny);
  allowFile = pkgs.writeText "blocklist-allow.txt" (lib.concatLines bl.allow);

  blocklistConf =
    pkgs.runCommand "dnsmasq-blocklist.conf"
      {
        sources = bl.sources;
        nativeBuildInputs = [ pkgs.gawk ];
      }
      ''
        # 1. все списки + deny; убрать \r, привести к нижнему регистру
        # 2. выкинуть комментарии/пустые строки, срезать префикс "*."
        # 3. оставить только корректные доменные имена
        # 4. убрать allow-лист, отсортировать, убрать дубли
        # 5. каждую строку -> local=/домен/
        cat $sources ${denyFile} \
          | tr -d '\r' | tr 'A-Z' 'a-z' \
          | awk '!/^[[:space:]]*(#|!|$)/ { sub(/^\*\./, "", $1); print $1 }' \
          | grep -E '^[a-z0-9_.-]+\.[a-z0-9-]+$' \
          | grep -vxFf ${allowFile} \
          | sort -u \
          | awk '{ print "local=/" $1 "/" }' > $out
        # Allow-лист: резолвить через обычные upstream-серверы, даже если
        # родительский домен заблокирован
        awk 'NF { print "server=/" $1 "/#" }' ${allowFile} >> $out
        echo "blocklist: $(grep -c '^local=' $out) domains" >&2
      '';
in
{
  config = lib.mkIf bl.enable {
    # Подключаем сгенерированный файл к dnsmasq
    services.dnsmasq.settings.conf-file = [ "${blocklistConf}" ];
  };
}
