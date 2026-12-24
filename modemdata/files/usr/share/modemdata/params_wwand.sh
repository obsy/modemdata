#!/bin/sh

#
# (c) 2026 Cezary Jackiewicz <cezary@eko.one.pl>
#

RES="/usr/share/modemdata"

. "$RES/libs/bands"

DEVICE=$1
FORCE_PLMN=$2
if [ -z "$DEVICE" ]; then
	echo '{"error":"Device not found"}'
	exit 0
fi

DATA=$(ubus -t 5 call wwand modem_cells '{"modem":"'"$DEVICE"'"}' 2>/dev/null)
if [ "$(jsonfilter -s "$DATA" -q -e '@.ok')" != "true" ]; then
	echo '{"error":"Cannot read modem status"}'
	exit 0
fi

value() {
	local VALUE PATH_EXPR
	for PATH_EXPR in "$@"; do
		VALUE=$(jsonfilter -s "$DATA" -q -e "$PATH_EXPR")
		if [ -n "$VALUE" ] && [ "$VALUE" != "null" ]; then
			printf '%s\n' "$VALUE"
			return
		fi
	done
}

json_string() {
	printf '%s\n' "$1" | LC_ALL=C awk '
		BEGIN {
			printf "\""
			for (i = 1; i < 32; i++) esc[sprintf("%c", i)] = sprintf("\\u%04x", i)
			esc["\\"] = "\\\\"
			esc["\""] = "\\\""
		}
		{
			if (NR > 1) printf "\\n"
			for (i = 1; i <= length($0); i++) {
				c = substr($0, i, 1)
				printf "%s", (c in esc) ? esc[c] : c
			}
		}
		END { printf "\"" }'
}

addon() {
	[ -n "$3" ] || return
	ADDON="${ADDON}${ADDON:+,}{\"idx\":$1,\"key\":$(json_string "$2"),\"value\":$(json_string "$3${4:+ $4}")}"
}

# E-UTRA downlink EARFCN ranges and F_DL_low, 3GPP TS 36.101 Table 5.7.3-1
lte_frequency() {
	local OFFSET BASE
	case "$1" in
		6) OFFSET=2650; BASE=875;;
		9) OFFSET=3800; BASE=1844.9;;
		10) OFFSET=4150; BASE=2110;;
		22) OFFSET=6600; BASE=3510;;
		23) OFFSET=7500; BASE=2180;;
		27) OFFSET=9040; BASE=852;;
		33) OFFSET=36000; BASE=1900;;
		35) OFFSET=36350; BASE=1850;;
		36) OFFSET=36950; BASE=1930;;
		44) OFFSET=45590; BASE=703;;
		45) OFFSET=46590; BASE=1447;;
		49) OFFSET=56740; BASE=3550;;
		52) OFFSET=59140; BASE=3300;;
		68) OFFSET=67536; BASE=753;;
		*) return 0;;
	esac
	awk -v n="$2" -v offset="$OFFSET" -v base="$BASE" 'BEGIN { printf "%g", base + (n - offset) / 10 }'
}

nr_frequency() {
	awk -v n="$1" 'BEGIN {
		if (n < 600000) f = n / 200
		else if (n < 2016667) f = 3000 + (n - 600000) * 0.015
		else f = 24250.08 + (n - 2016667) * 0.06
		printf "%.3f", f
	}'
}

