#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright 2026 Deadband Inc.
#
# Sign a release build with the DBL keys (HSM IDs, overlay/keys/README.md), or a
# debug build with the dbl-buildroot insecure test keys (--insecure-test-keys)
#
# Usage (nix develop .#sign):
#   tools/sign-release.sh [--insecure-test-keys] images [--build DIR] OUT_DIR
#     Copies DIR/images (default output/release) to OUT_DIR, then signs:
#       rootfs.img FIT                      key 01 (rebuilds rootfs.ubi)
#       fip.bin                             key 03
#       fip-consent.bin, fip-programmer.bin key 04
#     Writes OUT_DIR/SIGNED and OUT_DIR/SHA256SUMS
#   tools/sign-release.sh [--insecure-test-keys] bundle --contents LIST --version V
#       [--images DIR] [--app-tree DIR] OUT.raucb
#     LIST: comma-separated rootfs, fip, app (e.g. rootfs,fip)
#       rootfs, fip: from an OUT_DIR made by `images`, given with --images
#       app: sysext image built from --app-tree (usr/ only, overlay/board/README.md)
#     Bundle and app image signed with key 01
set -euo pipefail

TOP=$(cd "$(dirname "$0")/.." && pwd)
KEYS=$TOP/overlay/keys
TESTKEYS=$TOP/modules/dbl-buildroot/board/myd-yf135/insecure-test-key
BOARD=$TOP/modules/dbl-buildroot/board/myd-yf135
COMPATIBLE=myd-yf135

die() {
  echo "sign-release: $*" >&2
  exit 1
}

usage() {
  sed -n '8,20s/^# \{0,1\}//p' "$0" >&2
  exit 1
}

test_keys=0
if [ "${1:-}" = --insecure-test-keys ]; then
  test_keys=1
  shift
fi
case "${1:-}" in images | bundle) ;; *) usage ;; esac

if [ "$test_keys" = 1 ]; then
  FIT_ENGINE=
  FIT_KEYDIR=$TESTKEYS
  FIT_KEYNAME=insecure-test-key
  RELEASE_KEY=$TESTKEYS/insecure-test-key.key
  RELEASE_CRT=$TESTKEYS/insecure-test-key.crt
  KEY_SOURCE='file'
  KEYRING=$TESTKEYS/insecure-test-key.crt
  STOCK_KEY=$TESTKEYS/insecure-tbb-key.pem
  CONSENT_KEY=$STOCK_KEY
  unset OPENSSL_CONF
