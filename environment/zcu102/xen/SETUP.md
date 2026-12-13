# ZCU102 + Xen Environment Setup

`zcu102-xen` turns the ZCU102 into a Xen host for the runPHI `backend_xen`,
which runs containers as Xen domains (`xl create`). It is
[zcu104-xen](../../zcu104/xen/SETUP.md) on the ZCU102: kr260-xen's system
(Xen 4.22.0 and its tools from Buildroot 2026.08.1, linux-xlnx 6.18 LTS with
PREEMPT_RT for Dom0 and the guests) with the board setup of
[zcu102-kvm](../kvm/SETUP.md): the ZCU102 at 192.168.100.51, TFTP+NFS boot
from 192.168.100.45, Docker and LVM on the SD card, zcu102-kvm on the SD card
as the fallback.

| Component | Built | Notes |
|---|---|---|
| Firmware (FSBL, PMUFW, TF-A, U-Boot) | no | zcu102-kvm's `BOOT.BIN` on the SD card, whose U-Boot starts Xen at EL2 |
| Xen 4.22.0 | yes, by Buildroot | hypervisor (`output/rootfs/xen`, copied to `tftpboot/zcu102-xen/`) and tools, kr260-xen's `xen_4_22` patches |
| Linux (`xlnx_rebase_v6.18_LTS`) | yes | `xen_zcu102_kernel_defconfig` = zcu104-xen's (kr260-xen's); patches `preempt_rt`, `cma_default_heap` |
| Buildroot 2026.08.1 | yes | `xen_zcu102_buildroot_defconfig`: zcu104-xen's with the hostname `zcu102-xen` and this overlay |
| runPHI (`backend_xen`) | from runphi_manager | in the overlay, kr260-xen's binary (the same Buildroot toolchain) |
| Jailhouse | no | Xen owns EL2 |

## What differs from zcu104-xen

Everything that kria-xen's, kr260-xen's and zcu104-xen's SETUP.md say about
the kernel, the rootfs and runPHI applies. The ZCU102's parts:

- Xen's command line, as zcu104-xen's: `console=dtuart dtuart=serial0
  dom0_mem=1024M dom0_max_vcpus=1 dom0_vcpus_pin vwfi=native`. `serial0` is
  `serial@ff000000`, UART0, the board's console (Dom0's is `hvc0`); Dom0 has
  1024 MB of the board's 4 GB (2 GB at 0, 2 GB at 0x800000000).
- `boot_sources/system_xen.dts`: zcu102-kvm's `system_kvm.dts`, linux-xlnx
  6.18's DT of the ZCU102 (`zynqmp-zcu102-rev1.0.dts`). Xen needs nothing else
  from it: the GIC-400 node lists GICH/GICV and the maintenance interrupt,
  and the SMMU is disabled, so Dom0 is mapped 1:1 and keeps every device.
- `boot_sources/boot_tftp.cmd`: zcu104-xen's, with Xen, Dom0's kernel and the
  DTB from `tftpboot/zcu102-xen/` and Dom0's root from `output/rootfs/<board>`
  (the board's name and address from `board.txt` on its SD card, its extras
  from `<board>.env` on the server, TFTP blocks of 1468 bytes); if a TFTP
  fetch fails, zcu102-kvm from the SD card.
- `install/`: zcu104-xen's overlay (Docker in `/mnt/sd/runphi-xen/docker`,
  `test-vg` in `/mnt/sd/runphi-xen/lvm.img`, created at the first boot, the
  test images' `root/guest/`, `caronte`) with zcu102-kvm's ZCU102 files: the
  SD card by label (`etc/fstab`, `S28mnt-sd`), no address in
  `etc/network/interfaces` (the kernel's `ip=`), `boot_mode.sh`, `.profile`.

## Build

```sh
./scripts/build_environment.sh -t zcu102 -b xen
./scripts/compile/dts_compile.sh -t zcu102 -b xen
./scripts/compile/bootscr_compile.sh -t zcu102 -b xen
cp environment/zcu102/xen/output/rootfs/xen environment/zcu102/xen/output/boot/{Image,system.dtb,boot.scr} tftpboot/zcu102-xen/
```

On the server (`setup_nfs_rootfs.sh` gives the NFS root the board's ssh host
keys, those of its zcu102-kvm NFS root):

```sh
./scripts/remote/setup_nfs_rootfs.sh -t zcu102 -b xen
echo '/root/runphi/environment_builder/environment/zcu102/xen/output/rootfs/zcu102 *(rw,sync,no_root_squash,no_subtree_check)' >> /etc/exports
exportfs -r
./scripts/remote/switch_backend.sh -t zcu102 -b xen -r   # zcu102-xen
./scripts/remote/switch_backend.sh -t zcu102 -b kvm -r   # back to zcu102-kvm
```

zcu102-xen boots only over TFTP+NFS: the SD card holds zcu102-kvm. On the
board, `/root/boot_mode.sh` shows `running from: NFS, zcu102-xen (tftp mode)`.

## Verify the Xen host

```sh
xl info | grep -E 'xen_version|nr_cpus|total_memory|free_memory'
xl list                          # Domain-0, 1024 MB, 1 vCPU
xl vcpu-list                     # Domain-0's vCPU 0 on CPU 0
findmnt /mnt/sd                  # the SD card
vgs test-vg
```

## Test images and tests

As kr260-xen: `/root/guest/make_test_images.sh` builds
`runphi-xen-guest:initramfs` and `runphi-xen-guest:lvm` from `/root/guest/Image`
(this environment's kernel) and `/root/guest/rootfs.cpio.gz`.

Tested on the ZCU102 on 2026-12-13 (runphi_manager 407f5ab), built on the
server with the repository's container image:

- the board boots zcu102-xen over TFTP+NFS: Xen 4.22.0 (4 CPUs, 4096 MB),
  Dom0 6.18.40-rt9 PREEMPT_RT with one vCPU pinned to CPU 0 and 1024 MB,
  3013 MB free for the domains; eth0 has the board's one static address (from
  `board.txt`); the SD card is mounted on `/mnt/sd`, `test-vg` is there; the
  board presents the ssh host keys of its zcu102-kvm NFS root
- `runphi-xen-guest:initramfs` runs on CPU 3 with 256 MB; three guests run at
  once on CPUs 3, 2 and 1, and a fourth is refused (`not enough free CPUs:
  need 1, have 0 of 4`), as a guest larger than the free memory (`"memory":
  3500`: `not enough free memory: need 3500 MB, have 3013 MB`)
- `runphi-xen-guest:lvm` gets a 168 MB volume of `test-vg`, mounts it as
  `/dev/xvda` and boots to its login prompt; the volume is removed with the
  container
- an ordinary container (a local busybox image) runs through runc
- nothing is left behind (containers, domains, `/run/runPHI`, volumes)

## Platform constraints

kr260-xen's: GICv2 (at most 8 vCPUs per domain), Dom0 mapped 1:1 (no device
passthrough), no network for the guests, no `/dev/arm_timer`. About 3 GB of the
4 GB for the domains.
