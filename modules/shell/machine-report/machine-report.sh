#!/usr/bin/env bash
# Machine report: the machine you are logged into, at a glance. Edit freely.

# Character widths, not bytes: the box needs a UTF-8 locale even when the session has none.
export LC_ALL=C.UTF-8

# --- Configuration -------------------------------------------------------------

report_org="JEIANG"
report_title="MACHINE REPORT"

max_name_len=13
min_data_len=20
max_data_len=44

# 16-color ANSI, dropped when the output is not a terminal or NO_COLOR is set.
if [[ -t 1 && -z ${NO_COLOR:-} && ${TERM:-dumb} != dumb ]]; then
  reset=$'\e[0m'
  bold=$'\e[1m'
  dim=$'\e[2m'
  border=$'\e[2;36m'
  label=$'\e[1;34m'
  good=$'\e[32m'
  warn=$'\e[33m'
  bad=$'\e[1;31m'
else
  reset=""
  bold=""
  dim=""
  border=""
  label=""
  good=""
  warn=""
  bad=""
fi

# --- Box drawing ---------------------------------------------------------------

repeat_char() { # char count
  local char=$1 count=$2 out="" i
  for ((i = 0; i < count; i++)); do
    out+=$char
  done
  printf '%s' "$out"
}

visible_len() { # string
  local plain
  plain=$(printf '%s' "$1" | sed 's/\x1b\[[0-9;]*m//g')
  printf '%s' "${#plain}"
}

max_length() { # strings...
  local max_len=$min_data_len str len
  for str in "$@"; do
    len=${#str}
    if ((len > max_len)); then
      max_len=$len
    fi
  done
  if ((max_len > max_data_len)); then
    max_len=$max_data_len
  fi
  printf '%s' "$max_len"
}

set_current_len() {
  current_len=$(max_length \
    "$report_org" \
    "$report_title" \
    "$os_name" \
    "$os_kernel" \
    "$net_hostname" \
    "$net_machine_ip" \
    "$net_client_ip" \
    "$net_user" \
    "$cpu_model" \
    "$cpu_cores vCPU(s) / $cpu_sockets Socket(s)" \
    "$cpu_hypervisor" \
    "$cpu_freq" \
    "$disk_summary" \
    "$mem_summary" \
    "$sys_uptime")
}

print_edge() { # top|columns|bottom|middle
  local left middle right
  case ${1:-middle} in
  top) left="┌" middle="┬" right="┐" ;;
  columns) left="├" middle="┬" right="┤" ;;
  bottom) left="└" middle="┴" right="┘" ;;
  *) left="├" middle="┼" right="┤" ;;
  esac
  printf '%s\n' "$border$left$(repeat_char "─" $((max_name_len + 2)))$middle$(repeat_char "─" $((current_len + 2)))$right$reset"
}

