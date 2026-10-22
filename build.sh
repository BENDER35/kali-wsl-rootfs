#!/usr/bin/env bash
#
# $ ./$0
# $ ./$0 --branch kali-rolling --arch arm64
# $ ./$0 -b kali-dev -a amd64 -T headless -D xfce
# $ BUILD_MIRROR=http://kali.download/kali ./$0
# $ http_proxy= ./$0
# $ DEBUG=1 ./$0
#
# REF:
#   - https://gitlab.com/kalilinux/build-scripts/kali-container
#   - https://gitlab.com/kalilinux/build-scripts/kali-wsl-rootfs
#   - https://gitlab.com/kalilinux/nethunter/build-scripts/kali-nethunter-rootfs
#
#   - https://gitlab.com/kalilinux/build-scripts/kali-container/-/blob/master/build-rootfs.sh (REF: b65b5a63ffc0f520f2736b531250aaa954568ed2)
#   - https://gitlab.com/kalilinux/nethunter/build-scripts/kali-nethunter-rootfs/-/blob/main/stages/stage1.sh (REF: c0f10f036c07ed69a74c23a70ff2d24c05320ed2)
#

# - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -

#
## Environment
#

set -euEo pipefail
trap 'echo "ERROR: ${BASH_SOURCE[0]}:${LINENO} (status ${?})" >&2' ERR
trap 'cleanup_perms' EXIT   # cleanup_chroot() gets added in at times
trap 'cleanup_ps' INT TERM

cd "$( dirname "$( readlink -f "${BASH_SOURCE[0]}" )" )"

# - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -

#
## Variables
#

## Defaults
DEFAULT_ARCH="amd64"
DEFAULT_BRANCH="kali-rolling"
DEFAULT_BUILD_MIRROR="http://http.kali.org/kali"
DEFAULT_DESKTOP="none"
DEFAULT_KALI_HOSTNAME="kali"
DEFAULT_KEEP="false"
DEFAULT_OUT_DIR="${PWD}/output"
DEFAULT_PACKAGES=
DEFAULT_TOOLSET="none"   # The value "default" depends on ${DESKTOP}  See: default_toolset()

ARCH="${ARCH:-$DEFAULT_ARCH}"
BRANCH="${BRANCH:-$DEFAULT_BRANCH}"
BUILD_MIRROR="${BUILD_MIRROR:-$DEFAULT_BUILD_MIRROR}"
DEBUG="${DEBUG:-}"
DESKTOP="${DESKTOP:-$DEFAULT_DESKTOP}"
HOST_ARCH=$( dpkg --print-architecture 2>/dev/null || true )   # Alt: $( uname -m )
KALI_HOSTNAME="${KALI_HOSTNAME:-$DEFAULT_KALI_HOSTNAME}"
KEEP="${KEEP:-$DEFAULT_KEEP}"
OUT_DIR="${OUT_DIR:-$DEFAULT_OUT_DIR}"
OUT_FILENAME=
PACKAGES="${PACKAGES:-$DEFAULT_PACKAGES}"
PLATFORM="rootfs"
PROJECT="WSL"
PROMPT="#"
SCRATCHPAD_DIR="${SCRATCHPAD_DIR:-$( mktemp -d )}"   # Build working directory. Becomes the chroot's "/"
TOOLSET="${TOOLSET:-$DEFAULT_TOOLSET}"
VERSION="${VERSION:-}"   # Its default value depends on ${BRANCH}  See: default_version()

## Apt caching proxies to auto-detect
KNOWN_CACHING_PROXIES="\
3142 apt-cacher-ng
8000 squid-deb-proxy"
DETECTED_CACHING_PROXY=

## Supported values
SUPPORTED_ARCHITECTURES="amd64 arm64"
SUPPORTED_BRANCHES="kali-rolling kali-dev kali-last-snapshot"
SUPPORTED_DESKTOPS="xfce e17 gnome i3 kde lxde mate none"
SUPPORTED_TOOLSETS="default everything headless large none"

# - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -

#
## Functions
#

## display_help - print usage info and exit
display_help() {
  cat <<EOF
Usage: $( basename "${0}" ) [OPTIONS]

Build a Kali Linux ${PROJECT} ${PLATFORM}.

Build options:
  -a, --arch ARCH              Build a ${PLATFORM} for this architecture (default: $( b "${DEFAULT_ARCH}" ))
                               Supported: ${SUPPORTED_ARCHITECTURES}
  -b, --branch BRANCH          Kali branch used to build the ${PLATFORM} (default: $( b "${DEFAULT_BRANCH}" ))
                               Supported: ${SUPPORTED_BRANCHES}
  -k, --keep                   Keep intermediary build artifacts
  -m, --mirror URL             Mirror used to build the ${PLATFORM} (default: $( b "${DEFAULT_BUILD_MIRROR}" ))
  -o, --output DIR             Output directory (default: $( b "${DEFAULT_OUT_DIR}" ))
  -x, --version VERSION        What to name the ${PLATFORM} release as (default: $( b "$( default_version )" ))
  -h, --help                   Show this help and exit

${PROJECT} options:
  -D, --desktop DESKTOP        Desktop environment installed in the ${PLATFORM} (default: $( b "${DEFAULT_DESKTOP}" ))
                               Supported: ${SUPPORTED_DESKTOPS}
  -H, --hostname HOSTNAME      Set system host name (default: $( b "${DEFAULT_KALI_HOSTNAME}" ))
  -P, --packages PKGS          Install extra packages (comma/space separated list)
  -T, --toolset TOOLSET        The selection of tools to include in the ${PLATFORM} (default: $( b "${DEFAULT_TOOLSET}" ))
                               Supported: ${SUPPORTED_TOOLSETS}

Apt caching proxy:
  Auto-detected: localhost:3142 (apt-cacher-ng), localhost:8000 (squid-deb-proxy).
  If detected and http_proxy is not set, http_proxy is exported automatically.

Supported environment variables:
  http_proxy  HTTP proxy URL, see README.md for details
  DEBUG       Print extra debug output
  Any --flag value can be pre-set via its env var (e.g. ARCH, BUILD_MIRROR, OUT_DIR)

Examples:
  $( basename "${0}" )
  $( basename "${0}" ) --branch kali-rolling --arch arm64
  $( basename "${0}" ) -b kali-dev -a amd64 -T headless -D xfce
EOF
  exit 0
}

