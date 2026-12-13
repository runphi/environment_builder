# ZCU104 + KVM Environment Setup

`zcu104-kvm` turns the ZCU104 into a KVM host for the runPHI `backend_kvm`,
which drives guests through `virsh` -> `libvirtd` -> `qemu-system-aarch64`.
It is [kr260-kvm](../../kr260/kvm/SETUP.md)'s system (linux-xlnx 6.18 LTS with
PREEMPT_RT and KVM, Buildroot 2026.08.1 with libvirt 12.9 and QEMU) on the
ZCU104, for two boards at once, with TFTP+NFS boot from 192.168.100.45 and the
same system on each board's SD card. The SD card also holds the boards' boot
firmware, which is built here and which the ZCU104's other environments boot
with too.

| Component | Built | Notes |
|---|---|---|
| FSBL, PMU firmware | no | Xilinx's ZCU104 BSP, 2023.2, prebuilt (`output/boot`) |
| TF-A (Omnivisor fork, `6fca8a86e`) | yes | BL31, as kr260-jailhouse's: zcu104-jailhouse needs it |
| U-Boot (u-boot-xlnx `xilinx-v2026.1`) | yes | `kvm_zcu104_u-boot_defconfig`, see [Firmware](#firmware) |
| bootgen (`xilinx_v2026.2`) | yes | packs `output/boot/BOOT.BIN` (`bootgen.bif`) |
| Linux (`xlnx_rebase_v6.18_LTS`) | yes | `kvm_zcu104_kernel_defconfig`, PREEMPT_RT, kr260-kvm's patches |
| Buildroot 2026.08.1 | yes | `kvm_zcu104_buildroot_defconfig`, kr260-kvm's with the hostname `zcu104` |
| Jailhouse | no | KVM owns EL2 |

## Two boards

The environment configuration lists the boards (`environment_cfgs/zcu104-kvm.sh`):

```sh
BOARDS=("zcu104a 192.168.100.47" "zcu104b 192.168.100.52")
```

They share the kernel, the DTB, the boot scripts and the rootfs; each one has:

- its SD card, whose FAT partition has `board.txt`, which the boot scripts
  read (`board=<name>`, `ipaddr=<address>`); `prepare_sd_card.sh -n <board>`
  writes it. The kernel configures eth0 from it (`ip=`) in both boot modes,
  so the rootfs has no address of its own;
- its NFS root on the server, `output/rootfs/<board>`
  (`setup_nfs_rootfs.sh -n <board>`), with its own ssh host keys;
- its selection on the server, `tftpboot/<board>.scr`
  (`switch_backend.sh -t zcu104 -n <board> -b <backend>`), so the two boards
  boot different environments at the same time;
- optionally `tftpboot/<board>.env` on the server, extras for that board only:
  `bootfixup=<U-Boot commands>`, run on the DT before booting (e.g.
  `fdt rm <node> <property>`, a workaround for one board's hardware, changed
  without touching its card).

`BOARD=<name>` (or `-n <name>` of the remote scripts) chooses the board for
`set_environment.sh`, so `load_components_to_remote.sh -n zcu104b ...` and the
others work on the second board; the first is the default.

## Firmware

The ZCU104 boots `BOOT.BIN` from its SD card (boot mode switches set to SD):

- the FSBL and PMU firmware of Xilinx's ZCU104 BSP (2023.2), prebuilt;
- BL31 of the Omnivisor's TF-A fork (`6fca8a86e`), for all the environments;
- the board's DT (`system.dtb`, from `boot_sources/system_kvm.dts`) at
  0x100000, which U-Boot uses (`CONFIG_OF_BOARD`);
- U-Boot `xilinx-v2026.1`, Xilinx's `xilinx_zynqmp_virt_defconfig` without
  the `mkeficapsule` host tool (it needs the gnutls headers), built as
  `u-boot.elf` only (`UBOOT_MAKE_ARGS="NO_PYTHON=1 u-boot.elf"`): the SPL and
  FIT images of binman need pylibfdt, so swig, which the build container
  lacks.

U-Boot reads the board's MAC address from its EEPROM (the DT's `nvmem0`
alias), so each board has its own (a board that has the same MAC as another
one on the same network loses packets). U-Boot's network stack is lwIP; the
distro boot finds `boot.scr` on the card's FAT partition.

