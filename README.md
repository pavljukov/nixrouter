# NixRouter

Домашний/офисный маршрутизатор на NixOS 26.11. Конфигурация классическая
(`/etc/nixos`, без flakes и экспериментальных функций), git — только для
истории изменений и резервной копии.

| Задача | Чем решается | Файл |
|---|---|---|
| Сеть (WAN по DHCP, LAN, IPv6) | systemd-networkd | `modules/network.nix` |
| Firewall и NAT | nftables | `modules/firewall.nix` |
| DNS, DHCP | dnsmasq | `modules/dnsmasq.nix` |
| Блокировка рекламы | dnsmasq + список HaGeZi | `modules/adblock.nix` |
| VPN | WireGuard (через networkd) | `modules/wireguard.nix` |
| Динамическая маршрутизация | BIRD 3 | `modules/bird.nix` |
| Оптимизация под железо | IRQ, RPS, flowtable, watchdog | `modules/tuning.nix` |
| Версия пакетов | закреплённый выпуск nixos-26.11 | `nixpkgs.nix` |

Подробная инструкция с примерами: [docs/HOWTO.md](docs/HOWTO.md).

## Устройство

```
/etc/nixos/                 ← этот репозиторий
├── system.nix              точка входа nixos-rebuild (берёт nixpkgs из nixpkgs.nix)
├── nixpkgs.nix             закреплённая версия nixpkgs: URL выпуска + хеш
├── configuration.nix       система: загрузка, Nix, пользователь, SSH, пакеты
├── hardware-configuration.nix  диски, модули ядра (сгенерирован)
├── router.nix              ВСЕ параметры сети: интерфейсы, адреса, DHCP,
│                           проброс портов, пиры WireGuard, доступ по SSH
├── modules/                логика (обычно править не нужно)
├── update-nixpkgs.sh       обновление версии nixpkgs
└── docs/HOWTO.md
```

Схема сети:

```
интернет ── enp2s0 (WAN, DHCP 10.48.12.12) ── nixrouter ── enp3s0 (LAN 192.168.50.1/24)
                                                  └─────── wg0 (VPN 10.100.0.1/24, порт 51820)
```

- LAN: DHCP `.100–.249`, DNS и шлюз — `192.168.50.1`, домен `.lan`.
- IPv6: ULA `fde3:c957:c95:1::/64` всегда; публичный /64 — если провайдер выдаст префикс.
- Из интернета открыты только SSH (с адресов `sshFrom`) и WireGuard.

**Почему без каналов и flakes.** `/etc/nixos/system.nix` — штатная точка входа
`nixos-rebuild`: если файл есть, система собирается из него. Он берёт nixpkgs
строго из `nixpkgs.nix` (конкретный выпуск канала + хеш), поэтому сборка
одинакова, пока вы сами не обновите этот файл.

**Секреты.** В репозитории их нет. Единственный секрет — закрытый ключ
WireGuard — лежит в `/var/lib/wireguard/wg0.key` и создаётся автоматически.
При переустановке его нужно перенести вручную (или выдать пирам новый открытый
ключ роутера).

## Ежедневная работа

Все команды — на роутере (`ssh ipavlyukov@10.48.12.12`).

```bash
cd /etc/nixos
micro router.nix                 # изменить
sudo nixos-rebuild test          # применить без записи в загрузчик (откат — reboot)
sudo nixos-rebuild switch        # применить насовсем
git commit -am "что и зачем"     # записать в историю
git push                         # резервная копия на GitHub
```

- `nixos-rebuild build` — только собрать (проверка ошибок), ничего не менять.
- Ошибка в конфигурации обнаруживается при сборке: система не меняется.
- Каталог `/etc/nixos` принадлежит пользователю `ipavlyukov`, поэтому `git`
  работает без sudo; `nixos-rebuild` — с sudo.

### Безопасное изменение сети или firewall по SSH

Если изменение может отрезать доступ, сначала заведите таймер отката:

```bash
sudo systemd-run --on-active=5min --unit=rollback \
  /nix/var/nix/profiles/system/bin/switch-to-configuration test
sudo nixos-rebuild test          # пробуем
# доступ остался → отменяем откат и закрепляем
sudo systemctl stop rollback.timer
sudo nixos-rebuild switch
```

Если доступ пропал — через 5 минут вернётся текущая конфигурация. Если
отрезала даже она — перезагрузка: `test` не меняет загрузчик.

### Откат

```bash
sudo nixos-rebuild switch --rollback   # на предыдущее поколение
nixos-rebuild list-generations         # список поколений
```

При загрузке в меню systemd-boot доступны 10 последних поколений.

## Обновление пакетов

Версия nixpkgs меняется только вручную:

```bash
cd /etc/nixos
./update-nixpkgs.sh                    # подставит последний выпуск nixos-26.11
sudo nixos-rebuild build               # собрать
nvd diff /run/current-system result    # что поменяется
sudo nixos-rebuild switch
git commit -am "nixpkgs: 26.11.xxxx" && git push
```

Новое ядро применяется после перезагрузки (`sudo reboot`).
Переход на следующий выпуск NixOS (например 27.05): `./update-nixpkgs.sh nixos-27.05`
— предварительно прочитать release notes.

Список рекламных доменов обновляется сам (раз в неделю), см. `modules/adblock.nix`.

## Диагностика

| Что | Команда |
|---|---|
| Интерфейсы и адреса | `networkctl`, `ip -br a`, `networkctl status enp2s0` |
| Маршруты | `ip route`, `ip -6 route`, `ip rule` |
| Firewall | `sudo nft list ruleset` |
| Соединения/NAT | `sudo conntrack -L` |
| DHCP-клиенты | `cat /var/lib/dnsmasq/dnsmasq.leases` |
| DNS | `dig @127.0.0.1 example.com`, `journalctl -u dnsmasq` |
| WireGuard | `sudo wg show` |
| BIRD | `sudo birdc show protocols` |
| Ошибки служб | `systemctl --failed`, `journalctl -b -p err` |
| Трафик | `sudo tcpdump -ni enp2s0`, `iperf3` |

## Установка с нуля

1. Установить NixOS 26.11 с USB, создать пользователя `ipavlyukov`.
2. Склонировать репозиторий, сохранив сгенерированную аппаратную конфигурацию:
   ```bash
   sudo mv /etc/nixos /etc/nixos.install
   sudo git clone https://github.com/pavljukov/nixrouter /etc/nixos
   sudo cp /etc/nixos.install/hardware-configuration.nix /etc/nixos/
   sudo chown -R ipavlyukov: /etc/nixos
   ```
3. Проверить имена интерфейсов (`ip link`) и `router.nix`.
4. `sudo nixos-rebuild switch`, затем `sudo reboot`.
5. Перенести ключ WireGuard в `/var/lib/wireguard/wg0.key`
   (`root:systemd-network`, `0640`) или раздать пирам новый открытый ключ:
   `sudo wg show wg0 public-key`.
