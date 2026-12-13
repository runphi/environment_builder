# ZCU104 + Jailhouse (Omnivisor) Environment Setup

`zcu104-jailhouse` turns the ZCU104 into a Jailhouse host for the runPHI
`backend_jailhouse`, which runs containers as Jailhouse cells on the
Cortex-A53 cores (APU) and, through the Omnivisor, on the Cortex-R5 cores
(RPU). It is [kr260-jailhouse](../../kr260/jailhouse/SETUP.md)'s system
(linux-xlnx 6.1 LTS with the Jailhouse enabling patches and PREEMPT_RT,
Buildroot 2026.08.1, the Omnivisor fork of Jailhouse) with the board setup of
[zcu104-kvm](../kvm/SETUP.md): two boards, TFTP+NFS boot from
192.168.100.45, Docker and containerd on the SD card, zcu104-kvm on the SD
card as the fallback.

| Component | Built | Notes |
|---|---|---|
| Firmware (FSBL, PMUFW, TF-A, U-Boot) | no | zcu104-kvm's `BOOT.BIN` on the SD card: its BL31 is already the Omnivisor's TF-A fork |
| Linux (`xlnx_rebase_v6.1_LTS`, 6.1.70) | yes | kr260-jailhouse's: `jailhouse_zcu104_isolcpu_kernel_defconfig`, PREEMPT_RT, patches `jailhouse_enable`, `omnivisor`, `preempt_rt`, `omnv_fpga_rproc` |
| Buildroot 2026.08.1 | yes | `jailhouse_zcu104_buildroot_defconfig`: kr260-jailhouse's with the hostname `zcu104` and this overlay |
| Jailhouse (Omnivisor fork, `628a02d8`) | yes | kr260-jailhouse's fixes, the ZCU104 root cell and an SGI fix, see [Jailhouse](#jailhouse) |
| runPHI (`backend_jailhouse`) | from runphi_manager | `install/root/runphi`, kr260-jailhouse's binary (the same Buildroot toolchain) |
| FPGA design | none | the Omnivisor has no DFX design for the ZCU104: no FPGA soft cores |
| KVM, Xen | no | Jailhouse owns EL2 |

Access as for zcu104-kvm: `ssh root@<the board's address>`. The board's
USB-UART has the PS UARTs: UART0 (interface 1, 115200) is U-Boot's, Linux's
(`ttyPS0`) and the hypervisor's console; UART1 (interface 2, 115200) is the
cells' (the demo cells and runPHI's), see `S27uart1-cells` below.

## Firmware

zcu104-kvm's (see its [Firmware](../kvm/SETUP.md#firmware)): the Omnivisor
needs its TF-A fork, `DanieleOttaviano/arm-trusted-firmware` `6fca8a86e`
(two SMCs, `0x8400ff04` and `0x8400ff05`, that read and write the registers
BL31 maps, which the hypervisor uses to program the XMPU and the QoS
registers), and zcu104-kvm builds `BOOT.BIN` with it for all the ZCU104's
environments. Nothing to build or flash here.

## Two boards

As zcu104-kvm ([Two boards](../kvm/SETUP.md#two-boards)): `BOARDS` in
`environment_cfgs/zcu104-jailhouse.sh`, `board.txt` on each SD card, an NFS
root `output/rootfs/<board>` and a selection `tftpboot/<board>.scr` per board,
optionally `tftpboot/<board>.env` (`bootfixup`).

## What the configuration contains

### Kernel, rootfs

kr260-jailhouse's (kria-jailhouse's): the 6.1.70 kernel with the same patches
and defconfig, which has the ZCU104's drivers too (GEM3 and its DP83867 PHY,
the I2C GPIO expanders and mux, the SD controller), the same Buildroot
rootfs.

### Jailhouse

The fork's newest commit (`628a02d8`), with `config_omnv.h`, as
kr260-jailhouse. Patches (`custom_build/jailhouse/patch/omnv/`, see its
README): kria-jailhouse's three (pyjailhouse, the KV260 Linux demo cell's
ivshmem links, the results of the root cell's firmware calls),
kr260-jailhouse's 0005 (the GICv2 routing of an SPI given to a cell without
CPUs) and:

