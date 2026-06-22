#!/bin/sh
# Поднимает GPIO для USB host на Zynq Mini Rev.B:
#   MIO 7  — USBPHY_nRSET (release reset)
#   MIO 9  — USBCP_EN (VBUS на host разъёме)
# Fallback если gpio-hog из DTB по какой-то причине не сработал.

set -e

MIO_USB_RESET=7
MIO_USB_VBUS=9

gpio_export_out1() {
	m=$1
	[ -d "/sys/class/gpio/gpio${m}" ] || echo "${m}" > /sys/class/gpio/export 2>/dev/null || true
	[ -d "/sys/class/gpio/gpio${m}" ] || return 1
	echo out > "/sys/class/gpio/gpio${m}/direction" 2>/dev/null || true
	echo 1   > "/sys/class/gpio/gpio${m}/value" 2>/dev/null || true
}

base=""
for c in /sys/class/gpio/gpiochip*; do
	[ -f "${c}/label" ] || continue
	case "$(cat "${c}/label")" in
		zynq_gpio) base=$(cat "${c}/base"); break ;;
	esac
done

if [ -z "${base}" ]; then
	echo "usb-gpio-init: zynq_gpio not found" >&2
	exit 1
fi

gpio_export_out1 $((base + MIO_USB_RESET))
gpio_export_out1 $((base + MIO_USB_VBUS))

echo "usb-gpio-init: MIO${MIO_USB_RESET}+MIO${MIO_USB_VBUS}=HIGH (base=${base})"