## b <text> - bold-wrap text if writing to a TTY, else pass through
if [ -t 1 ] && [ -t 2 ]; then
  b() { tput bold; echo -n "${*}"; tput sgr0; }
else
  b() { echo -n "${*}"; }
fi

## vrun <cmd> [args] - log timestamped command, then execute it
##   Using pipes with vrun() doesn't work too well
vrun() { { echo -n "[$( date -u +'%H:%M:%S' )] ${PROJECT// /}:~${PROMPT} "; b "${*}"; echo; } 1>&2; "${@}" <&0 & child_pid=${!}; local _rc=0; wait "${child_pid}" || _rc=${?}; return "${_rc}"; }

## point <text> - print a bullet-prefixed line
point() { echo " * ${*}"; }
## warn <msg> - print WARNING-prefixed message to stderr
warn()  { echo "WARNING: ${*}" 1>&2; }
## fail <msg> - print ERROR-prefixed message to stderr and exit 1
fail()  { echo "ERROR: ${*}" 1>&2; exit 1; }
## debug <msg> - print DEBUG-prefixed message to stderr
debug() { [ -n "${DEBUG}" ] && echo "DEBUG: ${*}" 1>&2; return 0; }

## require_arg <flag> <value> - fail if value is empty
require_arg() {
  [ -n "${2:-}" ] || fail "Option ${1} requires an argument";
}

## fail_invalid <flag> <value> [extra...] - fail with "Invalid value 'X' for option Y (...)"
fail_invalid() {
  local _msg="Invalid value '${2}' for option ${1}"

  shift 2
  [ "${#}" -gt 0 ] \
    && _msg="${_msg} (${*})"
  fail "${_msg}"
}

## in_list <word> <list> - return 0 if word matches any item, else 1
in_list() {
  local _word="${1}"
  local _list="${2}"
  local _item=

  # shellcheck disable=SC2086  # ${list} is intentionally word-split
  for _item in ${_list}; do
    [ "${_item}" = "${_word}" ] \
      && return 0
  done
  return 1
}

## kali_message <title> - wrap piped lines in a kali-themed box with bold title
kali_message() {
  local _line=

  echo   "┏━━($( b "$*" ))"
  while IFS= read -r _line; do
    echo "┃ ${_line}"
  done
  echo   "┗━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
}

## default_version - return BRANCH minus "kali-" prefix (e.g. "last_snapshot" from "kali-last-snapshot")
default_version() {
  local _version="${BRANCH#kali-}"
  #[ -n "${CI_COMMIT_SHORT_SHA:-}" ] \
  #  && _version="${_version}_${CI_COMMIT_SHORT_SHA}"
  echo "${_version//-/_}";   # Alt: echo "${_version//-/_}_$( date -u +%Y_%m_%d )"
}

## is_cross_build - return 0 if HOST_ARCH and ARCH require cross-architecture builds, else 1
is_cross_build() {
  [ "${HOST_ARCH}" != "${ARCH}" ]
}

## cleanup_ps - kill vrun() processes
cleanup_ps() {
  if [ -n "${child_pid:-}" ]; then
    #pkill -TERM -P "${child_pid}" 2>/dev/null || true
    kill -TERM "${child_pid}"     2>/dev/null || true
  fi
}

## cleanup_perms - chown ${OUT_DIR} back to non-root who ran ./build*.sh (matters more if ran with sudo)
cleanup_perms() {
  local _uid="${HOST_UID:-${SUDO_UID:-}}"
  local _gid="${HOST_GID:-${SUDO_GID:-${_uid}}}"

  [ -n "${_uid}" ]      || return 0
  [ -d "${OUT_DIR:-}" ] || return 0
  chown -R "${_uid}:${_gid}" "${OUT_DIR}/" || true                                                                     # Skipping: $ chown -v [...]   ...too noisy
  #chown -R "${_uid}:${_gid}" "${SCRATCHPAD_DIR}/" 2>/dev/null || true   # In-case ${SCRATCHPAD_DIR} is outside repo   # Skipping: $ chown -v [...]   ...too noisy
}

