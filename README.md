# nixrouter

Декларативный роутер на NixOS (x86-64): Nix Flakes + GitOps.

**Полное руководство — [docs/GUIDE.md](docs/GUIDE.md)**: как всё устроено,
как была выполнена установка, как вносить изменения, рецепты, секреты,
обновления, откат, диагностика, расширение (WireGuard, PBR, BGP, VLAN).

**Работа с NixOS на примере роутера — [docs/NIXOS-HOWTO.md](docs/NIXOS-HOWTO.md)**:
поиск и установка пакетов, поиск опций, сервисы, сеть, маршруты и PBR,
DNS/DHCP, правила firewall, проброс портов, откат.

| Задача | Реализация |
|---|---|
| Интерфейсы, DHCPv4/DHCPv6-PD клиент, RA, VLAN, PBR | `systemd-networkd` |
| DNS-кеш, DHCPv4 + статические аренды, зона `.lan` | `dnsmasq` |
| Блокировка рекламы и трекеров | список HaGeZi Multi PRO → dnsmasq (`NXDOMAIN`) |
| Firewall, NAT, перехват DNS, проброс портов, fwmark | `nftables` (один ruleset `inet`) |
| Секреты | `sops-nix` (age, ключ хоста из SSH ed25519) |
| Удалённый доступ | SSH только по ключу; WireGuard `wg0` |
| Динамическая маршрутизация (подготовлено) | BIRD 2, `router.bird.*` |
| Деплой | `system.autoUpgrade` из GitHub + CI-сборка |
| Оптимизация под железо (Celeron N3160, 2× RTL8168h) | flowtable fast path, IRQ affinity + RPS, governor, watchdog — `router.tuning.*` |

## Топология

```
Провайдер ── enp2s0 (WAN, DHCPv4 + DHCPv6-PD /60) ─[nixrouter]─ enp3s0 (LAN)
                                                       │  192.168.50.1/24
                                                       │  fde3:c957:c95:1::1/64 + делегированный ::/64
                                                       └─ wg0 10.100.0.1/24, udp/51820
```

## Быстрый старт

```sh
ssh ipavlyukov@10.48.12.12
cd ~/nixrouter && git pull
micro hosts/nixrouter/default.nix               # все настройки хоста — здесь
sudo nixos-rebuild switch --flake .#nixrouter   # применить
git commit -am "..." && git push                # CI проверит, GitOps применит
```

Откат: `sudo nixos-rebuild switch --rollback` или предыдущее поколение в меню
systemd-boot.

## Текущее состояние (2026-12-18)

Конфигурация применена на хосте `nixrouter` (10.48.12.12), после перезагрузки
поднимается чисто (ядро 6.18.68, упавших юнитов нет). CI на GitHub проходит.

Проверено на работающей системе:

- **WAN (`enp2s0`)** — systemd-networkd получает по DHCP тот же адрес 10.48.12.12
  (`ClientIdentifier=mac` + `RequestAddress`). NetworkManager выключен.
- **LAN (`enp3s0`)** — 192.168.50.1/24 и fde3:c957:c95:1::1/64 назначены.
  DHCP-пул 192.168.50.100–249 (dnsmasq), IPv6 через SLAAC из RA роутера.
- **DNS** — dnsmasq отвечает на 127.0.0.1 / LAN / wg0, `nixrouter.lan` резолвится.
  Блок-лист ~236 тыс. доменов; `google-analytics.com`, `mc.yandex.ru` → NXDOMAIN.
  `doubleclick.net` и `googleadservices.com` HaGeZi Pro намеренно не блокирует —
  при желании добавить в `router.dns.blocklist.deny`.
- **Firewall** — снаружи закрыто всё, кроме SSH (только из 10.48.12.0/24 и VPN 10.48.13.0/24,
  rate-limit) и WireGuard udp/51820. Проверено: tcp/53 с WAN закрыт, tcp/22 открыт.
  Весь DNS (порт 53) из LAN/wg0 принудительно заворачивается на роутер.
- **Маршрутизация** — IPv4/IPv6 forwarding включены, TCP BBR, fq.
- **Оптимизация под железо** — flowtable активен, IRQ WAN→CPU0 / LAN→CPU1, RPS,
  governor `performance`, аппаратный watchdog 30 с, `noatime`
  ([подробнее](docs/GUIDE.md#411-железо-и-оптимизация-tuningnix)).
- **sops-nix** — секрет расшифровывается SSH-ключом хоста; `wg0` поднят с ключом из sops.

Не проверено: на `enp3s0` нет линка (кабель не подключён), поэтому выдачу DHCP
и NAT для реального клиента нужно проверить, подключив устройство в LAN.

### Важно

1. **Сохраните ключ администратора sops** — `~/.config/sops/age/keys.txt` на роутере.
   Без него нельзя редактировать секреты.
2. **GitOps применяет `main` автоматически** — ежедневно около 04:00. Сломанный
   коммит дойдёт до роутера сам: дожидайтесь зелёного CI.
   Выключение: `router.gitops.enable = false`.
3. **SSH только по ключу**, вход по паролю и root-логин отключены.
   Пароль локальной консоли не менялся.
4. **WireGuard без пиров** — добавляются в `router.wireguard.peers`.
   Публичный ключ роутера: `3t/RbjNKveXAnZ3jHQxATI97KZC86eC/ZSPSkcR5tgY=`.
5. PBR и BIRD 2 подготовлены, но выключены — примеры в [docs/GUIDE.md](docs/GUIDE.md#13-расширение-wireguard-pbr-birdbgp-vlan).