print_centered() { # text [color]
  local content=$1 color=${2:-} width=$((max_name_len + current_len + 5))
  local length=${#content}
  local padding_left=$(((width - length) / 2))
  local padding_right=$((width - length - padding_left))
  local pad_left pad_right
  printf -v pad_left '%*s' "$padding_left" ""
  printf -v pad_right '%*s' "$padding_right" ""
  printf '%s\n' "$border│$reset$pad_left$color$content$reset$pad_right$border│$reset"
}

print_row() { # name data
  local name=$1 data=$2 name_cell data_cell length padding
  if ((${#name} > max_name_len)); then
    name="${name:0:max_name_len-3}..."
  fi
  printf -v name_cell '%-*s' "$max_name_len" "$name"

  length=${#data}
  if [[ $data == *$'\e'* ]]; then
    length=$(visible_len "$data")
  fi
  if ((length > current_len)); then
    data="${data:0:current_len-3}..."
    length=$current_len
  fi
  padding=$((current_len - length))
  printf -v data_cell '%s%*s' "$data" "$padding" ""

  printf '%s\n' "$border│$reset $label$name_cell$reset $border│$reset $data_cell $border│$reset"
}

bar_graph() { # used total
  local used=$1 total=$2 percent fill fill_count graph="" i
  percent=$(awk -v used="$used" -v total="$total" 'BEGIN { printf "%d", (total > 0 ? used / total * 100 : 0) }')
  fill_count=$((percent * current_len / 100))
  if ((fill_count > current_len)); then
    fill_count=$current_len
  fi

  fill=$good
  if ((percent >= 85)); then
    fill=$bad
  elif ((percent >= 60)); then
    fill=$warn
  fi

  for ((i = 0; i < fill_count; i++)); do
    graph+="█"
  done
  graph="$fill$graph$reset$dim"
  for ((i = fill_count; i < current_len; i++)); do
    graph+="░"
  done
  printf '%s%s' "$graph" "$reset"
}

percent_color() { # percent
  if (($1 >= 85)); then
    printf '%s' "$bad"
  elif (($1 >= 60)); then
    printf '%s' "$warn"
  else
    printf '%s' "$good"
  fi
}

# --- Operating system ----------------------------------------------------------

os_release() {
  awk -F= -v key="$1" '$1 == key { sub(/^"/, "", $2); sub(/"$/, "", $2); print $2; exit }' /etc/os-release
}

os_name=$(os_release PRETTY_NAME)
os_kernel=$(uname -srm)

# --- Network -------------------------------------------------------------------

net_user=${USER:-$(id -un)}

net_hostname=$(hostname -f 2>/dev/null || true)
if [[ -z $net_hostname ]]; then
  net_hostname=$(uname -n)
fi

net_machine_ip=$(ip -o -4 addr show scope global 2>/dev/null | awk '$2 !~ /^(lo|docker|br-|veth|virbr|cni|flannel)/ { split($4, part, "/"); print part[1]; exit }' || true)
if [[ -z $net_machine_ip ]]; then
  net_machine_ip=$(ip -o -6 addr show scope global 2>/dev/null | awk '$2 !~ /^(lo|docker|br-|veth|virbr|cni|flannel)/ { split($4, part, "/"); print part[1]; exit }' || true)
fi
if [[ -z $net_machine_ip ]]; then
  net_machine_ip="No IP found"
fi

net_client_ip=${SSH_CLIENT:-}
net_client_ip=${net_client_ip%% *}
if [[ -z $net_client_ip ]]; then
  net_client_ip=$(who am i 2>/dev/null | awk '{ print $NF }' | tr -d '()')
fi
if [[ -z $net_client_ip ]]; then
  net_client_ip="Local session"
fi

# --- CPU -----------------------------------------------------------------------

lscpu_info=$(lscpu)

cpu_model=$(awk -F: '/^Model name/ { sub(/^ +/, "", $2); print $2; exit }' <<<"$lscpu_info")
cpu_hypervisor=$(awk -F: '/^Hypervisor vendor/ { sub(/^ +/, "", $2); print $2; exit }' <<<"$lscpu_info")
cpu_sockets=$(awk -F: '/^Socket\(s\)/ { sub(/^ +/, "", $2); print $2; exit }' <<<"$lscpu_info")
cpu_cores=$(nproc --all)
cpu_freq=$(awk -F: '/^cpu MHz/ { printf "%.2f", $2 / 1000; exit }' /proc/cpuinfo)

if [[ -z $cpu_hypervisor ]]; then
  cpu_hypervisor="Bare Metal"
fi
if [[ -z $cpu_sockets ]]; then
  cpu_sockets=1
fi
if [[ -n $cpu_freq ]]; then
  cpu_freq="$cpu_freq GHz"
else
  cpu_freq="Unknown"
fi

read -r load_1 load_5 load_15 _ </proc/loadavg

# --- Memory --------------------------------------------------------------------

read -r mem_total_kb mem_available_kb <<<"$(awk '/^MemTotal:/ { total=$2 } /^MemAvailable:/ { available=$2 } END { print total + 0, available + 0 }' /proc/meminfo)"
mem_used_kb=$((mem_total_kb - mem_available_kb))
mem_used_gib=$(awk -v kb="$mem_used_kb" 'BEGIN { printf "%.1f", kb / 1048576 }')
mem_total_gib=$(awk -v kb="$mem_total_kb" 'BEGIN { printf "%.1f", kb / 1048576 }')
mem_percent=$(awk -v used="$mem_used_kb" -v total="$mem_total_kb" 'BEGIN { printf "%d", (total > 0 ? used / total * 100 : 0) }')
mem_summary="$mem_used_gib/$mem_total_gib GiB [$mem_percent%]"

# --- Disk ----------------------------------------------------------------------

read -r disk_used_mib disk_total_mib disk_percent <<<"$(df -m / | awk 'NR == 2 { printf "%d %d %d", $3, $2, ($2 > 0 ? $3 * 100 / $2 : 0) }')"
disk_used_gib=$(awk -v mib="$disk_used_mib" 'BEGIN { printf "%.1f", mib / 1024 }')
disk_total_gib=$(awk -v mib="$disk_total_mib" 'BEGIN { printf "%.1f", mib / 1024 }')
disk_summary="$disk_used_gib/$disk_total_gib GiB [$disk_percent%]"

# --- Uptime --------------------------------------------------------------------

read -r uptime_seconds _ </proc/uptime
uptime_seconds=${uptime_seconds%.*}
uptime_days=$((uptime_seconds / 86400))
uptime_hours=$((uptime_seconds % 86400 / 3600))
uptime_minutes=$((uptime_seconds % 3600 / 60))
if ((uptime_days > 0)); then
  sys_uptime="${uptime_days}d ${uptime_hours}h ${uptime_minutes}m"
elif ((uptime_hours > 0)); then
  sys_uptime="${uptime_hours}h ${uptime_minutes}m"
else
  sys_uptime="${uptime_minutes}m"
fi

# --- Report --------------------------------------------------------------------

set_current_len

load_1_bar=$(bar_graph "$load_1" "$cpu_cores")
load_5_bar=$(bar_graph "$load_5" "$cpu_cores")
load_15_bar=$(bar_graph "$load_15" "$cpu_cores")
mem_bar=$(bar_graph "$mem_used_kb" "$mem_total_kb")
disk_bar=$(bar_graph "$disk_used_mib" "$disk_total_mib")
mem_row="$(percent_color "$mem_percent")$mem_summary$reset"
disk_row="$(percent_color "$disk_percent")$disk_summary$reset"

print_edge top
print_centered "$report_org" "$bold"
print_centered "$report_title" "$dim"
print_edge columns
print_row "OS" "$os_name"
print_row "KERNEL" "$os_kernel"
print_edge middle
print_row "HOSTNAME" "$net_hostname"
print_row "MACHINE IP" "$net_machine_ip"
print_row "CLIENT IP" "$net_client_ip"
print_row "USER" "$net_user"
print_edge middle
print_row "PROCESSOR" "$cpu_model"
print_row "CORES" "$cpu_cores vCPU(s) / $cpu_sockets Socket(s)"
print_row "HYPERVISOR" "$cpu_hypervisor"
print_row "CPU FREQ" "$cpu_freq"
print_row "LOAD  1m" "$load_1_bar"
print_row "LOAD  5m" "$load_5_bar"
print_row "LOAD 15m" "$load_15_bar"
print_edge middle
print_row "VOLUME" "$disk_row"
print_row "DISK USAGE" "$disk_bar"
print_edge middle
print_row "MEMORY" "$mem_row"
print_row "USAGE" "$mem_bar"
print_edge middle
print_row "UPTIME" "$sys_uptime"
print_edge bottom
