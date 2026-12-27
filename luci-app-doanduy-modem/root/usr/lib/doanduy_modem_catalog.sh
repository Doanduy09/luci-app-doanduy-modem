#!/bin/sh
# [VERIFIED-GOLDEN: doanduy-modem-catalog-board-gpio | 2026-12-25 | DO NOT MODIFY UNLESS TARGETED]
# Advisory Hardware Capability DB (91 QModem unique models + 5 DoanDuy extras,
# 90 USB + 41 PCIe transport records, 18 USB port rules)
# + Verified Board Slot / Shared-Rail GPIO Power Recovery Library.
# Pure POSIX sh, zero eval, zero automatic vendor-wide CID mutation.
# Generated from FUjr/QModem cf4185da + DoanDuy verified hardware entries.

DD_CATALOG_QMODEM_MODEL_COUNT=91
DD_CATALOG_TOTAL_MODEL_COUNT=96
DD_CATALOG_USB_TRANSPORT_COUNT=90
DD_CATALOG_PCIE_TRANSPORT_COUNT=41
DD_CATALOG_USB_PORT_RULE_COUNT=18

# Normalize raw model string for deterministic catalog lookup.
dd_catalog_norm_model() {
	printf '%s' "${1:-}" | tr 'A-Z' 'a-z' | tr -d '\r\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//; s/[^a-z0-9._-]//g'
}

