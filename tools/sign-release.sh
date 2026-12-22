#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright 2026 Deadband Inc.
#
# Sign a release build with the DBL keys (HSM IDs, overlay/keys/README.md), or a
# debug build with the dbl-buildroot insecure test keys (--insecure-test-keys)
#
# Run in nix develop .#sign
#
# USAGE:
#   tools/sign-release.sh [--insecure-test-keys] images [--build DIR]
#       [--images DIR] OUT_DIR
#     --build: Buildroot output dir, for tools and config (default output/release)
#     --images: images to sign, e.g. the CI artifact (default: from --build)
#     Copies images to OUT_DIR, then signs as below:
#       rootfs.img FIT                      key 01 (rebuilds rootfs.ubi)
#       manifest.blob                       key 03 (hashes of FSBL, fip.bin,
#                                           fip-programmer.bin)
#     FIP certificates remain test-key signed until each unit's unitkey TA
#     re-signs them for this manifest (dbl-provision install-fip, sign)
#     Writes OUT_DIR/SIGNED and OUT_DIR/SHA256SUMS
#   tools/sign-release.sh [--insecure-test-keys] bundle --contents LIST [--version V]
#       [--images DIR] [--app-tree DIR] OUT.raucb
#     LIST: comma-separated rootfs, fip, fsbl, app (e.g. rootfs,fip)
#       rootfs, fip, fsbl: from an OUT_DIR made by `images`, given with --images
#         (fip, fsbl also bundle manifest.blob)
#       --version defaults to VERSION_ID in the rootfs os-release and must
#         match it when rootfs is in LIST; required without rootfs
#       fsbl: installs in a consent session only (dbl-provision update-fsbl),
#         not with rootfs or app
#       app: sysext image built from --app-tree (usr/ only, overlay/board/app-repart.d)
#     Bundle and app image signed with key 01
#     images with real keys checks that VERSION_ID matches a v* tag at HEAD
# /ENDUSAGE
set -euo pipefail

TOP=$(cd "$(dirname "$0")/.." && pwd)
KEYS=$TOP/overlay/keys
TESTKEYS=$TOP/modules/dbl-buildroot/board/myc-yf135/insecure-test-key
BOARD=$TOP/modules/dbl-buildroot/board/myc-yf135
DBL_VB=$TOP/modules/dbl-buildroot/support/verified-boot
COMPATIBLE=syncro

die() {
  echo "sign-release: $*" >&2
  exit 1
}

usage() {
  sed -n '/^# \/ENDUSAGE/q; /^# USAGE:/,$s/^# \{0,1\}//p' "$0" >&2
  exit 2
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
  MANIFEST_KEY=$TESTKEYS/insecure-test-key.key
  MANIFEST_ENGINE=
  MANIFEST_CRT=$TESTKEYS/insecure-test-key.crt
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
  MANIFEST_KEY='pkcs11:token=Pico-HSM;id=%03;type=private'
  MANIFEST_ENGINE=pkcs11
  MANIFEST_CRT=$KEYS/dbl-manifest.crt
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
  [ "${1:-}" = manifest ] || return 0
  hsm_key_is 03 "$MANIFEST_CRT"
}

# Value of a Buildroot .config string option
br_opt() {
  sed -n "s/^$1=\"\{0,1\}\([^\"]*\)\"\{0,1\}\$/\1/p" "$build/.config"
}

build_path() {
  local uboot tfa=$build/build/arm-trusted-firmware-custom/tools
  uboot=$(echo "$build"/build/uboot-[0-9]*)
  [ -d "$uboot/tools" ] || die "no U-Boot build tree in $build/build"
  PATH=$uboot/tools:$tfa/fiptool:$build/host/bin:$build/host/sbin:$PATH
  for t in mkimage fit_check_sign dumpimage fdtput fdtget ubinize fiptool openssl python3; do
    command -v "$t" >/dev/null || die "$t not found in $build"
  done
}

# VERSION_ID from usr/lib/os-release in $1/rootfs.squashfs
rootfs_version() {
  local v
  command -v unsquashfs >/dev/null || die "unsquashfs not found (nix develop .#sign)"
  v=$(unsquashfs -cat "$1/rootfs.squashfs" usr/lib/os-release 2>/dev/null |
    sed -n 's/^VERSION_ID=//p' | tail -n1 | sed "s/^[\"']//;s/[\"']\$//")
  [ -n "$v" ] || die "$1/rootfs.squashfs: no VERSION_ID in usr/lib/os-release"
  printf '%s\n' "$v"
}

