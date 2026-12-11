#!/usr/bin/env bash
#
# gor-monitor.sh — graficzny monitor systemu w terminalu
#
# Pokazuje: procesor (ogólnie i per rdzeń), pamięć RAM/Swap, dyski,
# temperatury, sieć i najaktywniejsze procesy. Wszystko w bashu,
# bez twardych zależności (sensors/lsblk/ip są opcjonalne).
#
# Użycie:
#   ./gor-monitor.sh                 # tryb live, odświeżanie 1 s
#   ./gor-monitor.sh -i 2            # co 2 sekundy
#   ./gor-monitor.sh --once          # jedna klatka i wyjście
#   ./gor-monitor.sh --no-color      # bez kolorów
#   ./gor-monitor.sh -h              # pomoc
#
# Klawisze (tryb live): q — wyjście, p — pauza, +/- — interwał
#
set -u
shopt -s extglob

VERSION="1.0"

# ------------------------------------------------------------------ opcje ---
INTERVAL=1.0
ONCE=0
COLOR=1
PAUSED=0
LIVE=0

usage() {
    cat <<EOF
gor-monitor.sh v${VERSION} — monitor systemu w terminalu

Użycie: ./gor-monitor.sh [opcje]

Opcje:
  -i, --interval SEK   odświeżanie w sekundach (domyślnie 1, min 0.5)
      --once           wypisz jedną klatkę i zakończ
      --no-color       wyłącz kolory
  -h, --help           ta pomoc

Klawisze w trybie live:
  q                    wyjście
  p                    pauza / wznowienie
  + / -                zwiększ / zmniejsz interwał
EOF
}

while (($#)); do
    case "$1" in
        -i|--interval)
            [[ ${2:-} ]] || { echo "Błąd: brak wartości dla $1" >&2; exit 1; }
            INTERVAL=$2; shift 2 ;;
        --once)     ONCE=1; shift ;;
        --no-color) COLOR=0; shift ;;
        -h|--help)  usage; exit 0 ;;
        *) echo "Nieznana opcja: $1" >&2; usage >&2; exit 1 ;;
    esac
done

[[ $INTERVAL =~ ^[0-9]+([.][0-9]+)?$ ]] || { echo "Błąd: zły interwał: $INTERVAL" >&2; exit 1; }
awk -v i="$INTERVAL" 'BEGIN{exit !(i>=0.5)}' || { echo "Błąd: minimalny interwał to 0.5 s" >&2; exit 1; }

if ((COLOR)) && { [[ ! -t 1 ]] || [[ ${TERM:-dumb} == dumb ]]; }; then
    COLOR=0
fi

export LC_NUMERIC=C   # kropka dziesiętna w printf; LC_CTYPE zostaje (UTF-8)

# ramki i polskie znaki liczymy w znakach — wymuś UTF-8, jeśli locale tego nie robi
case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in
    *UTF-8*|*utf8*|*UTF8*) ;;
    *) unset LC_ALL; export LC_ALL=C.UTF-8 ;;
esac

# ---------------------------------------------------------------- kolory ---
if ((COLOR)); then
    RST=$'\e[0m'; BOLD=$'\e[1m'; DIM=$'\e[2m'
    RED=$'\e[31m'; GRN=$'\e[32m'; YEL=$'\e[33m'
    BLU=$'\e[34m'; MAG=$'\e[35m'; CYN=$'\e[36m'
    WHT=$'\e[97m'; GRY=$'\e[90m'
else
    RST=''; BOLD=''; DIM=''; RED=''; GRN=''; YEL=''
    BLU=''; MAG=''; CYN=''; WHT=''; GRY=''
fi

SPARK=(▁ ▂ ▃ ▄ ▅ ▆ ▇ █)   # tablica: indeksowanie działa niezależnie od locale