band_label() {
	local RAT="$1" BAND="$2" ARFCN="$3" FREQ="$4" LABEL
	case "$BAND" in [Bn]*) BAND=${BAND#?};; esac
	case "$BAND" in 0|*[!0-9]*) BAND=;; esac
	case "$ARFCN" in *[!0-9]*) ARFCN=;; esac

	if [ "$RAT" = nr ]; then
		if [ -z "$BAND" ]; then
			if [ -z "$ARFCN" ] && [ -n "$FREQ" ]; then
				ARFCN=$(awk -v f="$FREQ" 'BEGIN {
					if (f < 3000) n = f * 200
					else if (f < 24250.08) n = 600000 + (f - 3000) / 0.015
					else n = 2016667 + (f - 24250.08) / 0.06
					printf "%.0f", n
				}')
			fi
			[ -z "$ARFCN" ] || BAND=$(band_5g_from_earfcn "$ARFCN")
		fi
		[ -n "$BAND" ] && LABEL=$(band5g "$BAND")
	else
		[ -n "$BAND" ] || [ -z "$ARFCN" ] || BAND=$(band_lte_from_earfcn "$ARFCN")
		[ -n "$BAND" ] && LABEL=$(band4g "$BAND")
	fi
	if [ -z "$FREQ" ] && [ -n "$ARFCN" ]; then
		case "$RAT:$LABEL" in
			*' ('*) ;;
			nr:*) FREQ=$(nr_frequency "$ARFCN");;
			*) FREQ=$(lte_frequency "$BAND" "$ARFCN");;
		esac
	fi

	case "$LABEL" in
		*' ('*) ;;
		'') [ -z "$FREQ" ] || LABEL="($FREQ MHz)";;
		*) [ -z "$FREQ" ] || LABEL="$LABEL ($FREQ MHz)";;
	esac
	printf '%s' "$LABEL"
}

add_band() {
	local IDX="$1" KEY="$2" BAND="$3" BW="$4"
	if [ -n "$BAND" ]; then
		MODE_BANDS="${MODE_BANDS}${MODE_BANDS:+ / }$BAND"
		[ "$IDX" -gt 80 ] || addon "$IDX" "$KEY" "$BAND${BW:+ @$BW MHz}"
	elif [ "$IDX" -le 80 ]; then
		KEY=${KEY#Primary }
		addon "$((IDX + 2))" "${KEY%band}Bandwidth" "$BW" MHz
	fi
}

REG=$(value '@.registration.registration')
if [ "$(value '@.registration.roaming')" = "true" ]; then
	case "$REG" in
		1) REG=5;;
		6) REG=7;;
	esac
fi

MCC=$(value '@.registration.plmn.mcc' '@.cells.serving.lte.mcc' '@.cells.serving.nr.mcc')
MNC=$(value '@.registration.plmn.mnc' '@.cells.serving.lte.mnc' '@.cells.serving.nr.mnc')
DIGITS=$(value '@.registration.plmn.mnc_digits')
case "$DIGITS:$MNC" in
	3:[0-9]) MNC=00$MNC;;
	3:[0-9][0-9]|*:[0-9]) MNC=0$MNC;;
esac
PLMN=$(value '@.registration.plmn.id')
case "$PLMN" in
	[0-9][0-9][0-9][0-9][0-9]|[0-9][0-9][0-9][0-9][0-9][0-9])
		MCC=${PLMN%"${PLMN#???}"}
		MNC=${PLMN#???}
		;;
esac
OPERATOR=$(value '@.registration.plmn.description' '@.registration.plmn.name')
if [ -n "$MCC" ] && [ -n "$MNC" ]; then
	PLMN=$MCC$MNC
	COUNTRY=$(awk -F';' -v plmn="$PLMN" '$1 == plmn { print $2; exit }' "$RES/libs/mccmnc.dat" 2>/dev/null)
	if [ -z "$OPERATOR" ] || [ "$FORCE_PLMN" = "1" ]; then
		OPERATOR=$(awk -F';' -v plmn="$PLMN" '$1 == plmn { print $3; exit }' "$RES/libs/mccmnc.dat" 2>/dev/null)
		OPERATOR=${OPERATOR:-$PLMN}
	fi
fi

MODE=$(value '@.dsd.mode' '@.registration.mode' '@.registration.tech')
RATS=" $(jsonfilter -s "$DATA" -q -e '@.registration.radio_ifs[*]' | tr '\n' ' ')"
case "$MODE" in
	lte) MODE=LTE;;
	lte-a) MODE=LTE-A;;
	*NSA*) MODE="5G NSA";;
	*SA|NR5G|NR|5G) MODE="5G SA";;
	'')
		case "$RATS" in
			*" 12 "*)
				case "$RATS" in
					*" 8 "*) MODE="5G NSA";;
					*) MODE="5G SA";;
				esac
				;;
			*" 8 "*) MODE=LTE;;
			*" 5 "*) MODE=UMTS;;
			*" 4 "*) MODE=GSM;;
		esac
		;;