- `0004-configs-zcu104-omnv-...`: the fork's ZCU104 root cell
  (`zynqmp-zcu104-omnv.c`) is an old one, which the fork no longer
  maintains: no R5 devices, no FPGA settings, the hypervisor at 0x6f000000
  and the ivshmem regions at 0x50400000, where no DT reserves them, and one
  RAM region over the whole 2 GB, the hypervisor's memory included. Now it
  is the KV260 root cell (`zynqmp-kv260-omnv.c`, the maintained one, which
  the demo cells and runPHI's platform files follow) with the ZCU104's
  differences: the debug console on UART0, no RAM at 0x800000000 (the
  ZCU104 has 2 GB, at 0), no FPGA base design (an empty name, which the
  driver skips), the name `ZynqMP-ZCU104`. The hypervisor is at 0x7f000000
  with 16 MB: the ZCU104's DT has no PMU firmware region at 0x7ff00000,
  unlike the K26 SOM's.
- `0006-arm-gic-v2-do-not-drop-SGIs-from-different-senders`: the fix of the
  ZCU104's earlier Jailhouse environment (2026-08). An SGI from a second CPU
  with the ID of one already in a list register was dropped as a duplicate,
  while GICv2 keeps an SGI pending per source CPU: a Linux cell lost wakeup
  IPIs and stalled in RCU. Now only an SGI from the same sender is merged;
  the patch also counts, and reports in rate-limited warnings, the
  interrupts that are still dropped. The code is not the ZCU104's: every
  GICv2 board of the fork has it.

The fork's own ZCU104 demo cells follow its old root cell. The KV260 demo
cells (`zynqmp-kv260-APU-`, `-RPU0-`, `-RPU1-inmate-demo`,
`zynqmp-kv260-linux-demo`) only use low DDR, the R5 cores and UART1, which
the ZCU104 has too, and the ZCU104 root cell has the KV260's layout: the
scripts use them. The RISC-V and VS-Classic cells need the KV260's DFX
design.

### Boot sources

- `system_omnv.dts`: linux-xlnx 6.1's DT of the ZCU104
  (`zynqmp-zcu104-revC.dts`, compiled with symbols as the kernel does and
  decompiled) with kr260-jailhouse's Omnivisor additions, which refer to the
  base's nodes by path: the reserved memory (`jailhouse@7e000000` 32 MB,
  `rproc@3ed00000` 128 MB and `rproc@3ad00000` 64 MB for the R5 cores,
  `runphi@4f000000` 256 MB for runPHI's A53 cells, `cell@46d00000` for the
  Linux demo cell, `other@70000000`), the R5 TCMs, the R5 remoteproc
  (`rf5ss@ff9a0000`, with explicit phandles for the Jailhouse driver) and its
  IPI mailboxes. No FPGA regions (no design).
- `boot_tftp.cmd`: zcu104-kvm's, with the kernel and the DTB from
  `tftpboot/zcu104-jailhouse/` and the NFS root
  `output/rootfs/<board>` (the board's name and address from `board.txt`,
  its extras from `<board>.env`, TFTP blocks of 1468 bytes); if a TFTP fetch
  fails, zcu104-kvm from the SD card.

### Board setup (`install/` overlay)

kr260-jailhouse's (Docker's store in `/mnt/sd/runphi-jailhouse/docker`,
containerd's in `/mnt/sd/runphi-jailhouse/containerd`, `S91containerd`,
`jailhouse_path.sh`, the demo binaries and scripts, `root/runphi`) with
zcu104-kvm's ZCU104 files (the SD card by label and `S28mnt-sd`, no address
in `etc/network/interfaces`, the kernel's `ip=`, `boot_mode.sh`,
`.profile`), and:

- `etc/init.d/S27uart1-cells`: keeps `ttyPS1` (UART1) open, 115200 8N1, raw
  and without echo. The cells print on UART1 (the KV260's console, whose
  layout the root cell has) and poll it, without setting it up. On the
  KV260 the console's getty keeps it running; on the ZCU104 nothing opens
  `ttyPS1`, and the Linux driver turns the UART's transmitter on when the
  port is opened and off when it is closed, so the cells' output stayed in
  its FIFO. Linux reads (and discards) what arrives on UART1.

The scripts in `root/scripts_jailhouse_zcu104/`:
`jailhouse_start.sh` enables `zynqmp-zcu104-omnv.cell` (the fork has no other
ZCU104 root cell; `-o` is accepted), `bm_demo.sh` runs the KV260 demo cells on
APU, RPU0, RPU1, `linux_demo.sh` the KV260 Linux demo cell.
`root/non_rootcell/linux/Image` is this environment's kernel.

## Build

As kr260-jailhouse, with `build_environment.sh` (Linux, Buildroot,
Jailhouse; no firmware):

