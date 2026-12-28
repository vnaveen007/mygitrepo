#!/usr/bin/env bash

set -euo pipefail

# Health thresholds
CPU_WARNING=80
CPU_CRITICAL=90

MEMORY_WARNING=80
MEMORY_CRITICAL=90

DISK_WARNING=80
DISK_CRITICAL=90

# Check command-line argument
explain=false

if [[ $# -gt 1 ]] || [[ $# -eq 1 && $1 != "explain" ]]; then
    echo "Usage: $0 [explain]"
    exit 1
fi

if [[ $# -eq 1 && $1 == "explain" ]]; then
    explain=true
fi

# Calculate CPU usage
read_cpu() {
    awk '/^cpu / {
        total = 0
        for (i = 2; i <= 9; i++)
            total += $i
        print total, $5 + $6
    }' /proc/stat
}

read -r total1 idle1 < <(read_cpu)
sleep 1
read -r total2 idle2 < <(read_cpu)

total_diff=$((total2 - total1))
idle_diff=$((idle2 - idle1))

cpu_usage=$(awk -v total="$total_diff" -v idle="$idle_diff" \
    'BEGIN {
        if (total <= 0) exit 1
        printf "%.1f", (total - idle) * 100 / total
    }')

# Calculate memory usage
read -r mem_total mem_available < <(
    awk '
        /^MemTotal:/ { total = $2 }
        /^MemAvailable:/ { available = $2 }
        END { print total, available }
    ' /proc/meminfo
)

memory_usage=$(awk -v total="$mem_total" -v available="$mem_available" \
    'BEGIN { printf "%.1f", (total - available) * 100 / total }')

mem_used=$(((mem_total - mem_available) / 1024))
mem_total=$((mem_total / 1024))

# Calculate disk usage of root filesystem
read -r disk_total disk_used disk_free disk_usage < <(
    df -Pm / | awk 'NR == 2 {
        gsub(/%/, "", $5)
        print $2, $3, $4, $5
    }'
)

# Determine individual health status
get_status() {
    local usage=$1
    local warning=$2
    local critical=$3

    awk -v usage="$usage" \
        -v warning="$warning" \
        -v critical="$critical" '
        BEGIN {
            if (usage >= critical)
                print "CRITICAL"
            else if (usage >= warning)
                print "WARNING"
            else
                print "HEALTHY"
        }'
}

cpu_status=$(get_status "$cpu_usage" "$CPU_WARNING" "$CPU_CRITICAL")
memory_status=$(get_status "$memory_usage" "$MEMORY_WARNING" "$MEMORY_CRITICAL")
disk_status=$(get_status "$disk_usage" "$DISK_WARNING" "$DISK_CRITICAL")

# Determine overall VM health
health="HEALTHY"

for status in "$cpu_status" "$memory_status" "$disk_status"; do
    if [[ $status == "CRITICAL" ]]; then
        health="CRITICAL"
        break
    elif [[ $status == "WARNING" ]]; then
        health="WARNING"
    fi
done

# Display health status
if [[ $explain == true ]]; then

    echo "========== VM HEALTH REPORT =========="
    echo "Overall VM Health: $health"
    echo

    echo "CPU Health: $cpu_status"
    echo "CPU Usage: $cpu_usage%"
    echo "Warning Threshold: $CPU_WARNING%"
    echo "Critical Threshold: $CPU_CRITICAL%"
    echo "CPU usage calculated over 1 second."
    echo

    echo "Memory Health: $memory_status"
    echo "Memory Usage: $memory_usage%"
    echo "Used Memory: ${mem_used} MB"
    echo "Total Memory: ${mem_total} MB"
    echo "Warning Threshold: $MEMORY_WARNING%"
    echo "Critical Threshold: $MEMORY_CRITICAL%"
    echo

    echo "Disk Health: $disk_status"
    echo "Disk Usage: $disk_usage%"
    echo "Used Disk: ${disk_used} MB"
    echo "Total Disk: ${disk_total} MB"
    echo "Available Disk: ${disk_free} MB"
    echo "Warning Threshold: $DISK_WARNING%"
    echo "Critical Threshold: $DISK_CRITICAL%"
    echo

    echo "Health Summary:"

    case $health in
        HEALTHY)
            echo "CPU, memory and disk utilization are within acceptable limits."
            ;;
        WARNING)
            echo "One or more resources have crossed the warning threshold."
            echo "Monitor resource utilization to prevent performance degradation."
            ;;
        CRITICAL)
            echo "One or more resources have crossed the critical threshold."
            echo "Immediate investigation is recommended."
            ;;
    esac

    echo "======================================"

else
    echo "VM Health: $health | CPU: $cpu_usage% | Memory: $memory_usage% | Disk: $disk_usage%"
fi

# Return exit code based on VM health
case $health in
    HEALTHY)  exit 0 ;;
    WARNING)  exit 1 ;;
    CRITICAL) exit 2 ;;
esac
