# Firewall и NAT: nftables, одна таблица `inet router` для IPv4 и IPv6.
#
# Правила ниже — почти дословно то, что покажет `sudo nft list ruleset`.
# Политика: всё, что не разрешено явно, отбрасывается (input и forward).
#   LAN, WireGuard → роутер: SSH, DNS, DHCP;   → интернет: всё.
#   Интернет → роутер: только SSH с адресов sshFrom и WireGuard.
#   Интернет → LAN: только проброшенные порты (portForwards в router.nix).
#
# Проверка: sudo nft list ruleset
#           sudo nft list chain inet router input     (со счётчиками)
#           sudo conntrack -L
{ lib, ... }:
let
  r = import ../router.nix;
  # Списки для nftables: { a, b, c }
  set = xs: "{ ${lib.concatStringsSep ", " xs} }";
  quote = x: ''"${x}"'';
  wan = quote r.wan;
  lan = quote r.lan;
  internal = set (
    map quote [
      r.lan
      r.wg.interface
    ]
  );
  isV6 = lib.hasInfix ":";
  sshV4 = lib.filter (a: !isV6 a) r.sshFrom;
  sshV6 = lib.filter isV6 r.sshFrom;

  dnat =
    f:
    "iifname ${wan} ${f.proto} dport ${toString f.port} dnat ip to ${f.to}:${toString (f.toPort or f.port)}";
in
{
  networking.nftables = {
    enable = true;
    flushRuleset = true; # при применении правила заменяются целиком

    # Проверка синтаксиса при сборке идёт в песочнице без сетевых карт,
    # поэтому строку с интерфейсами flowtable для проверки убираем.
    preCheckRuleset = ''
      sed -i '/devices = {/d' ruleset.conf
    '';

    ruleset = ''
      table inet router {
        # Быстрый путь: пакеты уже установленных соединений между WAN и LAN
        # идут в обход остальных правил (заметно разгружает слабый CPU).
        flowtable fastpath {
          hook ingress priority filter
          devices = { ${wan}, ${lan} }
        }

        # Анти-спуфинг на WAN: отбросить пакеты с адресом источника,
        # к которому у роутера вообще нет маршрута (мягкая проверка,
        # не мешает policy routing).
        chain prerouting_raw {
          type filter hook prerouting priority raw; policy accept;
          iifname ${wan} fib saddr oif missing counter drop
        }

        # ---------- Трафик к самому роутеру ----------
        chain input {
          type filter hook input priority filter; policy drop;

          ct state vmap { established : accept, related : accept, invalid : drop }
          iif lo accept

          # ICMP: служебные сообщения нужны всегда, ping — с ограничением.
          ip protocol icmp icmp type { destination-unreachable, time-exceeded, parameter-problem } accept
          ip protocol icmp icmp type echo-request limit rate 10/second accept
          meta l4proto ipv6-icmp icmpv6 type { destination-unreachable, packet-too-big, time-exceeded, parameter-problem, nd-router-solicit, nd-router-advert, nd-neighbor-solicit, nd-neighbor-advert, mld-listener-query, mld-listener-report, mld2-listener-report } accept
          meta l4proto ipv6-icmp icmpv6 type echo-request limit rate 10/second accept

          # LAN и WireGuard: SSH, DNS, DHCP.
          iifname ${internal} tcp dport { 22, 53 } accept
          iifname ${internal} udp dport { 53, 67 } accept

          # WAN: ответы DHCP провайдера (v4 и v6).
          iifname ${wan} udp sport 67 udp dport 68 accept
          iifname ${wan} ip6 saddr fe80::/10 udp sport 547 udp dport 546 accept

          # WAN: SSH только с доверенных адресов, не чаще 10 новых в минуту.
          ${lib.optionalString (sshV4 != [ ])
            "iifname ${wan} ip saddr ${set sshV4} tcp dport 22 ct state new limit rate 10/minute burst 20 packets accept"
          }
          ${lib.optionalString (sshV6 != [ ])
            "iifname ${wan} ip6 saddr ${set sshV6} tcp dport 22 ct state new limit rate 10/minute burst 20 packets accept"
          }

          # WAN: WireGuard.
          iifname ${wan} udp dport ${toString r.wg.port} accept
        }

        # ---------- Транзитный трафик ----------
        chain forward {
          type filter hook forward priority filter; policy drop;

          # MSS под MTU маршрута (PPPoE, туннели).
          tcp flags syn tcp option maxseg size set rt mtu
          meta l4proto { tcp, udp } ct state established flow add @fastpath
          ct state vmap { established : accept, related : accept, invalid : drop }

          # Из LAN — только адреса своей подсети (защита от подделки).
          iifname ${lan} ip saddr != ${r.lanSubnet} counter drop

          meta l4proto ipv6-icmp icmpv6 type { destination-unreachable, packet-too-big, time-exceeded, parameter-problem } accept
          meta l4proto ipv6-icmp icmpv6 type echo-request limit rate 50/second accept

          iifname ${internal} oifname ${wan} accept # внутренние сети → интернет
          iifname ${internal} oifname ${internal} accept # LAN ↔ WireGuard
          iifname ${wan} ct status dnat accept # проброшенные порты
        }

        # ---------- NAT ----------
        chain dstnat {
          type nat hook prerouting priority dstnat; policy accept;

          # Любой DNS-запрос клиентов (на 8.8.8.8 и т.п.) — на dnsmasq роутера,
          # чтобы блокировка рекламы работала для всех.
          iifname ${internal} meta l4proto { tcp, udp } th dport 53 redirect to :53

          # Проброс портов (router.nix → portForwards).
          ${lib.concatMapStringsSep "\n    " dnat r.portForwards}
        }

        chain srcnat {
          type nat hook postrouting priority srcnat; policy accept;
          # IPv4 в интернет — под адресом WAN. IPv6 без NAT.
          oifname ${wan} meta nfproto ipv4 masquerade
        }
      }
    '';
  };
}