# --------------------------------------------------------------- pomocnicze ---
# Długość widoczna (bez sekwencji ANSI) → VLEN
vlen() {
    local s=$1
    s=${s//$'\e'\[*([0-9;])m/}
    VLEN=${#s}
}

# Kolor zależny od procentu: $1=pct, $2=próg ostrzegawczy, $3=próg krytyczny
grade() {
    local p=$1 w=${2:-70} c=${3:-90}
    if ((p >= c)); then GCOL=$RED
    elif ((p >= w)); then GCOL=$YEL
    else GCOL=$GRN
    fi
}

# Pasek postępu → REPLY (kolorowany)
make_bar() {
    local p=$1 w=${2:-20} f s e
    ((p < 0)) && p=0
    ((p > 100)) && p=100
    ((w < 1)) && w=1
    f=$((p * w / 100))
    ((f > w)) && f=w
    printf -v s '%*s' "$f" ''; s=${s// /█}
    printf -v e '%*s' "$((w - f))" ''; e=${e// /░}
    grade "$p"
    REPLY="${GCOL}${s}${RST}${GRY}${e}${RST}"
}

# Rozmiar w bajtach → "123G" / "1T" → HS
hsize() {
    local b=$1
    if ((b >= 1099511627776)); then HS="$((b / 1099511627776))T"
    elif ((b >= 1073741824)); then HS="$((b / 1073741824))G"
    elif ((b >= 1048576)); then HS="$((b / 1048576))M"
    elif ((b >= 1024)); then HS="$((b / 1024))K"
    else HS="${b}B"
    fi
}

# kB → "9.4" (GiB, jedno miejsce po kropce, bez zbędnego .0) → GS
gib() {
    local kb=$1 w d
    w=$((kb / 1048576)); d=$(( (kb % 1048576) * 10 / 1048576 ))
    if ((d == 0)); then GS="$w"; else GS="$w.$d"; fi
}

# Bajty/s → "1.2M/s" → RS
hrate() {
    local b=$1
    if ((b < 1024)); then RS="${b}B/s"
    elif ((b < 1048576)); then RS="$((b / 1024))K/s"
    elif ((b < 1073741824)); then RS="$((b / 1048576)).$(( (b % 1048576) * 10 / 1048576 ))M/s"
    else RS="$((b / 1073741824)).$(( (b % 1073741824) * 10 / 1073741824 ))G/s"
    fi
}

# Temperatura "30.0" → "30", "30.5" → "30.5"
ftemp() {
    local v=$1 ip fp
    [[ $v == *.* ]] || { printf '%s' "$v"; return; }
    ip=${v%%.*}; fp=${v#*.}; fp=${fp:0:1}
    if [[ $fp == 0 ]]; then printf '%s' "$ip"; else printf '%s.%s' "$ip" "$fp"; fi
}

# Skróć ścieżkę z lewej, zostawiając ostatnie znaki
shorten() {
    local s=$1 max=$2
    if ((${#s} > max)); then printf '…%s' "${s: -$((max - 1))}"; else printf '%s' "$s"; fi
}

# ------------------------------------------------------- wykrywanie narzędzi ---
HOST=$(cat /proc/sys/kernel/hostname 2>/dev/null || echo "?")
KERNEL=$(uname -r 2>/dev/null || echo "?")
NPROC=$(nproc 2>/dev/null || echo 1)
PHYS=$NPROC
if command -v lscpu >/dev/null 2>&1; then
    _c=$(LC_ALL=C lscpu 2>/dev/null | awk -F: '/^Core\(s\) per socket/{gsub(/ /,"",$2);print $2}')
    _s=$(LC_ALL=C lscpu 2>/dev/null | awk -F: '/^Socket\(s\)/{gsub(/ /,"",$2);print $2}')
    if [[ $_c =~ ^[0-9]+$ && $_s =~ ^[0-9]+$ ]]; then PHYS=$((_c * _s)); fi
else
    _c=$(awk -F: '/^cpu cores/{gsub(/ /,"",$2);print $2;exit}' /proc/cpuinfo 2>/dev/null)
    _s=$(awk -F: '/^physical id/{gsub(/ /,"",$2);print $2}' /proc/cpuinfo 2>/dev/null | sort -u | wc -l)
    if [[ $_c =~ ^[0-9]+$ && $_s =~ ^[0-9]+$ && $_s -gt 0 ]]; then PHYS=$((_c * _s)); fi
fi
CPU_MODEL=$(awk -F': ' '/^model name/{print $2; exit}' /proc/cpuinfo 2>/dev/null || echo "CPU")
[[ $CPU_MODEL ]] || CPU_MODEL="CPU"

HAS_SENSORS=0; command -v sensors >/dev/null 2>&1 && HAS_SENSORS=1
HAS_LSBLK=0;  command -v lsblk  >/dev/null 2>&1 && HAS_LSBLK=1
HAS_IP=0;      command -v ip     >/dev/null 2>&1 && HAS_IP=1

GPU_MODEL=""
if command -v lspci >/dev/null 2>&1; then
    GPU_MODEL=$(LC_ALL=C lspci 2>/dev/null | grep -Ei 'vga|3d|display' | head -n1 | sed 's/^[^:]*: //')
fi
HAS_GPU=0; [[ $GPU_MODEL ]] && HAS_GPU=1

# --------------------------------------------------------------- stan danych ---
CPU_N=0
CPU_PCT=0
declare -a CPU_USE=() CPU_PREV_T=() CPU_PREV_I=()
CPU_FIRST=1
CPU_FREQ="?"
CPU_TEMP="?"

RAM_PCT=0; SWAP_PCT=0
RAM_TOTAL_KB=0; RAM_USED_KB=0; RAM_FREE_KB=0
SWAP_TOTAL_KB=0; SWAP_USED_KB=0

declare -a TEMP_LABEL=() TEMP_VAL=()
GPU_POWER=""; GPU_FAN=""; GPU_TEMP="?"

declare -a DISKS=() PROCS=() NET=() NETR=()
declare -A NET_RX=() NET_TX=() NET_TS=()
NOW_NS=0

declare -a HIST_CPU=() HIST_RAM=()
HIST_MAX=60

UPTIME="?"; LOAD="0 0 0"; CLOCK="?"; DATESTR="?"

# ------------------------------------------------------------- kolektory ---
collect_cpu() {
    local line u n sy id wa hi si st t idle i
    local -a _t=() _i=()
    CPU_N=0

    while IFS= read -r line; do
        [[ $line == cpu* ]] || continue
        read -r _ u n sy id wa hi si st _ <<< "$line"
        t=$((u + n + sy + id + wa + hi + si + st))
        idle=$((id + wa))

        if [[ $line == "cpu "* ]]; then
            if ((CPU_FIRST)); then
                CPU_PCT=0
            else
                local dt=$((t - CPU_PREV_T[999])) di=$((idle - CPU_PREV_I[999]))
                if ((dt > 0)); then CPU_PCT=$(( (dt - di) * 100 / dt )); fi
                ((CPU_PCT < 0)) && CPU_PCT=0
                ((CPU_PCT > 100)) && CPU_PCT=100
            fi
            CPU_PREV_T[999]=$t
            CPU_PREV_I[999]=$idle
        else
            i=${line#cpu}; i=${i%% *}
            _t[i]=$t; _i[i]=$idle
            if ((CPU_FIRST)); then
                CPU_USE[i]=0
            else
                local pdt=$((t - ${CPU_PREV_T[i]:-0})) pdi=$((idle - ${CPU_PREV_I[i]:-0}))
                if ((pdt > 0)); then
                    CPU_USE[i]=$(( (pdt - pdi) * 100 / pdt ))
                    ((CPU_USE[i] < 0)) && CPU_USE[i]=0
                    ((CPU_USE[i] > 100)) && CPU_USE[i]=100
                else
                    CPU_USE[i]=0
                fi
            fi
            ((i + 1 > CPU_N)) && CPU_N=$((i + 1))
        fi
    done < /proc/stat

    local k
    for k in "${!_t[@]}"; do
        CPU_PREV_T[k]=${_t[k]}
        CPU_PREV_I[k]=${_i[k]}
    done
    CPU_FIRST=0

    # częstotliwość
    local f=/sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq
    if [[ -r $f ]]; then
        local khz; khz=$(<"$f")
        CPU_FREQ="$((khz / 1000000)).$(( (khz / 100000) % 10 ))"
    else
        local mhz; mhz=$(awk -F: '/^cpu MHz/{gsub(/ /,"",$2); print int($2); exit}' /proc/cpuinfo 2>/dev/null)
        if [[ $mhz =~ ^[0-9]+$ ]]; then CPU_FREQ="$((mhz / 1000)).$(( (mhz / 100) % 10 ))"; else CPU_FREQ="?"; fi
    fi

    # historia CPU
    HIST_CPU+=("$CPU_PCT")
    if ((${#HIST_CPU[@]} > HIST_MAX)); then HIST_CPU=("${HIST_CPU[@]: -HIST_MAX}"); fi
}

collect_mem() {
    local k v _ tot=0 avail=0 stot=0 sfree=0
    while read -r k v _; do
        case $k in
            MemTotal:)     tot=$v ;;
            MemAvailable:) avail=$v ;;
            MemFree:)      [[ $avail -eq 0 ]] && avail=$v ;;
            SwapTotal:)    stot=$v ;;
            SwapFree:)     sfree=$v ;;
        esac
    done < /proc/meminfo

    RAM_TOTAL_KB=$tot
    RAM_USED_KB=$((tot - avail)); ((RAM_USED_KB < 0)) && RAM_USED_KB=0
    RAM_FREE_KB=$avail
    ((tot > 0)) && RAM_PCT=$((RAM_USED_KB * 100 / tot)) || RAM_PCT=0

    SWAP_TOTAL_KB=$stot
    SWAP_USED_KB=$((stot - sfree)); ((SWAP_USED_KB < 0)) && SWAP_USED_KB=0
    ((stot > 0)) && SWAP_PCT=$((SWAP_USED_KB * 100 / stot)) || SWAP_PCT=0

    HIST_RAM+=("$RAM_PCT")
    if ((${#HIST_RAM[@]} > HIST_MAX)); then HIST_RAM=("${HIST_RAM[@]: -HIST_MAX}"); fi
}

add_temp() { TEMP_LABEL+=("$1"); TEMP_VAL+=("$2"); }

collect_temps() {
    TEMP_LABEL=(); TEMP_VAL=(); GPU_POWER=""; GPU_FAN=""; GPU_TEMP="?"; CPU_TEMP="?"
    local board_max="" has_board=0 has_cpu=0

    if ((HAS_SENSORS)); then
        local line adapter="" label rest val
        while IFS= read -r line; do
            [[ -z $line ]] && continue
            if [[ $line != *:* ]]; then adapter=$line; continue; fi
            [[ $line == Adapter:* ]] && continue
            label=${line%%:*}
            rest=${line#*:}

            case "$adapter" in
                amdgpu*)
                    [[ $label == PPT ]] && { [[ $rest =~ ([0-9]+([.][0-9]+)?) ]] && GPU_POWER=$(ftemp "${BASH_REMATCH[1]}"); continue; }
                    [[ $label == fan1 ]] && { [[ $rest =~ ([0-9]+) ]] && GPU_FAN=${BASH_REMATCH[1]}; continue; }
                    case $label in
                        edge)     add_temp "GPU" "$(extract_temp "$rest")" ;;
                        junction) add_temp "Hotspot" "$(extract_temp "$rest")" ;;
                        mem)      add_temp "VRAM" "$(extract_temp "$rest")" ;;
                    esac
                    ;;
                k10temp*|coretemp*)
                    case $label in
                        Tctl|Tdie|Package*) [[ $has_cpu -eq 0 ]] && add_temp "CPU" "$(extract_temp "$rest")" && has_cpu=1 ;;
                    esac
                    ;;
                nvme*)
                    [[ $label == Composite ]] && add_temp "NVMe" "$(extract_temp "$rest")"
                    ;;
                gigabyte_wmi*)
                    val=$(extract_temp "$rest")
                    if [[ $val =~ ^-?[0-9]+([.][0-9]+)?$ ]]; then
                        if ((has_board == 0)) || awk -v a="$val" -v b="$board_max" 'BEGIN{exit !(a>b)}'; then
                            board_max=$val
                        fi
                        has_board=1
                    fi
                    ;;
            esac
        done < <(LC_ALL=C sensors 2>/dev/null)
    else
        # fallback: /sys/class/hwmon
        local h name t v
        for h in /sys/class/hwmon/hwmon*; do
            [[ -r $h/name ]] || continue
            name=$(<"$h/name")
            case $name in
                k10temp)
                    [[ -r $h/temp1_input ]] && add_temp "CPU" "$(( $(<"$h/temp1_input") / 1000 ))"
                    ;;
                amdgpu)
                    [[ -r $h/temp1_input ]] && add_temp "GPU" "$(( $(<"$h/temp1_input") / 1000 ))"
                    ;;
                nvme)
                    [[ -r $h/temp1_input ]] && add_temp "NVMe" "$(( $(<"$h/temp1_input") / 1000 ))"
                    ;;
                gigabyte_wmi)
                    local m=-999
                    for t in "$h"/temp*_input; do
                        [[ -r $t ]] || continue
                        v=$(( $(<"$t") / 1000 ))
                        ((v > m)) && m=$v
                    done
                    if ((m > -999)); then board_max=$m; has_board=1; fi
                    ;;
            esac
        done
    fi

    ((has_board)) && add_temp "Płyta" "$board_max"

    sort_temps

    local i
    for i in "${!TEMP_LABEL[@]}"; do
        if [[ ${TEMP_LABEL[i]} == "CPU" ]]; then CPU_TEMP=${TEMP_VAL[i]}; fi
        if [[ ${TEMP_LABEL[i]} == "GPU" ]]; then GPU_TEMP=${TEMP_VAL[i]}; fi
    done
}