else
  # mkimage appends ;object=<key name> to the key dir URI
  FIT_ENGINE=pkcs11
  FIT_KEYDIR='pkcs11:token=Pico-HSM;id=%01'
  FIT_KEYNAME=dbl-release
  RELEASE_KEY='pkcs11:token=Pico-HSM;id=%01;type=private'
  RELEASE_CRT=$KEYS/dbl-release.crt
  KEY_SOURCE=engine:pkcs11
  KEYRING=$KEYS/release-certs.pem
  STOCK_KEY='pkcs11:token=Pico-HSM;id=%03;type=private'
  STOCK_PUB=$KEYS/dbl-tbb-stock.pub.pem
  CONSENT_KEY='pkcs11:token=Pico-HSM;id=%04;type=private'
  CONSENT_PUB=$KEYS/dbl-tbb-consent.pub.pem
  export OPENSSL_CONF=${OPENSSL_CONF:-${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/dbl-hsm-unlock/openssl-pkcs11.cnf}
  [ -f "$OPENSSL_CONF" ] || die "HSM not unlocked ($OPENSSL_CONF missing)"
  # RAUC loads the PKCS#11 module itself
  : "${RAUC_PKCS11_MODULE:=$(sed -n 's/^MODULE_PATH *= *//p' "$OPENSSL_CONF")}"
  export RAUC_PKCS11_MODULE
fi
SIGNED_WITH=$([ "$test_keys" = 1 ] && echo insecure-test-keys || echo dbl-release-keys)

# Refuse an HSM whose key differs from the committed public key: hsm_key_is ID PEM
hsm_key_is() {
  local got want
  got=$(openssl pkey -engine pkcs11 -inform engine -pubin -outform DER \
    -in "pkcs11:token=Pico-HSM;id=%$1;type=public" 2>/dev/null | sha256sum) ||
    die "cannot read HSM key $1 (unlocked? P11_KIT_SERVER_ADDRESS for the remote HSM?)"
  if [[ $2 == *.crt ]]; then
    want=$(openssl x509 -in "$2" -noout -pubkey | openssl pkey -pubin -outform DER | sha256sum)
  else
    want=$(openssl pkey -pubin -in "$2" -outform DER | sha256sum)
  fi
  [ "$got" = "$want" ] || die "HSM key $1 is not $2"
}

check_hsm() {
  [ "$test_keys" = 1 ] && return
  hsm_key_is 01 "$RELEASE_CRT"
  [ "${1:-}" = fip ] || return 0
  hsm_key_is 03 "$STOCK_PUB"
  hsm_key_is 04 "$CONSENT_PUB"
}

# Value of a Buildroot .config string option
br_opt() {
  sed -n "s/^$1=\"\{0,1\}\([^\"]*\)\"\{0,1\}\$/\1/p" "$build/.config"
}

build_path() {
  local uboot tfa=$build/build/arm-trusted-firmware-custom/tools
  uboot=$(echo "$build"/build/uboot-[0-9]*)
  [ -d "$uboot/tools" ] || die "no U-Boot build tree in $build/build"
  PATH=$uboot/tools:$tfa/cert_create:$tfa/fiptool:$build/host/bin:$build/host/sbin:$PATH
  for t in mkimage fit_check_sign dumpimage fdtput fdtget ubinize cert_create fiptool openssl; do
    command -v "$t" >/dev/null || die "$t not found in $build"
  done
}

cmd_images() {
  build=$TOP/output/release
  while [ $# -gt 1 ]; do
    case $1 in
      --build) build=$2 ;;
      *) usage ;;
    esac
    shift 2
  done
  [ $# -eq 1 ] || usage
  local out=$1
  [ -f "$build/.config" ] || die "$build is not a Buildroot output dir"
  [ -e "$out" ] && die "$out exists, pick a new OUT_DIR"
  build=$(cd "$build" && pwd)
  build_path
  check_hsm fip

  # NB: never sign debug artifacts with release keys
  local keys
  keys=$(fdtget -l "$build/images/u-boot.dtb" /signature)
  grep -qx "key-$FIT_KEYNAME" <<<"$keys" || die "u-boot.dtb lacks key-$FIT_KEYNAME"
  if [ "$test_keys" = 0 ]; then
    grep -q 'uboot-debug' <<<"$(br_opt BR2_TARGET_UBOOT_CONFIG_FRAGMENT_FILES)" &&
      die "refusing: $build is a debug build"
    grep -q insecure-test-key <<<"$keys" && die "refused: u-boot.dtb trusts insecure test key"
  fi

  mkdir -p "$out"
  out=$(cd "$out" && pwd)
  cp -a "$build/images/." "$out/"

  # 1. FIT in rootfs.img (self-checks against u-boot.dtb)
  "$BOARD/sign-rootimg.sh" ${FIT_ENGINE:+-N "$FIT_ENGINE"} \
    "$out/rootfs.img" "$out/u-boot.dtb" "$FIT_KEYDIR" "$FIT_KEYNAME"

  # 2. rootfs.ubi holds rootfs.img (A, B, factory): re-ubinize as fs/ubi/ubi.mk
  local cfg ext sub seq
  cfg=$(br_opt BR2_TARGET_ROOTFS_UBI_CUSTOM_CONFIG_FILE)
  local path
  while read -r ext path; do
    cfg=${cfg//\$($ext)/$path}
  done < <(sed -n 's/^export \(BR2_EXTERNAL_[A-Z0-9_]*_PATH\) = /\1 /p' "$build/.br2-external.mk")
  [ -f "$cfg" ] || die "ubinize config $cfg not found"
  sed "s;BR2_ROOTFS_UBIFS_PATH;$out/rootfs.ubifs;;s;BINARIES_DIR;$out;" "$cfg" >"$out/.ubinize.cfg"
  sub=$(br_opt BR2_TARGET_ROOTFS_UBI_SUBSIZE)
  # Keep the build's image sequence number (EC header bytes 24-27, random per run)
  seq=$(od -An -tu4 --endian=big -j24 -N4 "$build/images/rootfs.ubi" | tr -d ' ')
  # shellcheck disable=SC2046
  ubinize -Q "$seq" -o "$out/rootfs.ubi" -m "$(br_opt BR2_TARGET_ROOTFS_UBIFS_MINIOSIZE)" \
    -p "$(br_opt BR2_TARGET_ROOTFS_UBI_PEBSIZE)" $([ "$sub" != 0 ] && echo "-s $sub") \
    $(br_opt BR2_TARGET_ROOTFS_UBI_OPTS) "$out/.ubinize.cfg"
  rm "$out/.ubinize.cfg"

  # 3. FIPs: stock key for NAND, consent key for the USB-only FIPs
  local pub
  pub=$(mktemp)
  trap 'rm -f "$pub"' RETURN
  if [ "$test_keys" = 1 ]; then
    openssl pkey -in "$STOCK_KEY" -pubout -out "$pub"
    STOCK_PUB=$pub CONSENT_PUB=$pub
  fi
  "$BOARD/sign-fip.sh" -p "$STOCK_PUB" "$out/fip.bin" "$STOCK_KEY"
  for f in fip-consent.bin fip-programmer.bin; do
    [ -f "$out/$f" ] && "$BOARD/sign-fip.sh" -p "$CONSENT_PUB" "$out/$f" "$CONSENT_KEY"
  done

  echo "$SIGNED_WITH" >"$out/SIGNED"
  local sums
  sums=$(cd "$out" && find . -maxdepth 1 -type f -printf '%P\n' | sort | xargs sha256sum)
  echo "$sums" >"$out/SHA256SUMS"
  echo "sign-release: signed images in $out"
}

cmd_bundle() {
  local contents="" version="" images="" app_tree="" out
  while [ $# -gt 1 ]; do
    case $1 in
      --contents) contents=$2 ;;
      --version) version=$2 ;;
      --images) images=$2 ;;
      --app-tree) app_tree=$2 ;;
      *) usage ;;
    esac
    shift 2
  done
  [ $# -eq 1 ] && [ -n "$contents" ] && [ -n "$version" ] || usage
  out=$1
  [ -e "$out" ] && die "$out exists"
  for t in rauc mksquashfs openssl; do
    command -v "$t" >/dev/null || die "$t not found"
  done
  check_hsm

  local want_rootfs=0 want_fip=0 want_app=0 c
  for c in ${contents//,/ }; do
    case $c in
      rootfs) want_rootfs=1 ;;
      fip) want_fip=1 ;;
      app) want_app=1 ;;
      *) die "unknown bundle content $c" ;;
    esac
  done

  local work
  work=$(mktemp -d)
  # shellcheck disable=SC2064
  trap "rm -rf '$work'" EXIT
  mkdir "$work/bundle"
  {
    printf '[update]\ncompatible=%s\nversion=%s\n\n[bundle]\nformat=verity\n' "$COMPATIBLE" "$version"
  } >"$work/bundle/manifest.raucm"

  if [ $((want_rootfs + want_fip)) -gt 0 ]; then
    [ -n "$images" ] || die "--images required for rootfs/fip"
    [ "$(cat "$images/SIGNED" 2>/dev/null)" = "$SIGNED_WITH" ] ||
      die "$images is not an images dir signed with $SIGNED_WITH"
    (cd "$images" && sha256sum --quiet -c SHA256SUMS) || die "$images does not match its SHA256SUMS"
  fi
  if [ "$want_rootfs" = 1 ]; then
    cp "$images/rootfs.img" "$work/bundle/rootfs.img"
    printf '\n[image.rootfs]\nfilename=rootfs.img\n' >>"$work/bundle/manifest.raucm"
  fi
  if [ "$want_fip" = 1 ]; then
    # Keeps the unit's TF-A root certificates (dbl-buildroot rauc/fip-install)
    cp "$images/fip.bin" "$work/bundle/fip.img"
    printf '#!/bin/sh\nexec /usr/lib/rauc/fip-install "$@"\n' >"$work/bundle/hook.sh"
    chmod 755 "$work/bundle/hook.sh"
    printf '\n[hooks]\nfilename=hook.sh\n\n[image.bootloader]\nfilename=fip.img\nhooks=install\n' \
      >>"$work/bundle/manifest.raucm"
  fi
  if [ "$want_app" = 1 ]; then
    [ -n "$app_tree" ] || die "--app-tree required for app"
    make_app "$app_tree" "$work" "$work/bundle/app.raw"
    printf '\n[image.apps/app]\nfilename=app.raw\n' >>"$work/bundle/manifest.raucm"
  fi

  # The target kernel mounts the bundle: xz, not gzip
  rauc bundle --cert="$RELEASE_CRT" --key="$RELEASE_KEY" \
    --mksquashfs-args="-comp xz" "$work/bundle" "$out"
  rauc info --keyring="$KEYRING" "$out" >/dev/null || die "$out does not verify with $KEYRING"
  echo "sign-release: $(sha256sum "$out")"
}

