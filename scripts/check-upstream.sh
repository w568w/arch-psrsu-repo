#!/usr/bin/env bash
set -euo pipefail

# Pacman-free upstream version checker (runs directly on ubuntu-latest host in ~5s).
# Queries [cachyos-znver4]/linux-cachyos from cachyos-znver4.db and [extra]/kwin
# from the Arch Linux packages JSON API, then compares against GitHub Release assets.

RELEASE_TAG="${RELEASE_TAG:-repo}"
FORCE_AMDGPU="${FORCE_AMDGPU:-false}"
FORCE_KWIN="${FORCE_KWIN:-false}"
OVERRIDE_AMDGPU_PKGREL="${OVERRIDE_AMDGPU_PKGREL:-}"
OVERRIDE_KWIN_REL="${OVERRIDE_KWIN_REL:-}"
CACHYOS_MIRROR_HOSTS=("${CACHYOS_MIRROR_HOST:-cdn77.cachyos.org}" "us.cachyos.org")
ARCH_API_HOST="${ARCH_API_HOST:-archlinux.org}"
ARCH_MIRROR_HOSTS=("${ARCH_MIRROR_HOST:-geo.mirror.pkgbuild.com}" "fastly.mirror.pkgbuild.com")
CURL_OPTS=(-fsSL --retry 5 --retry-all-errors --retry-delay 3 --connect-timeout 10 --max-time 30)

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

# 1. Fetch cachyos-znver4.db and extract linux-cachyos version
DB_FILE="${TMP_DIR}/cachyos-znver4.db"
FETCHED_DB=false
for host in "${CACHYOS_MIRROR_HOSTS[@]}"; do
  db_url="$(printf '%s://%s/repo/x86_64_v4/cachyos-znver4/cachyos-znver4.db' "https" "${host}")"
  if curl "${CURL_OPTS[@]}" "${db_url}" -o "${DB_FILE}"; then
    FETCHED_DB=true
    break
  fi
done
if [[ "${FETCHED_DB}" != "true" ]]; then
  echo "ERROR: failed to download cachyos-znver4.db from all mirrors" >&2
  exit 1
fi

LINUX_VER="$(
  tar --zstd -xOf "${DB_FILE}" --wildcards 'linux-cachyos-[0-9]*/desc' \
    | awk '!v && /^%VERSION%$/ {getline; print; v=1}'
)"
if [[ -z "${LINUX_VER}" ]]; then
  echo "ERROR: failed to parse linux-cachyos version from cachyos-znver4.db" >&2
  exit 1
fi

# 2. Fetch extra/kwin version from Arch Linux JSON API v1, falling back to extra.db mirrors
KWIN_VER=""
KWIN_API_URL="$(printf '%s://%s/api/v1/packages/extra/x86_64/kwin/' "https" "${ARCH_API_HOST}")"
if KWIN_JSON="$(curl "${CURL_OPTS[@]}" "${KWIN_API_URL}")"; then
  KWIN_VER="$(
    jq -r 'if (.epoch // 0) > 0 then "\(.epoch):\(.pkgver)-\(.pkgrel)" else "\(.pkgver)-\(.pkgrel)" end' <<< "${KWIN_JSON}" 2>/dev/null || true
  )"
  [[ "${KWIN_VER}" == "null-null" ]] && KWIN_VER=""
fi

if [[ -z "${KWIN_VER}" ]]; then
  echo "WARN: Arch Linux JSON API unavailable, falling back to extra.db mirrors" >&2
  EXTRA_DB="${TMP_DIR}/extra.db"
  for host in "${ARCH_MIRROR_HOSTS[@]}"; do
    extra_url="$(printf '%s://%s/extra/os/x86_64/extra.db' "https" "${host}")"
    if curl "${CURL_OPTS[@]}" "${extra_url}" -o "${EXTRA_DB}"; then
      KWIN_VER="$(
        tar -xOf "${EXTRA_DB}" --wildcards 'kwin-[0-9]*/desc' \
          | awk '!v && /^%VERSION%$/ {getline; print; v=1}'
      )"
      [[ -n "${KWIN_VER}" ]] && break
    fi
  done
fi

if [[ -z "${KWIN_VER}" ]]; then
  echo "ERROR: failed to parse extra/kwin version from Arch Linux API and mirrors" >&2
  exit 1
fi

KPKGVER="${LINUX_VER%-*}"
KPKGREL="${LINUX_VER##*-}"

