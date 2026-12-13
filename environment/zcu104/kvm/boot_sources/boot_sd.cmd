#---------------------------------------------------------------
# boot_sd.cmd - ZCU104 / KVM: kernel, DTB and rootfs from the SD card
#
# The SD card's FAT partition holds the kernel and DTB of
# tftpboot/zcu104-kvm/, and its ext4 partition a copy of the NFS rootfs, so this
# boots the same zcu104-kvm system without the network. Built with
# scripts/compile/bootscr_compile.sh -t zcu104 -b kvm -c sd (boot_sd.scr), it
# goes on the FAT partition; /root/boot_mode.sh sd copies it over boot.scr.
# The board's address comes from board.txt on the same partition
# (prepare_sd_card.sh -n <board>), as in TFTP+NFS boot.
#---------------------------------------------------------------

setenv gatewayip  192.168.100.254
setenv netmask    255.255.255.0
setenv kernel_addr 0x00200000
setenv fdt_addr    0x20000000
setenv isoenv_addr 0x10000000
setenv boardenv_addr 0x10100000
setenv baseargs "earlycon clk_ignore_unused console=ttyPS0,115200"

# Distro boot sets devtype/devnum/distro_bootpart; by hand it is mmc 0:1.
if test -z "${devtype}"; then
	setenv devtype mmc
	setenv devnum 0
	setenv distro_bootpart 1
fi

# (always: U-Boot's own environment has a "board" variable, "zynqmp")
if load ${devtype} ${devnum}:${distro_bootpart} ${boardenv_addr} board.txt; then
	env import -t -r ${boardenv_addr} ${filesize} board ipaddr
fi
setenv ipargs ""
if test -n "${ipaddr}"; then
	setenv ipargs "ip=${ipaddr}::${gatewayip}:${netmask}:${board}:eth0:off"
fi

# isolargs.txt: see boot_tftp.cmd and /root/boot_mode.sh
setenv isolargs ""
if load ${devtype} ${devnum}:${distro_bootpart} ${isoenv_addr} isolargs.txt; then
	env import -t -r ${isoenv_addr} ${filesize} isolargs
fi
echo "board: ${board} (${ipaddr}), isolargs: ${isolargs}"

setenv rootuuid ""
part uuid ${devtype} ${devnum}:2 rootuuid
echo "------------------------------------------------------------"
echo "SD: ${devtype} ${devnum}:${distro_bootpart} -> kernel ${kernel_addr}, dtb ${fdt_addr}, root PARTUUID=${rootuuid}"
if load ${devtype} ${devnum}:${distro_bootpart} ${kernel_addr} Image; then
	if load ${devtype} ${devnum}:${distro_bootpart} ${fdt_addr} system.dtb; then
		if test -n "${rootuuid}"; then
			fdt addr ${fdt_addr}
			fdt resize 0x10000
			setenv bootargs "${baseargs} ${isolargs} root=PARTUUID=${rootuuid} rw rootwait ${ipargs}"
			echo "------------------------------------------------------------"
			booti ${kernel_addr} - ${fdt_addr}
		fi
	fi
fi
echo "SD boot failed (Image, system.dtb or the second partition missing?)"
