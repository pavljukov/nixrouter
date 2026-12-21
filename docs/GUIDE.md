# nixrouter — руководство

Полное описание того, что и как сделано в этом репозитории, и как работать с
роутером в повседневной жизни. Общие приёмы работы с NixOS (пакеты, опции,
маршруты, firewall) с примерами — в [NIXOS-HOWTO.md](NIXOS-HOWTO.md).

Содержание:

1. [Что это и из чего состоит](#1-что-это-и-из-чего-состоит)
2. [Схема сети и адресация](#2-схема-сети-и-адресация)
3. [Структура репозитория](#3-структура-репозитория)
4. [Как это устроено: по подсистемам](#4-как-это-устроено-по-подсистемам)
5. [Как была выполнена установка](#5-как-была-выполнена-установка)
6. [Рабочий процесс: как вносить изменения](#6-рабочий-процесс-как-вносить-изменения)
7. [Типовые задачи (рецепты)](#7-типовые-задачи-рецепты)
8. [Секреты (sops-nix)](#8-секреты-sops-nix)
9. [Обновления](#9-обновления)
10. [Откат и восстановление](#10-откат-и-восстановление)
11. [Диагностика](#11-диагностика)
12. [Безопасность: что сделано и что помнить](#12-безопасность-что-сделано-и-что-помнить)
13. [Расширение: WireGuard, PBR, BIRD/BGP, VLAN](#13-расширение-wireguard-pbr-birdbgp-vlan)
14. [Справочник опций router.*](#14-справочник-опций-router)

---

## 1. Что это и из чего состоит

`nixrouter` — роутер на NixOS (x86-64), целиком описанный кодом в этом
репозитории. На машине нет ни одной ручной настройки: всё, что она делает,
следует из файлов здесь. Изменения вносятся через git, применяются командой
`nixos-rebuild` или автоматически (GitOps), а любое изменение можно откатить.

| Задача | Чем решается |
|---|---|
| Декларативная конфигурация, воспроизводимость | Nix Flakes (`flake.nix` + `flake.lock`) |
| Версионирование, ревью, автоприменение | Git + GitHub Actions (CI) + `system.autoUpgrade` (GitOps) |
| Интерфейсы, DHCP-клиент на WAN, IPv6 PD и RA, маршрутизация, PBR | systemd-networkd |
| DNS (кеш, локальная зона `.lan`), DHCP-сервер, резервации | dnsmasq |
| Блокировка рекламы и трекеров | список HaGeZi Multi PRO → dnsmasq |
| Firewall, NAT, проброс портов, перехват DNS | nftables |
| IPv4/IPv6 forwarding, hardening ядра | sysctl |
| Удалённый доступ | SSH только по ключу; WireGuard (`wg0`) |
| Секреты в git | sops-nix (age) |
| Динамическая маршрутизация | BIRD 2 (каркас, выключен) |

Принципы:

* **Модульность.** Каждая подсистема — отдельный модуль в `modules/router/`.
  Модули читают только опции `router.*` (`modules/router/options.nix`).
  Хост (`hosts/nixrouter/default.nix`) только задаёт значения.
* **Минимализм.** Нет NetworkManager, systemd-resolved, встроенного firewall
  NixOS, документации, шрифтов. Только то, что нужно роутеру.
* **Безопасность по умолчанию.** Всё входящее запрещено, кроме явно
  разрешённого; SSH без паролей; секреты зашифрованы.
* **Infrastructure as Code.** Состояние роутера = коммит в git.

## 2. Схема сети и адресация

```
                 Провайдер / офисная сеть 10.48.12.0/24
                              │  шлюз 10.48.12.1
                              │
                      enp2s0 (WAN) 10.48.12.12  — DHCP от провайдера
                   ┌──────────┴───────────┐
                   │      nixrouter       │  wg0 10.100.0.1/24 (udp/51820)
                   └──────────┬───────────┘
                      enp3s0 (LAN)
                              │  192.168.50.1/24
                              │  fde3:c957:c95:1::1/64 (ULA)
                              │  + <префикс провайдера>:1::1/64 (если выдан)
                     клиенты LAN
```

| Сеть | Значение |
|---|---|
| WAN | `enp2s0`, DHCPv4 (просим 10.48.12.12), IPv6 RA/DHCPv6, запрос префикса /60 |
| LAN IPv4 | `192.168.50.0/24`, роутер `.1` |
| Пул DHCP | `192.168.50.100` – `192.168.50.249`, аренда 12 ч |
| Статические адреса | рекомендуется брать `192.168.50.2` – `.99` (вне пула) |
| LAN IPv6 | ULA `fde3:c957:c95:1::/64` + /64 из делегированного префикса; адреса клиентам — SLAAC |
| DNS для клиентов | `192.168.50.1` и `fde3:c957:c95:1::1`, домен `lan` |
| WireGuard | `10.100.0.0/24`, роутер `.1`, порт `51820/udp` |
| Upstream DNS | 9.9.9.9, 149.112.112.112 (Quad9), 1.1.1.1 (Cloudflare) |

## 3. Структура репозитория

```
flake.nix                    входы (nixpkgs 26.11, sops-nix, blocklist) и выходы
flake.lock                   точные версии всех входов (воспроизводимость)
hosts/nixrouter/
  default.nix                ← ВСЕ настройки этого роутера
  hardware-configuration.nix диски, модули initrd (сгенерировано)
modules/router/
  default.nix                список модулей роли
  options.nix                описание опций router.* (типы, значения по умолчанию)
  lib.nix                    вычисляемые значения (адреса, список внутренних интерфейсов)
  base.nix                   Nix, загрузчик, администратор, утилиты
  ssh.nix                    OpenSSH
  sops.nix                   sops-nix
  sysctl.nix                 forwarding, hardening ядра, BBR
  networkd.nix               WAN/LAN в systemd-networkd, IPv6 PD и RA
  nftables.nix               firewall, NAT, проброс портов, перехват DNS, PBR-метки
  dnsmasq.nix                DNS и DHCP
  adblock.nix                генерация блок-листа для dnsmasq
  pbr.nix                    таблицы маршрутизации для PBR
  wireguard.nix              wg0
  bird.nix                   BIRD 2
  gitops.nix                 автоприменение из git
  tuning.nix                 производительность: flowtable, IRQ, RPS, governor, watchdog
secrets/router.yaml          зашифрованные секреты (sops)
.sops.yaml                   кто может расшифровать секреты
.github/workflows/check.yml  CI: форматирование + полная сборка
docs/GUIDE.md                это руководство
docs/NIXOS-HOWTO.md          работа с NixOS на примере роутера
```

Каждый файл подробно прокомментирован — при сомнениях читайте комментарии в
самом модуле.

## 4. Как это устроено: по подсистемам

### 4.1. Flake и воспроизводимость

`flake.nix` объявляет входы, `flake.lock` фиксирует их точные ревизии и хеши.
Поэтому один и тот же коммит на любой машине собирает бит-в-бит одну и ту же
систему. Обновление пакетов — это явное действие (`nix flake update`) и
отдельный коммит, который можно откатить.

Выход `nixosConfigurations.nixrouter` собирается из трёх слоёв модулей:
`sops-nix` → `modules/router` (опции и логика) → `hosts/nixrouter` (значения).

### 4.2. systemd-networkd (`networkd.nix`)

* **WAN** (`10-wan.network`): DHCPv4 с `ClientIdentifier=mac` и
  `RequestAddress=10.48.12.12` — адрес стабилен. DNS/имя от провайдера
  игнорируются. Для IPv6 принимаются RA и запускается DHCPv6 с запросом
  делегированного префикса `/60` (`PrefixDelegationHint`).
* **LAN** (`20-lan.network`): статические `192.168.50.1/24` и
  `fde3:c957:c95:1::1/64`. `ConfigureWithoutCarrier` — адреса есть даже без
  кабеля. `DHCPPrefixDelegation` берёт /64 (SubnetId 1) из префикса
  провайдера, `IPv6SendRA` рассылает RA с обоими префиксами, DNS (RDNSS) и
  доменом `lan`. Клиенты сами настраивают IPv6 (SLAAC).
* NetworkManager и systemd-resolved выключены.
* Загрузка ждёт только WAN (`wait-online --interface=enp2s0`).

Если провайдер не даёт IPv6 (как сейчас) — внутри LAN работает ULA, в
интернет клиенты ходят по IPv4.

### 4.3. dnsmasq (`dnsmasq.nix`)

* Слушает только `lo`, `enp3s0` и `wg0` (`bind-dynamic`); на WAN не слушает.
* Upstream — `router.dns.upstream`, `/etc/resolv.conf` не читается.
* Защита: `domain-needed`, `bogus-priv`, `stop-dns-rebind`.
* Локальная зона `.lan`: клиенты DHCP регистрируются как `<имя>.lan`, роутер —
  `nixrouter.lan`. Запросы `*.lan` никогда не уходят наружу.
* DHCPv4: пул, шлюз, DNS, домен поиска, резервации из
  `router.lan.staticLeases`, `dhcp-authoritative`.
* Сам роутер тоже использует dnsmasq (`nameserver 127.0.0.1`).

### 4.4. Блокировка рекламы (`adblock.nix`)

* Источник — flake input `blocklist` (HaGeZi Multi PRO, ~236 тыс. доменов):
  реклама, трекеры, телеметрия, фишинг, malware.
* При сборке список нормализуется, к нему добавляется `deny`, вычитается
  `allow`, и каждая строка превращается в `local=/домен/` — dnsmasq отвечает
  `NXDOMAIN` на домен и все его поддомены.
* `allow` превращается в `server=/домен/#` — такой домен резолвится всегда,
  даже если заблокирован родитель.
* Блок-лист — часть системы: URL привязан к конкретному коммиту HaGeZi, хеш
  закреплён в `flake.lock`. Меняется только через `./scripts/update-blocklist.sh`
  и коммит, откатывается вместе с системой.
* nftables перенаправляет **любой** DNS-запрос (порт 53) из LAN на роутер —
  прописать на клиенте `8.8.8.8`, чтобы обойти блокировку, не получится.
  DNS-over-HTTPS/TLS так не перехватываются (это ограничение подхода).

Важно: HaGeZi Pro намеренно не блокирует некоторые домены, ломающие сайты
(например `doubleclick.net`, `googleadservices.com`). Их можно добавить в
`router.dns.blocklist.deny`.

### 4.5. nftables (`nftables.nix`)

Один ruleset семьи `inet` (IPv4+IPv6), при применении полностью заменяет
предыдущий (`flushRuleset`). Синтаксис проверяется `nft -c` при сборке.

| Цепочка | Политика | Разрешено |
|---|---|---|
| `prerouting_raw` | accept | с WAN отбрасываются пакеты с немаршрутизируемым источником (мягкий rp_filter) |
| `input` | **drop** | established/related; `lo`; нужный ICMP/ICMPv6 (ping с лимитом); из LAN/wg0 — tcp 22,53 и udp 53,67; с WAN — ответы DHCP/DHCPv6, WireGuard 51820/udp, SSH только из `10.48.12.0/24` и `10.48.13.0/24` (VPN администратора) (не более 10 новых соединений/мин) |
| `forward` | **drop** | MSS clamping; established/related; anti-spoofing LAN; нужный ICMPv6; LAN/wg0 → WAN; LAN ↔ wg0; WAN → LAN только для DNAT (проброс портов) |
| `output` | accept | всё |
| `nat prerouting` | — | перехват DNS из LAN/wg0 на роутер; DNAT пробросов |
| `nat postrouting` | — | masquerade IPv4 на WAN (IPv6 без NAT) |
| `mangle prerouting` | — | только если заданы `router.pbr.markRules` |

### 4.6. sysctl (`sysctl.nix`)

Включены `net.ipv4/ipv6.conf.all.forwarding`. Выключены ICMP redirects и
source routing, включены syncookies и логирование martians. Строгий
`rp_filter` ядра выключен (ломает PBR) — его заменяет правило nftables.
Очередь `fq` + `bbr`, `nf_conntrack_max = 262144`.

### 4.7. SSH (`ssh.nix`)

Только пользователь `ipavlyukov`, только по ключу (`publickey`), root-логин
запрещён, пароли и keyboard-interactive выключены, `MaxAuthTries 3`.
Ключи — `router.ssh.authorizedKeys`. sudo — без пароля, только для `wheel`.

### 4.8. sops-nix (`sops.nix`, `.sops.yaml`, `secrets/`)

Секреты лежат в git зашифрованными. Хост расшифровывает их своим SSH-ключом
`/etc/ssh/ssh_host_ed25519_key` (конвертируется в age) при активации в
`/run/secrets/` (tmpfs, только в RAM). Администратор редактирует их своим
age-ключом. Подробно — раздел 8.

Сейчас в `secrets/router.yaml` один секрет: `wireguard/private-key`.

### 4.9. WireGuard (`wireguard.nix`)

`wg0` создаётся networkd, ключ — из sops (`/run/secrets/wireguard/private-key`,
доступен только `systemd-network`). Адрес `10.100.0.1/24`, порт 51820.
`wg0` — внутренний интерфейс: пиры получают DNS (с блокировкой), SSH, доступ
в LAN и интернет через NAT. Пиров пока нет.

Публичный ключ роутера: `3t/RbjNKveXAnZ3jHQxATI97KZC86eC/ZSPSkcR5tgY=`

### 4.10. GitOps (`gitops.nix`) и CI

* **CI** (`.github/workflows/check.yml`) на каждый push: `nix fmt --check` и
  `nix flake check` — полная сборка системы (включая проверку nft-ruleset,
  sshd, dnsmasq).
* **Автоприменение**: таймер `nixos-upgrade.timer` ежедневно в ~04:00
  (+ до 15 мин случайной задержки) выполняет
  `nixos-rebuild switch --flake github:pavljukov/nixrouter#nixrouter`.
  Используется закоммиченный `flake.lock`, перезагрузка не выполняется.

### 4.11. Железо и оптимизация (`tuning.nix`)

| Компонент | Что стоит |
|---|---|
| CPU | Intel Celeron N3160 (Braswell/Airmont), 4 ядра, 1.6–2.24 ГГц, TDP 6 Вт, AES-NI |
| RAM | 8 ГБ |
| Диск | SATA SSD 256 ГБ (AMD R5MS256G5) |
| Сеть | 2× Realtek RTL8111H/8168H (драйвер `r8169`, прошивка `rtl8168h-2`), 1 Гбит/с, одна очередь RX/TX, ring 256 (максимум) |
| Watchdog | Intel iTCO (`iTCO_wdt`) |
| Плата | Aptio CRB, BIOS 5.11 (07/2023) |

Слабое место — CPU: у сетевых карт одна очередь, без настройки ядро направляет
прерывания обеих карт на одно ядро, и при нагрузке оно упирается в 100% softirq.
Поэтому:

| Оптимизация | Что делает | Где |
|---|---|---|
| **flowtable (fast path)** | пакеты установленных TCP/UDP-соединений WAN↔LAN пересылаются с ingress-хука, минуя маршрутизацию и цепочки firewall. Главный выигрыш на слабом CPU | `router.tuning.flowOffload`, nftables.nix |
| **IRQ affinity** | прерывание WAN → CPU0, LAN → CPU1 | `router.tuning.nics.<if>.irqCpu`, сервис `nic-affinity` |
| **RPS/RFS** | разбор принятых пакетов раскидывается по остальным ядрам (программная замена RSS): WAN → ядра 1–3 (`e`), LAN → 0,2,3 (`d`) | `router.tuning.nics.<if>.rpsCpus` |
| **netdev_budget 600 / 4000 мкс, backlog 4096** | больше пакетов за проход softirq, длиннее очередь для RPS | tuning.nix |
| **governor `performance`** | постоянная максимальная частота — меньше задержка; цена ~1 Вт | `router.tuning.cpuGovernor` |
| **аппаратный watchdog** | systemd «кормит» iTCO; если система зависнет на 30 с — плата перезагрузится сама | `router.tuning.watchdog` |
| **`noatime`** | меньше записей на SSD | hosts/nixrouter/default.nix |
| прошивки и микрокод | явно включены (`rtl8168h-2`, microcode Intel) | hosts/nixrouter/default.nix |

Что уже было оптимально и не трогалось: у `r8169` по умолчанию включены
`napi_defer_hard_irqs=1` и `gro_flush_timeout=20000` (мягкое объединение
прерываний), ring-буферы на максимуме, TSO/GSO/GRO и checksum offload включены,
TRIM по таймеру (`fstrim.timer`), планировщик диска `mq-deadline`,
таблица conntrack 262144. EEE картой не поддерживается.

Особенности flowtable:

* в fast path попадает только соединение, уже разрешённое forward-цепочкой;
  новые соединения всегда проходят firewall целиком;
* трафик `wg0` в fast path не идёт (туннель обрабатывается отдельно);
* счётчики правил forward не видят пакеты offload-соединений — смотрите
  `sudo conntrack -L | grep OFFLOAD`;
* `r8169` выделяет IRQ заново при каждом поднятии интерфейса, поэтому сервис
  `nic-affinity` ждёт, пока networkd поднимет карты. Если интерфейс
  переподнимали вручную (`ip link set down/up`), выполните
  `sudo systemctl restart nic-affinity`;
* на x86 смена привязки MSI-прерывания вступает в силу на следующем
  прерывании: пока у порта нет линка, `effective_affinity` может показывать
  старое ядро — это нормально;
* при сборке проверка ruleset идёт без строки `devices` (в песочнице нет
  сетевых карт) — `preCheckRuleset` в nftables.nix.

Проверка:

```sh
sudo nft list flowtables
sudo conntrack -L | grep -c OFFLOAD      # соединения в fast path
grep enp /proc/interrupts               # прерывания: enp2s0 на CPU0, enp3s0 на CPU1
cat /sys/class/net/enp*/queues/rx-0/rps_cpus
systemctl show -p RuntimeWatchdogUSec   # 30s
mpstat -P ALL 1                         # (nix-shell -p sysstat) загрузка ядер под трафиком
```

Замер пропускной способности: клиент в LAN — `iperf3 -s`, хост снаружи
(в 10.48.12.0/24) — через проброс порта 5201 или наоборот
`iperf3 -c <клиент> -P 4 -t 30`, одновременно `mpstat` на роутере.
Если на гигабите одно ядро упирается в 100% `%soft` — можно поиграть
`rpsCpus` и параметрами `ethtool -C` (rx-usecs) у r8169.

## 5. Как была выполнена установка

Для истории и на случай повторной установки:

1. На хосте стояла чистая NixOS 26.11 с NetworkManager (конфиг в `/etc/nixos`).
2. Подключение по SSH шло **через WAN** (10.48.12.0/24), поэтому:
   * SSH с WAN разрешён из этой сети (`wanSshSources`);
   * DHCP-клиенту networkd задан тот же client-id (MAC), что был у
     NetworkManager, и `RequestAddress=10.48.12.12` — адрес не сменился.
3. `hardware-configuration.nix` скопирован из `/etc/nixos`.
4. Сгенерирован age-ключ администратора (`age-keygen -pq=false`, классический
   X25519 — sops не смешивает post-quantum и обычные ключи) в
   `~/.config/sops/age/keys.txt`; age-ключ хоста получен `ssh-to-age`.
5. Сгенерирован ключ WireGuard и зашифрован в `secrets/router.yaml`.
6. Сборка и проверка на хосте: `nix build .#nixosConfigurations.nixrouter.config.system.build.toplevel`.
7. Безопасное применение с «мёртвой рукой»:
   * таймер на 5 минут, возвращающий старую конфигурацию;
   * `switch-to-configuration test` новой (без записи в загрузчик);
   * проверка SSH, DNS, firewall → таймер отменён → `nixos-rebuild switch`.
8. Перезагрузка для проверки чистого старта на новом ядре.

`/etc/nixos/configuration.nix` больше не используется (каналы выключены);
его можно удалить или оставить как историю.

## 6. Рабочий процесс: как вносить изменения

Рабочая копия репозитория лежит на роутере: `~/nixrouter`
(можно работать и с любой другой машины — см. ниже).

### Обычный цикл

```sh
ssh ipavlyukov@10.48.12.12
cd ~/nixrouter
git pull

micro hosts/nixrouter/default.nix          # правим значения

nix fmt -- $(git ls-files '*.nix')         # форматирование
sudo nixos-rebuild build --flake .#nixrouter   # только собрать (проверка)
sudo nixos-rebuild switch --flake .#nixrouter  # применить

git add -A
git commit -m "lan: резервация для nas"
git push                                   # CI проверит, GitOps применит то же самое
```

> Flake видит только файлы, известные git. Новый файл без `git add` при
> сборке «не существует».

### Безопасное применение рискованных изменений

Для правок сети, firewall или SSH, которые могут отрезать доступ:

```sh
sudo nixos-rebuild build --flake .#nixrouter
# через 5 минут автоматически вернётся текущая конфигурация
sudo systemd-run --on-active=300 --unit=rollback \
  /nix/var/nix/profiles/system/bin/switch-to-configuration test
sudo ./result/bin/switch-to-configuration test
```

Затем **из нового SSH-окна** проверить доступ. Всё хорошо:

```sh
sudo systemctl stop rollback.timer
sudo nixos-rebuild switch --flake .#nixrouter
```

Доступ пропал — ничего не делать: через 5 минут роутер вернётся в прежнее
состояние сам (режим `test` не меняет загрузчик, так что и перезагрузка тоже
вернёт старую конфигурацию).

### Работа с другой машины

С машины, где есть Nix:

```sh
git clone git@github.com:pavljukov/nixrouter.git && cd nixrouter
nixos-rebuild switch --flake .#nixrouter \
  --target-host ipavlyukov@10.48.12.12 --sudo
```

Либо просто push в `main` — и подождать GitOps (или запустить его сразу:
`ssh ipavlyukov@10.48.12.12 sudo systemctl start nixos-upgrade`).

## 7. Типовые задачи (рецепты)

Все правки — в `hosts/nixrouter/default.nix`, затем `nixos-rebuild switch` и
коммит.

**Закрепить IP за устройством (резервация DHCP):**

```nix
router.lan.staticLeases = [
  { mac = "aa:bb:cc:dd:ee:ff"; ip = "192.168.50.10"; name = "nas"; }
];
```

Устройство будет доступно как `nas` и `nas.lan`. MAC можно посмотреть в
`/var/lib/dnsmasq/dnsmasq.leases`.

**Пробросить порт снаружи:**

```nix
router.firewall.portForwards = [
  { proto = "tcp"; port = 8443; to = "192.168.50.10"; toPort = 443; }
];
```

**Сайт сломался из-за блокировки:**

```sh
dig проблемный.домен @127.0.0.1   # status: NXDOMAIN = заблокирован
grep -c 'local=/проблемный.домен/' $(grep -o '/nix/store/[^ ]*blocklist.conf' \
  $(systemctl cat dnsmasq | grep -o '/nix/store/[^ ]*dnsmasq.conf' | head -1))
```

Обычно блокируется не сам сайт, а один из его доменов (CDN, API) — его
видно в инструментах разработчика браузера (вкладка Network).

```nix
router.dns.blocklist.allow = [ "cdn.example.com" ];
```

**Заблокировать домен дополнительно:**

```nix
router.dns.blocklist.deny = [ "doubleclick.net" "googleadservices.com" ];
```

**Временно выключить блокировку:** `router.dns.blocklist.enable = false;`

**Сменить upstream DNS:**

```nix
router.dns.upstream = [ "77.88.8.8" "77.88.8.1" ];
```

**Открыть сервис роутера для LAN** (например, iperf3 на 5201):

```nix
router.firewall.lanTCPPorts = [ 22 53 5201 ];
```

**Добавить SSH-ключ администратора:** дописать в `router.ssh.authorizedKeys`.

**Запретить SSH с WAN:** `router.firewall.wanSshSources = [ ];` (тогда доступ
только из LAN или через WireGuard — сначала убедитесь, что он у вас есть!).

**Сменить подсеть LAN:** изменить `address`, `subnet`, `dhcpRange` в
`router.lan.ipv4` (и адреса в `staticLeases`).

## 8. Секреты (sops-nix)

### Ключи

| Ключ | Где | Для чего |
|---|---|---|
| admin (age) | `~/.config/sops/age/keys.txt` на роутере | редактирование секретов |
| хост (age из SSH) | `/etc/ssh/ssh_host_ed25519_key` | расшифровка при активации |

**Сделайте резервную копию `~/.config/sops/age/keys.txt`** (менеджер
паролей). Без неё секреты нельзя будет изменить; без ключа хоста (при
переустановке) — расшифровать на роутере.

### Редактирование

```sh
cd ~/nixrouter
nix develop                     # sops, age, ssh-to-age, wg
sops secrets/router.yaml        # откроется $EDITOR с расшифрованным файлом
git commit -am "secrets: ..." && sudo nixos-rebuild switch --flake .#nixrouter
```

### Добавить новый секрет

1. `sops secrets/router.yaml` → добавить ключ, например `ddns/token: ...`.
2. В модуле объявить его:
   ```nix
   sops.secrets."ddns/token" = { owner = "someuser"; };
   ```
3. Использовать путь `config.sops.secrets."ddns/token".path`
   (= `/run/secrets/ddns/token`). Никогда не вставлять значение секрета в
   Nix-код — оно попадёт в `/nix/store`, доступный всем.

### Перенос на новое железо / переустановка

Новый хост — новый SSH-ключ:

```sh
ssh-to-age < /etc/ssh/ssh_host_ed25519_key.pub   # на новом хосте
# заменить ключ &nixrouter в .sops.yaml, затем (с admin-ключом):
sops updatekeys secrets/router.yaml
```

### Ротация ключа WireGuard

```sh
wg genkey                    # новый приватный ключ
sops secrets/router.yaml     # вставить в wireguard/private-key
echo '<ключ>' | wg pubkey    # новый публичный — раздать пирам
```

## 9. Обновления

```sh
cd ~/nixrouter
nix flake update               # nixpkgs и sops-nix (блок-лист — скриптом ниже)
nix flake update nixpkgs       # только пакеты/NixOS
./scripts/update-blocklist.sh  # только блок-лист (свежий коммит HaGeZi)
sudo nixos-rebuild switch --flake .#nixrouter
git commit -am "flake: update" && git push
```

* Список изменений входов виден в `git diff flake.lock`.
* Новое ядро начинает работать после перезагрузки (`sudo reboot`).
* Переход на новый релиз NixOS (например 27.05): поменять
  `nixos-26.11` в `flake.nix`, `nix flake update`, собрать, прочитать
  release notes. `system.stateVersion` **не трогать**.
* Блок-лист у HaGeZi обновляется несколько раз в день; обновлять его
  раз в неделю-месяц вполне достаточно. `nix flake update` его не трогает:
  URL закреплён за коммитом, обновление — только скриптом
  `./scripts/update-blocklist.sh` (он подставляет свежий коммит в `flake.nix`
  и пересчитывает `flake.lock`).

## 10. Откат и восстановление

* **Предыдущая конфигурация:** `sudo nixos-rebuild switch --rollback`.
* **Список поколений:** `nixos-rebuild list-generations`.
* **Не загружается / нет сети:** подключить монитор и клавиатуру, в меню
  systemd-boot выбрать предыдущее поколение (хранится 10 последних).
* **Откат через git:** `git revert <коммит>` + push (GitOps применит) или
  `nixos-rebuild switch`.
* **Полная переустановка:** установить NixOS, склонировать репозиторий,
  взять новый `hardware-configuration.nix`, обновить ключ хоста в
  `.sops.yaml` (раздел 8), `nixos-rebuild switch --flake .#nixrouter`.

## 11. Диагностика

| Что проверить | Команда |
|---|---|
| Состояние интерфейсов | `networkctl`, `networkctl status enp2s0` |
| Адреса и маршруты | `ip -br a`, `ip r`, `ip -6 r`, `ip rule` |
| Логи сети | `journalctl -u systemd-networkd -b` |
| Упавшие сервисы | `systemctl --failed` |
| DNS работает | `dig example.com @127.0.0.1` |
| Домен заблокирован? | `dig домен @127.0.0.1` → `NXDOMAIN` |
| Аренды DHCP | `cat /var/lib/dnsmasq/dnsmasq.leases` |
| Логи dnsmasq | `journalctl -u dnsmasq -f` |
| Ruleset | `sudo nft list ruleset` |
| Счётчики дропов | `sudo nft list chain inet filter prerouting_raw`, `... forward` |
| Соединения/NAT | `sudo conntrack -L`, `sudo conntrack -C` |
| Трафик | `sudo iftop -i enp2s0`, `sudo tcpdump -ni enp3s0 port 67` |
| WireGuard | `sudo wg show` |
| Секреты | `sudo ls -l /run/secrets/`, `journalctl -b \| grep sops` |
| GitOps | `systemctl list-timers nixos-upgrade.timer`, `journalctl -u nixos-upgrade` |
| Итоговые конфиги | `/etc/systemd/network/`, `systemctl cat dnsmasq` |

Клиент в LAN не получает адрес: кабель (`networkctl` → `enp3s0` должен быть
`routable`/`configured`), `journalctl -u dnsmasq`, `tcpdump -ni enp3s0 port 67 or port 68`.

## 12. Безопасность: что сделано и что помнить

Сделано:

* Входящий трафик запрещён по умолчанию (input/forward drop).
* На WAN открыты только SSH (из одной сети, с лимитом) и WireGuard.
  DNS/DHCP на WAN не слушают вообще.
* SSH: только ключ, только один пользователь, без root.
* Anti-spoofing (LAN и WAN), защита от DNS rebinding, hardening sysctl.
* Секреты зашифрованы, в `/nix/store` не попадают, расшифровываются в RAM.
* Меню загрузчика нельзя редактировать (нет `init=/bin/sh`).
* Каждое изменение проходит через git и CI; любое можно откатить.

Помнить:

1. **Резервная копия admin age-ключа** (`~/.config/sops/age/keys.txt`).
2. **GitOps применяет `main` автоматически** в ~04:00. Сломанный коммит
   дойдёт до роутера сам — пушьте в `main` только то, что собралось, и
   дожидайтесь зелёного CI (для крупных правок — через ветку и PR).
   Выключить: `router.gitops.enable = false`.
3. **SSH с WAN открыт для 10.48.12.0/24 и 10.48.13.0/24 (VPN).** Если WAN станет настоящим
   интернетом — сузить `wanSshSources` или очистить и ходить через WireGuard.
4. Пароль пользователя (для локальной консоли) хранится не в git, а в
   `/etc/shadow`, задаётся `passwd`.
5. Репозиторий публичный: в нём не должно быть ничего секретного в открытом
   виде (только зашифрованное sops).

## 13. Расширение: WireGuard, PBR, BIRD/BGP, VLAN

### WireGuard: добавить клиента

На клиенте:

```sh
wg genkey | tee client.key | wg pubkey > client.pub
```

В `hosts/nixrouter/default.nix`:

```nix
router.wireguard.peers = [
  { name = "laptop"; publicKey = "<client.pub>"; allowedIPs = [ "10.100.0.2/32" ]; }
];
```

Конфиг клиента:

```ini
[Interface]
PrivateKey = <client.key>
Address = 10.100.0.2/32
DNS = 10.100.0.1

[Peer]
PublicKey = 3t/RbjNKveXAnZ3jHQxATI97KZC86eC/ZSPSkcR5tgY=
Endpoint = <внешний адрес роутера>:51820
AllowedIPs = 10.100.0.0/24, 192.168.50.0/24   # или 0.0.0.0/0 — весь трафик
PersistentKeepalive = 25
```

Чтобы пустить весь трафик клиента через роутер, клиенту `AllowedIPs = 0.0.0.0/0`
— NAT и forward для `wg0` уже настроены.

### Policy-Based Routing

Пример: половина LAN (`.128/25`) и трафик с меткой 1 уходят в таблицу `vpn`,
маршрут по умолчанию в которой — через WireGuard-туннель к VPN-провайдеру.

```nix
router.pbr = {
  tables.vpn = 100;
  rules = [
    { From = "192.168.50.128/25"; Table = "vpn"; Priority = 1000; }
    { FirewallMark = 1; Table = "vpn"; Priority = 1001; }
  ];
  # метка 1 для трафика к определённой сети
  markRules = ''iifname "enp3s0" ip daddr 203.0.113.0/24 meta mark set 1'';
};

# маршрут в таблицу vpn — на линке, который её обслуживает
systemd.network.networks."30-wg0".routes = [
  { Destination = "0.0.0.0/0"; Table = "vpn"; }
];
```

Для отдельного туннеля к VPN-провайдеру удобнее завести ещё один netdev
(`wg1`) по образцу `wireguard.nix`. Для трафика, выходящего через новый
интерфейс, добавить forward/masquerade через `router.firewall.extraForwardRules`.
Проверка: `ip rule`, `ip route show table vpn`, `ip route get 1.1.1.1 from 192.168.50.200 iif enp3s0`.

### BIRD 2 / BGP

```nix
router.bird = {
  enable = true;
  routerId = "10.100.0.1";
  extraConfig = ''
    protocol bgp peer1 {
      local as 65001;
      neighbor 10.100.0.2 as 65002;
      ipv4 { import all; export none; };
    }
  '';
};
router.firewall.extraInputRules = ''
  iifname "wg0" ip saddr 10.100.0.2 tcp dport 179 accept
'';
```

Чтобы полученные маршруты попали в ядро, разрешить экспорт в протоколе
`kernel4` (в `bird.nix` по умолчанию `export none` — безопасно). Конфиг
проверяется `bird -p` при сборке. Состояние: `sudo birdc show protocols`.

### VLAN

VLAN в systemd-networkd — netdev + привязка к физическому интерфейсу:

```nix
systemd.network.netdevs."40-vlan20" = {
  netdevConfig = { Name = "vlan20"; Kind = "vlan"; };
  vlanConfig.Id = 20;
};
systemd.network.networks."20-lan".vlan = [ "vlan20" ];
systemd.network.networks."40-vlan20" = {
  matchConfig.Name = "vlan20";
  address = [ "192.168.20.1/24" ];
};
```

Затем добавить `dhcp-range` для `vlan20` в dnsmasq и правила nftables
(разрешить/запретить доступ из VLAN в LAN и интернет). Хороший следующий шаг
— вынести это в опцию `router.vlans` по образцу остальных модулей.

## 14. Справочник опций router.*

Полные описания и типы — в `modules/router/options.nix`.

| Опция | По умолчанию | Назначение |
|---|---|---|
| `adminUser` | — | администратор |
| `ssh.authorizedKeys` | `[]` | SSH-ключи администратора |
| `wan.interface` | — | WAN-интерфейс |
| `wan.requestAddress` | `null` | желаемый IPv4 от DHCP провайдера |
| `wan.ipv6.prefixDelegationHint` | `60` | размер запрашиваемого префикса |
| `lan.interface` | — | LAN-интерфейс |
| `lan.domain` | `"lan"` | локальная DNS-зона |
| `lan.ipv4.address` / `subnet` | — | адрес роутера / подсеть LAN |
| `lan.ipv4.dhcpRange.start` / `end` | — | пул DHCP |
| `lan.ipv4.leaseTime` | `"12h"` | время аренды |
| `lan.ipv6.ulaPrefix` | `null` | ULA /64 для LAN |
| `lan.staticLeases` | `[]` | резервации `{ mac, ip, name }` |
| `dns.upstream` | Quad9, Cloudflare | вышестоящие DNS |
| `dns.redirectLan` | `true` | перехват DNS из LAN |
| `dns.blocklist.enable` | `false` | блокировка рекламы |
| `dns.blocklist.sources` / `deny` / `allow` | `[]` | списки / доп. блок / исключения |
| `firewall.lanTCPPorts` | `[22 53]` | TCP-сервисы роутера для LAN |
| `firewall.lanUDPPorts` | `[53 67]` | UDP-сервисы роутера для LAN |
| `firewall.wanSshSources` | `[]` | откуда SSH с WAN |
| `firewall.portForwards` | `[]` | пробросы `{ proto, port, to, toPort }` |
| `firewall.extraInputRules` / `extraForwardRules` | `""` | свои правила nft |
| `pbr.tables` / `rules` / `markRules` | пусто | Policy-Based Routing |
| `wireguard.enable` | `false` | wg0 |
| `wireguard.listenPort` / `address` / `peers` | `51820` / `10.100.0.1/24` / `[]` | параметры wg0 |
| `bird.enable` / `routerId` / `extraConfig` | `false` / `null` / `""` | BIRD 2 |
| `gitops.enable` / `flake` / `dates` | `false` / — / `"04:00"` | автоприменение из git |
| `tuning.flowOffload` | `true` | fast path nftables (flowtable) |
| `tuning.nics.<if>.irqCpu` / `rpsCpus` | `null` | привязка прерываний / маска ядер RPS |
| `tuning.cpuGovernor` | `null` | cpufreq governor |
| `tuning.watchdog` | `false` | аппаратный watchdog |
