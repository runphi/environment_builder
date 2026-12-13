#---------------------------------------------------------------
# boot_tftp.cmd - ZCU104 / Xen: Xen, Dom0's kernel and the DTB over TFTP,
# Dom0's root filesystem over NFS
#
# Build with scripts/compile/bootscr_compile.sh -t zcu104 -b xen (boot.scr),
# then copy it to tftpboot/zcu104-xen/. The SD card's boot script
# (scripts/remote/boot_select.cmd) fetches <board>.scr from the server, which
# scripts/remote/switch_backend.sh -t zcu104 -n <board> -b xen points here.
#
# Several ZCU104 boards share this script, Xen and Dom0's kernel: each board's
# SD card has board.txt on its FAT partition (board=<name>, ipaddr=<address>,
# prepare_sd_card.sh -n <board>), and its NFS root is output/rootfs/<name>.
# Per-board extras come from <board>.env on the server (bootfixup=<U-Boot
# commands run on the DT before booting), as in zcu104-kvm.
#
# If a TFTP fetch fails this boots zcu104-kvm from the SD card (as its
# boot_sd.cmd does), so the board stays bootable without the server.
#
# The network is the ZCU104's only Ethernet port, PS GEM3: eth0 in Dom0.
#---------------------------------------------------------------

# ---------- network parameters ----------
# TFTP blocks that fit in one Ethernet frame (MTU 1500): with U-Boot's default
# 4096-byte blocks every block is three IP fragments, and a board that loses
# one waits for a retransmission (on a ZCU102 that made a kernel take forever).
setenv tftpblocksize 1468
setenv serverip   192.168.100.45          # TFTP + NFS server
setenv gatewayip  192.168.100.254
setenv netmask    255.255.255.0

# ---------- where to put things in RAM ----------
# Dom0's kernel where zcu104-kvm loads its kernel, Xen above it, the DTB where
# zcu104-kvm puts it. Xen copies Dom0's kernel into Dom0's memory and frees
# these areas.
setenv dom0_addr  0x00200000
setenv xen_addr   0x0c000000
setenv fdt_addr   0x20000000
setenv isoenv_addr 0x10000000
setenv boardenv_addr 0x10100000

# ---------- Xen's command line ----------
# console=dtuart dtuart=serial0: Xen's console is the UART of the alias
#   serial0 (serial@ff000000, UART0, the board's console); Xen keeps it for
#   itself, Dom0's console is hvc0.
# dom0_mem=1024M: Dom0's memory, mapped 1:1 onto RAM (the SMMU is disabled in
#   the DTB); the rest of the 2 GB is for the domains.
# dom0_max_vcpus=1 dom0_vcpus_pin: Dom0 has one vCPU, pinned to CPU 0, so
#   runPHI's domains have CPUs 1-3 to themselves (backend_xen reserves the
#   CPUs that Dom0's vCPUs are pinned to).
# vwfi=native: a vCPU's WFI does not trap to Xen (lower interrupt latency for
#   the domains).
setenv xenargs "console=dtuart dtuart=serial0 dom0_mem=1024M dom0_max_vcpus=1 dom0_vcpus_pin vwfi=native"

# ---------- the SD card's FAT partition ----------
# Distro boot sets devtype/devnum/distro_bootpart when it runs the SD card's
# script. Started by hand: mmc 0, partition 1.
if test -z "${devtype}"; then
	setenv devtype mmc
	setenv devnum 0
	setenv distro_bootpart 1
fi

# ---------- which board ----------
# (always: U-Boot's own environment has a "board" variable, "zynqmp")
if load ${devtype} ${devnum}:${distro_bootpart} ${boardenv_addr} board.txt; then
	env import -t -r ${boardenv_addr} ${filesize} board ipaddr
fi
echo "board: ${board} (${ipaddr})"

# The board's extras from the server (see the header)
setenv bootfixup ""
if test -n "${board}" && test -n "${ipaddr}"; then
	if tftpboot ${boardenv_addr} ${board}.env; then
		env import -t -r ${boardenv_addr} ${filesize} bootfixup
		echo "${board}.env: bootfixup=${bootfixup}"
	fi
