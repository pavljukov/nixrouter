#!/usr/bin/env bash
# Обновить блок-лист HaGeZi Multi PRO на последний коммит.
#
# Блок-лист подключён в flake.nix по URL с привязкой к коммиту (файл по такому
# адресу неизменен — сборка воспроизводима). Скрипт:
#   1. узнаёт через GitHub API последний коммит, менявший список;
#   2. подставляет его в URL в flake.nix;
#   3. пересчитывает хеш в flake.lock (nix flake update blocklist).
# Затем: собрать, применить, закоммитить flake.nix и flake.lock.
#
# Запуск из корня репозитория: ./scripts/update-blocklist.sh
set -euo pipefail

repo="hagezi/dns-blocklists"
file="wildcard/pro-onlydomains.txt"

cd "$(dirname "$0")/.."

sha=$(curl -fsS "https://api.github.com/repos/${repo}/commits?path=${file}&per_page=1" |
  grep -m1 -oE '"sha": *"[0-9a-f]{40}"' | grep -oE '[0-9a-f]{40}')

current=$(grep -oE "${repo}/[0-9a-f]{40}/${file}" flake.nix | grep -oE '[0-9a-f]{40}')

if [ "$sha" = "$current" ]; then
  echo "Блок-лист уже актуален: ${sha}"
  exit 0
fi

echo "Блок-лист: ${current} -> ${sha}"
sed -i "s|${repo}/${current}/${file}|${repo}/${sha}/${file}|" flake.nix
nix flake update blocklist

echo
echo "Дальше:"
echo "  sudo nixos-rebuild switch --flake .#nixrouter"
echo "  git commit -am 'blocklist: ${sha:0:12}' && git push"
