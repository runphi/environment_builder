#---------------------------------------------------------------
# boot_select.cmd - network boot entry of the @TARGET@ board, for its SD card
#
# Template: scripts/remote/switch_backend.sh -t <target> -g <file> fills in
# the @...@ fields and compiles it. On the SD card's FAT partition it is the
# boot script of the network boot mode (on the Kria, boot_tftp.scr, which
# /root/boot_mode.sh tftp copies over boot.scr).
#
# It fetches <board>.scr from the TFTP server and runs it. On the server,
# switch_backend.sh -t @TARGET@ [-n <board>] -b <backend> makes <board>.scr a
# link to @TARGET@-<backend>/boot.scr, the network boot script of that
# environment, so the server selects the environment (the backend) that the
# board boots. <board> is @BOARD@, or, for a target with several boards, the
# board named in board.txt on the same FAT partition (board=<name>,
# ipaddr=<address>; prepare_sd_card.sh -n writes it), which also gives the
# board's address; the environment's script finds both in board/ipaddr.
# Without the server or without a selection, it runs boot_sd.scr from the
# same FAT partition, the board's own system, if there is one.
#---------------------------------------------------------------

setenv board       @BOARD@
setenv ipaddr      @IP@
setenv serverip    @SERVER_IP@
setenv gatewayip   @GATEWAY_IP@
setenv netmask     @NETMASK@

# Where the selected script goes: away from what the boot scripts of the
# environments load (kernels, Xen, DTBs, isolargs.txt).
setenv select_addr @SCRIPT_ADDR@

# Which board, if the card says
if test -n "${devtype}"; then
	if load ${devtype} ${devnum}:${distro_bootpart} ${select_addr} board.txt; then
		env import -t -r ${select_addr} ${filesize} board ipaddr
	fi
fi

echo "------------------------------------------------------------"
echo "TFTP: ${serverip}:${board}.scr, the environment the server selects for ${board} (${ipaddr})"
if tftpboot ${select_addr} ${board}.scr; then
	source ${select_addr}
fi

echo "------------------------------------------------------------"
echo "No ${board}.scr from ${serverip}: running boot_sd.scr from the SD card"
if test -n "${devtype}"; then
	if load ${devtype} ${devnum}:${distro_bootpart} ${select_addr} boot_sd.scr; then
		source ${select_addr}
	fi
fi
# (no apostrophes in the messages: U-Boot's parser rejects them)
echo "boot_sd.scr failed or is missing: back to the distro boot of U-Boot"