# Advisory model capability lookup.
# Output (8 pipe fields): vendor|platform|lte_bands|nr_sa_bands|nr_nsa_bands|suggest_pdp_cid|addr_query_cids|source
dd_catalog_model_caps() {
	local mk=""
	mk=$(dd_catalog_norm_model "${1:-}")
	[ -n "$mk" ] || return 1
	case "$mk" in
		a7605c) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'simcom' 'lte' '1,3,5,8,34,38,39,40,41' '' '' '1' '1' 'qmodem' ;;
		a8200c-m2) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'simcom' 'asrmicro' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,12,20,28,38,40,41,48,66,71,77,78,79' '1,2,3,5,7,8,12,20,28,38,40,41,48,66,71,77,78,79' '1' '1' 'qmodem' ;;
		ag598eeu) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'qualcomm' '1,3,5,7,8,20,28,32,38,40,41,42' '1,3,5,7,8,20,28,38,40,41,75,77,78' '1,3,5,7,8,20,28,38,40,41,75,77,78' '1' '1' 'qmodem' ;;
		air724ug) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'openluat' 'unisoc' '1,3,5,8,34,38,39,40,41' '' '' '5' '5,1' 'qmodem' ;;
		ec200a) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'lte' '' '' '' '1' '1' 'qmodem' ;;
		ec20f) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'lte' '' '' '' '1' '1' 'qmodem' ;;
		ec21) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'lte' '' '' '' '1' '1' 'qmodem' ;;
		ec25) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'lte' '' '' '' '1' '1' 'qmodem' ;;
		eg25) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'lte' '' '' '' '1' '1' 'qmodem' ;;
		em05) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'lte' '1,2,3,4,5,7,8,12,13,14,18,19,20,25,26,28,38,39,40,41,66,71' '' '' '1' '1' 'qmodem' ;;
		em05-cn) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'lte' '1,2,3,4,5,7,8,12,13,14,18,19,20,25,26,28,38,39,40,41,66,71' '' '' '1' '1' 'qmodem' ;;
		em12) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'lte' '1,2,3,4,5,7,8,9,12,13,14,17,18,19,20,21,25,26,28,29,30,32,66' '' '' '1' '1' 'qmodem' ;;
		em120k) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'lte12' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,31,34,38,39,40,41,42,43,46,48,66,71' '' '' '1' '1' 'qmodem' ;;
		em160r-gl) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'lte12' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66' '' '' '1' '1' 'qmodem' ;;
		em7455) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'sierra' 'lte' '1,2,3,4,5,7,8,12,13,20,25,26,29,30,41' '' '' '1' '1' 'doanduy' ;;
		em7565) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'sierra' 'lte12' '1,2,3,4,5,7,8,9,12,13,18,19,20,26,28,29,30,32,41,42,43,46,48,66' '' '' '1' '1' 'doanduy' ;;
		em9190) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'sierra' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79,257,258,260,261' '1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79,257,258,260,261' '1' '1' 'qmodem' ;;
		em9191) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'sierra' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79' '1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79' '1' '1' 'doanduy' ;;
		em9291) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'sierra' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,12,13,14,18,20,25,26,28,29,30,38,40,41,48,66,70,71,75,76,77,78,79' '1,2,3,5,7,8,12,13,14,18,20,25,26,28,29,30,38,40,41,48,66,70,71,75,76,77,78,79' '1' '1' 'qmodem' ;;
		ep06) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'lte' '1,3,5,7,8,20,28,32,38,40,41' '' '' '1' '1' 'qmodem' ;;
		fm150-ae) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'fibocom' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79' '1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79' '1' '1' 'qmodem' ;;
		fm160-cn) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'fibocom' 'qualcomm' '1,3,5,8,34,38,39,40,41' '1,3,5,8,28,41,78,79' '41,78,79' '1' '1' 'qmodem' ;;
		fm160-eau) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'fibocom' 'qualcomm' '1,3,5,7,8,18,19,20,26,28,32,34,38,39,40,41,42,43' '1,3,5,7,8,20,28,38,40,41,75,76,77,78,79' '1,3,5,7,8,20,28,38,40,41,75,76,77,78,79' '1' '1' 'qmodem' ;;
		fm160-na) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'fibocom' 'qualcomm' '2,4,5,7,12,13,14,17,25,26,29,30,38,41,42,43,46,48,66,71' '2,5,7,12,13,14,25,26,29,30,38,41,48,66,70,71,77,78' '2,5,7,12,13,14,25,26,29,30,38,41,48,66,70,71,77,78' '1' '1' 'qmodem' ;;
		fm170-eau) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'fibocom' 'qualcomm' '1,3,5,7,8,20,28,32,38,40,41,42,43' '1,3,5,7,8,20,28,38,40,41,75,76,77,78,79' '1,3,5,7,8,20,28,38,40,41,75,76,77,78,79' '1' '1' 'qmodem' ;;
		fm190w-gl) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'fibocom' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,12,13,14,18,20,25,26,28,29,30,38,40,41,48,66,70,71,75,76,77,78,79' '1,2,3,5,7,8,12,13,14,18,20,25,26,28,29,30,38,40,41,48,66,70,71,75,76,77,78,79' '1' '1' 'qmodem' ;;
		fm350-gl) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'fibocom' 'mediatek' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,20,25,28,30,38,40,41,48,66,71,77,78,79' '1,2,3,5,7,8,20,25,28,30,38,40,41,48,66,71,77,78,79' '1' '1' 'qmodem' ;;
		fm350-gl-00) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'fibocom' 'mediatek' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,20,25,28,30,38,40,41,48,66,71,77,78,79' '1,2,3,5,7,8,20,25,28,30,38,40,41,48,66,71,77,78,79' '1' '1' 'qmodem' ;;
		fm350r-gl) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'fibocom' 'mediatek' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,20,25,28,30,38,40,41,48,66,71,77,78,79' '1,2,3,5,7,8,20,25,28,30,38,40,41,48,66,71,77,78,79' '1' '1' 'qmodem' ;;
		fm650-cn) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'fibocom' 'unisoc' '1,3,5,8,34,38,39,40,41' '1,3,5,8,28,41,77,78,79' '1,3,5,8,28,41,77,78,79' '1' '1' 'qmodem' ;;
		fn990a40) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'telit' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,12,13,14,18,20,25,26,28,29,30,38,40,41,48,66,71,75,76,77,78,79' '1,2,3,5,7,8,12,13,14,18,20,25,26,28,29,30,38,40,41,48,66,71,75,76,77,78,79' '1' '1' 'qmodem' ;;
		gm800) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'gosuncn' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,38,39,40,41,42,43,48,66,71' '1,2,3,5,7,8,20,28,41,66,71,77,78,79' '1,2,3,5,7,8,20,28,41,66,71,77,78,79' '1' '1' 'qmodem' ;;
		l610-eu) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'fibocom' 'unisoc' '' '' '' '1' '1' 'qmodem' ;;
		l850-gl) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'fibocom' 'intel_xmm' '1,2,3,4,5,7,8,11,12,13,17,18,19,20,21,26,28,29,30,38,39,40,41,66' '' '' '1' '1' 'doanduy' ;;
		l860-gl) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'fibocom' 'intel_xmm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,21,25,26,28,29,30,32,34,38,39,40,41,42,46,48,66' '' '' '1' '1' 'doanduy' ;;
		mc7354) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'sierra' 'lte' '' '' '' '1' '1' 'qmodem' ;;
		mc7355) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'sierra' 'lte' '' '' '' '1' '1' 'qmodem' ;;
		me3630-w) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'gosuncn' 'lte' '1,3,5,8,38,39,40,41' '' '' '1' '1' 'qmodem' ;;
		mh5000-31) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'huawei' 'hisilicon' '1,3,5,8,34,38,39,40,41' '1,41,78,79' '41,78,79' '1' '1' 'qmodem' ;;
		mh5000-82) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'huawei' 'unisoc' '1,3,5,8,34,38,39,40,41' '1,41,78,79' '41,78,79' '1' '1' 'qmodem' ;;
		mh5000-82m) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'huawei' 'unisoc' '1,3,5,8,34,38,39,40,41' '1,41,78,79' '41,78,79' '1' '1' 'qmodem' ;;
		mh8001-eu) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'qualcomm' '' '' '' '1' '1' 'qmodem' ;;
		mt5700m-cn) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'huawei' 'hisilicon' '1,3,5,8,34,38,39,40,41' '1,28,41,78,79' '41,78,79' '1' '1' 'qmodem' ;;
		mt5710_cn) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'huawei' 'hisilicon' '1,3,5,8,34,38,39,40,41' '1,28,41,78,79' '41,78,79' '1' '1' 'qmodem' ;;
		mv32-w-a) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'thales' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,12,13,14,18,20,25,26,28,30,38,40,41,48,53,66,70,71,77,78,79' '1,2,3,5,7,8,12,13,14,18,20,25,26,28,30,38,40,41,48,53,66,70,71,77,78,79' '1' '1' 'qmodem' ;;
		mv32-w-b) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'thales' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,12,13,14,18,20,25,26,28,30,38,40,41,48,53,66,70,71,77,78,79,257,258,260,261' '1,2,3,5,7,8,12,13,14,18,20,25,26,28,30,38,40,41,48,53,66,70,71,77,78,79,257,258,260,261' '1' '1' 'qmodem' ;;
		n510m) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'neoway' 'unisoc' '' '' '' '1' '1' 'qmodem' ;;
		nl668) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'fibocom' 'lte' '' '' '' '1' '1' 'qmodem' ;;
		nl678) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'fibocom' 'lte' '' '' '' '1' '1' 'qmodem' ;;
		rg200u-cn) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'unisoc' '1,3,5,8,34,38,39,40,41' '1,3,5,8,28,41,77,78,79' '1,3,5,8,28,41,77,78,79' '1' '1' 'qmodem' ;;
		rg500q-ea) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'qualcomm' '1,3,5,7,8,18,19,20,26,28,32,34,38,39,40,41,42,43' '1,3,5,7,8,20,28,38,40,41,77,78,79' '1,3,5,7,8,20,28,38,40,41,77,78,79' '1' '1' 'qmodem' ;;
		rg501q-eu) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'qualcomm' '1,3,5,7,8,20,28,32,38,40,41,42,43' '1,3,5,7,8,20,28,38,40,41,77,78' '1,3,5,7,8,20,28,38,40,41,77,78' '1' '1' 'qmodem' ;;
		rg520f-eb) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'qualcomm' '1,3,5,7,8,20,28,32,38,40,41,42,43,71' '1,3,5,7,8,20,28,38,40,41,71,75,76,77,78' '1,3,5,7,8,20,28,38,40,41,71,75,76,77,78' '1' '1' 'qmodem' ;;
		rg520f-eu) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'qualcomm' '1,3,5,7,8,20,28,32,38,40,41,42,43' '1,3,5,7,8,20,28,38,40,41,75,76,77,78' '1,3,5,7,8,20,28,38,40,41,75,76,77,78' '1' '1' 'qmodem' ;;
		rg520f-jo) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'qualcomm' '' '78' '' '1' '1' 'qmodem' ;;
		rg520n-eb) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'qualcomm' '1,3,5,7,8,20,28,32,38,40,41,42,43,71' '1,3,5,7,8,20,28,38,40,41,71,75,76,77,78' '1,3,5,7,8,20,28,38,40,41,71,75,76,77,78' '1' '1' 'qmodem' ;;
		rg520n-eu) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'qualcomm' '1,3,5,7,8,20,28,32,38,40,41,42,43' '1,3,5,7,8,20,28,38,40,41,75,76,77,78' '1,3,5,7,8,20,28,38,40,41,75,76,77,78' '1' '1' 'qmodem' ;;
		rg530f-na) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'qualcomm' '2,4,5,7,12,13,14,17,25,26,29,30,38,41,42,43,46,48,66,71' '2,5,7,12,13,14,25,26,29,30,38,41,48,66,70,71,77,78,257,258,260,261' '2,5,7,12,13,14,25,26,29,30,38,41,48,66,70,71,77,78,257,258,260,261' '1' '1' 'qmodem' ;;
		rg650v-eu) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'qualcomm' '1,3,5,7,8,20,28,32,38,40,41,42,43,71' '1,3,5,7,8,20,26,28,38,40,41,71,75,76,77,78' '1,3,5,7,8,20,26,28,38,40,41,71,75,76,77,78' '1' '1' 'qmodem' ;;
		rg801) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'hisilicon' '1,3,5,8,34,38,39,40,41' '1,28,41,78,79' '41,78,79' '1' '1' 'qmodem' ;;
		rm500q-ae) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79' '1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79' '1' '1' 'qmodem' ;;
		rm500q-cn) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'qualcomm' '1,3,5,8,34,38,39,40,41' '1,28,41,78,79' '41,78,79' '1' '1' 'qmodem' ;;
		rm500q-gl) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79' '1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79' '1' '1' 'qmodem' ;;
		rm500s-ce) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'qualcomm' '1,2,3,4,5,7,8,20,28,38,40,41,66' '1,3,5,7,8,20,28,38,40,41,66,77,78' '1,3,5,7,8,20,28,38,40,41,66,77,78' '1' '1' 'qmodem' ;;
		rm500u-cn) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'unisoc' '1,3,5,8,34,38,39,40,41' '1,3,5,8,28,41,77,78,79' '1,3,5,8,28,41,77,78,79' '1' '1' 'qmodem' ;;
		rm500u-cnv) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'unisoc' '1,3,5,8,34,38,39,40,41' '1,3,5,8,28,41,77,78,79' '41,78,79' '1' '1' 'qmodem' ;;
		rm500u-ea) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'unisoc' '1,2,3,4,5,7,8,20,28,38,40,41,66' '1,3,5,7,8,20,28,38,40,41,66,77,78' '1,3,5,7,8,20,28,38,40,41,66,77,78' '1' '1' 'qmodem' ;;
		rm502q-ae) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79' '1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79' '1' '1' 'qmodem' ;;
		rm502q-gl) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79' '1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79' '1' '1' 'qmodem' ;;
		rm505q-ae) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79' '1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79' '1' '1' 'qmodem' ;;
		rm510q-gl) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79,257,258,260,261' '1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79,257,258,260,261' '1' '1' 'qmodem' ;;
		rm510q-glha) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79,257,258,260,261' '1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79,257,258,260,261' '1' '1' 'qmodem' ;;
		rm520f-bl) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'qualcomm' '2,4,7,25,41,42,43,66' '2,7,25,41,66,77,78' '2,7,25,41,66,77,78' '1' '1' 'qmodem' ;;
		rm520f-gl) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,12,13,14,18,20,25,26,28,29,30,38,40,41,48,66,70,71,75,76,77,78,79' '1,2,3,5,7,8,12,13,14,18,20,25,26,28,29,30,38,40,41,48,66,70,71,75,76,77,78,79' '1' '1' 'qmodem' ;;
		rm520n-cn) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'qualcomm' '1,3,5,8,34,38,39,40,41' '1,3,5,8,28,41,78,79' '41,78,79' '1' '1' 'qmodem' ;;
		rm520n-eu) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'qualcomm' '1,3,5,7,8,20,28,32,38,40,41,42,43' '1,3,5,7,8,20,28,38,40,41,75,76,77,78' '1,3,5,7,8,20,28,38,40,41,75,76,77,78' '1' '1' 'qmodem' ;;
		rm520n-gl) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,12,13,14,18,20,25,26,28,29,30,38,40,41,48,66,70,71,75,76,77,78,79' '1,2,3,5,7,8,12,13,14,18,20,25,26,28,29,30,38,40,41,48,66,70,71,75,76,77,78,79' '1' '1' 'qmodem' ;;
		rm521f-gl) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,12,13,14,18,20,25,26,28,29,30,38,40,41,48,66,70,71,75,76,77,78,79' '1,2,3,5,7,8,12,13,14,18,20,25,26,28,29,30,38,40,41,48,66,70,71,75,76,77,78,79' '1' '1' 'qmodem' ;;
		rm530n-gl) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,12,13,14,18,20,25,26,28,29,30,38,40,41,48,66,70,71,75,76,77,78,79' '1,2,3,5,7,8,12,13,14,18,20,25,26,28,29,30,38,40,41,48,66,70,71,75,76,77,78,79' '1' '1' 'qmodem' ;;
		rm551e-gl) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'quectel' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,12,13,14,18,20,25,26,28,29,30,38,40,41,48,66,70,71,75,76,77,78,79' '1,2,3,5,7,8,12,13,14,18,20,25,26,28,29,30,38,40,41,48,66,70,71,75,76,77,78,79' '1' '1' 'qmodem' ;;
		rw350r-gl) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'fibocom' 'mediatek' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,20,25,28,30,38,40,41,48,66,71,77,78,79' '1,2,3,5,7,8,20,25,28,30,38,40,41,48,66,71,77,78,79' '1' '1' 'qmodem' ;;
		s10) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'huawei' 'hisilicon' '1,2,3,4,5,7,8,12,13,14,18,19,20,25,26,28,38,39,40,41,66,71' '' '' '1' '1' 'qmodem' ;;
		simcom_a8200_serias) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'simcom' 'asrmicro' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,12,20,28,38,40,41,48,66,71,77,78,79' '1,2,3,5,7,8,12,20,28,38,40,41,48,66,71,77,78,79' '1' '1' 'qmodem' ;;
		simcom_d8200g) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'simcom' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,12,20,28,38,40,41,48,66,71,77,78,79' '1,2,3,5,7,8,12,20,28,38,40,41,48,66,71,77,78,79' '1' '6,1' 'qmodem' ;;
		simcom_sim8200ea-m2) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'simcom' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,66,71' '1,2,3,5,7,8,12,20,28,40,41,48,66,71,77,78,79' '1,2,3,5,7,8,12,20,28,40,41,48,66,71,77,78,79' '1' '6,1' 'qmodem' ;;
		simcom_sim8202g-m2) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'simcom' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,67,71' '1,2,3,5,7,8,12,20,28,38,40,41,48,66,71,77,78,79' '41,77,78,79' '1' '6,1' 'qmodem' ;;
		simcom_sim8380g-m2) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'simcom' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,66,71' '1,2,3,5,7,8,12,20,28,40,41,48,66,71,77,78,79' '1,2,3,5,7,8,12,20,28,40,41,48,66,71,77,78,79' '1' '6,1' 'qmodem' ;;
		srm815) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'meig' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79' '1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79' '1' '1' 'qmodem' ;;
		srm821) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'meig' 'unisoc' '1,3,5,8,34,38,39,40,41' '1,3,5,8,28,41,77,78,79' '1,3,5,8,28,41,77,78,79' '1' '1' 'qmodem' ;;
		srm825) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'meig' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79' '1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79' '1' '1' 'qmodem' ;;
		srm825n) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'meig' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79' '1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79' '1' '1' 'qmodem' ;;
		t77w968) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'foxconn' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,38,39,40,41,42,43,46,66' '' '' '1' '1' 'qmodem' ;;
		t99w175) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'foxconn' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79' '1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79' '1' '1' 'qmodem' ;;
		t99w368) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'foxconn' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,53,66,70,71' '1,2,3,5,7,8,12,13,14,18,20,25,26,28,30,38,40,41,48,53,66,70,71,75,76,77,78,79' '1,2,3,5,7,8,12,13,14,18,20,25,26,28,30,38,40,41,48,53,66,70,71,75,76,77,78,79' '1' '1' 'qmodem' ;;
		t99w373) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'foxconn' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,12,13,14,18,20,25,26,28,29,30,38,40,41,48,66,70,71,75,76,77,78,79' '1,2,3,5,7,8,12,13,14,18,20,25,26,28,29,30,38,40,41,48,66,70,71,75,76,77,78,79' '1' '1' 'qmodem' ;;
		t99w640) printf '%s|%s|%s|%s|%s|%s|%s|%s\n' 'foxconn' 'qualcomm' '1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71' '1,2,3,5,7,8,12,13,14,18,20,25,26,28,29,30,38,40,41,48,66,70,71,75,76,77,78,79' '1,2,3,5,7,8,12,13,14,18,20,25,26,28,29,30,38,40,41,48,66,70,71,75,76,77,78,79' '1' '1' 'qmodem' ;;
		*)
			# Bounded prefix fallback for revision suffixes (e.g. rm520n-gl-00 -> rm520n-gl)
			case "$mk" in
				rm551*|rm550*|rm530*|rm520n-gl*|rm520f-gl*|rm521f-gl*) printf 'quectel|qualcomm|1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71|1,2,3,5,7,8,12,13,14,18,20,25,26,28,29,30,38,40,41,48,66,70,71,75,76,77,78,79|1,2,3,5,7,8,12,13,14,18,20,25,26,28,29,30,38,40,41,48,66,70,71,75,76,77,78,79|1|1|qmodem_prefix\n' ;;
				rg650*)     printf 'quectel|qualcomm|1,3,5,7,8,20,28,32,38,40,41,42,43,71|1,3,5,7,8,20,26,28,38,40,41,71,75,76,77,78|1,3,5,7,8,20,26,28,38,40,41,71,75,76,77,78|1|1|qmodem_prefix\n' ;;
				rm502q-ae*|rm500q-gl*|rm500q-ae*) printf 'quectel|qualcomm|1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71|1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79|1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79|1|1|qmodem_prefix\n' ;;
				fm350*|rw350*) printf 'fibocom|mediatek|1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71|1,2,3,5,7,8,20,25,28,30,38,40,41,48,66,71,77,78,79|1,2,3,5,7,8,20,25,28,30,38,40,41,48,66,71,77,78,79|1|1|qmodem_prefix\n' ;;
				fm190*)     printf 'fibocom|qualcomm|1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71|1,2,3,5,7,8,12,13,14,18,20,25,26,28,29,30,38,40,41,48,66,70,71,75,76,77,78,79|1,2,3,5,7,8,12,13,14,18,20,25,26,28,29,30,38,40,41,48,66,70,71,75,76,77,78,79|1|1|qmodem_prefix\n' ;;
				em929*)     printf 'sierra|qualcomm|1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71|1,2,3,5,7,8,12,13,14,18,20,25,26,28,29,30,38,40,41,48,66,70,71,75,76,77,78,79|1,2,3,5,7,8,12,13,14,18,20,25,26,28,29,30,38,40,41,48,66,70,71,75,76,77,78,79|1|1|doanduy_prefix\n' ;;
				em919*)     printf 'sierra|qualcomm|1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71|1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79|1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79|1|1|doanduy_prefix\n' ;;
				t99w3*|t99w6*) printf 'foxconn|qualcomm|1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71|1,2,3,5,7,8,12,13,14,18,20,25,26,28,29,30,38,40,41,48,66,70,71,75,76,77,78,79|1,2,3,5,7,8,12,13,14,18,20,25,26,28,29,30,38,40,41,48,66,70,71,75,76,77,78,79|1|1|doanduy_prefix\n' ;;
				t99w1*)     printf 'foxconn|qualcomm|1,2,3,4,5,7,8,12,13,14,17,18,19,20,25,26,28,29,30,32,34,38,39,40,41,42,43,46,48,66,71|1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79|1,2,3,5,7,8,12,20,25,28,38,40,41,48,66,71,77,78,79|1|1|doanduy_prefix\n' ;;
				l860*)      printf 'fibocom|intel_xmm|1,2,3,4,5,7,8,12,13,14,17,18,19,20,21,25,26,28,29,30,32,34,38,39,40,41,42,46,48,66|||1|1|doanduy_prefix\n' ;;
				l850*)      printf 'fibocom|intel_xmm|1,2,3,4,5,7,8,11,12,13,17,18,19,20,21,26,28,29,30,38,39,40,41,66|||1|1|doanduy_prefix\n' ;;
				*) return 1 ;;
			esac
			;;
	esac
}

