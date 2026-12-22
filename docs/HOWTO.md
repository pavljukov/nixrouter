# Работа с NixOS на примере NixRouter

Практическое руководство: пакеты, службы, сеть, маршрутизация, firewall.
Все примеры — для этого репозитория (`/etc/nixos`) и выполняются на роутере.

Содержание:

1. [Как устроена NixOS](#1-как-устроена-nixos)
2. [Цикл изменения](#2-цикл-изменения)
3. [Пакеты](#3-пакеты)
4. [Опции и службы](#4-опции-и-службы)
5. [Сеть](#5-сеть)
6. [Маршрутизация](#6-маршрутизация)
7. [DNS и DHCP](#7-dns-и-dhcp)
8. [Firewall и проброс портов](#8-firewall-и-проброс-портов)
9. [WireGuard](#9-wireguard)
10. [BIRD: OSPF и BGP](#10-bird-ospf-и-bgp)
11. [Временные изменения «руками»](#11-временные-изменения-руками)
12. [Поколения, откат, очистка](#12-поколения-откат-очистка)
13. [Шпаргалка](#13-шпаргалка)

---

## 1. Как устроена NixOS

- Система целиком описана в `/etc/nixos`. Файлы в `/etc` (`/etc/dnsmasq.conf`,
  юниты systemd, правила nftables) **генерируются** из этого описания —
  править их напрямую бесполезно: при следующей сборке они будут заменены.
- `nixos-rebuild` собирает новую систему в `/nix/store` и переключается на неё.
  Старая система остаётся там же — на неё можно откатиться за секунды.
- Пакеты не «устанавливаются» командой, а перечисляются в конфигурации.
  Удалили строку — пакет исчез из системы.
- Все версии пакетов определяются одним файлом `nixpkgs.nix`.

Где что в этом репозитории:

| Хочу изменить | Файл |
|---|---|
| адреса, DHCP, статические аренды, проброс портов, пиры VPN, доступ SSH | `router.nix` |
| пакеты, пользователи, SSH, Nix | `configuration.nix` |
| интерфейсы, маршруты, VLAN, sysctl | `modules/network.nix` |
| правила firewall и NAT | `modules/firewall.nix` |
| настройки DNS/DHCP | `modules/dnsmasq.nix` |
| OSPF/BGP | `modules/bird.nix` |

---

## 2. Цикл изменения

```bash
cd /etc/nixos
micro modules/firewall.nix
sudo nixos-rebuild build     # 1. собрать: синтаксис, типы, проверка nft/bird
sudo nixos-rebuild test      # 2. применить до перезагрузки
sudo nixos-rebuild switch    # 3. применить и сделать загрузочной
git diff && git commit -am "firewall: открыть 8080 из LAN" && git push
```

| Команда | Что делает |
|---|---|
| `build` | только собирает, результат — ссылка `./result` |
| `test` | переключает систему, загрузчик не трогает (reboot = возврат) |
| `switch` | переключает и делает текущей при загрузке |
| `boot` | только загрузчик, применится после перезагрузки |
| `switch --rollback` | вернуться на предыдущее поколение |

Ошибка в любом файле останавливает сборку на шаге `build`: работающая
система при этом не меняется. Сообщение об ошибке указывает файл и строку;
подробности — `--show-trace`.

Для изменений, которые могут отрезать SSH, используйте таймер отката
(README → «Безопасное изменение сети»).

---

## 3. Пакеты

### 3.1. Найти пакет

1. **https://search.nixos.org/packages** — выбрать канал **26.11**, ввести имя
   или назначение (`traceroute`, `bandwidth monitor`). Нужно имя атрибута
   (например `iperf3`, `dnsutils`), а не имя программы.
2. Узнать версию в нашей закреплённой версии nixpkgs:
   ```bash
   nix-instantiate --eval -E 'with import <nixpkgs> {}; lib.getVersion nmap'
   ```
3. Какой пакет даёт программу `dig`? Поиск на search.nixos.org по имени
   программы («Programs» в карточке пакета) — ответ `dnsutils`/`bind`.

### 3.2. Попробовать без установки

```bash
nix-shell -p nmap            # оболочка, где есть nmap; exit — и его нет
nix-shell -p nmap --run 'nmap -sn 192.168.50.0/24'
```

Пакет скачается в `/nix/store` и будет удалён очисткой мусора.

### 3.3. Установить насовсем

В `configuration.nix`, список `environment.systemPackages`:

```nix
environment.systemPackages = with pkgs; [
  git
  nvd
  nmap          # ← добавили
];
```

`sudo nixos-rebuild switch` — команда появится у всех пользователей.
Удаление — убрать строку и снова `switch`.

> Не используйте `nix-env -i`: такие пакеты живут вне конфигурации и не
> попадут ни в git, ни на новый роутер.

### 3.4. Программа как служба

Если у программы есть модуль NixOS (демон, конфиг, пользователь), ставить пакет
не нужно — включается служба (см. раздел 4). Пример: `services.vnstat.enable`.

### 3.5. Несвободные пакеты

```nix
nixpkgs.config.allowUnfreePredicate = pkg: builtins.elem (lib.getName pkg) [ "имя-пакета" ];
```

(в аргументы модуля добавить `lib`: `{ pkgs, lib, ... }:`).

---

## 4. Опции и службы

### 4.1. Найти опцию

**https://search.nixos.org/options** (канал 26.11): `services.vnstat`,
`systemd.network.networks`. В карточке — тип, значение по умолчанию, пример
и ссылка на исходник модуля.

### 4.2. Посмотреть текущее значение

Любая опция собранной конфигурации:

```bash
cd /etc/nixos
nix-instantiate --eval --strict --json system.nix -A config.services.dnsmasq.settings | jq
nix-instantiate --eval --strict system.nix -A config.networking.hostName
nix-instantiate --eval --strict --json system.nix -A config.environment.systemPackages --apply 'map (p: p.name)' | jq
```

Итоговые сгенерированные файлы:

```bash
systemctl cat dnsmasq                        # юнит и путь к конфигу
cat /etc/systemd/network/20-lan.network      # файлы networkd
sudo nft list ruleset                        # правила
```

### 4.3. Включить службу

Пример — статистика трафика по дням и месяцам (`vnstat`). В `configuration.nix`:

```nix
services.vnstat.enable = true;
```

`switch`, через несколько минут: `vnstat -i enp2s0 -d`.

Ещё примеры:

```nix
# Синхронизация времени chrony вместо systemd-timesyncd
services.chrony.enable = true;

# Метрики для Prometheus (порт 9100 откройте в firewall только для LAN)
services.prometheus.exporters.node = {
  enable = true;
  enabledCollectors = [ "systemd" ];
};
```

### 4.4. Своя служба и таймер

Ежедневная выгрузка таблицы аренд DHCP в журнал:

```nix
systemd.services.dhcp-report = {
  description = "Report DHCP leases";
  serviceConfig.Type = "oneshot";
  script = "cat /var/lib/dnsmasq/dnsmasq.leases";
};
systemd.timers.dhcp-report = {
  wantedBy = [ "timers.target" ];
  timerConfig.OnCalendar = "daily";
};
```

Проверка: `systemctl list-timers`, `journalctl -u dhcp-report`.

### 4.5. Если одна опция задана в двух местах

- Списки (`environment.systemPackages`, `services.dnsmasq.settings.server`)
  складываются.
- Обычные значения при конфликте дают ошибку сборки. Решения:
  `lib.mkForce значение` — моё значение главнее; `lib.mkDefault` — значение
  по умолчанию, которое можно переопределить.

---

## 5. Сеть

Сеть настраивает systemd-networkd, описание — `modules/network.nix`.
Каждый блок `systemd.network.networks."<имя>"` превращается в файл
`/etc/systemd/network/<имя>.network`; поля называются как в
`man systemd.network` (`[Network] DNS=` → `networkConfig.DNS`).

Диагностика:

```bash
networkctl                       # список интерфейсов и их состояние
networkctl status enp2s0         # адреса, шлюз, DHCP, ошибки
ip -br a; ip route; ip -6 route; ip rule
journalctl -u systemd-networkd -b
```

### 5.1. Изменить адрес LAN или диапазон DHCP

Только `router.nix`: `lanAddress`, `lanSubnet`, `dhcpStart`, `dhcpEnd`.
Остальные модули возьмут значения оттуда.

### 5.2. Добавить второй адрес на LAN

`modules/network.nix`, блок `20-lan`:

```nix
address = [
  "${r.lanAddress}/${toString r.lanPrefixLength}"
  "${r.lanUlaAddress}/64"
  "192.168.60.1/24"          # ← вторая подсеть в том же сегменте
];
```

Чтобы её клиенты ходили в интернет, поправьте анти-спуфинг в
`firewall.nix`: `ip saddr != { 192.168.50.0/24, 192.168.60.0/24 }`.

### 5.3. Статический адрес на WAN (вместо DHCP)

```nix
networks."10-wan" = {
  matchConfig.Name = r.wan;
  address = [ "203.0.113.10/24" ];
  routes = [ { Gateway = "203.0.113.1"; } ];
  networkConfig.IPv6AcceptRA = true;
  linkConfig.RequiredForOnline = "routable";
};
```

### 5.4. MTU и подмена MAC на WAN

```nix
networks."10-wan".linkConfig.MTUBytes = "1492";
```

MAC меняется файлом `.link` (применяется при появлении интерфейса — нужна
перезагрузка):

```nix
systemd.network.links."10-wan" = {
  matchConfig.OriginalName = r.wan;
  linkConfig.MACAddress = "02:11:22:33:44:55";
};
```

### 5.5. VLAN: изолированная гостевая сеть

Задача: VLAN 20 на порту LAN, сеть 192.168.20.0/24, гости ходят только в
интернет.

1. `modules/network.nix` — сам VLAN и его адрес:
   ```nix
   systemd.network.netdevs."25-guest" = {
     netdevConfig = { Name = "guest"; Kind = "vlan"; };
     vlanConfig.Id = 20;
   };
   systemd.network.networks."20-lan".vlan = [ "guest" ];
   systemd.network.networks."25-guest" = {
     matchConfig.Name = "guest";
     address = [ "192.168.20.1/24" ];
     networkConfig.ConfigureWithoutCarrier = true;
     linkConfig.RequiredForOnline = "no";
   };
   ```
2. `modules/dnsmasq.nix` — DHCP для гостей:
   ```nix
   interface = [ "lo" r.lan r.wg.interface "guest" ];
   dhcp-range = [
     "${r.lan},${r.dhcpStart},${r.dhcpEnd},${r.leaseTime}"
     "guest,192.168.20.100,192.168.20.249,2h"
   ];
   ```
   Шлюз и DNS для `guest` dnsmasq подставит сам (адрес интерфейса).
3. `modules/firewall.nix`:
   ```
   # input: гостям только DNS и DHCP
   iifname "guest" udp dport { 53, 67 } accept
   iifname "guest" tcp dport 53 accept
   # forward: только в интернет (в LAN — нет, policy drop)
   iifname "guest" oifname ${wan} accept
   ```
   и в цепочке `dstnat` добавить `"guest"` к перенаправлению DNS.
4. `sudo nixos-rebuild switch`, проверка: `networkctl status guest`.

### 5.6. PPPoE

Если провайдер требует PPPoE, WAN-интерфейсом станет `ppp0`:

```nix
services.pppd = {
  enable = true;
  peers.isp.config = ''
    plugin pppoe.so enp2s0
    name "логин"
    persist
    maxfail 0
    holdoff 5
    defaultroute
    noipdefault
    mtu 1492
  '';
};
```

Пароль — в `/etc/ppp/chap-secrets` (создать вручную, в git не класть).
В `router.nix` поставьте `wan = "ppp0"`, а `enp2s0` оставьте без адреса.

### 5.7. Мост: несколько портов в одной LAN

```nix
systemd.network.netdevs."15-br-lan".netdevConfig = { Name = "br-lan"; Kind = "bridge"; };
systemd.network.networks."15-lan-ports" = {
  matchConfig.Name = "enp3s0 enp4s0";
  networkConfig.Bridge = "br-lan";
};
```

В `router.nix` — `lan = "br-lan"`. Flowtable в `firewall.nix` работает с
физическими портами: перечислите их вместо моста.

---

## 6. Маршрутизация

Маршруты описываются в блоке нужного интерфейса (`routes = [ ... ]`) и
появляются/исчезают вместе с ним. Поля — из `man systemd.network`,
раздел `[Route]`.

### 6.1. Сеть за другим роутером в LAN

В LAN стоит роутер 192.168.50.2, за ним сеть 10.20.0.0/16.
`modules/network.nix`, блок `20-lan`:

```nix
routes = [
  { Destination = "10.20.0.0/16"; Gateway = "192.168.50.2"; }
];
```

Firewall: соединения **из** 10.20.0.0/16 придут на LAN с чужим адресом
источника — добавьте сеть в анти-спуфинг:

```
iifname ${lan} ip saddr != { ${r.lanSubnet}, 10.20.0.0/16 } counter drop
```

Проверка: `ip route get 10.20.1.1`.

### 6.2. Маршрут через шлюз провайдера к его внутренней сети

Блок `10-wan` (адрес шлюза DHCP знает сам, поэтому указывается явно):

```nix
routes = [ { Destination = "10.0.0.0/8"; Gateway = "10.48.12.1"; } ];
```

### 6.3. Запретить сеть (blackhole)

Трафик в сеть молча отбрасывается (`unreachable` — с ICMP-ответом):

```nix
routes = [ { Destination = "198.51.100.0/24"; Type = "blackhole"; } ];
```

### 6.4. Резервный канал (два WAN)

Второй провайдер на `enp4s0`, DHCP. Маршрут с большей метрикой используется,
только когда основного нет:

```nix
networks."11-wan2" = {
  matchConfig.Name = "enp4s0";
  networkConfig.DHCP = "ipv4";
  dhcpV4Config = { RouteMetric = 200; UseDNS = false; };
  linkConfig.RequiredForOnline = "no";
};
```

Это переключение «по линку» (кабель/DHCP). Если провайдер «жив», но
интернета нет, нужен скрипт проверки (ping → смена метрики).
В `firewall.nix` добавьте `masquerade` и разрешения для `enp4s0`.

### 6.5. Policy Based Routing: часть LAN — через VPN

Задача: клиенты 192.168.50.128/25 выходят в интернет через туннель `wg1`
(VPN-провайдер), остальные — напрямую.

1. Туннель `wg1` — отдельный netdev по образцу `modules/wireguard.nix`, у пира
   `AllowedIPs = [ "0.0.0.0/0" ]`. Маршруты по AllowedIPs networkd сам не
   ставит, поэтому main-таблица не меняется.
2. Отдельная таблица маршрутов 100 и правило выбора:
   ```nix
   networks."31-wg1" = {
     matchConfig.Name = "wg1";
     address = [ "10.66.0.2/32" ];
     routes = [ { Destination = "0.0.0.0/0"; Table = 100; } ];
   };
   networks."20-lan".routingPolicyRules = [
     # Локальные сети — по main, без маршрута по умолчанию
     { Table = "main"; SuppressPrefixLength = 0; Priority = 900; }
     # Остальное от этих клиентов — в таблицу 100
     { From = "192.168.50.128/25"; Table = 100; Priority = 1000; }
   ];
   # Kill switch: если туннель упал, не уходить напрямую
   networks."20-lan".routes = [
     { Destination = "0.0.0.0/0"; Table = 100; Type = "unreachable"; Metric = 9999; }
   ];
   ```
3. Firewall: разрешить `iifname ${lan} oifname "wg1" accept` в forward и
   `oifname "wg1" masquerade` в srcnat.
4. Проверка:
   ```bash
   ip rule
   ip route show table 100
   ip route get 1.1.1.1 from 192.168.50.200 iif enp3s0
   ```

### 6.6. PBR по типу трафика (метка пакета)

Например, только почтовый трафик (tcp/25) — через `wg1`. Метку ставит
nftables, маршрут выбирает правило `ip rule fwmark`.

`firewall.nix`, новая цепочка в таблице:

```
chain mark {
  type filter hook prerouting priority mangle; policy accept;
  iifname ${lan} tcp dport 25 meta mark set 1
}
```

`network.nix`:

```nix
networks."20-lan".routingPolicyRules = [
  { FirewallMark = 1; Table = 100; Priority = 1000; }
];
```

Таблица 100 — как в 6.5.

### 6.7. Динамическая маршрутизация

OSPF и BGP — раздел 10.

---

## 7. DNS и DHCP

### 7.1. Постоянный адрес клиенту

`router.nix`:

```nix
staticLeases = [
  { mac = "aa:bb:cc:dd:ee:ff"; ip = "192.168.50.10"; name = "nas"; }
];
```

Клиент получит адрес при следующем продлении аренды (или переподключении)
и будет доступен как `nas.lan`. MAC подключённых клиентов:
`cat /var/lib/dnsmasq/dnsmasq.leases`.

### 7.2. Своя DNS-запись

`modules/dnsmasq.nix`, `settings`:

```nix
address = [ "/printer.lan/192.168.50.20" ];      # имя → адрес
cname = [ "files.lan,nas.lan" ];                 # псевдоним
```

### 7.3. Отдельный DNS для зоны (корпоративная сеть через VPN)

```nix
server = r.dnsUpstream ++ [ "/corp.example.com/10.0.0.53" ];
```

Если ответы — частные адреса, разрешите их: `rebind-domain-ok = [ "/corp.example.com/" ];`.

### 7.4. Опции DHCP

```nix
dhcp-option = [
  "option:router,${r.lanAddress}"
  "option:dns-server,${r.lanAddress}"
  "option:domain-search,${r.domain}"
  "option:ntp-server,${r.lanAddress}"         # ← NTP
];
```

### 7.5. Блокировка рекламы

- Разблокировать сайт: `adblock.allow = [ "example.com" ];` в `router.nix`.
- Заблокировать дополнительно: `adblock.deny = [ "tiktok.com" ];`.
- Обновить список сейчас: `sudo systemctl start adblock-update`.
- Почему сайт не открывается: `dig @127.0.0.1 сайт` — NXDOMAIN значит
  «заблокирован»; `grep -F '/сайт/' /var/lib/dnsmasq/adblock/blocklist.conf`.

### 7.6. Журнал запросов (временно)

```nix
log-queries = true;
```

`journalctl -u dnsmasq -f`. Не оставляйте включённым надолго — объём журнала.

---

## 8. Firewall и проброс портов

Все правила — в `modules/firewall.nix`, одна таблица `inet router`
(IPv4 и IPv6 вместе). Цепочки:

| Цепочка | Что проходит | Политика |
|---|---|---|
| `input` | пакеты к самому роутеру | drop |
| `forward` | транзит (LAN ↔ интернет и т.п.) | drop |
| `dstnat` | проброс портов, перехват DNS | — |
| `srcnat` | маскарадинг в интернет | — |

Правила проверяются сверху вниз до первого `accept`/`drop`. Значит,
**запрет нужно ставить выше разрешения**. Пакеты уже установленных
соединений принимаются первой строкой (`ct state established`).

Счётчики и номера правил:

```bash
sudo nft list chain inet router forward
sudo nft -a list chain inet router input        # с handle (номерами)
```

### 8.1. Открыть порт роутера для LAN

Например, 9100 (метрики), в цепочке `input`:

```
iifname ${internal} tcp dport { 22, 53, 9100 } accept
```

### 8.2. Открыть порт роутера из интернета

```
iifname ${wan} tcp dport 443 accept
# только с одного адреса:
iifname ${wan} ip saddr 198.51.100.7 tcp dport 443 accept
```

SSH из интернета регулируется списком `sshFrom` в `router.nix`.

### 8.3. Проброс порта в LAN

`router.nix`:

```nix
portForwards = [
  { proto = "tcp"; port = 8443; to = "192.168.50.10"; toPort = 443; }  # снаружи 8443 → NAS:443
  { proto = "udp"; port = 27015; to = "192.168.50.30"; }              # тот же порт
];
```

`dstnat` подменит адрес назначения, а `forward` пропустит такие соединения
правилом `ct status dnat accept`. У клиента должен быть постоянный адрес
(раздел 7.1).

Проверка: `sudo nft list chain inet router dstnat`; снаружи —
`nc -vz 10.48.12.12 8443`; на роутере — `sudo conntrack -L -p tcp --dport 8443`.

Проброс диапазона или с ограничением по источнику — строкой прямо в `dstnat`:

```
iifname ${wan} udp dport 50000-50100 dnat ip to 192.168.50.30
iifname ${wan} ip saddr 198.51.100.7 tcp dport 2222 dnat ip to 192.168.50.10:22
```

Удалить проброс — убрать строку и `switch`. Уже установленные соединения
живут до таймаута: `sudo conntrack -D -p tcp --orig-port-dst 8443`.

### 8.4. Запретить клиенту интернет

В `forward`, **выше** строки `iifname ${internal} oifname ${wan} accept`:

```
iifname ${lan} ip saddr 192.168.50.50 oifname ${wan} counter drop
# по MAC (у клиентов без статического адреса):
iifname ${lan} ether saddr aa:bb:cc:dd:ee:ff oifname ${wan} counter drop
```

### 8.5. Запретить доступ к адресам/портам

```
# Никому из LAN — исходящий SMTP
iifname ${internal} oifname ${wan} tcp dport 25 counter drop
# Список адресов
oifname ${wan} ip daddr { 203.0.113.0/24, 198.51.100.66 } counter drop
```

Для больших списков удобнее именованный набор:

```
set blocked { type ipv4_addr; flags interval; elements = { 203.0.113.0/24 } }
...
oifname ${wan} ip daddr @blocked counter drop
```

### 8.6. Логирование отброшенного

Последней строкой в `input` (перед неявным drop):

```
limit rate 5/minute log prefix "input drop: " level info
```

Смотреть: `journalctl -k -g "input drop"`.

### 8.7. IPv6

IPv6 без NAT: клиенты получают публичные адреса, и проброс порта для IPv6 —
это разрешение в `forward`:

```
iifname ${wan} ip6 daddr 2001:db8:1:1::10 tcp dport 443 accept
```

Публичный префикс от провайдера может меняться; надёжнее сравнивать только
адрес хоста (последние 64 бита):

```
iifname ${wan} ip6 daddr & ::ffff:ffff:ffff:ffff == ::10 tcp dport 443 accept
```

(тогда у клиента должен быть постоянный суффикс адреса, без privacy extensions).

---

## 9. WireGuard

Интерфейс `wg0` (10.100.0.1/24, UDP 51820) уже работает. Клиенты VPN
получают те же права, что LAN: интернет, DNS (с блокировкой рекламы), доступ
к LAN, SSH на роутер.

### 9.1. Добавить клиента (телефон, ноутбук)

1. На клиенте (или в приложении WireGuard) создать ключи; на роутере можно так:
   ```bash
   wg genkey | tee phone.key | wg pubkey > phone.pub     # не в /etc/nixos!
   ```
2. `router.nix`:
   ```nix
   wg.peers = [
     { name = "phone"; publicKey = "<содержимое phone.pub>"; allowedIPs = [ "10.100.0.2/32" ]; }
   ];
   ```
3. `sudo nixos-rebuild switch`.
4. Конфиг клиента:
   ```ini
   [Interface]
   PrivateKey = <phone.key>
   Address = 10.100.0.2/32
   DNS = 10.100.0.1

   [Peer]
   PublicKey = <sudo wg show wg0 public-key>
   Endpoint = <внешний адрес роутера>:51820
   AllowedIPs = 0.0.0.0/0          # весь трафик через VPN
   # AllowedIPs = 192.168.50.0/24, 10.100.0.0/24   # только домашняя сеть
   PersistentKeepalive = 25
   ```
5. Проверка: `sudo wg show` — у пира появится `latest handshake`.

Удалить клиента — убрать его из `peers` и `switch`.

### 9.2. Связать две сети (site-to-site)

Удалённый офис 10.30.0.0/24 за пиром 10.100.0.3:

```nix
{ name = "office"; publicKey = "..."; allowedIPs = [ "10.100.0.3/32" "10.30.0.0/24" ];
  endpoint = "office.example.com:51820"; persistentKeepalive = 25; }
```

и маршрут в `modules/wireguard.nix`, блок `networks."30-wg0"`:

```nix
routes = [ { Destination = "10.30.0.0/24"; } ];
```

### 9.3. Ключ роутера

Закрытый ключ: `/var/lib/wireguard/wg0.key` (только на роутере). Если файл
удалить, при перезапуске networkd будет создан новый — тогда всем клиентам
нужно заменить `PublicKey` роутера.

---

## 10. BIRD: OSPF и BGP

`modules/bird.nix` содержит рабочий каркас и закомментированные примеры.

### 10.1. OSPF с соседним роутером через WireGuard

1. Раскомментировать блок `protocol ospf`, в `protocol kernel kernel4`
   поставить `export all;` (чтобы выученные маршруты попали в ядро).
2. Firewall, цепочка `input`:
   ```
   iifname "wg0" ip protocol ospf accept
   ```
3. Сосед в `allowedIPs` у WireGuard-пира должен иметь сети, которые он
   анонсирует (или `0.0.0.0/0` для одного пира).
4. `sudo nixos-rebuild switch`; проверка:
   ```bash
   sudo birdc show protocols
   sudo birdc show ospf neighbors
   sudo birdc show route
   ip route | grep bird
   ```

### 10.2. BGP

Раскомментировать блоки `protocol bgp` и `protocol static`, указать свой AS,
адрес и AS соседа, фильтры. Firewall: `ip saddr <сосед> tcp dport 179 accept`.

Ошибки синтаксиса BIRD ловятся при `nixos-rebuild build`. Изменение
конфигурации применяется перезагрузкой конфига (`birdc configure`) — сессии,
которых изменение не касается, не рвутся.

---

## 11. Временные изменения «руками»

Для экспериментов можно менять систему напрямую — изменения пропадут при
следующем `nixos-rebuild` или перезагрузке:

```bash
sudo ip route add 10.20.0.0/16 via 192.168.50.2
sudo ip addr add 192.168.60.1/24 dev enp3s0
sudo nft insert rule inet router forward ip saddr 192.168.50.50 drop
sudo nft add element inet router blocked { 203.0.113.5 }   # если набор есть
sudo sysctl -w net.ipv4.tcp_congestion_control=cubic
```

Удалить правило nftables: `sudo nft -a list chain inet router forward` →
`sudo nft delete rule inet router forward handle <номер>`.

Получилось — перенесите в конфигурацию, иначе после перезагрузки исчезнет.

---

## 12. Поколения, откат, очистка

```bash
nixos-rebuild list-generations                     # список
sudo nixos-rebuild switch --rollback               # на предыдущее
nvd diff /nix/var/nix/profiles/system-{41,42}-link # что изменилось между 41 и 42
nvd diff /run/current-system result                # текущая vs собранная (после build)
```

- Каждый `switch` создаёт поколение; 10 последних — в меню загрузки.
- Раз в неделю удаляются поколения старше 30 дней и ненужные пакеты.
  Вручную: `sudo nix-collect-garbage --delete-older-than 7d`.
- Откат системы не откатывает данные (аренды DHCP, ключи, журналы) и
  `/etc/nixos` — для конфигурации есть git: `git log`, `git revert`.

---

## 13. Шпаргалка

| Задача | Где / команда |
|---|---|
| Применить изменения | `sudo nixos-rebuild switch` |
| Проверить без применения | `sudo nixos-rebuild build` |
| Откатиться | `sudo nixos-rebuild switch --rollback` |
| Найти пакет / опцию | search.nixos.org (канал 26.11) |
| Попробовать программу | `nix-shell -p имя` |
| Установить пакет | `configuration.nix` → `environment.systemPackages` |
| Значение опции | `nix-instantiate --eval --strict system.nix -A config.<опция>` |
| Постоянный адрес клиенту | `router.nix` → `staticLeases` |
| Проброс порта | `router.nix` → `portForwards` |
| SSH из интернета | `router.nix` → `sshFrom` |
| Клиент VPN | `router.nix` → `wg.peers` |
| Открыть порт роутера | `modules/firewall.nix` → `input` |
| Запрет в транзите | `modules/firewall.nix` → `forward`, выше accept |
| Маршрут | `modules/network.nix` → `routes` |
| PBR | `modules/network.nix` → `routingPolicyRules` |
| Обновить пакеты | `./update-nixpkgs.sh` → build → switch |
| Обновить список рекламы | `sudo systemctl start adblock-update` |
| Состояние | `networkctl`, `sudo nft list ruleset`, `sudo wg show`, `sudo birdc show protocols` |
