#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0
#
# Build a ROCKNIX image for Allwinner H700 handhelds with the Mali blob GPU stack.
# See README.md for what this does and why.

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PATCH_DIR="${HERE}/patches"
ROCKNIX_URL="https://github.com/ROCKNIX/distribution.git"
# The upstream commit every patch here was built and tested on.
TESTED_REF="0864f4c89ac560d2c8a4d073fc80fe470d0b90ab"
BRANCH="h700-mali"
DEVICE="H700"
MIN_FREE_GB=80

REF="tested"
SRC="${HERE}/rocknix"
USE_DOCKER=0
CHECK_ONLY=0
ASSUME_YES=0
RELEASE=0
# Committer of the patch commits in the ROCKNIX checkout. Fixed, with commit
# dates taken from the patches, so the same base and patches always give the
# same commit hash, which the image reports as its BUILD_ID.
AM_NAME="rocknix-h700-mali"
AM_EMAIL="build@localhost"

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Fetches ROCKNIX, applies the H700 Mali patches and builds a flashable image.

Options:
  --ref REF     What to build on top of (default: tested)
                  tested   the upstream commit these patches were tested on
                  latest   ROCKNIX's latest published release
                  next     the tip of ROCKNIX's next branch (experimental)
                  <ref>    any tag, branch or commit of ROCKNIX
  --src DIR     ROCKNIX checkout to use or create (default: ./rocknix)
  --docker      Build inside ROCKNIX's build container (needs docker or podman)
  --release     Build images to publish: in the container (implies --docker),
                with no user name, host name, home folder, local path or
                time zone of this machine in them, and check the result
  --check       Only fetch and apply the patches, don't build
  --yes         Don't ask for confirmation before building
  -h, --help    Show this help

A full build takes several hours and about ${MIN_FREE_GB} GB of disk space.
EOF
}

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mwarning:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

while [ $# -gt 0 ]; do
  case "$1" in
    --ref)    [ $# -ge 2 ] || die "--ref needs a value"; REF="$2"; shift 2 ;;
    --src)    [ $# -ge 2 ] || die "--src needs a value"; SRC="$2"; shift 2 ;;
    --docker) USE_DOCKER=1; shift ;;
    --release) RELEASE=1; USE_DOCKER=1; shift ;;
    --check)  CHECK_ONLY=1; shift ;;
    --yes)    ASSUME_YES=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; die "unknown option: $1" ;;
  esac
done

SRC="$(mkdir -p "$(dirname "${SRC}")" && cd "$(dirname "${SRC}")" && pwd)/$(basename "${SRC}")"

