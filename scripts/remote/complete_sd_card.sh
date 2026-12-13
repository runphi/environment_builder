#!/bin/bash
# Complete the SD card of a running board with the system of <target>-<backend>,
# over ssh, from the build machine: the card of a board written with
# prepare_sd_card.sh -f (firmware only), or one whose system is out of date.
# The board must run over TFTP+NFS, not from the card.
#
#   FAT partition (label <TARGET>BOOT): Image, system.dtb, boot_sd.scr,
#     boot_tftp.scr, and boot.scr = boot_tftp.scr (network boot; boot_mode.sh
#     on the board switches to boot_sd.scr); board.txt, for a target with
#     boards (BOARDS): the board's name and IP, as prepare_sd_card.sh -n
#     writes it. BOOT.BIN, the
#     board's firmware, is replaced only with -F: a firmware that does not
#     boot can only be fixed by taking the card out.
#   ext4 partition (label <target>root): the rootfs, the buildroot tarball plus
#     the install overlay (root-owned, without group/other write permission,
#     as setup_nfs_rootfs.sh makes the NFS root). The previous system on the
#     partition is removed first; /runphi, the board's local data (Docker,
#     LVM), stays.
#
# The card's rootfs gets the ssh host keys of the board's NFS root (the
# running system's /etc/dropbear), so that the board presents the same keys
# in both boot modes (scripts/common/host_keys.sh).
#
# Every file of the FAT partition is compared with its source after writing,
# read back from the card (the board's page cache is dropped first: a write
# that the card lost would otherwise still read back from memory).

usage() {
  echo -e "Usage: $0 \r\n \
  This script completes the SD card of a running <target> board (booted over TFTP+NFS)\r\n \
  with the system of <target>-<backend>, over ssh:\r\n \
    [-n <board> a target with several boards (BOARDS): which board (default: the first)]\r\n \
    [-F also replace BOOT.BIN, the board's firmware]\r\n \
    [-y do not ask for confirmation]\r\n \
    [-t <target>]\r\n \
    [-b <backend>]\r\n \
    [-h help]" 1>&2
  exit 1
}

# DIRECTORIES
current_dir=$(dirname -- "$(readlink -f -- "$0")")
script_dir=$(dirname "${current_dir}")
source "${script_dir}"/common/common.sh

FIRMWARE=0
ASSUME_YES=0
while getopts "n:Fyt:b:h" o; do
  case "${o}" in
  n)
    export BOARD=${OPTARG}
    ;;
  F)
    FIRMWARE=1
    ;;
  y)
    ASSUME_YES=1
    ;;
  t)
    TARGET=${OPTARG}
    ;;
  b)
    BACKEND=${OPTARG}
    ;;
  *)
    usage
    ;;
  esac
done
shift $((OPTIND - 1))

# Set the Environment
source "${script_dir}"/common/set_environment.sh "${TARGET}" "${BACKEND}"

BOOT_LABEL=${TARGET^^}BOOT
ROOT_LABEL=${TARGET}root
REMOTE="${USER:-root}@${IP}"
rsh() { ssh -o BatchMode=yes ${SSH_ARGS} "${REMOTE}" "$@"; }

