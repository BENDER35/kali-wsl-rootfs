#!/usr/bin/env bash
#
# $ ./$0
# $ ./$0 [...] --force
# $ CONTAINER=docker ./$0
#

# - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -

#
## Environment
#

set -euEo pipefail
trap 'cleanup' INT TERM

cd "$( dirname "$( readlink -f "${BASH_SOURCE[0]}" )" )"

# - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -

#
## Variables
#

CONTAINER="${CONTAINER:-}"
FORCE=0
IMAGE="${IMAGE:-kali-build/kali-wsl-rootfs}"
OPTS=()
SUDO=()

# - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -

#
## Functions
#

## Output bold only if both stdout/stderr are opened on a terminal
if [ -t 1 ] && [ -t 2 ]; then
  b() { tput bold; echo -n "${*}"; tput sgr0; }
else
  b() { echo -n "${*}"; }
fi

point() { echo " * ${*}"; }
warn()  { echo "WARNING: ${*}" 1>&2; }
fail()  { echo "ERROR: ${*}"   1>&2; exit 1; }

vexec() { b "$ ${*}"; echo; exec "${@}"; }   # Last program in this script should use exec
vrun()  { b "$ ${*}"; echo;      "${@}" <&0 & child_pid=${!}; wait "${child_pid}"; }   # Backgrounded + waited on (rather than a plain foreground call) so cleanup() can kill it if we're interrupted

## Kill vrun()
cleanup() { [ -n "${child_pid:-}" ] && kill -TERM "${child_pid}" 2>/dev/null; return 0; }

build_container() {
  local _cache_args=()
  [ "${FORCE}" -eq 1 ] && _cache_args=(--no-cache)

  if [ "${FORCE}" -eq 1 ] || ! "${SUDO[@]}" "${CONTAINER}" inspect --type image "${IMAGE}" >/dev/null 2>&1; then
    vrun "${SUDO[@]}" "${CONTAINER}" build --network host "${_cache_args[@]}" --tag "${IMAGE}" .
    echo
  fi
}

## TODO: Docker rootless is untested: https://docs.docker.com/engine/security/rootless/
rootless_sudo() {
  ## debootstrap needs root permissions. Otherwise:
  ##   > $ debootstrap
  ##   > [...]
  ##   > E: debootstrap can only run as root
  ##
  ## Podman rootless vs rootful & privileged vs non
  ##   $ podman run debian:stable-slim ls -l /proc/kcore
  ##   crw-rw-rw- 1 nobody nogroup 1, 3 Jul 31 04:12 /proc/kcore
  ##   $ sudo !!
  ##   crw-rw-rw- 1 root root 1, 3 Jul 31 04:12 /proc/kcore
  ##   $ podman run --privileged debian:stable-slim ls -l /proc/kcore
  ##   -r-------- 1 nobody nogroup 140737471590400 Jul 31 08:55 /proc/kcore
  ##   $ sudo !!
  ##   -r-------- 1 root root 140737471590400 Jul 31 08:55 /proc/kcore
  if [ "${CONTAINER}" == "podman" ] && [ "$( id -u )" -ne 0 ]; then
    ## Method #1
    #uid_map=$( "${CONTAINER}" unshare cat /proc/self/uid_map 2>&1 ) || true
    #if ! echo "${uid_map}" | grep -wq '0 .* 0'; then
    #  warn "${CONTAINER} is not rootful ...or unshare failed"
    #  warn "  ${CONTAINER} uid_map / error output: ${uid_map}"
    ## Method #2
    local _rootless=
    _rootless=$( "${CONTAINER}" info --format '{{.Host.Security.Rootless}}' 2>/dev/null ) || true
    if [ "${_rootless}" != "false" ]; then
      warn "${CONTAINER} is rootless (or '${CONTAINER} info' failed)"
      warn "  ${CONTAINER} info Host.Security.Rootless: '${_rootless}'"

      ## Two options:
      ## - Linux: Use superuser permissions "somehow" (e.g. sudo)
      ## - macOS/Linux(/Windows?): In user namespace, Podman can spin up a VM, and inside of that, become root

      ## Linux: Try sudo first
      if [ "$( uname -s )" = "Linux" ]; then
        if ! command -v sudo >/dev/null 2>&1; then
          warn "'sudo' is not installed. Install sudo, re-run as root"
        # > [USER] is not in the sudoers file.  This incident will be reported.                         (sudo <= v1.9.9  / Debian <= "Bullseye" 11 / Kali <= 2022.1 / Ubuntu <= "Jammy" 22.04)
        # > [USER] is not in the sudoers file.  This incident has been reported to the administrator.   (sudo >= v1.9.10 / Debian >= "Bookworm" 12 / Kali >= 2022.2 / Ubuntu >= "Kinetic" 22.10)
        # > Sorry, user [USER] may not run sudo on [HOSTNAME].
        elif { _sudo_out=$( sudo -n true 2>&1 ) || true; } && grep -qiE 'sudoers|may not run' <<< "${_sudo_out}"; then
          warn "'$( id -un )' is not allowed to run sudo. Add to sudoers & re-run"
        else
          point "Trying sudo"
          if sudo -n true; then
            SUDO=(sudo)
          else
            warn "Could not validate sudo credentials"
          fi
        fi
      fi

      if [ "${#SUDO[@]}" -eq 0 ]; then
        warn "Falling back to ${CONTAINER} machine"
        local _ml_out=
        _ml_out=$( "${CONTAINER}" machine list --format '{{.Name}}' 2>/dev/null ) || true
        if [ -z "${_ml_out}" ]; then
          fail "No ${CONTAINER} machine exists/initialised ('${CONTAINER} machine list' is empty). Run: '${CONTAINER} machine init && ${CONTAINER} machine start' - then re-run this script"
        fi

        ## This needs Podman v4.1+ (Debian "Bookworm" 12 / Kali 2023.1 / Ubuntu "Lunar" 23.04):
        ##   - Debian "Bullseye" 11: v3.0.1
        ##   - Debian "Bookworm" 12: v4.3.1
        ##   - Debian "Trixie" 13  : v5.4.2
        ##   - Kali 2022.4: v3.4.7
        ##   - Kali 2023.1: v4.3.1
        ##   - Kali 2024.2: v4.9.4
        ##   - Kali 2024.3: v5.0.3
        ##   - Ubuntu "Kinetic" 22.10 : v3.4.4
        ##   - Ubuntu "Lunar" 23.04   : v4.3.1
        ##   - Ubuntu "Plucky" 25.04  : v5.4.1
        ##   ...Even then QEMU as well on the host
        local _ms_rc=0
        local _ms_out=
        _ms_out=$( "${CONTAINER}" machine set --rootful=true 2>&1 ) || _ms_rc=$?
        if [ "${_ms_rc}" -ne 0 ]; then
          fail "'${CONTAINER} machine set --rootful=true' failed (exit ${_ms_rc}): ${_ms_out}"
        fi

        ## Re-probe to see if the change actually took effect, as it might not until: ${CONTAINER} machine stop/start
        _rootless=$( "${CONTAINER}" info --format '{{.Host.Security.Rootless}}' 2>/dev/null ) || true
        if [ "${_rootless}" = "false" ]; then
          warn "Reconfigured ${CONTAINER} to rootful via '${CONTAINER} machine set --rootful=true' (and it took effect immediately!)"
        else
          warn "'${CONTAINER} machine set --rootful=true' was accepted... but change not yet active!"
          fail "Run: '${CONTAINER} machine stop && ${CONTAINER} machine start' - then re-run this script"
        fi
      fi
    fi
  fi
}

# - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -

#
## Parse & validate arguments
#

_passthrough=()
while [ $# -gt 0 ]; do
  case "${1}" in
    --force)  FORCE=1;                shift ;;
    ## Consumed, not forwarded - the --volume below needs OUT_DIR, and it must be absolute
    -o|--output)
              OUT_DIR="$( realpath -m -- "${2:-}" )"; shift 2 ;;
    --output=*)
              OUT_DIR="$( realpath -m -- "${1#*=}" )"; shift ;;
    *)        _passthrough+=("${1}"); shift ;;
  esac
done
set -- "${_passthrough[@]}"
unset _passthrough

if command -v podman >/dev/null 2>&1 && \
  { [ -z "${CONTAINER}" ] || [ "${CONTAINER}" == "podman" ]; }; then
  CONTAINER=podman

  ## We don't want stdout in the journal
  OPTS+=( --log-driver none )
elif command -v docker >/dev/null 2>&1 && \
  { [ -z "${CONTAINER}" ] || [ "${CONTAINER}" == "docker" ]; }; then
  CONTAINER=docker
else
  if [ -z "${CONTAINER}" ]; then
    fail "No container engine detected, aborting"
  elif [ "${CONTAINER}" = "podman" ] || [ "${CONTAINER}" = "docker" ]; then
    fail "Requested container engine is not installed: ${CONTAINER}"
  else
    fail "Unknown CONTAINER value: ${CONTAINER}"
  fi
fi

