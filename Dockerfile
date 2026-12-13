# The build container of environment_builder. It must give the same tools
# wherever and whenever it is built, so what comes from outside is fixed:
#   - the base image, by digest (ubuntu:jammy-20261020, Ubuntu 22.04);
#   - the Python packages, by version;
#   - the downloaded toolchains, by checksum.
# The Ubuntu packages come from the Ubuntu archive: within 22.04 its updates
# keep the upstream versions (GCC 11.4, binutils 2.38, Python 3.10, ...) and
# change only Ubuntu's revision. /usr/share/env_builder/packages.txt (also
# printed in the build's output) lists what an image has. To reproduce an
# image exactly, build it with --build-arg SNAPSHOT=<time>: the packages then
# come from Ubuntu's snapshot archive (snapshot.ubuntu.com) as it was at that
# time (UTC), e.g. SNAPSHOT=20261103T175600Z, the archive of the first image.
FROM ubuntu:jammy-20261020@sha256:076e7bf82319619f28dd0aa9c02ab34b055ad37100395b4f49a2ffba04fb5e11

# SNAPSHOT (optional): the snapshot archive's state to install from, as
# above. Only main and universe, where every package of the image comes from
# (the snapshot archive often fails on the indexes of the other components).
# Check-Valid-Until=false: an old snapshot's Release files are past their
# validity date; Retries: the snapshot archive sometimes answers 5xx under
# load. It answers over HTTPS only, and the base image has no CA certificates:
# the first update fetches ca-certificates (from the same snapshot) without
# checking the server's TLS certificate, which apt does not need for
# integrity (it checks the archive's GPG signatures); every later download
# checks it.
ARG SNAPSHOT=
RUN if [ -n "${SNAPSHOT}" ]; then \
        for suite in jammy jammy-updates jammy-security; do \
            echo "deb http://snapshot.ubuntu.com/ubuntu/${SNAPSHOT} ${suite} main universe"; \
        done > /etc/apt/sources.list && \
        printf 'Acquire::Check-Valid-Until "false";\nAcquire::Retries "10";\n' > /etc/apt/apt.conf.d/99snapshot && \
        apt-get -o Acquire::https::snapshot.ubuntu.com::Verify-Peer=false update && \
        apt-get -o Acquire::https::snapshot.ubuntu.com::Verify-Peer=false install -y ca-certificates; \
    fi && \
    apt-get update

ENV TZ=America/Los_Angeles

RUN ln -snf /usr/share/zoneinfo/$TZ /etc/localtime && echo $TZ > /etc/timezone

# apt_install <packages>: download them, again until all are there (an
# archive, the snapshot archive above all, sometimes fails a download for
# longer than apt's retries; each round fetches only the missing ones), then
# install them.
RUN printf '#!/bin/sh\nfor i in $(seq 1 30); do apt-get install -y --download-only "$@" && exec apt-get install -y "$@"; echo "apt_install: downloads incomplete, round $i"; sleep 30; done; exit 1\n' > /usr/local/sbin/apt_install && \
    chmod +x /usr/local/sbin/apt_install

RUN apt_install vim git make sed binutils diffutils python3 ninja-build build-essential curl bzip2 tar findutils unzip cmake

RUN apt_install rsync libglib2.0-dev libpixman-1-dev libslirp-dev libgcrypt20-dev wget cpio rsync bc libncurses5 libncurses5-dev flex bison openssl libssl-dev kmod python3-pip file pkg-config rsync u-boot-tools

RUN pip3 install Mako==1.4.3 MarkupSafe==3.0.4

# Install arch32 and aarch64-linux cross-compilers (Ubuntu Native)
RUN apt_install gcc-arm-none-eabi gcc-aarch64-linux-gnu

# Download and install the aarch64-none-elf cross-compiler
RUN curl -Lo gcc-aarch64-none-eabi.tar.xz "https://developer.arm.com/-/media/Files/downloads/gnu/12.2.rel1/binrel/arm-gnu-toolchain-12.2.rel1-x86_64-aarch64-none-elf.tar.xz" && \
    echo "62d66e0ad7bd7f2a183d236ee301a5c73c737c886c7944aa4f39415aab528daf  gcc-aarch64-none-eabi.tar.xz" | sha256sum -c -
RUN mkdir -p /opt/gcc-aarch64-none-eabi
RUN tar xf gcc-aarch64-none-eabi.tar.xz --strip-components=1 -C /opt/gcc-aarch64-none-eabi
ENV PATH="/opt/gcc-aarch64-none-eabi/bin:${PATH}"

# Download and install the riscv32-unknown-elf- cross-compiler
RUN curl -Lo rv32.tar.xz "https://github.com/riscv-collab/riscv-gnu-toolchain/releases/download/2025.01.20/riscv32-elf-ubuntu-22.04-gcc-nightly-2025.01.20-nightly.tar.xz" && \
    echo "5fcc0e985fc03a688b862ad265d1c5d672446cbf5bdec0f003248dc80a162acc  rv32.tar.xz" | sha256sum -c -
RUN mkdir -p /opt/rv32
RUN tar xf rv32.tar.xz --strip-components=1 -C /opt/rv32
ENV PATH="/opt/rv32/bin:${PATH}"


# What this image has (see the header)
RUN mkdir -p /usr/share/env_builder && \
    dpkg-query -W -f '${Package} ${Version}\n' > /usr/share/env_builder/packages.txt && \
    pip3 freeze >> /usr/share/env_builder/packages.txt && \
    cat /usr/share/env_builder/packages.txt

ENV TERM=xterm-256color

# The container may run as root (as on a server where the tree is root's):
# GNU configure scripts of some packages (Buildroot's host-tar, ...) refuse to
# run as root without this. It changes nothing for an unprivileged user.
ENV FORCE_UNSAFE_CONFIGURE=1

RUN echo "PS1='\[\e[38;5;39m\]\w\[\e[0m\] \[\e[38;5;46;1m\]>\[\e[0m\] '" >> /root/.bashrc

RUN echo "source /root/.bashrc" >> /root/.profile

ENV HOME=/home
#RUN source /root/.bashrc
# Set the entry point to source .bashrc and start bash

CMD ["bash", "-c", "source /root/.bashrc && exec /bin/bash -il"]

#RUN source /root/.bashrc
