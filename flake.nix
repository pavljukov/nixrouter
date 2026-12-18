{
  description = "NixOS x86-64 router: systemd-networkd, nftables, dnsmasq, sops-nix";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # DNS blocklist (ads, trackers, telemetry, malware, phishing).
    # Pinned in flake.lock; refresh with `nix flake update blocklist`.
    blocklist = {
      url = "file+https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/pro-onlydomains.txt";
      flake = false;
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      sops-nix,
      ...
    }@inputs:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
    in
    {
      nixosModules.router = ./modules/router;

      nixosConfigurations.nixrouter = nixpkgs.lib.nixosSystem {
        specialArgs = { inherit inputs; };
        modules = [
          sops-nix.nixosModules.sops
          self.nixosModules.router
          ./hosts/nixrouter
        ];
      };

      formatter.${system} = pkgs.nixfmt;

      devShells.${system}.default = pkgs.mkShell {
        packages = with pkgs; [
          sops
          age
          ssh-to-age
          wireguard-tools
          nixfmt
        ];
      };

      checks.${system}.nixrouter = self.nixosConfigurations.nixrouter.config.system.build.toplevel;
    };
}
