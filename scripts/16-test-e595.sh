#!/bin/bash
# One-boot UCSI test for the Ubuntu ThinkPad E595 reported in issue #1.
set -euo pipefail

die() { echo "$*" >&2; exit 1; }
repo=$(dirname "$(dirname "$(realpath "$0")")")
release=$(uname -r)
target=7.0.0-43-generic
source_version='linux-hwe-7.0=7.0.0-43.43~24.04.1'
device=/sys/bus/platform/devices/USBC000:00
headers=/lib/modules/$release/build
[[ $(cat /sys/class/dmi/id/sys_vendor) == LENOVO &&
   $(cat /sys/class/dmi/id/product_family) == 'ThinkPad E595' ]] ||
	die 'This test requires a Lenovo ThinkPad E595.'
[[ -d $device ]] || die 'Missing UCSI platform device USBC000:00.'
[[ ! -L $device/driver ]] || die 'The UCSI device already has a driver. Leaving it in place.'
(( EUID != 0 )) || die 'Run as your normal user. The script calls sudo when loading the module.'
[[ $release == "$target" ]] || die "The bundled driver targets $target. This machine is running $release."
[[ -d $headers ]] || die "Install linux-headers-$release and retry."
installed=$(dpkg-query -W -f='${source:Package}=${source:Version}' "linux-headers-$release")
[[ $installed == "$source_version" ]] ||
	die "Bundled source is $source_version. Installed headers are from $installed."

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cd "$work"
echo "Building the bundled UCSI driver for $release."
cp "$repo/vendor/ubuntu/$target"/{ucsi_acpi.c,ucsi.h} .
patch --batch --forward --fuzz=0 -p5 < "$repo/patches/e595-test.patch"
printf 'obj-m := ucsi_acpi.o\n' > Makefile
make -s -C "$headers" M="$PWD" modules

echo 'Loading the one-boot module. Reboot to restore the stock driver.'
sudo modprobe typec_ucsi
[[ ! -L $device/driver ]] || die 'The device acquired a driver during the build. Leaving it in place.'
if [[ -d /sys/module/ucsi_acpi ]]; then
	sudo rmmod ucsi_acpi
fi
if ! sudo insmod ./ucsi_acpi.ko; then
	sudo modprobe ucsi_acpi
	die 'Could not load the test module. Restored the stock module.'
fi

for ((i=0; i<15; i++)); do
	[[ -d /sys/class/typec/port0 ]] && break
	sleep 1
done
sudo dmesg | grep -Ei 'ucsi|typec' | tail -20 || true
[[ -L $device/driver && -d /sys/class/typec/port0 ]] ||
	die 'No bound UCSI port observed. Save the output above and reboot to restore stock.'
ls -1 /sys/class/typec/
echo 'Port registered. Run udevadm monitor --kernel --subsystem-match=typec'
echo 'Then plug and unplug the original Lenovo charger. Reboot to finish the test.'
