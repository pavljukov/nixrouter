# Роль «роутер» — точка сборки всех модулей.
#
# Принцип: каждый модуль отвечает за одну подсистему и читает только опции
# router.* (описаны в options.nix). Хост (hosts/<имя>/default.nix) задаёт
# значения и не трогает реализацию. Необязательные части (WireGuard, BIRD,
# GitOps, блок-лист) включаются флагом enable и без него ничего не делают.
{
  imports = [
    ./options.nix # описание всех опций router.*
    ./base.nix # nix, загрузчик, пользователь, пакеты
    ./ssh.nix # OpenSSH только по ключу
    ./sops.nix # sops-nix: где лежат секреты и чем расшифровывать
    ./sysctl.nix # forwarding и сетевой hardening ядра
    ./networkd.nix # интерфейсы, DHCP-клиент, IPv6 PD и RA
    ./nftables.nix # firewall и NAT
    ./dnsmasq.nix # DNS-резолвер и DHCP-сервер
    ./adblock.nix # DNS-блокировка рекламы
    ./pbr.nix # Policy-Based Routing
    ./wireguard.nix # VPN wg0
    ./bird.nix # BIRD 2 (BGP/OSPF)
    ./gitops.nix # автоприменение конфигурации из git
    ./tuning.nix # производительность под железо (flowtable, IRQ, RPS, watchdog)
  ];
}
