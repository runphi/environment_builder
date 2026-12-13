# ZCU102 + KVM Environment Setup

`zcu102-kvm` turns the ZCU102 into a KVM host for the runPHI `backend_kvm`,
which drives guests through `virsh` -> `libvirtd` -> `qemu-system-aarch64`.
It is [zcu104-kvm](../../zcu104/kvm/SETUP.md) on the ZCU102 (linux-xlnx 6.18
LTS with PREEMPT_RT and KVM, Buildroot 2026.08.1 with libvirt 12.9 and QEMU),
with TFTP+NFS boot from 192.168.100.45 and the same system on the board's SD
card. The SD card also holds the board's boot firmware, which is built here
and which the ZCU102's other environments boot with too.

| Component | Built | Notes |
|---|---|---|
| FSBL, PMU firmware | no | Xilinx's ZCU102 (Rev1.0) BSP, 2024.1, prebuilt (`output/boot`) |
| TF-A (Omnivisor fork, `6fca8a86e`) | yes | BL31, as zcu104-kvm's: zcu102-jailhouse needs it |
| U-Boot (u-boot-xlnx `xilinx-v2026.1`) | yes | `kvm_zcu102_u-boot_defconfig`, as zcu104-kvm's |
| bootgen (`xilinx_v2026.2`) | yes | packs `output/boot/BOOT.BIN` (`bootgen.bif`) |
| Linux (`xlnx_rebase_v6.18_LTS`) | yes | `kvm_zcu102_kernel_defconfig`, zcu104-kvm's, PREEMPT_RT, kr260-kvm's patches |
| Buildroot 2026.08.1 | yes | `kvm_zcu102_buildroot_defconfig`, zcu104-kvm's with the hostname `zcu102` |
| Jailhouse | no | KVM owns EL2 |

## The board

The environment configuration names the board as zcu104-kvm names its two
(`environment_cfgs/zcu102-kvm.sh`):

```sh
BOARDS=("zcu102 192.168.100.51")
```

