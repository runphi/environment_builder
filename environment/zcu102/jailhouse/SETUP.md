# ZCU102 + Jailhouse (Omnivisor) Environment Setup

`zcu102-jailhouse` turns the ZCU102 into a Jailhouse host for the runPHI
`backend_jailhouse`, which runs containers as Jailhouse cells on the
Cortex-A53 cores (APU) and, through the Omnivisor, on the Cortex-R5 cores
(RPU). It is [zcu104-jailhouse](../../zcu104/jailhouse/SETUP.md) on the
ZCU102: kr260-jailhouse's system (linux-xlnx 6.1 LTS with the Jailhouse
enabling patches and PREEMPT_RT, Buildroot 2026.08.1, the Omnivisor fork of
Jailhouse) with the board setup of [zcu102-kvm](../kvm/SETUP.md): the ZCU102
at 192.168.100.51, TFTP+NFS boot from 192.168.100.45, Docker and containerd
on the SD card, zcu102-kvm on the SD card as the fallback.

| Component | Built | Notes |
|---|---|---|
| Firmware (FSBL, PMUFW, TF-A, U-Boot) | no | zcu102-kvm's `BOOT.BIN` on the SD card: its BL31 is already the Omnivisor's TF-A fork |
| Linux (`xlnx_rebase_v6.1_LTS`, 6.1.70) | yes | zcu104-jailhouse's: `jailhouse_zcu102_isolcpu_kernel_defconfig`, PREEMPT_RT, patches `jailhouse_enable`, `omnivisor`, `preempt_rt`, `omnv_fpga_rproc` |
| Buildroot 2026.08.1 | yes | `jailhouse_zcu102_buildroot_defconfig`: zcu104-jailhouse's with the hostname `zcu102` and this overlay |
| Jailhouse (Omnivisor fork, `628a02d8`) | yes | zcu104-jailhouse's patches with the ZCU102 root cell, see [Jailhouse](#jailhouse) |
| runPHI (`backend_jailhouse`) | from runphi_manager | `install/root/runphi`, kr260-jailhouse's binary (the same Buildroot toolchain) |
| FPGA design | none | the Omnivisor has no DFX design for the ZCU102: no FPGA soft cores |
| KVM, Xen | no | Jailhouse owns EL2 |

Access as for zcu102-kvm: `ssh root@192.168.100.51`. The board's USB-UART
(a quad UART) has the PS UARTs: UART0 (interface 0, 115200) is U-Boot's,
Linux's (`ttyPS0`) and the hypervisor's console; UART1 (interface 1, 115200)
is the cells' (the demo cells and runPHI's), see `S27uart1-cells` below.

## Firmware

zcu102-kvm's (see its [Firmware](../kvm/SETUP.md#firmware)): the Omnivisor
needs its TF-A fork, `DanieleOttaviano/arm-trusted-firmware` `6fca8a86e`
(two SMCs, `0x8400ff04` and `0x8400ff05`, that read and write the registers
BL31 maps, which the hypervisor uses to program the XMPU and the QoS
registers), and zcu102-kvm builds `BOOT.BIN` with it for all the ZCU102's
environments. Nothing to build or flash here.

## What the configuration contains

### Kernel, rootfs

zcu104-jailhouse's (kria-jailhouse's): the 6.1.70 kernel with the same
patches and defconfig, which has the ZCU102's drivers too (GEM3 and its
DP83867 PHY, the I2C GPIO expanders and muxes, the SD controller), the same
Buildroot rootfs.

### Jailhouse

The fork's newest commit (`628a02d8`), with `config_omnv.h`, as
zcu104-jailhouse. Patches (`custom_build/jailhouse/patch/omnv/`, see its
README): kria-jailhouse's three (pyjailhouse, the KV260 Linux demo cell's
ivshmem links, the results of the root cell's firmware calls),
kr260-jailhouse's 0005 (the GICv2 routing of an SPI given to a cell without
CPUs), zcu104-jailhouse's 0006 (SGIs from different senders are not dropped
as duplicates) and:

