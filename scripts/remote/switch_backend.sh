#!/bin/bash

usage() {
  echo -e "Usage: $0 \r\n \
  This script selects the environment (the backend) that a <target> board boots over TFTP+NFS.\r\n \
  Run it where tftpboot/ is served (the TFTP and NFS server, default is 192.168.100.45):\r\n \
  it makes tftpboot/<board>.scr a link to <target>-<backend>/boot.scr, which the board's\r\n \
  SD card fetches at every boot (its boot script is boot_select.cmd, see -g). <board> is\r\n \
  the target itself, or with several boards of a target (BOARDS) the one that -n names.\r\n \
  Selecting also gives the environment's NFS root the board's ssh host keys, those of\r\n \
  the target's other environments (scripts/common/host_keys.sh), so ssh knows the board.\r\n \
    [-t <target>]\r\n \
    [-n <board> one of the boards of <target> (BOARDS); default: the first, or the target]\r\n \
    [-b <backend> select <target>-<backend> from the next boot on]\r\n \
    [-r reboot the board now (ssh to the IP of the environment)]\r\n \
    [-l list the environments of <target> and the selected one (the default)]\r\n \
    [-g <file> write the SD card's boot script for <target> (boot_select.cmd, compiled)]\r\n \
    [-h help]\r\n \
  -g takes the board's name and IP from the environment configurations of <target> (a board's\r\n \
  SD card can override both with board.txt, prepare_sd_card.sh -n), and the\r\n \
  server, the gateway and the netmask from BOOT_SERVER_IP, BOOT_GATEWAY_IP and\r\n \
  BOOT_NETMASK (default 192.168.100.45, 192.168.100.254, 255.255.255.0)." 1>&2
  exit 1
}

# DIRECTORIES
current_dir=$(dirname -- "$(readlink -f -- "$0")")
script_dir=$(dirname "${current_dir}")
source "${script_dir}"/common/common.sh
source "${script_dir}"/common/host_keys.sh

SELECT=""
REBOOT=0
LIST=0
GENERATE=""
while getopts "t:n:b:rlg:h" o; do
  case "${o}" in
  t)
    TARGET=${OPTARG}
    ;;
  n)
    export BOARD=${OPTARG}
    ;;
  b)
    SELECT=${OPTARG}
    ;;
  r)
    REBOOT=1
    ;;
  l)
    LIST=1
    ;;
  g)
    GENERATE=${OPTARG}
    ;;
  h)
    usage
    ;;
  *)
    usage
    ;;
  esac
done
shift $((OPTIND - 1))

if [[ -z "${TARGET}" ]]; then
  echo "ERROR: no target (-t)"
  usage
fi
[[ -z "${SELECT}${GENERATE}" && ${REBOOT} -eq 0 ]] && LIST=1

tftp_root=${TFTP_BOOT_ROOT:-${project_dir}/tftpboot}

