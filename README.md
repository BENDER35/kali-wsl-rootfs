# Mirror Status
- GitHub: https://github.com/BENDER35/kali-wsl-rootfs
- GitLab: https://gitlab.com/BENDER_5000/kali-wsl-rootfs

This project is mirrored between GitHub and GitLab for backup and accessibility.


_Kali Linux Windows Subsystem for Linux (WSL) rootfs tarball builder, via `debootstrap`._

These are the same [build-scripts](https://gitlab.com/kalilinux/build-scripts) that the [Kali team](https://www.kali.org/) uses to generate the official Kali Linux WSL rootfs (`*.wsl`/`*.tar.gz`), found on [kali.org/get-kali/](https://www.kali.org/get-kali/), as well as the [Kali Linux Windows App](https://www.microsoft.com/store/apps/9PKR34TNCV07) (`*.appx`).

This is the first "part" of the WSL, which creates the rootfs as a `*.wsl` file (a renamed gzipped tarball with metadata included, so `wsl --import` still accepts the legacy format, `*.tar.gz`). Microsoft added this distribution and installation method in [November 2024](https://devblogs.microsoft.com/commandline/whats-new-in-the-windows-subsystem-for-linux-in-november-2024/) ([WSL v2.4.4](https://github.com/microsoft/WSL/releases/tag/2.4.4)+), so on an up-to-date Windows you can install it by double-clicking the `*.wsl` output file.
Otherwise, you will need the second part, to create the application (aka launcher), `*.appx`, which is [Kali-WSL-app](https://gitlab.com/kalilinux/build-scripts/kali-wsl-app) (this is what is on the Microsoft store).
For information on building for this updated distribution method, `*.wsl`, please see Microsoft's [Build Custom Distro](https://learn.microsoft.com/en-gb/windows/wsl/build-custom-distro).
<!-- Kali being added to the "new" distribution method - https://web.archive.org/web/20250128210332/https://github.com/microsoft/WSL/pull/12472. -->

For more information, please see: [kali.org/docs/wsl/](https://www.kali.org/docs/wsl/).

_Build [your Kali](https://www.kali.org/docs/introduction/kali-linux-image-overview/), today!_

## Prerequisites

_We recommend building on a Linux-based host, which matches the desired architecture._

There are various ways to get ready to use kali-wsl-rootfs build-script. You can either:

- `build.sh` - [Build straight from your machine](#build-from-the-host-kali)
- `build-in-container.sh` - [Build from within a container](#build-from-within-a-container) _(such as Docker or Podman)_ <!-- Should be able to use other alts, but they are untested -->

For `build.sh` to work, it **will require super user access** (e.g. sudo or a rootful container). However, KVM isn't required.

- - -

First install git, and make sure that the repository is cloned locally:

```console
$ sudo apt-get install --no-install-recommends \
    git ca-certificates
$ git clone https://gitlab.com/kalilinux/build-scripts/kali-wsl-rootfs.git
$ cd ./kali-wsl-rootfs/
```

### Build From The Host (Kali)

To build directly on your host, with `build.sh`, install the build dependencies:

```console
$ sudo apt-get install --no-install-recommends \
    debootstrap \
    qemu-user-binfmt
```
<!-- This should match what is in: [Dockerfile](./Dockerfile) & [kali.org/docs/wsl/](https://www.kali.org/docs/wsl/) -->

_NOTE: Depending on the age of the OS version, you may need to use `qemu-user-static` (legacy) rather than `qemu-user-binfmt` (modern/current/up-to-date)._

_NOTE: `qemu-user-static`/`qemu-user-binfmt` is only required if you are building cross-architecture (e.g. amd64 host, building an arm64 image)._

<!--
- qemu-user-binfmt = Debian >= "Trixie" 13 -- QEMU v10.0.3 - 1:10.0.3+ds-4, ~2025-08: https://tracker.debian.org/news/1659751/qemu-11003ds-4-migrated-to-testing/
                   = Kali >= 2025.3        -- ~2025-08-27
                   = Ubuntu "Questing Quokka" 25.10
- qemu-user-static = Debian <= "Bookworm" 12 / Kali <= 2025.2 / Ubuntu "Plucky Puffin" 25.04
-->

- - -

Now you can use `./build.sh`, which will build a Kali WSL rootfs straight on your machine.

### Build From The Host (Debian-based, non-Kali)

If you are NOT using Kali as the base OS, you will need to install Kali's `kali-archive-keyring` in order for `debootstrap` to fetch Kali's packages.

```console
$ sudo apt-get install --no-install-recommends \
    wget ca-certificates
$ wget https://http.kali.org/pool/main/k/kali-archive-keyring/kali-archive-keyring_20YY.X_all.deb
$ sudo apt-get install ./kali-archive-keyring_*_all.deb
```
<!-- Alt: $ dpkg -i ./kali-archive-keyring_20YY.X_all.deb -->

_NOTE: Replace `20YY.X` with the values shown [here, in `kali-archive-keyring`](https://http.kali.org/pool/main/k/kali-archive-keyring/)._

- - -

Now you can follow [Build From The Host (Kali)](#build-from-the-host-kali) to install build dependencies.

### Build From Within A Container

_We will skip over setting up any container software._

If you prefer to build from within a container, you will need to install and configure either `docker` or `podman` on your machine.

- `docker` requires the user to be added to the Docker group, or using the root account (e.g. `$ sudo ./build-in-container.sh`).
- `podman` has been tested with rootful (e.g. `$ sudo ./build-in-container.sh`). If run rootless, `build-in-container.sh` will attempt to elevate itself via `sudo`, or fall back to reconfiguring the `podman machine` as rootful, see [Known Limitations](#known-limitations). <!-- `debootstrap` needs "real" root -->

- - -

`build-in-container.sh` is a wrapper on top of `build.sh`. It detects which OCI-compliant container engine to use, takes care of creating the [container image](./Dockerfile) if missing, and then it starts the container to perform the build from within.

You have three ways to provide the container image:

```console
$ # Option #1 - Automated build (recommended)
$ ./build-in-container.sh
$ ./build-in-container.sh --force   # If you need to rebuild the image from scratch
$
$
$
$ # Option #2 - Manual build
$ docker build -t kali-build/kali-wsl-rootfs .
$ # ...OR...
$ podman build -t kali-build/kali-wsl-rootfs .
$
$
$
$ # Option #3 - Use the pre-generated
$ docker pull registry.gitlab.com/kalilinux/build-scripts/kali-wsl-rootfs:latest
$ docker tag registry.gitlab.com/kalilinux/build-scripts/kali-wsl-rootfs:latest kali-build/kali-wsl-rootfs
$ # ...OR...
$ podman pull registry.gitlab.com/kalilinux/build-scripts/kali-wsl-rootfs:latest
$ podman tag registry.gitlab.com/kalilinux/build-scripts/kali-wsl-rootfs:latest kali-build/kali-wsl-rootfs
$
$ # ...then point the build at it:
$ ./build-in-container.sh                                                                            # Locally built (automated or manual)
$ IMAGE=registry.gitlab.com/kalilinux/build-scripts/kali-wsl-rootfs:latest ./build-in-container.sh   # Pre-generated
```

- - -

If you have both `docker` and `podman` installed, `build-in-container.sh` will default to using `podman`. To change this, prefix `CONTAINER=docker` before `./build-in-container.sh`:

```console
$ CONTAINER=docker ./build-in-container.sh [...]
```

- - -

Now you can use `./build-in-container.sh` (rather than `./build.sh`), to build a tarball.

## Help

```console
$ ./build.sh --help
Usage: build.sh [OPTIONS]

Build a Kali Linux WSL rootfs.

Build options:
  -a, --arch ARCH              Build a rootfs for this architecture (default: amd64)
                               Supported: amd64 arm64
  -b, --branch BRANCH          Kali branch used to build the rootfs (default: kali-rolling)
                               Supported: kali-rolling kali-dev kali-last-snapshot
  -k, --keep                   Keep intermediary build artifacts
  -m, --mirror URL             Mirror used to build the rootfs (default: http://http.kali.org/kali)
  -o, --output DIR             Output directory (default: /home/kali/kali-wsl-rootfs/output)
  -x, --version VERSION        What to name the rootfs release as (default: rolling)
  -h, --help                   Show this help and exit

WSL options:
  -D, --desktop DESKTOP        Desktop environment installed in the rootfs (default: none)
                               Supported: xfce e17 gnome i3 kde lxde mate none
  -H, --hostname HOSTNAME      Set system host name (default: kali)
  -P, --packages PKGS          Install extra packages (comma/space separated list)
  -T, --toolset TOOLSET        The selection of tools to include in the rootfs (default: none)
                               Supported: default everything headless large none

Apt caching proxy:
  Auto-detected: localhost:3142 (apt-cacher-ng), localhost:8000 (squid-deb-proxy).
  If detected and http_proxy is not set, http_proxy is exported automatically.

Supported environment variables:
  http_proxy  HTTP proxy URL, see README.md for details
  DEBUG       Print extra debug output
  Any --flag value can be pre-set via its env var (e.g. ARCH, BUILD_MIRROR, OUT_DIR)

Examples:
  build.sh
  build.sh --branch kali-rolling --arch arm64
  build.sh -b kali-dev -a amd64 -T headless -D xfce
```

_NOTE: Three flags do not share their variable's name: `--mirror` is `BUILD_MIRROR`, `--hostname` is `KALI_HOSTNAME` (bash already sets `HOSTNAME`) and `--output` is `OUT_DIR`. Every other flag is its own name, upper-cased (e.g. `--branch` is `BRANCH`)._

<!-- _NOTE: Setting a "--flag" value as an environment variable only really works on the host (e.g. `./build.sh`). `build-in-container.sh` passes `OUT_DIR` and `SCRATCHPAD_DIR` through, plus its own `HOST_UID`/`HOST_GID`; every other variable you set is dropped._ -->

For more information and/or examples, please see:

- [kali.org/docs/wsl/](https://www.kali.org/docs/wsl/)
- [Kali-WSL-app](https://gitlab.com/kalilinux/build-scripts/kali-wsl-app)

## Build + Custom Values

Use either `build.sh` or `build-in-container.sh`, at your preference.
From this point we will use `build.sh` for brevity.

The default options will build a [Kali rolling](https://www.kali.org/docs/general-use/kali-branches/) rootfs tarball, with no [desktop environment](https://www.kali.org/docs/general-use/switching-desktop-environments/) (headless), and also skipping the normal [default toolset](https://www.kali.org/docs/general-use/metapackages/), for AMD64 architecture:

```console
$ sudo ./build.sh
┏━━(Kali WSL rootfs)
┃  * Building a Kali Linux WSL rootfs for amd64 architecture
┃ # System:
┃  * Build environment is host (bare metal)
┃  * Host architecture is amd64
┃ # Build:
┃  * Branch              : kali-rolling
┃  * Build mirror        : http://http.kali.org/kali/
┃  * Keep temporary files: false
┃  * Output              : /home/kali/kali-wsl-rootfs/output/kali-linux-rolling-wsl-rootfs-amd64.wsl
┃  * Version             : rolling
┃ # WSL:
┃  * Additional packages :
┃  * Desktop environment : none
┃  * Hostname            : kali
┃  * Toolset             : none
┃ # Proxy configuration:
┃  * No apt caching proxy detected
┗━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
[...]
```

- - -

Now, we are going to build it from the [last stable release (last snapshot)](https://www.kali.org/docs/general-use/kali-branches/) of Kali (`-b`/`--branch`), and using GNOME as the desktop environment (`-D`/`--desktop`), for ARM64 architecture (`-a`/`--arch`):

```console
$ sudo ./build.sh -b kali-last-snapshot -D gnome -a arm64
```

_NOTE: After building, connect via an RDP client (`localhost:3390`)_

- - -

Out of the box, the "standard" Kali Linux tools/packages you find on other platforms are not included.
If you wish to build this, you can install a toolset with `-T`/`--toolset`.
`-T default` gives you `kali-linux-headless` on its own (aka headless), or `kali-linux-default` if you also pass a desktop:

```console
$ sudo ./build.sh -T default
$ sudo ./build.sh -T default -D xfce
```

_NOTE: You can drop `kali-linux-` from the metapackage name._

- - -

You can install additional packages with the `-P`/`--packages` option.
Either use the option several times (e.g. `-P pkg1 -P pkg2 ...`), or give a comma/space separated value (e.g. `-P "pkg1,pkg2, pkg3 pkg4"`), or a mix of both:

```console
$ sudo ./build.sh -P metasploit-framework,nmap
```

- - -

If you wish to debug a failed run, it might be handy to keep the intermediary build artifacts around afterwards (`-k`/`--keep`), as well as to pull from a specific [Kali mirror](https://www.kali.org/docs/community/kali-linux-mirrors/) using `-m`/`--mirror`, with as much output as possible (`DEBUG=1`):

```console
$ sudo DEBUG=1 ./build.sh --keep --mirror http://kali.download/kali
```

## Caching Proxy Configuration

When building OS images, it is useful to have a caching mechanism in place, to avoid downloading all the packages from the Internet, again and again.
To this effect, the build script attempts to detect known caching proxies that would be running on the local host. It first refers to the local APT configuration `Acquire::http::Proxy`. If not set, it then tries to detect `apt-cacher-ng` and `squid-deb-proxy` by checking if a service is listening on their default port. This mechanism doesn't work for `approx` (a well-known APT caching proxy), as it's auto-started on demand.

_NOTE: This detection only runs when using the default mirror. If you pass your own `-m/--mirror` value, detection is skipped._

To override this detection, you can export the environment variable `http_proxy` yourself.
For example, if you want to use a proxy that is running on your machine on the port `9876`, use: `export http_proxy=http://127.0.0.1:9876`.
If you want to make sure that no proxy is used, use: `$ http_proxy= ./build.sh`.

Alternatively, you can set up a [local Kali mirror](https://www.kali.org/docs/community/setting-up-a-kali-linux-mirror/).

## Deploy WSL RootFS

If you are using an up-to-date Windows (WSL v2.4.4+, released November 2024), you can either double-click the `*.wsl` output file or install via PowerShell:

```console
PS> wsl --install --from-file output\kali-linux-rolling-wsl-rootfs-amd64.wsl
```

- - -

Otherwise, for older WSL versions, you will need to [build an application launcher](https://gitlab.com/kalilinux/build-scripts/kali-wsl-app) too, or import the rootfs:

```console
PS> wsl --import kali C:\WSL\kali output\kali-linux-rolling-wsl-rootfs-amd64.wsl
PS> wsl -d kali
```

## Structure

- `./build.sh` - the main entrypoint _(calls `debootstrap`, packages it as a `.wsl` tarball)_
- `./build-in-container.sh` - wraps `./build.sh` inside the build-helper container environment _(using [`./Dockerfile`](./Dockerfile))_
- `./Dockerfile` - the build-helper container
- `./extra-files/` - files overlaid directly onto the built image's filesystem, including the WSL-specific `wsl.conf`/`wsl-distribution.conf`

## CI Overview

The [`./.gitlab-ci.yml`](./.gitlab-ci.yml) pipeline:

- **`lint`** - `shellcheck`/`yamllint`/`hadolint` against the scripts and Dockerfile
- **`build_push_container`** - builds the build-helper container ([`./Dockerfile`](./Dockerfile)) and [publishes it](https://gitlab.com/kalilinux/build-scripts/kali-wsl-rootfs/container_registry)

## Known Limitations

There are a few known limitations of using this build-script:

- [Docker rootless](https://docs.docker.com/engine/security/rootless/) is untested
- `podman` rootless requires `sudo` (or a rootful `podman machine`), see [Build From Within A Container](#build-from-within-a-container)

_If you find something, [let us know](https://gitlab.com/kalilinux/build-scripts/kali-wsl-rootfs/-/work_items)!_


## Uso en Windows

- **WSL2 (recomendado):** `wsl --install`, después abre Ubuntu y ejecuta los scripts `.sh` como en Linux.
- **PowerShell nativo:** los scripts de espejo tienen versión `.ps1` en `scripts/`:

```powershell
$env:GITLAB_TOKEN = "tu-token-de-gitlab"
.\scripts\mirror-to-gitlab.ps1
$env:GH_TOKEN = "tu-token-de-github"
.\scripts\mirror-to-github.ps1
```

- Si el script principal solo existe en Bash, ejecútalo desde WSL o Git Bash.


## Uso en Android

- **Termux (recomendado):** instala Termux desde F-Droid y ejecuta `pkg update && pkg install git openssh`; después clona el repositorio con `git clone <url>`.
- **Scripts de espejo para Termux:** están en `scripts/` con el sufijo `.termux.sh`:

```bash
export GITLAB_TOKEN="tu-token-de-gitlab"
./scripts/mirror-to-gitlab.termux.sh
export GH_TOKEN="tu-token-de-github"
./scripts/mirror-to-github.termux.sh
```

- Los scripts `.sh` originales también funcionan en Termux. Si alguna herramienta requiere escritorio, usa `proot-distro install ubuntu`.


## Versión Windows (.NET)

El espejo también está implementado en C#/.NET 10 en `dotnet/MirrorNet`:

```powershell
cd dotnet\MirrorNet
dotnet publish -c Release -r win-x64 --self-contained false
$env:GITLAB_TOKEN = "tu-token-de-gitlab"
.\bin\Release\net10.0\win-x64\publish\MirrorNet.exe --to=gitlab
$env:GH_TOKEN = "tu-token-de-github"
.\bin\Release\net10.0\win-x64\publish\MirrorNet.exe --to=github
```

Los repositorios de destino ya vienen configurados en `mirror.json`; también puedes indicarlos con `--repo=owner/name.git`.

<!-- PLATAFORMAS:INICIO -->
## Plataformas: Windows · Android (APK) · Termux y espejo GitHub <-> GitLab

| Plataforma | Versión en este repo | Uso |
|---|---|---|
| Linux | Programa principal del repo (`build-in-container.sh`) | Ejecuta el programa como indica el README principal |
| Windows | `windows/kali-wsl-rootfs.cmd` / `windows/kali-wsl-rootfs.ps1` | `powershell -ExecutionPolicy Bypass -File windows\kali-wsl-rootfs.ps1 --list` · `windows\kali-wsl-rootfs.cmd` |
| Android (APK) | `android/kali-wsl-rootfs.apk` (WebView + puente a Termux) | Instala el APK y pulsa «Ejecutar en Termux» (requiere Termux de F-Droid) |
| Termux | `termux/kali-wsl-rootfs.sh` | `bash termux/kali-wsl-rootfs.sh --install` · `bash termux/kali-wsl-rootfs.sh --list` · `bash termux/kali-wsl-rootfs.sh --run 1` |

- **Espejo bidireccional automático:** GitHub: https://github.com/BENDER35/kali-wsl-rootfs · GitLab: https://gitlab.com/BENDER_5000/kali-wsl-rootfs
- GitLab → GitHub: *push mirror* nativo de GitLab (Settings → Repository → Mirroring) + respaldo `mirror-pull-gitlab.yml`.
- GitHub → GitLab: workflow `mirror-to-gitlab.yml` + `scripts/mirror.sh --to gitlab` (sin `--force`; si diverge, avisa).
- Verificar sin escribir: `bash scripts/mirror.sh --to gitlab --verify` y `bash scripts/mirror.sh --to github --verify`.
- Detalle completo y comandos de compilación: [`PLATAFORMAS.md`](PLATAFORMAS.md).
<!-- PLATAFORMAS:FIN -->
