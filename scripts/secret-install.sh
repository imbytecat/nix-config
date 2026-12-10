#!/bin/sh
# 目标端：把 stdin 送来的秘密装成仅属主可读的文件。sops-key.sh 与 gateway-env.sh 把本文件整段当作命令交给目标端。
# 远程由 root 的登录 shell（zsh）解释，本机由 sudo sh，Mac 上还是 BSD 工具：只用它们行为一致的 POSIX 写法。
# checks.secret-install 在 zsh 和两种 sh 下各跑一遍 secret-install-test.sh。
# stdin：第一行目标路径，第二行内容的 cksum，其余是内容。
set -eu
umask 077
IFS= read -r dest
IFS= read -r want
dir=$(dirname "$dest")
mkdir -p "$dir"
tmp=$(mktemp "$dir/.incoming.XXXXXX")
trap 'rm -f -- "$tmp"' EXIT
cat >"$tmp"

# 连接中途断开时 cat 照样正常结束：校验和对不上就不落盘。
[ "$(cksum <"$tmp")" = "$want" ] || {
  echo "refuse: $dest arrived incomplete" >&2
  exit 1
}

# 内容、属主和权限都对就不碰文件：监视它的 path unit 不会被白白触发。
if cmp -s "$tmp" "$dest" && [ -n "$(find "$dest" -prune -perm 600 -user "$(id -u)")" ]; then
  exit 0
fi

# 同目录改名：读它的一方只会看到完整的旧文件或完整的新文件。
mv -f "$tmp" "$dest"
echo "$dest installed"
