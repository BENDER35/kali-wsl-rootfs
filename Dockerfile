## REF: https://hub.docker.com/_/debian
FROM docker.io/debian:stable-slim

RUN /bin/bash -o pipefail -c '\
  ## Update package index
    apt-get update && \
  ## Update OS
    #apt-get -y dist-upgrade && \
  #
  ## Install Kali archive keyring
  #
    env DEBIAN_FRONTEND=noninteractive apt-get --quiet --yes install --no-install-recommends \
        wget ca-certificates \
      && \
    wget -nv -O /tmp/Packages.gz \
        https://kali.download/kali/dists/kali-rolling/main/binary-amd64/Packages.gz && \
    PKG="kali-archive-keyring" && \
    PKG_RECORD=$( gzip -dc /tmp/Packages.gz | awk -v RS= "/(^|\n)Package: ${PKG}\n/" ) && \
    PKG_URL=$( echo "${PKG_RECORD}" | awk "/^Filename:/ { print \$2; exit }" ) && \
    PKG_SHA=$( echo "${PKG_RECORD}" | awk "/^SHA256:/ { print \$2; exit }" ) && \
    wget -nv "https://kali.download/kali/${PKG_URL}" && \
    echo "${PKG_SHA}  ./${PKG_URL##*/}" | sha256sum -c - && \
    dpkg -i ./${PKG}_*_all.deb && \
    rm -v ./${PKG}_*_all.deb && \
    apt-get --quiet --yes purge \
        wget ca-certificates \
      && \
  #
  ## Install OS packages
  ##   REF: ./README.md
  #
    env DEBIAN_FRONTEND=noninteractive apt-get install --yes --no-install-recommends \
      # > ERROR: Can't find debootstrap
        debootstrap \
      # > ERROR: Can't find qemu-aarch64 (amd64 / arm64)
        qemu-user-binfmt \
      ## If using a HTTPS mirror
      # > ERROR: The certificate of 'http.kali.org' is not trusted.
      # > ERROR: The certificate of 'http.kali.org' doesn't have a known issuer.
        ca-certificates \
      && \
  #
  ## Clean up
  #
    apt-get --quiet --yes --purge autoremove && \
    apt-get --quiet --yes clean && \
    rm -rfv \
      /usr/share/doc \
      /usr/share/man \
      /var/lib/apt/lists/* \
      /tmp/* \
      /var/tmp/*'