## detect_container - return engine name if running in a container, else empty
detect_container() {
  local _engine=

  if [ -e /.dockerenv ]; then
    echo "docker"
    return
  fi

  if [ -e /run/.containerenv ]; then
    _engine=$( grep -oE '^engine="?[^"]*"?' /run/.containerenv 2>/dev/null \
                  | sed -E 's/^engine="?([^"]*)"?/\1/' \
                  | head -1 \
                || true )
    echo "${_engine:-podman}"
    return
  fi

  if [ -r /proc/1/environ ]; then
    _engine=$( tr '\0' '\n' < /proc/1/environ 2>/dev/null \
                  | sed -n 's/^container=//p' \
                  | head -1 )
    if [ -n "${_engine}" ]; then
      echo "${_engine}"
      return
    fi
  fi

  if [ -r /proc/1/cgroup ]; then
    _engine=$( grep -oE '(docker|containerd|podman|lxc|kubepods)' /proc/1/cgroup 2>/dev/null \
                  | head -1 \
                || true )
    if [ -n "${_engine}" ]; then
      echo "${_engine}"
      return
    fi
  fi

  return 0
}

## detect_apt_caching_proxy - return "PORT NAME" of a local apt-caching proxy, or empty
detect_apt_caching_proxy() {
  local _port=
  local _proxy=

  ## Use APT's configured proxy if set
  if [ -x /usr/bin/apt-config ]; then
    _proxy=$( apt-config dump --format '%v%n' Acquire::http::Proxy )
    _proxy="${_proxy%/}"
    [[ "${_proxy}" == *:*:* ]] && _port="${_proxy##*:}"
    if [[ "${_port}" =~ ^[0-9]+$ ]]; then
      echo "${_port} apt-config"
      return
    fi
  fi

  ## Attempt to detect well-known http caching proxies on localhost
  ##   See bash(1) section "REDIRECTION". This is not bullet-proof.
  while read -r _port _proxy; do
    ( : </dev/tcp/localhost/"${_port}" ) 2>/dev/null \
      || continue
    echo "${_port} ${_proxy}"
    return
  done <<< "${KNOWN_CACHING_PROXIES}"
}

