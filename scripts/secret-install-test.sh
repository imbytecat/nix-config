#!/usr/bin/env bash
# secret-install.sh 的回归：目标端可能是 zsh，也可能是 sh，同一段脚本在每种 shell 下都要过全部场景。
# 用法：scripts/secret-install-test.sh <shell>...
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

snippet=$(<secret-install.sh)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

fail() {
  echo "FAIL [$shell] $1" >&2
  exit 1
}

# send <dest> <声明的内容> <实际送出的内容>：后两者不同就是模拟传输中途截断。
send() {
  printf '%s\n' "$1" "$(printf '%s\n' "$2" | cksum)" "$3" | "$shell" -c "$snippet"
}

for shell in "$@"; do
  dir=$work/$shell/nested
  dest=$dir/secret

  send "$dest" 'A=1' 'A=1' >/dev/null
  [[ "$(<"$dest")" == 'A=1' ]] || fail "first install: content"
  [[ "$(stat -c %a "$dest")" == 600 ]] || fail "first install: file mode"
  [[ "$(stat -c %a "$dir")" == 700 ]] || fail "first install: directory mode"

  before=$(stat -c %i "$dest")
  [[ -z "$(send "$dest" 'A=1' 'A=1')" ]] || fail "unchanged: reported an install"
  [[ "$(stat -c %i "$dest")" == "$before" ]] || fail "unchanged: file was rewritten"

  send "$dest" 'A=2' 'A=2' >/dev/null
  [[ "$(<"$dest")" == 'A=2' ]] || fail "changed: content"
  [[ "$(stat -c %i "$dest")" != "$before" ]] || fail "changed: not replaced by rename"

  chmod 644 "$dest"
  send "$dest" 'A=2' 'A=2' >/dev/null
  [[ "$(stat -c %a "$dest")" == 600 ]] || fail "loose mode: not repaired"

  if send "$dest" 'A=3' 'A=' 2>/dev/null; then fail "truncated: accepted"; fi
  [[ "$(<"$dest")" == 'A=2' ]] || fail "truncated: destination changed"

  if send "$dest" 'A=3' '' 2>/dev/null; then fail "empty: accepted"; fi
  [[ "$(<"$dest")" == 'A=2' ]] || fail "empty: destination changed"

  [[ "$(find "$dir" -mindepth 1 | wc -l)" == 1 ]] || fail "temporary files left behind"
  echo "ok [$shell]"
done
