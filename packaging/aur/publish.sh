#!/usr/bin/env bash
# Moves the AUR package gentle-shell-gpui-bin to a release that is already on
# GitHub: version, pkgrel=1 and the tarball's SHA-256, nothing else. The rest
# of the recipe (dependencies, files) is edited on AUR by its maintainers.
#
#   AUR_SSH_PRIVATE_KEY="$(cat key)" packaging/aur/publish.sh 0.1.40 SHA256SUMS
#
# Never runs the recipe it downloads: PKGBUILD and .SRCINFO are edited as text,
# so nothing on AUR can execute here, next to the key. Set AUR_REMOTE to a
# local bare repository to try it without reaching AUR.
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "usage: $0 <version> <SHA256SUMS>" >&2
  exit 2
fi
version="$1"
sums="$2"
here="$(cd "$(dirname "$0")" && pwd)"
remote="${AUR_REMOTE:-ssh://aur@aur.archlinux.org/gentle-shell-gpui-bin.git}"
asset="gentle-shell-gpui-$version-linux-x86_64.tar.gz"

die() {
  echo "::error::AUR: $1" >&2
  exit 1
}

[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "$version is not a stable X.Y.Z version"
digest="$(awk -v asset="$asset" '$2 == asset {print $1}' "$sums")"
[[ "$digest" =~ ^[0-9a-f]{64}$ ]] || die "no SHA-256 for $asset in $sums"

scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
(umask 077 && printf '%s\n' "${AUR_SSH_PRIVATE_KEY:-}" > "$scratch/key")
unset AUR_SSH_PRIVATE_KEY
# known_hosts holds the Ed25519 key whose fingerprint https://aur.archlinux.org shows.
export GIT_SSH_COMMAND="ssh -F /dev/null -i '$scratch/key' -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=30 -o StrictHostKeyChecking=yes -o UserKnownHostsFile='$here/known_hosts'"

git clone --quiet "$remote" "$scratch/package"
cd "$scratch/package"
[[ -f PKGBUILD && -f .SRCINFO ]] || die "no recipe at $remote"

# The first value of a field in .SRCINFO, which makepkg writes as "<tab>name = value".
field() {
  awk -v name="$1" '$1 == name && $2 == "=" {print $3; exit}' .SRCINFO
}
old="$(field pkgver)"
old_digest="$(field sha256sums)"
[[ "$old" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$old_digest" =~ ^[0-9a-f]{64}$ ]] ||
  die "can't read the published version and checksum"

if [[ "$old" == "$version" ]]; then
  [[ "$old_digest" == "$digest" ]] || die "$version is already published with another checksum"
  echo "AUR already has $version"
  exit 0
fi
if [[ "$(printf '%s\n' "$old" "$version" | sort -V | tail -n 1)" == "$old" ]]; then
  echo "AUR has $old, newer than $version: nothing to do"
  exit 0
fi

sed -i -e "s/^pkgver=.*/pkgver=$version/" -e "s/^pkgrel=.*/pkgrel=1/" \
  -e "s/$old_digest/$digest/" PKGBUILD
sed -i -e "s/^\(\tpkgrel = \).*/\11/" -e "s/$old_digest/$digest/" \
  -e "/^\t\(pkgver\|provides\|source\) = /s/${old//./\\.}/$version/g" .SRCINFO

# A recipe that changed shape must stop here, not reach users half edited.
for line in "pkgver=$version" "pkgrel=1"; do
  grep -qxF "$line" PKGBUILD || die "PKGBUILD has no $line line after the update"
done
grep -qF "$digest" PKGBUILD || die "PKGBUILD doesn't hold the new checksum"
[[ "$(field pkgver)" == "$version" && "$(field pkgrel)" == 1 && "$(field sha256sums)" == "$digest" &&
  "$(field source)" == *"/v$version/$asset" ]] || die ".SRCINFO doesn't describe $version after the update"

git -c user.name="github-actions[bot]" \
  -c user.email="41898282+github-actions[bot]@users.noreply.github.com" \
  commit --quiet --all --message "Update to $version"
git --no-pager show --format= HEAD
git push --quiet origin HEAD:master
echo "AUR updated from $old to $version"