## create_image - main magic
create_image() {
  export LC_ALL=C
  export MALLOC_CHECK_=0   # Workaround for glibc inside chroot: https://bugs.launchpad.net/ubuntu/+bug/520465

  ## Make sure the chroot's root is accessible to non-root (otherwise, packages may break, e.g. openvas-scanner's `_gvm`)
  mkdir -pv "${SCRATCHPAD_DIR}"
  chmod 0755 -v "${SCRATCHPAD_DIR}"
  chown -v root:root "${SCRATCHPAD_DIR}"

  #
  ## Stage [1/4] - Debootstrap to create basic chroot
  #

  local _cmd_args=()
  ## If we are using a foreign architecture (e.g. arm64 on amd64) we are opt'ing to do debootstrap in 2 stages
  ##   Newer versions of debootstrap may auto-handle this in the future
  if is_cross_build; then
    point "Foreign architecture: ${HOST_ARCH} machine, for ${ARCH} ${PLATFORM}"
    _cmd_args=(--foreign)

    ## Docker needs binfmt to run arm
    ##   Without below commands second-stage and chroot will fail
    ##   REF: https://web.archive.org/web/20191108143948/http://neophob.com/2014/10/run-arm-binaries-in-your-docker-container-using-boot2docker/
    if ! mountpoint -q /proc/sys/fs/binfmt_misc; then
      point "binfmt_misc not mounted"

      ## Method #1 - Docker fail (See legacy blog above)
      #if [ "$( detect_container )" = docker ]; then
      #  ls /proc/sys/fs/binfmt_misc/qemu-* >/dev/null 2>&1 \
      #    || fail "No qemu binfmt handlers. On the host: '$ apt-get install qemu-user-static' (Debian <=12) or '$ apt-get install qemu-user qemu-user-binfmt' (Debian >=13)"
      #fi
      #vrun mount -v binfmt_misc -t binfmt_misc /proc/sys/fs/binfmt_misc
      ## Method #2 - Both warning: fix-binary (F) keeps an open fd to the interpreter, so foreign binaries run even where this table is invisible: $ cat /proc/sys/fs/binfmt_misc/qemu-aarch64
      vrun mount -v binfmt_misc -t binfmt_misc /proc/sys/fs/binfmt_misc \
        || { [ -n "$( detect_container )" ] \
          || warn "Cannot mount binfmt_misc. If no handler is registered on the host: '$ apt-get install qemu-user-static' (Debian <=12) or '$ apt-get install qemu-user qemu-user-binfmt' (Debian >=13)"; }
    fi
  fi
  [ -n "${DEBUG}" ] && _cmd_args+=(--verbose)

  ## Install all packages of priority required and important, including apt. Skipping: --variant=minbase
  ##   Debian <= "Stretch" 9 doesn't have Kali in debootstrap, Debian >= "Buster" 10 does
  vrun /usr/sbin/debootstrap \
      "${_cmd_args[@]}" \
      --arch "${ARCH}" \
      --components=main,contrib,non-free,non-free-firmware \
      --include=kali-archive-keyring \
      "${BRANCH}" \
      "${SCRATCHPAD_DIR}/" \
      "${BUILD_MIRROR}" \
    || debootstrap_log "$?"

  ## Going forwards, if we need to quit unmount and try and set permissions
  trap 'cleanup_chroot "${SCRATCHPAD_DIR}"; cleanup_perms' EXIT
  vrun mount -v -t proc proc      "${SCRATCHPAD_DIR}"/proc
  vrun mount -v --bind  /dev      "${SCRATCHPAD_DIR}"/dev
  ## /dev/pts #1 - Share the host's pty namespace
  #vrun mount -v --bind  /dev/pts "${SCRATCHPAD_DIR}"/dev/pts
  ## /dev/pts #2 - Fresh/isolated pty namespace
  vrun mount -v -t devpts none    "${SCRATCHPAD_DIR}"/dev/pts
  #vrun mount -v -t sysfs sys     "${SCRATCHPAD_DIR}"/sys

  if is_cross_build; then
    local _qemu=

    if [ "${ARCH}" = "arm64" ]; then
      _qemu=$( find_qemu_static aarch64 ) \
        || fail "Can't find qemu-aarch64 (${HOST_ARCH} / ${ARCH})"
    elif [ "${ARCH}" = "amd64" ]; then
      _qemu=$( find_qemu_static x86_64 ) \
        || fail "Can't find qemu-x86_64 (${HOST_ARCH} / ${ARCH})"
    else
      fail "Unsure of cross-build architecture: ${HOST_ARCH} / ${ARCH}"
    fi
    vrun cp -v "${_qemu}" "${SCRATCHPAD_DIR}/usr/bin/"

    rootfs_chroot /debootstrap/debootstrap \
        --second-stage \
      || debootstrap_log "$?"
  fi

  ## Re-mount as debootstrap's setup_proc() umount_on_exit's these when --second-stage exits
  ##   Handy if installing additional packages outside of its normal workflow
  ##   > E: Can not write log (Is /dev/pts mounted?) - posix_openpt (19: No such device)
  mountpoint -q "${SCRATCHPAD_DIR}"/proc \
    || vrun mount -v -t proc proc   "${SCRATCHPAD_DIR}"/proc
  mountpoint -q "${SCRATCHPAD_DIR}"/dev/pts \
    || vrun mount -v -t devpts none "${SCRATCHPAD_DIR}"/dev/pts

  #
  ## Stage [2/4] - Configure OS
  #

  ## Set shell profile
  vrun cp -v ./extra-files/etc/profile "${SCRATCHPAD_DIR}/etc/profile"

  ## Set hostname
  echo "${KALI_HOSTNAME}" | tee "${SCRATCHPAD_DIR}"/etc/hostname

  ## Create hosts file
  printf '%s\n' \
    "127.0.0.1       localhost" \
    "127.0.1.1       ${KALI_HOSTNAME}" \
    "" \
    "# The following lines are desirable for IPv6 capable hosts" \
    "::1     localhost ip6-localhost ip6-loopback" \
    "ff02::1 ip6-allnodes" \
    "ff02::2 ip6-allrouters" \
    "fe00::0 ip6-localnet" \
    "ff00::0 ip6-mcastprefix" \
    > "${SCRATCHPAD_DIR}/etc/hosts"

  ## DNS
  #vrun truncate -s 0 "${SCRATCHPAD_DIR}"/etc/resolv.conf
  vrun cp -v /etc/resolv.conf "${SCRATCHPAD_DIR}/etc/resolv.conf"

  ## Add the files for WSL v2.4.4+ (November 2024)
  updated_wsl_format

  #
  ## Stage [3/4] - Install Packages & modify configurations
  #

  ## Prevent services from starting during package installation in the chroot
  ##   > invoke-rc.d: could not determine current runlevel
  ##   Method #1
  #rootfs_chroot dpkg-divert --add --local --divert /usr/sbin/invoke-rc.d.chroot --rename /usr/sbin/invoke-rc.d
  #rootfs_chroot cp -v /bin/true /usr/sbin/invoke-rc.d
  ##   Method #2
  vrun cp -v ./extra-files/usr/sbin/policy-rc.d "${SCRATCHPAD_DIR}/usr/sbin/policy-rc.d"   # Alt: printf '#!/bin/sh\nexit 101\n' > "${SCRATCHPAD_DIR}/usr/sbin/policy-rc.d"   # Alt: printf '%s\n' '#!/bin/sh' 'exit 101'
  vrun chmod -v 0755 "${SCRATCHPAD_DIR}/usr/sbin/policy-rc.d"
  ## Make systemd happy when doing cross-arch builds (arm64 on amd64 host)
  ##   > /proc/ is not mounted, but required for successful operation of systemd-tmpfiles. Please mount /proc/. Alternatively, consider using the --root= or --image= switches.
  rootfs_chroot dpkg-divert --add --local --divert /usr/bin/systemd-tmpfiles.chroot --rename /usr/bin/systemd-tmpfiles
  vrun cp -v ./extra-files/usr/bin/systemd-tmpfiles "${SCRATCHPAD_DIR}/usr/bin/systemd-tmpfiles"
  vrun chmod -v 0755 "${SCRATCHPAD_DIR}/usr/bin/systemd-tmpfiles"

  ## In theory not needed, debootstrap has only just run
  rootfs_chroot apt-get update

  #rootfs_chroot apt-get --yes --quiet install kali-defaults   # Skipping: --no-install-recommends
  rootfs_chroot apt-get --yes --quiet install kali-linux-wsl

  [ "${TOOLSET}" != "none" ] && \
    rootfs_chroot apt-get --yes --quiet install "kali-linux-${TOOLSET}"

  if [ "${DESKTOP}" != "none" ]; then
    rootfs_chroot apt-get --yes --quiet install "kali-desktop-${DESKTOP}" xorg xrdp

    point "Switching xrdp to use 3390/TCP"
    vrun sed -i 's/^port=3389$/port=3390/' "${SCRATCHPAD_DIR}"/etc/xrdp/xrdp.ini
  fi

  # shellcheck disable=SC2086  # ${PACKAGES} is intentionally word-split into multiple package names
  [ -n "${PACKAGES}" ] && \
    rootfs_chroot apt-get --yes --quiet install ${PACKAGES}

  #rootfs_chroot rm -fv /usr/sbin/invoke-rc.d
  rootfs_chroot rm -fv /usr/sbin/policy-rc.d
  rootfs_chroot rm -fv /usr/bin/systemd-tmpfiles
  #rootfs_chroot dpkg-divert --remove --rename /usr/sbin/invoke-rc.d
  rootfs_chroot dpkg-divert --remove --rename /usr/bin/systemd-tmpfiles

  #
  ## Stage [4/4] - Clean-up
  #

  ## Clean - APT packages
  rootfs_chroot apt-get --yes --quiet clean
  rootfs_chroot apt-get autoremove --yes --purge
  vrun rm -vrf "${SCRATCHPAD_DIR}"/var/lib/apt/lists/*
  vrun mkdir -vp "${SCRATCHPAD_DIR}"/var/lib/apt/lists/partial

  ## Remove the old sources.list, if any
  vrun rm -fv "${SCRATCHPAD_DIR}"/etc/apt/sources.list.d/* "${SCRATCHPAD_DIR}"/etc/apt/sources.list

  ## Define stock apt sources
  ##   REF: https://www.kali.org/docs/general-use/updating-kali/
  vrun cp -v ./extra-files/etc/apt/sources.list.d/kali.sources "${SCRATCHPAD_DIR}/etc/apt/sources.list.d/kali.sources"

  ## REF: https://gitlab.com/kalilinux/build-scripts/kali-arm/-/blob/main/common.d/clean_system.sh
  rootfs_chroot sh -c '
rm -rfv /0
rm -rfv /bsp
rm -rfv /hs_err*
rm -rfv /userland
rm -rfv /third-stage

rm -rfv /etc/*-
rm -rfv /etc/apt/apt.conf.d/99_norecommends
rm -rfv /etc/apt/apt.conf.d/apt_opts
rm -rfv /etc/console-setup/cached_*
rm -rfv /etc/resolv.conf
rm -rfv /etc/ssh/ssh_host_*

rm -rfv /opt/vc/src

rm -rfv /tmp/*

rm -rfv /var/cache/apt/*.bin
rm -rfv /var/cache/apt/archives/*
rm -rfv /var/cache/debconf/*-old
rm -rfv /var/cache/ldconfig/aux-cache
rm -rfv /var/lib/apt/lists/*
rm -rfv /var/lib/dpkg/*-old

type fc-cache > /dev/null 2>&1 && fc-cache -frs
history -c 2>/dev/null || true
'

  ## Clean - /run
  vrun find "${SCRATCHPAD_DIR}/run" -mindepth 1 -maxdepth 1 -print -exec rm -rf {} +

  ## Clean - Logs
  ## Non-fatal: chroot UID can collide with a protected host UID (postgres vs host's speech-dispatcher, both 106).
  ##   truncate(1) zeroes the file regardless, so only the exit code ends up non-zero.
  [ "${KEEP}" != "true" ] && \
    { vrun find "${SCRATCHPAD_DIR}"/var/log -depth -type f -print -exec truncate -s 0 {} + \
      || warn "Some /var/log files could not be truncated (likely a host/chroot UID collision on a system account) - non-fatal, continuing"; }

  ## Clean - qemu
  if is_cross_build; then
    vrun rm -vf "${SCRATCHPAD_DIR}/usr/bin/"qemu*
  fi

  ## Clean - Systemd
  rootfs_chroot systemctl mask \
    systemd-resolved.service \
    systemd-networkd.service \
    NetworkManager.service \
    systemd-tmpfiles-setup.service \
    systemd-tmpfiles-clean.service \
    systemd-tmpfiles-clean.timer \
    systemd-tmpfiles-setup-dev-early.service \
    systemd-tmpfiles-setup-dev.service \
    tmp.mount

  ## Unmount chroot before archiving
  cleanup_chroot "${SCRATCHPAD_DIR}"
  ## As we just unmounted, if we need to quit early, only need to-do permissions now
  trap 'cleanup_perms' EXIT   # Alt: trap - EXIT
}

## check_os - check the host
check_os() {
  if grep -q -e "^ID=debian" -e "^ID_LIKE=debian" /usr/lib/os-release; then
    # shellcheck disable=SC1091
    debug "OS: $( . /usr/lib/os-release && echo "${NAME}" "${VERSION}" )"
  elif [ -e /etc/debian_version ]; then
    debug "OS: $( cat /etc/debian_version )"
  else
    fail "Non Debian-based OS"
  fi

  [ -e "/usr/share/debootstrap/" ] \
    || fail "Can't find debootstrap"

  [ -e "/usr/share/debootstrap/scripts/${BRANCH}" ] \
    || fail "debootstrap has no script for: ${BRANCH}. Need to use a newer debootstrap"

  [ -e "/usr/share/keyrings/kali-archive-keyring.gpg" ] \
    || fail "Missing /usr/share/keyrings/kali-archive-keyring.gpg (See: ./README.md -> Build From The Host (Debian-based, non-Kali))"
}

## valid_hostname <name> - check name is letters/digits/hyphens, no leading/trailing hyphen
valid_hostname() {
  ## See hostname(7) and netcfg/netcfg-common.c from debian-installer
  local _name="${1}"

  [[ "${_name}" =~ ^[A-Za-z0-9-]+$ ]] \
    || return 1

  ## Alt: [[ "${_name}" =~ ^-|-$ ]]
  [[ "${_name}" == -* || "${_name}" == *- ]] \
    && return 1

  return 0
}

## cleanup_chroot <SCRATCHPAD_DIR> - umount chroot
cleanup_chroot() {
  local _r="${1}"
  [ -n "${_r}" ] || return 0

  ## Reverse order of being mounted
  for _m in dev/pts dev proc sys; do
    if mountpoint -q "${_r}/${_m}" 2>/dev/null; then
      umount -lv "${_r}/${_m}" 2>/dev/null || true
    fi
  done
}

## default_toolset - return the toolset to use when -T isn't given (depends on DESKTOP)
##   REF: https://www.kali.org/tools/kali-meta/
default_toolset() {
  [ "${DESKTOP}" = "none" ] \
    && echo "headless" \
    || echo "default";
}

## rootfs_chroot <cmd> [args] - run cmd inside ${SCRATCHPAD_DIR} via chroot (logs the command first)
rootfs_chroot() {
  echo "[$( date -u +'%H:%M:%S' )] (chroot) ${PROJECT}:~${PROMPT} $( b "${*}" )"

  DEBIAN_FRONTEND=noninteractive DEBCONF_NONINTERACTIVE_SEEN=true \
    LC_ALL=C LANGUAGE=C LANG=C \
    PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
    chroot "${SCRATCHPAD_DIR}" "${@}"
}

## debootstrap_log <exit-code> - if debootstrap returned non-zero, tail its log and exit with the same code
debootstrap_log() {
  if [ "${1}" != 0 ]; then
    warn "debootstrap: exit ${1}"
    [ -e "${SCRATCHPAD_DIR}"/debootstrap/debootstrap.log ] && \
      tail -v "${SCRATCHPAD_DIR}"/debootstrap/debootstrap.log
    exit "${1}"
  fi
}

## find_qemu_static <arch> - return path to qemu-<arch>(-static) for cross-architecture builds
find_qemu_static() {
  local _arch="${1}"

  ## Debian <= "Bookworm" 12
  if [ -e "/usr/bin/qemu-${_arch}-static" ]; then
    echo "/usr/bin/qemu-${_arch}-static"
  ## Debian >= "Trixie" 13
  elif [ -e "/usr/bin/qemu-${_arch}" ]; then
    echo "/usr/bin/qemu-${_arch}"
  else
    return 1
  fi
}

## updated_wsl_format - install the WSL v2.4.4+ files into the rootfs
updated_wsl_format() {
  ## Add wsl.conf which:
  ##   - Enable systemd
  vrun cp -v extra-files/etc/wsl.conf "${SCRATCHPAD_DIR}"/etc/wsl.conf
  vrun chown -v root:root             "${SCRATCHPAD_DIR}"/etc/wsl.conf
  vrun chmod -v 0644                  "${SCRATCHPAD_DIR}"/etc/wsl.conf

  ## Add wsl-distribution which:
  ##   - Set out of box experience command
  ##   - Default uid
  ##   - Default name
  vrun cp -v extra-files/etc/wsl-distribution.conf "${SCRATCHPAD_DIR}"/etc/wsl-distribution.conf
  vrun chown -v root:root                          "${SCRATCHPAD_DIR}"/etc/wsl-distribution.conf
  vrun chmod -v 0644                               "${SCRATCHPAD_DIR}"/etc/wsl-distribution.conf

  ## Add kali.ico for wsl-distribution to reference
  vrun mkdir -pv "${SCRATCHPAD_DIR}"/usr/lib/wsl/
  vrun cp -v extra-files/usr/lib/wsl/kali-wsl.ico "${SCRATCHPAD_DIR}"/usr/lib/wsl/kali-wsl.ico
  vrun chown -v root:root                         "${SCRATCHPAD_DIR}"/usr/lib/wsl/kali-wsl.ico
  vrun chmod -v 0644                              "${SCRATCHPAD_DIR}"/usr/lib/wsl/kali-wsl.ico

  ## Create out-of-box experience (OOBE) script that:
  ##   - Enable new user creation
  vrun cp -v extra-files/usr/lib/wsl/wsl-oobe "${SCRATCHPAD_DIR}"/usr/lib/wsl/wsl-oobe
  vrun chown -v root:root                     "${SCRATCHPAD_DIR}"/usr/lib/wsl/wsl-oobe
  vrun chmod -v 0755                          "${SCRATCHPAD_DIR}"/usr/lib/wsl/wsl-oobe
}

# - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -

#
## Parse & validate arguments
#

while [ "${#}" -gt 0 ]; do
  ## "Fix" any user-input
  case "${1}" in
    ## Boolean flags, behave as if the user just toggled them
    --help=*|--keep=*)
        set -- "${1%%=*}" "${@:2}" ;;
    ## Pre-normalize, drop "=".
    ##   E.g.: "--foo=bar" -> "--foo bar"
    --*=*)
        set -- "${1%%=*}" "${1#*=}" "${@:2}" ;;
  esac

  case "${1}" in
    -a|--arch)             require_arg "${1}" "${2:-}"; ARCH="${2}";                 shift 2 ;;
    -b|--branch)           require_arg "${1}" "${2:-}"; BRANCH="${2}";               shift 2 ;;
    -D|--desktop)          require_arg "${1}" "${2:-}"; DESKTOP="${2}";              shift 2 ;;
    -h|--help)             display_help ;;
    -H|--hostname)         require_arg "${1}" "${2:-}"; KALI_HOSTNAME="${2}";        shift 2 ;;
    -k|--keep)             KEEP=true;                                                shift ;;
    -m|--mirror)           require_arg "${1}" "${2:-}"; BUILD_MIRROR="${2}";         shift 2 ;;
    -o|--output)           require_arg "${1}" "${2:-}"; OUT_DIR="${2}";              shift 2 ;;
    -P|--packages)         require_arg "${1}" "${2:-}"; PACKAGES="${PACKAGES} ${2}"; shift 2 ;;
    -T|--toolset)          require_arg "${1}" "${2:-}"; TOOLSET="${2}";              shift 2 ;;
    -x|--version)          require_arg "${1}" "${2:-}"; VERSION="${2}";              shift 2 ;;
    *)                     fail "Unknown option: ${1}" ;;
  esac
done

## Normalize ARCH
case "${ARCH,,}" in
  x64|x86_64|x86-64|amd64)
    ARCH=amd64
    ;;
  arm64|aarch64)
    ARCH=arm64
    ;;
esac

## Normalize BRANCH
case ${BRANCH,,} in
  kali-last-release|kali-last-snapshot)
    BRANCH=kali-last-snapshot
    ;;
esac

## Normalize OUT_DIR
OUT_DIR="${OUT_DIR%/}"

## Normalize BUILD_MIRROR
BUILD_MIRROR="${BUILD_MIRROR%/}/"

## Normalize TOOLSET: strip "kali-linux-" prefix if present
TOOLSET="${TOOLSET#kali-linux-}"

## TOOLSET/VERSION depend on other vars, set them now
[ "${TOOLSET}" = "default" ] && TOOLSET="$( default_toolset )"
[ -n "${VERSION}" ] || VERSION="$( default_version )"

## Validate VERSION - it ends up in OUT_FILENAME, so a "/" would escape ${OUT_DIR}
[[ "${VERSION}" == *[[:space:]/]* ]] \
  && fail_invalid -x "${VERSION}" "must not contain spaces or '/'"

## Validate BUILD_MIRROR - it gets handed to apt/debootstrap, where a malformed URL fails late and opaquely
[[ "${BUILD_MIRROR}" =~ ^[A-Za-z][A-Za-z0-9+.-]*://[^[:space:]]+$ ]] \
  || fail_invalid -m "${BUILD_MIRROR}" "must be a URL with no spaces (e.g. http://host/path)"

## Normalize PACKAGES
mapfile -t _pkgs < <( tr ', ' '\n' <<< "${PACKAGES}" | LC_ALL=C sort -u | awk 'NF' )
PACKAGES="${_pkgs[*]}"
unset _pkgs

## Filename structure for final file
OUT_FILENAME="kali-linux-${VERSION}-${PROJECT,,}-${PLATFORM,,}-${ARCH,,}.wsl"    # Allowing ${VERSION,,} to be uppercase for weekly image builds

## Validate options against the supported lists
## Method #1
#echo "${SUPPORTED_ARCHITECTURES}" | grep -qw "${ARCH}"    \
#  || fail "Unsupported architecture: ${ARCH} (must be one of: ${SUPPORTED_ARCHITECTURES})"
## Method #2
#echo "${SUPPORTED_ARCHITECTURES}" | grep -qw "${ARCH}" \
#  || fail_invalid -a "${ARCH}" "must be one of: ${SUPPORTED_ARCHITECTURES}"
## Method #3
in_list "${ARCH}" "${SUPPORTED_ARCHITECTURES}" \
  || fail_invalid -a "${ARCH}"

in_list "${BRANCH}" "${SUPPORTED_BRANCHES}" \
  || fail_invalid -b "${BRANCH}"

in_list "${DESKTOP}" "${SUPPORTED_DESKTOPS}" \
  || fail_invalid -D "${DESKTOP}"

valid_hostname "${KALI_HOSTNAME}" \
  || fail_invalid -H "${KALI_HOSTNAME}" "must contain only letters, digits and hyphens"

in_list "${TOOLSET}" "${SUPPORTED_TOOLSETS}" \
  || fail_invalid -T "${TOOLSET}"

## Host OS checks
check_os

## Attempt to detect well-known http caching proxies on localhost
##   ...only if user didn't override --mirror or if http_proxy environment variable is set
##   - [ -v http_proxy ]                  - isn't always supported (bash >= 4.2, ~2011?)
##   - [ -z ${http_proxy:-} ]             - doesn't behave if "$ http_proxy= ./build.sh" (will try detect, rather than empty the value)
##   - [ $( env | grep '^http_proxy=' ) ] - looks messy
if [ "${BUILD_MIRROR%/}" = "${DEFAULT_BUILD_MIRROR%/}" ] && [ ! -v http_proxy ]; then
  ## Use a proxy to speed up, if available
  DETECTED_CACHING_PROXY="$( detect_apt_caching_proxy )"
  if [ -n "${DETECTED_CACHING_PROXY}" ]; then
    read -r _port _proxy <<< "${DETECTED_CACHING_PROXY}"
    debug "Detected apt caching proxy: $( b "${_proxy}" ) on port $( b "${_port}" )"
    ## TODO: Docker, "host.docker.internal" support
    export http_proxy="http://127.0.0.1:${_port}"
    unset _port _proxy
  fi
fi

## Need to be root
if [ "$( id -u )" -ne 0 ]; then
  PROMPT="$"
  warn "This script requires certain privileges"
  warn "Please consider running it using the root user"
  echo ""
fi

# - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -

#
## Overview
#

_cross_build=""
is_cross_build && _cross_build=", so $( b "cross-building ${ARCH} ${PLATFORM}" )"

_env=$( detect_container )
if [ -n "${_env}" ]; then
  _env="container ($( b "${_env}" ))"
elif command -v systemd-detect-virt >/dev/null 2>&1; then
  _virt=$( systemd-detect-virt 2>/dev/null || true )   # prints "none" and exits 1 when not virtualised
  [ "${_virt}" = "none" ] && _virt="bare metal"
  _env="host ($( b "${_virt}" ))"
else
  _env="host"
fi

{
point "Building a Kali Linux $( b "${PROJECT} ${PLATFORM}" ) for $( b "${ARCH}" ) architecture"
echo "# System:"
point "Build environment is $( b "${_env}" )"
point "Host architecture is $( b "${HOST_ARCH}" )${_cross_build}"

echo "# Build:"
point "Branch              : $( b "${BRANCH}" )"
point "Build mirror        : $( b "${BUILD_MIRROR}" )"
point "Keep temporary files: $( b "${KEEP}" )"
point "Output              : $( b "${OUT_DIR}/${OUT_FILENAME}" )"
point "Version             : $( b "${VERSION}" )"

echo "# ${PROJECT}:"
point "Additional packages :${PACKAGES:+ $( b "${PACKAGES}" )}"
point "Desktop environment : $( b "${DESKTOP}" )"
point "Hostname            : $( b "${KALI_HOSTNAME}" )"
point "Toolset             : $( b "${TOOLSET}" )"

echo "# Proxy configuration:"
if [ -n "${DETECTED_CACHING_PROXY}" ]; then
  read -r _port _proxy <<< "${DETECTED_CACHING_PROXY}"
  point "Detected caching proxy $( b "${_proxy}" ) on port $( b "${_port}" )"
elif [ -n "${http_proxy:-}" ]; then
  point "Using proxy via environment variable: $( b "http_proxy=${http_proxy}" )"
elif [ "${DEFAULT_BUILD_MIRROR%/}" != "${BUILD_MIRROR%/}" ]; then
  point "$( b "Skipping detecting" ) apt caching proxy (custom build-mirror)"
else
  point "$( b "No apt caching proxy" ) detected"
fi
} | kali_message "Kali ${PROJECT} ${PLATFORM}"
unset _cross_build _env _virt _port _proxy

# - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -

#
## Build
#

## Prepare output directory
vrun mkdir -pv "${OUT_DIR}/"

## Capture all output, stdout & stderror, from here on out into a file
exec &> >( tee -a "${OUT_DIR}/${OUT_FILENAME}.log" )

## Do magic
create_image

## Compress
##   Skipping: $ tar -v [...]   ...too noisy
##   Skipping: $ tar -C "${SCRATCHPAD_DIR}"/ / --exclude=./ ...Due './' being added (e.g. $ tar -tvfj output/*tar.gz | sort -k 9 | head)
##   Without --numeric-owner it tar stores this host's account names, which would remap on extract
#pushd "${OUT_DIR}/"; [...]; popd   # Not doing `vrun pushd`, due to vrun()'s `&` running in the background, so it would be in a throwaway subshell (aka noop)
( cd "${SCRATCHPAD_DIR}/" \
  && vrun tar --ignore-failed-read --xattrs --numeric-owner -czf "${OUT_DIR}/${OUT_FILENAME}" ./ )

if [ "${KEEP}" != "true" ]; then
  ## Contents first as it may be bind-mount, thus the directory is busy
  vrun find "${SCRATCHPAD_DIR}/" -mindepth 1 -delete    # Skipping: $ find [...] -print   ...too noisy
  rmdir -v "${SCRATCHPAD_DIR}/" 2>/dev/null || true     # Noop when mounted
fi

## Checksum
( cd "${OUT_DIR}" \
  && find . -maxdepth 1 -type f -name "${OUT_FILENAME}*" ! -name '*.log' ! -name '*.sha512sum' -print0 \
    | while IFS= read -r -d '' _f; do
        _f="${_f#./}"
        vrun sha512sum "${_f}" | tee "${_f}.sha512sum"
      done )
  #&& vrun sha512sum "${OUT_FILENAME}" | tee "${OUT_FILENAME}.sha512sum" )

# - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -

#
## Finish
#

cat << EOF
..............
            ..,;:ccc,.
          ......''';lxO.
.....''''..........,:ld;
           .';;;:::;,,.x,
      ..'''.            0Xxoc:,.  ...
  ....                ,ONkc;,;cokOdc',.
 .                   OMo           ':$( b dd )o.
                    dMc               :OO;
                    0M.                 .:o.
                    ;Wd
                     ;XO,
                       ,d0Odlc;,..
                           ..',;:cdOOd::,.
                                    .:d;.':;.
                                       'd,  .'
                                         ;l   ..
                                          .o
                                            c
                                            .'
                                             .
Successful build! The following build artifacts were produced:
EOF
## Alt: stat  "${OUT_DIR}/${OUT_FILENAME}*"
##      ls -h "${OUT_DIR}/${OUT_FILENAME}"* | sed "s_^${PWD}/__; s_^_* _"
find "${OUT_DIR}/" -maxdepth 1 -type f -name "${OUT_FILENAME}*" \
  | while IFS= read -r _f; do echo "* ${_f#"${PWD}/"}"; done \
  | sort
