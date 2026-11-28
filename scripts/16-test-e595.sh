#!/bin/bash
# One-boot UCSI test for the Ubuntu ThinkPad E595 reported in issue #1.
set -euo pipefail

die() { echo "$*" >&2; exit 1; }
patchfile=$(dirname "$(realpath "$0")")/../patches/e595-test.patch
device=/sys/bus/platform/devices/USBC000:00
headers=/lib/modules/$(uname -r)/build
[[ $(cat /sys/class/dmi/id/sys_vendor) == LENOVO &&
   $(cat /sys/class/dmi/id/product_family) == 'ThinkPad E595' ]] ||
	die 'This test requires a Lenovo ThinkPad E595.'
[[ -d $device ]] || die 'Missing UCSI platform device USBC000:00.'
[[ ! -L $device/driver ]] || die 'The UCSI device already has a driver. Leaving it in place.'
(( EUID != 0 )) || die 'Run as your normal user. The script calls sudo when loading the module.'
[[ -d $headers ]] || die "Install linux-headers-$(uname -r) and retry."

source_package=$(dpkg-query -W -f='${source:Package}=${source:Version}' "linux-headers-$(uname -r)")
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cd "$work"
echo "Fetching $source_package for the running kernel."
apt-get source "$source_package" ||
	die 'Could not fetch the matching kernel source. Check the APT error above and ensure Ubuntu source repositories (deb-src) are enabled.'
mkdir build
cp -t build/ */drivers/usb/typec/ucsi/{ucsi_acpi.c,ucsi.h}
cd build
patch --batch --forward --fuzz=0 -p5 < "$patchfile"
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