temp_prio() {
    case $1 in
        CPU) TP=1 ;; GPU) TP=2 ;; Hotspot) TP=3 ;; VRAM) TP=4 ;;
        NVMe) TP=5 ;; Płyta) TP=6 ;; *) TP=9 ;;
    esac
}

sort_temps() {
    local n=${#TEMP_LABEL[@]} i j tp1 tp2 tl tv
    ((n < 2)) && return
    for ((i = 0; i < n - 1; i++)); do
        for ((j = i + 1; j < n; j++)); do
            temp_prio "${TEMP_LABEL[i]}"; tp1=$TP
            temp_prio "${TEMP_LABEL[j]}"; tp2=$TP
            if ((tp2 < tp1)); then
                tl=${TEMP_LABEL[i]}; TEMP_LABEL[i]=${TEMP_LABEL[j]}; TEMP_LABEL[j]=$tl
                tv=${TEMP_VAL[i]};   TEMP_VAL[i]=${TEMP_VAL[j]};     TEMP_VAL[j]=$tv
            fi
        done
    done
}

extract_temp() {
    local s=$1
    if [[ $s =~ ([+-]?[0-9]+([.][0-9]+)?) ]]; then
        local v=${BASH_REMATCH[1]}
        v=${v#+}
        ftemp "$v"
    else
        printf '?'
    fi
}

collect_net() {
    NET=()
    if ((HAS_IP)); then
        local iface state ip _rest
        while read -r iface state ip _rest; do
            [[ $state == UP ]] || continue
            [[ $iface == lo ]] && continue
            [[ $ip == */* ]] && ip=${ip%%/*}
            NET+=("$iface|$ip")
        done < <(LC_ALL=C ip -4 -br addr show 2>/dev/null)
    fi

    # surowe liczniki z /proc/net/dev
    local line name vals rx tx
    while IFS= read -r line; do
        [[ $line == *:* ]] || continue
        name=${line%%:*}; name=${name// /}
        vals=${line#*:}
        read -r rx _ _ _ _ _ _ _ tx _ <<< "$vals"
        [[ $rx =~ ^[0-9]+$ ]] || continue
        _NET_RAW_RX[$name]=$rx
        _NET_RAW_TX[$name]=$tx
    done < /proc/net/dev

    # przelicz jeszcze raz na podstawie surowych liczników
    local i iface
    for i in "${!NET[@]}"; do
        iface=${NET[i]%%|*}
        if [[ -n ${_NET_RAW_RX[$iface]:-} ]]; then
            if [[ -n ${_NET_LAST_RX[$iface]:-} ]]; then
                local dt=$((NOW_NS - ${_NET_LAST_TS[$iface]:-NOW_NS}))
                if ((dt > 0)); then
                    NET_RX[$iface]=$(( (_NET_RAW_RX[$iface] - _NET_LAST_RX[$iface]) * 1000000000 / dt ))
                    NET_TX[$iface]=$(( (_NET_RAW_TX[$iface] - _NET_LAST_TX[$iface]) * 1000000000 / dt ))
                fi
            else
                NET_RX[$iface]=0; NET_TX[$iface]=0
            fi
            _NET_LAST_RX[$iface]=${_NET_RAW_RX[$iface]}
            _NET_LAST_TX[$iface]=${_NET_RAW_TX[$iface]}
            _NET_LAST_TS[$iface]=$NOW_NS
        fi
    done
}

declare -A _NET_RAW_RX=() _NET_RAW_TX=() _NET_LAST_RX=() _NET_LAST_TX=() _NET_LAST_TS=()

collect_disks() {
    DISKS=()
    ((HAS_LSBLK)) || return

    local line name fstype mount rota size model tb fb bs total free used pct disp media entry
    local -a others=()

    while IFS= read -r line; do
        [[ $line =~ ^NAME=\"([^\"]*)\" ]] || continue
        name=${BASH_REMATCH[1]}
        fstype=""; mount=""; rota="0"; model=""
        [[ $line =~ FSTYPE=\"([^\"]*)\" ]]     && fstype=${BASH_REMATCH[1]}
        [[ $line =~ MOUNTPOINT=\"([^\"]*)\" ]] && mount=${BASH_REMATCH[1]}
        [[ $line =~ ROTA=\"([^\"]*)\" ]]       && rota=${BASH_REMATCH[1]}
        [[ -z $mount ]] && continue
        [[ $fstype == squashfs || $fstype == tmpfs ]] && continue

        read -r tb fb bs < <(stat -f -c '%b %f %S' -- "$mount" 2>/dev/null) || continue
        [[ ${tb:-} =~ ^[0-9]+$ && ${fb:-} =~ ^[0-9]+$ && ${bs:-} =~ ^[0-9]+$ ]] || continue

        total=$((tb * bs)); free=$((fb * bs)); used=$((total - free))
        ((total > 0)) && pct=$((used * 100 / total)) || pct=0
        ((pct > 100)) && pct=100

        disp=$mount
        if [[ $mount == /media/*/* ]]; then disp=${mount#/media/*/}; fi
        [[ $mount == "/" ]] && disp="/"
        disp=$(shorten "$disp" 14)

        entry="$pct|$disp|${fstype:-?}|$used|$total|$free|${rota:-0}"
        if [[ $mount == "/" ]]; then
            DISKS=("$entry")
        else
            others+=("$entry")
        fi
    done < <(LC_ALL=C lsblk -P -o NAME,FSTYPE,MOUNTPOINT,SIZE,MODEL,ROTA 2>/dev/null)

    if ((${#others[@]})); then
        mapfile -t others < <(printf '%s\n' "${others[@]}" | LC_ALL=C sort -t'|' -k1,1nr)
        DISKS+=("${others[@]}")
    fi
}

collect_procs() {
    PROCS=()
    local pid ppid cpu mem comm
    while read -r pid ppid cpu mem comm; do
        [[ $pid =~ ^[0-9]+$ ]] || continue
        # pomiń własne procesy pomocnicze, żeby nie zaśmiecały TOP
        [[ $pid == "$$" || $ppid == "$$" ]] && continue
        case $comm in
            ps|awk|sed|grep|head|sort|cut|tr|wc|lsblk|sensors|ip|date|stat|uname|nproc|lscpu)
                continue ;;
        esac
        PROCS+=("$pid|$cpu|$mem|$comm")
    done < <(LC_ALL=C ps -eo pid=,ppid=,pcpu=,pmem=,comm= --sort=-pcpu 2>/dev/null | head -n 24)
}

collect_sys() {
    local up _ l1 l2 l3
    read -r up _ < /proc/uptime 2>/dev/null || up=0
    up=${up%.*}
    local d=$((up / 86400)) h=$(((up % 86400) / 3600)) m=$(((up % 3600) / 60))
    UPTIME=""
    ((d > 0)) && UPTIME+="${d}d "
    ((d > 0 || h > 0)) && UPTIME+="${h}h "
    UPTIME+="${m}m"

    read -r l1 l2 l3 _ < /proc/loadavg 2>/dev/null && LOAD="$l1 $l2 $l3"
    printf -v CLOCK '%(%H:%M:%S)T' -1
    printf -v DATESTR '%(%Y-%m-%d)T' -1
}

collect_all() {
    NOW_NS=$(date +%s%N)
    collect_cpu
    collect_mem
    collect_temps
    collect_net
    collect_disks
    collect_procs
    collect_sys
}

# ------------------------------------------------------------- rysowanie ---
W=80; H=24; INNER=78
COMPACT=0
OUT=""
LW=40; RW=30

line() {
    local s=$1 n
    vlen "$s"
    n=$((INNER - 1 - VLEN))
    ((n < 0)) && n=0
    printf -v _pad '%*s' "$n" ''
    OUT+="│ ${s}${_pad}│"$'\n'
}

line_split() {
    local l=$1 r=$2 n ll
    vlen "$l"; ll=$VLEN
    vlen "$r"
    n=$((INNER - 2 - ll - VLEN))
    if ((n < 1)); then
        line "$l"
    else
        printf -v _gap '%*s' "$n" ''
        line "$l${_gap}$r"
    fi
}

# segment separatora o dokładnej szerokości w: "─ TYTUŁ ───"
make_seg() {
    local t=$1 w=$2 txt d f
    ((w < 4)) && w=4
    txt=" $t "
    if ((${#txt} > w - 1)); then
        txt=" ${t:0:$((w - 4))} "
    fi
    d=$((w - 1 - ${#txt}))
    ((d < 0)) && d=0
    printf -v f '%*s' "$d" ''; f=${f// /─}
    REPLY="─${txt}${f}"
}

draw_top() {
    local left=" GOR-MONITOR " right=" ${HOST} · ${CLOCK} "
    local fill=$((INNER - 1 - ${#left} - ${#right}))
    ((fill < 1)) && fill=1
    printf -v _d '%*s' "$fill" ''; _d=${_d// /─}
    OUT+="╭─${BOLD}${CYN}${left}${RST}${_d}${GRY}${right}${RST}╮"$'\n'
}

draw_bottom() {
    local left right fill
    if ((LIVE)); then
        left=" q:wyjście · p:pauza · +/-:interwał "
    else
        left=" raport jednorazowy "
    fi
    right=" v${VERSION} "
    fill=$((INNER - 1 - ${#left} - ${#right}))
    ((fill < 1)) && fill=1
    printf -v _d '%*s' "$fill" ''; _d=${_d// /─}
    OUT+="╰─${GRY}${left}${RST}${_d}${GRY}${right}${RST}╯"$'\n'
}

draw_sep() {
    make_seg "$1" "$INNER"
    OUT+="├${BOLD}${BLU}${REPLY}${RST}┤"$'\n'
}

# separator dwóch kolumn: ├─ L ─┬─ P ─┤
draw_sep2() {
    local a b
    make_seg "$1" $((LW + 2)); a=$REPLY
    make_seg "$2" $((RW + 2)); b=$REPLY
    OUT+="├${BOLD}${BLU}${a}${RST}┬${BOLD}${BLU}${b}${RST}┤"$'\n'
}

# wiersz dwóch kolumn: │ L │ P │   (LW + RW = INNER - 5)
row2() {
    local l=$1 r=$2 n
    vlen "$l"; n=$((LW - VLEN)); ((n < 0)) && n=0
    printf -v _lp '%*s' "$n" ''
    vlen "$r"; n=$((RW - VLEN)); ((n < 0)) && n=0
    printf -v _rp '%*s' "$n" ''
    OUT+="│ ${l}${_lp} │ ${r}${_rp} │"$'\n'
}

draw_info() {
    local l r
    if ((PAUSED)); then
        line_split "${BOLD}${YEL}PAUZA${RST} — dane zamrożone" "${DIM}${CLOCK}${RST}"
        return
    fi
    l="${KERNEL} · up ${UPTIME} · ${DATESTR}"
    r="load ${LOAD} · ${CLOCK}"
    line_split "${DIM}${l}${RST}" "${DIM}${r}${RST}"
}

draw_model() {
    local l r
    l="${CPU_MODEL} · ${PHYS}C/${NPROC}T · ${CPU_FREQ} GHz"
    if [[ $CPU_TEMP == "?" ]]; then r="CPU n/a"; else r="CPU ${CPU_TEMP}°C"; fi
    if ((HAS_GPU)) && [[ $GPU_TEMP != "?" ]]; then
        r+=" · GPU ${GPU_TEMP}°C"
        [[ -n $GPU_POWER ]] && r+=" · ${GPU_POWER}W"
        [[ -n $GPU_FAN ]] && [[ $GPU_FAN != 0 ]] && r+=" · ${GPU_FAN}RPM"
    fi
    line_split "$l" "$r"
}

draw_overall() {
    local bw sl
    if ((COMPACT)); then
        bw=20
        sl=$((INNER - bw - 15)); ((sl > 24)) && sl=24; ((sl < 8)) && sl=0
    else
        bw=$((INNER - 30)); ((bw > 40)) && bw=40; ((bw < 14)) && bw=14
        sl=$((INNER - bw - 16)); ((sl > 36)) && sl=36; ((sl < 8)) && sl=0
    fi
    make_bar "$CPU_PCT" "$bw"
    local bar=$REPLY spark=""
    if ((sl > 0)); then make_spark HIST_CPU "$sl"; spark="  ${CYN}${REPLY}${RST}"; fi
    grade "$CPU_PCT"
    printf -v _ln 'ogółem  %s %s%3d%%%s%s' "$bar" "$GCOL" "$CPU_PCT" "$RST" "$spark"
    line "$_ln"
}

draw_cores() {
    local cellw=16 barw=6
    if ((COMPACT)); then cellw=9; barw=0; fi
    local cols=$((INNER / cellw)) rows i c p cell cells
    ((cols < 1)) && cols=1
    rows=$(( (CPU_N + cols - 1) / cols ))
    ((rows > crows)) && rows=$crows

    for ((r = 0; r < rows; r++)); do
        cells=""
        for ((c = 0; c < cols; c++)); do
            i=$((r * cols + c))
            ((i >= CPU_N)) && break
            p=${CPU_USE[i]:-0}
            grade "$p" 70 90
            if ((COMPACT)); then
                printf -v cell 'c%-2d %s%3d%%%s' "$i" "$GCOL" "$p" "$RST"
            else
                make_bar "$p" "$barw"
                printf -v cell 'c%-2d %s %s%3d%%%s' "$i" "$REPLY" "$GCOL" "$p" "$RST"
            fi
            vlen "$cell"; local n=$((cellw - VLEN)); ((n < 0)) && n=0
            printf -v _cp '%*s' "$n" ''
            cells+="${cell}${_cp}"
        done
        line "$cells"
    done
}

draw_ram() {
    local bw
    if ((COMPACT)); then bw=16; else bw=$((INNER - 46)); ((bw > 30)) && bw=30; ((bw < 14)) && bw=14; fi

    if ((COMPACT)); then
        make_bar "$RAM_PCT" "$bw"; local rb=$REPLY
        make_bar "$SWAP_PCT" 8;    local sb=$REPLY
        grade "$RAM_PCT"; local rc=$GCOL
        grade "$SWAP_PCT"; local sc=$GCOL
        local base sl
        gib "$RAM_USED_KB"; local gu=$GS
        gib "$RAM_TOTAL_KB"; local gt=$GS
        printf -v base 'RAM  %s %s%3d%%%s %s/%s GiB   SWAP %s %s%3d%%%s' \
            "$rb" "$rc" "$RAM_PCT" "$RST" "$gu" "$gt" \
            "$sb" "$sc" "$SWAP_PCT" "$RST"
        vlen "$base"
        sl=$((INNER - 1 - VLEN - 2))
        ((sl > 12)) && sl=12
        if ((sl >= 8)); then
            make_spark HIST_RAM "$sl"
            base+="  ${CYN}${REPLY}${RST}"
        fi
        line "$base"
    else
        make_bar "$RAM_PCT" "$bw"; local rb=$REPLY
        grade "$RAM_PCT"; local rc=$GCOL
        local spark="" sl
        sl=$((INNER - bw - 44)); ((sl > 30)) && sl=30; ((sl < 8)) && sl=0
        ((sl > 0)) && { make_spark HIST_RAM "$sl"; spark="  ${CYN}${REPLY}${RST}"; }
        gib "$RAM_USED_KB";  local gu=$GS
        gib "$RAM_TOTAL_KB"; local gt=$GS
        gib "$RAM_FREE_KB";  local gf=$GS
        local ln
        printf -v ln 'RAM   %s %s%3d%%%s  %s/%s GiB   wolne %s GiB%s' \
            "$rb" "$rc" "$RAM_PCT" "$RST" "$gu" "$gt" "$gf" "$spark"
        line "$ln"

        make_bar "$SWAP_PCT" "$bw"; local sb=$REPLY
        grade "$SWAP_PCT"; local sc=$GCOL
        gib "$SWAP_USED_KB"; local su=$GS
        gib "$SWAP_TOTAL_KB"; local st=$GS
        printf -v ln 'SWAP  %s %s%3d%%%s  %s/%s GiB' \
            "$sb" "$sc" "$SWAP_PCT" "$RST" "$su" "$st"
        line "$ln"
    fi
}

draw_disks() {
    local i entry pct name fs used total free rota media bw
    if ((W >= 120)); then bw=26; else bw=16; fi
    ((COMPACT)) && bw=12

    if ((${#DISKS[@]} == 0)); then
        line "${DIM}brak danych (lsblk niedostępny)${RST}"
        return
    fi

    for ((i = 0; i < DSHOWN; i++)); do
        entry=${DISKS[i]}
        IFS='|' read -r pct name fs used total free rota <<< "$entry"
        media="SSD"; [[ $rota == 1 ]] && media="HDD"
        make_bar "$pct" "$bw"
        grade "$pct" 80 92
        hsize "$used";  local su=$HS
        hsize "$total"; local st=$HS
        hsize "$free";  local sf=$HS
        local ln
        printf -v ln '%s%-14s%s %s%-5s%s %s %s%3d%%%s   %s/%s · wolne %s   %s%s%s' \
            "$WHT" "$name" "$RST" "$GRY" "$fs" "$RST" \
            "$REPLY" "$GCOL" "$pct" "$RST" \
            "$su" "$st" "$sf" \
            "$DIM" "$media" "$RST"
        line "$ln"
    done
}

draw_tempnet() {
    local rows=$TROWS colsT cw temp_rows i r c cell cells l
    cw=14
    colsT=$((LW / cw)); ((colsT < 1)) && colsT=1
    temp_rows=$(( (${#TEMP_LABEL[@]} + colsT - 1) / colsT ))

    for ((r = 0; r < rows; r++)); do
        cells=""
        for ((c = 0; c < colsT; c++)); do
            i=$((r * colsT + c))
            cell=""
            if ((i < ${#TEMP_LABEL[@]})); then
                local lab=${TEMP_LABEL[i]} val=${TEMP_VAL[i]} col=$GRN vi
                vi=${val%%.*}
                if [[ $vi =~ ^[0-9]+$ ]]; then
                    if ((vi >= 80)); then col=$RED
                    elif ((vi >= 65)); then col=$YEL
                    fi
                fi
                printf -v cell '%s%-5s%s %s%5s°C%s' "$DIM" "$lab" "$RST" "$col" "$val" "$RST"
            fi
            vlen "$cell"; local n=$((cw - VLEN)); ((n < 0)) && n=0
            printf -v _tp '%*s' "$n" ''
            cells+="${cell}${_tp}"
        done
        # prawa kolumna: sieć
        local rr=""
        if ((r < ${#NETR[@]})); then rr=${NETR[r]}; fi
        row2 "$cells" "$rr"
    done
}

draw_procs() {
    local ln
    printf -v ln '%s%-7s %5s %5s  %s%s' "$BOLD" "PID" "CPU%" "MEM%" "NAZWA" "$RST"
    line "$ln"
    local i entry pid cpu mem comm col
    for ((i = 0; i < PSHOWN; i++)); do
        entry=${PROCS[i]}
        IFS='|' read -r pid cpu mem comm <<< "$entry"
        grade "${cpu%.*}" 50 80
        col=$GCOL
        printf -v ln '%-7s %s%5s%s %5s  %s' "$pid" "$col" "$cpu" "$RST" "$mem" "$comm"
        line "$ln"
    done
}

make_spark() {
    local -n _arr=$1
    local n=${#_arr[@]} max=$2 start i v idx s=""
    ((max < 1)) && { REPLY=""; return; }
    start=0
    ((n > max)) && start=$((n - max))
    for ((i = start; i < n; i++)); do
        v=${_arr[i]:-0}
        ((v < 0)) && v=0
        ((v > 100)) && v=100
        idx=$((v * 7 / 100))
        s+="${SPARK[idx]}"
    done
    REPLY=$s
}

# -------------------------------------------------------------- kompozycja ---
render() {
    local cols lines
    if [[ -n ${GOR_WIDTH:-} ]]; then cols=$GOR_WIDTH
    elif [[ -t 1 ]]; then cols=$(tput cols 2>/dev/null || echo 80)
    else cols=80; fi
    if [[ -n ${GOR_HEIGHT:-} ]]; then lines=$GOR_HEIGHT
    elif [[ -t 1 ]]; then lines=$(tput lines 2>/dev/null || echo 24)
    else lines=24; fi

    ((cols < 78)) && cols=78
    ((cols > 240)) && cols=240
    ((lines < 16)) && lines=16

    W=$cols; H=$lines; INNER=$((W - 2))
    COMPACT=0; ((H < 31)) && COMPACT=1

    # siatka rdzeni
    local cellw=16
    ((COMPACT)) && cellw=9
    local ccols=$((INNER / cellw)); ((ccols < 1)) && ccols=1
    crows=$(( (CPU_N + ccols - 1) / ccols ))

    # liczba linii RAM
    local ramlines=2; ((COMPACT)) && ramlines=1

    # geometria temperatury/sieć
    LW=$((INNER * 55 / 100))
    ((LW > 70)) && LW=70
    ((LW < 30)) && LW=$((INNER - 26))
    ((LW < 22)) && LW=22
    RW=$((INNER - 5 - LW))
    ((RW < 18)) && { RW=18; LW=$((INNER - 5 - RW)); }

    local cw=14
    local colsT=$((LW / cw)); ((colsT < 1)) && colsT=1
    local tempRows=$(( (${#TEMP_LABEL[@]} + colsT - 1) / colsT ))
    ((tempRows < 1)) && tempRows=1

    # sieć: 2 linie na interfejs (nazwa+IP, transfer), max 2 interfejsy
    NETR=()
    local ni=0 j iface ip
    for j in "${!NET[@]}"; do
        ((ni >= 2)) && break
        iface=${NET[j]%%|*}; ip=${NET[j]#*|}
        NETR+=("${WHT}${iface}${RST} ${DIM}${ip}${RST}")
        hrate "${NET_RX[$iface]:-0}"; local rr=$RS
        hrate "${NET_TX[$iface]:-0}"
        NETR+=("↓ ${rr}  ↑ ${RS}")
        ni=$((ni + 1))
    done
    ((${#NETR[@]} == 0)) && NETR=("${DIM}brak interfejsów${RST}")
    local netRows=${#NETR[@]}

    TROWS=$tempRows
    ((netRows > TROWS)) && TROWS=$netRows
    ((TROWS < 1)) && TROWS=1
    ((TROWS > 3)) && TROWS=3
    if ((COMPACT)); then ((TROWS > 2)) && TROWS=2; fi

    # budżet wysokości: 11 linii stałych + zawartość
    local avail=$((H - 11 - crows - ramlines - TROWS))
    ((avail < 2)) && avail=2

    local nD=${#DISKS[@]} nP=${#PROCS[@]}
    local Ptarget=5; ((COMPACT)) && Ptarget=2

    DSHOWN=$nD
    if ((DSHOWN > avail - Ptarget)); then DSHOWN=$((avail - Ptarget)); fi
    ((DSHOWN < 2)) && DSHOWN=2
    ((DSHOWN > nD)) && DSHOWN=$nD

    PSHOWN=$((avail - DSHOWN))
    ((PSHOWN < 0)) && PSHOWN=0
    ((PSHOWN > nP)) && PSHOWN=$nP
    ((PSHOWN > 16)) && PSHOWN=16

    # bez listy procesów sekcja TOP znika — te dwie linie dostają dyski
    local base=11
    if ((PSHOWN == 0)); then
        base=9
        DSHOWN=$((H - base - crows - ramlines - TROWS))
        ((DSHOWN > nD)) && DSHOWN=$nD
        ((DSHOWN < 2)) && DSHOWN=2
    fi

    # awaryjne dopasowanie do wysokości
    while ((base + crows + ramlines + TROWS + DSHOWN + PSHOWN > H)); do
        if ((PSHOWN > 0)); then PSHOWN=$((PSHOWN - 1))
        elif ((TROWS > 1)); then TROWS=$((TROWS - 1))
        elif ((DSHOWN > 1)); then DSHOWN=$((DSHOWN - 1))
        elif ((crows > 1)); then crows=$((crows - 1))
        else break; fi
    done

    OUT=""
    draw_top
    draw_info
    draw_sep "PROCESOR (CPU)"
    draw_model
    draw_overall
    draw_cores
    draw_sep "PAMIĘĆ (RAM)"
    draw_ram
    draw_sep "DYSKI"
    draw_disks
    draw_sep2 "TEMPERATURY (Temps)" "SIEĆ (Net)"
    draw_tempnet
    if ((PSHOWN > 0)); then
        draw_sep "TOP PROCESY (CPU)"
        draw_procs
    fi
    draw_bottom
}

# ------------------------------------------------------------------- main ---
cleanup() {
    if ((LIVE)); then
        printf '\e[?25h\e[0m\e[?1049l'
    fi
}

prime() {
    # kilka szybkich próbek, żeby pierwsza klatka miała sensowne %
    # i niepusty sparkline
    local i
    collect_cpu
    for ((i = 0; i < 10; i++)); do
        sleep 0.04
        collect_cpu
        collect_mem
    done
    sleep 0.2
}

main() {
    if ((ONCE)); then
        LIVE=0
        prime
        collect_all
        render
        printf '%s' "$OUT"
        exit 0
    fi

    LIVE=1
    trap cleanup EXIT INT TERM
    trap '' TSTP
    printf '\e[?1049h\e[?25l\e[2J'

    prime
    local key t0 t1 rem
    while :; do
        if ((PAUSED)); then
            read -rsn1 -t 0.5 key || key=""
        else
            t0=$(date +%s%N)
            collect_all
            render
            printf '\e[H%s\e[J' "$OUT"
            t1=$(date +%s%N)
            rem=$(awk -v i="$INTERVAL" -v d="$((t1 - t0))" \
                'BEGIN{r = i - d / 1e9; if (r < 0.05) r = 0.05; printf "%.2f", r}')
            read -rsn1 -t "$rem" key || key=""
        fi

        case "$key" in
            q|Q) break ;;
            p|P)
                PAUSED=$((1 - PAUSED))
                if ((PAUSED)); then
                    # natychmiast pokaż znacznik PAUZA
                    render
                    printf '\e[H%s\e[J' "$OUT"
                fi
                ;;
            +|=)
                INTERVAL=$(awk -v i="$INTERVAL" 'BEGIN{printf "%.1f", (i<10?i+0.5:10)}')
                ;;
            -)
                INTERVAL=$(awk -v i="$INTERVAL" 'BEGIN{printf "%.1f", (i>0.5?i-0.5:0.5)}')
                ;;
        esac
    done
}

main
