#!/bin/bash
set -e

TESTDIR=$(mktemp -d /tmp/monitoring-lab.XXXXXX)

# Automatically clean up on exit
trap 'rm -rf -- "$TESTDIR"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

echo "Initial Disk Usage"
df -h /tmp

for i in {1..10}
do
    # Maintain at least 500 MiB of free space
    FREE=$(df -BM --output=avail /tmp | tail -1 | tr -dc '0-9')

    if [ "$FREE" -lt 600 ]; then
        echo "Insufficient disk space. Stopping test."
        exit 1
    fi

    dd if=/dev/zero of="$TESTDIR/file$i" \
        bs=1M count=100 conv=fsync status=none

    echo "Generated Disk Usage: $((i * 100)) MB"
    df -h /tmp

    sleep 30
done

echo "Holding disk usage for 60 seconds..."
sleep 60

echo "Cleaning temporary files..."
rm -rf -- "$TESTDIR"

echo "Final Disk Usage"
df -h /tmp