esac
if [ "$MODE" = "LTE" ] && [ -n "$(value '@.cells.serving.nr.arfcn' '@.cells.nr5g_arfcn')" ]; then
	MODE="5G NSA"
fi

CELL='@.cells.serving.lte'
SIG='@.signal.lte'
CHANNEL=EARFCN
case "$MODE" in
	"5G SA")
		CELL='@.cells.serving.nr'
		SIG='@.signal.nr5g'
		CID=$(value "$CELL.cid" '@.cells.nr5g_cell.global_cell_id')
		TAC=$(value "$CELL.tac" '@.cells.nr5g_cell.tac')
		PCI=$(value "$CELL.pci" '@.cells.nr5g_cell.pci')
		ARFCN=$(value "$CELL.arfcn" '@.cells.nr5g_arfcn')
		;;
	LTE*|"5G NSA")
		CID=$(value "$CELL.cid" '@.cells.lte_intra.global_cell_id')
		TAC=$(value "$CELL.tac" '@.cells.lte_intra.tac')
		PCI=$(value "$CELL.pci" '@.cells.lte_intra.serving_cell_id')
		ARFCN=$(value "$CELL.earfcn" '@.cells.lte_intra.earfcn')
		;;
	*)
		CELL='@.cells.umts'
		SIG='@.signal.wcdma'
		CHANNEL=UARFCN
		LAC=$(value "$CELL.lac" '@.cells.gsm.lac')
		CID=$(value "$CELL.cell_id" '@.cells.gsm.cell_id')
		ARFCN=$(value "$CELL.uarfcn")
		;;
esac

metric() {
	local VALUE
	VALUE=$(value "$2")
	if [ -n "$VALUE" ]; then
		awk -v v="$VALUE" -v scale="$1" 'BEGIN { if (v > -1000 && v < 1000) printf "%.1f", v / scale }'
	elif [ "$#" -gt 2 ]; then
		VALUE=$(value "$3")
		[ -z "$VALUE" ] || awk -v v="$VALUE" 'BEGIN { if (v > -200 && v < 200) printf "%.1f", v }'
	fi
}

RSSI=$(metric 1 "$SIG.rssi" "$CELL.rssi")
[ -n "$RSSI" ] || RSSI=$(metric 1 '@.signal.rssi' '@.signal.gsm_rssi')
RSRP=$(metric 1 "$SIG.rsrp" "$CELL.rsrp")
RSRQ=$(metric 1 "$SIG.rsrq" "$CELL.rsrq")
SNR=$(metric 10 "$SIG.snr" "$CELL.sinr")
SIGNAL=$(awk -v rssi="$RSSI" -v rsrp="$RSRP" '
	BEGIN {
		if (rssi < 0 && rssi > -200) p = (rssi + 113) * 100 / 62
		else if (rsrp < 0 && rsrp > -200) p = (rsrp + 140) * 100 / 60
		else exit
		printf "%d", p < 0 ? 0 : (p > 100 ? 100 : p)
	}')

ADDON=""
MODE_BANDS=""
BAND=""
addon 10 "Temperature" "$(value '@.temperature.celsius')" '&deg;C'
addon 23 TAC "${TAC:+$TAC ($(printf '%X' "$TAC"))}"
case "$MODE" in
	LTE*|"5G NSA")
		BAND=$(band_label lte "$(value "$CELL.band" '@.cell_layers.serving.band')" "$ARFCN" \
			"$(value "$CELL.dl_freq_mhz" '@.cell_layers.serving.dl_mhz')")
		;;
	"5G SA")
		BAND=$(band_label nr "$(value "$CELL.band")" "$ARFCN" "$(value "$CELL.dl_freq_mhz")")
		;;
