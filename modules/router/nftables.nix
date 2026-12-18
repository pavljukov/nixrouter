# Firewall и NAT на nftables. Одна семья `inet` обслуживает и IPv4, и IPv6.
#
# Политика:
#   input   (пакеты К роутеру): по умолчанию drop.
#           Внутренние интерфейсы (LAN, wg0) — SSH, DNS, DHCP.
#           WAN — только ответы DHCP, нужный ICMP/ICMPv6, WireGuard и SSH
#           из разрешённых сетей (router.firewall.wanSshSources).
#   forward (пакеты ЧЕРЕЗ роутер): по умолчанию drop.
#           Внутренние -> WAN и внутренние <-> внутренние — разрешено.
#           WAN -> внутрь — только ответы на исходящие соединения и явные
#           пробросы портов (router.firewall.portForwards).
#   nat:    маскарадинг IPv4 на WAN; перехват всего DNS из LAN на роутер.
#
# Текущий ruleset: sudo nft list ruleset
# Счётчики дропов: sudo nft list chain inet filter forward
# Ruleset проверяется `nft -c` при сборке — синтаксическая ошибка не дойдёт
# до роутера.
{
  config,
  lib,
  ...
}:
let
  cfg = config.router;
  fw = cfg.firewall;
  rl = import ./lib.nix { inherit lib cfg; };

  # Имена интерфейсов в кавычках для nft
  wan = ''"${cfg.wan.interface}"'';
  lan = ''"${cfg.lan.interface}"'';
  # Список -> анонимное множество nft: [ 22 53 ] -> "{ 22, 53 }"
  set = xs: "{ ${lib.concatMapStringsSep ", " toString xs} }";
  quoted = xs: set (map (x: ''"${x}"'') xs);
  internal = quoted rl.internalInterfaces;
  offload = cfg.tuning.flowOffload;

  # Разделяем источники SSH на IPv4 и IPv6 (разные селекторы ip/ip6)
  isV6 = lib.hasInfix ":";
  sshV4 = lib.filter (s: !isV6 s) fw.wanSshSources;
  sshV6 = lib.filter isV6 fw.wanSshSources;

  # Пробросы портов -> правила DNAT
  fwdDnat = lib.concatMapStringsSep "\n" (
    f:
    "iifname ${wan} ${f.proto} dport ${toString f.port} dnat ip to ${f.to}:${
      toString (if f.toPort == null then f.port else f.toPort)
    }"
  ) fw.portForwards;
