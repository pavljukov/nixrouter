# Блокировка рекламы и трекеров на уровне DNS (для всех клиентов LAN и VPN).
#
# Список HaGeZi Multi PRO (~240 тыс. доменов) скачивается не при сборке,
# а на самом роутере: раз в неделю и через 2 минуты после загрузки.
# Новый список проверяется (не пустой, dnsmasq его принимает) и только потом
# заменяет старый. Если скачать не удалось, работает предыдущий список.
#
#   Обновить сейчас:  sudo systemctl start adblock-update
#   Журнал:           journalctl -u adblock-update
#   Проверка:         dig @127.0.0.1 google-analytics.com   → NXDOMAIN
#   Отключить:        adblock.enable = false в router.nix
{
  lib,
  pkgs,
  ...
}:
let
  r = import ../router.nix;
  a = r.adblock;
  dir = "/var/lib/dnsmasq/adblock";
  allowFile = pkgs.writeText "adblock-allow" (lib.concatLines a.allow);
in
{
  config = lib.mkIf a.enable {
    services.dnsmasq.settings = {
      # Все *.conf из каталога со скачанным списком.
      conf-dir = "${dir},*.conf";
      # deny: заблокировать дополнительно; allow: разблокировать домен и поддомены.
      local = map (d: "/${d}/") a.deny;
      server = map (d: "/${d}/#") a.allow;
    };

    systemd.tmpfiles.rules = [ "d ${dir} 0755 root root -" ];

    systemd.services.adblock-update = {
      description = "Download DNS blocklist for dnsmasq";
      wants = [ "network-online.target" ];
      after = [
        "network-online.target"
        "dnsmasq.service"
      ];
      path = with pkgs; [
        curl
        gawk
        gnugrep
        coreutils
        diffutils
        dnsmasq
      ];
      serviceConfig = {
        Type = "oneshot";
        PrivateTmp = true;
        NoNewPrivileges = true;
      };
      script = ''
        set -euo pipefail
        curl -fsSL --retry 3 --max-time 120 -o /tmp/list.txt '${a.url}'

        # Строки вида "*.example.com" / "example.com" → local=/example.com/
        tr -d '\r' < /tmp/list.txt | tr 'A-Z' 'a-z' \
          | awk '!/^[[:space:]]*(#|!|$)/ { sub(/^\*\./, "", $1); print $1 }' \
          | grep -E '^[a-z0-9_.-]+\.[a-z0-9-]+$' \
          | grep -vxFf ${allowFile} \
          | sort -u \
          | awk '{ print "local=/" $1 "/" }' > /tmp/blocklist.conf

        count=$(wc -l < /tmp/blocklist.conf)
        if [ "$count" -lt 10000 ]; then
          echo "list too small ($count domains), keeping the old one" >&2
          exit 1
        fi
        dnsmasq --test --conf-file=/tmp/blocklist.conf

        if cmp -s /tmp/blocklist.conf ${dir}/blocklist.conf; then
          echo "blocklist unchanged ($count domains)"
          exit 0
        fi
        install -m 0644 /tmp/blocklist.conf ${dir}/blocklist.conf.new
        mv ${dir}/blocklist.conf.new ${dir}/blocklist.conf
        systemctl restart dnsmasq.service
        echo "blocklist updated: $count domains"
      '';
    };

    systemd.timers.adblock-update = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "2min";
        OnCalendar = "weekly";
        RandomizedDelaySec = "1h";
        Persistent = true;
      };
    };
  };
}
