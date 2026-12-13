#!/bin/bash

# The ZCU104 as a KVM host for runPHI's backend_kvm: linux-xlnx 6.18 LTS with
# PREEMPT_RT and KVM, Buildroot 2026.08.1 with libvirt and QEMU (kr260-kvm's
# system), TFTP+NFS boot from 192.168.100.45 and the same system on the SD
# card. Two ZCU104 boards share this environment (BOARDS below). The SD card
# also holds the boards' boot firmware (BOOT.BIN), built here, which the
# ZCU104's other environments boot with too. See environment/zcu104/kvm/SETUP.md.

## Connection
# IP: the first board of BOARDS; the others with BOARD=<name> (set_environment.sh).
IP="192.168.100.47"
USER="root"
SSH_ARGS=""
RSYNC_ARGS_SSH=""
RSYNC_ARGS=""
RSYNC_REMOTE_PATH=""

## Boards of this target: "<name> <static IP>", one per board. A board's name
## names its NFS root (output/rootfs/<name>) and the server's selection for it
## (tftpboot/<name>.scr, switch_backend.sh); its SD card carries the name and
## the IP (board.txt, prepare_sd_card.sh).
BOARDS=("zcu104a 192.168.100.47" "zcu104b 192.168.100.52")

## CROSS COMPILING ARCHITECTURES
ARCH="arm64"
BUILD_ARCH="aarch64"
CROSS_COMPILE="aarch64-linux-gnu-"
REMOTE_COMPILE="arm-none-eabi-"

## Boot Sources Configuration
# boot_tftp.cmd: TFTP kernel+DTB from zcu104-kvm/, NFS root, SD fallback.
# boot_sd.cmd: the same kernel, DTB and rootfs from the SD card.
# Both take the board's name and IP from board.txt on the SD card.
# system_kvm.dts: linux-xlnx 6.18's DT of the ZCU104 (zynqmp-zcu104-revC),
# decompiled; U-Boot gets it too (BOOT.BIN). KVM needs no special bootargs:
# U-Boot enters the kernel at EL2.
BOOTCMD_CONFIG="tftp"
DTS_CONFIG="kvm"

## COMPONENTS ##
# QEMU (host-side QEMU emulation of the board, not the on-target VMM:
# qemu-system-aarch64 for the guests is built by BUILDROOT, with libvirt)
QEMU_BUILD="n"

# ATF, U-BOOT, BOOTGEN: the ZCU104 boots BOOT.BIN from its SD card. It holds
# Xilinx's ZCU104 FSBL and PMU firmware (2023.2, prebuilt, output/boot), BL31,
# the DT and U-Boot; bootgen packs them (output/boot/bootgen.bif).
# ATF: the Omnivisor's TF-A fork, as kr260-jailhouse: zcu104-jailhouse needs
# it, and the boards boot every environment with the same BOOT.BIN.
ATF_BUILD="y"
ATF_COMPILE_ARGS=""
ATF_PATCH_ARGS=""
ATF_REPOSITORY="https://github.com/DanieleOttaviano/arm-trusted-firmware.git"
ATF_BRANCH="master"
ATF_COMMIT="6fca8a86ef1bbc61d8707445fe144076f626956b"
ATF_CONFIG=""

# U-BOOT: u-boot-xlnx xilinx-v2026.1 (the newest release), with
# kvm_zcu104_u-boot_defconfig: its xilinx_zynqmp_virt_defconfig. It reads the
# board's MAC address from the ZCU104's EEPROM, so each board has its own.
UBOOT_BUILD="y"
UPD_UBOOT_COMPILE_ARGS=""
UBOOT_COMPILE_ARGS=""
UBOOT_PATCH_ARGS=""
UBOOT_REPOSITORY="https://github.com/Xilinx/u-boot-xlnx.git"
UBOOT_BRANCH="xilinx-v2026.1"
UBOOT_COMMIT="c4abf697920c6b4a2f3e24da5721fb27fa2e4ce6"
UBOOT_CONFIG=""
# Only u-boot.elf, which BOOT.BIN takes: binman's images (SPL and FIT) need
# pylibfdt, which the build container cannot build (no swig).
UBOOT_MAKE_ARGS="NO_PYTHON=1 u-boot.elf"

# LINUX
# linux-xlnx 6.18 LTS, as kr260-kvm: kvm_zcu104_kernel_defconfig is
# kr260-kvm's kvm_kr260_kernel_defconfig (xilinx_defconfig plus PREEMPT_RT,
# KVM, vhost, Docker 28 on cgroup v2, LVM, CPU isolation), which has the
# ZCU104's drivers too.
# preempt_rt, cma_default_heap, kvm_stage2_free_flush: as kr260-kvm's.
# -s: stop the build if Kconfig drops any option of the defconfig.
LINUX_BUILD="y"
UPD_LINUX_COMPILE_ARGS="-s"
LINUX_COMPILE_ARGS="-m"
LINUX_PATCH_ARGS="-d preempt_rt,cma_default_heap,kvm_stage2_free_flush"
LINUX_REPOSITORY="https://github.com/Xilinx/linux-xlnx.git"
LINUX_BRANCH="xlnx_rebase_v6.18_LTS"
LINUX_COMMIT="85261a88dc955839e3dabe5339b3a8d86ec545db"
LINUX_CONFIG=""

# BUILDROOT
# kr260-kvm's userspace for runPHI backend_kvm (libvirt 12.9, QEMU, LVM2,
# Docker), with the hostname zcu104 and this environment's overlay.
# -s: stop the build if Kconfig drops any option of the defconfig.
BUILDROOT_BUILD="y"
UPD_BUILDROOT_COMPILE_ARGS="-s"
BUILDROOT_COMPILE_ARGS=""
BUILDROOT_PATCH_ARGS="-d gcc_enabled,libvirt_cgroup_v2,libvirt_12"
BUILDROOT_REPOSITORY="https://github.com/buildroot/buildroot.git"
BUILDROOT_BRANCH="2026.08.x"
BUILDROOT_COMMIT="7fdeadb3b9f12f78e5fccca914d7fef47090ab9a"
BUILDROOT_CONFIG=""

# JAILHOUSE
JAILHOUSE_BUILD="n"

# BOOTGEN: xilinx_v2026.2 (the newest release)
BOOTGEN_BUILD="y"
BOOTGEN_COMPILE_ARGS=""
BOOTGEN_PATCH_ARGS=""
BOOTGEN_REPOSITORY="https://github.com/Xilinx/bootgen.git"
BOOTGEN_BRANCH="xilinx_v2026.2"
BOOTGEN_COMMIT="e28e05fa04b270873afb43f98c63f7d1406f6dbc"
BOOTGEN_CONFIG=""
