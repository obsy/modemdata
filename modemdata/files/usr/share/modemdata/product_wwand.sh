#!/bin/sh

#
# (c) 2026 Cezary Jackiewicz <cezary@eko.one.pl>
#

VENDOR=""
PRODUCT=""
REVISION=""
FIRMWARE=""
IMEI=""
ICCID=""
IMSI=""
SIM=""

DEVICE=$1
if [ -n "$DEVICE" ]; then
	MODEM=$(ubus -t 5 call wwand status 2>/dev/null | jsonfilter -q -e '@.modems["'"$DEVICE"'"]')
	[ -n "$MODEM" ] && eval $(jsonfilter -s "$MODEM" -q -e "VENDOR=@.manufacturer" -e "PRODUCT=@.model" -e "REVISION=@.revision" -e "FIRMWARE=@.firmware" -e "IMEI=@.imei" -e "ICCID=@.iccid" -e "IMSI=@.imsi")
fi

cat <<EOF
{
"vendor":"${VENDOR}",
"product":"${PRODUCT}",
"revision":"${REVISION:-$FIRMWARE}",
"imei":"${IMEI}",
"iccid":"${ICCID}",
"imsi":"${IMSI}"
}
EOF

exit 0
