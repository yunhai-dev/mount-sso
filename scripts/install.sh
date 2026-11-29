#!/bin/sh
set -eu

if [ "$(uname -s)" != Darwin ]; then
  echo 'mount-sso requires macOS' >&2
  exit 1
fi
case "$(uname -m)" in
  arm64) arch=aarch64 ;;
  x86_64) arch=x86_64 ;;
  *) echo 'Unsupported Mac architecture' >&2; exit 1 ;;
esac

repo=https://github.com/yunhai-dev/mount-sso
url=$(curl -fsSL -o /dev/null -w '%{url_effective}' "$repo/releases/latest")
case "$url" in
  "$repo"/releases/tag/v*) tag=${url##*/} ;;
  *) echo 'Could not resolve the latest release' >&2; exit 1 ;;
esac
name="mount-sso-${tag#v}-$arch-apple-darwin"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
base="$repo/releases/download/$tag"
curl -fsSLO "$base/$name.tar.gz"
curl -fsSLO "$base/SHA256SUMS"
awk -v file="$name.tar.gz" '$2 == file { print; found=1 } END { exit !found }' SHA256SUMS > checksum
shasum -a 256 -c checksum
tar -xzf "$name.tar.gz" "$name/mount-sso"
mkdir -p "$HOME/.local/bin"
install -m 755 "$name/mount-sso" "$HOME/.local/bin/mount-sso"
"$HOME/.local/bin/mount-sso" --version