in
{
  networking.nftables = {
    # При применении удалить ВСЕ таблицы (в т.ч. оставленные другими
    # программами) — ruleset всегда ровно такой, как в git
    flushRuleset = true;
    # Проверка ruleset при сборке идёт в «песочнице» без наших сетевых карт:
    # убираем список устройств flowtable, остальное проверяется как есть
    preCheckRuleset = lib.optionalString offload ''
      sed -i '/devices = {/d' ruleset.conf
    '';
    tables = {
      filter = {
        family = "inet";
        content = ''
          ${lib.optionalString offload ''
            # Fast path (router.tuning.flowOffload, см. tuning.nix): установленные
            # соединения между WAN и LAN пересылаются прямо с ingress-хука
            flowtable fastpath {
              hook ingress priority filter;
              devices = { ${wan}, ${lan} };
            }
          ''}

          chain prerouting_raw {
            type filter hook prerouting priority raw; policy accept;
            # Мягкая проверка обратного пути (loose rp_filter): с WAN отбрасываем
            # пакеты с адресом источника, до которого вообще нет маршрута
            # (подделанные/bogon). Мягкий режим совместим с PBR.
            iifname ${wan} fib saddr oif missing counter drop
          }

          chain input {
            type filter hook input priority filter; policy drop;

            # Ответы на наши соединения — пропускаем, мусор — отбрасываем
            ct state vmap { established : accept, related : accept, invalid : drop }
            iif lo accept

            # ICMP: только нужные типы, ping с ограничением частоты.
            # Для IPv6 без neighbor discovery / RA сеть не работает.
            ip protocol icmp icmp type { destination-unreachable, time-exceeded, parameter-problem } accept
            ip protocol icmp icmp type echo-request limit rate 10/second accept
            meta l4proto ipv6-icmp icmpv6 type { destination-unreachable, packet-too-big, time-exceeded, parameter-problem, nd-router-advert, nd-neighbor-solicit, nd-neighbor-advert, nd-router-solicit, mld-listener-query, mld-listener-report, mld2-listener-report } accept
            meta l4proto ipv6-icmp icmpv6 type echo-request limit rate 10/second accept

            # Сервисы роутера для внутренних сетей (router.firewall.lan*Ports)
            iifname ${internal} tcp dport ${set fw.lanTCPPorts} accept
            iifname ${internal} udp dport ${set fw.lanUDPPorts} accept

            # WAN: ответы DHCP-сервера провайдера (v4 и v6)
            iifname ${wan} udp dport 68 udp sport 67 accept
            iifname ${wan} ip6 saddr fe80::/10 udp dport 546 udp sport 547 accept
            # WAN: SSH только из разрешённых сетей, не более 10 новых соединений в минуту
            ${lib.optionalString (sshV4 != [ ]) ''
              iifname ${wan} ip saddr ${set sshV4} tcp dport 22 ct state new limit rate 10/minute burst 20 packets accept
            ''}
            ${lib.optionalString (sshV6 != [ ]) ''
              iifname ${wan} ip6 saddr ${set sshV6} tcp dport 22 ct state new limit rate 10/minute burst 20 packets accept
            ''}
            # WAN: WireGuard (без валидного ключа пира WireGuard молчит)
            ${lib.optionalString cfg.wireguard.enable ''
              iifname ${wan} udp dport ${toString cfg.wireguard.listenPort} accept
            ''}
            # Дополнительные правила хоста (router.firewall.extraInputRules)
            ${fw.extraInputRules}
          }

          chain forward {
            type filter hook forward priority filter; policy drop;

            # Подгонять TCP MSS под MTU маршрута (PPPoE, туннели) — иначе
            # «зависают» некоторые сайты
            tcp flags syn tcp option maxseg size set rt mtu

            # Установленные TCP/UDP-соединения — в fast path; дальнейшие пакеты
            # этих соединений пойдут в обход цепочек (уже разрешены)
            ${lib.optionalString offload "meta l4proto { tcp, udp } ct state established flow add @fastpath"}

            ct state vmap { established : accept, related : accept, invalid : drop }

            # Anti-spoofing: из LAN выпускаем только адреса LAN-подсети
            iifname ${lan} ip saddr != ${cfg.lan.ipv4.subnet} counter drop

            # ICMPv6, без которого не работает IPv6 (PMTU discovery и т.п.)
            meta l4proto ipv6-icmp icmpv6 type { destination-unreachable, packet-too-big, time-exceeded, parameter-problem } accept
            meta l4proto ipv6-icmp icmpv6 type echo-request limit rate 50/second accept

            # Внутренние сети -> интернет и между собой
            iifname ${internal} oifname ${wan} accept
            iifname ${internal} oifname ${internal} accept

            # Входящие соединения, прошедшие DNAT (проброс портов в nat-таблице)
            iifname ${wan} ct status dnat accept
            # Дополнительные правила хоста (router.firewall.extraForwardRules)
            ${fw.extraForwardRules}
          }

          chain output {
            # Исходящий трафик самого роутера не ограничиваем
            type filter hook output priority filter; policy accept;
          }
        '';
      };

      nat = {
        family = "inet";
        content = ''
          chain prerouting {
            type nat hook prerouting priority dstnat; policy accept;
            ${lib.optionalString cfg.dns.redirectLan ''
              # Любой DNS-запрос из LAN (даже на 8.8.8.8) отвечает dnsmasq роутера —
              # блок-лист нельзя обойти, прописав другой DNS (DoH/DoT так не ловятся)
              iifname ${internal} meta l4proto { tcp, udp } th dport 53 redirect to :53
            ''}
            # Пробросы портов
            ${fwdDnat}
          }

          chain postrouting {
            type nat hook postrouting priority srcnat; policy accept;
            # NAT: всё, что уходит в WAN по IPv4, получает адрес WAN.
            # IPv6 не NAT'им — у клиентов глобальные адреса.
            oifname ${wan} meta nfproto ipv4 masquerade
          }
        '';
      };

      # Метки (fwmark) для Policy-Based Routing — таблица создаётся, только
      # если router.pbr.markRules не пуст
      mangle = lib.mkIf (cfg.pbr.markRules != "") {
        family = "inet";
        content = ''
          chain prerouting {
            type filter hook prerouting priority mangle; policy accept;
            ${cfg.pbr.markRules}
          }
        '';
      };
    };
  };
}
