# Работа с NixOS на примере nixrouter

Практическое руководство: как в NixOS ставить пакеты, искать информацию,
включать сервисы, настраивать сеть, маршруты и firewall — на живых примерах
этого роутера. Описание самого роутера — в [GUIDE.md](GUIDE.md).

Содержание:

1. [Как думать в NixOS](#1-как-думать-в-nixos)
2. [Базовый цикл изменения](#2-базовый-цикл-изменения)
3. [Пакеты: найти, установить, удалить](#3-пакеты-найти-установить-удалить)
4. [Опции и сервисы: где искать и как включать](#4-опции-и-сервисы-где-искать-и-как-включать)
5. [Как устроено слияние настроек (mkForce, списки)](#5-как-устроено-слияние-настроек)
6. [Сеть: интерфейсы и адреса](#6-сеть-интерфейсы-и-адреса)
7. [Маршрутизация: сценарии](#7-маршрутизация-сценарии)
8. [DNS и DHCP: сценарии](#8-dns-и-dhcp-сценарии)
9. [Firewall: правила, проброс портов, блокировки](#9-firewall-правила-проброс-портов-блокировки)
10. [Временные изменения «руками» и почему они исчезают](#10-временные-изменения-руками)
11. [Поколения, сравнение, откат, очистка](#11-поколения-сравнение-откат-очистка)
12. [Шпаргалка](#12-шпаргалка)

---

## 1. Как думать в NixOS

В обычном Linux систему настраивают командами: `apt install`, правка
`/etc/...`, `systemctl enable`. Состояние системы — это сумма всех когда-либо
выполненных команд, и его трудно воспроизвести.

В NixOS **система целиком собирается из описания** (`.nix`-файлов):

* Пакеты лежат в `/nix/store/<хеш>-имя-версия` и никогда не меняются.
  Несколько версий одной программы живут рядом без конфликтов.
* `/etc` по большей части — ссылки на файлы в `/nix/store`, сгенерированные из
  конфигурации. **Править `/etc` руками бесполезно**: при следующей сборке
  файл будет перезаписан (а многие файлы вообще только для чтения).
* Каждая сборка — **поколение** (generation). Переключение атомарное, откат —
  на любое предыдущее поколение, в том числе из меню загрузчика.
* В этом репозитории конфигурация — это **flake**: `flake.nix` + `flake.lock`
  с точными версиями nixpkgs. Один коммит = одна и та же система на любой машине.

Где что лежит в этом репозитории:

| Что | Файл |
|---|---|
| Настройки конкретного роутера (значения) | `hosts/nixrouter/default.nix` |
| Опции `router.*` (что можно настроить) | `modules/router/options.nix` |
| Реализация подсистем | `modules/router/*.nix` |
| Общие пакеты и базовые настройки | `modules/router/base.nix` |

Правило: **настройки конкретного роутера — в `hosts/nixrouter/default.nix`**.
Туда можно писать и опции `router.*`, и любые «обычные» опции NixOS
(`services.*`, `systemd.*`, `environment.*`) — они сольются с модулями.

## 2. Базовый цикл изменения

```sh
ssh ipavlyukov@10.48.12.12
cd ~/nixrouter
git pull

micro hosts/nixrouter/default.nix               # 1. правим

nix fmt -- $(git ls-files '*.nix')              # 2. форматируем
sudo nixos-rebuild build --flake .#nixrouter    # 3. собираем (ошибки видны здесь,
                                                #    система не меняется)
sudo nixos-rebuild switch --flake .#nixrouter   # 4. применяем

git add -A && git commit -m "что сделано"       # 5. фиксируем
git push                                        #    CI проверит, GitOps применит
```

Полезные варианты `nixos-rebuild`:

| Команда | Что делает |
|---|---|
| `build` | только собрать, ничего не менять (результат — ссылка `./result`) |
| `dry-build` | показать, что будет собираться/скачиваться |
| `test` | применить сейчас, но **не** записывать в загрузчик (после перезагрузки — старая система) |
| `switch` | применить и сделать загрузочной |
| `boot` | сделать загрузочной, применится после перезагрузки |
| `switch --rollback` | вернуться на предыдущее поколение |
| `--show-trace` | подробный стек при ошибке вычисления |

> Flake видит **только файлы, известные git**. Новый файл без `git add` при
> сборке «не существует» (ошибка `path ... does not exist`).

Для рискованных изменений сети/firewall — применение с автооткатом, см.
[GUIDE.md, раздел 6](GUIDE.md#6-рабочий-процесс-как-вносить-изменения).

## 3. Пакеты: найти, установить, удалить

### 3.1. Найти пакет

**Веб-поиск (удобнее всего):** <https://search.nixos.org/packages> — выбрать
канал **26.11** (как в `flake.nix`). Видно имя атрибута (то, что пишется в
конфиг), версию, описание, список бинарников.

**Из консоли:**

```sh
nix search nixpkgs nmap                 # по имени и описанию
nix search nixpkgs '^iperf'             # регулярное выражение
nix search nixpkgs 'dns' 'benchmark'    # несколько слов = И
```

`nixpkgs` здесь — та же ревизия, что в `flake.lock` (настроено в `base.nix`),
поэтому найденная версия совпадёт с той, что будет установлена.

**Узнать версию и описание:**

```sh
nix eval nixpkgs#nmap.version
nix eval nixpkgs#nmap.meta.description
nix eval nixpkgs#nmap.meta.homepage
```

**Найти пакет по имени файла/команды** (например, «в каком пакете `dig`?»):

* на search.nixos.org в карточке пакета есть список программ;
* `nix-locate` (пакет `nix-index`):
  ```sh
  nix shell nixpkgs#nix-index -c nix-index     # построить индекс (долго, один раз)
  nix shell nixpkgs#nix-index -c nix-locate --top-level bin/dig
  # dnsutils.out  ... /nix/store/...-bind-.../bin/dig
  ```
* часто совпадает с Debian/Arch: `dig` → `dnsutils`, `ss`/`ip` → `iproute2`,
  `ifconfig` → `nettools`, `lspci` → `pciutils`, `lsusb` → `usbutils`.

### 3.2. Попробовать без установки

```sh
nix shell nixpkgs#nmap            # оболочка, где есть nmap; exit — и его нет
nix shell nixpkgs#nmap nixpkgs#ethtool -c nmap -sn 192.168.50.0/24
nix run nixpkgs#speedtest-cli     # запустить главный бинарник пакета
nix-shell -p pciutils --run lspci # старый синтаксис, тоже работает
```

Это ничего не меняет в системе: пакет скачивается в `/nix/store` и будет
удалён сборщиком мусора. Идеально для разовой диагностики.

### 3.3. Установить декларативно (навсегда)

**Для всех роутеров на этом модуле** — `modules/router/base.nix`:

```nix
environment.systemPackages = with pkgs; [
  git
  htop
  # ...
  nmap        # ← добавили
];
```

**Только для этого хоста** — `hosts/nixrouter/default.nix`. В первой строке
нужно получить `pkgs`:

```nix
{ inputs, pkgs, ... }:      # было: { inputs, ... }:
{
  # ...
  environment.systemPackages = with pkgs; [ nmap bmon ];
}
```

Списки из разных файлов **складываются**, так что добавление в хосте не
затрёт пакеты из `base.nix`. Затем `nixos-rebuild switch`.

### 3.4. Удалить пакет

Убрать из списка → `nixos-rebuild switch`. Пакет исчезнет из `PATH` сразу, а
с диска — при сборке мусора (раз в неделю автоматически, или
`sudo nix-collect-garbage --delete-older-than 30d`).

### 3.5. Чего НЕ делать

* `nix-env -i ...`, `nix profile install ...` — **императивная** установка в
  профиль пользователя. Работает, но не попадает в git, не воспроизводится и
  забывается. На роутере используем только декларативный способ.
* Править `/etc/...` руками — перезапишется (см. раздел 10).

### 3.6. Программа как сервис, а не просто пакет

Многим программам нужен не только бинарник, но и пользователь, unit systemd,
конфиг. Для них в NixOS есть **модули** — ищите опцию `services.<имя>.enable`
(раздел 4), а не пакет. Например, `services.vnstat.enable = true;` вместо
`vnstat` в `systemPackages`.

### 3.7. Другая версия пакета

* Версия определяется ревизией nixpkgs в `flake.lock`. Обновить: `nix flake update nixpkgs`.
* Нужна более свежая версия одной программы — добавить второй вход
  `nixpkgs-unstable` в `flake.nix` и взять пакет оттуда:
  ```nix
  # flake.nix, inputs:
  nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";
  # в модуле (inputs приходит через specialArgs):
  environment.systemPackages = [
    inputs.nixpkgs-unstable.legacyPackages.x86_64-linux.nmap
  ];
  ```

### 3.8. Несвободные пакеты

Пакеты с несвободной лицензией (unfree) по умолчанию не собираются. Разрешить
точечно:

```nix
nixpkgs.config.allowUnfreePredicate = pkg: builtins.elem (lib.getName pkg) [ "имя-пакета" ];
```

## 4. Опции и сервисы: где искать и как включать

### 4.1. Найти опцию

* **<https://search.nixos.org/options>** (канал 26.11) — поиск по всем опциям
  NixOS: описание, тип, значение по умолчанию, пример, ссылка на исходник
  модуля.
* Справочник опций NixOS: <https://nixos.org/manual/nixos/stable/options>.
* Опции sops-nix — в README проекта: <https://github.com/Mic92/sops-nix>.
* Опции `router.*` этого репозитория — `modules/router/options.nix` и
  таблица в [GUIDE.md](GUIDE.md#14-справочник-опций-router).

### 4.2. Узнать текущее значение опции

Из каталога репозитория:

```sh
# значение в ТЕКУЩЕЙ конфигурации репозитория
nix eval .#nixosConfigurations.nixrouter.config.networking.hostName
nix eval .#nixosConfigurations.nixrouter.config.services.dnsmasq.settings.server --json
nix eval .#nixosConfigurations.nixrouter.config.router.lan --json

# описание и тип опции
nix eval .#nixosConfigurations.nixrouter.options.services.openssh.ports.description
nix eval --raw .#nixosConfigurations.nixrouter.options.services.openssh.ports.type.description
```

Интерактивно — `nix repl` (Tab дополняет имена):

```sh
nix repl .#nixosConfigurations.nixrouter
nix-repl> config.networking.hostName
nix-repl> config.systemd.network.networks."20-lan".address
nix-repl> :p config.router.firewall
nix-repl> options.services.vnstat.enable.description
nix-repl> pkgs.nmap.version
```

### 4.3. Посмотреть, что получилось на выходе

Самый надёжный способ понять опцию — посмотреть сгенерированный конфиг:

```sh
ls -l /etc/systemd/network/              # networkd
systemctl cat dnsmasq                    # unit и путь к dnsmasq.conf
cat $(systemctl cat dnsmasq | grep -o '/nix/store/[^ ]*dnsmasq.conf' | head -1)
sudo nft list ruleset                    # firewall
cat /etc/ssh/sshd_config
sysctl net.ipv4.conf.all.forwarding
```

### 4.4. Исходники модулей

Если описания мало — читаем модуль. Путь к nixpkgs текущей ревизии:

```sh
NP=$(nix eval --raw .#nixosConfigurations.nixrouter.pkgs.path)
ls $NP/nixos/modules/services/networking/        # модули сетевых сервисов
less $NP/nixos/modules/services/networking/dnsmasq.nix
grep -rn "RuntimeWatchdogSec" $NP/nixos/modules/system/boot/systemd.nix
```

На search.nixos.org у каждой опции есть ссылка «Declared in» на этот же файл.

### 4.5. Пример: включить сервис

Статистика трафика по интерфейсам (`vnstat`):

1. search.nixos.org/options → `vnstat` → находим `services.vnstat.enable`.
2. В `hosts/nixrouter/default.nix`:
   ```nix
   services.vnstat.enable = true;
   ```
3. `sudo nixos-rebuild switch --flake .#nixrouter`
4. Проверка: `systemctl status vnstat`, через час–другой `vnstat -i enp2s0`.

Ещё примеры для роутера:

```nix
# экспортёр метрик для Prometheus (слушает 9100) + открыть порт в LAN
services.prometheus.exporters.node.enable = true;
router.firewall.lanTCPPorts = [ 22 53 9100 ];

# сервер времени для LAN
services.chrony = { enable = true; extraConfig = "allow 192.168.50.0/24"; };
router.firewall.lanUDPPorts = [ 53 67 123 ];
```

### 4.6. Свой systemd-сервис / таймер

```nix
systemd.services.wan-check = {
  description = "Проверка доступности интернета";
  serviceConfig.Type = "oneshot";
  path = [ pkgs.iputils ];
  script = ''
    ping -c3 -W2 1.1.1.1 || logger -t wan-check "интернет недоступен"
  '';
};
systemd.timers.wan-check = {
  wantedBy = [ "timers.target" ];
  timerConfig.OnCalendar = "*:0/5";     # каждые 5 минут
};
```

Логи: `journalctl -t wan-check`, `systemctl list-timers`.

## 5. Как устроено слияние настроек

Одну и ту же опцию могут задавать несколько файлов. NixOS их объединяет:

| Тип опции | Что происходит при нескольких определениях |
|---|---|
| список (`listOf`) | списки **складываются** |
| набор (`attrsOf`, submodule) | наборы сливаются по ключам |
| строка `lines` | строки склеиваются через перевод строки |
| строка/число/bool | **конфликт** — ошибка сборки, если значения разные |

Управление приоритетом:

```nix
lib.mkDefault x   # «слабое» значение: проиграет любому обычному
lib.mkForce x     # «сильное»: перекрывает все остальные определения
lib.mkBefore [..] # для списков/строк: поставить в начало
lib.mkAfter  [..] # поставить в конец
```

Пример: модуль `networkd.nix` ставит на WAN `DHCP = "yes"`. Чтобы на этом
хосте задать статический адрес, нужно перекрыть значение:

```nix
systemd.network.networks."10-wan".networkConfig.DHCP = lib.mkForce "no";
```

(в первой строке хоста должно быть `{ inputs, lib, pkgs, ... }:`).

Пример конфликта: если в хосте написать
`services.dnsmasq.settings.cache-size = 20000;`, а модуль уже ставит `10000`,
сборка остановится с ошибкой `conflicting definition values` и подскажет
`mkForce`.

## 6. Сеть: интерфейсы и адреса

Сеть настраивает **systemd-networkd** (`modules/router/networkd.nix`).
Конфигурация — опции `systemd.network.*`, на выходе — файлы в
`/etc/systemd/network/`.

### 6.1. Посмотреть состояние

```sh
networkctl                         # список линков и их состояние
networkctl status enp2s0           # адреса, шлюз, DHCP, DNS, ошибки
networkctl status -a
ip -br link; ip -br addr           # кратко
ip -s link show enp2s0             # счётчики, ошибки, дропы
ethtool enp2s0                     # скорость, дуплекс, линк
journalctl -u systemd-networkd -b  # лог networkd
```

`SETUP` в `networkctl`: `configured` — всё хорошо; `configuring` — ждёт
(например, нет кабеля или DHCP); `failed` — смотреть журнал.

### 6.2. Добавить адрес на интерфейс

Второй адрес на LAN (например, для старой подсети):

```nix
systemd.network.networks."20-lan".address = [ "192.168.1.1/24" ];
```

Список сольётся с адресами модуля. Для клиентов этой подсети нужен ещё
`dhcp-range` в dnsmasq (раздел 8) и разрешение в firewall, если подсеть не
входит в `router.lan.ipv4.subnet` (anti-spoofing правило в forward).

### 6.3. Статический IP на WAN вместо DHCP

```nix
systemd.network.networks."10-wan" = {
  networkConfig.DHCP = lib.mkForce "no";
  address = [ "203.0.113.10/24" ];
  routes = [ { Gateway = "203.0.113.1"; } ];
};
```

### 6.4. MTU, MAC, скорость

```nix
# MTU (например, у провайдера 1492)
systemd.network.networks."10-wan".linkConfig.MTUBytes = "1492";

# Подменить MAC на WAN (если провайдер привязан к MAC старого роутера):
# .link-файл применяется udev при появлении устройства (нужна перезагрузка)
systemd.network.links."10-wan" = {
  matchConfig.MACAddress = "a8:b8:e0:0a:bf:ec";   # реальный MAC карты
  linkConfig = {
    Name = "enp2s0";
    MACAddress = "00:11:22:33:44:55";
  };
};
```

### 6.5. PPPoE (если провайдер его требует)

```nix
services.pppd = {
  enable = true;
  peers.isp.config = ''
    plugin pppoe.so enp2s0
    user "логин"
    password "пароль"     # лучше через sops: file /run/secrets/pppoe
    persist
    maxfail 0
    holdoff 5
    defaultroute
    noipdefault
    mtu 1492
  '';
};
```

После этого WAN-интерфейсом становится `ppp0`: `router.wan.interface = "ppp0"`,
а `enp2s0` оставить без адресов. Это заметная переделка — делать вместе с
пересмотром firewall.

### 6.6. Мост (bridge) — несколько портов в одну LAN

```nix
systemd.network.netdevs."10-br-lan".netdevConfig = { Name = "br-lan"; Kind = "bridge"; };
systemd.network.networks."15-lan-ports" = {
  matchConfig.Name = "enp3s0 enp4s0";    # физические порты LAN
  networkConfig.Bridge = "br-lan";
};
router.lan.interface = "br-lan";        # адреса, DHCP, firewall — на мосту
```

### 6.7. VLAN

См. [GUIDE.md, раздел 13](GUIDE.md#vlan).

### 6.8. Применить изменения сети

`nixos-rebuild switch` сам перезагрузит networkd. Вручную:

```sh
sudo networkctl reload             # перечитать файлы
sudo networkctl reconfigure enp3s0 # переприменить к интерфейсу
```

> Изменения WAN и SSH делайте с автооткатом (GUIDE, раздел 6) —
> ошибка в адресе WAN отрежет вам доступ.

## 7. Маршрутизация: сценарии

Маршруты задаются в networkd на том интерфейсе, **через который** они идут:
секция `routes` у `systemd.network.networks."<имя>"`. Маршрут появляется,
когда интерфейс настроен, и исчезает вместе с ним.

Посмотреть:

```sh
ip route                       # основная таблица (main)
ip -6 route
ip route show table all        # все таблицы
ip rule                        # правила выбора таблиц (PBR)
ip route get 8.8.8.8           # каким маршрутом пойдёт пакет
ip route get 8.8.8.8 from 192.168.50.10 iif enp3s0   # ... от клиента LAN
```

### 7.1. Статический маршрут к сети за другим роутером в LAN

В LAN стоит ещё один роутер `192.168.50.2`, за ним сеть `10.20.0.0/16`:

```nix
systemd.network.networks."20-lan".routes = [
  { Destination = "10.20.0.0/16"; Gateway = "192.168.50.2"; }
];
```

Что ещё учесть:

* **firewall**: трафик LAN↔LAN (`enp3s0` → `enp3s0`) уже разрешён правилом
  internal↔internal;
* **anti-spoofing**: ответы из `10.20.0.0/16` приходят с `enp3s0` с чужим
  адресом источника и будут отброшены правилом
  `iifname "enp3s0" ip saddr != 192.168.50.0/24 drop`. Нужен отдельный ранний
  accept (см. 9.6) или расширение правила;
* **NAT**: в интернет эта сеть выйдет через masquerade на WAN автоматически;
* на роутере `192.168.50.2` нужен обратный маршрут/шлюз по умолчанию на
  `192.168.50.1`.

### 7.2. Маршрут в сеть провайдера через другой шлюз на WAN

```nix
systemd.network.networks."10-wan".routes = [
  { Destination = "172.16.0.0/12"; Gateway = "10.48.12.254"; }
];
```

### 7.3. Blackhole / unreachable (заглушка)

Никогда не отправлять трафик в сеть (например, в «утёкшие» приватные
адреса провайдеру):

```nix
systemd.network.networks."10-wan".routes = [
  { Destination = "100.64.0.0/10"; Type = "blackhole"; }
  { Destination = "198.18.0.0/15"; Type = "unreachable"; }   # клиенту придёт ICMP
];
```

### 7.4. Метрики: резервный шлюз (простой failover)

Два маршрута по умолчанию с разной метрикой — используется меньшая:

```nix
systemd.network.networks."10-wan".dhcpV4Config.RouteMetric = 100;
systemd.network.networks."30-wan2" = {
  matchConfig.Name = "enp4s0";            # второй провайдер / LTE-модем
  networkConfig.DHCP = "ipv4";
  dhcpV4Config = { RouteMetric = 200; UseDNS = false; };
};
```

Пока линк основного WAN есть — трафик идёт через него. Пропал линк — его
маршрут исчезает, работает резервный. (Если линк есть, а интернета за ним нет,
этого мало — нужна проверка доступности, например скрипт по таймеру из 4.6.)
Для второго WAN также добавить masquerade и forward в firewall (раздел 9.6).

### 7.5. Policy-Based Routing: клиент через другой шлюз

Задача: клиент `192.168.50.50` ходит в интернет через другой шлюз
`10.48.12.254`, остальные — как обычно.

```nix
router.pbr = {
  tables.alt = 100;                 # имя и номер таблицы
  rules = [
    { From = "192.168.50.50/32"; Table = "alt"; Priority = 1000; }
  ];
};
systemd.network.networks."10-wan".routes = [
  { Gateway = "10.48.12.254"; Table = "alt"; }       # default в таблице alt
  { Destination = "192.168.50.0/24"; Table = "alt"; Type = "throw"; }
];
```

`Type = "throw"` для LAN-подсети — чтобы локальный трафик клиента искался в
основной таблице. Проверка:

```sh
ip rule
ip route show table alt
ip route get 1.1.1.1 from 192.168.50.50 iif enp3s0     # via 10.48.12.254
```

### 7.6. PBR по метке (fwmark): по порту, протоколу, назначению

Пример: весь трафик LAN на порт 443 сети `203.0.113.0/24` — через таблицу `alt`.

```nix
router.pbr = {
  tables.alt = 100;
  rules = [ { FirewallMark = 1; Table = "alt"; Priority = 1001; } ];
  markRules = ''
    iifname "enp3s0" ip daddr 203.0.113.0/24 tcp dport 443 meta mark set 1
  '';
};
```

`markRules` попадают в цепочку `mangle prerouting` (до решения о маршруте).
Проверка: `ip route get 203.0.113.5 from 192.168.50.10 iif enp3s0 mark 1`.

### 7.7. Маршрутизация по доменам (dnsmasq + nftset)

Задача: сайты `example.com` (и поддомены) — через VPN-туннель `wg1`,
остальное — напрямую. dnsmasq при каждом ответе на `example.com` добавляет
полученные IP в множество nftables, пакеты к ним получают метку и уходят в
таблицу `vpn`.

```nix
# 1) множество адресов и маркировка (отдельная таблица nftables)
networking.nftables.tables.domain-pbr = {
  family = "inet";
  content = ''
    set vpn4 {
      type ipv4_addr
      flags timeout
      timeout 1h
    }
    chain prerouting {
      type filter hook prerouting priority mangle; policy accept;
      iifname "enp3s0" ip daddr @vpn4 meta mark set 2
    }
    chain postrouting {
      type nat hook postrouting priority srcnat; policy accept;
      oifname "wg1" masquerade
    }
  '';
};

# 2) dnsmasq наполняет множество (формат: /домены/4#семья#таблица#множество)
services.dnsmasq.settings.nftset = [ "/example.com/example.org/4#inet#domain-pbr#vpn4" ];

# 3) метка 2 -> таблица vpn, в ней default через wg1
router.pbr = {
  tables.vpn = 200;
  rules = [ { FirewallMark = 2; Table = "vpn"; Priority = 1002; } ];
};
systemd.network.networks."40-wg1".routes = [ { Gateway = "10.200.0.1"; Table = "vpn"; } ];

# 4) разрешить forward LAN -> wg1
router.firewall.extraForwardRules = ''
  iifname "enp3s0" oifname "wg1" accept
'';
```

Сам туннель `wg1` описывается по образцу `modules/router/wireguard.nix`
(netdev + network, ключ в sops). Замечания:

* множество заполняется только **после** DNS-запроса: клиенту, у которого
  адрес в кеше, может понадобиться пара минут;
* при перезагрузке firewall (`nixos-rebuild switch` с изменением nftables)
  множество очищается и наполняется заново по мере запросов;
* проверка: `sudo nft list set inet domain-pbr vpn4`, `dig example.com @192.168.50.1`.

### 7.8. Динамическая маршрутизация (BGP/OSPF)

BIRD 2 подготовлен (`router.bird.*`), пример BGP-сессии — в
[GUIDE.md, раздел 13](GUIDE.md#bird-2--bgp). Порядок: включить BIRD, описать
сессию в `extraConfig`, открыть TCP 179 от соседа в `extraInputRules`,
разрешить экспорт в ядро в `protocol kernel` и проверить `birdc show route`.

### 7.9. Временный маршрут для эксперимента

```sh
sudo ip route add 10.99.0.0/16 via 192.168.50.2     # сразу работает
sudo ip route del 10.99.0.0/16
```

Такой маршрут исчезнет при перезагрузке или переконфигурации интерфейса
networkd. Подобрали рабочий вариант — перенесите его в конфиг (7.1).

## 8. DNS и DHCP: сценарии

dnsmasq настраивается через `services.dnsmasq.settings` — это прямое
отображение параметров `dnsmasq.conf` (`man dnsmasq`, раздел OPTIONS). Списки
из хоста сливаются со списками модуля.

```nix
services.dnsmasq.settings = {
  # своя DNS-запись (A для имени и всех поддоменов)
  address = [ "/printer.lan/192.168.50.20" "/grafana.lan/192.168.50.10" ];

  # условная переадресация: зону corp.example спрашивать у DNS офиса
  server = [ "/corp.example/10.0.0.53" ];

  # CNAME
  cname = [ "nas-alias.lan,nas.lan" ];

  # своя DHCP-опция: NTP-сервер для клиентов
  dhcp-option = [ "option:ntp-server,192.168.50.1" ];

  # писать все DNS-запросы в журнал (для отладки; потом убрать!)
  log-queries = true;
};
```

Резервации DHCP — через `router.lan.staticLeases` (GUIDE, раздел 7).

Диагностика:

```sh
dig nas.lan @192.168.50.1
dig -x 192.168.50.10 @192.168.50.1          # обратная запись
cat /var/lib/dnsmasq/dnsmasq.leases         # выданные адреса
journalctl -u dnsmasq -f
sudo tcpdump -ni enp3s0 port 67 or port 68  # обмен DHCP
```

## 9. Firewall: правила, проброс портов, блокировки

### 9.1. Как устроен

Ruleset целиком генерируется из `modules/router/nftables.nix` по опциям
`router.firewall.*` и при каждом применении **полностью заменяет** текущий
(`flushRuleset`). Отсюда главные правила работы:

* **добавить правило** = добавить его в конфиг → `nixos-rebuild switch`;
* **удалить правило** = убрать его из конфига → `nixos-rebuild switch`;
* правило, добавленное руками командой `nft`, живёт до следующего применения
  конфигурации (раздел 10).

Ruleset проверяется `nft --check` при сборке: синтаксическая ошибка
остановит `nixos-rebuild build`, до роутера она не дойдёт.

Посмотреть:

```sh
sudo nft list ruleset
sudo nft list chain inet filter input
sudo nft -a list chain inet filter forward     # с номерами (handle)
sudo nft list table inet nat
```

Порядок цепочки `input` (по умолчанию **drop**): established → lo → ICMP →
сервисы для LAN/wg0 → DHCP/SSH/WireGuard на WAN → `extraInputRules`.
Цепочка `forward` (drop): offload → established → anti-spoofing → ICMPv6 →
LAN/wg0 → WAN и между собой → DNAT → `extraForwardRules`.

### 9.2. Открыть порт роутера для LAN

Сервисы, которые слушает **сам роутер**, для внутренних сетей:

```nix
router.firewall.lanTCPPorts = [ 22 53 9100 ];    # + node exporter
router.firewall.lanUDPPorts = [ 53 67 123 ];     # + NTP
```

Список заменяет значение по умолчанию целиком — перечисляйте все нужные порты.

### 9.3. Открыть порт роутера со стороны WAN

```nix
router.firewall.extraInputRules = ''
  # HTTPS на самом роутере — откуда угодно
  iifname "enp2s0" tcp dport 443 accept
  # SNMP — только с сервера мониторинга
  iifname "enp2s0" ip saddr 10.48.12.5 udp dport 161 accept
'';
```

SSH с WAN регулируется отдельной опцией:

```nix
router.firewall.wanSshSources = [ "10.48.12.0/24" "10.48.13.0/24" ];
```

### 9.4. Проброс порта (DNAT) с WAN на хост в LAN

```nix
router.firewall.portForwards = [
  # внешний 8443/tcp -> 192.168.50.10:443
  { proto = "tcp"; port = 8443; to = "192.168.50.10"; toPort = 443; }
  # тот же порт: 51413/tcp и udp -> торрент-клиент
  { proto = "tcp"; port = 51413; to = "192.168.50.30"; }
  { proto = "udp"; port = 51413; to = "192.168.50.30"; }
];
```

Что генерируется:

```
table inet nat  chain prerouting:  iifname "enp2s0" tcp dport 8443 dnat ip to 192.168.50.10:443
table inet filter chain forward:   iifname "enp2s0" ct status dnat accept
```

Цепочку forward трогать не нужно: правило `ct status dnat accept` пропускает
всё, что прошло DNAT. Хосту в LAN лучше дать статический адрес
(`router.lan.staticLeases`).

Проверка:

```sh
sudo nft list chain inet nat prerouting
# снаружи (с машины в 10.48.12.0/24):  nc -zv 10.48.12.12 8443
sudo conntrack -L -p tcp --dport 8443          # видно трансляцию
sudo tcpdump -ni enp3s0 host 192.168.50.10 and port 443
```

Ограничения: доступ к пробросу **изнутри LAN по внешнему адресу**
(hairpin NAT) не настроен — из LAN обращайтесь по внутреннему адресу или
имени (`nas.lan`).

Диапазон портов `portForwards` не поддерживает (один порт на запись). Для
диапазона — своя таблица (как в 9.6), правило в forward не нужно
(`ct status dnat accept` уже есть):

```nix
networking.nftables.tables.forward-range = {
  family = "inet";
  content = ''
    chain prerouting {
      type nat hook prerouting priority dstnat; policy accept;
      iifname "enp2s0" udp dport 6000-6100 dnat ip to 192.168.50.10
    }
  '';
};
```

### 9.5. Проброс на сам роутер с другим портом

Принимать SSH снаружи на порт 2222 (внутри — 22):

```nix
# пакеты, пришедшие на 2222 и перенаправленные на 22, — пропустить
# (только из доверенной сети: это правило обходит wanSshSources!)
router.firewall.extraInputRules = ''
  iifname "enp2s0" ip saddr 10.48.13.0/24 tcp dport 22 ct original proto-dst 2222 accept
'';
networking.nftables.tables.redirects = {
  family = "inet";
  content = ''
    chain prerouting {
      type nat hook prerouting priority dstnat; policy accept;
      iifname "enp2s0" tcp dport 2222 redirect to :22
    }
  '';
};
```

### 9.6. Запрещающие правила: заблокировать хост, сайт, порт

`extraForwardRules` и `extraInputRules` стоят **в конце** цепочек — после
разрешающих правил. Для `accept` это то, что нужно, а **`drop` там не
сработает** (пакет уже принят раньше). Запреты делаются отдельной таблицей с
базовой цепочкой, которая срабатывает **раньше** (меньший приоритет), — в
nftables `drop` в любой базовой цепочке окончательный:

```nix
networking.nftables.tables.policy = {
  family = "inet";
  content = ''
    set blocked_hosts {
      type ipv4_addr
      elements = { 192.168.50.50, 192.168.50.51 }
    }

    chain forward {
      type filter hook forward priority filter - 10; policy accept;

      # устройству из списка — никакого интернета (LAN работает)
      iifname "enp3s0" oifname "enp2s0" ip saddr @blocked_hosts drop

      # запретить исходящий SMTP (спам с заражённых машин)
      iifname "enp3s0" oifname "enp2s0" tcp dport 25 drop

      # запретить DNS-over-TLS, чтобы работала DNS-блокировка рекламы
      iifname "enp3s0" oifname "enp2s0" tcp dport 853 drop

      # запретить доступ к сети целиком
      ip daddr 203.0.113.0/24 drop
    }

    chain input {
      type filter hook input priority filter - 10; policy accept;
      # этому хосту LAN нельзя на SSH роутера
      iifname "enp3s0" ip saddr 192.168.50.99 tcp dport 22 drop
    }
  '';
};
```

После применения уже установленные (и ускоренные flowtable) соединения
заблокированного хоста могут продолжать работать до тайм-аута. Сбросить их:

```sh
sudo conntrack -D -s 192.168.50.50
```

Блокировать **сайты** лучше через DNS (`router.dns.blocklist.deny`), а не по
IP: у сайтов много меняющихся адресов.

Обратная задача — **разрешить** то, что запрещает модуль (например, подсеть
за другим роутером из сценария 7.1, которую режет anti-spoofing), — ранней
цепочкой не решается: `accept` в одной базовой цепочке не отменяет проверку в
другой, пакет всё равно пройдёт через основную цепочку forward. Для этого
правят модуль `modules/router/nftables.nix` — расширяют условие
anti-spoofing или добавляют опцию (например, список дополнительных подсетей
LAN).

### 9.7. Логировать отброшенное

```nix
router.firewall.extraInputRules = ''
  # в конце input, прямо перед policy drop
  limit rate 10/minute log prefix "nft-in-drop: " level info
'';
router.firewall.extraForwardRules = ''
  limit rate 10/minute log prefix "nft-fwd-drop: " level info
'';
```

Смотреть: `journalctl -k -f | grep nft-`. Плюс счётчики:
`sudo nft list chain inet filter prerouting_raw` (counter у правила rp_filter).

### 9.8. IPv6

Правила в таблице `inet` действуют и для IPv6. В `extraInputRules` для IPv6
пишите `ip6 saddr ...`; `ip saddr` совпадает только с IPv4. NAT для IPv6 не
используется — клиенты получают глобальные адреса, а снаружи к ним пускает
только `ct state established`. Открыть сервис в LAN по IPv6:

```nix
router.firewall.extraForwardRules = ''
  iifname "enp2s0" ip6 daddr & ::ffff:ffff:ffff:ffff == ::10 tcp dport 443 accept
'';
```

(сравнивается только младшая половина адреса — интерфейсный идентификатор
`::10`: префикс от провайдера может меняться. У хоста должен быть стабильный
суффикс, например статический токен `::10` в его настройках IPv6).

## 10. Временные изменения «руками»

Иногда удобно сначала попробовать командой, а потом перенести в конфиг.

| Что | Команда | Когда исчезнет |
|---|---|---|
| Маршрут | `sudo ip route add 10.99.0.0/16 via 192.168.50.2` | перезагрузка / переконфигурация интерфейса |
| Адрес | `sudo ip addr add 192.168.1.1/24 dev enp3s0` | то же |
| Правило nft | `sudo nft insert rule inet filter input iifname "enp3s0" tcp dport 8080 accept` | `nixos-rebuild switch` с изменением firewall, `systemctl restart nftables`, перезагрузка |
| Удалить правило nft | `sudo nft -a list chain inet filter input` → `sudo nft delete rule inet filter input handle 42` | то же — правило вернётся |
| sysctl | `sudo sysctl -w net.ipv4.ip_forward=0` | перезагрузка, `systemctl restart systemd-sysctl` |
| Сервис | `sudo systemctl stop dnsmasq` | перезагрузка, `nixos-rebuild switch` (если менялся) |
| Пакет | `nix shell nixpkgs#tool` | выход из оболочки |

`nft insert` ставит правило **в начало** цепочки, `nft add` — **в конец**.

Править файлы в `/etc` (например `/etc/systemd/network/*.network`) нельзя:
это ссылки в `/nix/store` (только чтение) — меняйте опции.

## 11. Поколения, сравнение, откат, очистка

```sh
nixos-rebuild list-generations                       # список поколений
ls -l /nix/var/nix/profiles/system*                  # они же ссылками

# что изменилось между текущей системой и новой сборкой
sudo nixos-rebuild build --flake .#nixrouter
nix store diff-closures /run/current-system ./result
nix run nixpkgs#nvd -- diff /run/current-system ./result    # нагляднее

sudo nixos-rebuild switch --rollback                 # на предыдущее
sudo /nix/var/nix/profiles/system-5-link/bin/switch-to-configuration switch  # на конкретное

sudo nix-collect-garbage --delete-older-than 30d     # удалить старые поколения и мусор
sudo nixos-rebuild boot --flake .#nixrouter          # обновить меню загрузчика
df -h /; du -sh /nix/store
```

Откат через git: `git revert <коммит>` → `switch` (или push и GitOps). Откат
через загрузчик: выбрать старое поколение в меню systemd-boot при загрузке.

## 12. Шпаргалка

| Задача | Как |
|---|---|
| Найти пакет | search.nixos.org/packages, `nix search nixpkgs имя` |
| Найти опцию | search.nixos.org/options, `nix repl .#nixosConfigurations.nixrouter` |
| Значение опции | `nix eval .#nixosConfigurations.nixrouter.config.<путь>` |
| Попробовать программу | `nix shell nixpkgs#имя` |
| Установить навсегда | `environment.systemPackages` → `switch` |
| Включить сервис | `services.<имя>.enable = true;` → `switch` |
| Резервация DHCP | `router.lan.staticLeases` |
| Своя DNS-запись | `services.dnsmasq.settings.address = [ "/имя/IP" ];` |
| Статический маршрут | `systemd.network.networks."<сеть>".routes = [ { Destination; Gateway; } ];` |
| PBR | `router.pbr.{tables,rules,markRules}` + `routes` с `Table` |
| Открыть порт роутера в LAN | `router.firewall.lanTCPPorts` / `lanUDPPorts` |
| Открыть порт роутера на WAN | `router.firewall.extraInputRules` |
| Проброс порта | `router.firewall.portForwards` |
| Запрет / блокировка | своя таблица `networking.nftables.tables.<имя>` с `priority filter - 10` |
| Заблокировать сайт | `router.dns.blocklist.deny` |
| Собрать без применения | `sudo nixos-rebuild build --flake .#nixrouter` |
| Применить | `sudo nixos-rebuild switch --flake .#nixrouter` |
| Применить с автооткатом | GUIDE.md, раздел 6 |
| Откат | `sudo nixos-rebuild switch --rollback` |
| Что изменится | `nix store diff-closures /run/current-system ./result` |
| Обновить пакеты | `nix flake update` → `switch` → commit |
| Логи сервиса | `journalctl -u <unit> -b` |
| Ruleset firewall | `sudo nft list ruleset` |
| Маршрут до адреса | `ip route get <адрес> [from <src> iif <if>]` |