# The environments of the target, from environments.txt
mapfile -t environments < <(grep -x "${TARGET}-[^ ]*" "${ENVIRONMENTS_LIST}")
if [[ ${#environments[@]} -eq 0 ]]; then
  echo "ERROR: no environment of target ${TARGET} in ${ENVIRONMENTS_LIST}"
  exit 1
fi

# env_board <environment>: "<board> <IP>" of the board (BOARD, -n) in that
# environment's configuration (set_environment.sh), or its error
env_board() {
  (source "${script_dir}"/common/set_environment.sh "${TARGET}" "${1#"${TARGET}"-}" >/dev/null 2>&1 &&
    echo "${board_name} ${IP}") ||
    (source "${script_dir}"/common/set_environment.sh "${TARGET}" "${1#"${TARGET}"-}" 2>&1 | grep ERROR)
}

# The board: its name names its selection, tftpboot/<board>.scr. Taken from
# the environments that list the target's boards (BOARDS) if any do, so that
# an environment not yet updated for several boards does not decide it.
board_line=""
for e in $(grep -l '^BOARDS=' $(printf "${environment_dir}/../environment_cfgs/%s.sh " "${environments[@]}") 2>/dev/null |
  xargs -r -n1 basename | sed 's/\.sh$//') "${environments[@]}"; do
  board_line=$(env_board "${e}")
  break
done
if [[ "${board_line}" == ERROR* ]]; then
  echo "${board_line}"
  exit 1
fi
board=${board_line%% *}
link="${tftp_root}/${board}.scr"

# The environment that ${link} points to, or ""
selected() {
  local dest
  dest=$(readlink "${link}" 2>/dev/null) || return 0
  dest=${dest%/boot.scr}
  echo "${dest##*/}"
}

# config_value <environment> <variable>: a variable of environment_cfgs/<environment>.sh
config_value() {
  (source "${environment_dir}/../environment_cfgs/$1.sh" >/dev/null 2>&1 && eval echo "\${$2}")
}

if [[ -n "${GENERATE}" ]]; then
  # One static address per board: every environment of the target must agree
  board_ip=""
  for e in "${environments[@]}"; do
    ip=$(env_board "${e}")
    # an environment that does not know this board cannot be selected for it
    [[ "${ip}" == ERROR* || "${ip%% *}" != "${board}" ]] && continue
    ip=${ip##* }
    if [[ -n "${board_ip}" && "${ip}" != "${board_ip}" ]]; then
      echo "ERROR: the environments of ${TARGET} have different IPs for ${board} (${board_ip}, ${ip} in ${e})"
      exit 1
    fi
    board_ip=${ip}
  done
  cmd=$(mktemp)
  sed -e "s/@TARGET@/${TARGET}/g" \
    -e "s/@BOARD@/${board}/g" \
    -e "s/@IP@/${board_ip}/" \
    -e "s/@SERVER_IP@/${BOOT_SERVER_IP:-192.168.100.45}/" \
    -e "s/@GATEWAY_IP@/${BOOT_GATEWAY_IP:-192.168.100.254}/" \
    -e "s/@NETMASK@/${BOOT_NETMASK:-255.255.255.0}/" \
    -e "s/@SCRIPT_ADDR@/${BOOT_SCRIPT_ADDR:-0x30000000}/" \
    "${current_dir}/boot_select.cmd" >"${cmd}"
  mkimage -A arm64 -T script -C none -n "${TARGET} boot_select" -d "${cmd}" "${GENERATE}" >/dev/null
  status=$?
  rm -f "${cmd}"
  if [[ ${status} -ne 0 ]]; then
    echo "ERROR: mkimage failed"
    exit 1
  fi
  echo "SD card boot script for ${TARGET} (board ${board}, ${board_ip}): ${GENERATE}"
fi

if [[ -n "${SELECT}" ]]; then
  env="${TARGET}-${SELECT}"
  if ! printf '%s\n' "${environments[@]}" | grep -qx "${env}"; then
    echo "ERROR: ${env} is not an environment (${environments[*]})"
    exit 1
  fi
  if [[ ! -f "${tftp_root}/${env}/boot.scr" ]]; then
    echo "ERROR: ${tftp_root}/${env}/boot.scr not found (bootscr_compile.sh, then copy it there)"
    exit 1
  fi
  # The NFS root of the environment: populated and exported?
  check=$(env_board "${env}")
  if [[ "${check}" == ERROR* ]]; then
    echo "${check}"
    exit 1
  fi
  source "${script_dir}"/common/set_environment.sh "${TARGET}" "${SELECT}" >/dev/null
  nfs_root="${nfs_rootfs_dir}"
  if [[ ! -e "${nfs_root}/bin/busybox" ]]; then
    echo -e "${warn}WARNING: ${nfs_root} is not populated (setup_nfs_rootfs.sh)${norm}"
  fi
  if command -v exportfs >/dev/null 2>&1 && [[ $(id -u) -eq 0 ]]; then
    exportfs | grep -q "^${nfs_root}\([[:space:]]\|$\)" ||
      echo -e "${warn}WARNING: ${nfs_root} is not exported (/etc/exports, exportfs -r)${norm}"
  fi
  # The board presents the same ssh host keys in every environment: copy the
  # types this NFS root lacks from the other environments (host_keys.sh)
  export HOST_KEYS_BOARD=${board}
  if [[ $(id -u) -eq 0 ]]; then
    install_board_host_keys "${TARGET}" "${SELECT}"
  else
    other=$(host_key_source "${TARGET}" "${SELECT}")
    [[ -n "${other}" && -n "$(host_keys_differ "${TARGET}" "${SELECT}" "${other}")" ]] &&
      echo -e "${warn}WARNING: ${env} has other ssh host keys than ${TARGET}-${other}${norm}"
  fi
  ln -sfn "${env}/boot.scr" "${link}" || exit 1
  echo "${board} boots ${env} from the next boot on (${link} -> ${env}/boot.scr)"
fi

if [[ ${LIST} -eq 1 ]]; then
  current=$(selected)
  echo "Environments of ${TARGET}, selection of ${board} (${link}):"
  for e in "${environments[@]}"; do
    mark=" "
    [[ "${e}" == "${current}" ]] && mark="*"
    if [[ -f "${tftp_root}/${e}/boot.scr" ]]; then
      echo "  ${mark} ${e}"
    else
      echo "  ${mark} ${e} (no ${e}/boot.scr: not selectable)"
    fi
  done
  [[ -z "${current}" ]] && echo "  none selected: the board boots from its SD card"
fi

if [[ ${REBOOT} -eq 1 ]]; then
  env=$(selected)
  if [[ -z "${env}" ]]; then
    echo "ERROR: nothing selected for ${board}, not rebooting"
    exit 1
  fi
  ip=$(env_board "${env}")
  ip=${ip##* }
  user=$(config_value "${env}" USER)
  ssh_args=$(config_value "${env}" SSH_ARGS)
  echo "Rebooting ${user:-root}@${ip} ..."
  # Detached, so that ssh returns before the connection drops
  if ! ssh -o ConnectTimeout=10 ${ssh_args} "${user:-root}@${ip}" 'nohup sh -c "sleep 1; reboot" >/dev/null 2>&1 &'; then
    echo "The board did not answer: power-cycle it, the selection applies at its next boot"
    exit 1
  fi
fi

exit 0
