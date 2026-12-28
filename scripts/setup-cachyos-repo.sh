#!/usr/bin/env bash
set -euo pipefail

# Configure [cachyos-znver4], x86_64_v4, and parallel downloads inside an archlinux:base-devel CI container.
CACHYOS_MIRROR_HOSTS=("${CACHYOS_MIRROR_HOST:-cdn77.cachyos.org}" "us.cachyos.org")

if grep -qE '^#?ParallelDownloads' /etc/pacman.conf; then
  sed -i 's/^#\?ParallelDownloads.*/ParallelDownloads = 10/' /etc/pacman.conf
else
  sed -i '/^\[options\]/a ParallelDownloads = 10' /etc/pacman.conf
fi

if grep -q '^Architecture' /etc/pacman.conf; then
  sed -i 's/^Architecture.*/Architecture = x86_64 x86_64_v4/' /etc/pacman.conf
else
  sed -i '/^\[options\]/a Architecture = x86_64 x86_64_v4' /etc/pacman.conf
fi

pacman-key --init
pacman-key --populate archlinux
pacman-key --recv-keys F3B607488DB35A47 --keyserver keyserver.ubuntu.com
pacman-key --lsign-key F3B607488DB35A47

if ! grep -q '^\[cachyos-znver4\]' /etc/pacman.conf; then
  {
    printf '\n[cachyos-znver4]\n'
    printf 'SigLevel = Required DatabaseOptional\n'
    for host in "${CACHYOS_MIRROR_HOSTS[@]}"; do
      # shellcheck disable=SC2016
      printf 'Server = %s://%s/repo/x86_64_v4/$repo\n' "https" "${host}"
    done
  } >> /etc/pacman.conf
fi

pacman -Syu --noconfirm
