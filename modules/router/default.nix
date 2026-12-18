# Router role. Every part is driven by the `router.*` options (options.nix);
# a host only sets values, it never touches the implementation.
{
  imports = [
    ./options.nix
    ./base.nix
    ./ssh.nix
    ./sops.nix
    ./sysctl.nix
    ./networkd.nix
    ./nftables.nix
    ./dnsmasq.nix
    ./adblock.nix
    ./pbr.nix
    ./wireguard.nix
    ./bird.nix
    ./gitops.nix
  ];
}
