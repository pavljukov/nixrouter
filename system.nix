# Точка входа для nixos-rebuild.
#
# Если файл /etc/nixos/system.nix существует, nixos-rebuild собирает систему
# из него, а не из <nixpkgs/nixos> (каналы и NIX_PATH не участвуют).
# Так версия nixpkgs берётся только из ./nixpkgs.nix — никаких каналов.
import "${import ./nixpkgs.nix}/nixos" {
  configuration = ./configuration.nix;
}