# Signed sysext image from an app tree: make_app TREE WORK OUT.raw
make_app() {
  local tree=$1 work=$2 raw=$3 rel level
  command -v systemd-repart >/dev/null || die "systemd-repart not found (nix develop .#sign)"
  [ -d "$tree/usr" ] || die "$tree has no usr/"
  [ "$(find "$tree" -mindepth 1 -maxdepth 1 ! -name usr | wc -l)" = 0 ] || die "$tree has more than usr/"
  rel=$tree/usr/lib/extension-release.d/extension-release.app
  level=$(sed -n 's/^SYSEXT_LEVEL=//p' "$TOP/overlay/rootfs-overlay/usr/lib/os-release")
  grep -qx 'ID=syncro-os' "$rel" || die "$rel: ID is not syncro-os"
  grep -qx "SYSEXT_LEVEL=$level" "$rel" || die "$rel: SYSEXT_LEVEL is not $level (os-release)"

  # Writable copy so repart can clean up
  mkdir "$work/tree"
  cp -R "$tree/usr" "$work/tree/"
  chmod -R u+w "$work/tree"
  # -all-root: files not owned by the invoking user
  SYSTEMD_REPART_MKFS_OPTIONS_SQUASHFS=-all-root TMPDIR=${TMPDIR:-/tmp} \
    systemd-repart --offline=yes --empty=create --size=auto --architecture=arm \
    --definitions="$TOP/overlay/board/app-repart.d" --root="$work/tree" \
    --private-key-source="$KEY_SOURCE" --private-key="$RELEASE_KEY" \
    --certificate="$RELEASE_CRT" "$raw" >/dev/null
}

case "${1:-}" in
  images)
    shift
    cmd_images "$@"
    ;;
  bundle)
    shift
    cmd_bundle "$@"
    ;;
  *) usage ;;
esac