fi

setenv tftppath zcu104-xen
setenv nfspath  /root/runphi/environment_builder/environment/zcu104/xen/output/rootfs/${board}

# ---------- boot ----------
# /chosen gets Xen's boot modules as Xen's ImageBuilder writes them: Xen's
# command line in xen,xen-bootargs, Dom0's kernel in a multiboot,kernel node,
# Dom0's command line in xen,dom0-bootargs. fdt_high leaves the DTB where it
# is, and bootargs is cleared: Xen does not read it when xen,xen-bootargs is
# there.
if test -n "${board}" && test -n "${ipaddr}"; then
	echo "------------------------------------------------------------"
	echo "TFTP: ${serverip}:${tftppath} -> xen ${xen_addr}, Dom0 kernel ${dom0_addr}, dtb ${fdt_addr}"
	if tftpboot ${xen_addr} ${tftppath}/xen; then
		if tftpboot ${dom0_addr} ${tftppath}/Image; then
			setenv dom0_size 0x${filesize}
			if tftpboot ${fdt_addr} ${tftppath}/system.dtb; then
				fdt addr ${fdt_addr}
				fdt resize 0x10000
				if test -n "${bootfixup}"; then
					run bootfixup
				fi
				fdt set /chosen \#address-cells <0x2>
				fdt set /chosen \#size-cells <0x2>
				fdt set /chosen xen,xen-bootargs "${xenargs}"
				fdt mknod /chosen dom0
				fdt set /chosen/dom0 compatible "multiboot,kernel" "multiboot,module"
				fdt set /chosen/dom0 reg <0x0 ${dom0_addr} 0x0 ${dom0_size}>
				fdt set /chosen xen,dom0-bootargs "console=hvc0 earlycon=xenboot clk_ignore_unused root=/dev/nfs rw nfsroot=${serverip}:${nfspath},tcp,nfsvers=3 ip=${ipaddr}::${gatewayip}:${netmask}:${board}:eth0:off rootwait"
				setenv fdt_high 0xffffffffffffffff
				setenv bootargs
				echo "Xen: ${xenargs}"
				echo "Dom0: ${dom0_size} bytes, NFS root ${serverip}:${nfspath}"
				echo "------------------------------------------------------------"
				booti ${xen_addr} - ${fdt_addr}
			else
				echo "TFTP: DTB fetch failed"
			fi
		else
			echo "TFTP: Dom0 kernel fetch failed"
		fi
	else
		echo "TFTP: xen fetch failed"
	fi
else
	echo "No board name or address (board.txt on the SD card): no network boot"
fi

# ---------- fallback: zcu104-kvm from the SD card ----------
# As zcu104-kvm's boot_sd.cmd: its CPU isolation (isolargs.txt), the board's
# address, the root on the card's second partition, by its PARTUUID.
echo "------------------------------------------------------------"
echo "Falling back to zcu104-kvm on the SD card ..."
setenv kernel_addr 0x00200000
setenv isolargs ""
if load ${devtype} ${devnum}:${distro_bootpart} ${isoenv_addr} isolargs.txt; then
	env import -t -r ${isoenv_addr} ${filesize} isolargs
fi
setenv ipargs ""
if test -n "${ipaddr}"; then
	setenv ipargs "ip=${ipaddr}::${gatewayip}:${netmask}:${board}:eth0:off"
fi
if load ${devtype} ${devnum}:${distro_bootpart} ${kernel_addr} Image; then
	if load ${devtype} ${devnum}:${distro_bootpart} ${fdt_addr} system.dtb; then
		if part uuid ${devtype} ${devnum}:2 rootuuid; then
			fdt addr ${fdt_addr}
			fdt resize 0x10000
			if test -n "${bootfixup}"; then
				run bootfixup
			fi
			setenv bootargs "earlycon clk_ignore_unused console=ttyPS0,115200 ${isolargs} root=PARTUUID=${rootuuid} rw rootwait ${ipargs}"
			booti ${kernel_addr} - ${fdt_addr}
		fi
	fi
fi

echo "No boot path succeeded; resetting in 5s ..."
sleep 5
reset