```sh
./scripts/build_environment.sh -t zcu104 -b jailhouse
./scripts/compile/dts_compile.sh -t zcu104 -b jailhouse
./scripts/compile/bootscr_compile.sh -t zcu104 -b jailhouse
cp environment/zcu104/jailhouse/output/boot/{system.dtb,boot.scr} tftpboot/zcu104-jailhouse/
cp tftpboot/zcu104-jailhouse/Image environment/zcu104/jailhouse/install/root/non_rootcell/linux/Image
```

On the server, for each board:

```sh
./scripts/remote/setup_nfs_rootfs.sh -t zcu104 -b jailhouse -n zcu104a
echo '/root/runphi/environment_builder/environment/zcu104/jailhouse/output/rootfs/zcu104a *(rw,sync,no_root_squash,no_subtree_check)' >> /etc/exports
exportfs -r
./scripts/remote/switch_backend.sh -t zcu104 -n zcu104a -b jailhouse -r
```

Then load the Jailhouse tree and runPHI's files on the running board:

```sh
./scripts/remote/load_components_to_remote.sh -t zcu104 -n zcu104a -b jailhouse -j -r -p <runphi_manager>
```

(runphi_manager's `zcu104_platform_info.toml` and `zcu104_state.toml`: the
same as `kr260_*`, the root cell having the KV260's layout.)

## Jailhouse, the Omnivisor and runPHI

As on the KR260 (kr260-jailhouse's SETUP.md), with the ZCU104 root cell:

```sh
~/scripts_jailhouse_zcu104/jailhouse_setup/jailhouse_start.sh -o   # zynqmp-zcu104-omnv.cell
jailhouse cell list      # ZynqMP-ZCU104: CPUs 0-3, rCPUs 0-1
~/scripts_jailhouse_zcu104/demos/bm_demo.sh APU gic-demo
~/scripts_jailhouse_zcu104/demos/bm_demo.sh RPU0 demo
~/scripts_jailhouse_zcu104/demos/bm_demo.sh RPU1 latency
```

The cells print on UART1. The Linux demo cell's two ivshmem-net links are the
root cell's `eth1` and `eth2` (`eth0` is the PS Ethernet port):

```sh
ip addr add 192.0.2.1/24 dev eth1; ip link set eth1 up
~/scripts_jailhouse_zcu104/demos/linux_demo.sh ip=192.0.2.10::192.0.2.1:255.255.255.0::eth0:off
ping 192.0.2.10
```

runPHI (containerd and `ctr`, `/root/target/switch_to_runphi.sh`) works as
on the KR260: A53 cells in `runphi@4f000000`, R5 cells on the core whose DDR
their ELF is linked into, ivshmem links with IRQs 141 and 142, no ivshmem
link for an R5 container, no UART interrupt for the cells (they share UART1
and poll it).

## Tests

Tested on a ZCU104 (zcu104b) on 2026-12-13 (runphi_manager 0fafbf2 with
its ZCU104 platform files), over TFTP+NFS:

- the board boots zcu104-jailhouse (6.1.70-rt21, PREEMPT_RT) with
  zcu104-kvm's `BOOT.BIN` on the card; the card is mounted on `/mnt/sd`;
  `uart1-cells` holds UART1 open from boot
- `jailhouse_start.sh -o` enables the ZCU104 root cell (CPUs 0-3, rCPUs 0-1,
  FPGA regions 0-2 with no design) with the SMMU, the XMPU unit, the virtual
  PCI host and `ivshmem-net` (`eth1`, `eth2`); the XMPU is set for each cell
  and removed with it, and reset at `jailhouse disable`
- `bm_demo.sh`: `gic-demo` on CPU 0 (timer jitter 0.85-2.0 us), `rpu0-demo`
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
- the SGI fix (patch 0006) reported one merged SGI over the whole session,
  from the same sender (the hardware merges those too)
- `jailhouse disable` releases every CPU and both R5 cores
- `cyclictest -m -p 95 -i 1000 -D 15 -t 4 -a 0-3` on the idle root Linux
  (Jailhouse disabled): max 10-11 us

## Known issues

- No FPGA design: the Omnivisor's FPGA regions and soft cores (PicoRV32, VS
  controller) are not available on the ZCU104. The ZCU104's earlier
  environment had PicoRV32 bitstreams for an older version of the fork, not
  for its current DFX flow.
- zcu104-kvm's known issues (a board that does not start when switched on, a
  board whose I2C bus does not answer) apply to this environment too.
