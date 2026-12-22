#!/usr/bin/env bash
# Shared path resolution for the IN2020 (instantnoodlep) launchd/dyld diagnostics.
# Source this file from a bash script: . /path/to/env.sh   (do not execute it)
# Every variable can be overridden from the caller's environment. No file is written here.

if [ -n "${BASH_SOURCE[0]:-}" ]; then
  _diag_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
else
  _diag_dir="$(pwd)"
fi

: "${OS_PROFILE:=ios-16.5-20F66}"
: "${CONFIG_NAME:=instantnoodlep}"
: "${REPORT_DIR:=$PWD/launchd-dyld-report}"

# Main UniXNU checkout: /opt/UniXNU on the user's WSL by convention, else the
# sibling/parent checkout, else the current directory.
if [ -z "${UNIXNU_DIR:-}" ]; then
  for _cand in /opt/UniXNU "$_diag_dir/../.." "$PWD/UniXNU" "$PWD"; do
    if [ -f "$_cand/unixnu" ] && [ -f "$_cand/scripts/unixnu/payload.py" ]; then
      UNIXNU_DIR="$_cand"
      break
    fi
  done
fi
if [ -z "${UNIXNU_DIR:-}" ] || [ ! -f "$UNIXNU_DIR/unixnu" ]; then
  echo "error: UniXNU checkout not found; set UNIXNU_DIR=/path/to/UniXNU" >&2
  return 1 2>/dev/null || exit 1
fi
UNIXNU_DIR="$(cd "$UNIXNU_DIR" && pwd)"

# Board repository: the user's board repo is UniXNU-instantnoodlep, NOT -10-27.
if [ -z "${DEVICE_DIR:-}" ]; then
  for _cand in /opt/in2020/UniXNU-instantnoodlep \
               "$UNIXNU_DIR/../UniXNU-instantnoodlep" \
               "$PWD/UniXNU-instantnoodlep" \
               "/workspace/UniXNU-instantnoodlep-m1pj1epr"; do
    if [ -f "$_cand/board.toml" ]; then
      DEVICE_DIR="$_cand"
      break
    fi
  done
fi
if [ -z "${DEVICE_DIR:-}" ] || [ ! -f "$DEVICE_DIR/board.toml" ]; then
  echo "error: UniXNU-instantnoodlep board repo not found; set DEVICE_DIR=/path/to/UniXNU-instantnoodlep" >&2
  return 1 2>/dev/null || exit 1
fi
DEVICE_DIR="$(cd "$DEVICE_DIR" && pwd)"

# Shared SoC repository (feeds.toml "sm8250" local = ../UniXNU-sm8250-common).
if [ -z "${SOC_DIR:-}" ]; then
  for _cand in /opt/in2020/UniXNU-sm8250-common \
               "$UNIXNU_DIR/../UniXNU-sm8250-common" \
               "$DEVICE_DIR/../UniXNU-sm8250-common" \
               "$PWD/UniXNU-sm8250-common" \
               "/workspace/UniXNU-sm8250-common"; do
    if [ -d "$_cand" ] && { [ -f "$_cand/soc.toml" ] || [ -d "$_cand/.git" ]; }; then
      SOC_DIR="$_cand"
      break
    fi
  done
fi
: "${SOC_DIR:=}"

# Optional inputs. Empty is allowed; the scripts report what is missing.
if [ -z "${UEFI_DIR:-}" ]; then
  for _cand in /opt/in2020/uefi-instantnoodlep \
               "$DEVICE_DIR/../uefi-instantnoodlep" \
               "$UNIXNU_DIR/../uefi-instantnoodlep"; do
    if [ -d "$_cand" ]; then
      UEFI_DIR="$_cand"
      break
    fi
  done
fi
: "${UEFI_DIR:=}"

: "${OUT_DIR:=$UNIXNU_DIR/out/$CONFIG_NAME/$OS_PROFILE/$CONFIG_NAME}"
: "${BOOT_DIR:=/opt/in2020/boot}"
: "${SEED:=/opt/in2020/payload/data.dbr}"
: "${DTB:=/opt/in2020/data/partitions/fdt.dtb}"
: "${KERNEL:=$OUT_DIR/kernel/kernel.macho}"

if [ -z "${IPSW:-}" ]; then
  for _cand in /mnt/c/Users/132/Downloads/iPhone10,3,iPhone10,6_16.5_20F66_Restore.ipsw \
               "$UNIXNU_DIR/../iPhone10,3,iPhone10,6_16.5_20F66_Restore.ipsw"; do
    if [ -f "$_cand" ]; then
      IPSW="$_cand"
      break
    fi
  done
fi
: "${IPSW:=}"

export UNIXNU_DIR DEVICE_DIR SOC_DIR UEFI_DIR OUT_DIR BOOT_DIR SEED DTB KERNEL IPSW
export OS_PROFILE CONFIG_NAME REPORT_DIR

diag_have() {
  command -v "$1" >/dev/null 2>&1
}

diag_first_tool() {
  for _t in "$@"; do
    if command -v "$_t" >/dev/null 2>&1; then
      command -v "$_t"
      return 0
    fi
  done
  return 1
}

# Print the names of submodules whose work tree is empty (git status prefix '-').
diag_empty_submodules() {
  git -C "$UNIXNU_DIR" submodule status 2>/dev/null | awk '$1 ~ /^-/ {print $2}' || true
}