# Separate transport capability lookup (bus = usb|pcie, model = normalized key).
# Outputs comma-separated supported modes.
dd_catalog_transport_caps() {
	local bus="" mk=""
	bus=$(printf '%s' "${1:-}" | tr 'A-Z' 'a-z')
	mk=$(dd_catalog_norm_model "${2:-}")
	[ -n "$bus" ] && [ -n "$mk" ] || return 1
	case "${bus}:${mk}" in
		usb:air724ug) printf '%s\n' 'ecm,rndis' ;;
		usb:s10) printf '%s\n' 'rndis' ;;
		usb:em05) printf '%s\n' 'qmi,ecm,mbim,rndis' ;;
		usb:em05-cn) printf '%s\n' 'qmi,ecm,mbim,rndis' ;;
		usb:ep06) printf '%s\n' 'qmi,ecm,mbim,rndis' ;;
		usb:em12) printf '%s\n' 'qmi,ecm,mbim,rndis' ;;
		usb:em120k) printf '%s\n' 'qmi,ecm,mbim,rndis' ;;
		usb:em160r-gl) printf '%s\n' 'qmi,ecm,mbim,rndis' ;;
		usb:mt5700m-cn) printf '%s\n' 'ecm,ncm' ;;
		usb:mt5710_cn) printf '%s\n' 'ecm,ncm' ;;
		usb:mh5000-31) printf '%s\n' 'ecm,ncm' ;;
		usb:mh5000-82) printf '%s\n' 'ecm,ncm,rndis' ;;
		usb:mh5000-82m) printf '%s\n' 'ecm,ncm,rndis' ;;
		usb:ag598eeu) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:rg200u-cn) printf '%s\n' 'ecm,mbim,rndis,ncm' ;;
		usb:rg801) printf '%s\n' 'ecm,rndis,ncm' ;;
		usb:rm500u-cn) printf '%s\n' 'ecm,mbim,rndis,ncm' ;;
		usb:rm500u-cnv) printf '%s\n' 'ecm,mbim,rndis,ncm' ;;
		usb:rm500u-ea) printf '%s\n' 'ecm,mbim,rndis,ncm' ;;
		usb:rm500s-ce) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:rm500q-cn) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:rm510q-gl) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:rm510q-glha) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:rg500q-ea) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:rm500q-ae) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:rm500q-gl) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:rm502q-ae) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:rm502q-gl) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:rm505q-ae) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:rm520n-cn) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:rm520n-eu) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:rm520n-gl) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:rm520f-gl) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:rm520f-bl) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:rm521f-gl) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:rm530n-gl) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:rm551e-gl) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:rg501q-eu) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:rg520n-eu) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:rg520n-eb) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:mh8001-eu) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:rg520f-eu) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:rg520f-eb) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:rg520f-jo) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:rg530f-na) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:rg650v-eu) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:fm650-cn) printf '%s\n' 'ecm,mbim,rndis,ncm' ;;
		usb:fm350-gl) printf '%s\n' 'rndis' ;;
		usb:fm350-gl-00) printf '%s\n' 'rndis' ;;
		usb:fm350r-gl) printf '%s\n' 'rndis' ;;
		usb:rw350r-gl) printf '%s\n' 'rndis' ;;
		usb:fm150-ae) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:fm160-cn) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:fm160-eau) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:fm160-na) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:fm170-eau) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis' ;;
		usb:fm190w-gl) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:l610-eu) printf '%s\n' 'ecm,rndis,ncm' ;;
		usb:nl668) printf '%s\n' 'ecm,rndis,ncm' ;;
		usb:nl678) printf '%s\n' 'qmi,ecm,rndis,ncm' ;;
		usb:srm815) printf '%s\n' 'ecm,rndis,ncm' ;;
		usb:srm825) printf '%s\n' 'ecm,rndis,ncm' ;;
		usb:ec20f) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:ec25) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:eg25) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:ec21) printf '%s\n' 'qmi,gobinet,ecm,mbim,rndis,ncm' ;;
		usb:ec200a) printf '%s\n' 'ecm,mbim,rndis,ncm' ;;
		usb:srm825n) printf '%s\n' 'ecm,rndis,ncm' ;;
		usb:em9190) printf '%s\n' 'mbim,rmnet' ;;
		usb:em9291) printf '%s\n' 'mbim,rmnet' ;;
		usb:mc7354) printf '%s\n' 'qmi' ;;
		usb:mc7355) printf '%s\n' 'qmi' ;;
		usb:fn990a40) printf '%s\n' 'mbim,rndis,qmi,ecm' ;;
		usb:simcom_a8200_serias) printf '%s\n' 'ecm,rndis' ;;
		usb:a8200c-m2) printf '%s\n' 'ecm,rndis' ;;
		usb:a7605c) printf '%s\n' 'ecm,rndis,auto' ;;
		usb:simcom_d8200g) printf '%s\n' 'qmi,rndis' ;;
		usb:simcom_sim8200ea-m2) printf '%s\n' 'qmi,rndis' ;;
		usb:simcom_sim8202g-m2) printf '%s\n' 'qmi,rndis,mbim' ;;
		usb:simcom_sim8380g-m2) printf '%s\n' 'qmi,rndis' ;;
		usb:t77w968) printf '%s\n' 'qmi,mbim' ;;
		usb:t99w175) printf '%s\n' 'mbim,rmnet' ;;
		usb:t99w373) printf '%s\n' 'mbim,rmnet' ;;
		usb:t99w368) printf '%s\n' 'mbim,rmnet' ;;
		usb:mv32-w-a) printf '%s\n' 'mbim' ;;
		usb:mv32-w-b) printf '%s\n' 'mbim,rmnet' ;;
		usb:srm821) printf '%s\n' 'ecm,rndis,ncm' ;;
		usb:n510m) printf '%s\n' 'ecm' ;;
		usb:me3630-w) printf '%s\n' 'ecm' ;;
		usb:gm800) printf '%s\n' 'qmi,ecm,mbim,rndis' ;;
		pcie:rm510q-gl) printf '%s\n' 'qmi,gobinet,mbim' ;;
		pcie:rm500s-ce) printf '%s\n' 'qmi,gobinet,mbim' ;;
		pcie:t99w175) printf '%s\n' 'mbim' ;;
		pcie:t99w373) printf '%s\n' 'mbim' ;;
		pcie:t99w640) printf '%s\n' 'mbim' ;;
		pcie:t99w368) printf '%s\n' 'mbim' ;;
		pcie:simcom_sim8380g-m2) printf '%s\n' 'qmi' ;;
		pcie:rm500q-gl) printf '%s\n' 'qmi,gobinet,mbim' ;;
		pcie:rm500q-ae) printf '%s\n' 'qmi,gobinet,mbim' ;;
		pcie:rg500q-ea) printf '%s\n' 'qmi,gobinet,mbim' ;;
		pcie:rg501q-eu) printf '%s\n' 'qmi,gobinet,mbim' ;;
		pcie:rm502q-gl) printf '%s\n' 'qmi,gobinet,mbim' ;;
		pcie:rm502q-ae) printf '%s\n' 'qmi,gobinet,mbim' ;;
		pcie:rm520n-eu) printf '%s\n' 'qmi,gobinet,mbim' ;;
		pcie:rm520n-gl) printf '%s\n' 'qmi,gobinet,mbim' ;;
		pcie:rm520f-gl) printf '%s\n' 'qmi,gobinet,mbim' ;;
		pcie:rm520f-bl) printf '%s\n' 'qmi,gobinet,mbim' ;;
		pcie:rm521f-gl) printf '%s\n' 'qmi,gobinet,mbim' ;;
		pcie:rm530n-gl) printf '%s\n' 'qmi,gobinet,mbim' ;;
		pcie:rm551e-gl) printf '%s\n' 'qmi,gobinet,mbim' ;;
		pcie:rg520n-eu) printf '%s\n' 'qmi,gobinet,mbim' ;;
		pcie:rg520n-eb) printf '%s\n' 'qmi,gobinet,mbim' ;;
		pcie:mh8001-eu) printf '%s\n' 'qmi,gobinet,mbim' ;;
		pcie:rg520f-eb) printf '%s\n' 'qmi,gobinet,mbim' ;;
		pcie:rg520f-eu) printf '%s\n' 'qmi,gobinet,mbim' ;;
		pcie:rg520f-jo) printf '%s\n' 'qmi,gobinet,mbim' ;;
		pcie:rg530f-na) printf '%s\n' 'qmi,gobinet,mbim' ;;
		pcie:rg650v-eu) printf '%s\n' 'qmi,gobinet,mbim' ;;
		pcie:fm350-gl) printf '%s\n' 'mbim' ;;
		pcie:fm350r-gl) printf '%s\n' 'mbim' ;;
		pcie:rw350r-gl) printf '%s\n' 'mbim' ;;
		pcie:fm150-ae) printf '%s\n' 'qmi,mbim' ;;
		pcie:fm160-cn) printf '%s\n' 'qmi,mbim' ;;
		pcie:fm160-eau) printf '%s\n' 'qmi,mbim' ;;
		pcie:fm160-na) printf '%s\n' 'qmi,mbim' ;;
		pcie:fm170-eau) printf '%s\n' 'qmi,mbim' ;;
		pcie:fm190w-gl) printf '%s\n' 'qmi' ;;
		pcie:em9190) printf '%s\n' 'mbim,rmnet' ;;
		pcie:em9291) printf '%s\n' 'mbim,rmnet' ;;
		pcie:fn990a40) printf '%s\n' 'mbim,qmi' ;;
		pcie:gm800) printf '%s\n' 'mbim' ;;
		*) return 1 ;;
	esac
}