so everything works as there: `board.txt` on the SD card's FAT partition
(`board=zcu102`, `ipaddr=192.168.100.51`), which the boot scripts read and
the kernel's `ip=` uses; the NFS root `output/rootfs/zcu102`; the selection
`tftpboot/zcu102.scr` on the server; optionally `tftpboot/zcu102.env`
(`bootfixup=<U-Boot commands>` run on the DT). See zcu104-kvm's
[Two boards](../../zcu104/kvm/SETUP.md#two-boards).

## Firmware

As zcu104-kvm's [Firmware](../../zcu104/kvm/SETUP.md#firmware), with the
FSBL and PMU firmware of Xilinx's ZCU102 BSP (2024.1, Rev1.0) and the
ZCU102's DT (`system.dtb`, from `boot_sources/system_kvm.dts`) at 0x100000.
U-Boot reads the board's MAC address from its EEPROM.

## Build

```sh
./scripts/build_environment.sh -t zcu102 -b kvm
./scripts/compile/dts_compile.sh -t zcu102 -b kvm
./scripts/compile/bootscr_compile.sh -t zcu102 -b kvm                       # boot.scr (network)
./scripts/compile/bootscr_compile.sh -t zcu102 -b kvm -c sd -o boot_sd.scr
./scripts/remote/switch_backend.sh -t zcu102 -g environment/zcu102/kvm/output/boot/boot_tftp.scr
./scripts/compile/bootgen_compile.sh -t zcu102 -b kvm                       # BOOT.BIN, if dts changed
cp environment/zcu102/kvm/output/boot/{system.dtb,boot.scr} tftpboot/zcu102-kvm/
```

`linux_compile.sh` copies `Image` to `tftpboot/zcu102-kvm/`.

## TFTP+NFS on the server

```sh
./scripts/remote/setup_nfs_rootfs.sh -t zcu102 -b kvm
echo '/root/runphi/environment_builder/environment/zcu102/kvm/output/rootfs/zcu102 *(rw,sync,no_root_squash,no_subtree_check)' >> /etc/exports
exportfs -r
./scripts/remote/switch_backend.sh -t zcu102 -b kvm -r
```

## SD card

| Partition | Contents |
|---|---|
| 1, FAT32, `ZCU102BOOT` | `BOOT.BIN`, `board.txt`, `boot_tftp.scr` (the network boot: the environment that the server selects for the board), `boot_sd.scr`, `boot.scr` (a copy of one of the two), `Image`, `system.dtb`, `isolargs.txt` (optional) |
| 2, ext4, `zcu102root` | the rootfs, and `/runphi` (Docker's storage, `lvm.img`) |

As zcu104-kvm's [SD card](../../zcu104/kvm/SETUP.md#sd-card): the firmware
in a PC once, the rest over the network from the running board:

```sh
./scripts/remote/prepare_sd_card.sh -t zcu102 -b kvm -d /dev/sdX -f   # in a PC: firmware only
./scripts/remote/complete_sd_card.sh -t zcu102 -b kvm                 # the board over TFTP+NFS
```

`/root/boot_mode.sh` on the board shows the board, where `/` comes from and
the next boot mode, and switches between the card and the network
(`boot_mode.sh sd -r`, `boot_mode.sh tftp -r`).

## What the configuration contains

zcu104-kvm's [configuration](../../zcu104/kvm/SETUP.md#what-the-configuration-contains)
with:

- `system_kvm.dts`: linux-xlnx 6.18's DT of the ZCU102
  (`zynqmp-zcu102-rev1.0.dts`), compiled with symbols and decompiled.
- `boot_tftp.cmd`, `boot_sd.cmd`: zcu104-kvm's, with `zcu102-kvm` (TFTP
  blocks of 1468 bytes: with U-Boot's default, 4096, this board needed many
  minutes for the kernel).
- `install/`: zcu104-kvm's overlay with the labels `ZCU102BOOT` and
  `zcu102root`.

## runPHI (backend_kvm)

As on the KV260: kria-kvm's [RUNPHI.md](../../kria/kvm/RUNPHI.md) is the
guide, with the board's address. The binary in the overlay is kr260-kvm's.

### Tests

Run on the ZCU102 on 2026-12-10 (runphi_manager 0fafbf2) over TFTP+NFS, the
tests of kria-kvm's RUNPHI.md, section 5, with the four `runphi-kvm-guest`
images built on the board as RUNPHI.md describes (this environment's kernel,
the Jailhouse Linux inmate's initramfs) and `test-vg` created on the card:

| Test | Result |
|---|---|
| 5.1 plain guest | boots (256 MB, 1 CPU), nothing left after `docker rm -f` |
| 5.2 pinned vCPUs + net | vCPUs on CPUs 2 and 3, SCHED_FIFO 99, emulator threads on 0-1, lease 10.0.2.15 |
| 5.3 root on LVM | `lv_<id>` 168 MB, guest root `vda` ext4, volume removed |
| 5.4 IRQ steering | 25 interrupts moved to 0-1 while running, all restored |
| 5.5 an error | "cannot pin vCPU 0 ... to CPU 2", nothing left behind |
| 5.6 ordinary container | a local busybox image forwarded to runc |
| 5.7 `runphi state` | the container's state |

Then booted from its SD card (written with `prepare_sd_card.sh -f` and
`complete_sd_card.sh`): the same host key and address, Docker's data and
`test-vg` on the card, 5.1 and 5.3 again; back to TFTP+NFS with
`boot_mode.sh tftp`.

## Known issues

- The first `complete_sd_card.sh` on this board's card wrote a kernel that
  read back different from the card (FAT errors in the board's `dmesg`, and
  U-Boot: "Bad Linux ARM64 Image magic"), after the card's ext4 had reported
  a write error once at boot. The script now compares the files as read from
  the card. `mkdosfs -F 32 -n ZCU102BOOT` of the FAT partition on the board
  (with `BOOT.BIN` copied back), `e2fsck -f` of the ext4 one, and the script
  again fixed it. If it comes back, the card should be replaced.

## Platform constraints

Those of kr260-kvm: GICv2 (at most 8 vCPUs per guest, no ITS), nVHE, PL011
guest console. 4 GB of RAM.
