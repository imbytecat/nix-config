#!/usr/bin/env bash
# 把网关的订阅 env 送到目标机。真值在 secrets/gateway.env，只在调用端解密；网关上不放任何解密身份。
# 用法：scripts/gateway-env.sh <host> <remote>
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

host=$1
remote=$2
secret=secrets/gateway.env

# 落点以 host 配置为准；没启用网关模块的 host 直接跳过。
dest=$(nix eval --raw ".#nixosConfigurations.$host.config" --apply \
  'c: if c.services.mihomo-gateway.enable or false then c.services.mihomo-gateway.environmentFile else ""')
[[ -n "$dest" ]] || exit 0

[[ -s "$secret" ]] || {
  echo "refuse: $secret is missing; create it with: just secrets gateway.env" >&2
  exit 1
}

# 连目标机之前先核对内容：缺一项就送过去，网关上的订阅 unit 从此每次都报错，订阅不再更新。
content=$(nix develop -c sops decrypt "$secret")
for name in CONFIG_URL SECRET; do
  grep -q "^$name=." <<<"$content" || {
    echo "refuse: $secret has no $name" >&2
    exit 1
  }
done

actual=$(ssh -T -o StrictHostKeyChecking=ask "root@$remote" hostname -s)
[[ "$actual" == "$host" ]] || {
  echo "refuse: hostname=$actual != $host" >&2
  exit 1
}

# 内容没变就不碰文件；变了则由 secret-install.sh 原子替换，监视该路径的 path unit 随后重新拉取订阅。
# 先读进变量：读不到就在这里停下，否则 ssh 会拿空命令起一个 shell，把 stdin 里的秘密当命令执行。
install=$(<scripts/secret-install.sh)
printf '%s\n' "$dest" "$(printf '%s\n' "$content" | cksum)" "$content" |
  ssh -T -o StrictHostKeyChecking=yes "root@$remote" "$install"