# Separate USB port rule lookup (18 entries; preserves option_driver=0 exclusions).
# Output (4 pipe fields): model|mode|option_driver|include_ifaces
dd_catalog_usb_port_rule() {
	local vp=""
	vp=$(printf '%s' "${1:-}" | tr 'A-Z' 'a-z')
	case "$vp" in
		2c7c:0801) printf '%s|%s|%s|%s\n' 'rm520n-gl' '' '0' '1.2,1.3,1.4' ;;
		1782:4e00) printf '%s|%s|%s|%s\n' 'Air724UG' '' '0' '1.0,1.3' ;;
		305a:1421) printf '%s|%s|%s|%s\n' 'gm800' 'qmi' '1' '1.1' ;;
		305a:1404) printf '%s|%s|%s|%s\n' 'gm800' 'rndis' '0' '1.1' ;;
		2dee:4d23) printf '%s|%s|%s|%s\n' 'srm825xeu' 'ecm' '1' '1.1' ;;
		2dee:4d38) printf '%s|%s|%s|%s\n' 'srm825xeu' 'rndis' '1' '1.3' ;;
		3466:3301) printf '%s|%s|%s|%s\n' 'mt5700m-cn' '' '1' '' ;;
		2c7c:8101) printf '%s|%s|%s|%s\n' 'rg801' '' '1' '' ;;
		1782:4039) printf '%s|%s|%s|%s\n' 'nu313-m2' 'ecm' '1' '1.2' ;;
		1782:4038) printf '%s|%s|%s|%s\n' 'nu313-m2' 'rndis' '1' '1.2' ;;
		1782:4040) printf '%s|%s|%s|%s\n' 'nu313-m2' 'ncm' '1' '1.2' ;;
		3763:3c93) printf '%s|%s|%s|%s\n' 'nari-m601' 'ecm' '1' '1.1' ;;
		1782:4056) printf '%s|%s|%s|%s\n' 'TDTECH MH5000-82M' 'rndis' '1' '1.2' ;;
		1782:4057) printf '%s|%s|%s|%s\n' 'TDTECH MH5000-82M' 'ecm' '1' '1.2' ;;
		1782:4058) printf '%s|%s|%s|%s\n' 'TDTECH MH5000-82M' 'ncm' '1' '1.2' ;;
		1e0e:9011) printf '%s|%s|%s|%s\n' 'simcom_a8200_serias' 'rndis' '0' '1.4,1.5' ;;
		2c7c:0457) printf '%s|%s|%s|%s\n' 'AG598E-EU' 'qmi' '1' '1.2,1.7' ;;
		05c6:90d5) printf '%s|%s|%s|%s\n' 't99w368' 'mbim' '1' '1.2,1.3,1.5' ;;
		*) return 1 ;;
	esac
}