esac
add_band 30 "Primary band" "$BAND" "$(value "$CELL.bandwidth_mhz")"
addon 33 PCI "$PCI"
addon 34 "$CHANNEL" "$ARFCN"
addon 35 RSSI "$RSSI" dBm
addon 36 RSRP "$RSRP" dBm
addon 37 RSRQ "$RSRQ" dB
addon 38 SNR "$SNR" dB
if [ "$MODE" = UMTS ]; then
	addon 39 RSCP "$(metric 1 "$SIG.rscp")" dBm
	addon 40 ECIO "$(metric 1 "$SIG.ecio")" dB
fi

# In NSA the NR leg is secondary to the LTE anchor.
INDEX=0
SECONDARY=0
if [ "$MODE" = "5G NSA" ]; then
	NR='@.cells.serving.nr'
	NR_ARFCN=$(value "$NR.arfcn" '@.cells.nr5g_arfcn')
	BAND=$(band_label nr "$(value "$NR.band")" "$NR_ARFCN" "$(value "$NR.dl_freq_mhz")")
	if [ -n "$BAND$NR_ARFCN" ]; then
		SECONDARY=1
		add_band 50 "(S1) band" "$BAND" "$(value "$NR.bandwidth_mhz")"
		addon 53 "(S1) PCI" "$(value "$NR.pci" '@.cells.nr5g_cell.pci')"
		addon 54 "(S1) EARFCN" "$NR_ARFCN"
		addon 56 "(S1) RSRP" "$(metric 1 '@.signal.nr5g.rsrp' "$NR.rsrp")" dBm
		addon 57 "(S1) RSRQ" "$(metric 1 '@.signal.nr5g.rsrq' "$NR.rsrq")" dB
		addon 58 "(S1) SNR" "$(metric 10 '@.signal.nr5g.snr' "$NR.sinr")" dB
	fi
fi
while :; do
	CA="@.cells.ca[$INDEX]"
	ROLE=$(value "$CA.role")
	[ -n "$ROLE" ] || break
	INDEX=$((INDEX + 1))
	case "$ROLE" in PCC*) continue;; esac
	STATE=$(value "$CA.state")
	[ -z "$STATE" ] || [ "$STATE" = 2 ] || continue
	ARFCN=$(value "$CA.earfcn" "$CA.arfcn")
	RAT=$(value "$CA.rat")
	if [ "$RAT" = nr ] && [ -n "$NR_ARFCN" ] && [ "$ARFCN" = "$NR_ARFCN" ]; then
		continue
	fi
	SECONDARY=$((SECONDARY + 1))
	IDX=$((40 + SECONDARY * 10))
	BAND=$(band_label "$RAT" "$(value "$CA.band")" "$ARFCN" "$(value "$CA.dl_freq_mhz" "$CA.dl_mhz")")
	add_band "$IDX" "(S$SECONDARY) band" "$BAND" "$(value "$CA.bandwidth_mhz")"
	[ "$SECONDARY" -le 4 ] || continue
	addon "$((IDX + 3))" "(S$SECONDARY) PCI" "$(value "$CA.pci")"
	addon "$((IDX + 4))" "(S$SECONDARY) EARFCN" "$ARFCN"
done
[ "$MODE" = LTE ] && [ "$SECONDARY" -gt 0 ] && MODE="LTE-A"
MODE="$MODE${MODE_BANDS:+ $MODE_BANDS}"

cat <<EOF
{
"registration":$(json_string "$REG"),
"signal":$(json_string "$SIGNAL"),
"operator_name":$(json_string "$OPERATOR"),
"operator_mcc":$(json_string "$MCC"),
"operator_mnc":$(json_string "$MNC"),
"country":$(json_string "$COUNTRY"),
"mode":$(json_string "$MODE"),
"lac_dec":$(json_string "$LAC"),
"lac_hex":$(json_string "${LAC:+$(printf '%X' "$LAC")}"),
"cid_dec":$(json_string "$CID"),
"cid_hex":$(json_string "${CID:+$(printf '%X' "$CID")}"),
"addon":[$ADDON]
}
EOF

exit 0
