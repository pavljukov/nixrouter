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