ROOTFS_TAR="${rootfs_dir}/rootfs.tar"
FAT_FILES=("${boot_dir}/Image" "${boot_dir}/system.dtb" "${boot_dir}/boot_sd.scr" "${boot_dir}/boot_tftp.scr")
[[ ${FIRMWARE} -eq 1 ]] && FAT_FILES+=("${boot_dir}/BOOT.BIN")
work=$(mktemp -d)
trap 'rm -rf "${work}"' EXIT
if [[ ${#BOARDS[@]} -gt 0 ]]; then
  printf 'board=%s\nipaddr=%s\n' "${board_name}" "${IP}" >"${work}/board.txt"
  FAT_FILES+=("${work}/board.txt")
fi
for f in "${ROOTFS_TAR}" "${FAT_FILES[@]}"; do
  if [[ ! -f "${f}" ]]; then
    echo "ERROR: ${f} not found"
    exit 1
  fi
done

# The board: up, running over NFS, with both partitions of its card
root_fs=$(rsh "awk '\$2 == \"/\" { print \$3 }' /proc/mounts") || {
  echo "ERROR: ${REMOTE} does not answer"
  exit 1
}
if [[ "${root_fs}" != nfs* ]]; then
  echo "ERROR: ${REMOTE} runs from ${root_fs}, not over NFS: boot it over TFTP+NFS first"
  exit 1
fi
boot_part=$(rsh "findfs LABEL=${BOOT_LABEL}" 2>/dev/null)
root_part=$(rsh "findfs LABEL=${ROOT_LABEL}" 2>/dev/null)
if [[ -z "${boot_part}" || -z "${root_part}" ]]; then
  echo "ERROR: ${REMOTE} has no partitions labeled ${BOOT_LABEL} and ${ROOT_LABEL} (prepare_sd_card.sh)"
  exit 1
fi

echo "Board:  ${board_name} (${REMOTE}), running over NFS"
echo "  ${boot_part}: FAT ${BOOT_LABEL}: $(for f in "${FAT_FILES[@]}"; do basename "${f}"; done | xargs), boot.scr = boot_tftp.scr"
echo "  ${root_part}: ext4 ${ROOT_LABEL}: ${ROOTFS_TAR#"${project_dir}/"} + ${install_dir#"${project_dir}/"}, the board's host keys"
if [[ ${ASSUME_YES} -eq 0 ]]; then
  read -r -p "Overwrite these files of the card? (y/n): " answer
  [[ "${answer,,}" =~ ^y(es)?$ ]] || exit 1
fi

# The mount point of a partition of the board, mounting it if needed:
# board_mount <device> <fallback mount point>
board_mount() {
  rsh "m=\$(awk -v d=$1 '\$1 == d { print \$2; exit }' /proc/mounts)
       if [ -z \"\$m\" ]; then mkdir -p $2 && mount $1 $2 && m=$2; fi
       echo \"\$m\""
}

# ---------- FAT ----------
boot_mnt=$(board_mount "${boot_part}" /tmp/complete_sd.boot)
[[ -n "${boot_mnt}" ]] || {
  echo "ERROR: cannot mount ${boot_part} on the board"
  exit 1
}
for f in "${FAT_FILES[@]}"; do
  name=$(basename "${f}")
  rsh "cat > '${boot_mnt}/${name}.new' && mv '${boot_mnt}/${name}.new' '${boot_mnt}/${name}'" <"${f}" || {
    echo "ERROR: writing ${name} failed"
    exit 1
  }
done
rsh "cp '${boot_mnt}/boot_tftp.scr' '${boot_mnt}/boot.scr' && sync && echo 3 > /proc/sys/vm/drop_caches" || exit 1
for f in "${FAT_FILES[@]}" "${boot_dir}/boot_tftp.scr:boot.scr"; do
  src=${f%%:*}
  name=$(basename "${f##*:}")
  [[ "${f}" == *:* ]] || name=$(basename "${src}")
  if [[ "$(md5sum <"${src}" | cut -d' ' -f1)" != "$(rsh "md5sum < '${boot_mnt}/${name}'" | cut -d' ' -f1)" ]]; then
    echo "ERROR: ${name} on the card differs from ${src}"
    exit 1
  fi
done
echo "  written and verified: $(rsh "ls '${boot_mnt}'" | xargs)"
[[ "${boot_mnt}" == /tmp/complete_sd.boot ]] && rsh "umount ${boot_mnt}"

# ---------- ext4 ----------
root_mnt=$(board_mount "${root_part}" /tmp/complete_sd.root)
[[ -n "${root_mnt}" ]] || {
  echo "ERROR: cannot mount ${root_part} on the board"
  exit 1
}
echo "Extracting the rootfs into ${root_part} (${root_mnt}) ..."
# The previous system goes first: what the build no longer has would stay, and
# tar cannot put the tarball's /etc/dropbear link over the directory of host
# keys that an earlier run left there.
rsh "cd '${root_mnt}' && for e in * .[!.]* ..?*; do
       case \"\$e\" in runphi | lost+found) ;;
         *) if [ -e \"\$e\" ] || [ -L \"\$e\" ]; then rm -rf \"\$e\" || exit 1; fi ;;
       esac
     done" || {
  echo "ERROR: removing the previous system from ${root_part} failed"
  exit 1
}
# (the board's tar is BusyBox's: as root it restores owners and permissions)
rsh "tar -xf - -C '${root_mnt}' --numeric-owner" <"${ROOTFS_TAR}" || {
  echo "ERROR: extracting the rootfs failed"
  exit 1
}
if [[ -d "${install_dir}" ]]; then
  tar -C "${install_dir}" --owner=0 --group=0 --numeric-owner --mode=go-w -cf - . |
    rsh "tar -xf - -C '${root_mnt}' --numeric-owner" || {
    echo "ERROR: applying the install overlay failed"
    exit 1
  }
fi
# The board's host keys (the NFS root's), in place of the link to /var/run
rsh "set -e; d='${root_mnt}/etc/dropbear'
     if [ -L \"\$d\" ]; then rm -f \"\$d\"; fi
     mkdir -p \"\$d\" '${root_mnt}/runphi'
     for k in /etc/dropbear/dropbear_*_host_key; do [ -f \"\$k\" ] && cp -p \"\$k\" \"\$d/\"; done
     sync
     echo \"  host keys: \$(ls \"\$d\" | xargs)\"
     echo \"  ${root_part}: \$(df -h '${root_mnt}' | awk 'NR == 2 { print \$3 \" used of \" \$2 }')\"" || {
  echo "ERROR: copying the host keys failed"
  exit 1
}
[[ "${root_mnt}" == /tmp/complete_sd.root ]] && rsh "umount ${root_mnt}"

echo ""
echo "SD card of ${board_name} complete: boot_mode.sh sd on the board boots ${TARGET}-${BACKEND} from it"