# WSL: a build on a Windows drive (/mnt/c, ...) is very slow and breaks on case
# insensitivity, symlinks and permissions. Build inside the Linux filesystem.
if grep -qi microsoft /proc/version 2>/dev/null; then
  case "${SRC}" in
    /mnt/[a-zA-Z]/*)
      die "${SRC} is on a Windows drive. Under WSL, build inside the Linux filesystem, \
for example: --src ~/rocknix (see README.md, 'Building on Windows')" ;;
  esac
fi

for cmd in git python3; do
  command -v "${cmd}" >/dev/null || die "'${cmd}' is required"
done
if [ "${CHECK_ONLY}" = 0 ] && [ "${USE_DOCKER}" = 0 ]; then
  command -v make >/dev/null || die "'make' is required (or use --docker)"
fi
ls "${PATCH_DIR}"/*.patch >/dev/null 2>&1 || die "no patches found in ${PATCH_DIR}"

# --- Warn about time and space before doing anything big ----------------------

if [ "${CHECK_ONLY}" = 0 ]; then
  free_gb="$(df -Pk "$(dirname "${SRC}")" | awk 'NR==2 { print int($4 / 1048576) }')"
  if [ "${free_gb}" -lt "${MIN_FREE_GB}" ]; then
    space_note="$(printf '\033[1;31monly %s GB free there: not enough\033[0m' "${free_gb}")"
  else
    space_note="${free_gb} GB free there"
  fi
  cat >&2 <<EOF

$(printf '\033[1;33m')!!! A full ROCKNIX build is big and slow !!!$(printf '\033[0m')

  Time:  several hours for the first build (the whole toolchain and every
         package, compiled twice: 32-bit and 64-bit). Later runs only rebuild
         what changed.
  Disk:  about ${MIN_FREE_GB} GB under ${SRC}
         (${space_note}). Use --src to build on another disk.
  Net:   ROCKNIX downloads every package's source during the build.

  To only check that the patches apply, without building, use --check.

EOF
  if [ "${ASSUME_YES}" = 0 ] && [ -t 0 ]; then
    read -r -p "Start the build? [y/N] " answer
    case "${answer}" in
      y|Y|yes|YES) ;;
      *) die "cancelled" ;;
    esac
  fi
fi

# --- Resolve what to build on -------------------------------------------------

case "${REF}" in
  tested)
    TARGET="${TESTED_REF}"
    ;;
  latest)
    # The release GitHub marks as latest, i.e. the one with published images.
    # Newer date tags can exist without a published release.
    log "Looking up the latest published ROCKNIX release"
    command -v curl >/dev/null || die "'curl' is required for --ref latest"
    TARGET="$(curl -fsSL "https://api.github.com/repos/ROCKNIX/distribution/releases/latest" \
      | python3 -c 'import json, sys; print(json.load(sys.stdin)["tag_name"])')" ||
      die "could not look up the latest ROCKNIX release"
    ;;
  *)
    TARGET="${REF}"
    ;;
esac
log "Building on: ${TARGET}"
if [ "${REF}" != "tested" ] && [ "${TARGET}" != "${TESTED_REF}" ]; then
  warn "the patches were tested on ROCKNIX ${TESTED_REF:0:7}; on ${TARGET} they may not apply or may not work"
fi

# --- Get the source -----------------------------------------------------------

if [ -d "${SRC}/.git" ]; then
  origin="$(git -C "${SRC}" remote get-url origin 2>/dev/null || true)"
  case "${origin}" in
    *ROCKNIX/distribution*) ;;
    *) die "${SRC} is not a ROCKNIX checkout (origin: ${origin:-none})" ;;
  esac
  if [ -d "${SRC}/.git/rebase-apply" ]; then
    git -C "${SRC}" am --abort
  fi
  if [ -n "$(git -C "${SRC}" status --porcelain --untracked-files=no)" ]; then
    die "${SRC} has uncommitted changes; commit, stash or remove them first"
  fi
elif [ -e "${SRC}" ] && [ -n "$(ls -A "${SRC}")" ]; then
  die "${SRC} exists and is not a git checkout"
else
  log "Cloning ROCKNIX into ${SRC} (history only, files are fetched as needed)"
  git clone --filter=blob:none --no-checkout "${ROCKNIX_URL}" "${SRC}"
fi

log "Fetching ${TARGET}"
git -C "${SRC}" fetch --filter=blob:none --tags origin \
  "+refs/heads/next:refs/remotes/origin/next"
if ! git -C "${SRC}" rev-parse -q --verify "${TARGET}^{commit}" >/dev/null &&
   ! git -C "${SRC}" rev-parse -q --verify "origin/${TARGET}^{commit}" >/dev/null; then
  git -C "${SRC}" fetch --filter=blob:none origin "${TARGET}" ||
    die "ROCKNIX has no ref named '${TARGET}'"
  TARGET_COMMIT="$(git -C "${SRC}" rev-parse FETCH_HEAD)"
elif git -C "${SRC}" rev-parse -q --verify "${TARGET}^{commit}" >/dev/null; then
  TARGET_COMMIT="$(git -C "${SRC}" rev-parse "${TARGET}^{commit}")"
else
  TARGET_COMMIT="$(git -C "${SRC}" rev-parse "origin/${TARGET}^{commit}")"
fi

log "Checking out ${TARGET_COMMIT:0:12} as branch ${BRANCH}"
git -C "${SRC}" checkout -q -B "${BRANCH}" "${TARGET_COMMIT}"

# --- Apply the patches --------------------------------------------------------

log "Applying $(ls "${PATCH_DIR}"/*.patch | wc -l) patches"
if ! git -C "${SRC}" -c user.name="${AM_NAME}" -c user.email="${AM_EMAIL}" \
     am -q -3 --whitespace=nowarn --committer-date-is-author-date "${PATCH_DIR}"/*.patch; then
  failed="$(cat "${SRC}/.git/rebase-apply/final-commit" 2>/dev/null | head -n 1 || true)"
  git -C "${SRC}" am --abort || true
  die "patch '${failed:-?}' does not apply to ${TARGET}. ROCKNIX changed the same files; \
build with --ref tested, or port the patch (see README.md, 'Moving to a newer ROCKNIX')"
fi
git -C "${SRC}" --no-pager log --oneline "${TARGET_COMMIT}..HEAD"

if [ "${CHECK_ONLY}" = 1 ]; then
  log "All patches apply. Source ready in ${SRC} (branch ${BRANCH}); not building (--check)."
  exit 0
fi

# --- Build --------------------------------------------------------------------

cd "${SRC}"
STAMP="$(mktemp)"
trap 'rm -f "${STAMP}"' EXIT
BUILD_LOG="${SRC}/build-${DEVICE}.log"

if [ "${USE_DOCKER}" = 1 ]; then
  command -v docker >/dev/null || command -v podman >/dev/null ||
    die "--docker needs docker or podman"
  if [ "${RELEASE}" = 1 ]; then
    # ROCKNIX's docker target copies every host environment variable into the
    # container (HOME, USER, ...) and mounts the checkout at its host path.
    # Give it a bare environment and a neutral path instead.
    log "Release build in ROCKNIX's build container at /build (several hours on a first build). Log: ${BUILD_LOG}"
    env -i PATH="${PATH}" HOME=/tmp TERM="${TERM:-dumb}" LANG=C.UTF-8 TZ=UTC \
      KBUILD_BUILD_USER=rocknix KBUILD_BUILD_HOST=builder DOCKER_WORK_DIR=/build \
      DOCKER_EXTRA_OPTS="-e PWD=/build" \
      make "docker-${DEVICE}" 2>&1 | tee "${BUILD_LOG}"
  else
    log "Building in ROCKNIX's build container (several hours on a first build). Log: ${BUILD_LOG}"
    make "docker-${DEVICE}" 2>&1 | tee "${BUILD_LOG}"
  fi
else
  # ROCKNIX's dependency check on Arch-based hosts asks for gcc-12/g++-12 by name.
  # Nothing in the build calls them, so point those names at the host compiler.
  if ! command -v gcc-12 >/dev/null && [ -r /etc/os-release ] &&
     grep -qiE '^ID(_LIKE)?=.*(arch|endeavouros)' /etc/os-release; then
    shim="${SRC}/.host-gcc12"
    mkdir -p "${shim}"
    ln -sf "$(command -v gcc)" "${shim}/gcc-12"
    ln -sf "$(command -v g++)" "${shim}/g++-12"
    export PATH="${shim}:${PATH}"
    log "No gcc-12 on this host: using ${shim} (links to the host gcc/g++)"
  fi
  log "Building (several hours on a first build). Log: ${BUILD_LOG}"
  make "${DEVICE}" 2>&1 | tee "${BUILD_LOG}"
fi

# --- Report -------------------------------------------------------------------

mapfile -t outputs < <(find "${SRC}/target" -maxdepth 1 -newer "${STAMP}" \
  \( -name "ROCKNIX-${DEVICE}.aarch64-*.img.gz" -o -name "ROCKNIX-${DEVICE}.aarch64-*.tar" \) | sort)
[ "${#outputs[@]}" -gt 0 ] || die "the build finished but produced no image; see ${BUILD_LOG}"

# --- Release check: nothing that identifies this machine ----------------------

verify_release() {
  local tarf="$1" work kernel_strings owners n hits found=0
  command -v unsquashfs >/dev/null || die "--release needs unsquashfs (squashfs-tools) to check the image"
  local needles=("${HOME}" "${SRC}" "$(cd "${SRC}" && pwd -P)" "/run/media/$(id -un)/"
                 "$(id -un)@$(uname -n)")
  [ "$(date +%Z)" = "UTC" ] || needles+=(" $(date +%Z) $(date +%Y)")

  work="$(mktemp -d "${SRC}/.release-check.XXXXXX")"
  trap 'rm -rf "${work}"; rm -f "${STAMP}"' EXIT
  log "Checking ${tarf##*/} for details of this machine"
  tar -xf "${tarf}" -C "${work}" --wildcards '*/target/KERNEL' '*/target/SYSTEM'
  unsquashfs -q -n -d "${work}/sys" "$(find "${work}" -name SYSTEM)" >/dev/null 2>&1 ||
    die "could not unpack the system image for checking"
  kernel_strings="${work}/kernel.strings"
  strings "$(find "${work}" -name KERNEL)" > "${kernel_strings}"

  grep -m1 'Linux version' "${kernel_strings}" | sed 's/^/    kernel: /' || true
  sed -n 's/^\(BUILD_[A-Z]*\)=/    \1=/p' "${work}/sys/etc/os-release"

  owners="$(tar -tvf "${tarf}" | awk '{ print $2 }' | sort -u)"
  if printf '%s\n' "${owners}" | grep -q "^$(id -un)/"; then
    warn "the .tar records '$(id -un)' as file owner"; found=1
  fi
  for n in "${needles[@]}"; do
    hits="$(grep -rlaF -- "${n}" "${work}/sys" "${kernel_strings}" 2>/dev/null || true)"
    if [ -n "${hits}" ]; then
      warn "found '${n}' in $(printf '%s\n' "${hits}" | wc -l) file(s), e.g. $(printf '%s\n' "${hits}" | sed -n 1p | sed "s|${work}/sys/||;s|${kernel_strings}|KERNEL|")"
      found=1
    fi
  done
  rm -rf "${work}"
  trap 'rm -f "${STAMP}"' EXIT
  [ "${found}" = 0 ] || die "the image contains details of this machine; don't publish it"
  log "No user name, host name, home folder, local path or local time zone found."
}

if [ "${RELEASE}" = 1 ]; then
  for f in "${outputs[@]}"; do
    case "${f}" in *.tar) verify_release "${f}" ;; esac
  done
fi

echo
log "Done. Built on ROCKNIX ${TARGET} (${TARGET_COMMIT:0:12}):"
for f in "${outputs[@]}"; do
  case "${f}" in
    *-DDR3.img.gz) what="flash to SD card (boards with DDR3 memory)" ;;
    *-DDR4.img.gz) what="flash to SD card (boards with DDR4 memory)" ;;
    *.img.gz)      what="flash to SD card" ;;
    *.tar)         what="update an existing install (copy to /storage/.update)" ;;
  esac
  printf '  %s\n      %s\n' "${f}" "${what}"
  [ -f "${f}.sha256" ] && printf '      sha256 %s\n' "$(cut -d' ' -f1 "${f}.sha256")"
done
echo
echo "See README.md for which image to pick and how to flash or update."