# Return 0 ONLY if VID:PID is explicitly approved for automatic option1/new_id binding.
dd_usb_option_newid_allowed() {
	local vp="" _line="" _opt="0"
	vp=$(printf '%s' "${1:-}" | tr 'A-Z' 'a-z')
	_line=$(dd_catalog_usb_port_rule "$vp" 2>/dev/null) || return 1
	_opt=$(printf '%s' "$_line" | cut -d'|' -f3)
	[ "$_opt" = "1" ]
}

# Strict GPIO / LED control token validator: rejects ., .., /, control chars, len > 48.
dd_validate_gpio_token() {
	local tok="${1:-}"
	[ -n "$tok" ] || return 1
	[ "${#tok}" -le 48 ] || return 1
	case "$tok" in
		.|..|.*|*".."*|*/*|*\*) return 1 ;;
	esac
	printf '%s' "$tok" | grep -qE '^[A-Za-z0-9][A-Za-z0-9._:-]*$'
}

# Verified board slot profile lookup (ported from QModem etc/board.d/03_qmodem).
# Output (9 pipe fields):
#   board_id|slot_id|rail_id|control_kind|backend|control_name|assert_val|deassert_val|shared_members_csv|associated_paths_csv
#   control_kind: power_enable | reset | none
dd_board_slot_profile() {
	local board="" slot=""
	board=$(printf '%s' "${1:-}" | tr -d '\r\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
	slot=$(printf '%s' "${2:-}" | tr -d '\r\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
	[ -n "$board" ] && [ -n "$slot" ] || return 1
	case "${board}:${slot}" in
		alwaylink,m60k63:2-1|feiyan,m60k63:2-1)
			printf '%s|2-1|5g-power|power_enable|gpio|5g-power|1|0|2-1|\n' "$board" ;;
		huasifei,wh3000-pro:2-1.4)
			printf '%s|2-1.4|modem_power|power_enable|gpio|modem_power|1|0|2-1.4|\n' "$board" ;;
		huasifei,ws1610:2-1)
			printf '%s|2-1|m2_reset_1|reset|gpio|m2_reset_1|0|1|2-1|\n' "$board" ;;
		huasifei,ws1610:1-1)
			printf '%s|1-1||none|||0|0||\n' "$board" ;;
		ailf,gs2410:2-1.4|huasifei,ws3006:2-1.4|		ailf,gs2410:1-1.4|huasifei,ws3006:1-1.4|		ailf,gs2410:1-1.3|huasifei,ws3006:1-1.3)
			printf '%s|%s|m2_reset_1|reset|gpio|m2_reset_1|0|1|2-1.4,1-1.4,1-1.3|\n' "$board" "$slot" ;;
		ailf,gs2410:2-1.2|huasifei,ws3006:2-1.2|		ailf,gs2410:1-1.1|huasifei,ws3006:1-1.1|		ailf,gs2410:1-1.2|huasifei,ws3006:1-1.2)
			printf '%s|%s|m2_reset_2|reset|gpio|m2_reset_2|0|1|2-1.2,1-1.1,1-1.2|\n' "$board" "$slot" ;;
		huasifei,ws3009:2-1.2|huasifei,ws3009:2-1.4)
			printf '%s|%s|m2_reset_1|reset|gpio|m2_reset_1|0|1|2-1.2,2-1.4|\n' "$board" "$slot" ;;
		huasifei,ws3009:2-1.1)
			printf '%s|2-1.1|m2_reset_2|reset|gpio|m2_reset_2|0|1|2-1.1|\n' "$board" ;;
		huasifei,ws3009:1-1.3|huasifei,ws3009:1-1.4|huasifei,ws3009:1-1.1)
			printf '%s|%s||none|||0|0||\n' "$board" "$slot" ;;
		misectel,m02k88:2-1)
			printf '%s|2-1|5g1_en|power_enable|gpio|5g1_en|0|1|2-1|\n' "$board" ;;
		misectel,m02k88:0002:01:00.0)
			printf '%s|0002:01:00.0|5g2_en|power_enable|gpio|5g2_en|0|1|0002:01:00.0|\n' "$board" ;;
		misectel,m16k43:2-1|misectel,m16k43:0000:01:00.0)
			printf '%s|%s|5gpower|power_enable|gpio|5gpower|1|0|2-1,0000:01:00.0|2-1,0000:01:00.0\n' "$board" "$slot" ;;
		misectel,m16k43-usb:2-1)
			printf '%s|2-1|5gpower|power_enable|gpio|5gpower|1|0|2-1|\n' "$board" ;;
		arcadyan,aw1000:4-1|arcadyan,aw1000:0000:01:00.0)
			printf '%s|%s||none|||0|0||4-1,0000:01:00.0\n' "$board" "$slot" ;;
		sagemcom,5866t:1-1|sagemcom,5866t:0000:01:00.0)
			printf '%s|%s||none|||0|0||1-1,0000:01:00.0\n' "$board" "$slot" ;;
		cyber,cyber3588-aib:8-1|cyber,cyber3588-aib:0001:11:00.0)
			printf '%s|%s||none|||0|0||8-1,0001:11:00.0\n' "$board" "$slot" ;;
		misectel,m01k43:2-1|misectel,m01k43:0000:01:00.0|		misectel,m01k43-p:2-1|misectel,m01k43-p:0000:01:00.0)
			printf '%s|%s||none|||0|0||2-1,0000:01:00.0\n' "$board" "$slot" ;;
		misectel,m01k43-usb-p:2-1.1|misectel,m01k43-usb-p:0000:01:00.0)
			printf '%s|%s||none|||0|0||2-1.1,0000:01:00.0\n' "$board" "$slot" ;;
		misectel,m02k45:2-1|misectel,m02k45:0002:01:00.0)
			printf '%s|%s||none|||0|0||2-1,0002:01:00.0\n' "$board" "$slot" ;;
		HC,HC-G80*:1-1.4|HC,HC-G80*:1-1.1|HC,HC-G80*:2-1|		p2w,r619ac*:3-1|nradio,c2000-max:2-1|hiveton,h5000m:2-1|mt7981,stx1170-gsw:2-1)
			printf '%s|%s||none|||0|0||\n' "$board" "$slot" ;;
		*)
			return 1 ;;
	esac
}

# Read current router board name (supports DD_BOARD_NAME_FILE override for Lab testing).
dd_get_board_name() {
	local bf="${DD_BOARD_NAME_FILE:-/tmp/sysinfo/board_name}"
	[ -r "$bf" ] && tr -d '\r\n' < "$bf" 2>/dev/null && return 0
	return 1
}

# Resolve safe sysfs control value path + polarity (guards against double active_low inversion).
# Output: "<value_path>|<effective_assert>|<effective_deassert>|<led_trigger_path>"
dd_resolve_rail_sysfs_ctrl() {
	local backend="$1" name="$2" assert_v="$3" deassert_v="$4"
	local sys_root="${DD_SYSFS_ROOT:-/sys}" val_p="" trig_p="" alow="" eff_a="$assert_v" eff_d="$deassert_v"
	dd_validate_gpio_token "$name" || return 1
	case "$assert_v" in 0|1) ;; *) return 1 ;; esac
	case "$deassert_v" in 0|1) ;; *) return 1 ;; esac
	[ "$assert_v" != "$deassert_v" ] || return 1
	case "$backend" in
		gpio)
			val_p="${sys_root}/class/gpio/${name}/value"
			[ -e "$val_p" ] && [ -w "$val_p" ] || return 1
			# Account for kernel GPIO active_low to prevent double inversion
			if [ -r "${sys_root}/class/gpio/${name}/active_low" ]; then
				alow=$(tr -cd '01' < "${sys_root}/class/gpio/${name}/active_low" 2>/dev/null || echo 0)
				if [ "$alow" = "1" ]; then
					eff_a=$((1 - assert_v))
					eff_d=$((1 - deassert_v))
				fi
			fi
			;;
		led)
			val_p="${sys_root}/class/leds/${name}/brightness"
			trig_p="${sys_root}/class/leds/${name}/trigger"
			[ -e "$val_p" ] && [ -w "$val_p" ] || return 1
			;;
		*) return 1 ;;
	esac
	printf '%s|%s|%s|%s\n' "$val_p" "$eff_a" "$eff_d" "$trig_p"
}

# Check whether a physical slot currently exists in sysfs (USB or PCIe).
dd_slot_present_sysfs() {
	local slot="${1:-}" sys_root="${DD_SYSFS_ROOT:-/sys}"
	[ -n "$slot" ] || return 1
	[ -e "${sys_root}/bus/usb/devices/${slot}" ] || [ -e "${sys_root}/bus/pci/devices/${slot}" ]
}

# Return space-separated occupied sibling slots sharing a rail, EXCLUDING target_slot
# AND EXCLUDING any associated_paths belonging to the SAME physical modem (e.g. m16k43 2-1 + 0000:01:00.0).
dd_rail_occupied_siblings() {
	local target_slot="$1" shared_csv="$2" assoc_csv="$3" occ="" mem=""
	[ -n "$shared_csv" ] || return 0
	for mem in $(printf '%s' "$shared_csv" | tr ',' ' '); do
		[ -n "$mem" ] || continue
		[ "$mem" = "$target_slot" ] && continue
		case ",${assoc_csv}," in
			*",${mem},"*) continue ;;
		esac
		if dd_slot_present_sysfs "$mem"; then
			occ="${occ:+${occ} }${mem}"
		fi
	done
	printf '%s\n' "$occ"
}

# Check/charge per-rail monotonic cooldown (default 1800s; boot_id-aware).
# Mode: check | charge
dd_rail_cooldown() {
	local rail_id="$1" mode="${2:-check}" cd_sec="${3:-1800}"
	local rdir="${DD_RUN_DIR:-/var/run/doanduy}" safe_r="" f="" bid="" now_up=0 old_bid="" old_up=0 rem=0
	safe_r=$(printf '%s' "$rail_id" | tr -cd 'A-Za-z0-9._-')
	[ -n "$safe_r" ] || return 1
	f="${rdir}/rail_cd_${safe_r}"
	bid=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null | tr -cd 'A-Za-z0-9-' || echo "noboot")
	now_up=$(awk '{print int($1)}' /proc/uptime 2>/dev/null || date +%s)
	if [ -r "$f" ]; then
		IFS='|' read -r old_bid old_up < "$f" 2>/dev/null || true
		case "$old_up" in ''|*[!0-9]*) old_up=0 ;; esac
		if [ "$old_bid" = "$bid" ] && [ "$old_up" -gt 0 ] && [ "$now_up" -ge "$old_up" ]; then
			rem=$((cd_sec - (now_up - old_up)))
			if [ "$rem" -gt 0 ]; then
				[ "$mode" = "check" ] && printf '%s\n' "$rem"
				return 1
			fi
		fi
	fi
	if [ "$mode" = "charge" ]; then
		mkdir -p "$rdir" 2>/dev/null || return 1
		printf '%s|%s\n' "$bid" "$now_up" > "${f}.tmp.$$" && mv -f "${f}.tmp.$$" "$f" || { rm -f "${f}.tmp.$$" 2>/dev/null; return 1; }
	fi
	[ "$mode" = "check" ] && printf '0\n'
	return 0
}

# Durable power-restore obligation recovery: re-assert deassert_val under the identical rail lock!
dd_restore_pending_power_obligations() {
	local cur_board="${1:-}"
	local odir="${DD_POWER_OBLIGATION_DIR:-/etc/config/doanduy_pwr_obligations}"
	local ldir="${DD_LOCK_DIR:-/var/lock}"
	local f="" ob_bid="" ob_slot="" rail="" vp="" dv="" trig="" safe_rail="" rc=0 item_rc=0
	[ -d "$odir" ] || return 0
	command -v flock >/dev/null 2>&1 || return 1
	mkdir -p "$ldir" 2>/dev/null || return 1
	[ -n "$cur_board" ] || cur_board=$(dd_get_board_name 2>/dev/null || true)
	for f in "$odir"/*.obl; do
		[ -f "$f" ] && [ ! -L "$f" ] || continue
		ob_bid=""; ob_slot=""; rail=""; vp=""; dv=""; trig=""
		IFS='|' read -r ob_bid ob_slot rail vp dv trig < "$f" 2>/dev/null || { rc=1; continue; }
		# Strict 6-field obligation record: board|slot|rail|val_path|deassert_val|trig_path
		[ -n "$ob_slot" ] && [ -n "$rail" ] && [ -n "$vp" ] || { rc=1; continue; }
		case "$dv" in 0|1) ;; *) rc=1; continue ;; esac
		safe_rail=$(printf '%s' "$rail" | tr -cd 'A-Za-z0-9._-')
		[ -n "$safe_rail" ] || { rc=1; continue; }
		case "$vp" in
			/sys/class/gpio/*/value|/sys/class/leds/*/brightness|"${DD_SYSFS_ROOT:-/sys}"/class/gpio/*/value|"${DD_SYSFS_ROOT:-/sys}"/class/leds/*/brightness)
				case "$vp" in *".."*) rc=1; continue ;; esac
				;;
			*) rc=1; continue ;;
		esac
		item_rc=0
		(
			flock -x -n 7 2>/dev/null || exit 75
			[ -f "$f" ] && [ ! -L "$f" ] || exit 0
			# Validate stored control path and polarity against live board profile!
			local _prof="" _pb="" _ps="" _pr="" _pk="" _pback="" _pname="" _pav="" _pdv="" _psh="" _pas=""
			local _res="" _rvp="" _rea="" _red="" _rtrig=""
			_prof=$(dd_board_slot_profile "${cur_board:-$ob_bid}" "$ob_slot" 2>/dev/null) || exit 1
			IFS='|' read -r _pb _ps _pr _pk _pback _pname _pav _pdv _psh _pas <<EOF_RP
$_prof
EOF_RP
			[ "$_pr" = "$rail" ] || exit 1
			_res=$(dd_resolve_rail_sysfs_ctrl "$_pback" "$_pname" "$_pav" "$_pdv" 2>/dev/null) || exit 1
			IFS='|' read -r _rvp _rea _red _rtrig <<EOF_RR
$_res
EOF_RR
			[ "$_rvp" = "$vp" ] && [ "$_red" = "$dv" ] || exit 1
			[ -e "$_rvp" ] && [ -w "$_rvp" ] || exit 1
			[ -n "$_rtrig" ] && [ -w "$_rtrig" ] && printf 'none\n' > "$_rtrig" 2>/dev/null || true
			if printf '%s\n' "$_red" > "$_rvp" 2>/dev/null; then
				rm -f "$f" 2>/dev/null || true
				exit 0
			fi
			exit 1
		) 7>"${ldir}/duydoan5g_rail_${safe_rail}.lock" || item_rc=$?
		if [ "$item_rc" -ne 0 ] && [ "$item_rc" -ne 75 ]; then
			rc=1
		fi
	done
	return "$rc"
}

# Safe slot-bound GPIO/LED hard power recovery with exclusive rail flock, associated-path dedup,
# shared-rail refusal (NO force=1 bypass in auto mode!), monotonic cooldown, and restore obligation.
# Outputs status keyword on stdout: ok | unsupported | shared_rail_occupied | cooldown | lock_busy | lock_unavailable | io_failed
dd_exec_slot_hard_power_cycle() {
	local board="$1" slot="$2" mode="${3:-auto}" ack_csv="${4:-}"
	local prof="" p_bid="" p_slot="" p_rail="" p_kind="" p_back="" p_name="" p_av="" p_dv="" p_shared="" p_assoc=""
	local resolved="" val_p="" eff_a="" eff_d="" trig_p="" occ="" m="" ack_ok=1
	local ldir="${DD_LOCK_DIR:-/var/lock}" odir="${DD_POWER_OBLIGATION_DIR:-/etc/config/doanduy_pwr_obligations}"
	local safe_rail="" obl_f="" pulse_s=1

	command -v flock >/dev/null 2>&1 || { printf 'lock_unavailable\n'; return 1; }
	prof=$(dd_board_slot_profile "$board" "$slot" 2>/dev/null) || { printf 'unsupported\n'; return 2; }
	IFS='|' read -r p_bid p_slot p_rail p_kind p_back p_name p_av p_dv p_shared p_assoc <<EOF_P
$prof
EOF_P
	if [ "$p_kind" != "power_enable" ] && [ "$p_kind" != "reset" ]; then
		printf 'unsupported\n'; return 2
	fi
	resolved=$(dd_resolve_rail_sysfs_ctrl "$p_back" "$p_name" "$p_av" "$p_dv" 2>/dev/null) || { printf 'unsupported\n'; return 2; }
	IFS='|' read -r val_p eff_a eff_d trig_p <<EOF_R
$resolved
EOF_R
	safe_rail=$(printf '%s' "$p_rail" | tr -cd 'A-Za-z0-9._-')
	mkdir -p "$ldir" "$odir" 2>/dev/null || { printf 'io_failed\n'; return 1; }
	obl_f="${odir}/${safe_rail}.obl"
	[ "$p_kind" = "power_enable" ] && pulse_s="${DD_POWER_PULSE_SEC:-2}" || pulse_s="${DD_RESET_PULSE_SEC:-1}"

	(
		flock -x -n 7 2>/dev/null || { printf 'lock_busy\n'; exit 75; }
		# Rebuild live sibling topology strictly UNDER rail lock!
		occ=$(dd_rail_occupied_siblings "$slot" "$p_shared" "$p_assoc")
		if [ -n "$occ" ]; then
			if [ "$mode" = "auto" ]; then
				printf 'shared_rail_occupied:%s\n' "$occ"
				exit 3
			fi
			# Manual mode requires explicit acknowledgement naming EVERY occupied sibling slot!
			for m in $occ; do
				case ",${ack_csv}," in
					*",${m},"*) ;;
					*) ack_ok=0 ;;
				esac
			done
			if [ "$ack_ok" -ne 1 ]; then
				printf 'shared_rail_occupied:%s\n' "$occ"
				exit 3
			fi
		fi
		if ! dd_rail_cooldown "$p_rail" check "${DD_RAIL_COOLDOWN_SEC:-1800}" >/dev/null; then
			printf 'cooldown\n'
			exit 4
		fi
		# Charge cooldown and persist 6-field restore obligation BEFORE asserting electrical control!
		dd_rail_cooldown "$p_rail" charge "${DD_RAIL_COOLDOWN_SEC:-1800}" || { printf 'io_failed\n'; exit 1; }
		printf '%s|%s|%s|%s|%s|%s\n' "$p_bid" "$p_slot" "$p_rail" "$val_p" "$eff_d" "$trig_p" > "${obl_f}.tmp.$$" && mv -f "${obl_f}.tmp.$$" "$obl_f" || { rm -f "${obl_f}.tmp.$$" 2>/dev/null; printf 'io_failed\n'; exit 1; }
		[ -n "$trig_p" ] && [ -w "$trig_p" ] && printf 'none\n' > "$trig_p" 2>/dev/null || true
		trap 'printf "%s\n" "$eff_d" > "$val_p" 2>/dev/null && rm -f "$obl_f" 2>/dev/null || true' EXIT
		trap 'trap - EXIT INT TERM; printf "%s\n" "$eff_d" > "$val_p" 2>/dev/null && rm -f "$obl_f" 2>/dev/null || true; printf "interrupted\n"; exit 130' INT
		trap 'trap - EXIT INT TERM; printf "%s\n" "$eff_d" > "$val_p" 2>/dev/null && rm -f "$obl_f" 2>/dev/null || true; printf "interrupted\n"; exit 143' TERM
		if ! printf '%s\n' "$eff_a" > "$val_p" 2>/dev/null; then
			# Keep obligation on disk if deassertion ALSO fails!
			if printf '%s\n' "$eff_d" > "$val_p" 2>/dev/null; then
				rm -f "$obl_f" 2>/dev/null || true
			fi
			trap - EXIT INT TERM
			printf 'io_failed\n'
			exit 1
		fi
		sleep "$pulse_s"
		if ! printf '%s\n' "$eff_d" > "$val_p" 2>/dev/null; then
			trap - EXIT INT TERM
			printf 'io_failed\n'
			exit 1
		fi
		rm -f "$obl_f" 2>/dev/null || true
		trap - EXIT INT TERM
		printf 'ok\n'
		exit 0
	) 7>"${ldir}/duydoan5g_rail_${safe_rail}.lock"
}
# [/VERIFIED-GOLDEN]
