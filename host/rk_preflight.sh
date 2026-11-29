#!/bin/sh
# Read-only inspection. Run on RK Linux with the endpoint already configured.
set -eu
uname -a
if command -v lspci >/dev/null 2>&1; then lspci -nn -d 0755:0755; fi
if [ ! -c /dev/pcie_dma_memcpy ]; then
    echo 'Missing character device /dev/pcie_dma_memcpy' >&2
    exit 1
fi
ls -l /dev/pcie_dma_memcpy
bdf=${1:-}
case "$bdf" in
  [0-9a-f][0-9a-f][0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f].[0-7]) ;;
  *) echo 'Usage: sh rk_preflight.sh 0000:01:00.0 (use the observed BDF)' >&2; exit 2;;
esac
dev="/sys/bus/pci/devices/$bdf"
test "$(cat "$dev/vendor")" = '0x0755'
test "$(cat "$dev/device")" = '0x0755'
test -r "$dev/resource1" && test -w "$dev/resource1"
test -r /dev/pcie_dma_memcpy && test -w /dev/pcie_dma_memcpy
cmd=$(od -An -j4 -N1 -tu1 "$dev/config" | tr -d ' ')
test "$((cmd & 6))" -eq 6 || { echo 'PCI memory space or bus mastering is disabled' >&2; exit 1; }
printf 'FACE96_RK_PREFLIGHT bdf=%s driver_node=present memory_and_master=enabled\n' "$bdf"