# 3. Resolve matching CachyOS/linux git tag suffix (_tagrel)
KTAGREL=""
UPSTREAM_PKGBUILD="$(curl "${CURL_OPTS[@]}" https://raw.githubusercontent.com/CachyOS/linux-cachyos/master/linux-cachyos/PKGBUILD || true)"
if [[ -n "${UPSTREAM_PKGBUILD}" ]]; then
  PB_VER="$(awk -F= '/^pkgver=/{print $2; exit}' <<< "${UPSTREAM_PKGBUILD}" | tr -d "'\"[:space:]")"
  PB_REL="$(awk -F= '/^pkgrel=/{print $2; exit}' <<< "${UPSTREAM_PKGBUILD}" | tr -d "'\"[:space:]")"
  PB_TAGREL="$(awk -F= '/^_tagrel=/{print $2; exit}' <<< "${UPSTREAM_PKGBUILD}" | tr -d "'\"[:space:]")"
  if [[ "${PB_VER}" == "${KPKGVER}" && "${PB_REL}" == "${KPKGREL}" && -n "${PB_TAGREL}" ]]; then
    KTAGREL="${PB_TAGREL}"
  fi
fi

# Fallback: query CachyOS/linux tags and pick the highest tag <= KPKGREL
if [[ -z "${KTAGREL}" ]]; then
  KTAGREL="$(
    git ls-remote --tags --refs https://github.com/CachyOS/linux.git "refs/tags/cachyos-${KPKGVER}-*" \
      | awk -F"cachyos-${KPKGVER}-" '{print $2}' \
      | awk -v max="${KPKGREL}" '$1 ~ /^[0-9]+$/ && $1 <= max {print $1}' \
      | sort -n | tail -n1
  )"
fi
: "${KTAGREL:=${KPKGREL}}"

# 4. Query already-published package assets from GitHub Release
ASSETS=""
if command -v gh >/dev/null 2>&1 && [[ -n "${GH_TOKEN:-}" ]]; then
  ASSETS="$(gh release view "${RELEASE_TAG}" --json assets --jq '.assets[].name' 2>/dev/null || true)"
fi

AMDGPU_MAX_REL=0
KWIN_MAX_REL=0
ESC_AMDGPU_VER="${KPKGVER//./\\.}\\.${KPKGREL//./\\.}"
ESC_KWIN_VER="${KWIN_VER//./\\.}"
ESC_KWIN_VER="${ESC_KWIN_VER//:/[:.]}"

while IFS= read -r asset; do
  [[ -z "${asset}" ]] && continue
  if [[ "${asset}" =~ ^amdgpu-psrsu-cachyos-${ESC_AMDGPU_VER}-([0-9]+)-.*\.pkg\.tar\.zst$ ]]; then
    rel="${BASH_REMATCH[1]}"
    (( rel > AMDGPU_MAX_REL )) && AMDGPU_MAX_REL="${rel}"
  elif [[ "${asset}" =~ ^kwin-psrsu-${ESC_KWIN_VER}\.([0-9]+)-.*\.pkg\.tar\.zst$ ]]; then
    rel="${BASH_REMATCH[1]}"
    (( rel > KWIN_MAX_REL )) && KWIN_MAX_REL="${rel}"
  fi
done <<< "${ASSETS}"

BUILD_AMDGPU=false
BUILD_KWIN=false

if [[ "${FORCE_AMDGPU}" == "true" || "${AMDGPU_MAX_REL}" -eq 0 ]]; then
  BUILD_AMDGPU=true
fi
if [[ "${FORCE_KWIN}" == "true" || "${KWIN_MAX_REL}" -eq 0 ]]; then
  BUILD_KWIN=true
fi

NEXT_AMDGPU_PKGREL="${OVERRIDE_AMDGPU_PKGREL:-$((AMDGPU_MAX_REL + 1))}"
NEXT_KWIN_REL="${OVERRIDE_KWIN_REL:-$((KWIN_MAX_REL + 1))}"

emit() {
  echo "$1=$2"
  if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
    echo "$1=$2" >> "${GITHUB_OUTPUT}"
  fi
}

emit "linux_cachyos" "${LINUX_VER}"
emit "kpkgver" "${KPKGVER}"
emit "kpkgrel" "${KPKGREL}"
emit "ktagrel" "${KTAGREL}"
emit "kwin" "${KWIN_VER}"
emit "amdgpu_pkgrel" "${NEXT_AMDGPU_PKGREL}"
emit "kwin_rel" "${NEXT_KWIN_REL}"
emit "build_amdgpu" "${BUILD_AMDGPU}"
emit "build_kwin" "${BUILD_KWIN}"
