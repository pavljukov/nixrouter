# nixrouter

Declarative NixOS x86-64 router (flake + GitOps).

| Concern | Implementation |
|---|---|
| Interfaces, addressing, DHCPv4/DHCPv6-PD client, RA, VLAN, PBR | `systemd-networkd` |
| DNS cache/resolver, DHCPv4 + static leases, local zone `.lan` | `dnsmasq` |
| Ad/tracker/malware blocking | HaGeZi *Multi PRO* list → dnsmasq `local=/domain/` (NXDOMAIN) |
| Firewall, NAT, DNS hijack, port forwards, fwmarks | `nftables` (single `inet` ruleset) |
| Secrets | `sops-nix` (age; host key derived from SSH ed25519 key) |
| Remote access | key-only SSH; WireGuard `wg0` |
| Dynamic routing (ready) | BIRD 2 skeleton, `router.bird.*` |
| Deployment | pull-based `system.autoUpgrade` from GitHub + CI build check |

## Topology

```
ISP ── enp2s0 (WAN, DHCPv4 + DHCPv6-PD /60) ─[nixrouter]─ enp3s0 (LAN)
                                                │  192.168.50.1/24
                                                │  fde3:c957:c95:1::1/64 + delegated ::/64 (SLAAC, RA)
                                                └─ wg0 10.100.0.1/24, udp/51820
```

## Текущее состояние (2026-12-18)

Конфигурация применена на хосте `nixrouter` (10.48.12.12), после перезагрузки
поднимается чисто (ядро 6.18.68, упавших юнитов нет). CI на GitHub проходит.

Проверено на живой системе:

- **WAN (`enp2s0`)** — systemd-networkd получает по DHCP тот же адрес 10.48.12.12
  (`ClientIdentifier=mac` + `RequestAddress`). NetworkManager выключен.
- **LAN (`enp3s0`)** — 192.168.50.1/24 и fde3:c957:c95:1::1/64 назначены.
  DHCP-пул 192.168.50.100–249 (dnsmasq), IPv6 через SLAAC из RA роутера
  (ULA + префикс от провайдера через DHCPv6-PD, если он его выдаёт).
- **DNS** — dnsmasq отвечает на 127.0.0.1 / LAN / wg0, `nixrouter.lan` резолвится.
  Блок-лист HaGeZi Multi PRO: ~236 тыс. доменов; `google-analytics.com`,
  `mc.yandex.ru` → NXDOMAIN. `doubleclick.net` и `googleadservices.com` в этом
  списке намеренно не блокируются — при желании добавить в `router.dns.blocklist.deny`.
- **Firewall** — снаружи закрыто всё, кроме SSH (только из 10.48.12.0/24,
  rate-limit) и WireGuard udp/51820. Проверено: tcp/53 с WAN закрыт, tcp/22 открыт.
  Весь DNS (порт 53) из LAN/wg0 принудительно заворачивается на роутер.
- **Маршрутизация** — IPv4/IPv6 forwarding включены, TCP BBR, fq.
- **sops-nix** — секрет расшифровывается SSH-ключом хоста; `wg0` поднят с ключом из sops.

Не проверено: на `enp3s0` нет линка (кабель не подключён), поэтому выдачу DHCP
и NAT для реального клиента нужно проверить, подключив устройство в LAN.

### Важно

1. **Сохраните ключ администратора sops** — `~/.config/sops/age/keys.txt` на роутере.
   Без него нельзя редактировать секреты (хост расшифровывает их своим SSH-ключом сам).
2. **GitOps применяет `main` автоматически** — ежедневно около 04:00 роутер
   переключается на закоммиченную конфигурацию. Сломанный коммит дойдёт до роутера
   сам: дожидайтесь зелёного CI. Выключение: `router.gitops.enable = false`.
3. **SSH только по ключу** (ecdsa ключ администратора), вход по паролю и root-логин
   отключены. Пароль локальной консоли не менялся.
4. **WireGuard без пиров** — добавляются в `router.wireguard.peers`.
   Публичный ключ роутера: `3t/RbjNKveXAnZ3jHQxATI97KZC86eC/ZSPSkcR5tgY=`.
5. PBR и BIRD 2 подготовлены, но выключены — примеры ниже.

## Layout

