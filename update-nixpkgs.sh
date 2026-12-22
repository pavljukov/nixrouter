#!/usr/bin/env bash
# Обновление закреплённой версии nixpkgs до последнего выпуска канала.
#
# Скрипт только меняет nixpkgs.nix — система при этом не пересобирается.
# Дальше:  sudo nixos-rebuild build && nvd diff /run/current-system result
#          sudo nixos-rebuild switch
#          git commit -am "nixpkgs: <версия>"
set -euo pipefail
cd "$(dirname "$0")"

channel=${1:-nixos-26.11}

# channels.nixos.org/<канал> перенаправляет на конкретный выпуск.
url=$(curl -fsIL -o /dev/null -w '%{url_effective}' "https://channels.nixos.org/$channel/nixexprs.tar.xz")
current=$(grep -o 'https://[^"]*' nixpkgs.nix)

if [ "$url" = "$current" ]; then
  echo "уже последняя версия: $url"
  exit 0
fi

echo "скачиваю $url"
hash=$(nix-prefetch-url --unpack --type sha256 "$url")

sed -i \
  -e "s|url = \".*\";|url = \"$url\";|" \
  -e "s|sha256 = \".*\";|sha256 = \"$hash\";|" \
  nixpkgs.nix

echo "было:  $current"
echo "стало: $url"
echo
echo "дальше: sudo nixos-rebuild build && nvd diff /run/current-system result"