# FIP $1: the U-Boot dtb in nt-fw must trust only the release key
check_fip() {
  local fip=$1 work=$2 nt=$2/nt off size keys saw=0 magic
  mkdir -p "$work"
  magic=$(printf '\320\015\376\355')
  fiptool unpack --nt-fw "$nt" "$fip" >/dev/null || die "$fip: cannot unpack"
  while IFS= read -r off; do
    size=$(od -An -tu4 --endian=big -j$((off + 4)) -N4 "$nt" | tr -d ' ')
    [ $((off + size)) -le "$(stat -c %s "$nt")" ] || continue
    dd if="$nt" of="$work.dtb" bs=1 skip="$off" count="$size" status=none
    keys=$(fdtget -l "$work.dtb" /signature 2>/dev/null) || continue
    grep -q insecure-test-key <<<"$keys" &&
      die "$fip: U-Boot device tree trusts insecure test key"
    grep -qx "key-$FIT_KEYNAME" <<<"$keys" && saw=1
  done < <(LC_ALL=C grep -abo "$magic" "$nt" | cut -d: -f1)
  [ "$saw" = 1 ] || die "$fip: no U-Boot device tree with key-$FIT_KEYNAME"
}

cmd_images() {
  build=$TOP/output/release
  local images=
  while [ $# -gt 1 ]; do
    case $1 in
      --build) build=$2 ;;
      --images) images=$2 ;;
      *) usage ;;
    esac
    shift 2
  done
  [ $# -eq 1 ] || usage
  local out=$1 work
  work=$(mktemp -d)
  # shellcheck disable=SC2064
  trap "rm -rf '$work'" EXIT
  [ -f "$build/.config" ] || die "$build is not a Buildroot output dir"
  [ -e "$out" ] && die "$out exists, pick a new OUT_DIR"
  build=$(cd "$build" && pwd)
  images=$(cd "${images:-$build/images}" && pwd) || die "no images dir"
  build_path

  # NB: never sign debug artifacts with release keys
  local keys
  keys=$(fdtget -l "$images/u-boot.dtb" /signature)
  grep -qx "key-$FIT_KEYNAME" <<<"$keys" || die "u-boot.dtb lacks key-$FIT_KEYNAME"
  if [ "$test_keys" = 0 ]; then
    grep -q 'uboot-debug' <<<"$(br_opt BR2_TARGET_UBOOT_CONFIG_FRAGMENT_FILES)" &&
      die "refusing: $build is a debug build"
    grep -q insecure-test-key <<<"$keys" && die "refused: u-boot.dtb trusts insecure test key"
    check_fip "$images/fip.bin" "$work/fip"
    check_fip "$images/fip-programmer.bin" "$work/fip-programmer"
    local ver tags
    ver=$(rootfs_version "$images")
    tags=$(git -C "$TOP" tag --points-at HEAD --list 'v*')
    if [ -n "$tags" ]; then
      printf '%s\n' "$tags" | grep -qx "v$ver" ||
        die "VERSION_ID $ver matches no tag at HEAD"
    else
      echo "sign-release: untagged build (VERSION_ID $ver)" >&2
    fi
  fi
  check_hsm manifest

  mkdir -p "$out"
  out=$(cd "$out" && pwd)
  cp -a "$images/." "$out/"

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
  seq=$(od -An -tu4 --endian=big -j24 -N4 "$images/rootfs.ubi" | tr -d ' ')
  # shellcheck disable=SC2046
  ubinize -Q "$seq" -o "$out/rootfs.ubi" -m "$(br_opt BR2_TARGET_ROOTFS_UBIFS_MINIOSIZE)" \
    -p "$(br_opt BR2_TARGET_ROOTFS_UBI_PEBSIZE)" $([ "$sub" != 0 ] && echo "-s $sub") \
    $(br_opt BR2_TARGET_ROOTFS_UBI_OPTS) "$out/.ubinize.cfg"
  rm "$out/.ubinize.cfg"

  # 3. Release manifest of image hashes (support/verified-boot/dbl_manifest.py)
  # gating unit TA signing of TF-A certificates
  local bl2
  bl2=$(find "$out" -maxdepth 1 -name 'tf-a-*-tf-a.stm32' -print -quit)
  [ -n "$bl2" ] || die "no tf-a-*-tf-a.stm32 in $out"
  "$DBL_VB/dbl_manifest.py" make --bl2 "$bl2" --fip "$out/fip.bin" \
    --service-fip "$out/fip-programmer.bin" --release-id "$(basename "$out")" \
    -o "$work/manifest.bin"
  "$DBL_VB/dbl_manifest.py" sign "$work/manifest.bin" -k "$MANIFEST_KEY" \
    ${MANIFEST_ENGINE:+-N "$MANIFEST_ENGINE"} -o "$out/manifest.blob"
  "$DBL_VB/dbl_manifest.py" verify "$out/manifest.blob" --cert "$MANIFEST_CRT" >/dev/null ||
    die "manifest does not verify with $MANIFEST_CRT"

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
  [ $# -eq 1 ] && [ -n "$contents" ] || usage
  out=$1
  [ -e "$out" ] && die "$out exists"
  for t in rauc mksquashfs openssl; do
    command -v "$t" >/dev/null || die "$t not found"
  done

  local want_rootfs=0 want_fip=0 want_fsbl=0 want_app=0 c
  for c in ${contents//,/ }; do
    case $c in
      rootfs) want_rootfs=1 ;;
      fip) want_fip=1 ;;
      fsbl) want_fsbl=1 ;;
      app) want_app=1 ;;
      *) die "unknown bundle content $c" ;;
    esac
  done
  # Consent session vs stock boot (rauc pre-install)
  [ "$want_fsbl" = 0 ] || [ $((want_rootfs + want_app)) = 0 ] ||
    die "fsbl installs in a consent session, rootfs and app in a stock boot: separate bundles"

  if [ $((want_rootfs + want_fip + want_fsbl)) -gt 0 ]; then
    [ -n "$images" ] || die "--images required for rootfs/fip/fsbl"
    [ "$(cat "$images/SIGNED" 2>/dev/null)" = "$SIGNED_WITH" ] ||
      die "$images is not an images dir signed with $SIGNED_WITH"
    (cd "$images" && sha256sum --quiet -c SHA256SUMS) || die "$images does not match its SHA256SUMS"
  fi
  if [ "$want_rootfs" = 1 ]; then
    local v
    v=$(rootfs_version "$images")
    if [ -z "$version" ]; then
      version=$v
    elif [ "$version" != "$v" ]; then
      die "--version $version does not match rootfs VERSION_ID $v"
    fi
  fi
  [ -n "$version" ] || usage
  check_hsm

  local work
  work=$(mktemp -d)
  # shellcheck disable=SC2064
  trap "rm -rf '$work'" EXIT
  mkdir "$work/bundle"
  {
    printf '[update]\ncompatible=%s\nversion=%s\n\n[bundle]\nformat=verity\n' "$COMPATIBLE" "$version"
  } >"$work/bundle/manifest.raucm"

  if [ "$want_rootfs" = 1 ]; then
    cp "$images/rootfs.img" "$work/bundle/rootfs.img"
    printf '\n[image.rootfs]\nfilename=rootfs.img\n' >>"$work/bundle/manifest.raucm"
  fi
  if [ $((want_fip + want_fsbl)) -gt 0 ]; then
    # Unit TA signs for this manifest: FIP certificates (install-fip), BL2 (update-fsbl)
    cp "$images/manifest.blob" "$work/bundle/manifest.blob"
    # shellcheck disable=SC2016 # expanded by hook.sh on the unit
    printf '%s\n' '#!/bin/sh' '[ "$1" = slot-install ] || exit 0' \
      'case $RAUC_SLOT_CLASS in bootloader) op=install-fip ;; fsbl) op=update-fsbl ;; *) exit 1 ;; esac' \
      'exec dbl-provision "$op" "$RAUC_IMAGE_NAME" "$RAUC_BUNDLE_MOUNT_POINT/manifest.blob"' \
      >"$work/bundle/hook.sh"
    chmod 755 "$work/bundle/hook.sh"
    printf '\n[hooks]\nfilename=hook.sh\n' >>"$work/bundle/manifest.raucm"
  fi
  if [ "$want_fsbl" = 1 ]; then
    local bl2
    bl2=$(find "$images" -maxdepth 1 -name 'tf-a-*-tf-a.stm32' -print -quit)
    [ -n "$bl2" ] || die "no tf-a-*-tf-a.stm32 in $images"
    cp "$bl2" "$work/bundle/fsbl.img"
    printf '\n[image.fsbl]\nfilename=fsbl.img\nhooks=install\n' >>"$work/bundle/manifest.raucm"
  fi
  if [ "$want_fip" = 1 ]; then
    cp "$images/fip.bin" "$work/bundle/fip.img"
    printf '\n[image.bootloader]\nfilename=fip.img\nhooks=install\n' >>"$work/bundle/manifest.raucm"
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
