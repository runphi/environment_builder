#---------------------------------------------------------------
# boot_tftp.cmd - ZCU104 / Jailhouse: TFTP kernel+DTB, NFS-root rootfs
#
# Build with scripts/compile/bootscr_compile.sh -t zcu104 -b jailhouse
# (boot.scr), then copy it to tftpboot/zcu104-jailhouse/. The SD card's boot
# script (scripts/remote/boot_select.cmd) fetches <board>.scr from the server,
# which scripts/remote/switch_backend.sh -t zcu104 -n <board> -b jailhouse
# points here; /root/boot_mode.sh chooses between that network boot and
# boot_sd.scr (zcu104-kvm on the SD card).
#
# Several ZCU104 boards share this script and the kernel: each board's SD
# card has board.txt on its FAT partition (prepare_sd_card.sh -n <board>):
#   board=<name>       its NFS root is output/rootfs/<name>
#   ipaddr=<address>   its static address
# boot_select.cmd has read it already; this script reads it again (so it also
# works when started otherwise, e.g. by hand from the U-Boot prompt):
#   setenv serverip 192.168.100.45; setenv ipaddr <the board's address>
#   tftpboot 0x30000000 zcu104-jailhouse/boot.scr; source 0x30000000
#
# Per-board extras, on the server: <board>.env next to <board>.scr (optional,
# "name=value" lines), e.g. bootfixup=<U-Boot commands>, run on the DT before
# booting (fdt rm/set ...): a workaround for one board's hardware that the
# others do not need, changed without touching its SD card.
#
# If TFTP or the DTB fetch fails this boots zcu104-kvm from the SD card, so
# the board stays bootable when the network path is unavailable.
#
# The network is the ZCU104's only Ethernet port, PS GEM3
# (ethernet@ff0e0000): eth0 in U-Boot and in Linux.
#---------------------------------------------------------------

# ---------- network parameters ----------
# TFTP blocks that fit in one Ethernet frame (MTU 1500): with U-Boot's default
# 4096-byte blocks every block is three IP fragments, and a board that loses
# one waits for a retransmission (on a ZCU102 that made a kernel take forever).
setenv tftpblocksize 1468
# Static, the board's address from board.txt. There is no DHCP server.
setenv serverip   192.168.100.45          # TFTP + NFS server
setenv gatewayip  192.168.100.254
setenv netmask    255.255.255.0

# ---------- where to put things in RAM ----------
# The kernel low, the DTB above it; the small files from the SD card between.
setenv kernel_addr 0x00200000
setenv fdt_addr    0x20000000
setenv isoenv_addr 0x10000000
setenv boardenv_addr 0x10100000

# ---------- kernel command line ----------
# Jailhouse needs nothing here: U-Boot enters Linux at EL2 (no KVM in this
# kernel), and the DTB (system_omnv.dts) reserves jailhouse@7e000000 for the
# hypervisor. The CPUs of the cells are taken offline by jailhouse cell
# create; isolargs.txt (boot_mode.sh iso) can isolate CPUs in addition. The
# console is UART0.
setenv baseargs "earlycon clk_ignore_unused console=ttyPS0,115200"

# ---------- the SD card's FAT partition ----------
# Distro boot sets devtype/devnum/distro_bootpart when it runs the SD card's
# script. Started by hand: mmc 0, partition 1. Used for board.txt,
# isolargs.txt and the fallback below.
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

# ---------- CPU isolation ----------
# isolargs (isolcpus=, nohz_full=, ...) comes from isolargs.txt on the SD
# card's FAT partition, one line "isolargs=...", which /root/boot_mode.sh
# iso <cpus> writes and "iso off" removes. Without the file the kernel gets
# no isolation arguments. Read in both boot modes, so the isolation does not
# change when switching between SD and TFTP+NFS.
setenv isolargs ""
if load ${devtype} ${devnum}:${distro_bootpart} ${isoenv_addr} isolargs.txt; then
	env import -t -r ${isoenv_addr} ${filesize} isolargs
fi
echo "isolargs: ${isolargs}"

# The kernel configures eth0 with the board's address (ip=), in both boot
# modes: the root filesystem has no address of its own.
setenv ipargs ""
if test -n "${ipaddr}"; then
	setenv ipargs "ip=${ipaddr}::${gatewayip}:${netmask}:${board}:eth0:off"
fi

# The board's extras from the server (see the header)
setenv bootfixup ""
if test -n "${board}" && test -n "${ipaddr}"; then
	if tftpboot ${boardenv_addr} ${board}.env; then
		env import -t -r ${boardenv_addr} ${filesize} bootfixup
		echo "${board}.env: bootfixup=${bootfixup}"
	fi
fi

setenv tftppath zcu104-jailhouse
setenv nfspath  /root/runphi/environment_builder/environment/zcu104/jailhouse/output/rootfs/${board}

if test -n "${board}" && test -n "${ipaddr}"; then
	echo "------------------------------------------------------------"
	echo "TFTP: ${serverip}:${tftppath} -> kernel ${kernel_addr}, dtb ${fdt_addr}"
	if tftpboot ${kernel_addr} ${tftppath}/Image; then
		if tftpboot ${fdt_addr} ${tftppath}/system.dtb; then
			fdt addr ${fdt_addr}
			fdt resize 0x10000
			if test -n "${bootfixup}"; then
				run bootfixup
			fi
			setenv bootargs "${baseargs} ${isolargs} root=/dev/nfs rw nfsroot=${serverip}:${nfspath},tcp,nfsvers=3 ${ipargs} rootwait"
			echo "NFS root: ${serverip}:${nfspath}"
			echo "------------------------------------------------------------"
			booti ${kernel_addr} - ${fdt_addr}
		else
			echo "TFTP: DTB fetch failed"
		fi
	else
		echo "TFTP: kernel fetch failed"
	fi
else
	echo "No board name or address (board.txt on the SD card): no network boot"
fi

# ---------- fallback: boot from the SD card ----------
# zcu104-kvm's system on the SD card, as its boot_sd.cmd boots it: the root is
# the card's second partition, found by its PARTUUID.
echo "------------------------------------------------------------"
echo "Falling back to SD card boot ..."
if load ${devtype} ${devnum}:${distro_bootpart} ${kernel_addr} Image; then
	if load ${devtype} ${devnum}:${distro_bootpart} ${fdt_addr} system.dtb; then
		if part uuid ${devtype} ${devnum}:2 rootuuid; then
			fdt addr ${fdt_addr}
			fdt resize 0x10000
			if test -n "${bootfixup}"; then
				run bootfixup
			fi
			setenv bootargs "${baseargs} ${isolargs} root=PARTUUID=${rootuuid} rw rootwait ${ipargs}"
			booti ${kernel_addr} - ${fdt_addr}
		fi
	fi
fi

echo "No boot path succeeded; resetting in 5s ..."
sleep 5
reset