## Permissions & security
OPTS+=(
  ## The list of "--cap-add=[...]" came from `bpftrace` observing cap_capable() during various `./build.sh` runs, all using a --privileged container, with various arguments/options/flags where possible:
  ##   Including kali-linux-default metapackage, custom mirror, custom scratchpad/tmp/output dirs and cross building
  ##   $ sudo bpftrace -e 'kprobe:cap_capable { @[comm, arg2] = count(); }' > /tmp/out.txt
  ## Builds then repeated non-privileged container, starting without any capabilities, adding them in when an issue arises (and documenting why)
  ## The final check was to compare artifacts produced from the "baseline" bare metal build (./build.sh) at the start, with a container (./build-in-container.sh)
  ##   NOTE: but `tar -t` cannot show capabilities - not even with --xattrs, the listing comes back byte-identical
  ##   $ tar -tvzf output/kali-linux-*.wsl
  ## Plus, need to extract and read them back:
  ##   $ mkdir /tmp/x && sudo tar --xattrs --xattrs-include='*' -xf kali-linux-*.wsl -C /tmp/x
  ##   $ sudo find /tmp/x -printf '%p %M %U:%G %s\n' | sort
  ##   $ sudo getcap -r /tmp/x
  ##   > /tmp/x/usr/bin/fping cap_net_raw=ep
  ##   > /tmp/x/usr/lib/nmap/nmap cap_net_bind_service,cap_net_admin,cap_net_raw=eip
  ## Items checked for:
  ##   - Size (compression noise excluded)
  ##   - File count
  ##   - Permissions
  ##   - Owner/group
  ##   - Path
  ##   - Content
  ##   - Capabilities and device nodes
  ## Output that differs between two identical builds is filtered first:
  ##   /etc/ssh/ssh_host_*_key
  ##   /etc/ssl/private/ssl-cert-snakeoil.key
  ##   /var/lib/inetsim/certs/default_key.pem
  ##   /var/lib/texmf/web2c/pdftex/latex.fmt
  ##   /var/lib/texmf/web2c/pdftex/pdflatex.fmt
  ##   /var/lib/texmf/web2c/luahbtex/luahbtex.fmt
  ##   /var/log/apt/term.log
  --cap-drop=ALL

  --cap-add=CHOWN                      # > tar: ./usr/sbin/unix_chkpwd: Cannot change ownership to uid 0, gid 42: Operation not permitted

  --cap-add=DAC_OVERRIDE               # > mkdir: cannot create directory '/build/output/': Permission denied

  --cap-add=FOWNER                     # > fchmod() of /var/lib/systemd/network failed: Operation not permitted

  --cap-add=FSETID                     # Builds, but sgid bits stripped:
                                       #   crontab/ssh-agent/unix_chkpwd/chage/expiry/plocate

  --cap-add=MKNOD                      # Builds, but missing device nodes:
                                       #   /dev/{null,zero,full,random,urandom,tty,console,ptmx}

  --cap-add=SETFCAP                    # > unable to set CAP_SETFCAP effective capability: Operation not permitted
                                       # Builds, but file capabilities are silently dropped, one falls back to setuid:
                                       #   /usr/bin/fping
                                       #   /usr/lib/nmap/nmap has no fallback, so it just loses its capability

  --cap-add=SETGID                     # > E: setgroups 65534 failed - setgroups (1: Operation not permitted)

  --cap-add=SETUID                     # > E: seteuid 42 failed - seteuid (1: Operation not permitted)

  --cap-add=SYS_ADMIN                  # > /proc/ is not mounted, but required for successful operation of systemd-tmpfiles. Please mount /proc/. Alternatively, consider using the --root= or --image= switches.

  --cap-add=SYS_CHROOT                 # > chroot: cannot change root directory to '/tmp/tmp.7xjMVdjueo': Operation not permitted

  --security-opt apparmor=unconfined   # > /proc/ is not mounted, but required for successful operation of systemd-tmpfiles. Please mount /proc/. Alternatively, consider using the --root= or --image= switches.
)

## Core values
OPTS+=(
  --rm

  --network host   # Needed to reach detect_apt_caching_proxy()'s proxy, or a LAN --mirror   # podman will not build without it, docker builds but the artifact differs

  --volume "${PWD}:/build"   # Will not build without it: --workdir /build is empty and the entrypoint is not found   # Alt: ${PWD}:/srv or ${PWD}:/recipes   # Alt: --mount type=bind,source=${PWD},destination=/recipes
  --workdir /build

  ## This is for ./build.sh, so it can hand ${OUT_DIR} back to the invoking user (matters more if ran with sudo)
  --env "HOST_UID=${SUDO_UID:-$( id -u )}"
  --env "HOST_GID=${SUDO_GID:-$( id -g )}"
)

## If stdin is an option, use tty
if [ -t 0 ]; then
  OPTS+=(
    --interactive
    --tty
  )
fi

## Output artifacts location
if [ -n "${OUT_DIR:-}" ]; then
  mkdir -pv "${OUT_DIR}"
  OPTS+=(
    --volume "${OUT_DIR}:${OUT_DIR}"   # Builds without it, but the artifact never reaches the host
    --env "OUT_DIR=${OUT_DIR}"
  )
fi

## Scratchpad for temp working artifacts - due to `mktemp -d`
if [ -n "${SCRATCHPAD_DIR:-}" ]; then
  mkdir -pv "${SCRATCHPAD_DIR}"
  OPTS+=(
    #!!!TODO!!! never measured on podman+docker
    --volume "${SCRATCHPAD_DIR}:${SCRATCHPAD_DIR}"
    --env "SCRATCHPAD_DIR=${SCRATCHPAD_DIR}"
  )
fi

if [ -n "${DEBUG:-}" ]; then
  OPTS+=(
    --env "DEBUG=${DEBUG}"
  )
fi

# - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -

#
## Build
#

rootless_sudo

build_container

vexec "${SUDO[@]}" "${CONTAINER}" run "${OPTS[@]}" "${IMAGE}" /build/build.sh "${@}"