```
flake.nix                    inputs: nixpkgs 26.11, sops-nix, blocklist
hosts/nixrouter/default.nix  ← the only place with host-specific values
modules/router/
  options.nix                router.* interface (wan, lan, dns, firewall, pbr, wireguard, bird, gitops)
  base.nix ssh.nix sops.nix sysctl.nix
  networkd.nix nftables.nix dnsmasq.nix adblock.nix
  pbr.nix wireguard.nix bird.nix gitops.nix
secrets/router.yaml          sops-encrypted (wireguard/private-key)
.sops.yaml                   recipients: admin age key + host key
```

## Firewall policy

* **input**: drop by default. LAN/wg0 → SSH, DNS, DHCP. WAN → DHCP replies, essential ICMP/ICMPv6,
  WireGuard, SSH only from `router.firewall.wanSshSources` (rate-limited).
* **forward**: LAN/wg0 → WAN and between internal interfaces; WAN → inside only for
  established flows and explicit `portForwards`. LAN source anti-spoofing, MSS clamping.
* **nat**: IPv4 masquerade on WAN; all LAN port-53 traffic is redirected to dnsmasq.
* Loose reverse-path filter on WAN (nft `fib`), compatible with policy routing.

## Operations

```sh
# deploy from a working copy on the router
sudo nixos-rebuild switch --flake .#nixrouter

# or from another machine
nixos-rebuild switch --flake .#nixrouter --target-host ipavlyukov@10.48.12.12 --sudo

# GitOps: the router switches to the GitHub main branch daily at 04:00
systemctl list-timers nixos-upgrade.timer; journalctl -u nixos-upgrade

# rollback
sudo nixos-rebuild switch --rollback      # or pick an older generation in systemd-boot

# refresh the blocklist / nixpkgs
nix flake update blocklist                # or: nix flake update
```

Safe remote change (auto-revert in 5 minutes unless confirmed):

```sh
sudo nixos-rebuild build --flake .#nixrouter
sudo systemd-run --on-active=300 --unit=rollback \
  /nix/var/nix/profiles/system/bin/switch-to-configuration test
sudo ./result/bin/switch-to-configuration test
# still reachable?
sudo systemctl stop rollback.timer && sudo nixos-rebuild switch --flake .#nixrouter
```

### Common edits (`hosts/nixrouter/default.nix`)

```nix
router.lan.staticLeases = [ { mac = "aa:bb:cc:dd:ee:ff"; ip = "192.168.50.10"; name = "nas"; } ];
router.dns.blocklist.allow = [ "example-cdn.com" ];
router.firewall.portForwards = [ { proto = "tcp"; port = 8443; to = "192.168.50.10"; toPort = 443; } ];
router.wireguard.peers = [ { name = "phone"; publicKey = "..."; allowedIPs = [ "10.100.0.2/32" ]; } ];
```

Router WireGuard public key: `3t/RbjNKveXAnZ3jHQxATI97KZC86eC/ZSPSkcR5tgY=`

### Policy-based routing

```nix
router.pbr = {
  tables.vpn = 100;
  rules = [ { From = "192.168.50.128/25"; Table = "vpn"; Priority = 1000; }
            { FirewallMark = 1; Table = "vpn"; Priority = 1001; } ];
  markRules = ''iifname "enp3s0" ip daddr 203.0.113.0/24 meta mark set 1'';
};
# routes for the table live on the link that serves it, e.g.
systemd.network.networks."30-wg0".routes = [ { Destination = "0.0.0.0/0"; Table = "vpn"; } ];
```

### BGP (BIRD 2)

```nix
router.bird = {
  enable = true;
  routerId = "10.100.0.1";
  extraConfig = ''
    protocol bgp peer1 {
      local as 65001; neighbor 10.100.0.2 as 65002;
      ipv4 { import all; export none; };
    }
  '';
};
router.firewall.extraInputRules = ''iifname "wg0" ip saddr 10.100.0.2 tcp dport 179 accept'';
```

## Secrets

```sh
nix develop                     # sops, age, ssh-to-age, wg
sops secrets/router.yaml        # edit (needs ~/.config/sops/age/keys.txt of the admin)
```

The admin age key lives on the router in `~/.config/sops/age/keys.txt` — **back it up**
somewhere safe (password manager). New host? Add
`ssh-to-age < /etc/ssh/ssh_host_ed25519_key.pub` to `.sops.yaml` and run
`sops updatekeys secrets/router.yaml`.
