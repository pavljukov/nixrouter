# Точка входа репозитория (Nix Flake).
#
# Flake описывает:
#   * inputs  — внешние зависимости (nixpkgs, sops-nix, блок-лист). Их точные
#               версии зафиксированы в flake.lock, поэтому сборка воспроизводима:
#               один и тот же коммит всегда даёт одну и ту же систему;
#   * outputs — что этот репозиторий «производит»: конфигурацию NixOS для
#               хоста nixrouter, переиспользуемый модуль роутера, форматтер,
#               dev-shell с утилитами и проверки для CI.
#
# Основные команды:
#   sudo nixos-rebuild switch --flake .#nixrouter   — применить конфигурацию
#   nix flake update                                — обновить все inputs
#   nix flake update blocklist                      — обновить только блок-лист
#   nix flake check                                 — то же, что делает CI
{
  description = "NixOS x86-64 router: systemd-networkd, nftables, dnsmasq, sops-nix";

  inputs = {
    # Стабильная ветка NixOS. Обновление пакетов = `nix flake update nixpkgs`
    # + коммит нового flake.lock.
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";

    # sops-nix: расшифровка секретов из git при активации системы.
    # `follows` — использовать тот же nixpkgs, а не тянуть вторую копию.
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Список доменов для DNS-блокировки (реклама, трекеры, телеметрия,
    # вредоносные и фишинговые сайты) — HaGeZi Multi PRO.
    # Это обычный файл (flake = false), его хеш закреплён в flake.lock,
    # поэтому блок-лист — часть системы: версионируется в git и
    # откатывается вместе с ней. Обновить: `nix flake update blocklist`.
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
      # Модуль «роль роутера» — можно подключить и на другом хосте.
      nixosModules.router = ./modules/router;

      # Конфигурация конкретного хоста: `nixos-rebuild ... --flake .#nixrouter`.
      nixosConfigurations.nixrouter = nixpkgs.lib.nixosSystem {
        # Пробрасываем inputs в модули (нужно для блок-листа и nix registry).
        specialArgs = { inherit inputs; };
        modules = [
          sops-nix.nixosModules.sops # опции sops.*
          self.nixosModules.router # опции router.* и их реализация
          ./hosts/nixrouter # значения для этого хоста
        ];
      };

      # `nix fmt` — единый стиль оформления .nix файлов (проверяется в CI).
      formatter.${system} = pkgs.nixfmt;

      # `nix develop` — оболочка с утилитами для работы с секретами и WireGuard.
      devShells.${system}.default = pkgs.mkShell {
        packages = with pkgs; [
          sops
          age
          ssh-to-age
          wireguard-tools
          nixfmt
        ];
      };

      # `nix flake check` собирает систему целиком — так CI ловит ошибки
      # до того, как GitOps применит коммит на роутере.
      checks.${system}.nixrouter = self.nixosConfigurations.nixrouter.config.system.build.toplevel;
    };
}
