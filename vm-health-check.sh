#!/usr/bin/env bash

set -o errexit
set -o nounset
set -o pipefail

readonly CPU_WARNING=80
readonly CPU_CRITICAL=90
readonly MEMORY_WARNING=80
readonly MEMORY_CRITICAL=90
readonly DISK_WARNING=80
readonly DISK_CRITICAL=90

usage() {
    printf 'Usage: %s [explain]\n' "${0##*/}" >&2
}

if [[ $# -gt 1 ]] || { [[ $# -eq 1 ]] && [[ $1 != explain ]]; }; then
    usage
    exit 2
fi

explain=false
if [[ $# -eq 1 ]]; then
    explain=true
fi

read_cpu_counters() {
    local label user nice system idle iowait irq softirq steal guest guest_nice
    read -r label user nice system idle iowait irq softirq steal guest guest_nice < /proc/stat
    printf '%s %s\n' "$((user + nice + system + idle + iowait + irq + softirq + steal))" "$((idle + iowait))"
}

read -r cpu_total_before cpu_idle_before < <(read_cpu_counters)
sleep 1
read -r cpu_total_after cpu_idle_after < <(read_cpu_counters)

cpu_total_delta=$((cpu_total_after - cpu_total_before))
cpu_idle_delta=$((cpu_idle_after - cpu_idle_before))
if (( cpu_total_delta <= 0 || cpu_idle_delta < 0 )); then
    printf 'Unable to calculate CPU usage from /proc/stat.\n' >&2
    exit 2
fi
cpu_usage=$(awk -v total="$cpu_total_delta" -v idle="$cpu_idle_delta" \
    'BEGIN { printf "%.1f", (total - idle) * 100 / total }')

read -r memory_total memory_available < <(
    awk '
        /^MemTotal:/ { total = $2 }
        /^MemAvailable:/ { available = $2 }
        END {
            if (total == 0 || available == "") exit 1
            printf "%d %d\n", total, available
        }
    ' /proc/meminfo
) || {
    printf 'Unable to read total and available memory from /proc/meminfo.\n' >&2
    exit 2
}
memory_usage=$(awk -v total="$memory_total" -v available="$memory_available" \
    'BEGIN { printf "%.1f", (total - available) * 100 / total }')
memory_used_mib=$(((memory_total - memory_available) / 1024))
memory_total_mib=$((memory_total / 1024))

read -r disk_size disk_used disk_available disk_usage < <(
    df -P -k / | awk 'NR == 2 {
        usage = $5
        gsub(/%/, "", usage)
        printf "%d %d %d %d\n", $2, $3, $4, usage
    }'
) || {
    printf 'Unable to read disk usage for /.\n' >&2
    exit 2
}
if [[ -z $disk_usage ]]; then
    printf 'Unable to read disk usage for /.\n' >&2
    exit 2
fi
disk_size_mib=$((disk_size / 1024))
disk_used_mib=$((disk_used / 1024))
disk_available_mib=$((disk_available / 1024))

classify() {
    awk -v usage="$1" -v warning="$2" -v critical="$3" 'BEGIN {
        if (usage >= critical) print "CRITICAL"
        else if (usage >= warning) print "WARNING"
        else print "HEALTHY"
    }'
}

cpu_status=$(classify "$cpu_usage" "$CPU_WARNING" "$CPU_CRITICAL")
memory_status=$(classify "$memory_usage" "$MEMORY_WARNING" "$MEMORY_CRITICAL")
disk_status=$(classify "$disk_usage" "$DISK_WARNING" "$DISK_CRITICAL")

health_status=HEALTHY
for status in "$cpu_status" "$memory_status" "$disk_status"; do
    if [[ $status == CRITICAL ]]; then
        health_status=CRITICAL
    elif [[ $status == WARNING && $health_status == HEALTHY ]]; then
        health_status=WARNING
    fi
done

if [[ $explain == true ]]; then
    printf 'VM health: %s\n' "$health_status"
    printf 'CPU: %s - %s%% used (warning at %s%%, critical at %s%%; sampled over 1 second)\n' \
        "$cpu_status" "$cpu_usage" "$CPU_WARNING" "$CPU_CRITICAL"
    printf 'Memory: %s - %s%% used, %s MiB of %s MiB (warning at %s%%, critical at %s%%)\n' \
        "$memory_status" "$memory_usage" "$memory_used_mib" "$memory_total_mib" \
        "$MEMORY_WARNING" "$MEMORY_CRITICAL"
    printf 'Disk (/): %s - %s%% used, %s MiB of %s MiB used, %s MiB available (warning at %s%%, critical at %s%%)\n' \
        "$disk_status" "$disk_usage" "$disk_used_mib" "$disk_size_mib" "$disk_available_mib" \
        "$DISK_WARNING" "$DISK_CRITICAL"
    printf 'Status is the most severe result across CPU, memory, and the root filesystem. Values below warning are HEALTHY.\n'
else
    printf 'VM health: %s (CPU %s%%, memory %s%%, disk / %s%%)\n' \
        "$health_status" "$cpu_usage" "$memory_usage" "$disk_usage"
fi

case $health_status in
    HEALTHY) exit 0 ;;
    WARNING) exit 1 ;;
    CRITICAL) exit 2 ;;
esac