- `0004-configs-zcu102-omnv-...`: the fork's ZCU102 root cell
  (`zynqmp-zcu102-omnv.c`) is an old one, made for testing on QEMU, which the
  fork no longer maintains: no R5 devices, no FPGA settings, the ivshmem
  regions at 0x60000000, where no DT reserves them. Now it is the KV260 root
  cell (`zynqmp-kv260-omnv.c`, the maintained one, which the demo cells and
  runPHI's platform files follow) with the ZCU102's differences: the debug
  console on UART0, no FPGA base design (an empty name, which the driver
  skips), the name `ZynqMP-ZCU102`. The ZCU102 has the K26 SOM's memory
  layout (2 GB at 0, 2 GB at 0x800000000), so the RAM regions stay; the
  hypervisor is at 0x7f000000 with 16 MB (the ZCU102's DT has no PMU
  firmware region at 0x7ff00000, unlike the K26 SOM's).

The fork's own ZCU102 demo cells follow its old root cell. The KV260 demo
cells (`zynqmp-kv260-APU-`, `-RPU0-`, `-RPU1-inmate-demo`,
`zynqmp-kv260-linux-demo`) only use low DDR, the R5 cores and UART1, which
the ZCU102 has too, and the ZCU102 root cell has the KV260's layout: the
scripts use them. The RISC-V and VS-Classic cells need the KV260's DFX
design.

### Boot sources

- `system_omnv.dts`: linux-xlnx 6.1's DT of the ZCU102
  (`zynqmp-zcu102-rev1.0.dts`, compiled with symbols as the kernel does and
  decompiled) with zcu104-jailhouse's Omnivisor additions, which refer to the
  base's nodes by path: the reserved memory (`jailhouse@7e000000` 32 MB,
  `rproc@3ed00000` 128 MB and `rproc@3ad00000` 64 MB for the R5 cores,
  `runphi@4f000000` 256 MB for runPHI's A53 cells, `cell@46d00000` for the
  Linux demo cell, `other@70000000`), the R5 TCMs, the R5 remoteproc
  (`rf5ss@ff9a0000`) and its IPI mailboxes. No FPGA regions (no design). The
  R5 nodes have explicit phandles, through which the Jailhouse driver finds
  the R5 cores' remoteproc: `0xf0` and `0xf1`, above the ZCU102 DT's own
  (up to `0xa6`; zcu104-jailhouse's `0xa0` and `0xa1` are taken here). The
  ZCU102's PCIe controller gets `linux,pci-domain = <0>`: Jailhouse's virtual
  PCI host has a domain (the root cell's, 1), and when one host has the
  property and another does not, Linux gives the virtual host domain -1
  (`ffffffff:00:01.0`, "Inconsistent linux,pci-domain property"). With it,
  the ivshmem devices are `0001:00:01.0` and `0001:00:02.0`, as on the KV260
  and the ZCU104 (which has no PCIe controller enabled).
- `boot_tftp.cmd`: zcu102-kvm's, with the kernel and the DTB from
  `tftpboot/zcu102-jailhouse/` and the NFS root `output/rootfs/<board>` (the
  board's name and address from `board.txt`, its extras from `<board>.env`,
  TFTP blocks of 1468 bytes); if a TFTP fetch fails, zcu102-kvm from the SD
  card.

### Board setup (`install/` overlay)

zcu104-jailhouse's (Docker's store in `/mnt/sd/runphi-jailhouse/docker`,
containerd's in `/mnt/sd/runphi-jailhouse/containerd`, `S91containerd`,
`jailhouse_path.sh`, the demo binaries and scripts, `root/runphi`, and
`etc/init.d/S27uart1-cells`, which keeps `ttyPS1`, UART1, open for the cells:
see zcu104-jailhouse's SETUP.md) with zcu102-kvm's ZCU102 files (the SD card
by label and `S28mnt-sd`, no address in `etc/network/interfaces`, the
kernel's `ip=`, `boot_mode.sh`, `.profile`).

The scripts in `root/scripts_jailhouse_zcu102/`: `jailhouse_start.sh` enables
`zynqmp-zcu102-omnv.cell` (`-o` is accepted), `bm_demo.sh` runs the KV260
demo cells on APU, RPU0, RPU1, `linux_demo.sh` the KV260 Linux demo cell.
`root/non_rootcell/linux/Image` is this environment's kernel.

## Build

As zcu104-jailhouse, with `build_environment.sh` (Linux, Buildroot,
Jailhouse; no firmware):

```sh
./scripts/build_environment.sh -t zcu102 -b jailhouse
./scripts/compile/dts_compile.sh -t zcu102 -b jailhouse
./scripts/compile/bootscr_compile.sh -t zcu102 -b jailhouse
cp environment/zcu102/jailhouse/output/boot/{system.dtb,boot.scr} tftpboot/zcu102-jailhouse/
cp tftpboot/zcu102-jailhouse/Image environment/zcu102/jailhouse/install/root/non_rootcell/linux/Image
```

On the server:

```sh
./scripts/remote/setup_nfs_rootfs.sh -t zcu102 -b jailhouse
echo '/root/runphi/environment_builder/environment/zcu102/jailhouse/output/rootfs/zcu102 *(rw,sync,no_root_squash,no_subtree_check)' >> /etc/exports
exportfs -r
./scripts/remote/switch_backend.sh -t zcu102 -b jailhouse -r
```

Then load the Jailhouse tree and runPHI's files on the running board:

```sh
./scripts/remote/load_components_to_remote.sh -t zcu102 -b jailhouse -j -r -p <runphi_manager>
```

(runphi_manager's `zcu102_platform_info.toml` and `zcu102_state.toml`: the
same as `zcu104_*` and `kr260_*`, the root cell having the KV260's layout.)

## Jailhouse, the Omnivisor and runPHI

As on the ZCU104 (zcu104-jailhouse's SETUP.md), with the ZCU102 root cell:

```sh
~/scripts_jailhouse_zcu102/jailhouse_setup/jailhouse_start.sh -o   # zynqmp-zcu102-omnv.cell
jailhouse cell list      # ZynqMP-ZCU102: CPUs 0-3, rCPUs 0-1
~/scripts_jailhouse_zcu102/demos/bm_demo.sh APU gic-demo
~/scripts_jailhouse_zcu102/demos/bm_demo.sh RPU0 demo
~/scripts_jailhouse_zcu102/demos/bm_demo.sh RPU1 latency
```

The cells print on UART1. The Linux demo cell's two ivshmem-net links are the
root cell's `eth1` and `eth2` (`eth0` is the PS Ethernet port):

```sh
ip addr add 192.0.2.1/24 dev eth1; ip link set eth1 up
~/scripts_jailhouse_zcu102/demos/linux_demo.sh ip=192.0.2.10::192.0.2.1:255.255.255.0::eth0:off
ping 192.0.2.10
```

runPHI (containerd and `ctr`, `/root/target/switch_to_runphi.sh`) works as
on the ZCU104: A53 cells in `runphi@4f000000`, R5 cells on the core whose DDR
their ELF is linked into, ivshmem links with IRQs 141 and 142, no ivshmem
link for an R5 container, no UART interrupt for the cells (they share UART1
and poll it).

## Tests

Tested on the ZCU102 on 2026-12-14 (runphi_manager 407f5ab with its
ZCU102 platform files), over TFTP+NFS:

- the board boots zcu102-jailhouse (6.1.70-rt21, PREEMPT_RT) with
  zcu102-kvm's `BOOT.BIN` on the card; the card is mounted on `/mnt/sd`;
  `uart1-cells` holds UART1 open from boot; the root Linux has 3.2 GB
- `jailhouse_start.sh -o` enables the ZCU102 root cell (CPUs 0-3, rCPUs 0-1,
  FPGA regions 0-2 with no design) with the SMMU, the XMPU unit, the virtual
  PCI host (`0001:00:01.0`, `0001:00:02.0`) and `ivshmem-net` (`eth1`,
  `eth2`); the XMPU is set for each cell and removed with it, and reset at
  `jailhouse disable`
- `bm_demo.sh`: `gic-demo` on CPU 0 (timer jitter 0.86-1.84 us), `rpu0-demo`
  on R5 core 0, `rpu1-latency` on R5 core 1, all three at once, their output
  on UART1; the cells destroyed, the cores back in the root cell
- `linux_demo.sh`: Linux on CPUs 2-3 (its console on UART1); the root cell
  pings it over the first ivshmem-net link, `eth1` (192.0.2.1 to 192.0.2.10)
- runPHI (containerd, `ctr`): at the same time two gic-demo cells with
  network on CPUs 0 and 1 (64 MB of the pool each, 00:01.0 with IRQ 141 and
  00:02.0 with IRQ 142), the FreeRTOS demo on R5 core 0 (core 0's region;
  its `"net": "yes"` ignored with a warning, no ivshmem device; run to
  "Successfully ran FreeRTOS Hello World Example") and `rpu1-latency` on R5
  core 1, each core chosen from its ELF; no cell has a UART interrupt; a
  gic-demo cell without network (no ivshmem device, no interrupt); an
  ordinary container through runc. Refused, with nothing left behind: a
  third R5 program for core 0 ("R5 core 0 is not free"), a non-ELF R5
  program, 300 MB of memory, `os_var` `linux`, a container named like a
  cell made by hand (that cell left running). Stopping the containers gives
  every resource back to `state.toml`
- `jailhouse disable` releases every CPU and both R5 cores
- `cyclictest -m -p 95 -i 1000 -D 15 -t 4 -a 0-3` on the idle root Linux
  (Jailhouse disabled): max 10-13 us

## Known issues

- No FPGA design: the Omnivisor's FPGA regions and soft cores (PicoRV32, VS
  controller) are not available on the ZCU102.
