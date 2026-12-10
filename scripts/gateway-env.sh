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

# 连目标机之前先核对内容：缺一项就覆盖过去，网关会悄悄停止更新订阅。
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

# 目标端从 stdin 读：第一行是落点，其余是内容。内容相同就不碰文件；不同则在同目录写好再改名，
# 监视该路径的 path unit 只会看到完整的新文件，随后自动重新拉取订阅。
# 由 root 的登录 shell（zsh）解释：只用它与 sh 行为一致的 POSIX 写法。
# shellcheck disable=SC2016 # 变量在目标端展开。
install_env='set -eu
umask 077
IFS= read -r dest
dir=$(dirname "$dest")
mkdir -p "$dir"
tmp=$(mktemp "$dir/.env.XXXXXX")
trap "rm -f -- $tmp" EXIT
cat > "$tmp"
if cmp -s "$tmp" "$dest"; then exit 0; fi
mv -f "$tmp" "$dest"
echo "$dest updated"'
printf '%s\n' "$dest" "$content" | ssh -T -o StrictHostKeyChecking=yes "root@$remote" "$install_env"