## Build

As kr260-kvm, plus the firmware (`build_environment.sh` builds TF-A, U-Boot,
Linux, Buildroot and BOOT.BIN):

```sh
./scripts/build_environment.sh -t zcu104 -b kvm
./scripts/compile/dts_compile.sh -t zcu104 -b kvm
./scripts/compile/bootscr_compile.sh -t zcu104 -b kvm                       # boot.scr (network)
./scripts/compile/bootscr_compile.sh -t zcu104 -b kvm -c sd -o boot_sd.scr
./scripts/remote/switch_backend.sh -t zcu104 -g environment/zcu104/kvm/output/boot/boot_tftp.scr
./scripts/compile/bootgen_compile.sh -t zcu104 -b kvm                       # BOOT.BIN, if dts changed
cp environment/zcu104/kvm/output/boot/{system.dtb,boot.scr} tftpboot/zcu104-kvm/
```

`linux_compile.sh` copies `Image` to `tftpboot/zcu104-kvm/`.

## TFTP+NFS on the server

For each board:

```sh
./scripts/remote/setup_nfs_rootfs.sh -t zcu104 -b kvm -n zcu104a
echo '/root/runphi/environment_builder/environment/zcu104/kvm/output/rootfs/zcu104a *(rw,sync,no_root_squash,no_subtree_check)' >> /etc/exports
exportfs -r
./scripts/remote/switch_backend.sh -t zcu104 -n zcu104a -b kvm -r
```

## SD card

| Partition | Contents |
|---|---|
| 1, FAT32, `ZCU104BOOT` | `BOOT.BIN`, `board.txt`, `boot_tftp.scr` (the network boot: the environment that the server selects for the board), `boot_sd.scr`, `boot.scr` (a copy of one of the two), `Image`, `system.dtb`, `isolargs.txt` (optional) |
| 2, ext4, `zcu104root` | the rootfs, and `/runphi` (Docker's storage, `lvm.img`) |

A new card needs a PC once; the rest can be done over the network. In the PC
(two partitions, e.g. 1 GB FAT and the rest, see the script's header):

```sh
./scripts/remote/prepare_sd_card.sh -t zcu104 -b kvm -n zcu104a -d /dev/sdX -f   # firmware only
```

`-f` writes `BOOT.BIN`, `board.txt` and the network boot script, and an empty
ext4 partition: the board then boots what the server selects for it. With
the board running over TFTP+NFS, `complete_sd_card.sh` adds the card's own
system from the server (or any machine with the outputs), over ssh: the
kernel, the DTB and the boot scripts, the rootfs (as root on the board, so
with its owners), and the board's ssh host keys from its NFS root, so the
board has the same keys in both boot modes:

```sh
./scripts/remote/complete_sd_card.sh -t zcu104 -b kvm -n zcu104a   # -F: also BOOT.BIN
```

`prepare_sd_card.sh` without `-f` writes the whole card in the PC instead.

`/root/boot_mode.sh` on the board shows the board, where `/` comes from and
the next boot mode, and switches between the card and the network:

```sh
/root/boot_mode.sh sd -r      # zcu104-kvm from the SD card, reboot now
/root/boot_mode.sh tftp -r    # what the server selects (falls back to the SD card)
```

## What the configuration contains

- Kernel: kr260-kvm's `kvm_kr260_kernel_defconfig` (xilinx_defconfig plus
  PREEMPT_RT, KVM, vhost, Docker 28 on cgroup v2, LVM, CPU isolation, the
  virtio/PL031 drivers that let the same `Image` boot as a QEMU guest), which
  has the ZCU104's drivers too; patches `preempt_rt`, `cma_default_heap`,
  `kvm_stage2_free_flush` (see kr260-kvm).
- Rootfs: kr260-kvm's (libvirt 12.9, QEMU, LVM2, Docker 28), hostname `zcu104`.
- `system_kvm.dts`: linux-xlnx 6.18's DT of the ZCU104
  (`zynqmp-zcu104-revC.dts`), compiled with symbols and decompiled.
- `boot_tftp.cmd`: kernel and DTB from `tftpboot/zcu104-kvm/`, NFS root
  `output/rootfs/<board>`, the board's address from `board.txt`, its extras
  from `<board>.env`; if a TFTP fetch fails, the SD card. TFTP blocks of
  1468 bytes (`tftpblocksize`), which fit in one Ethernet frame: U-Boot's
  default, 4096, makes every block three IP fragments, and a board that drops
  some of them waits for retransmissions (on a ZCU102 the kernel took many
  minutes). `boot_sd.cmd`: the same from the card. U-Boot's environment has a `board` variable of its own
  (`zynqmp`), which `board.txt` replaces: the scripts always read the file.
- `install/`: kr260-kvm's overlay (Docker's store in `/mnt/sd/runphi/docker`,
  `test-vg` in `/mnt/sd/runphi/lvm.img` attached by `S29lvm-loop`, runPHI with
  `backend_kvm`, `runc_vanilla` a link to `/usr/bin/runc`) with the ZCU104's
  files: the SD card by label (`etc/fstab`, `S28mnt-sd`), no address in
  `etc/network/interfaces` (the kernel's `ip=`), `boot_mode.sh`.

## runPHI (backend_kvm)

As on the KV260: kria-kvm's [RUNPHI.md](../../kria/kvm/RUNPHI.md) is the
guide, with the board's address. The binary in the overlay is kr260-kvm's
(the same Buildroot toolchain, glibc 2.44).

### Tests

Run on a ZCU104 on 2026-12-03 (runphi_manager 0fafbf2) over TFTP+NFS, the
tests of kria-kvm's RUNPHI.md, section 5, with the four `runphi-kvm-guest`
images built on the board as RUNPHI.md describes (this environment's kernel,
the Jailhouse Linux inmate's initramfs) and `test-vg` created on the card:

| Test | Result |
|---|---|
| 5.1 plain guest | boots (256 MB, 1 CPU), nothing left after `docker rm -f` |
| 5.2 pinned vCPUs + net | vCPUs on CPUs 2 and 3, SCHED_FIFO 99, emulator threads on 0-1, container cgroup, lease 10.0.2.15 |
| 5.3 root on LVM | `lv_<id>` 168 MB, guest root `vda` ext4, volume removed |
| 5.4 IRQ steering | 23 interrupts moved to 0-1 while running, all restored |
| 5.5 an error | "cannot pin vCPU 0 ... to CPU 2", nothing left behind |
| 5.6 ordinary container | a local busybox image forwarded to runc |
| 5.7 `runphi state` | the container's state |

Then booted from its SD card (written with `prepare_sd_card.sh -f` and
`complete_sd_card.sh`): the same host keys and address, Docker's data and
`test-vg` on the card, 5.1 and 5.3 again; back to TFTP+NFS with
`boot_mode.sh tftp`.

## Known issues

- A ZCU104 sometimes does not start when its power is switched on: no output
  at all on its console. Switching the power off for about a minute and on
  again starts it.
- On a board whose I2C bus does not answer, U-Boot cannot read the EEPROM
  (it then uses a random MAC address, a new one at every boot) and Linux
  cannot probe the Ethernet controller: the PHY's reset line is on the I2C
  GPIO expander (`tca6416_u97`), so the driver waits for it forever and the
  NFS root never comes. `<board>.env` on the server works around it, the PHY
  being out of reset by default:
  `bootfixup=fdt rm /axi/ethernet@ff0e0000/mdio/ethernet-phy@c reset-gpios`.

## Platform constraints

Those of kr260-kvm: GICv2 (at most 8 vCPUs per guest, no ITS), nVHE, PL011
guest console. 2 GB of RAM.
